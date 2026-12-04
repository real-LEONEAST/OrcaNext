import { common } from '@kit.AbilityKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { ChatEvent, ChatItem, ChatSendParams, RuntimeRpc } from '../rpc/RuntimeRpc';
import {
  ChatSubmissionState, ChatWorkState, CONVERSATION_STOP, CURRENT_REQUESTS, CurrentRequestsMarker,
  legacyQuestionAnswer, PHONE_CONTINUE, QUESTION_ANSWERS, QuestionAnswer
} from '../rpc/AgentControl';
import { RpcError } from '../rpc/RpcConnection';
import {
  CHAT_ACCOUNT_USAGE, commandInput, composerToken, ConversationCommand, QUEUED_COMMANDS, SlashCommand
} from '../rpc/ChatCommands';
import {
  CHAT_QUEUE, editableQueueText, QUEUE_EDIT, QUEUE_REORDER, QueueEdit, QueuePublication, QueuedMessage, queuedText,
  SEND_RECORDED
} from '../rpc/ChatDelivery';
import {
  ChatContextUsage, ChatModelChoice, ChatOptionChoice, ChatOptions, chatContextLabel, chatPermissionLabel,
  chatPermissions, mergeChatContext
} from '../rpc/ChatComposerOptions';
import { workspaceReference } from '../rpc/WorkspaceRpc';
import { SessionSubscription } from '../session/HostSession';
import { pickChatAttachments, uploadPickedChatAttachment } from './ChatAttachmentPicker';
import { ChatComposer } from './ChatComposer';
import { AccountUsageSheet } from './AccountUsageSheet';
import { ChatDictation } from './ChatDictation';
import { ChatMessage, TranscriptMessage } from './ChatMessage';
import { ChatPromptCard } from './ChatPromptCard';
import { interruptedTurnToContinue, latestChatTurn, legacyPendingPrompts } from './models/ChatActions';
import { transcriptGap } from './models/UiPolish';
import { ActionIcon, LoadingSkeleton, Notice, actionFocus } from './Chrome';
import { ChatDraft, detailKey, DisclosureState } from './models/DetailState';
import { ChatDraftAttachment } from './models/AttachmentTransfer';
import { FollowTail, isUserScroll } from './models/FollowTail';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { chatSections } from './models/ChatMarkdown';
import { ChatTimeline } from './models/ChatTimeline';
import { chatRefusalMessage, friendlyError, sendError } from './models/Presentation';

const MAX_DRAFT_ATTACHMENTS = 20;

@Component
export struct ChatPane {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  sessionId: string = '';
  @Prop agent: string = '';
  @Prop worktreeId: string = '';
  onDiff: (path: string) => void = () => {};
  onReplace: (id: string) => void = () => {};
  @Prop @Watch('syncConnection') online: boolean = false;
  @Prop @Watch('syncConnection') connectionEpoch: number = 0;
  @ObjectLink draft: ChatDraft;
  @Prop @Watch('openCommandMenu') commandMenuRequest: number = 0;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop readOnly: boolean = false;
  @Prop hostWorking: boolean = false;
  @Prop hostInterrupted: boolean = false;
  onReady: () => void = () => {};
  @State private messageCount: number = 0;
  private messages = new Map<string, TranscriptMessage>();
  private readonly rows = new KeyedDataSource<TranscriptMessage>(message => message.item.itemId);
  @State private loading: boolean = false;
  @State private loadingOlder: boolean = false;
  @State private hasOlder: boolean = false;
  @State private canWrite: boolean = false;
  @State private problem: string = '';
  @State private sendProblem: string = '';
  @State private historyProblem: string = '';
  @State private historyExpired: boolean = false;
  @State private chatOptions?: ChatOptions = undefined;
  @State private phoneAttachments: boolean = false;
  @State private permissionModes: boolean = false;
  @State private permissionOwn: boolean = false;
  @State private contextText: string = '';
  @State private changingOption: boolean = false;
  @State private picking: boolean = false;
  @State private dictating: boolean = false;
  @State private prompts: ChatItem[] = [];
  @State private promptOpen: boolean = false;
  @State private promptReady: boolean = false;
  @State private promptBusy: boolean = false;
  @State private promptProblem: string = '';
  @State private workBusy: boolean = false;
  @State private working: boolean = false;
  @State private interrupted: boolean = false;
  @State private stopTurnId: string = '';
  @State private continueTurnId: string = '';
  @State private continueRequested: string = '';
  @State private capabilities?: string[] = undefined;
  @State private queued: QueuedMessage[] = [];
  @State private queuePaused: boolean = false;
  @State private queueOpen: boolean = false;
  @State private queueBusy: boolean = false;
  @State private queueProblem: string = '';
  @State private editing?: QueueEdit = undefined;
  @State private queueText: string = '';
  @State private slashOpen: boolean = false;
  @State private commands: SlashCommand[] = [];
  @State private commandsLoading: boolean = false;
  @State private fileMatches: string[] = [];
  @State private optionOpen: boolean = false;
  @State private optionKind: string = '';
  @State private usageOpen: boolean = false;
  private commandTimer = -1;
  private fileTimer = -1;
  private commandRequest = 0;
  private fileRequest = 0;
  private work: ChatWorkState = {};
  private submissions: ChatSubmissionState[] = [];
  private requestMarker?: CurrentRequestsMarker;
  private requestItems?: ChatItem[];
  private requestTimer = -1;
  private queueLeaseTimer = -1;
  private journalEpoch: string = '';
  private readonly settledPrompts = new Map<string, number>();
  private readonly timeline = new ChatTimeline();
  private readonly dictation = new ChatDictation();
  private liveContext?: ChatContextUsage;
  private readonly scroller = new Scroller();
  private stream?: SessionSubscription;
  private generation = 0;
  private windowVersion = 0;
  private readonly tail = new FollowTail();
  private visible = false;
  private activeEpoch = 0;
  private slowTimer = -1;
  @State private slow: boolean = false;
  @State private follow: boolean = true;

  aboutToAppear(): void {
    this.visible = true;
    this.syncConnection();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopStream();
    this.dictation.cancel();
    this.tail.cancel();
  }

  private stopStream(): void {
    this.closeQueueEdit();
    clearTimeout(this.commandTimer);
    clearTimeout(this.fileTimer);
    this.commandRequest++;
    this.fileRequest++;
    this.commandsLoading = false;
    this.fileMatches = [];
    this.generation++;
    clearTimeout(this.slowTimer);
    this.slow = false;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
    clearTimeout(this.requestTimer);
    this.requestMarker = undefined;
    this.requestItems = undefined;
    this.promptReady = false;
  }

  private syncConnection(): void {
    if (this.visible && this.online) {
      if (this.connectionEpoch !== 0 && this.activeEpoch !== this.connectionEpoch) {
        this.activeEpoch = this.connectionEpoch;
        this.load();
      }
    } else {
      this.activeEpoch = 0;
      this.stopStream();
      this.loading = false;
      this.loadingOlder = false;
      this.canWrite = false;
    }
  }

  private async load(): Promise<void> {
    this.stopStream();
    const generation = this.generation;
    this.loading = true;
    this.slowTimer = setTimeout(() => {
      if (generation === this.generation) {
        this.slow = true;
      }
    }, 4000);
    this.loadingOlder = false;
    this.canWrite = false;
    this.problem = '';
    this.historyProblem = '';
    this.historyExpired = false;
    this.promptProblem = '';
    this.work = {};
    this.submissions = [];
    this.capabilities = undefined;
    this.liveContext = undefined;
    this.phoneAttachments = false;
    this.permissionModes = false;
    this.permissionOwn = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const result = await rpc.readChat({ sessionId: this.sessionId, direction: 'tail', limit: 50 });
      if (generation !== this.generation) {
        return;
      }
      this.windowVersion++;
      this.rememberPromptEpoch(result.page.epoch);
      this.work = result.page;
      this.submissions = result.page.submissions ?? [];
      this.updateQueue(result.page, true);
      if (this.follow) {
        this.timeline.reset(result.page, result.fence);
      } else {
        this.timeline.refreshTail(result.page, result.fence);
      }
      this.renderTimeline(true);
      this.onReady();
      if (!this.readOnly) {
        this.loadChatOptions(generation).catch(() => {});
      }
      this.stream = rpc.subscribeChat(this.sessionId, (event, error) => {
        if (generation === this.generation) {
          this.receive(event, error);
        }
      }, this.timeline.liveCursor);
    } catch (error) {
      if (generation === this.generation) {
        this.receive(undefined, error as Error);
      }
    } finally {
      if (generation === this.generation) {
        clearTimeout(this.slowTimer);
        this.slow = false;
        this.loading = false;
      }
    }
  }

  private receive(event?: ChatEvent, error?: Error): void {
    if (error || event?.type === 'end') {
      this.problem = error ? friendlyError(error, '无法同步对话，请重试。') : '对话更新已结束，可以重新读取。';
      this.canWrite = false;
      this.promptReady = false;
      this.closeQueueEdit();
      return;
    }
    if (event?.sessionId && event.sessionId !== this.sessionId) {
      return;
    }
    if (event?.commands !== undefined) {
      this.commands = event.commands ?? [];
    }
    if (event?.contextUsage !== undefined) {
      this.liveContext = event.contextUsage ?? undefined;
    }
    if (event?.page) {
      this.windowVersion++;
      this.rememberPromptEpoch(event.page.epoch);
      this.loadingOlder = false;
      this.work = event.page;
      this.submissions = event.page.submissions ?? [];
      this.updateQueue(event.queuedMessages === undefined ? event.page : event, true);
      if (!event.currentRequests) {
        this.requestMarker = undefined;
        this.requestItems = undefined;
      }
      if (this.follow) {
        this.timeline.reset(event.page, event.fence);
      } else {
        this.timeline.refreshTail(event.page, event.fence);
      }
    } else if (event?.batch) {
      if (!this.timeline.apply(event.batch, event.fence)) {
        return;
      }
      if (event.batch.items.length || event.batch.removedItemIds.length || event.batch.submissions?.length) {
        this.work = event;
      } else {
        this.work = { working: event.working ?? this.work.working,
          latestTurn: event.latestTurn === undefined ? this.work.latestTurn : event.latestTurn,
          actionablePromptIds: event.actionablePromptIds ?? this.work.actionablePromptIds };
      }
      this.submissions = event.batch.submissions ?? this.submissions;
      this.updateQueue(event, false);
    } else {
      this.timeline.trackFence(event?.fence);
    }
    if (!this.readOnly && event?.currentRequests) {
      this.observeRequests(event.currentRequests);
    }
    this.renderTimeline(true);
  }

  private observeRequests(marker: CurrentRequestsMarker): void {
    const prior = this.requestMarker;
    if (marker.sessionId !== this.sessionId || marker.contract !== CURRENT_REQUESTS ||
      prior?.version === marker.version || (prior?.publisher === marker.publisher && marker.revision <= prior.revision)) {
      return;
    }
    this.requestMarker = marker;
    this.requestItems = undefined;
    this.promptReady = false;
    clearTimeout(this.requestTimer);
    this.loadRequests(marker, true);
  }

  private async loadRequests(marker: CurrentRequestsMarker, retry: boolean): Promise<void> {
    const generation = this.generation;
    const active = (): boolean => this.visible && this.online && generation === this.generation &&
      this.requestMarker?.version === marker.version;
    try {
      const pending = await this.service!.rpcFor(this.hostId).readCurrentRequests(marker, active);
      if (pending && active()) {
        this.requestMarker = pending.marker;
        this.requestItems = pending.items;
        this.setPrompts(this.requestItems);
      }
    } catch {
      if (active() && retry) {
        this.requestTimer = setTimeout(() => {
          if (active()) {
            this.loadRequests(marker, false);
          }
        }, 1600);
      } else if (active()) {
        this.promptProblem = '暂时无法核对待处理请求。请刷新对话。';
      }
    }
  }

  private setPrompts(items: ChatItem[]): void {
    this.prompts = items.filter(item =>
      item.revision > (this.settledPrompts.get(item.itemId) ?? 0) &&
      (this.work.actionablePromptIds?.includes(item.itemId) ?? true));
    this.promptReady = true;
    if (!this.prompts.length) {
      this.promptOpen = false;
    }
  }

  private rememberPromptEpoch(epoch: string): void {
    if (this.journalEpoch !== epoch) {
      this.journalEpoch = epoch;
      this.settledPrompts.clear();
    }
  }

  private updateWork(items: ChatItem[]): void {
    const latest = latestChatTurn(items, this.work);
    this.working = this.work.working ?? (latest ? latest.turn.state === 'running' : this.hostWorking);
    this.interrupted = latest?.turn.state === 'interrupted';
    this.stopTurnId = latest?.turn.state === 'running' ? latest.turn.turnId : '';
    this.continueTurnId = interruptedTurnToContinue(items, latest, this.submissions);
    if (this.continueTurnId && this.continueRequested && this.continueRequested !== this.continueTurnId) {
      this.continueRequested = '';
    }
    if (!this.requestMarker) {
      this.setPrompts(legacyPendingPrompts(items, this.work));
    } else if (this.requestItems) {
      this.setPrompts(this.requestItems);
    }
  }

  private async respond(item: ChatItem, option?: string, answers?: QuestionAnswer[]): Promise<void> {
    const kind = item.body.kind;
    if (this.readOnly || !this.online || !this.canWrite || !this.promptReady || this.promptBusy ||
      !this.prompts.some(prompt => prompt.itemId === item.itemId && prompt.revision === item.revision) ||
      (kind === 'approval' && !item.body.options?.some(choice => choice.id === option))) {
      return;
    }
    const generation = this.generation;
    this.promptProblem = '';
    this.promptBusy = true;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const structured = answers && this.capabilities?.includes(QUESTION_ANSWERS);
      const selected = answers && !structured ? legacyQuestionAnswer(item.body, answers) : option;
      if (!structured && (!selected || selected.length > 1024)) {
        this.promptProblem = '这台电脑暂时无法接收这份回答。请缩短文字或更新桌面 Orca。';
        return;
      }
      const result = await rpc.respondToPrompt(this.sessionId, this.timeline.fence, kind, item.itemId, item.revision,
        selected, structured ? answers : undefined);
      if (generation !== this.generation) {
        return;
      }
      this.timeline.trackFence(result?.fence);
      if (result?.ok && result.value?.itemId === item.itemId && result.value.revision >= item.revision &&
        result.value.resolution?.state === 'resolved') {
        this.settledPrompts.set(item.itemId, item.revision);
        this.setPrompts(this.prompts.filter(prompt => prompt.itemId !== item.itemId || prompt.revision > item.revision));
      } else {
        await this.load();
        this.promptProblem = '电脑未接受这次答复。请检查请求是否已在其他设备处理。';
      }
    } catch (error) {
      if (generation === this.generation) {
        await this.load();
        this.promptProblem = error instanceof RpcError && ['timeout', 'disconnected'].includes(error.code) ?
          '尚未收到电脑确认。请先查看最新请求状态。' : friendlyError(error as Error, '电脑未能处理这次答复。');
      }
    } finally {
      this.promptBusy = false;
    }
  }

  private canStopWork(): boolean {
    return this.online && this.canWrite && !this.workBusy &&
      (!!this.stopTurnId || this.capabilities?.includes(CONVERSATION_STOP) === true);
  }

  private async stopWork(): Promise<void> {
    if (!this.canStopWork() || !(this.working || this.hostWorking || this.draft.submitting)) {
      return;
    }
    const generation = this.generation;
    this.workBusy = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).cancelChat(this.sessionId, this.timeline.fence,
        this.stopTurnId || undefined);
      if (generation === this.generation) {
        this.timeline.trackFence(result?.fence);
        if (result?.ok !== true) {
          this.sendProblem = '电脑未停止这次任务。请刷新后查看状态。';
        }
      }
    } catch (error) {
      if (generation === this.generation) {
        this.sendProblem = friendlyError(error as Error, '尚未确认是否已停止，请检查对话状态。');
      }
    } finally {
      this.workBusy = false;
    }
  }

  private async continueWork(): Promise<void> {
    const turn = this.continueTurnId;
    if (!turn || this.continueRequested === turn || !this.canWrite || this.workBusy ||
      this.working || this.hostWorking || !this.capabilities?.includes(PHONE_CONTINUE)) {
      return;
    }
    const generation = this.generation;
    this.workBusy = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).continueChat(this.sessionId, turn);
      if (generation === this.generation) {
        if (result?.outcome === 'continued' || result?.outcome === 'pending') {
          this.continueRequested = turn;
        } else if (result?.outcome === 'unknown') {
          this.continueRequested = turn;
          this.sendProblem = '电脑正在确认续接结果。请查看对话状态。';
        } else {
          this.sendProblem = '电脑当前无法续接这次任务。';
        }
      }
    } catch (error) {
      if (generation === this.generation) {
        this.sendProblem = friendlyError(error as Error, '未确认任务是否已续接。');
      }
    } finally {
      this.workBusy = false;
    }
  }

  private renderTimeline(scroll: boolean): void {
    const ordered = this.timeline.ordered();
    const next = new Map<string, TranscriptMessage>();
    let previousKind = '';
    for (const item of ordered) {
      const cached = this.messages.get(item.itemId);
      const sections = cached?.item === item ? cached.sections : chatSections(item.body);
      if (sections.length) {
        const gap = transcriptGap(previousKind, sections[0].kind);
        next.set(item.itemId, cached?.item === item && cached.gap === gap ? cached : { item, sections, gap });
        previousKind = sections[sections.length - 1].kind;
      }
    }
    this.messages = next;
    this.rows.replace(Array.from(next.values()));
    this.messageCount = next.size;
    this.updateContext(ordered);
    if (!this.readOnly) {
      this.updateWork(ordered);
    }
    this.hasOlder = this.timeline.olderCursor !== undefined;
    this.canWrite = !this.readOnly && this.timeline.fence > 0;
    this.settlePublishedSend();
    if (scroll) {
      this.scheduleBottom();
    }
  }

  private updateContext(items: ChatItem[] = this.timeline.ordered()): void {
    let usage = this.chatOptions?.contextUsage?.current;
    for (const item of items) {
      if (item.body.kind === 'status' && item.body.contextClear) {
        usage = undefined;
      }
      const next = item.body.kind === 'turn' ? item.body.contextUsage : item.body.turnLifecycle?.contextUsage;
      if (next) {
        usage = mergeChatContext(usage, next);
      }
    }
    if (this.liveContext) {
      usage = mergeChatContext(usage, this.liveContext);
    }
    this.contextText = chatContextLabel(usage);
  }

  private async loadChatOptions(generation: number): Promise<void> {
    const rpc = this.service!.rpcFor(this.hostId);
    const replies = await Promise.all([
      rpc.readChatOptions(this.sessionId).catch(() => undefined),
      rpc.status().catch(() => undefined)
    ]);
    if (generation !== this.generation) {
      return;
    }
    if (replies[0]) {
      this.chatOptions = replies[0];
    }
    if (replies[1]) {
      const capabilities = replies[1].capabilities ?? [];
      this.capabilities = capabilities;
      this.phoneAttachments = capabilities.includes('agent-session.attachments.phone.v1');
      this.permissionModes = capabilities.includes('agent-session.permission-modes.v1');
      this.permissionOwn = capabilities.includes('agent-session.permission-own.v1');
      if (this.draft.pendingSend && !this.draft.busy) {
        this.checkSend();
      }
    }
    if (this.slashOpen) {
      this.loadCommands();
    }
    this.updateContext();
  }

  private async setChatOption(key: string, value: string): Promise<boolean> {
    if (!this.online || !this.canWrite || this.draft.busy || this.changingOption ||
      this.draft.pendingSend || this.draft.pendingCommand) {
      return false;
    }
    const generation = this.generation;
    const version = this.windowVersion;
    this.changingOption = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).setChatOption(this.sessionId, this.timeline.fence, key, value);
      if (generation !== this.generation) {
        return false;
      }
      if (version === this.windowVersion) {
        this.timeline.trackFence(result.fence);
      }
      if (result.ok) {
        await this.loadChatOptions(generation);
        return true;
      } else {
        this.sendProblem = chatRefusalMessage(result.refusal?.code);
        if (result.refusal?.code === 'agent_session_checkpoint_stale') {
          await this.load();
        }
      }
    } catch (error) {
      if (this.visible) {
        this.sendProblem = friendlyError(error as Error, '切换失败，请重试。');
      }
    } finally {
      this.changingOption = false;
    }
    return false;
  }

  private canReadUsage(): boolean {
    return this.chatOptions?.accountUsage === true && this.capabilities?.includes(CHAT_ACCOUNT_USAGE) === true;
  }

  private effortChoices(): ChatOptionChoice[] {
    const model = this.chatOptions?.models.find(row => row.id === this.chatOptions?.current.model);
    return (model?.efforts ?? []).concat(model?.chatEfforts ?? []);
  }

  private slashChoices(): SlashCommand[] {
    const choices: SlashCommand[] = [];
    if (this.chatOptions?.models.length) {
      choices.push({ name: 'model', kind: 'command', description: '选择会话模型' });
    }
    if (this.effortChoices().length) {
      choices.push({ name: 'effort', kind: 'command', description: '选择思考强度' });
    }
    if (this.chatOptions?.current.interactionMode) {
      choices.push({ name: 'plan', kind: 'command', description: '切换到计划模式' });
      choices.push({ name: 'default', kind: 'command', description: '切换到执行模式' });
    }
    if (this.canReadUsage()) {
      choices.push({ name: 'usage', kind: 'command', description: '查看当前会话的账号用量' });
    }
    if (this.chatOptions?.conversationCommands?.includes('compact')) {
      choices.push({ name: 'compact', kind: 'command', description: '压缩会话上下文',
        argumentHint: this.chatOptions.compactInstructions ? '可选说明' : undefined });
    }
    if (this.chatOptions?.conversationCommands?.includes('clear')) {
      choices.push({ name: 'clear', kind: 'command', description: '清空会话上下文' });
      if (this.agent === 'codex' || this.agent === 'antigravity') {
        choices.push({ name: 'new', kind: 'command', description: '开始新的上下文' });
      }
    }
    const owned = ['model', 'effort', 'usage', 'clear', 'compact', 'new', 'plan', 'default', 'mcp'];
    for (const command of this.commands) {
      const name = command.name.replace(/^\//, '');
      if (!/^[a-zA-Z0-9_-]+$/.test(name) || owned.includes(name) || choices.some(entry => entry.name === name)) {
        continue;
      }
      choices.push({ name, kind: command.kind, description: command.description, argumentHint: command.argumentHint });
    }
    const query = composerToken(this.draft.text)?.query ?? '';
    return choices.filter(choice => choice.name.toLowerCase().includes(query)).slice(0, 8);
  }

  private async loadCommands(attempt: number = 0): Promise<void> {
    const request = ++this.commandRequest;
    if (this.readOnly || !this.online || !this.visible || !this.slashOpen) {
      return;
    }
    this.commandsLoading = true;
    try {
      const reply = await this.service!.rpcFor(this.hostId).chatCommands(this.sessionId);
      if (request !== this.commandRequest || !this.slashOpen) {
        return;
      }
      if (reply.commands) {
        this.commands = reply.commands;
      }
      if (reply.commandsPending && attempt < 3) {
        this.commandTimer = setTimeout(() => {
          if (request === this.commandRequest && this.slashOpen) {
            this.loadCommands(attempt + 1);
          }
        }, 700);
      }
    } catch (_) {
      // Older hosts can still publish a catalog in the chat stream or provide session options.
    } finally {
      if (request === this.commandRequest) {
        this.commandsLoading = false;
      }
    }
  }

  private openCommandMenu(): void {
    if (this.readOnly || !this.online || this.slashOpen) {
      return;
    }
    this.slashOpen = true;
    this.loadCommands();
  }

  private closeCommandMenu(): void {
    this.slashOpen = false;
    this.commandRequest++;
    clearTimeout(this.commandTimer);
    this.commandsLoading = false;
  }

  private canInsertSlash(): boolean {
    return !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand &&
      (!this.draft.text.trim() || composerToken(this.draft.text)?.kind === 'slash');
  }

  private composerChanged(text: string): void {
    const token = composerToken(text);
    if (token?.kind === 'slash') {
      this.openCommandMenu();
    } else if (this.slashOpen) {
      this.closeCommandMenu();
    }
    clearTimeout(this.fileTimer);
    const request = ++this.fileRequest;
    this.fileMatches = [];
    if (token?.kind === 'file' && this.worktreeId && this.online) {
      this.fileTimer = setTimeout(() => {
        this.service!.rpcFor(this.hostId).workspace.searchFiles('id:' + this.worktreeId, token.query).then(paths => {
          if (this.visible && this.online && request === this.fileRequest) {
            this.fileMatches = paths;
          }
        }).catch(() => {});
      }, 220);
    }
  }

  private useSlash(command: SlashCommand): void {
    if (this.canInsertSlash()) {
      this.draft.text = '/' + command.name + (command.argumentHint ? ' ' : '');
      this.closeCommandMenu();
    }
  }

  private async insertFileReference(path: string): Promise<void> {
    const text = this.draft.text;
    const token = composerToken(text);
    const request = this.fileRequest;
    if (token?.kind !== 'file' || !this.worktreeId || !this.online || this.draft.busy || this.draft.pendingSend ||
      this.draft.pendingCommand) {
      return;
    }
    try {
      const exists = await this.service!.rpcFor(this.hostId).workspace.fileExists('id:' + this.worktreeId, path);
      if (!this.visible || request !== this.fileRequest || text !== this.draft.text) {
        return;
      }
      if (exists) {
        this.draft.text = text.slice(0, token.start) + workspaceReference(path) + ' ';
        this.fileMatches = [];
      } else {
        this.sendProblem = '电脑找不到该工作区文件。';
      }
    } catch (error) {
      if (this.visible && request === this.fileRequest) {
        this.sendProblem = friendlyError(error as Error, '无法核对文件引用。');
      }
    }
  }

  private async chooseOption(key: string, value: string): Promise<void> {
    const text = this.draft.text;
    if (await this.setChatOption(key, value)) {
      this.optionOpen = false;
      if (text === this.draft.text && commandInput(text)?.name === key) {
        this.draft.text = '';
      }
    }
  }

  private async handleCommand(text: string): Promise<boolean> {
    const input = commandInput(text);
    if (!input) {
      return false;
    }
    const name = input.name === 'new' && (this.agent === 'codex' || this.agent === 'antigravity') ? 'clear' : input.name;
    if (!['model', 'effort', 'plan', 'default', 'usage', 'clear', 'compact'].includes(name)) {
      return false;
    }
    this.slashOpen = false;
    this.sendProblem = '';
    if (this.draft.attachments.length) {
      this.sendProblem = '请移除附件后再执行此命令。';
      return true;
    }
    if (name === 'usage') {
      if (this.canReadUsage() && !input.argument) {
        this.draft.text = '';
        this.usageOpen = true;
      } else {
        this.sendProblem = '此会话暂未开放账号用量，或命令包含额外参数。';
      }
    } else if (name === 'model' || name === 'effort') {
      const choices: ChatOptionChoice[] = name === 'model' ?
        (this.chatOptions?.models ?? []).map((model): ChatOptionChoice => ({ value: model.id, label: model.label })) :
        this.effortChoices();
      if (!choices.length) {
        this.sendProblem = '电脑未提供这个会话的选项。';
      } else if (input.argument) {
        const argument = input.argument.toLowerCase();
        const choice = choices.find(row => row.value.toLowerCase() === argument || row.label.toLowerCase() === argument);
        if (!choice) {
          this.sendProblem = '电脑的会话选项中没有这个值。';
        } else {
          await this.chooseOption(name, choice.value);
        }
      } else {
        this.optionKind = name;
        this.optionOpen = true;
      }
    } else if (name === 'plan' || name === 'default') {
      if (this.chatOptions?.current.interactionMode && !input.argument) {
        if (await this.setChatOption('interactionMode', name) && this.draft.text === text) {
          this.draft.text = '';
        }
      } else {
        this.sendProblem = '此会话暂未开放模式切换，或命令包含额外参数。';
      }
    } else {
      if (!this.chatOptions?.conversationCommands?.includes(name)) {
        this.sendProblem = '电脑暂未开放此会话命令。';
      } else if (input.argument && (name !== 'compact' || !this.chatOptions.compactInstructions)) {
        this.sendProblem = '这个命令不接受附加参数。';
      } else {
        const queue = name === 'compact' && this.queueWhileBusy() && this.capabilities?.includes(QUEUED_COMMANDS);
        if ((this.working || this.hostWorking || this.prompts.length) && !queue) {
          this.sendProblem = '请先等待当前任务或处理待答请求。';
        } else {
          const rpc = this.service!.rpcFor(this.hostId);
          const command = rpc.prepareConversationCommand(this.sessionId, this.timeline.fence, name,
            input.argument || undefined, queue === true);
          await this.submitCommand(command);
        }
      }
    }
    return true;
  }

  private async submitCommand(command: ConversationCommand): Promise<void> {
    if (this.draft.busy || !this.online || !this.canWrite || command.envelope.sessionId !== this.sessionId) {
      return;
    }
    const retry = this.draft.pendingCommand !== undefined;
    const epoch = this.connectionEpoch;
    this.draft.pendingCommand = command;
    this.draft.busy = true;
    this.draft.sending = true;
    try {
      const result = await this.service!.rpcFor(this.hostId).conversationCommand(command);
      const code = result.refusal?.code;
      if (result.value?.state === 'unknown' || code === 'agent_session_operation_unknown' ||
        code === 'agent_session_operation_in_progress' || (retry && code === 'agent_session_operation_expired')) {
        this.sendProblem = '电脑尚未确认会话命令。';
        return;
      }
      this.draft.pendingCommand = undefined;
      if (result.ok && result.value?.state === 'completed' && !result.value.error) {
        this.draft.text = '';
        this.sendProblem = '';
        if (this.visible && epoch === this.connectionEpoch && result.value.replacementSessionId) {
          this.onReplace(result.value.replacementSessionId);
        }
      } else {
        this.sendProblem = result.value?.error ? 'Agent 未完成此会话命令。' : chatRefusalMessage(code);
      }
    } catch (error) {
      if (!this.deliveryUncertain(error as Error)) {
        this.draft.pendingCommand = undefined;
      }
      this.sendProblem = sendError(error as Error, '无法执行会话命令。');
    } finally {
      this.draft.busy = false;
      this.draft.sending = false;
    }
  }

  private async pickAttachments(images: boolean): Promise<void> {
    if (!this.online || !this.phoneAttachments || this.draft.busy || this.picking || this.dictating ||
      (images && this.chatOptions?.acceptsImages === false)) {
      return;
    }
    const limit = MAX_DRAFT_ATTACHMENTS - this.draft.attachments.length;
    if (limit <= 0) {
      this.sendProblem = '最多可添加 20 个附件。';
      return;
    }
    this.picking = true;
    this.sendProblem = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const picked = await pickChatAttachments(context, images, limit);
      if (this.visible) {
        const existing = new Set(this.draft.attachments.map(item => item.uri));
        picked.forEach(item => {
          if (!existing.has(item.uri)) {
            this.draft.attachments = [...this.draft.attachments, item];
            existing.add(item.uri);
          }
        });
      }
    } catch {
      if (this.visible) {
        this.sendProblem = '无法打开附件选择器，请重试。';
      }
    } finally {
      this.picking = false;
    }
  }

  private toggleDictation(): void {
    if (this.dictating) {
      this.dictation.finish();
      return;
    }
    this.dictating = true;
    this.sendProblem = '';
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.dictation.start(context, (text: string) => {
      if (this.visible) {
        this.draft.text = this.draft.text.trimEnd() ? this.draft.text.trimEnd() + ' ' + text : text;
      }
    }, () => {
      this.dictating = false;
    }, (message: string) => {
      if (this.visible) {
        this.dictating = false;
        this.sendProblem = message;
      }
    }).catch(() => {
      this.dictating = false;
    });
  }

  private async older(): Promise<void> {
    const cursor = this.timeline.olderCursor;
    if (!cursor || this.loadingOlder || !this.online) {
      return;
    }
    const generation = this.generation;
    const version = this.windowVersion;
    this.historyProblem = '';
    this.loadingOlder = true;
    this.tail.pause();
    this.follow = false;
    try {
      const result = await this.service!.rpcFor(this.hostId).readChat({ sessionId: this.sessionId, direction: 'before', cursor, limit: 50 });
      if (generation !== this.generation || version !== this.windowVersion) {
        return;
      }
      if (!result.ok || !this.timeline.prepend(result.page)) {
        this.historyExpired = true;
        this.historyProblem = '电脑上的历史窗口已更新，可重新读取。';
      } else {
        this.renderTimeline(false);
      }
    } catch (error) {
      if (generation === this.generation && version === this.windowVersion) {
        this.historyProblem = friendlyError(error as Error, '无法加载更早消息，请重试。');
      }
    } finally {
      if (generation === this.generation && version === this.windowVersion) {
        this.loadingOlder = false;
      }
    }
  }

  private scheduleBottom(): void {
    this.tail.schedule(() => {
      if (this.visible) {
        this.scroller.scrollEdge(Edge.Bottom, { velocity: 2300 });
      }
    });
  }

  private bottom(): void {
    this.tail.resume();
    this.follow = true;
    this.scheduleBottom();
  }

  private async transferAttachment(rpc: RuntimeRpc, item: ChatDraftAttachment, active: () => boolean): Promise<void> {
    if (item.transfer.phase === 'ready') {
      return;
    }
    const present = (): boolean => this.draft.attachments.some(attachment => attachment.uri === item.uri);
    if (!present()) {
      return;
    }
    this.draft.transfer(item.uri, 'uploading');
    try {
      const stored = await uploadPickedChatAttachment(rpc, this.sessionId, item, () => active() && present(),
        (received, total) => this.draft.transfer(item.uri, 'uploading', total ? Math.floor(received * 100 / total) : 99));
      this.draft.transfer(item.uri, 'ready', 100, stored);
    } catch (error) {
      this.draft.transfer(item.uri, active() ? 'failed' : 'queued');
      if (present() || !active()) {
        throw error as Error;
      }
    }
  }

  private async retryAttachment(item: ChatDraftAttachment): Promise<void> {
    if (!this.online || !this.phoneAttachments || this.draft.busy || this.picking || this.dictating ||
      item.transfer.phase !== 'failed') {
      return;
    }
    const epoch = this.connectionEpoch;
    this.draft.busy = true;
    this.sendProblem = '';
    try {
      await this.transferAttachment(this.service!.rpcFor(this.hostId), item,
        () => this.visible && this.online && this.connectionEpoch === epoch);
    } catch (error) {
      if (this.visible) {
        this.sendProblem = friendlyError(error as Error, '附件上传失败，可点重试。');
      }
    } finally {
      this.draft.busy = false;
    }
  }

  private queueAvailable(): boolean {
    return this.capabilities?.includes(CHAT_QUEUE) === true;
  }

  private queueWhileBusy(): boolean {
    return this.queueAvailable() && (this.working || this.hostWorking || this.queued.length > 0) &&
      this.prompts.length === 0;
  }

  private updateQueue(publication: QueuePublication, snapshot: boolean): void {
    if (publication.queuedMessages !== undefined || snapshot) {
      this.queued = (publication.queuedMessages ?? []).slice().sort((a, b) => a.position - b.position);
      this.queuePaused = !!publication.queuePause;
    }
    const edit = this.editing;
    if (edit && !this.queued.some(message => message.messageId === edit.messageId)) {
      this.queueProblem = '这条消息已离开队列。编辑文字仍可复制。';
      this.closeQueueEdit(false);
    }
  }

  private async queueAction(method: string, messageId?: string, beforeMessageId?: string | null): Promise<boolean> {
    if (!this.online || !this.canWrite || this.queueBusy || !this.visible) {
      return false;
    }
    const epoch = this.connectionEpoch;
    const editing = method === 'agentSession.queuedMessageUpdate' ? this.editing : undefined;
    this.queueBusy = true;
    this.queueProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).writeQueue(this.sessionId, this.timeline.fence,
        method, messageId, beforeMessageId, editing, editing ? this.queueText.trimEnd() : undefined);
      if (!this.visible || !this.online || this.connectionEpoch !== epoch) {
        return false;
      }
      this.timeline.trackFence(result.fence);
      if (!result.ok) {
        this.queueProblem = chatRefusalMessage(result.refusal?.code);
        return false;
      }
      if (result.value?.disposition === 'dispatched') {
        this.queueProblem = '电脑已开始处理这条消息。';
      } else if (result.value?.status === 'changed' || result.value?.status === 'stale' ||
        result.value?.status === 'gone' || result.value?.status === 'not-editable') {
        this.queueProblem = '电脑上的队列已变化，请核对最新队列。';
        return false;
      }
      return true;
    } catch (error) {
      this.queueProblem = sendError(error as Error, '电脑无法完成队列操作。');
      return false;
    } finally {
      this.queueBusy = false;
    }
  }

  private async startQueueEdit(message: QueuedMessage): Promise<void> {
    if (!this.online || !this.canWrite || this.queueBusy || this.editing || !this.capabilities?.includes(QUEUE_EDIT)) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const edit = rpc.prepareQueueEdit(this.sessionId, message);
    if (!edit) {
      return;
    }
    const generation = this.generation;
    this.queueBusy = true;
    try {
      const lease = await rpc.holdQueueEdit(this.sessionId, edit, 'acquire');
      if (lease.status !== 'held') {
        this.queueProblem = '消息已变化或在其他设备上编辑。';
      } else if (!this.visible || generation !== this.generation) {
        await rpc.holdQueueEdit(this.sessionId, edit, 'release').catch(() => {});
      } else {
        this.editing = edit;
        this.queueText = edit.originalText;
        this.queueProblem = '';
        this.renewQueueEdit(rpc, edit, lease.remainingMs);
      }
    } catch (error) {
      this.queueProblem = friendlyError(error as Error, '无法打开队列编辑。');
    } finally {
      this.queueBusy = false;
    }
  }

  private renewQueueEdit(rpc: RuntimeRpc, edit: QueueEdit, remainingMs?: number): void {
    this.queueLeaseTimer = setTimeout(async () => {
      if (this.editing?.editId !== edit.editId) {
        return;
      }
      const lease = await rpc.holdQueueEdit(this.sessionId, edit, 'renew').catch(() => undefined);
      if (this.editing?.editId !== edit.editId) {
        return;
      }
      if (lease?.status === 'held') {
        this.renewQueueEdit(rpc, edit, lease.remainingMs);
      } else {
        this.queueProblem = '队列编辑已失效。编辑文字仍可复制。';
        this.closeQueueEdit(false);
      }
    }, Math.max(500, Math.floor((remainingMs ?? 8000) / 2)));
  }

  private closeQueueEdit(clearText: boolean = true): void {
    clearTimeout(this.queueLeaseTimer);
    const edit = this.editing;
    this.editing = undefined;
    if (clearText) {
      this.queueText = '';
    }
    if (edit && this.online) {
      try {
        this.service!.rpcFor(this.hostId).holdQueueEdit(this.sessionId, edit, 'release').catch(() => {});
      } catch (_) {
        // The old hold expires on the host if its connection has closed.
      }
    }
  }

  private async saveQueueEdit(): Promise<void> {
    if (this.editing && this.queueText.trim() &&
      await this.queueAction('agentSession.queuedMessageUpdate', this.editing.messageId)) {
      this.closeQueueEdit();
    }
  }

  private settleSend(message: ChatSendParams): void {
    if (this.draft.pendingSend?.envelope.clientOperationId === message.envelope.clientOperationId) {
      this.draft.pendingSend = undefined;
      this.draft.text = '';
      this.draft.attachments = [];
      this.scheduleBottom();
    }
  }

  private settlePublishedSend(): boolean {
    const message = this.draft.pendingSend;
    if (!message || this.draft.busy || message.envelope.sessionId !== this.sessionId) {
      return false;
    }
    const id = message.envelope.clientOperationId;
    const submission = this.submissions.find(state => state.clientMessageId === id || state.queuedMessageId === id);
    if (!submission && !this.queued.some(card => card.messageId === id)) {
      return false;
    }
    this.settleSend(message);
    this.sendProblem = submission?.dispatchState === 'rejected' ? '电脑记录了这次发送，但 Agent 未接收。' :
      submission?.dispatchState === 'unknown' ? '电脑已记录这次发送，Agent 接收状态仍待确认。' : '';
    return true;
  }

  private async checkSend(retry: boolean = false): Promise<void> {
    const pending = this.draft.pendingSend;
    if (!pending || this.draft.busy || !this.online || pending.envelope.sessionId !== this.sessionId ||
      this.settlePublishedSend()) {
      return;
    }
    const draft = this.draft;
    const epoch = this.connectionEpoch;
    this.draft.busy = true;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (this.capabilities?.includes(SEND_RECORDED)) {
        const answer = await rpc.chatSendRecorded(this.sessionId, pending.envelope.clientOperationId);
        if (answer.recorded) {
          this.settleSend(pending);
          this.sendProblem = '电脑已记录这次请求。请在对话或队列中查看状态。';
          return;
        }
      }
      if (retry && this.visible && this.online && this.connectionEpoch === epoch && this.canWrite) {
        await this.submitChat(rpc, pending, true);
      } else {
        this.sendProblem = '暂未查到发送结果。重试将沿用原请求。';
      }
    } catch (error) {
      this.sendProblem = sendError(error as Error, '暂时无法核对发送结果。');
    } finally {
      draft.busy = false;
      this.settlePublishedSend();
    }
  }

  private deliveryUncertain(error: Error): boolean {
    return !(error instanceof RpcError) || error.code === 'timeout' || error.code === 'disconnected' ||
      error.code === 'protocol' || error.code === 'internal' || error.code === 'internal_error' ||
      error.code === 'rpc_error';
  }

  private async submitChat(rpc: RuntimeRpc, message: ChatSendParams, replay: boolean): Promise<void> {
    const version = this.windowVersion;
    const epoch = this.connectionEpoch;
    this.draft.pendingSend = message;
    this.draft.submitting = true;
    this.draft.sending = true;
    try {
      const result = await rpc.sendChat(message);
      if (version === this.windowVersion && this.visible && this.online && this.connectionEpoch === epoch) {
        this.timeline.trackFence(result.fence);
      }
      if (result.ok) {
        this.settleSend(message);
        this.sendProblem = '';
      } else {
        const code = result.refusal?.code;
        const uncertain = !code || code === 'agent_session_operation_unknown' ||
          code === 'agent_session_operation_in_progress' || (replay && code === 'agent_session_operation_expired');
        if (!uncertain) {
          this.draft.pendingSend = undefined;
        }
        this.sendProblem = chatRefusalMessage(code);
        if (code === 'agent_session_checkpoint_stale' && this.visible && this.online) {
          await this.load();
        }
      }
    } catch (error) {
      if (!this.deliveryUncertain(error as Error)) {
        this.draft.pendingSend = undefined;
      }
      this.sendProblem = sendError(error as Error, '电脑拒绝了发送，草稿已保留。');
    } finally {
      this.draft.sending = false;
      this.draft.submitting = false;
    }
  }

  private async send(): Promise<void> {
    if (this.readOnly || !this.online || !this.canWrite || this.draft.busy || this.picking || this.dictating ||
      this.changingOption || this.draft.pendingSend || this.draft.pendingCommand ||
      (!this.draft.text.trim() && this.draft.attachments.length === 0)) {
      return;
    }
    const text = this.draft.text;
    if (await this.handleCommand(text)) {
      return;
    }
    if (this.draft.busy || this.draft.text !== text || !this.online || !this.canWrite || !this.visible) {
      return;
    }
    const epoch = this.connectionEpoch;
    this.draft.busy = true;
    this.draft.sending = true;
    this.sendProblem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const active = (): boolean => this.visible && this.online && this.connectionEpoch === epoch;
      for (const item of this.draft.attachments) {
        if (!active()) {
          return;
        }
        await this.transferAttachment(rpc, item, active);
      }
      if (!active() || (!text.trim() && this.draft.attachments.length === 0)) {
        return;
      }
      const images: string[] = [];
      const files: string[] = [];
      for (const item of this.draft.attachments) {
        const stored = item.transfer.uploaded;
        if (stored) {
          (item.image ? images : files).push(stored.path);
        }
      }
      const message = rpc.prepareChatMessage(this.sessionId, this.timeline.fence, text, images, files, this.queueWhileBusy());
      await this.submitChat(rpc, message, false);
    } catch (error) {
      if (this.visible) {
        this.sendProblem = friendlyError(error as Error, '未能准备好消息或附件，草稿已保留。');
      }
    } finally {
      this.draft.sending = false;
      this.draft.busy = false;
      this.settlePublishedSend();
    }
  }

  @Builder
  promptSheet() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.promptProblem) {
          Text(this.promptProblem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        ForEach(this.prompts, (item: ChatItem) => {
          ChatPromptCard({ item, canRespond: this.online && this.canWrite && this.promptReady && !this.promptBusy,
            onDecision: (item: ChatItem, option: string) => this.respond(item, option),
            onAnswer: (item: ChatItem, answers: QuestionAnswer[]) => this.respond(item, undefined, answers) })
        }, (item: ChatItem) => item.itemId + ':' + item.revision.toString())
      }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  @Builder
  queueSheet() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.queueProblem) {
          Notice({ title: this.queueProblem, action: this.online ? '刷新' : '', onAction: () => this.load() })
        }
        if (this.queuePaused && this.queued.length) {
          Button('恢复自动发送').enabled(this.online && this.canWrite && !this.queueBusy && !this.editing)
            .onClick(() => this.queueAction('agentSession.queuedMessagesResume'))
        }
        if (!this.queued.length) {
          Text('待发队列为空').fontColor($r('app.color.orca_muted'))
        }
        ForEach(this.queued, (message: QueuedMessage, index: number) => {
          Column({ space: 6 }) {
            Text(queuedText(message)).fontSize(14).fontColor($r('app.color.orca_ink'))
              .copyOption(CopyOptions.LocalDevice)
            if (message.paused || message.state === 'returned') {
              Text('等待手动处理').fontSize(12).fontColor($r('app.color.orca_muted'))
            }
            Flex({ wrap: FlexWrap.Wrap }) {
              Button('立即发送').margin(4).enabled(this.online && this.canWrite && !this.queueBusy && !this.editing)
                .onClick(() => this.queueAction('agentSession.queuedMessageSend', message.messageId))
              if (this.capabilities?.includes(QUEUE_EDIT) && editableQueueText(message) !== undefined && !message.steers) {
                Button('编辑').margin(4).enabled(this.online && this.canWrite && !this.queueBusy && !this.editing)
                  .onClick(() => this.startQueueEdit(message))
              }
              if (this.capabilities?.includes(QUEUE_REORDER) && index > 0) {
                Button('上移').margin(4).enabled(this.online && this.canWrite && !this.queueBusy && !this.editing)
                  .onClick(() => this.queueAction('agentSession.queuedMessageMove', message.messageId,
                    this.queued[index - 1]?.messageId))
              }
              Button('撤销').margin(4).enabled(this.online && this.canWrite && !this.queueBusy && !this.editing)
                .onClick(() => this.queueAction('agentSession.queuedMessageDelete', message.messageId))
            }
            if (this.editing?.messageId === message.messageId) {
              TextArea({ text: this.queueText, placeholder: '编辑待发消息' }).enabled(!this.queueBusy)
                .constraintSize({ minHeight: 80, maxHeight: 170 }).onChange(value => this.queueText = value)
              Row({ space: 8 }) {
                Button('保存').enabled(this.online && !this.queueBusy && !!this.queueText.trim())
                  .onClick(() => this.saveQueueEdit())
                Button('取消编辑').enabled(!this.queueBusy).onClick(() => this.closeQueueEdit())
              }
            }
          }.width('100%').alignItems(HorizontalAlign.Start).padding(8).borderRadius(8)
            .backgroundColor($r('app.color.orca_panel'))
        }, (message: QueuedMessage, index: number) => JSON.stringify([message.messageId, index, message.body, message.state, message.paused]))
        if (!this.editing && this.queueText) {
          Text(this.queueText).fontSize(14).fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
        }
      }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  @Builder
  completions() {
    if (this.slashOpen && this.online) {
      Scroll() {
        Column({ space: 3 }) {
          Row() {
            Text('快捷命令').fontSize(13).fontColor($r('app.color.orca_ink')).layoutWeight(1)
            Button('关闭', { type: ButtonType.Normal }).height(36).fontSize(12)
              .backgroundColor(Color.Transparent).onClick(() => this.closeCommandMenu())
          }.width('100%').padding({ left: 8, right: 4 })
          if (!this.canInsertSlash() && this.draft.text.trim()) {
            Text('发送草稿后可选择命令').fontSize(12).fontColor($r('app.color.orca_muted')).padding(6)
          }
          if (this.commandsLoading) {
            Text('正在读取命令…').fontSize(12).fontColor($r('app.color.orca_muted')).padding(6)
          }
          ForEach(this.slashChoices(), (command: SlashCommand) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                Text('/' + command.name).fontSize(14).fontColor($r('app.color.orca_ink'))
                Text(command.description ?? command.argumentHint ?? '').fontSize(12).fontColor($r('app.color.orca_muted'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              }.width('100%')
            }.width('100%').constraintSize({ minHeight: 38 }).padding({ left: 8, right: 8 })
              .backgroundColor(Color.Transparent).enabled(this.canInsertSlash()).onClick(() => this.useSlash(command))
          }, (command: SlashCommand) => command.name)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxWidth: 780, maxHeight: 132 })
        .backgroundColor($r('app.color.orca_panel')).borderRadius(8)
    } else if (this.fileMatches.length && this.online) {
      Scroll() {
        Column({ space: 3 }) {
          ForEach(this.fileMatches.slice(0, 6), (path: string) => {
            Button(path, { type: ButtonType.Normal }).height(38).width('100%').fontColor($r('app.color.orca_ink'))
              .backgroundColor(Color.Transparent).onClick(() => this.insertFileReference(path))
          }, (path: string) => path)
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 780, maxHeight: 132 })
        .backgroundColor($r('app.color.orca_panel')).borderRadius(8)
    }
  }

  @Builder
  optionSheet() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.optionKind === 'model') {
          ForEach(this.chatOptions?.models ?? [], (model: ChatModelChoice) => {
            Button(model.label || model.id).width('100%').enabled(!this.changingOption)
              .onClick(() => this.chooseOption('model', model.id))
          }, (model: ChatModelChoice) => model.id)
        } else {
          ForEach(this.effortChoices(), (choice: ChatOptionChoice) => {
            Button(choice.label || choice.value).width('100%').enabled(!this.changingOption)
              .onClick(() => this.chooseOption('effort', choice.value))
          }, (choice: ChatOptionChoice) => choice.value)
        }
      }.width('100%').padding(16)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  @Builder
  chatUsageSheet() {
    AccountUsageSheet({ service: this.service, hostId: this.hostId, sessionId: this.sessionId })
  }

  build() {
    Column({ space: 8 }) {
      if (this.problem && this.online) {
        Notice({ title: '对话同步失败', detail: this.problem, action: '重试', onAction: () => this.load() })
      }
      if (this.slow) {
        Notice({ title: '电脑响应较慢', action: '重试对话', onAction: () => this.load() })
      }
      Stack({ alignContent: Alignment.BottomEnd }) {
        List({ scroller: this.scroller }) {
          if (this.loading && this.messageCount === 0) {
            ListItem() { LoadingSkeleton({ label: '正在读取对话', chat: true }) }
          }
          if (this.hasOlder && this.online) {
            ListItem() {
              Button(this.loadingOlder ? '正在加载…' : this.historyProblem ? '重试读取历史' : '加载更早消息')
                .height(40).fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_soft_accent'))
                .enabled(!this.loadingOlder).onClick(() => this.historyExpired ? this.load() : this.older())
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            }
          }
          if (this.historyProblem) {
            ListItem() { Text(this.historyProblem).fontSize(13).fontColor($r('app.color.orca_danger')) }
          }
          if (this.messageCount === 0 && !this.loading && !this.problem) {
            ListItem() { Text('暂无消息').fontSize(14).fontColor($r('app.color.orca_muted')).padding(10) }
          }
          LazyForEach(this.rows, (message: DataRow<TranscriptMessage>) => {
            ListItem() {
              Row() {
                ChatMessage({ row: message, disclosures: this.disclosures,
                  conversation: detailKey(this.hostId, this.sessionId),
                  canOpenDiff: !!this.worktreeId && this.online, onDiff: this.onDiff })
              }.width('100%').justifyContent(FlexAlign.Center)
            }
          }, (message: DataRow<TranscriptMessage>) => message.key)
        }
        .width('100%').height('100%').padding({ left: 14, right: 14, top: 12, bottom: 8 })
        .alignListItem(ListItemAlign.Center).scrollBar(BarState.Auto).maintainVisibleContentPosition(true)
        .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
          if (offset !== 0 && isUserScroll(source)) {
            this.tail.userScroll();
            this.follow = false;
          }
          return { offsetRemain: !this.follow && source === ScrollSource.SCROLLER_ANIMATION ? 0 : offset };
        })
        .onScrollStop(() => {
          this.tail.scrollStopped(this.scroller.isAtEnd());
          this.follow = this.tail.enabled;
        })
        .bindSheet($$this.queueOpen, this.queueSheet(), {
          title: { title: '待发队列' }, height: SheetSize.LARGE, showClose: true,
          backgroundColor: $r('app.color.orca_background'), onDisappear: () => this.closeQueueEdit()
        })
        if (!this.follow) {
          ActionIcon({ glyph: $r('sys.symbol.arrow_down'), label: '回到底部', action: () => this.bottom() })
            .margin({ right: 8, bottom: 8 }).backgroundColor($r('app.color.orca_panel')).borderRadius(12)
        }
      }
      .width('100%').layoutWeight(1)
      .bindSheet($$this.promptOpen, this.promptSheet(), {
        title: { title: '待处理请求' }, height: SheetSize.LARGE, showClose: true,
        backgroundColor: $r('app.color.orca_background')
      })
      if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
          .constraintSize({ maxWidth: 780 }).padding({ left: 16, right: 16 })
      }
      if (!this.readOnly) {
        if (this.queued.length) {
          Notice({ title: this.queued.length.toString() + ' 条待发消息' + (this.queuePaused ? ' · 已暂停' : ''),
            action: '查看队列', onAction: () => this.queueOpen = true })
        }
        if (this.draft.pendingSend && !this.draft.submitting) {
          Notice({ title: '有一条消息待核对', action: this.online && !this.draft.busy && this.canWrite ? '核对并重试' : '',
            onAction: () => this.checkSend(true) })
        }
        if (this.draft.pendingCommand && !this.draft.busy) {
          Notice({ title: '会话命令待确认', action: this.online && this.canWrite ? '用原请求重试' : '',
            onAction: () => this.submitCommand(this.draft.pendingCommand!) })
        }
        if (this.promptProblem && !this.promptOpen) {
          Notice({ title: this.promptProblem, action: this.online ? '刷新' : '', onAction: () => this.load() })
        }
        if (this.prompts.length) {
          Notice({
            title: this.prompts.length > 1 ? this.prompts.length.toString() + ' 条待处理请求' :
              this.prompts[0].body.kind === 'approval' ? '需要权限审批' : 'Agent 等待回答',
            action: '查看', onAction: () => this.promptOpen = true
          })
        }
        if (this.online && !this.working && !this.hostWorking && !this.draft.submitting) {
          if (this.continueTurnId && this.capabilities?.includes(PHONE_CONTINUE) &&
            this.continueRequested !== this.continueTurnId) {
            Notice({ title: '任务已中断', action: '继续任务', onAction: () => this.continueWork() })
          } else if ((this.hostInterrupted || this.interrupted) && this.capabilities &&
            !this.capabilities.includes(PHONE_CONTINUE)) {
            Notice({ title: '任务已中断', detail: '当前电脑版本暂不支持从手机续接这次任务。' })
          }
        }
        this.completions()
        Column() {
          ChatComposer({
            draft: this.draft, models: this.chatOptions?.models ?? [],
            modelId: this.chatOptions?.current?.model ?? '',
            permissions: this.permissionModes && this.chatOptions?.current?.permissionMode
              ? chatPermissions(this.agent, this.chatOptions?.models.find(model =>
                model.id === this.chatOptions?.current?.model), this.permissionOwn) : [],
            permissionLabel: chatPermissionLabel(this.chatOptions?.current?.permissionMode ?? ''),
            contextText: this.contextText,
            canUsage: this.online && this.canReadUsage(), onUsage: () => this.usageOpen = true,
            efforts: this.effortChoices(), effortId: this.chatOptions?.current?.effort ?? '',
            onEffort: (value: string) => this.setChatOption('effort', value),
            canAttach: this.online && this.phoneAttachments && !this.dictating,
            canAttachImage: this.chatOptions?.acceptsImages !== false,
            canConfigure: this.online && this.canWrite && !this.draft.busy && !this.changingOption,
            canSend: this.online && this.canWrite && !this.draft.busy && !this.changingOption &&
              !this.draft.pendingSend && !this.draft.pendingCommand,
            queueSend: this.queueWhileBusy(),
            showStop: this.online && (this.working || this.hostWorking || this.draft.submitting) &&
              (!!this.stopTurnId || this.capabilities?.includes(CONVERSATION_STOP) === true),
            canStop: this.canStopWork(), onStop: () => this.stopWork(),
            picking: this.picking, dictating: this.dictating,
            onPick: (images: boolean) => this.pickAttachments(images),
            onRetry: (item: ChatDraftAttachment) => this.retryAttachment(item),
            onModel: (id: string) => this.setChatOption('model', id),
            onPermission: (value: string) => this.setChatOption('permissionMode', value),
            onDictate: () => this.toggleDictation(), onSend: () => this.send(),
            onInput: (value: string) => this.composerChanged(value)
          })
        }.width('100%').padding({ left: 10, right: 10, bottom: 8 })
        .bindSheet($$this.optionOpen, this.optionSheet(), {
          title: { title: this.optionKind === 'model' ? '选择模型' : '选择思考强度' },
          height: SheetSize.MEDIUM, showClose: true
        })
      }
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Center).backgroundColor($r('app.color.orca_chat_canvas'))
    .bindSheet($$this.usageOpen, this.chatUsageSheet(), {
      title: { title: '会话用量' }, height: SheetSize.LARGE, showClose: true
    })
  }
}

import { common } from '@kit.AbilityKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { ChatEvent, ChatItem, ChatSendParams, RuntimeRpc } from '../rpc/RuntimeRpc';
import {
  ChatSubmissionState, ChatWorkState, CONVERSATION_STOP, CURRENT_REQUESTS, CurrentRequestsMarker,
  legacyQuestionAnswer, PHONE_CONTINUE, QUESTION_ANSWERS, QuestionAnswer
} from '../rpc/AgentControl';
import { RpcError } from '../rpc/RpcConnection';
import {
  ChatContextUsage, ChatOptions, chatContextLabel, chatPermissionLabel, chatPermissions, mergeChatContext
} from '../rpc/ChatComposerOptions';
import { SessionSubscription } from '../session/HostSession';
import { pickChatAttachments, uploadPickedChatAttachment } from './ChatAttachmentPicker';
import { ChatComposer } from './ChatComposer';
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
  @Prop @Watch('syncConnection') online: boolean = false;
  @Prop @Watch('syncConnection') connectionEpoch: number = 0;
  @ObjectLink draft: ChatDraft;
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
  private work: ChatWorkState = {};
  private submissions: ChatSubmissionState[] = [];
  private requestMarker?: CurrentRequestsMarker;
  private requestItems?: ChatItem[];
  private requestTimer = -1;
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
      return;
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
    }
    this.updateContext();
  }

  private async setChatOption(key: string, value: string): Promise<void> {
    if (!this.online || !this.canWrite || this.draft.busy || this.changingOption) {
      return;
    }
    const generation = this.generation;
    const version = this.windowVersion;
    this.changingOption = true;
    this.sendProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).setChatOption(this.sessionId, this.timeline.fence, key, value);
      if (generation !== this.generation) {
        return;
      }
      if (version === this.windowVersion) {
        this.timeline.trackFence(result.fence);
      }
      if (result.ok) {
        await this.loadChatOptions(generation);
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

  private async send(): Promise<void> {
    if (this.readOnly || !this.online || !this.canWrite || this.draft.busy || this.picking || this.dictating ||
      this.changingOption || (!this.draft.text.trim() && this.draft.attachments.length === 0)) {
      return;
    }
    const text = this.draft.text;
    const version = this.windowVersion;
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
      const message: ChatSendParams = rpc.prepareChatMessage(this.sessionId, this.timeline.fence, text, images, files);
      this.draft.submitting = true;
      const result = await rpc.sendChat(message);
      if (version === this.windowVersion && active()) {
        this.timeline.trackFence(result.fence);
      }
      if (result.ok) {
        this.draft.text = '';
        this.draft.attachments = [];
        this.scheduleBottom();
      } else if (active()) {
        this.sendProblem = chatRefusalMessage(result.refusal?.code);
        if (result.refusal?.code === 'agent_session_checkpoint_stale') {
          await this.load();
        }
      }
    } catch (error) {
      if (this.visible) {
        this.sendProblem = this.draft.submitting ? sendError(error as Error, '发送失败，内容已保留，请重试。') :
          friendlyError(error as Error, '未能准备好消息或附件，草稿已保留。');
      }
    } finally {
      this.draft.submitting = false;
      this.draft.sending = false;
      this.draft.busy = false;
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
                  conversation: detailKey(this.hostId, this.sessionId) })
              }.width('100%').justifyContent(FlexAlign.Center)
            }
          }, (message: DataRow<TranscriptMessage>) => message.key)
        }
        .width('100%').height('100%').padding({ left: 16, right: 16, top: 12, bottom: 8 })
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
        if (!this.follow) {
          ActionIcon({ glyph: $r('sys.symbol.arrow_down'), label: '回到底部', action: () => this.bottom() })
            .margin({ right: 8, bottom: 8 }).backgroundColor($r('app.color.orca_panel')).borderRadius(12)
        }
      }
      .width('100%').layoutWeight(1)
      if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
          .constraintSize({ maxWidth: 780 }).padding({ left: 16, right: 16 })
      }
      if (!this.readOnly) {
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
        ChatComposer({
          draft: this.draft, models: this.chatOptions?.models ?? [],
          modelId: this.chatOptions?.current?.model ?? '',
          permissions: this.permissionModes && this.chatOptions?.current?.permissionMode
            ? chatPermissions(this.agent, this.chatOptions?.models.find(model =>
              model.id === this.chatOptions?.current?.model), this.permissionOwn) : [],
          permissionLabel: chatPermissionLabel(this.chatOptions?.current?.permissionMode ?? ''),
          contextText: this.contextText,
          canAttach: this.online && this.phoneAttachments && !this.dictating,
          canAttachImage: this.chatOptions?.acceptsImages !== false,
          canConfigure: this.online && this.canWrite && !this.draft.busy && !this.changingOption,
          canSend: this.online && this.canWrite && !this.draft.busy && !this.changingOption,
          showStop: this.online && (this.working || this.hostWorking || this.draft.submitting) &&
            (!!this.stopTurnId || this.capabilities?.includes(CONVERSATION_STOP) === true),
          canStop: this.canStopWork(), onStop: () => this.stopWork(),
          picking: this.picking, dictating: this.dictating,
          onPick: (images: boolean) => this.pickAttachments(images),
          onRetry: (item: ChatDraftAttachment) => this.retryAttachment(item),
          onModel: (id: string) => this.setChatOption('model', id),
          onPermission: (value: string) => this.setChatOption('permissionMode', value),
          onDictate: () => this.toggleDictation(), onSend: () => this.send()
        })
      }
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Center).backgroundColor($r('app.color.orca_background'))
    .bindSheet($$this.promptOpen, this.promptSheet(), {
      title: { title: '待处理请求' }, height: SheetSize.LARGE, showClose: true,
      backgroundColor: $r('app.color.orca_background')
    })
  }
}

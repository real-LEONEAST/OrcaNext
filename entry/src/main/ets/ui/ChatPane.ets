import { common } from '@kit.AbilityKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { ChatEvent, ChatItem, ChatSendParams, RuntimeRpc } from '../rpc/RuntimeRpc';
import {
  ChatContextUsage, ChatOptions, chatContextLabel, chatPermissionLabel, chatPermissions, mergeChatContext
} from '../rpc/ChatComposerOptions';
import { SessionSubscription } from '../session/HostSession';
import { pickChatAttachments, uploadPickedChatAttachment } from './ChatAttachmentPicker';
import { ChatComposer } from './ChatComposer';
import { ChatDictation } from './ChatDictation';
import { ChatMessage, TranscriptMessage } from './ChatMessage';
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
      if (this.follow) {
        this.timeline.reset(result.page, result.fence);
      } else {
        this.timeline.refreshTail(result.page, result.fence);
      }
      this.renderTimeline(true);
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
      return;
    }
    if (event?.contextUsage !== undefined) {
      this.liveContext = event.contextUsage ?? undefined;
    }
    if (event?.page) {
      this.windowVersion++;
      this.loadingOlder = false;
      if (this.follow) {
        this.timeline.reset(event.page, event.fence);
      } else {
        this.timeline.refreshTail(event.page, event.fence);
      }
    } else if (event?.batch) {
      this.timeline.apply(event.batch, event.fence);
    } else {
      this.timeline.trackFence(event?.fence);
    }
    this.renderTimeline(true);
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
  }
}

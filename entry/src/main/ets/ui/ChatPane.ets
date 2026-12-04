import { OrcaClientService } from '../app/OrcaClientService';
import { ChatEvent, ChatItem, ChatSendParams, ChatTextBlock } from '../rpc/RuntimeRpc';
import { SessionSubscription } from '../session/HostSession';
import { ACCENT, DANGER, INK, MUTED, Notice, PANEL, SOFT_ACCENT } from './Chrome';
import { ChatTimeline } from './models/ChatTimeline';
import { chatRefusalMessage, friendlyError, sendError } from './models/Presentation';

@Component
export struct ChatPane {
  @Require service?: OrcaClientService = undefined;
  sessionId: string = '';
  @Prop @Watch('syncConnection') online: boolean = false;
  @Prop readOnly: boolean = false;
  @State private items: ChatItem[] = [];
  @State private draft: string = '';
  @State private pending: boolean = false;
  @State private loading: boolean = false;
  @State private loadingOlder: boolean = false;
  @State private hasOlder: boolean = false;
  @State private canWrite: boolean = false;
  @State private problem: string = '';
  @State private sendProblem: string = '';
  @State private historyProblem: string = '';
  private readonly timeline = new ChatTimeline();
  private readonly scroller = new Scroller();
  private stream?: SessionSubscription;
  private generation = 0;
  private windowVersion = 0;
  private scrollTimer = -1;
  private visible = false;
  private follow = true;

  aboutToAppear(): void {
    this.visible = true;
    this.syncConnection();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopStream();
    clearTimeout(this.scrollTimer);
  }

  private stopStream(): void {
    this.generation++;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private syncConnection(): void {
    if (this.visible && this.online) {
      this.load();
    } else {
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
    this.loadingOlder = false;
    this.canWrite = false;
    this.problem = '';
    this.historyProblem = '';
    try {
      const rpc = this.service!.rpc;
      const result = await rpc.readChat({ sessionId: this.sessionId, direction: 'tail', limit: 50 });
      if (generation !== this.generation) {
        return;
      }
      this.windowVersion++;
      this.timeline.reset(result.page, result.fence);
      this.renderTimeline(true);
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
    if (event?.page) {
      this.windowVersion++;
      this.loadingOlder = false;
      this.timeline.reset(event.page, event.fence);
    } else if (event?.batch) {
      this.timeline.apply(event.batch, event.fence);
    } else {
      this.timeline.trackFence(event?.fence);
    }
    this.renderTimeline(true);
  }

  private renderTimeline(scroll: boolean): void {
    this.items = this.timeline.ordered().filter(item => item.body.kind === 'message' &&
      !!item.body.blocks?.some(block => typeof block.text === 'string' && block.text.length > 0));
    this.hasOlder = this.timeline.olderCursor !== undefined;
    this.canWrite = this.timeline.fence > 0;
    if (scroll && this.follow) {
      this.bottom();
    }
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
    this.follow = false;
    clearTimeout(this.scrollTimer);
    try {
      const result = await this.service!.rpc.readChat({ sessionId: this.sessionId, direction: 'before', cursor, limit: 50 });
      if (generation !== this.generation || version !== this.windowVersion) {
        return;
      }
      if (!result.ok || !this.timeline.prepend(result.page)) {
        await this.load();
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

  private bottom(): void {
    this.follow = true;
    clearTimeout(this.scrollTimer);
    this.scrollTimer = setTimeout(() => {
      if (this.visible && this.follow) {
        this.scroller.scrollEdge(Edge.Bottom);
      }
    }, 32);
  }

  private async send(): Promise<void> {
    if (this.readOnly || !this.online || !this.canWrite || this.pending || !this.draft.trim()) {
      return;
    }
    const text = this.draft;
    const version = this.windowVersion;
    this.pending = true;
    this.sendProblem = '';
    try {
      const rpc = this.service!.rpc;
      const message: ChatSendParams = rpc.prepareChatMessage(this.sessionId, this.timeline.fence, text);
      const result = await rpc.sendChat(message);
      if (!this.visible) {
        return;
      }
      if (version === this.windowVersion) {
        this.timeline.trackFence(result.fence);
      }
      if (result.ok) {
        this.draft = '';
        this.bottom();
      } else {
        this.sendProblem = chatRefusalMessage(result.refusal?.code);
        if (result.refusal?.code === 'agent_session_checkpoint_stale') {
          await this.load();
        }
      }
    } catch (error) {
      if (this.visible) {
        this.sendProblem = sendError(error as Error, '发送失败，内容已保留，请重试。');
      }
    } finally {
      this.pending = false;
    }
  }

  @Builder
  bubble(item: ChatItem) {
    Row() {
      Column({ space: 6 }) {
        Text(item.body.role === 'user' ? '你' : item.body.role === 'assistant' ? '助手' : '会话')
          .fontSize(12).fontWeight(FontWeight.Medium).fontColor(MUTED)
        ForEach(item.body.blocks ?? [], (block: ChatTextBlock) => {
          if (typeof block.text === 'string' && block.text.length > 0) {
            Text(block.text).fontSize(15).fontColor(INK).lineHeight(22).copyOption(CopyOptions.LocalDevice)
          }
        }, (_block: ChatTextBlock, index?: number) => (index ?? 0).toString())
      }
      .alignItems(HorizontalAlign.Start)
      .constraintSize({ maxWidth: '92%' })
      .padding(12).borderRadius(14)
      .backgroundColor(item.body.role === 'user' ? SOFT_ACCENT : PANEL)
    }
    .width('100%')
    .justifyContent(item.body.role === 'user' ? FlexAlign.End : FlexAlign.Start)
  }

  build() {
    Column({ space: 8 }) {
      if (this.problem && this.online) {
        Notice({ title: '对话同步失败', detail: this.problem, action: '重试', onAction: () => this.load() })
      }
      if (this.loading) {
        Text('正在读取对话…').fontSize(14).fontColor(MUTED)
      }
      List({ space: 8, scroller: this.scroller }) {
        if (this.hasOlder && this.online) {
          ListItem() {
            Button(this.loadingOlder ? '正在加载…' : '加载更早消息')
              .height(36).fontColor(ACCENT).backgroundColor(SOFT_ACCENT)
              .enabled(!this.loadingOlder).onClick(() => this.older())
          }
        }
        if (this.historyProblem) {
          ListItem() { Text(this.historyProblem).fontSize(13).fontColor(DANGER) }
        }
        if (this.items.length === 0 && !this.loading && !this.problem) {
          ListItem() { Text('暂无文字消息').fontSize(14).fontColor(MUTED).padding(10) }
        }
        ForEach(this.items, (item: ChatItem) => {
          ListItem() { this.bubble(item) }
        }, (item: ChatItem) => item.itemId + '/' + item.revision.toString())
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Off)
      .maintainVisibleContentPosition(true)
      .onScrollStop(() => this.follow = this.scroller.isAtEnd())
      .onWillStartDragging(() => this.follow = false)
      Row() {
        Button('回到底部').height(34).fontColor(ACCENT).backgroundColor(SOFT_ACCENT)
          .onClick(() => this.bottom())
      }
      .width('100%').justifyContent(FlexAlign.End)
      if (this.sendProblem) {
        Text(this.sendProblem).fontSize(13).fontColor(DANGER).width('100%')
      }
      if (!this.readOnly) {
        Row({ space: 8 }) {
          TextArea({ text: this.draft, placeholder: '输入消息' })
            .accessibilityText('对话消息').height(52).layoutWeight(1).backgroundColor(PANEL)
            .enabled(!this.pending).onChange((value: string) => this.draft = value)
          Button(this.pending ? '发送中' : '发送').height(46).backgroundColor(ACCENT)
            .enabled(this.online && this.canWrite && !this.pending && this.draft.trim().length > 0)
            .onClick(() => this.send())
        }
        .width('100%')
      }
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}

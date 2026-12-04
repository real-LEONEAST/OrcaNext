import { OrcaClientService } from '../app/OrcaClientService';
import { BOTS_ITEMS, BOTS_MOBILE } from '../rpc/BotRpc';
import { BotConversation, BotConversationList, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { BotListPosition } from './models/DetailState';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { friendlyError, sendError } from './models/Presentation';
import { isDetailSelected } from './models/UiPolish';

export function conversationTitle(chat: BotConversation): string {
  return chat.title || (chat.home ? '主对话' : '未命名对话');
}

@Component
export struct BotConversationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop @Watch('syncHost') active: boolean = false;
  @Prop wide: boolean = false;
  @Link botId: string;
  @Prop selectedChat: string = '';
  @Prop selectedHost: string = '';
  @Require scrollPosition: BotListPosition = new BotListPosition();
  onOpen: (chat: BotConversation) => void = () => {};
  onItems: (bot: DesktopBot) => void = () => {};
  onSwitchHost: (host: HostProfile) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private bots: DesktopBot[] = [];
  @State private chats: BotConversation[] = [];
  @State private botsEnabled: boolean = true;
  @State private botStatus: ReadState = new ReadState();
  @State private chatStatus: ReadState = new ReadState();
  @State private problem: string = '';
  @State private capabilities: string[] = [];
  @State private actionBusy: boolean = false;
  @State private actionProblem: string = '';
  private readonly listScroller = new Scroller();
  private restoreOffset = true;
  private restoreTimer = -1;
  private readonly pageId = nextReadPage();
  private readonly botRead = new PageRead();
  private readonly chatRead = new PageRead();
  private stopObserving?: () => void;
  private visible = false;
  private epoch = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    clearTimeout(this.restoreTimer);
    this.stopObserving?.();
    this.cancelReads();
  }

  private cancelReads(): void {
    this.botRead.cancel();
    this.chatRead.cancel();
    this.botStatus = new ReadState();
    this.chatStatus = new ReadState();
  }

  private hostChanged(): void {
    this.restoreOffset = true;
    this.bots = [];
    this.chats = [];
    this.capabilities = [];
    this.actionProblem = '';
    this.botsEnabled = true;
    this.cancelReads();
    this.syncHost();
  }

  private syncHost(): void {
    if (!this.visible || !this.active) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    if (this.state === ConnectionState.Connected) {
      this.epoch = host?.connectionEpoch ?? 0;
      this.problem = '';
      this.loadBots(false);
    } else {
      this.restoreOffset = true;
      this.cancelReads();
      this.problem = host?.lastError ? friendlyError(host.lastError, '无法连接电脑。') : '';
    }
  }

  private loadBots(force: boolean): void {
    const rpc = this.service!.rpcFor(this.hostId);
    this.botRead.ensure<DesktopBotList>(this.pageId, 'bots.list', this.epoch, true, force,
      async () => {
        const status = await rpc.status().catch(() => undefined);
        const listing = await rpc.listBots();
        return { bots: listing.bots, botsEnabled: listing.botsEnabled, capabilities: status?.capabilities };
      }, listing => {
        this.capabilities = listing.capabilities ?? [];
        this.botsEnabled = listing.botsEnabled !== false;
        this.bots = listing.bots;
        const selected = this.bots.find(bot => bot.id === this.botId)?.id ?? this.bots[0]?.id ?? '';
        if (selected !== this.botId || !this.botsEnabled) {
          this.chatRead.cancel();
          this.chats = [];
          this.chatStatus = new ReadState();
        }
        this.botId = selected;
        if (selected && this.botsEnabled) {
          this.loadChats(force);
        }
      }, status => this.botStatus = status, error => friendlyError(error, '无法读取 Bot。'));
  }

  private loadChats(force: boolean): void {
    const rpc = this.service!.rpcFor(this.hostId);
    const target = this.botId;
    this.chatRead.ensure<BotConversationList>(this.pageId, 'bots.chats', this.epoch, true, force,
      async (): Promise<BotConversationList> => {
        if (!this.capabilities.includes(BOTS_MOBILE)) {
          return await rpc.listBotConversations(target);
        }
        const bot = this.bots.find(entry => entry.id === target);
        const tree = await rpc.readBotChatTree(target);
        return { chats: tree.chats.filter(row => !row.run).map((row): BotConversation => ({
          id: row.chatId, title: row.title, home: row.origin === 'home', closed: row.closed,
          liveSessionId: row.liveSessionId ?? row.chatId, agent: bot?.agent, worktreeId: bot?.folderWorkspaceId
        })) };
      }, listing => this.chats = listing.chats,
      status => {
        this.chatStatus = status;
        this.restorePosition();
      }, error => friendlyError(error, '无法读取 Bot 对话。'));
  }

  private restorePosition(): void {
    clearTimeout(this.restoreTimer);
    if (!this.restoreOffset || this.chatStatus.phase !== 'ready' || !this.bots.length) {
      return;
    }
    this.restoreTimer = setTimeout(() => {
      if (this.visible && this.active && this.restoreOffset && this.chatStatus.phase === 'ready') {
        const yOffset = this.scrollPosition.read(this.hostId, this.botId);
        if (yOffset > 0) {
          this.listScroller.scrollTo({ xOffset: 0, yOffset });
        }
        this.restoreOffset = false;
      }
    }, 32);
  }

  private refresh(): void {
    if (this.state === ConnectionState.Connected) {
      this.loadBots(true);
    } else if (this.hostId) {
      this.service!.connect(this.hostId).catch(() => {});
    }
  }

  private selectBot(id: string): void {
    if (this.botId !== id && this.state === ConnectionState.Connected) {
      this.chatRead.cancel();
      this.restoreOffset = true;
      this.chats = [];
      this.actionProblem = '';
      this.botId = id;
      this.loadChats(false);
    }
  }

  private isSelected(chat: BotConversation): boolean {
    return isDetailSelected(this.wide, this.hostId, this.selectedHost, chat.id, this.selectedChat);
  }

  private async openChat(bot: DesktopBot, chat?: BotConversation, home: boolean = false): Promise<void> {
    if (this.actionBusy || this.state !== ConnectionState.Connected || this.botId !== bot.id) {
      return;
    }
    this.actionProblem = '';
    const host = this.hostId;
    const epoch = this.epoch;
    const current = (): boolean => this.visible && this.active && this.hostId === host && this.botId === bot.id &&
      this.epoch === epoch && this.state === ConnectionState.Connected;
    this.scrollPosition.save(host, bot.id, this.listScroller.currentOffset().yOffset);
    if (chat && (!chat.home || chat.closed || !this.capabilities.includes(BOTS_MOBILE))) {
      this.onOpen(chat);
      return;
    }
    this.actionBusy = true;
    try {
      const rpc = this.service!.rpcFor(host);
      const isHome = home || chat?.home === true;
      const opened = isHome ? await rpc.openBotHome(bot.id) : await rpc.startBotConversation(bot.id);
      if (!opened.sessionId) {
        throw new Error('Missing Bot session');
      }
      if (current()) {
        this.loadChats(true);
        this.onOpen({ id: chat?.id ?? opened.sessionId, liveSessionId: opened.sessionId,
          title: chat?.title ?? (isHome ? '主对话' : '新对话'), home: isHome,
          agent: bot.agent, worktreeId: bot.folderWorkspaceId });
      }
    } catch (error) {
      if (this.visible && this.hostId === host && this.botId === bot.id && this.epoch === epoch) {
        this.actionProblem = sendError(error as Error, '电脑无法打开此 Bot 对话。');
        if (current()) {
          this.loadChats(true);
        }
      }
    } finally {
      this.actionBusy = false;
    }
  }

  build() {
    Column() {
      Row() {
        if (this.wide) {
          Text('Bot').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .padding({ left: 16 })
        } else {
          HostSwitcher({ service: this.service, hostId: this.hostId, placeholder: 'Bot', onSelect: this.onSwitchHost })
            .constraintSize({ maxWidth: '75%' })
        }
        Blank()
        ActionIcon({ glyph: $r('sys.symbol.arrow_clockwise'), label: '刷新 Bot', action: () => this.refresh() })
      }.height(52).width('100%')
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
        HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
          .constraintSize({ maxWidth: '100%' }).alignSelf(ItemAlign.Start).margin({ left: 8 })
      }
      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.hostId ? '等待连接电脑' : '配对电脑后可查看 Bot', detail: this.problem,
          action: this.hostId ? '重连' : '', onAction: () => this.refresh() })
      } else {
        ReadNotice({ read: this.botStatus, subject: 'Bot', retry: () => this.loadBots(true) })
        if (!this.botsEnabled) {
          Notice({ title: '电脑上的 Bot 已关闭' })
        } else if (this.bots.length === 0) {
          if (this.botStatus.phase === 'loading' || this.botStatus.phase === 'slow') {
            LoadingSkeleton({ label: '正在读取 Bot' })
          } else if (this.botStatus.phase === 'ready') {
            Notice({ title: '还没有 Bot' })
          }
        } else {
          List({ scroller: this.listScroller }) {
            ForEach(this.bots, (bot: DesktopBot) => {
              ListItem() {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 10 }) {
                    SymbolGlyph($r('sys.symbol.message')).fontSize(20).fontColor([$r('app.color.orca_muted')])
                    Text(bot.name).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                    DisclosureArrow({ expanded: bot.id === this.botId })
                  }
                }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .backgroundColor(bot.id === this.botId ? $r('app.color.orca_soft_accent') : Color.Transparent)
                .accessibilityText(bot.name + (bot.id === this.botId ? '，正在显示对话' : '，查看对话'))
                .onClick(() => this.selectBot(bot.id))
                  .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                  .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
              }
              if (bot.id === this.botId) {
                ListItem() {
                  Column() {
                    if (this.capabilities.includes(BOTS_MOBILE)) {
                      Flex({ wrap: FlexWrap.Wrap }) {
                        if (!this.chats.some(chat => chat.home && !chat.closed)) {
                          Button('打开主对话').enabled(!this.actionBusy)
                            .margin(4).onClick(() => this.openChat(bot, undefined, true))
                        }
                        Button('新建对话').enabled(!this.actionBusy)
                          .margin(4).onClick(() => this.openChat(bot))
                        if (this.capabilities.includes(BOTS_ITEMS)) {
                          Button('任务项').enabled(!this.actionBusy).margin(4).onClick(() => this.onItems(bot))
                        }
                      }.padding({ left: 14, right: 12 })
                    }
                    if (this.actionProblem) {
                      Notice({ title: this.actionProblem })
                    }
                    ReadNotice({ read: this.chatStatus, subject: 'Bot 对话', retry: () => this.loadChats(true) })
                    if (!this.chats.length && (this.chatStatus.phase === 'loading' || this.chatStatus.phase === 'slow')) {
                      LoadingSkeleton({ label: '正在读取 Bot 对话', rows: [0, 1] })
                    } else if (this.chatStatus.phase === 'ready' && !this.chats.length) {
                      Notice({ title: '还没有对话' })
                    }
                  }
                }
                ForEach(this.chats, (chat: BotConversation) => {
                  ListItem() {
                    Button({ type: ButtonType.Normal }) {
                      Row({ space: 8 }) {
                        Text(conversationTitle(chat)).fontSize(15)
                          .fontWeight(this.isSelected(chat) ? FontWeight.Medium : FontWeight.Regular)
                          .fontColor(this.isSelected(chat) ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
                          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                        if (chat.closed || (chat.home && chat.title)) {
                          Text(chat.closed ? '已关闭' : '主对话').fontSize(13).fontColor($r('app.color.orca_muted'))
                        }
                      }.width('100%')
                    }.constraintSize({ minHeight: 52 }).width('100%')
                    .padding({ left: 44, right: 16, top: 8, bottom: 8 })
                    .backgroundColor(this.isSelected(chat) ? $r('app.color.orca_list_selected') : Color.Transparent)
                    .accessibilityText(conversationTitle(chat) + (chat.closed ? '，已关闭' : '') +
                      (this.isSelected(chat) ? '，当前对话' : ''))
                    .onClick(() => this.openChat(bot, chat))
                      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
                  }
                }, (chat: BotConversation) => JSON.stringify([chat.id, chat.title, chat.home, chat.closed, chat.liveSessionId]))
              }
            }, (bot: DesktopBot) => bot.id + '/' + bot.name)
          }.width('100%').layoutWeight(1)
          .onAreaChange(() => this.restorePosition())
          .onDidScroll(() => {
            if (!this.restoreOffset && this.active && this.chatStatus.phase === 'ready') {
              this.scrollPosition.save(this.hostId, this.botId, this.listScroller.currentOffset().yOffset);
            }
          })
          .divider({ strokeWidth: 0.5, color: $r('app.color.orca_outline'), startMargin: 16, endMargin: 16 })
        }
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}

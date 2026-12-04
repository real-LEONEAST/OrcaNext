import { OrcaClientService } from '../app/OrcaClientService';
import { BotConversation, BotConversationList, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { BotListPosition } from './models/DetailState';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { friendlyError } from './models/Presentation';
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
  onSwitchHost: (host: HostProfile) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private bots: DesktopBot[] = [];
  @State private chats: BotConversation[] = [];
  @State private botsEnabled: boolean = true;
  @State private botStatus: ReadState = new ReadState();
  @State private chatStatus: ReadState = new ReadState();
  @State private problem: string = '';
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
      () => rpc.listBots(), listing => {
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
      () => rpc.listBotConversations(target), listing => this.chats = listing.chats,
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
      this.botId = id;
      this.loadChats(false);
    }
  }

  private isSelected(chat: BotConversation): boolean {
    return isDetailSelected(this.wide, this.hostId, this.selectedHost, chat.id, this.selectedChat);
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
                    .onClick(() => {
                      this.scrollPosition.save(this.hostId, this.botId, this.listScroller.currentOffset().yOffset);
                      this.onOpen(chat);
                    })
                      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
                  }
                }, (chat: BotConversation) => JSON.stringify([chat.id, chat.title, chat.home, chat.closed]))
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

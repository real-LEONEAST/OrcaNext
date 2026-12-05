import { cachedBotHome, openBotHomeConversation, readBotConversations } from '../app/BotConversations';
import { OrcaClientService } from '../app/OrcaClientService';
import { BOTS_ITEMS, BOTS_MOBILE } from '../rpc/BotRpc';
import { BotConversation, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { BotSearchCatalog, BotSearchRow, conversationTitle } from './models/BotSearch';
import { BotListPosition } from './models/DetailState';
import { BotAvatar } from './BotAvatar';
import { IconButton, UiIcon } from './IconControls';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { friendlyError, sendError } from './models/Presentation';
import { isDetailSelected } from './models/UiPolish';

type SearchPhase = 'idle' | 'loading' | 'ready' | 'incomplete';

@Component
export struct BotConversationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop @Watch('syncHost') active: boolean = false;
  @Prop wide: boolean = false;
  @Prop showBack: boolean = false;
  @Link botId: string;
  @Prop selectedChat: string = '';
  @Prop selectedHost: string = '';
  @Require scrollPosition: BotListPosition = new BotListPosition();
  onBack: () => void = () => {};
  onOpen: (chat: BotConversation, bot: DesktopBot, verifyHome: boolean) => void = () => {};
  onItems: (bot: DesktopBot) => void = () => {};
  onGroups: () => void = () => {};
  onAutomations: () => void = () => {};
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
  @State private query: string = '';
  @State private needsYou: Record<string, number> = {};
  @State private needsOnly: boolean = false;
  @State private showPaused: boolean = true;
  @State private filterOpen: boolean = false;
  @State private searchMatches: BotSearchRow[] = [];
  @State private searchPhase: SearchPhase = 'idle';
  private readonly listScroller = new Scroller();
  private readonly searchScroller = new Scroller();
  private readonly searchInput = new SearchController();
  private readonly searchCatalog = new BotSearchCatalog();
  private readonly chatRequests = new Map<string, Promise<BotConversation[]>>();
  private restoreOffset = true;
  private restoreTimer = -1;
  private readonly pageId = nextReadPage();
  private readonly botRead = new PageRead();
  private readonly chatRead = new PageRead();
  private stopObserving?: () => void;
  private visible = false;
  private epoch = 0;
  private actionRequest = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    clearTimeout(this.restoreTimer);
    this.stopObserving?.();
    this.cancelReads();
    this.resetAction();
  }

  private cancelReads(): void {
    this.botRead.cancel();
    this.chatRead.cancel();
    this.chatRequests.clear();
    this.botStatus = new ReadState();
    this.chatStatus = new ReadState();
    this.resetSearch();
  }

  private hostChanged(): void {
    if (this.bots.length || this.query) {
      this.searchInput.stopEditing();
    }
    this.query = '';
    this.restoreOffset = true;
    this.bots = [];
    this.chats = [];
    this.capabilities = [];
    this.botsEnabled = true;
    this.cancelReads();
    this.resetAction();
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
      this.bots = [];
      this.chats = [];
      this.cancelReads();
      this.resetAction();
      this.problem = host?.lastError ? friendlyError(host.lastError, '无法连接电脑。') : '';
    }
  }

  private loadBots(force: boolean): void {
    const rpc = this.service!.rpcFor(this.hostId);
    this.botRead.ensure<DesktopBotList>(this.pageId, 'bots.list', this.epoch, true, force,
      async () => {
        const status = await rpc.status().catch(() => undefined);
        const listing = await rpc.listBots();
        return { bots: listing.bots, botsEnabled: listing.botsEnabled, needsYou: listing.needsYou,
          capabilities: status?.capabilities };
      }, listing => {
        this.capabilities = listing.capabilities ?? [];
        this.botsEnabled = listing.botsEnabled !== false;
        this.bots = listing.bots;
        this.needsYou = listing.needsYou ?? {};
        const selected = this.bots.find(bot => bot.id === this.botId)?.id ?? this.bots[0]?.id ?? '';
        if (selected !== this.botId || !this.botsEnabled) {
          this.chatRead.cancel();
          this.chats = [];
          this.chatStatus = new ReadState();
          this.resetAction();
        }
        this.botId = selected;
        this.resetSearch();
        if (!selected || !this.botsEnabled) {
          this.searchInput.stopEditing();
          this.query = '';
          return;
        }
        this.loadChats(force);
        if (this.query.trim()) {
          this.loadSearchChats();
        }
      }, status => this.botStatus = status, error => friendlyError(error, '无法读取 Bot。'));
  }

  private loadChats(force: boolean): void {
    const bot = this.bots.find(entry => entry.id === this.botId);
    if (!bot) {
      return;
    }
    this.chatRead.ensure<BotConversation[]>(this.pageId, 'bots.chats', this.epoch, true, force,
      () => this.readChats(bot, force), chats => {
        this.chats = chats;
        if (this.query.trim()) {
          this.searchCatalog.setChats(bot.id, chats);
          this.updateMatches();
        }
      }, status => {
        this.chatStatus = status;
        this.restorePosition();
      }, error => friendlyError(error, '无法读取 Bot 对话。'));
  }

  private readChats(bot: DesktopBot, force: boolean = false): Promise<BotConversation[]> {
    const pending = this.chatRequests.get(bot.id);
    if (pending && !force) {
      return pending;
    }
    const request: Promise<BotConversation[]> = readBotConversations(
      this.service!.rpcFor(this.hostId), bot, this.capabilities.includes(BOTS_MOBILE)).finally(() => {
      if (this.chatRequests.get(bot.id) === request) {
        this.chatRequests.delete(bot.id);
      }
    });
    this.chatRequests.set(bot.id, request);
    return request;
  }

  private resetSearch(): void {
    this.searchCatalog.reset();
    this.searchMatches = [];
    this.searchPhase = 'idle';
  }

  private displayedBots(): DesktopBot[] {
    return this.bots.filter(bot => (!this.needsOnly || (this.needsYou[bot.id] ?? 0) > 0) &&
      (this.showPaused || !bot.paused));
  }

  private filtersChanged(): void {
    if (this.query.trim()) {
      this.updateMatches();
    }
  }

  private updateMatches(): void {
    this.searchMatches = this.searchCatalog.matches(this.displayedBots(), this.query);
  }

  private loadSearchChats(): void {
    if (!this.visible || !this.active || this.state !== ConnectionState.Connected) {
      return;
    }
    if (this.chatStatus.phase === 'ready') {
      this.searchCatalog.setChats(this.botId, this.chats);
    }
    this.searchPhase = 'loading';
    this.updateMatches();
    this.searchCatalog.readMissing(this.bots, bot => this.readChats(bot), () => this.updateMatches(), incomplete => {
      this.searchPhase = incomplete ? 'incomplete' : 'ready';
    });
  }

  private changeQuery(query: string): void {
    const previous = this.query.trim();
    this.query = query;
    const term = query.trim();
    if (term === previous) {
      return;
    }
    if (!term) {
      this.resetSearch();
      this.restoreOffset = true;
      this.restorePosition();
    } else if (!previous) {
      this.loadSearchChats();
    } else {
      this.updateMatches();
      this.searchScroller.scrollToIndex(0);
    }
  }

  private restorePosition(): void {
    clearTimeout(this.restoreTimer);
    if (!this.restoreOffset || this.query.trim() || this.chatStatus.phase !== 'ready' || !this.bots.length) {
      return;
    }
    this.restoreTimer = setTimeout(() => {
      if (this.visible && this.active && this.restoreOffset && !this.query.trim() && this.chatStatus.phase === 'ready') {
        const yOffset = this.scrollPosition.read(this.hostId, this.botId);
        this.listScroller.scrollTo({ xOffset: 0, yOffset });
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
      this.resetAction();
      this.botId = id;
      this.loadChats(false);
    }
  }

  private isSelected(chat: BotConversation): boolean {
    return isDetailSelected(this.wide, this.hostId, this.selectedHost, chat.id, this.selectedChat);
  }

  private chatKey(bot: DesktopBot, chat: BotConversation): string {
    return JSON.stringify([bot.id, chat.id, chat.title, chat.home, chat.closed, chat.liveSessionId]);
  }

  private resetAction(): void {
    this.actionRequest++;
    this.actionBusy = false;
    this.actionProblem = '';
  }

  private async openChat(bot: DesktopBot, chat?: BotConversation, home: boolean = false): Promise<void> {
    if (this.actionBusy || this.state !== ConnectionState.Connected) {
      return;
    }
    this.selectBot(bot.id);
    this.actionProblem = '';
    const host = this.hostId;
    const epoch = this.epoch;
    const request = ++this.actionRequest;
    const current = (): boolean => this.visible && this.active && this.hostId === host && this.botId === bot.id &&
      this.epoch === epoch && this.state === ConnectionState.Connected && request === this.actionRequest;
    this.searchInput.stopEditing();
    if (!this.query.trim()) {
      this.scrollPosition.save(host, bot.id, this.listScroller.currentOffset().yOffset);
    }
    if (chat && (!chat.home || chat.closed || !this.capabilities.includes(BOTS_MOBILE))) {
      this.onOpen(chat, bot, false);
      return;
    }
    if (home || chat?.home) {
      const cached = cachedBotHome(this.service!.chatTails, host, bot, chat);
      if (cached) {
        this.onOpen(cached, bot, true);
        return;
      }
    }
    this.actionBusy = true;
    try {
      const rpc = this.service!.rpcFor(host);
      let target: BotConversation;
      if (home || chat?.home === true) {
        target = await openBotHomeConversation(rpc, bot, chat);
      } else {
        const opened = await rpc.startBotConversation(bot.id);
        if (!opened.sessionId) {
          throw new Error('Missing Bot session');
        }
        target = { id: opened.sessionId, liveSessionId: opened.sessionId, title: '新对话',
          home: false, agent: bot.agent, worktreeId: bot.folderWorkspaceId };
      }
      if (current()) {
        this.loadChats(true);
        this.onOpen(target, bot, false);
      }
    } catch (error) {
      if (current()) {
        this.actionProblem = sendError(error as Error, '电脑无法打开此 Bot 对话。');
        this.loadChats(true);
      }
    } finally {
      if (request === this.actionRequest) {
        this.actionBusy = false;
      }
    }
  }

  @Builder
  botRow(bot: DesktopBot) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        BotAvatar({ bot, hostId: this.hostId, service: this.service })
        Column({ space: 4 }) {
          Text(bot.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (bot.paused || (this.needsYou[bot.id] ?? 0) > 0) {
            Text(bot.paused ? '已暂停' : (this.needsYou[bot.id] ?? 0).toString() + ' 项待处理')
              .fontSize(12).fontColor($r('app.color.orca_muted'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        DisclosureArrow({ expanded: bot.id === this.botId })
      }
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 10, right: 12, top: 6, bottom: 6 })
    .borderRadius(11).backgroundColor($r('app.color.orca_panel'))
    .accessibilityText(bot.name + (bot.id === this.botId ? '，正在显示对话' : '，查看对话'))
    .onClick(() => {
      this.selectBot(bot.id);
      this.searchInput.stopEditing();
    })
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  @Builder
  botActions(bot: DesktopBot) {
    if (this.capabilities.includes(BOTS_MOBILE)) {
      Flex({ wrap: FlexWrap.Wrap }) {
        if (!this.chats.some(chat => chat.home && !chat.closed)) {
          IconButton({ glyph: $r('app.media.ui_message_circle'), label: '打开主对话', showLabel: true, filled: true,
            available: !this.actionBusy, action: () => this.openChat(bot, undefined, true) }).margin(4)
        }
        IconButton({ glyph: $r('app.media.ui_message_square_plus'), label: '新建对话', showLabel: true,
          filled: true, available: !this.actionBusy, action: () => this.openChat(bot) }).margin(4)
        if (this.capabilities.includes(BOTS_ITEMS)) {
          IconButton({ glyph: $r('app.media.ui_clipboard_list'), label: '任务项', showLabel: true,
            filled: true, available: !this.actionBusy, action: () => {
              this.searchInput.stopEditing();
              this.onItems(bot);
            } }).margin(4)
        }
      }.padding({ left: 6, right: 6, top: 4, bottom: 4 })
    }
    if (this.actionProblem) {
      Notice({ title: this.actionProblem })
    }
  }

  @Builder
  chatRow(bot: DesktopBot, chat: BotConversation) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        SymbolGlyph(chat.home ? $r('sys.symbol.house') : $r('sys.symbol.message'))
          .fontSize(14).fontColor([$r('app.color.orca_muted')])
        Text(conversationTitle(chat)).fontSize(14)
          .fontWeight(this.isSelected(chat) ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.isSelected(chat) ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (chat.closed || (chat.home && chat.title)) {
          Text(chat.closed ? '已关闭' : '主对话').fontSize(12).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%')
    }.constraintSize({ minHeight: 46 }).width('100%')
    .padding({ left: 36, right: 12, top: 6, bottom: 6 }).borderRadius(8)
    .backgroundColor(this.isSelected(chat) ? $r('app.color.orca_list_selected') : $r('app.color.orca_panel'))
    .accessibilityText(conversationTitle(chat) + (chat.closed ? '，已关闭' : '') +
      (this.isSelected(chat) ? '，当前对话' : ''))
    .onClick(() => this.openChat(bot, chat))
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  @Builder
  botList() {
    List({ scroller: this.listScroller }) {
      ForEach(this.displayedBots(), (bot: DesktopBot) => {
        ListItem() {
          this.botRow(bot)
        }
        if (bot.id === this.botId) {
          ListItem() {
            Column() {
              this.botActions(bot)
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
              this.chatRow(bot, chat)
            }
          }, (chat: BotConversation) => this.chatKey(bot, chat))
        }
      }, (bot: DesktopBot) => bot.id + '/' + bot.name)
      if (!this.displayedBots().length) {
        ListItem() { Notice({ title: '没有符合筛选条件的 Bot' }) }
      }
    }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, bottom: 8 })
    .onAreaChange(() => this.restorePosition())
    .onDidScroll(() => {
      if (!this.restoreOffset && this.active && !this.query.trim() && this.chatStatus.phase === 'ready') {
        this.scrollPosition.save(this.hostId, this.botId, this.listScroller.currentOffset().yOffset);
      }
    })
    .divider({ strokeWidth: 0.5, color: $r('app.color.orca_outline'), startMargin: 16, endMargin: 16 })
  }

  @Builder
  searchResults() {
    List({ scroller: this.searchScroller }) {
      ForEach(this.searchMatches, (row: BotSearchRow) => {
        if (row.chat) {
          ListItem() {
            this.chatRow(row.bot, row.chat!)
          }
        } else {
          ListItem() {
            this.botRow(row.bot)
          }
          if (row.bot.id === this.botId && (this.capabilities.includes(BOTS_MOBILE) || this.actionProblem)) {
            ListItem() {
              Column() {
                this.botActions(row.bot)
              }
            }
          }
        }
      }, (row: BotSearchRow) => row.chat ? this.chatKey(row.bot, row.chat) : JSON.stringify([row.bot.id, row.bot.name]))
      if (this.searchPhase === 'loading') {
        ListItem() {
          if (this.searchMatches.length) {
            Notice({ title: '正在搜索 Bot 对话…' })
          } else {
            LoadingSkeleton({ label: '正在搜索 Bot 对话', rows: [0, 1] })
          }
        }
      } else if (this.searchPhase === 'incomplete') {
        ListItem() {
          Notice({ title: '未能读取部分 Bot 对话', action: '重试', onAction: () => this.loadSearchChats() })
        }
      } else if (!this.searchMatches.length && this.searchPhase === 'ready') {
        ListItem() {
          Notice({ title: '没有匹配的 Bot 或对话', action: '清空搜索', onAction: () => this.changeQuery('') })
        }
      }
    }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, bottom: 8 })
    .divider({ strokeWidth: 0.5, color: $r('app.color.orca_outline'), startMargin: 16, endMargin: 16 })
  }

  @Builder
  filterSheet() {
    Column() {
      Row() {
        Text('只看待处理').fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.needsOnly }).accessibilityText('只看待处理')
          .onChange(on => { this.needsOnly = on; this.filtersChanged(); })
      }.height(54).width('100%').padding({ left: 12, right: 12 })
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      Row() {
        Text('显示已暂停的 Bot').fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.showPaused }).accessibilityText('显示已暂停的 Bot')
          .onChange(on => { this.showPaused = on; this.filtersChanged(); })
      }.height(54).width('100%').padding({ left: 12, right: 12 })
    }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      IconButton({ glyph: $r('app.media.ui_list_filter'), label: '筛选 Bots',
        filled: this.needsOnly || !this.showPaused, action: () => {
          this.searchInput.stopEditing();
          this.filterOpen = true;
        } })
      Search({ value: this.query, placeholder: '搜索 Bot 或对话', controller: this.searchInput })
        .layoutWeight(1).height(44).borderRadius(22)
        .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
        .placeholderColor($r('app.color.orca_muted')).textFont({ size: 15 })
        .searchIcon({ size: 18, color: $r('app.color.orca_muted') })
        .cancelButton({ style: CancelButtonStyle.INPUT, icon: { size: 16, color: $r('app.color.orca_muted') } })
        .accessibilityText('搜索 Bot 或对话').focusBox(actionFocus())
        .onChange(value => this.changeQuery(value)).onSubmit(() => this.searchInput.stopEditing())
    }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 8 })
    .border({ width: { top: 0.5 }, color: $r('app.color.orca_outline') })
  }

  build() {
    Column() {
      Row() {
        if (this.showBack) {
          ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: '返回', action: this.onBack })
        }
        Text('Bots').fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).padding({ left: this.showBack ? 0 : 16 })
        if (this.hostId) {
          IconButton({ glyph: $r('app.media.ui_users_round'), label: '群聊', action: this.onGroups })
          IconButton({ glyph: $r('app.media.ui_zap'), label: '自动化', action: this.onAutomations })
        }
        IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: '刷新 Bot', action: () => this.refresh() })
      }.height(52).width('100%').padding({ right: 6 })
      if (this.hostId) {
        HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
          .constraintSize({ maxWidth: '80%' }).alignSelf(ItemAlign.Start).margin({ left: 8, bottom: 4 })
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
          if (this.query.trim()) {
            this.searchResults()
          } else {
            this.botList()
          }
          this.searchBar()
        }
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .bindSheet($$this.filterOpen, this.filterSheet(), { title: { title: '筛选 Bots' }, height: 185,
      showClose: true, preferType: SheetType.BOTTOM, backgroundColor: $r('app.color.orca_panel') })
  }
}

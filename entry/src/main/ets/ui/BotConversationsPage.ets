import { cachedBotHome, openBotHomeConversation, readBotConversations } from '../app/BotConversations';
import { OrcaClientService } from '../app/OrcaClientService';
import { BOTS_ITEMS, BOTS_MOBILE, BotLiveSummary, formatRelativeTime, summarizeBotLive } from '../rpc/BotRpc';
import { BotConversation, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { localized, localizedArgs } from './models/Localized';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { BotSearchCatalog, BotSearchRow, conversationTitle } from './models/BotSearch';
import { BotListPosition } from './models/DetailState';
import { BotAvatar } from './BotAvatar';
import { IconButton, UiIcon } from './IconControls';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { friendlyError, sendError } from './models/Presentation';
import { isDetailSelected } from './models/UiPolish';
import { surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { FloatingSearchBar } from './FloatingSearchBar';

type SearchPhase = 'idle' | 'loading' | 'ready' | 'incomplete';

@Component
export struct BotConversationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop @Watch('syncHost') active: boolean = false;
  @Prop wide: boolean = false;
  @Prop showBack: boolean = false;
  @Prop bottomInset: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @Link botId: string;
  @State private botCollapsed: boolean = false;
  @Prop selectedChat: string = '';
  @Prop selectedHost: string = '';
  @Require scrollPosition: BotListPosition = new BotListPosition();
  onBack: () => void = () => {};
  onOpen: (chat: BotConversation, bot: DesktopBot, verifyHome: boolean) => void = () => {};
  onItems: (bot: DesktopBot) => void = () => {};
  onGroups: () => void = () => {};
  onAutomations: (bot?: DesktopBot) => void = () => {};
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
  @State private botSummaries: Record<string, BotLiveSummary> = {};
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
    this.botSummaries = {};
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
      this.problem = host?.lastError ? friendlyError(host.lastError, localized($r('app.string.bot_connect_failed'))) : '';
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
        this.botSummaries = {};
        if (this.capabilities.includes(BOTS_MOBILE)) {
          this.loadBotSummaries(listing.bots);
        }
        const selected = this.botCollapsed ? '' :
          (this.bots.find(bot => bot.id === this.botId)?.id ?? this.bots[0]?.id ?? '');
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
      }, status => this.botStatus = status, error => friendlyError(error, localized($r('app.string.bot_read_failed'))));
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
      }, error => friendlyError(error, localized($r('app.string.bot_read_chats_failed'))));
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
    if (this.botId === id) {
      this.chatRead.cancel();
      this.chats = [];
      this.resetAction();
      this.botId = '';
      this.botCollapsed = true;
      return;
    }
    this.botCollapsed = false;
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
        target = { id: opened.sessionId, liveSessionId: opened.sessionId, title: localized($r('app.string.bot_new_chat')),
          home: false, agent: bot.agent, worktreeId: bot.folderWorkspaceId };
      }
      if (current()) {
        this.loadChats(true);
        this.onOpen(target, bot, false);
      }
    } catch (error) {
      if (current()) {
        this.actionProblem = sendError(error as Error, localized($r('app.string.bot_open_failed')));
        this.loadChats(true);
      }
    } finally {
      if (request === this.actionRequest) {
        this.actionBusy = false;
      }
    }
  }

  private async loadBotSummaries(bots: DesktopBot[]): Promise<void> {
    const host = this.hostId;
    const epoch = this.epoch;
    const rpc = this.service!.rpcFor(host);
    for (const bot of bots.slice(0, 12)) {
      if (!this.visible || this.hostId !== host || this.epoch !== epoch) {
        return;
      }
      try {
        const tree = await rpc.readBotChatTree(bot.id);
        if (!this.visible || this.hostId !== host || this.epoch !== epoch) {
          return;
        }
        const summary = summarizeBotLive(tree.chats ?? [], this.needsYou[bot.id] ?? 0);
        const next: Record<string, BotLiveSummary> = {};
        for (const key of Object.keys(this.botSummaries)) {
          next[key] = this.botSummaries[key];
        }
        next[bot.id] = summary;
        this.botSummaries = next;
      } catch {
        // Ignore individual chatTree failures; basic bot rows remain usable.
      }
    }
  }

  private botSubtitle(bot: DesktopBot): string {
    const needsCount = this.needsYou[bot.id] ?? 0;
    if (needsCount > 0) {
      return localizedArgs($r('app.string.bot_items_count'), needsCount);
    }
    const summary = this.botSummaries[bot.id];
    if (summary && summary.workingCount > 0) {
      return localizedArgs($r('app.string.bot_working_count'), summary.workingCount);
    }
    if (bot.paused) {
      return localized($r('app.string.queue_paused'));
    }
    return summary?.preview ?? '';
  }

  private botTime(bot: DesktopBot): string {
    const needsCount = this.needsYou[bot.id] ?? 0;
    const summary = this.botSummaries[bot.id];
    if (needsCount > 0 || (summary && summary.workingCount > 0)) {
      return '';
    }
    return formatRelativeTime(summary?.lastActiveAt);
  }

  @Builder
  botRow(bot: DesktopBot) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        BotAvatar({ bot, hostId: this.hostId, service: this.service })
        Column({ space: 3 }) {
          Text(bot.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.botSubtitle(bot)) {
            Row({ space: 6 }) {
              Text(this.botSubtitle(bot)).fontSize(13)
                .fontColor((this.needsYou[bot.id] ?? 0) > 0 ? $r('app.color.orca_warning') : $r('app.color.orca_muted'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              if (this.botTime(bot)) {
                Text(this.botTime(bot)).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
              }
            }.width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if ((this.needsYou[bot.id] ?? 0) > 0) {
          Stack({ alignContent: Alignment.Center }) {
            Text((this.needsYou[bot.id] ?? 0).toString()).fontSize(12).fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF').maxLines(1)
          }.constraintSize({ minWidth: 22 }).height(22).padding({ left: 6, right: 6 }).borderRadius(11)
            .backgroundColor($r('app.color.orca_badge_red'))
        } else {
          DisclosureArrow({ expanded: bot.id === this.botId })
        }
      }
    }.width('100%').constraintSize({ minHeight: 58 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(Color.Transparent)
    .accessibilityText(bot.name + (bot.id === this.botId ? ' · ' + localized($r('app.string.bot_showing')) :
          ' · ' + localized($r('app.string.bot_view'))))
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
          IconButton({ glyph: $r('app.media.ui_message_circle'), label: localized($r('app.string.bot_main_chat')), showLabel: true, filled: true,
            available: !this.actionBusy, action: () => this.openChat(bot, undefined, true) }).margin(4)
        }
        IconButton({ glyph: $r('app.media.ui_message_square_plus'), label: localized($r('app.string.bot_new_conversation')), showLabel: true,
          filled: true, available: !this.actionBusy, action: () => this.openChat(bot) }).margin(4)
        if (this.capabilities.includes(BOTS_ITEMS)) {
          IconButton({ glyph: $r('app.media.ui_clipboard_list'), label: localized($r('app.string.bot_items')), showLabel: true,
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
          Text(chat.closed ? localized($r('app.string.bot_closed')) : localized($r('app.string.bot_main_chat'))).fontSize(12).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%')
    }.constraintSize({ minHeight: 46 }).width('100%')
    .padding({ left: 36, right: 12, top: 6, bottom: 6 }).borderRadius(8)
    .backgroundColor(this.isSelected(chat) ? $r('app.color.orca_list_selected') : $r('app.color.orca_panel'))
    .accessibilityText(conversationTitle(chat) + (chat.closed ? ' · ' + localized($r('app.string.bot_closed')) : '') +
      (this.isSelected(chat) ? ' · ' + localized($r('app.string.session_current_tab')) : ''))
    .onClick(() => this.openChat(bot, chat))
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  @Builder
  botList() {
    Scroll(this.listScroller) {
      Column({ space: 8 }) {
        Column() {
          ForEach(this.displayedBots(), (bot: DesktopBot, index: number) => {
            if (index > 0) {
              Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 60, right: 12 })
            }
            this.botRow(bot)
            if (bot.id === this.botId) {
              Column() {
                this.botActions(bot)
                ReadNotice({ read: this.chatStatus, subject: localized($r('app.string.bot_chats')), retry: () => this.loadChats(true) })
                if (!this.chats.length && (this.chatStatus.phase === 'loading' || this.chatStatus.phase === 'slow')) {
                  LoadingSkeleton({ label: localized($r('app.string.bot_loading_chats')), rows: [0, 1] })
                } else if (this.chatStatus.phase === 'ready' && !this.chats.length) {
                  Notice({ title: localized($r('app.string.bot_no_chats')) })
                }
                ForEach(this.chats, (chat: BotConversation) => {
                  this.chatRow(bot, chat)
                }, (chat: BotConversation) => this.chatKey(bot, chat))
              }.width('100%').padding({ bottom: 4 })
            }
          }, (bot: DesktopBot) => bot.id + '/' + bot.name)
        }.width('100%').borderRadius(16).clip(true).backgroundColor($r('app.color.orca_panel'))
        if (!this.displayedBots().length) {
          Notice({ title: localized($r('app.string.bot_no_filtered')) })
        }
      }.width('100%').padding({ left: 12, right: 12, bottom: this.wide ? 12 : 68 + this.bottomInset })
    }.width('100%').layoutWeight(1).align(Alignment.Top)
    .onAreaChange(() => this.restorePosition())
    .onDidScroll(() => {
      if (!this.restoreOffset && this.active && !this.query.trim() && this.chatStatus.phase === 'ready') {
        this.scrollPosition.save(this.hostId, this.botId, this.listScroller.currentOffset().yOffset);
      }
    })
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
            Notice({ title: localized($r('app.string.bot_searching')) })
          } else {
            LoadingSkeleton({ label: localized($r('app.string.bot_searching')), rows: [0, 1] })
          }
        }
      } else if (this.searchPhase === 'incomplete') {
        ListItem() {
          Notice({ title: localized($r('app.string.bot_search_failed')), action: localized($r('app.string.action_retry')), onAction: () => this.loadSearchChats() })
        }
      } else if (!this.searchMatches.length && this.searchPhase === 'ready') {
        ListItem() {
          Notice({ title: localized($r('app.string.bot_no_match')), action: localized($r('app.string.bot_clear_search')), onAction: () => this.changeQuery('') })
        }
      }
    }.width('100%').layoutWeight(1).padding({ left: 12, right: 12, bottom: this.wide ? 8 : 68 + this.bottomInset })
    .divider({ strokeWidth: 0.5, color: $r('app.color.orca_outline'), startMargin: 16, endMargin: 16 })
  }

  @Builder
  filterSheet() {
    Column() {
      Row() {
        Text($r('app.string.bot_needs_only')).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.needsOnly }).accessibilityText($r('app.string.bot_needs_only'))
          .onChange(on => { this.needsOnly = on; this.filtersChanged(); })
      }.height(54).width('100%').padding({ left: 12, right: 12 })
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      Row() {
        Text($r('app.string.bot_show_paused')).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.showPaused }).accessibilityText($r('app.string.bot_show_paused'))
          .onChange(on => { this.showPaused = on; this.filtersChanged(); })
      }.height(54).width('100%').padding({ left: 12, right: 12 })
    }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      IconButton({ glyph: $r('app.media.ui_list_filter'), label: localized($r('app.string.bot_filter')),
        filled: this.needsOnly || !this.showPaused, action: () => {
          this.searchInput.stopEditing();
          this.filterOpen = true;
        } })
      Search({ value: this.query, placeholder: localized($r('app.string.bot_search_placeholder')), controller: this.searchInput })
        .layoutWeight(1).height(44).borderRadius(22)
        .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
        .placeholderColor($r('app.color.orca_muted')).textFont({ size: 15 })
        .searchIcon({ size: 18, color: $r('app.color.orca_muted') })
        .cancelButton({ style: CancelButtonStyle.INPUT, icon: { size: 16, color: $r('app.color.orca_muted') } })
        .accessibilityText(localized($r('app.string.bot_search_placeholder'))).focusBox(actionFocus())
        .onChange(value => this.changeQuery(value)).onSubmit(() => this.searchInput.stopEditing())
    }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 8 })
    .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
  }

  build() {
    Column() {
      Row() {
        if (this.showBack) {
          ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
        }
        Text('Bots').fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).padding({ left: this.showBack ? 0 : 16 })
        if (this.hostId) {
          IconButton({ glyph: $r('app.media.ui_users_round'), label: localized($r('app.string.bot_groups')), action: this.onGroups })
          IconButton({ glyph: $r('app.media.ui_zap'), label: localized($r('app.string.bot_automations')), action: () => {
            const selectedBot = this.bots.find(entry => entry.id === this.botId);
            this.onAutomations(selectedBot);
          } })
        }
        IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.bot_refresh')), action: () => this.refresh() })
      }.height(52).width('100%').padding({ right: 6 })
      if (this.hostId) {
        HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
          .constraintSize({ maxWidth: '80%' }).alignSelf(ItemAlign.Start).margin({ left: 8, bottom: 4 })
      }
      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.hostId ? localized($r('app.string.bot_wait_connection')) : localized($r('app.string.bot_pair_hint')), detail: this.problem,
          action: this.hostId ? localized($r('app.string.action_reconnect')) : '', onAction: () => this.refresh() })
      } else {
        ReadNotice({ read: this.botStatus, subject: 'Bot', retry: () => this.loadBots(true) })
        if (!this.botsEnabled) {
          Notice({ title: localized($r('app.string.bot_pc_closed')) })
        } else if (this.bots.length === 0) {
          if (this.botStatus.phase === 'loading' || this.botStatus.phase === 'slow') {
            LoadingSkeleton({ label: localized($r('app.string.bot_loading')) })
          } else if (this.botStatus.phase === 'ready') {
            Notice({ title: localized($r('app.string.bot_empty')) })
          }
        } else if (this.wide) {
          this.searchBar()
          if (this.query.trim()) {
            this.searchResults()
          } else {
            this.botList()
          }
        } else {
          Stack({ alignContent: Alignment.Bottom }) {
            Column() {
              if (this.query.trim()) {
                this.searchResults()
              } else {
                this.botList()
              }
            }.width('100%').height('100%')
            FloatingSearchBar({
              query: this.query,
              placeholder: localized($r('app.string.bot_search_placeholder')),
              searchA11y: localized($r('app.string.bot_search_placeholder')),
              filterLabel: localized($r('app.string.bot_filter')),
              filterActive: this.needsOnly || !this.showPaused,
              filterBadgeCount: (this.needsOnly ? 1 : 0) + (!this.showPaused ? 1 : 0),
              showAdd: false,
              bottomInset: this.bottomInset,
              onQueryChange: (value: string) => this.changeQuery(value),
              onSubmit: () => this.searchInput.stopEditing(),
              onFilter: () => {
                this.searchInput.stopEditing();
                this.filterOpen = true;
              }
            })
          }.width('100%').layoutWeight(1)
        }
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.orca_grouped'))
    .bindSheet($$this.filterOpen, this.filterSheet(), { title: { title: localized($r('app.string.bot_filter')) }, height: 185,
      showClose: true, preferType: SheetType.BOTTOM,
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark') })
  }
}

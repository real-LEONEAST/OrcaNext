import { cachedBotHome, pendingBotHome, previewBotDirectory, readBotConversations } from '../app/BotConversations';
import { pairingScope, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import type { BotSyncChange, SharedNeedsYou } from '../app/BotItemCounts';
import { HomeBotHost, HomeBotRow, HomeBots } from '../app/HomeBots';
import { affectsBot, ReadChange, ReadChanges } from '../app/ViewedActivity';
import { BotViewport, OrcaClientService } from '../app/OrcaClientService';
import { BOTS_ITEMS, BOTS_MOBILE, BotLiveSummary, formatRelativeTime, summarizeBotLive } from '../rpc/BotRpc';
import { BotConversation, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { homePinKey, HomePinState } from '../storage/HomeBotPins';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { BotChatRows, botChatGlyph, chatBadges, chatStatusLabel, isChatActivityUnread } from './BotChatRows';
import { BotCreateSheet } from './BotCreateSheet';
import { botEntry, BotEntry, BotCreateKind, BotCreateTarget, createTargets } from './models/BotCreateTargets';
import { BotAvatar } from './BotAvatar';
import { FloatingSearchBar, InlineSearchField } from './FloatingSearchBar';
import { HomeBotList, homePinMenu, watchHomePins } from './HomeBotList';
import { IconButton, UiIcon } from './IconControls';
import { shouldShowCachedReadOnly, withGestureBottom } from './models/Batch1Polish';
import { BotSearchCatalog, BotSearchRow, conversationTitle } from './models/BotSearch';
import { BotListPosition } from './models/DetailState';
import { HomeListItem } from './models/HomeBotList';
import { localized, localizedArgs } from './models/Localized';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { friendlyError, sendError, visibleConnectionError } from './models/Presentation';
import { isDetailSelected } from './models/UiPolish';
import { DIVIDER_INSET_AVATAR, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { UnreadDotBadge, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import {
  META,
  PAGE_TITLE,
  ROW_SUBTITLE,
  ROW_TITLE,
  ROW_TITLE_MEDIUM,
  TABULAR_NUMS_FEATURE,
  lineHeightFp
} from './theme/Typography';

type SearchPhase = 'idle' | 'loading' | 'ready' | 'incomplete';

@Component
export struct BotConversationsPage {
  viewport?: BotViewport;
  @Require service?: OrcaClientService = undefined;
  readChanges?: ReadChanges;
  private stopReads?: () => void;
  private readonly treeVersions = new Map<string, number>();
  private nextTree = 0;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop @Watch('syncHost') active: boolean = false;
  @Prop wide: boolean = false;
  @Prop showBack: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @Link botId: string;
  onSelection?: (id: string) => void;
  @Prop selectedChat: string = '';
  @Prop selectedHost: string = '';
  @Require scrollPosition: BotListPosition = new BotListPosition();
  onBack: () => void = () => {};
  onOpen: (chat: BotConversation, bot: DesktopBot, verifyHome: boolean) => void = () => {};
  onItems: (bot: DesktopBot) => void = () => {};
  onPair: () => void = () => {};
  onCreateGroup: (hostId: string) => void = () => {};
  @Prop @Watch('refreshOnReturn') refreshVersion: number = 0;
  @Prop @Watch('syncCounts') sharedNeedsYou?: SharedNeedsYou = undefined;
  @Prop @Watch('syncChats') chatRefreshSignal?: BotSyncChange = undefined;
  onRefreshCounts?: () => void;
  private pendingRefresh = false;
  @State private createOpen: boolean = false;
  @State private createKind: BotCreateKind = 'bot';
  private menuHosts?: HomeBotHost[];
  private menuKind?: BotCreateKind;
  private sheetTargets?: BotCreateTarget[];
  private pendingGroup?: BotCreateTarget;
  private createBusy = false;
  @State private refreshing: boolean = false;
  onGroups: () => void = () => {};
  onGroupOpen?: (hostId: string, groupId: string) => void;
  onHomeBotOpen?: (row: HomeBotRow) => void;
  onSearchChat?: (row: HomeBotRow, chat: BotConversation) => void;
  onAutomations: (bot?: DesktopBot) => void = () => {};
  onSwitchHost: (host: HostProfile) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private bots: DesktopBot[] = [];
  @State private homeRows: HomeBotRow[] = [];
  @State private homeHosts: HomeBotHost[] = [];
  @State private pins: HomePinState = { keys: [], folded: [] };
  private stopPins?: () => void;
  private catalog?: HomeBots;
  private pendingExpand?: HomeBotRow;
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
  @State private homeMatches: Record<string, BotConversation[]> = {};
  @State private searchPhase: SearchPhase = 'idle';
  private readonly listScroller = new Scroller();
  private readonly searchScroller = new Scroller();
  private readonly searchInput = new SearchController();
  private readonly searchCatalog = new BotSearchCatalog();
  private readonly homeSearch = new BotSearchCatalog();
  private searchScope: string = '';
  private readonly chatRequests = new Map<string, Promise<BotConversation[]>>();
  private restoreOffset = true;
  private restoreTimer = -1;
  private readonly pageId = nextReadPage();
  private readonly botRead = new PageRead();
  private readonly chatRead = new PageRead();
  private stopObserving?: () => void;
  private visible = false;
  private epoch = 0;
  private directoryIdentity = '';
  private previewTicket = 0;
  private actionRequest = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.stopPins = watchHomePins(this.getUIContext(), state => this.pins = state);
    if (this.acrossHosts()) {
      this.catalog = new HomeBots(this.service!, (rows, hosts) => {
        this.homeRows = rows;
        this.homeHosts = hosts;
        this.syncHomeSearch();
      });
    }
    this.syncCounts();
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
    this.stopReads = this.readChanges?.observe(change => this.refreshRead(change));
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.resetCreation();
    this.viewport?.clear();
    clearTimeout(this.restoreTimer);
    this.stopObserving?.();
    this.stopReads?.();
    this.stopPins?.();
    this.catalog?.stop();
    this.homeSearch.reset();
    this.cancelReads();
    this.resetAction();
  }

  // A legacy host-only route has no way to open another host's chat.
  private acrossHosts(): boolean {
    return !this.showBack && !!this.onHomeBotOpen;
  }

  private hasHomeRows(): boolean {
    return this.homeRows.length > 0 || this.homeHosts.some(host => host.groups.length > 0);
  }

  private syncCatalog(refresh: boolean): void {
    if (refresh) {
      this.searchScope = '';
    }
    this.catalog?.sync(this.service!.listHostSnapshots(), refresh, true, !!this.onGroupOpen, true, undefined,
      this.viewport?.options(this.botId, this.hostId));
  }

  private syncCounts(): void {
    this.catalog?.setSharedNeedsYou(this.sharedNeedsYou);
    if (this.sharedNeedsYou) {
      this.needsYou = this.sharedNeedsYou[this.hostId] ?? {};
      this.filtersChanged();
    }
  }

  private syncChats(): void {
    const change = this.chatRefreshSignal;
    if (!change || !this.visible) return;
    if (!this.active) {
      this.pendingRefresh = true;
      return;
    }
    const id = change.hostId;
    const host = this.service!.getHostSnapshot(id);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== change.epoch ||
      (!this.acrossHosts() && id !== this.hostId)) return;
    if (change.catalog) {
      this.catalog?.sync(this.service!.listHostSnapshots(), true, true, !!this.onGroupOpen, true, id,
        this.viewport?.options(this.botId, this.hostId));
      if (this.hostId === id) this.loadBots(true);
    }
    const ids = change.chatBotIds;
    if (ids && !ids.length) return;
    if (!change.catalog) {
      this.catalog?.refreshLive(id, ids);
      if (!this.catalog && this.capabilities.includes(BOTS_MOBILE)) {
        this.loadBotSummaries(this.bots, ids);
      }
    }
    const matching = this.acrossHosts() ?
      this.homeRows.filter(row => row.hostId === id && !row.stale).map(row => row.bot) : this.bots;
    for (const bot of matching) {
      if (ids && !ids.includes(bot.id)) continue;
      if (!this.query.trim() && (id !== this.hostId || bot.id !== this.botId || change.catalog)) continue;
      this.refreshRead({ hostId: id, epoch: change.epoch, botId: bot.id, worktreeId: 'folder:' + bot.folderWorkspaceId });
    }
  }

  private cancelReads(): void {
    this.previewTicket++;
    this.botRead.cancel();
    this.chatRead.cancel();
    this.chatRequests.clear();
    this.treeVersions.clear();
    this.botStatus = new ReadState();
    this.chatStatus = new ReadState();
    this.resetSearch();
  }

  private hostChanged(): void {
    this.epoch = 0;
    this.resetCreation();
    this.directoryIdentity = '';
    if (this.bots.length || this.query) {
      this.clearSearchFocus();
    }
    if (!this.acrossHosts()) {
      this.query = '';
    }
    if (this.pendingExpand?.hostId !== this.hostId) {
      this.pendingExpand = undefined;
    }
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
      this.resetCreation();
      return;
    }
    if (this.createOpen && this.sheetTargets && !this.sheetTargets.some(target => this.connectedTarget(target))) {
      this.creationNotice(this.createBusy ? $r('app.string.remembered_write_unknown_roster') : $r('app.string.agent_problem_target_changed'));
      this.resetCreation();
    }
    const resume = this.pendingRefresh;
    this.pendingRefresh = false;
    this.syncCatalog(resume);
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    const identity = this.state === ConnectionState.Failed || host?.fault?.action === 'pair' ? '' : pairingScope(host?.profile);
    const changed = identity !== this.directoryIdentity;
    const epoch = this.state === ConnectionState.Connected ? host?.connectionEpoch ?? 0 : 0;
    if (changed || this.epoch !== epoch || !identity) {
      this.cancelReads();
      this.resetAction();
      this.capabilities = [];
      this.botSummaries = {};
      this.needsYou = {};
      if (!identity || changed) {
        this.bots = [];
        this.chats = [];
        this.botsEnabled = true;
        this.restoreOffset = true;
      }
      if (this.epoch || !identity) this.pendingExpand = undefined;
      this.epoch = epoch;
      this.directoryIdentity = identity;
      if (identity) this.previewDirectory();
    }
    if (identity && epoch) {
      this.problem = '';
      this.loadBots(resume);
    } else {
      this.problem = host ? visibleConnectionError(host, localized($r('app.string.bot_connect_failed'))) : '';
    }
  }

  private previewDirectory(): void {
    const id = this.hostId;
    const bot = this.botId;
    const identity = this.directoryIdentity;
    const ticket = ++this.previewTicket;
    const current = (): boolean => this.visible && this.active && ticket === this.previewTicket &&
      id === this.hostId && identity === this.directoryIdentity;
    if (!this.acrossHosts() && !this.bots.length) {
      snapshots.read(id, snapshotKind('bots', identity)).then(page => {
        if (current() && this.botStatus.phase !== 'ready' && !this.bots.length && page?.payload.listing) {
          this.bots = page.payload.listing.bots;
        }
      });
    }
    if (bot && !this.chats.length) {
      previewBotDirectory(id, identity, bot, current).then(page => {
        if (page && current() && bot === this.botId && this.chatStatus.phase !== 'ready' && !this.chats.length) {
          this.chats = page.chats;
        }
      });
    }
  }

  private loadBots(force: boolean): void {
    const rpc = this.service!.rpcFor(this.hostId);
    this.botRead.ensure<DesktopBotList>(this.pageId, 'bots.list', this.epoch, true, force,
      async () => {
        const shared = this.catalog?.listingFor(this.hostId);
        if (shared) {
          return await shared;
        }
        const status = await rpc.readHostCapabilities(force).catch(() => undefined);
        const listing = await rpc.listBots(force);
        return { bots: listing.bots, botsEnabled: listing.botsEnabled, needsYou: listing.needsYou,
          capabilities: status?.capabilities };
      }, listing => {
        this.capabilities = listing.capabilities ?? [];
        this.botsEnabled = listing.botsEnabled !== false;
        this.bots = listing.bots;
        this.needsYou = this.sharedNeedsYou ? this.sharedNeedsYou[this.hostId] ?? {} : listing.needsYou ?? {};
        this.botSummaries = {};
        if (!this.catalog && this.capabilities.includes(BOTS_MOBILE)) {
          this.loadBotSummaries(listing.bots);
        }
        const requested = this.pendingExpand?.hostId === this.hostId ? this.pendingExpand.bot.id : '';
        this.pendingExpand = undefined;
        // No automatic selection on wide screens. Keep an explicit disclosure or restored route only.
        const selected = this.botsEnabled ?
          (this.bots.find(bot => bot.id === (requested || this.botId))?.id ?? '') : '';
        if (selected !== this.botId || !this.botsEnabled) {
          this.chatRead.cancel();
          this.chats = [];
          this.chatStatus = new ReadState();
          this.resetAction();
        }
        if (requested || selected !== this.botId || !this.botsEnabled) {
          this.onSelection?.(this.botsEnabled && requested === selected ? selected : '');
        }
        this.botId = selected;
        if (!this.acrossHosts()) {
          this.resetSearch();
        }
        if (selected) {
          this.loadChats(force);
        }
        if (!this.acrossHosts() && this.query.trim()) {
          this.loadSearchChats();
        }
      }, status => this.botStatus = status, error => friendlyError(error, localized($r('app.string.bot_read_failed'))));
  }

  private loadChats(force: boolean): void {
    const bot = this.bots.find(entry => entry.id === this.botId);
    if (!bot || this.state !== ConnectionState.Connected) {
      return;
    }
    this.previewDirectory();
    this.chatRead.ensure<BotConversation[]>(this.pageId, 'bots.chats', this.epoch, true, force,
      () => this.readChats(bot, force), chats => {
        this.previewTicket++;
        this.chats = chats;
        if (!this.acrossHosts() && this.query.trim()) {
          this.searchCatalog.setChats(bot.id, chats);
          this.updateMatches();
        }
      }, status => {
        this.chatStatus = status;
        this.restorePosition();
      }, error => friendlyError(error, localized($r('app.string.bot_read_chats_failed'))));
  }

  private refreshRead(change: ReadChange): void {
    const host = this.service!.getHostSnapshot(change.hostId);
    if (!this.visible || host?.state !== ConnectionState.Connected || host.connectionEpoch !== change.epoch) {
      return;
    }
    const selected = this.bots.find(bot => bot.id === this.botId && affectsBot(change, this.hostId, bot));
    if (selected) {
      this.loadChats(true);
    }
    if (this.active) {
      const affected = (this.acrossHosts() ?
        this.homeRows.filter(item => affectsBot(change, item.hostId, item.bot)).map(item => item.bot.id) :
        this.bots.filter(item => affectsBot(change, this.hostId, item)).map(item => item.id));
      if (affected.length) {
        if (this.catalog) {
          this.catalog.refreshLive?.(change.hostId, affected);
        } else if (this.capabilities.includes(BOTS_MOBILE)) {
          this.loadBotSummaries(this.bots, affected);
        }
      }
    }
    if (!this.query.trim()) {
      return;
    }
    const across = this.acrossHosts();
    const row = this.homeRows.find(item => affectsBot(change, item.hostId, item.bot));
    const bot = across ? row?.bot : this.bots.find(item => affectsBot(change, this.hostId, item));
    if (!bot || (!across && selected)) {
      return;
    }
    const scope = this.searchScope;
    const key = JSON.stringify([change.hostId, bot.id, change.epoch]);
    const request = this.readChats(bot, !selected, change.hostId);
    const version = this.treeVersions.get(key);
    const current = (): boolean => this.visible && !!this.query.trim() && this.searchScope === scope &&
      this.treeVersions.get(key) === version && this.service!.getHostSnapshot(change.hostId)?.connectionEpoch === change.epoch;
    request.then(chats => {
      if (!current()) {
        return;
      }
      if (across && row) {
        this.homeSearch.setChats(row.key, chats);
        this.updateHomeMatches();
      } else {
        this.searchCatalog.setChats(bot.id, chats);
        this.updateMatches();
      }
    }).catch(() => {
      if (current()) this.searchPhase = 'incomplete';
    });
  }

  private readChats(bot: DesktopBot, force: boolean = false, hostId: string = this.hostId): Promise<BotConversation[]> {
    const epoch = this.service!.getHostSnapshot(hostId)?.connectionEpoch;
    const key = JSON.stringify([hostId, bot.id, epoch]);
    const pending = this.chatRequests.get(key);
    if (pending && !force) {
      return pending;
    }
    const version = ++this.nextTree;
    this.treeVersions.set(key, version);
    const current = (): boolean => this.visible && this.treeVersions.get(key) === version &&
      this.service!.getHostSnapshot(hostId)?.connectionEpoch === epoch;
    const fetch = async (): Promise<BotConversation[]> => {
      const listing = await this.catalog?.listingFor(hostId);
      if (!current()) {
        throw new Error('Superseded Bot directory');
      }
      const mobile = (listing?.capabilities ?? (hostId === this.hostId ? this.capabilities : [])).includes(BOTS_MOBILE);
      const chats = await readBotConversations(this.service!.rpcFor(hostId), bot, mobile);
      if (!current()) {
        throw new Error('Superseded Bot directory');
      }
      return chats;
    };
    const request: Promise<BotConversation[]> = fetch().finally(() => {
      if (this.chatRequests.get(key) === request) {
        this.chatRequests.delete(key);
      }
    });
    this.chatRequests.set(key, request);
    return request;
  }

  private resetSearch(): void {
    this.searchCatalog.reset();
    this.searchMatches = [];
    this.searchPhase = 'idle';
  }

  private updateHomeMatches(): void {
    const matches: Record<string, BotConversation[]> = {};
    const term = this.query.trim().toLowerCase();
    for (const row of this.homeRows) {
      const chats = this.homeSearch.matchingChats(row.key, term);
      if (chats.length) {
        matches[row.key] = chats;
      }
    }
    this.homeMatches = matches;
  }

  // Search a host-scoped catalog, independent of disclosure state. A result
  // opens on its own host without selecting a Bot or changing the active host.
  private syncHomeSearch(force: boolean = false): void {
    if (!this.query.trim() || !this.active || !this.visible) {
      return;
    }
    const scope = JSON.stringify(this.homeRows.map(row =>
      [row.key, row.stale, this.service!.getHostSnapshot(row.hostId)?.connectionEpoch]));
    if (!force && scope === this.searchScope) {
      return;
    }
    this.searchScope = scope;
    this.homeSearch.reset();
    this.homeMatches = {};
    this.searchPhase = 'loading';
    this.homeSearch.readRows<HomeBotRow>(this.homeRows.filter(row => !row.stale), row => row.key,
      row => this.readChats(row.bot, force, row.hostId), () => this.updateHomeMatches(), incomplete => {
      this.searchPhase = incomplete ? 'incomplete' : 'ready';
    });
  }

  private displayedBots(): DesktopBot[] {
    return this.bots.filter(bot => (!this.needsOnly || (this.needsYou[bot.id] ?? 0) > 0) &&
      (this.showPaused || !bot.paused));
  }

  private filtersChanged(): void {
    if (!this.acrossHosts() && this.query.trim()) {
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
      this.homeSearch.reset();
      this.searchScope = '';
      this.homeMatches = {};
      this.resetSearch();
      this.restoreOffset = true;
      this.restorePosition();
    } else if (this.acrossHosts()) {
      this.syncHomeSearch();
      this.updateHomeMatches();
      this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 });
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
    if (!this.visible || !this.active) return;
    this.onRefreshCounts?.();
    this.refreshOnReturn();
  }

  private refreshOnReturn(): void {
    if (!this.visible || !this.active) {
      this.pendingRefresh = true;
      return;
    }
    this.syncCatalog(true);
    if (this.state === ConnectionState.Connected) {
      this.loadBots(true);
    } else if (this.hostId) {
      this.service!.connect(this.hostId).catch(() => {});
    }
  }

  private expandBot(bot: DesktopBot, row?: HomeBotRow): void {
    this.searchInput.stopEditing();
    if (row && (row.hostId !== this.hostId || this.botStatus.phase !== 'ready')) {
      const host = this.service!.getHostSnapshot(row.hostId);
      if (host?.state === ConnectionState.Connected) {
        this.pendingExpand = row;
        if (row.hostId !== this.hostId) {
          this.onSwitchHost(host.profile);
        }
      }
      return;
    }
    this.selectBot(bot.id);
  }

  private selectBot(id: string): void {
    if (this.botId === id) {
      this.chatRead.cancel();
      this.chats = [];
      this.resetAction();
      this.botId = '';
      this.chatStatus = new ReadState();
      this.onSelection?.('');
      return;
    }
    if (this.botId !== id && this.state === ConnectionState.Connected) {
      this.chatRead.cancel();
      this.restoreOffset = true;
      this.chats = [];
      this.resetAction();
      this.botId = id;
      this.onSelection?.(id);
      this.loadChats(false);
    }
  }

  private isSelected(chat: BotConversation, row?: HomeBotRow): boolean {
    return isDetailSelected(this.wide, row?.hostId ?? this.hostId, this.selectedHost, chat.id, this.selectedChat);
  }

  private chatKey(bot: DesktopBot, chat: BotConversation): string {
    return JSON.stringify([bot.id, chat]);
  }

  private resetAction(): void {
    this.actionRequest++;
    this.actionBusy = false;
    this.actionProblem = '';
  }

  private openChat(bot: DesktopBot, chat?: BotConversation, home: boolean = false): void {
    if ((!home && !chat) || this.actionBusy || this.state !== ConnectionState.Connected ||
      this.botStatus.phase !== 'ready') {
      return;
    }
    this.actionProblem = '';
    const host = this.hostId;
    this.actionRequest++;
    this.searchInput.stopEditing();
    if (!this.query.trim()) {
      this.scrollPosition.save(host, bot.id, this.listScroller.currentOffset().yOffset);
    }
    if (chat && (!chat.home || chat.closed || !this.capabilities.includes(BOTS_MOBILE))) {
      this.onOpen(chat, bot, false);
      return;
    }
    const identity = pairingScope(this.service!.getHostSnapshot(host)?.profile);
    const cached = cachedBotHome(this.service!.chatTails, host, bot, chat, identity);
    this.onOpen(cached ?? pendingBotHome(bot), bot, true);
  }

  private readonly summaryReads = new Map<string, number>();

  private async loadBotSummaries(bots: DesktopBot[], ids?: string[]): Promise<void> {
    const host = this.hostId;
    const epoch = this.epoch;
    const rpc = this.service!.rpcFor(host);
    const identity = this.directoryIdentity;
    for (const bot of bots.slice(0, 12)) {
      if (ids && !ids.includes(bot.id)) continue;
      const version = ++this.nextTree;
      this.summaryReads.set(bot.id, version);
      if (!this.visible || !this.active || this.hostId !== host || this.epoch !== epoch) {
        if (this.visible && !this.active) this.pendingRefresh = true;
        return;
      }
      try {
        const tree = await rpc.readBotChatTree(bot.id);
        if (!this.visible || this.hostId !== host || this.epoch !== epoch || this.directoryIdentity !== identity) return;
        if (this.summaryReads.get(bot.id) !== version) continue;
        const summary = summarizeBotLive(tree.chats ?? [], 0);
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

  private botHasNeedsYou(bot: DesktopBot, row?: HomeBotRow): boolean {
    const needsCount = row?.needsYouCount ?? this.needsYou[bot.id] ?? 0;
    if (needsCount > 0 || row?.needsYou) {
      return true;
    }
    return this.botSummaries[bot.id]?.state === 'needs-you';
  }

  private botWorkerCount(bot: DesktopBot, row?: HomeBotRow): number {
    return row?.workerCount ?? this.botSummaries[bot.id]?.workerCount ?? 0;
  }

  private botUnread(bot: DesktopBot, row?: HomeBotRow): boolean {
    if (bot.paused || row?.stale) {
      return false;
    }
    return (row?.unread ?? this.botSummaries[bot.id]?.unread) === true;
  }

  private botSubtitle(bot: DesktopBot, row?: HomeBotRow): string {
    const needsCount = row?.needsYouCount ?? this.needsYou[bot.id] ?? 0;
    const prefix = row ? row.hostName + ' · ' : '';
    if (needsCount > 0) {
      return prefix + localizedArgs($r('app.string.bot_items_count'), needsCount);
    }
    if (this.botHasNeedsYou(bot, row)) {
      return prefix + localized($r('app.string.bot_items_group_needs_you'));
    }
    const summary = row ?? this.botSummaries[bot.id];
    if (summary && summary.workingCount > 0) {
      return prefix + localizedArgs($r('app.string.bot_working_count'), summary.workingCount);
    }
    const workers = this.botWorkerCount(bot, row);
    if (workers > 0) {
      return prefix + localizedArgs($r('app.string.bot_workers_running'), workers);
    }
    if (bot.paused) {
      return prefix + localized($r('app.string.queue_paused'));
    }
    return summary?.preview ? prefix + summary.preview : row?.hostName ?? '';
  }

  private botTime(bot: DesktopBot, row?: HomeBotRow): string {
    const summary = row ?? this.botSummaries[bot.id];
    if (this.botHasNeedsYou(bot, row) || (summary && summary.workingCount > 0) || this.botWorkerCount(bot, row) > 0) {
      return '';
    }
    return formatRelativeTime(summary?.lastActiveAt);
  }

  private entry(): BotEntry {
    return this.acrossHosts() ? botEntry(this.homeHosts, this.hasHomeRows()) : 'none';
  }

  private clearSearchFocus(): void {
    this.getUIContext().getFocusController().clearFocus();
  }

  private creationNotice(message: Resource): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: localized(message) });
    } catch {
      // The window may already be closing.
    }
  }

  private resetCreation(): void {
    this.menuHosts = undefined;
    this.menuKind = undefined;
    this.pendingGroup = undefined;
    this.sheetTargets = undefined;
    this.createBusy = false;
    this.createOpen = false;
  }

  private connectedTarget(target: BotCreateTarget): boolean {
    const host = this.service!.getHostSnapshot(target.hostId);
    return host?.state === ConnectionState.Connected && host.connectionEpoch === target.epoch;
  }

  private startCreate(kind: BotCreateKind, hosts: HomeBotHost[] = this.homeHosts): void {
    if (!this.visible || !this.active || this.sheetTargets || this.createOpen) return;
    const targets = createTargets(this.homeHosts, kind);
    if (!targets.length) {
      const loading = this.homeHosts.some(host => host.creation?.bot === 'loading');
      this.creationNotice(loading ? $r('app.string.bot_loading') : $r('app.string.bot_create_no_target'));
      return;
    }
    const offered = createTargets(hosts, kind);
    if (offered.length !== targets.length || targets.some(target => !this.connectedTarget(target) ||
      !offered.some(row => row.hostId === target.hostId && row.epoch === target.epoch))) {
      this.creationNotice($r('app.string.agent_problem_target_changed'));
      this.refresh();
      return;
    }
    this.clearSearchFocus();
    if (kind === 'group' && targets.length === 1) {
      this.onCreateGroup(targets[0].hostId);
      return;
    }
    this.sheetTargets = targets;
    this.createKind = kind;
    this.createOpen = true;
  }

  private chooseGroup(target: BotCreateTarget): void {
    if (!this.createOpen || this.createKind !== 'group' || this.pendingGroup) return;
    this.pendingGroup = target;
    this.createOpen = false;
  }

  private createDismissed(): void {
    const target = this.pendingGroup;
    this.resetCreation();
    if (!target || !this.visible || !this.active) return;
    if (!this.connectedTarget(target) || !createTargets(this.homeHosts, 'group')
      .some(row => row.hostId === target.hostId && row.epoch === target.epoch)) {
      this.creationNotice($r('app.string.agent_problem_target_changed'));
      this.refresh();
      return;
    }
    this.onCreateGroup(target.hostId);
  }

  private dismissCreation(action: DismissSheetAction): void {
    if (!this.createBusy && !this.pendingGroup) action.dismiss();
  }

  private menuOpening(): void {
    this.menuKind = undefined;
    this.menuHosts = this.homeHosts.slice();
  }

  private queueCreation(kind: BotCreateKind): void {
    if (this.menuHosts && !this.menuKind) this.menuKind = kind;
  }

  private menuClosed(): void {
    const hosts = this.menuHosts;
    const kind = this.menuKind;
    this.menuHosts = undefined;
    this.menuKind = undefined;
    if (hosts && kind) this.startCreate(kind, hosts);
  }

  private creationMenu(): MenuElement[] {
    return [
      { value: localized($r('app.string.bot_create_new')), action: () => this.queueCreation('bot') },
      { value: localized($r('app.string.bot_create_group')), action: () => this.queueCreation('group') }
    ];
  }

  @Builder
  private createSheet() {
    BotCreateSheet({ service: this.service, kind: this.createKind, hosts: this.homeHosts,
      onCancel: () => this.createOpen = false,
      onTarget: (target: BotCreateTarget) => this.sheetTargets = [target],
      onBusy: (busy: boolean) => this.createBusy = busy,
      onGroup: (target: BotCreateTarget) => this.chooseGroup(target),
      onCreated: (row: HomeBotRow) => {
        if (!this.visible || !this.active || !this.createOpen) return;
        this.createOpen = false;
        this.refresh();
        this.onHomeBotOpen?.(row);
      } })
  }

  @Builder
  private createAction() {
    if (this.entry() === 'both') {
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 20, tint: $r('app.color.orca_ink') })
      }.width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .accessibilityText($r('app.string.bot_create_options')).bindMenu(this.creationMenu(), {
          onWillAppear: () => this.menuOpening(),
          onDisappear: () => this.menuClosed()
        })
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    } else if (this.entry() === 'bot') {
      IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bot_create_new')),
        action: () => this.startCreate('bot') })
    } else if (this.entry() === 'group') {
      IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.bot_create_group')),
        action: () => this.startCreate('group') })
    }
  }

  private emptyMessage(): string {
    if (!this.acrossHosts()) return localized($r('app.string.bot_empty'));
    if (this.homeHosts.some(host => host.creation?.bot === 'loading')) return localized($r('app.string.bot_loading'));
    if (this.homeHosts.some(host => host.creation?.bot === 'unreadable')) return localized($r('app.string.bot_read_failed'));
    if (this.homeHosts.some(host => host.creation?.bot === 'unsupported')) return localized($r('app.string.bot_create_old'));
    return localized($r('app.string.bot_pc_closed'));
  }

  @Builder
  private refreshableList() {
    Refresh({ refreshing: $$this.refreshing }) {
      Column() {
        this.botList()
      }.width('100%').height('100%')
    }.width('100%').layoutWeight(1).onRefreshing(() => {
      this.refresh();
      const reads = this.homeHosts.map(host => this.catalog?.listingFor(host.hostId)?.catch(() => undefined));
      Promise.all(reads).then(() => { if (this.visible) this.refreshing = false; });
    })
  }

  private botVisibility(row: HomeBotRow | undefined, visible: boolean): void {
    if (!row || !this.catalog || !this.service) return;
    this.viewport?.change(row.hostId, row.bot.id, visible, this.botId, this.catalog, this.service,
      () => this.visible && this.active && !!this.catalog, this.hostId);
  }

  @Builder
  botRow(bot: DesktopBot, row?: HomeBotRow) {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 12 }) {
          Stack({ alignContent: Alignment.BottomEnd }) {
            BotAvatar({ bot, hostId: row?.hostId ?? this.hostId, avatarSize: 40, service: this.service })
            if ((row?.workingCount ?? this.botSummaries[bot.id]?.workingCount ?? 0) > 0) {
              Stack({ alignContent: Alignment.Center }) {
                WorkingSpinnerRing({ ringSize: 12, paused: !this.active })
              }
              .width(16).height(16).borderRadius(8)
              .backgroundColor($r('app.color.orca_panel'))
              .offset({ x: 3, y: 3 })
            } else if (!this.botHasNeedsYou(bot, row) && this.botUnread(bot, row)) {
              Row()
                .width(12).height(12)
                .backgroundColor($r('app.color.orca_status_done'))
                .border({ width: 2, color: $r('app.color.orca_panel') })
                .borderRadius(6)
                .offset({ x: 2, y: 2 })
            }
          }.width(40).height(40).flexShrink(0)

          Column({ space: 3 }) {
            Text(bot.name)
              .fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(this.botUnread(bot, row) ? FontWeight.Bold : FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.botSubtitle(bot, row)) {
              Row({ space: 8 }) {
                Text(this.botSubtitle(bot, row))
                  .fontSize(ROW_SUBTITLE.fontSize)
                  .lineHeight(lineHeightFp(ROW_SUBTITLE))
                  .fontColor(this.botHasNeedsYou(bot, row) ?
                    $r('app.color.orca_status_question') : $r('app.color.orca_secondary'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                if (this.botTime(bot, row)) {
                  Text(this.botTime(bot, row))
                    .fontSize(META.fontSize)
                    .lineHeight(lineHeightFp(META))
                    .fontFeature(TABULAR_NUMS_FEATURE)
                    .fontColor($r('app.color.orca_muted'))
                    .maxLines(1).flexShrink(0)
                }
              }.width('100%').alignItems(VerticalAlign.Center)
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)

          if ((row?.needsYouCount ?? this.needsYou[bot.id] ?? 0) > 0) {
            UnreadDotBadge({ count: row?.needsYouCount ?? this.needsYou[bot.id] ?? 0, showCount: true, tone: 'danger' })
          } else if (this.botHasNeedsYou(bot, row)) {
            UnreadDotBadge({ count: 1, showCount: false, tone: 'question',
              label: localized($r('app.string.bot_items_group_needs_you')) })
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .constraintSize({ minHeight: 64 })
      .padding({ left: 14, right: 6, top: 10, bottom: 10 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent)
      .accessibilityText(localized($r('app.string.bot_open')) + ' ' + bot.name + (row ? ' · ' + row.hostName : ''))
      .onClick(() => {
        this.searchInput.stopEditing();
        if (row?.stale) return;
        if (row && this.onHomeBotOpen) {
          this.onHomeBotOpen(row);
        } else {
          this.openChat(bot, undefined, true);
        }
      })
      .bindContextMenu(homePinMenu(homePinKey(row?.hostId ?? this.hostId, 'bot', bot.id),
        this.pins.keys.includes(homePinKey(row?.hostId ?? this.hostId, 'bot', bot.id)), this.getUIContext()),
        ResponseType.LongPress)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })

      Button({ type: ButtonType.Normal }) {
        DisclosureArrow({ expanded: (!row || row.hostId === this.hostId) && bot.id === this.botId })
      }
      .width(38).height(44).padding(0).borderRadius(10)
      .backgroundColor(Color.Transparent)
      .accessibilityText(bot.name + ((!row || row.hostId === this.hostId) && bot.id === this.botId ?
        ' · ' + localized($r('app.string.bot_showing')) :
        ' · ' + localized($r('app.string.bot_view'))))
      .onClick(() => this.expandBot(bot, row))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    }.width('100%').padding({ right: 6 }).alignItems(VerticalAlign.Center)
    .onVisibleAreaChange([0], (visible: boolean) => this.botVisibility(row, visible))
    .onDisAppear(() => this.botVisibility(row, false))
  }

  @Builder
  botActions(bot: DesktopBot) {
    if (this.capabilities.includes(BOTS_MOBILE)) {
      Flex({ wrap: FlexWrap.Wrap }) {
        if (!this.chats.some(chat => chat.home && !chat.closed)) {
          IconButton({ glyph: $r('app.media.ui_message_circle'), label: localized($r('app.string.bot_main_chat')), showLabel: true, filled: true,
            available: !this.actionBusy, action: () => this.openChat(bot, undefined, true) }).margin(4)
        }
        IconButton({ glyph: $r('app.media.ui_calendar_clock'), label: localized($r('app.string.bot_automations')),
          showLabel: true, filled: true, available: !this.actionBusy, action: () => {
            const selectedBot = this.bots.find(entry => entry.id === bot.id);
            if (selectedBot) this.onAutomations(selectedBot);
          } }).margin(4)
        if (this.capabilities.includes(BOTS_ITEMS)) {
          IconButton({ glyph: $r('app.media.ui_clipboard_list'), label: localized($r('app.string.bot_items')), showLabel: true,
            filled: true, available: !this.actionBusy, action: () => {
              this.searchInput.stopEditing();
              this.onItems(bot);
            } }).margin(4)
        }
      }.padding({ left: 10, right: 10, top: 4, bottom: 4 })
    }
    if (this.actionProblem) {
      Notice({ title: this.actionProblem })
    }
  }

  @LocalBuilder
  chatRow(bot: DesktopBot, chat: BotConversation) {
    this.conversationButton(bot, chat)
  }

  @Builder
  private conversationButton(bot: DesktopBot, chat: BotConversation, row?: HomeBotRow) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        UiIcon({
          glyph: botChatGlyph(chat),
          iconSize: 16,
          tint: this.isSelected(chat, row) ? $r('app.color.orca_brand_accent') : $r('app.color.orca_muted')
        })
        Text(conversationTitle(chat))
          .fontSize(ROW_SUBTITLE.fontSize)
          .lineHeight(lineHeightFp(ROW_SUBTITLE))
          .fontWeight(isChatActivityUnread(chat) ? FontWeight.Bold : FontWeight.Regular)
          .fontColor(this.isSelected(chat, row) ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        chatBadges(chat, chat.origin === 'automation' ? chat.lastActiveAt : undefined, !this.active)
        if (chat.closed || (chat.home && chat.title)) {
          Text(chat.closed ? localized($r('app.string.bot_closed')) : localized($r('app.string.bot_main_chat')))
            .fontSize(12).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }.constraintSize({ minHeight: 44 }).width('100%')
    .padding({ left: 36, right: 14, top: 6, bottom: 6 }).borderRadius(RADIUS.control)
    .backgroundColor(this.isSelected(chat, row) ? $r('app.color.orca_list_selected') : Color.Transparent)
    .accessibilityText(conversationTitle(chat) + chatStatusLabel(chat) +
      (chat.closed ? ' · ' + localized($r('app.string.bot_closed')) : '') +
      (this.isSelected(chat, row) ? ' · ' + localized($r('app.string.session_current_tab')) : ''))
    .onClick(() => {
      if (row && this.onSearchChat) {
        this.searchInput.stopEditing();
        this.onSearchChat(row, chat);
      } else {
        this.openChat(bot, chat);
      }
    })
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  @Builder
  private conversations(bot: DesktopBot) {
    Column() {
      if (shouldShowCachedReadOnly(this.chats.length > 0, this.chatStatus.phase,
        this.state === ConnectionState.Connected)) {
        Text($r('app.string.cache_sync_read_only')).fontSize(12).fontColor($r('app.color.orca_muted'))
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
      } else if (this.botStatus.phase === 'ready') {
        this.botActions(bot)
      }
      ReadNotice({ read: this.chatStatus, retry: () => this.loadChats(true) })
      if (!this.chats.length && this.chatStatus.phase === 'loading') {
        LoadingSkeleton({ label: localized($r('app.string.bot_loading_chats')), rows: [0, 1] })
      } else if (this.chatStatus.phase === 'ready' && !this.chats.length) {
        Notice({ title: localized($r('app.string.bot_no_chats')) })
      }
      BotChatRows({ hostId: this.hostId, bot, chats: this.chats, inset: 36, chatContent: this.chatRow })
        .enabled(this.chatStatus.phase === 'ready' && this.state === ConnectionState.Connected)
    }.width('100%').padding({ bottom: 6 })
  }

  @LocalBuilder
  private homeBot(item: HomeListItem, divided: boolean) {
    if (divided) {
      GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
    }
    this.botRow(item.row!.bot, item.row)
    if (this.query.trim() && item.matchingChats?.length) {
      ForEach(item.matchingChats, (chat: BotConversation) => {
        this.conversationButton(item.row!.bot, chat, item.row)
      }, (chat: BotConversation) => this.chatKey(item.row!.bot, chat))
    } else if (item.hostId === this.hostId && item.id === this.botId) {
      this.conversations(item.row!.bot)
    }
  }

  @Builder
  botList() {
    Scroll(this.listScroller) {
      Column({ space: 8 }) {
        if (this.acrossHosts()) {
          HomeBotList({ service: this.service, rows: this.homeRows, hosts: this.homeHosts, pins: this.pins, query: this.query,
            chatMatches: this.homeMatches, searching: this.searchPhase === 'loading',
            needsOnly: this.needsOnly, showPaused: this.showPaused, onGroupOpen: this.onGroupOpen,
            botContent: this.homeBot })
          if (this.query.trim() && this.searchPhase === 'loading') {
            Notice({ title: localized($r('app.string.bot_searching')) })
          } else if (this.query.trim() && this.searchPhase === 'incomplete') {
            Notice({ title: localized($r('app.string.bot_search_failed')), action: localized($r('app.string.action_retry')),
              onAction: () => this.syncHomeSearch(true) })
          }
        } else {
          GroupedCard() {
            ForEach(this.displayedBots(), (bot: DesktopBot, index: number) => {
              if (index > 0) {
                GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
              }
              this.botRow(bot)
              if (bot.id === this.botId) {
                this.conversations(bot)
              }
            }, (bot: DesktopBot) => bot.id + '/' + bot.name)
          }
          if (!this.displayedBots().length) {
            Notice({ title: localized($r('app.string.bot_no_filtered')) })
          }
        }
      }.width('100%').constraintSize({ maxWidth: 640 })
        .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 8,
          bottom: withGestureBottom(this.wide ? 16 : 74 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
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
    }.width('100%').layoutWeight(1).padding({ left: SCREEN_INSET, right: SCREEN_INSET,
      bottom: withGestureBottom(this.wide ? 8 : 74 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
    .scrollBar(BarState.Off)
    .divider({ strokeWidth: 0.5, color: $r('app.color.orca_border_subtle'), startMargin: 16, endMargin: 16 })
  }

  @Builder
  filterSheet() {
    Column() {
      GroupedCard({ onSheet: true }) {
        Row() {
          Text($r('app.string.bot_needs_only'))
            .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.needsOnly }).accessibilityText($r('app.string.bot_needs_only'))
            .onChange(on => { this.needsOnly = on; this.filtersChanged(); })
        }.height(54).width('100%').padding({ left: 16, right: 14 })
        GroupedDivider({ insetStart: 16 })
        Row() {
          Text($r('app.string.bot_show_paused'))
            .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.showPaused }).accessibilityText($r('app.string.bot_show_paused'))
            .onChange(on => { this.showPaused = on; this.filtersChanged(); })
        }.height(54).width('100%').padding({ left: 16, right: 14 })
      }
    }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 16 })
  }

  private searchHint(): string {
    return this.acrossHosts() ? localized($r('app.string.home_bot_search')) :
      localized($r('app.string.bot_search_placeholder'));
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      IconButton({ glyph: $r('app.media.ui_list_filter'), label: localized($r('app.string.bot_filter')),
        filled: this.needsOnly || !this.showPaused, action: () => {
          this.searchInput.stopEditing();
          this.filterOpen = true;
        } })
      InlineSearchField({ query: this.query, placeholder: this.searchHint(), controller: this.searchInput,
        onQueryChange: (value: string) => this.changeQuery(value) }).layoutWeight(1)
    }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 4, bottom: 8 })
    .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_border_subtle') })
  }

  build() {
    Column() {
      Row() {
        if (this.showBack) {
          ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
        }
        Text($r('app.string.nav_bots'))
          .fontSize(PAGE_TITLE.fontSize)
          .lineHeight(lineHeightFp(PAGE_TITLE))
          .fontWeight(PAGE_TITLE.fontWeight)
          .letterSpacing(PAGE_TITLE.letterSpacing)
          .fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
          .padding({ left: this.showBack ? 0 : SCREEN_INSET })
        this.createAction()
      }.height(56).width('100%').padding({ right: 6 }).alignItems(VerticalAlign.Center)
        // Each sheet needs its own stable ArkUI target, independent of the available actions.
        .bindSheet($$this.createOpen, this.createSheet(), {
          height: SheetSize.LARGE, showClose: false, preferType: SheetType.BOTTOM,
          onWillDismiss: (action: DismissSheetAction) => this.dismissCreation(action),
          onDisappear: () => this.createDismissed(),
          blurStyle: surfaceSheetBlurStyle(), backgroundColor: surfaceSheetBackground(this.theme === 'dark') })
      if (this.hostId) {
        Row() {
          HostSwitcher({ service: this.service, hostId: this.hostId, compact: true, onSelect: this.onSwitchHost })
            .constraintSize({ maxWidth: '65%' })
          Blank()
          if (this.showBack) {
            IconButton({ glyph: $r('app.media.ui_users_round'), label: localized($r('app.string.bot_groups')),
              action: this.onGroups })
            IconButton({ glyph: $r('app.media.ui_calendar_clock'), label: localized($r('app.string.bot_automations')),
              action: () => this.onAutomations() })
          }
          IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.bot_refresh')),
            action: () => this.refresh() })
        }.width('100%').padding({ left: 12, right: 6, bottom: 4 })
      }
      if (this.entry() === 'first') {
        Notice({ title: localized($r('app.string.bot_empty')), action: localized($r('app.string.bot_create_new')),
          onAction: () => this.startCreate('bot') })
      } else if (this.state !== ConnectionState.Connected && !this.hasHomeRows() && !this.bots.length) {
        Notice({ title: this.hostId ? localized($r('app.string.bot_wait_connection')) : localized($r('app.string.bot_pair_hint')), detail: this.problem,
          action: localized(this.hostId ? $r('app.string.action_reconnect') : $r('app.string.home_pair_computer')),
          onAction: () => this.hostId ? this.refresh() : this.onPair() })
      } else {
        if (this.acrossHosts() ? this.hasHomeRows() &&
          this.homeHosts.some(host => !host.syncing && (host.stale || (host.groupsStale && host.groups.length))) :
          shouldShowCachedReadOnly(this.bots.length > 0, this.botStatus.phase,
            this.state === ConnectionState.Connected)) {
          Text($r('app.string.cache_sync_read_only')).fontSize(12).fontColor($r('app.color.orca_muted'))
            .padding({ left: 16, right: 16, top: 6, bottom: 6 })
        }
        ReadNotice({ read: this.botStatus, retry: () => this.refresh() })
        if (!this.acrossHosts() && !this.botsEnabled) {
          Notice({ title: localized($r('app.string.bot_pc_closed')) })
        } else if (this.acrossHosts() ? !this.hasHomeRows() : this.bots.length === 0) {
          if (this.botStatus.phase === 'loading') {
            LoadingSkeleton({ label: localized($r('app.string.bot_loading')) })
          } else if (this.botStatus.phase === 'ready') {
            Notice({ title: this.emptyMessage(), action: localized($r('app.string.action_retry')),
              onAction: () => this.refresh() })
          }
        } else if (this.wide) {
          this.searchBar()
          if (!this.acrossHosts() && this.query.trim()) {
            this.searchResults()
          } else {
            this.refreshableList()
          }
        } else {
          Stack({ alignContent: Alignment.Bottom }) {
            Column() {
              if (!this.acrossHosts() && this.query.trim()) {
                this.searchResults()
              } else {
                this.refreshableList()
              }
            }.width('100%').height('100%')
            FloatingSearchBar({
              query: this.query,
              placeholder: this.searchHint(),
              searchA11y: this.searchHint(),
              filterLabel: localized($r('app.string.bot_filter')),
              filterActive: this.needsOnly || !this.showPaused,
              filterBadgeCount: (this.needsOnly ? 1 : 0) + (!this.showPaused ? 1 : 0),
              showAdd: false,
              bottomInset: this.bottomInset,
              gestureBottom: this.gestureBottom,
              keyboardVisible: this.keyboardVisible,
              onQueryChange: (value: string) => this.changeQuery(value),
              onSubmit: () => this.clearSearchFocus(),
              onFilter: () => {
                this.clearSearchFocus();
                this.filterOpen = true;
              }
            })
          }.width('100%').layoutWeight(1)
        }
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.orca_grouped'))
    .bindSheet($$this.filterOpen, this.filterSheet(), { title: { title: localized($r('app.string.bot_filter')) }, height: 200,
      showClose: true, preferType: SheetType.BOTTOM,
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark') })
  }
}

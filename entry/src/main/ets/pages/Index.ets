import { ChatStatus, CHAT_STATUS_FEED } from '../rpc/AgentSessionExtras';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { avatarPng } from '../storage/BotAvatarCache';
import { systemDateTime } from '@kit.BasicServicesKit';
import { BotViewport, OrcaClientService } from '../app/OrcaClientService';
import { AgentFeed, TaskStatusSummary } from '../app/AgentFeed';
import { HostEventRouter, RoutedHostChange } from '../app/HostEventRouter';
import {
  affectsBot, ReadChanges, verifiedBotChat, ViewedActivity, ViewedPane, ViewedTarget
} from '../app/ViewedActivity';
import { AgentNotify } from '../app/AgentNotify';
import { AgentAlert, AgentNotifyTarget, decodeAgentNotifyTarget } from '../app/AgentNotifyHint';
import {
  BotChatAsk, beginBotHome, botChatAsks, findBotConversation, readBotConversations, readBotDirectory,
  readBotTabsResult, resolveBotAskTarget, resolveBotHome
} from '../app/BotConversations';
import { BotItemCounts, BotSyncChange, SharedNeedsYou } from '../app/BotItemCounts';
import { HomeBotRow, HomeBots, HomeBotsSyncOptions } from '../app/HomeBots';
import { otherUnreadChats } from '../ui/models/HomeBotStrip';
import { AgentActivityRow, AgentNotice, AgentTarget, agentMonitoring, agentNeedsYou, agentRunning, agentWorking,
  copyAgentRow, sessionIdForPane } from '../rpc/AgentActivity';
import { BOTS_ITEMS, BOTS_MOBILE, botFolderWorktreeTarget, formatRelativeTime } from '../rpc/BotRpc';
import { BrowserRemoteTab, browserMethodUnavailable } from '../rpc/BrowserRpc';
import {
  BROWSER_HISTORY, BROWSER_PAGE_PROMPTS, BROWSER_SCREENCAST, BROWSER_STOP, BrowserTabInfo
} from '../rpc/BrowserProtocol';
import { GroupPage } from '../rpc/BotGroupsRpc';
import { BotConversation, DesktopBot, Repo, SessionTab, SessionTabs, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { isPublishedTabSnapshot } from '../ui/models/SessionManagement';
import { launchTiming, RecoveryStage } from '../session/RecoveryMetrics';
import { pairingScope, snapshots } from '../storage/EncryptedSnapshotCache';
import { CachedChatTail } from '../storage/ChatTailCache';
import { AppLock } from '../security/AppLock';
import { SecurityPreferences } from '../security/SecurityPreferences';
import { HostProfile } from '../storage/HostStores';
import { LaunchPlaceStore } from '../storage/LaunchPlaceStore';
import { TransportType } from '../transport/Transport';
import { AccountUsagePage } from '../ui/AccountUsageSheet';
import { AppLockPage } from '../ui/AppLockPage';
import { BotAvatar } from '../ui/BotAvatar';
import { BotChatRows, botChatGlyph, chatBadges, isChatActivityUnread } from '../ui/BotChatRows';
import { BotConversationsPage } from '../ui/BotConversationsPage';
import { BotFilesPane } from '../ui/BotFilesPane';
import { BotItemsPage } from '../ui/BotItemsPage';
import { BotManagementSheet, BotSettingsDraft } from '../ui/BotManagementSheet';
import { BotGroupsPage } from '../ui/BotGroupsPage';
import { BotDrawerTabsFab, BotDrawerTabsSection } from '../ui/BotDrawerTabsSection';
import { NewTabSheet } from '../ui/NewTabSheet';
import { BrowserPane } from '../ui/BrowserPane';
import { TerminalPane } from '../ui/TerminalPane';
import { AutomationsPage } from '../ui/AutomationsPage';
import { AgentFeedSection, AgentNoticeBanner } from '../ui/AgentFeedSection';
import { ChatPane, ChatVisibleTailInfo } from '../ui/ChatPane';
import { CenteredLoadingState, ConnectionBanner, DisclosureArrow, Notice, PageTitle, actionFocus } from '../ui/Chrome';
import { FloatingSearchBar, InlineSearchField } from '../ui/FloatingSearchBar';
import { IconButton, UiIcon } from '../ui/IconControls';
import { ConnectionDiagnosticsSheet } from '../ui/ConnectionDiagnosticsSheet';
import { DetailHeader, HeaderQuickAction } from '../ui/DetailHeader';
import { HomePage } from '../ui/HomePage';
import { conversationTitle } from '../ui/models/BotSearch';
import { BotTabResult } from '../ui/models/BotSideChatAgents';
import { BotUpkeepScope, upkeepError } from '../ui/models/BotUpkeep';
import {
  BotDrawerChatPartition,
  BotDrawerInventory,
  BotDrawerOtherTab,
  BotTabOwner,
  DrawerSessionTabSource,
  DrawerWebTab,
  buildBotDrawerInventory,
  closeFallbackTarget,
  compactAddress,
  botChatTab,
  botDrawerTabCount,
  botTabsNeedingYou,
  drawerScrollBottomPadding,
  drawerTabTitle,
  isCurrentBotChat,
  mergeDrawerWebTabs,
  normalizeNewTabUrl,
  partitionBotDrawerChats,
  safeGestureInset,
  sameBotTabOwner,
  sessionBrowserTabs,
  tabBadgeText
} from '../ui/models/DrawerTabs';
import { agentClearedKey, AgentSessionGroups, drawerWorkspaceRows, partitionAgentSessions } from '../ui/models/AgentSessionFilter';
import {
  agentSemanticStatus,
  filterAgentSessions,
  sessionFilterActiveCount,
  withGestureBottom
} from '../ui/models/Batch1Polish';
import { worktreeTitle } from '../ui/models/RecentWorktrees';
import { DrawerWorkspace, drawerWorkspaces } from '../ui/models/SessionDrawer';
import {
  activeSection, BotListPosition, ChatDraft, detailKey, DisclosureState, Drafts, PrimarySection, replaceTopDetail,
  SessionSelection
} from '../ui/models/DetailState';
import { localized, localizedArgs } from '../ui/models/Localized';
import { resolveSessionBot } from '../ui/models/SessionIdentity';
import { launchDenied, launchRoot, launchTab, LaunchPlace, LaunchRoute, LocalLaunch, VerifiedLaunch, verifyLaunch } from '../ui/models/LaunchPlace';
import { t } from '../ui/models/Localizer';
import { ConnectionDisplay, connectionLabel, friendlyError, hostConnectionDisplay } from '../ui/models/Presentation';
import { ChromeSurface, resolveChromeSurfaceForRoute } from '../ui/models/TopBarChrome';
import { PairingSheet } from '../ui/PairingSheet';
import { PrivacyConsentPage } from '../ui/PrivacyConsentPage';
import { SessionDetailPage } from '../ui/SessionDetailPage';
import { SettingsPage } from '../ui/SettingsPage';
import { ActivityBatch, ActivityPage, eligibleActivity } from '../ui/ActivityPage';
import { ArtifactsPage } from '../ui/ArtifactsPage';
import { TasksPage } from '../ui/TasksPage';
import { creatableRepo, WorkspaceCreateDraft, WorkspaceCreateSheet, WorkspaceIntent } from '../ui/WorkspaceCreateSheet';
import { createWorkspaceWarmupSpec, WorkspaceFilters, WorkspaceListPage } from '../ui/WorkspaceListPage';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from '../ui/primitives/GroupedCard';
import { HarnessIcon } from '../ui/primitives/HarnessIcon';
import { SegmentedControl, SegmentOption } from '../ui/primitives/SegmentedControl';
import { MonitoringWaveIcon, SemanticStatusDot, UnreadDotBadge, WorkingSpinnerRing } from '../ui/primitives/StatusIndicator';
import {
  PANEL_MS,
  PRESS_OPACITY,
  REDUCED_EFFECTS_STORAGE_KEY,
  motionAnimateParam,
  resolvePressScale
} from '../ui/theme/Motion';
import {
  BottomTabId,
  DEFAULT_REORDERABLE_TABS,
  ReorderableTabId,
  TAB_ORDER_STORAGE_KEY,
  parseHiddenTabs,
  parseTabOrder,
  resolveCompactBottomTabs,
  resolveMoreSheetTabs,
  resolveRailTabs,
  serializeTabOrder, tabNeedsYou
} from '../ui/models/TabOrder';
import { LIST_DIVIDER_WIDTH, NavigationTab, RAIL_WIDTH, selectedNavigationTab, wideLayout } from '../ui/models/WideNavigation';
import { MoreTabReorderView } from '../ui/MoreTabReorderView';
import { ThemeStore } from '../ui/theme/ThemeStore';
import { RADIUS, SCREEN_INSET, SPACING } from '../ui/theme/Theme';
import {
  META,
  NAV_SUBTITLE,
  NAV_TITLE,
  ROW_SUBTITLE,
  ROW_TITLE,
  ROW_TITLE_MEDIUM,
  SECTION_HEADER,
  TABULAR_NUMS_FEATURE,
  TAB_LABEL,
  lineHeightFp
} from '../ui/theme/Typography';
import {
  BOTTOM_NAV_HEIGHT, NAV_BAR_GAP, NAV_BAR_HEIGHT, resolveSurfaceMaterialForPreference, surfaceBlurOptions,
  surfaceBlurStyle, surfaceBorder, surfaceShadow, surfaceSheetBackground, surfaceSheetBlurStyle
} from '../ui/theme/SurfaceMaterial';
import {
  DESKTOP_TITLE_FALLBACK_HEIGHT, DESKTOP_TITLE_FALLBACK_RIGHT_INSET, DESKTOP_TITLE_GUTTER,
  DESKTOP_TITLE_MAX_HEIGHT, fitsTitleBesideRail, WindowMetrics, widthClass
} from '../ui/theme/WindowLayout';
import { WindowSafeArea } from '../ui/theme/WindowSafeArea';

@Component
struct DetailPlaceholder {
  @Prop expandedDesktop: boolean = false;

  build() {
    Column({ space: 8 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.folder')).fontSize(28).fontColor([$r('app.color.orca_muted')])
      }.width(60).height(60).borderRadius(18).backgroundColor($r('app.color.orca_list_surface'))
        .margin({ bottom: 8 })
      Text($r('app.string.home_hint_title')).fontSize(18).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).textAlign(TextAlign.Center)
      Text($r('app.string.home_hint_body'))
        .fontSize(13).lineHeight(20).fontColor($r('app.color.orca_muted')).textAlign(TextAlign.Center)
        .constraintSize({ maxWidth: 320 })
    }.width('100%').height('100%').padding(24).justifyContent(FlexAlign.Center)
      .backgroundColor(this.expandedDesktop ? $r('app.color.orca_grouped') : $r('app.color.orca_background'))
  }
}

interface SessionListGroups extends AgentSessionGroups {
  byKey: Map<string, AgentActivityRow>;
}

interface SessionListCache {
  rows: AgentActivityRow[];
  cleared: string[];
  host: string;
  query: string;
  sort: string;
  groups: SessionListGroups;
}

class SessionRoute {
  hostId: string;
  identity = '';
  refreshTabs?: (shown: boolean) => void;
  dismissTabs?: () => void;
  view?: ViewedPane;
  restored = false;
  shown = false;
  obscured = false;
  targetEpoch?: number;
  publishedSessionId: string = '';
  restoredTabs?: SessionTabs;
  visibleSessionId: string = '';
  tree: Worktree;
  selection: SessionSelection = new SessionSelection();
  launchOnOpen: boolean = false;
  fromNotice: boolean = false;
  target?: AgentTarget;
  targetTime?: number;
  createdSessionId: string = '';
  createdAgent: string = '';

  constructor(hostId: string, tree: Worktree) {
    this.hostId = hostId;
    this.tree = tree;
  }
}

class OpeningSession {
  readonly hostId: string;
  readonly identity: string;
  readonly target: AgentTarget;
  readonly tree?: Worktree;
  readonly time?: number;
  readonly fromNotice: boolean;
  readonly preview?: CachedChatTail;
  generation = 0;
  epoch = -1;
  entering = true;

  constructor(target: AgentTarget, identity: string, fromNotice: boolean, tree?: Worktree, time?: number,
    preview?: CachedChatTail) {
    this.hostId = target.hostId;
    this.target = target;
    this.identity = identity;
    this.fromNotice = fromNotice;
    this.tree = tree;
    this.time = time;
    this.preview = preview;
  }
}

class PendingLaunch {
  readonly place: LaunchPlace;
  readonly local: LocalLaunch;
  readonly request: number;
  checking = 0;
  epoch = 0;

  constructor(place: LaunchPlace, local: LocalLaunch, request: number) {
    this.place = place;
    this.local = local;
    this.request = request;
  }
}

class BotRoute {
  hostId: string;
  identity = '';
  view?: ViewedPane;
  restored = false;
  shown = false;
  obscured = false;
  targetEpoch?: number;
  selectionEpoch = -1;
  refreshDirectory?: () => void;
  stableChatId: string;
  visibleSessionId: string = '';
  chat: BotConversation;
  bot: DesktopBot;
  verifyHome: boolean;
  homePreview?: Promise<BotConversation | undefined>;
  restoreEpoch = 0;
  tabOwner?: BotTabOwner;
  tabs?: SessionTabs;
  selectTab: boolean;
  refreshTabs?: (shown: boolean) => void;
  target?: AgentTarget;
  targetTime?: number;

  constructor(hostId: string, chat: BotConversation, bot: DesktopBot, verifyHome: boolean = false,
    previous?: BotRoute) {
    this.hostId = hostId;
    this.stableChatId = verifyHome || chat.closed ? '' : chat.id;
    this.chat = chat;
    this.bot = bot;
    this.verifyHome = verifyHome;
    // replacePath creates a new detail page. Carry the inventory, never the old page's pending requests.
    this.selectionEpoch = previous?.selectionEpoch ?? -1;
    this.tabOwner = previous?.tabOwner;
    this.tabs = previous?.tabs;
    this.selectTab = !!previous || !chat.home;
  }
}

function isBotChatRoute(name: string): boolean {
  return name === 'bot-chat' || name === 'home-bot-chat';
}

class HostToolsRoute {
  readonly hostId: string;
  readonly initialBotId: string;
  readonly initialBotName: string;
  groupId: string;
  roomActive: boolean = false;
  restoredGroup?: GroupPage;
  groupBack?: () => boolean;
  entryMode: 'list' | 'room' | 'create';

  constructor(hostId: string, initialBotId: string = '', initialBotName: string = '', initialGroupId: string = '',
    entryMode: 'list' | 'room' | 'create' = 'list') {
    this.hostId = hostId;
    this.initialBotId = initialBotId;
    this.initialBotName = initialBotName;
    this.groupId = initialGroupId;
    this.entryMode = initialGroupId ? 'room' : entryMode;
  }
}

let nextBotPage = 0;

class BotCatalogRoute {
  readonly pageId = ++nextBotPage;
  hostId: string;
  botId: string;

  constructor(hostId: string, botId: string) {
    this.hostId = hostId;
    this.botId = botId;
  }
}

interface BotDetailCount {
  hostId: string;
  botId: string;
  identity: string;
  epoch: number;
  sharedItems: number;
  items: number;
  asks: number;
}

class BotItemsRoute {
  identity = '';
  readonly pageId = ++nextBotPage;
  hostId: string;
  detailBack?: () => void;
  originSessionId: string = '';
  originEpoch: number = -1;
  bot: DesktopBot;
  itemNumber: number;
  itemEventId: string;
  initialTab: string;
  uid?: string;
  ownerBotId?: string;
  questionId?: string;

  constructor(hostId: string, bot: DesktopBot, itemNumber: number = 0, itemEventId: string = '',
    initialTab: string = 'items', uid?: string, ownerBotId?: string, questionId?: string) {
    this.hostId = hostId;
    this.bot = bot;
    this.itemNumber = itemNumber;
    this.itemEventId = itemEventId;
    this.initialTab = initialTab;
    this.uid = uid;
    this.ownerBotId = ownerBotId;
    this.questionId = questionId;
  }
}

@Component
struct BotDetailPage {
  @Require service?: OrcaClientService = undefined;
  readChanges?: ReadChanges;
  private stopReads?: () => void;
  private chatsRequest = 0;
  @Require route?: BotItemsRoute = undefined;
  onBack: () => void = () => {};
  onChat: (chat: BotConversation) => void = () => {};
  onHistory: (chat: BotConversation) => void = () => {};
  onAutomations: (bot: DesktopBot) => void = () => {};
  @Prop wide: boolean = false;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @Prop bottomInset: number = 0;
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private epoch: number = 0;
  @State private activeTab: string = 'items';
  @State private itemDetail: boolean = false;
  @State private needsOnly: boolean = false;
  onCreateAutomation: () => void = () => {};
  @State private bot: DesktopBot = { id: '', name: '' };
  @State private botSettingsOpen: boolean = false;
  @State private settingsPage: string = 'home';
  @State private settingsDraft: BotSettingsDraft = { hostId: '', botId: '' };
  @State private settingsProblem: string = '';
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  private settingsScope?: BotUpkeepScope;
  @State private botChats: BotConversation[] = [];
  @State private chatsLoading: boolean = false;
  @Prop needsYouCount: number = 0;
  @State private asks: BotChatAsk[] = [];
  @State private metaFailed: boolean = false;
  @State private chatConfirmed: boolean = false;
  private statusTimer = -1;
  private retryStatuses?: () => void;
  onBadge?: (epoch: number, asks: number, items: number) => void;
  @State private itemCount: number = -1;
  private stopStatuses?: () => void;
  private chatIdentity: string = '';
  @Prop @Watch('metaChanged') refreshVersion: number = 0;
  @Prop shownVersion: number = 0;
  @Prop @Watch('metaChanged') active: boolean = false;
  onItemsChanged: () => void = () => {};
  private chatsEpoch = -1;
  private visible = false;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.syncSettingsTarget();
    this.activeTab = this.route!.initialTab || 'items';
    this.chatsEpoch = -1;
    this.stopReads = this.readChanges?.observe(change => {
      if (this.active && change.epoch === this.epoch && affectsBot(change, this.route!.hostId, this.route!.bot)) {
        this.loadMeta(true);
      }
    });
    this.stopObserving = this.service!.observeHosts(() => {
      const snapshot = this.service!.getHostSnapshot(this.route!.hostId);
      const identity = snapshot?.fault?.action === 'pair' || !snapshot?.profile ? '' : pairingScope(snapshot.profile);
      if (identity !== this.chatIdentity || this.epoch !== snapshot?.connectionEpoch ||
        snapshot?.state !== ConnectionState.Connected) {
        this.chatsRequest++;
        this.stopStatuses?.();
        this.stopStatuses = undefined;
        clearTimeout(this.statusTimer);
        this.retryStatuses = undefined;
        this.chatConfirmed = false;
        this.itemCount = -1;
        if (identity !== this.chatIdentity) {
          this.asks = [];
          this.botChats = [];
        }
        this.chatIdentity = identity;
        this.chatsEpoch = -1;
        this.chatsLoading = false;
      }
      this.epoch = snapshot?.connectionEpoch ?? 0;
      this.state = snapshot?.state ?? ConnectionState.Idle;
      this.transport = snapshot?.connectionTransport;
      if (this.active && this.settingsScope && !this.settingsProblem && !this.settingsScope.current()) {
        // Keep the original write lock until its request settles, even if this host reconnects.
        this.settingsProblem = this.settingsScope.writing || this.state === ConnectionState.Connected ?
          t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。') : localized($r('app.string.bot_wait_connection'));
      }
      this.loadMeta();
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopReads?.();
    this.chatsRequest++;
    this.stopStatuses?.();
    clearTimeout(this.statusTimer);
    this.retryStatuses = undefined;
    this.stopObserving?.();
    this.settingsScope = undefined;
    this.botSettingsOpen = false;
    this.settingsDraft = { hostId: '', botId: '' };
  }

  private syncSettingsTarget(): void {
    const hostId = this.route!.hostId;
    this.bot = this.route!.bot;
    if (this.settingsDraft.hostId !== hostId || this.settingsDraft.botId !== this.bot.id) {
      this.settingsDraft = { hostId, botId: this.bot.id };
    }
  }

  private settingsActions(): HeaderQuickAction[] {
    const actions: HeaderQuickAction[] = [{
      label: t('bot_mgmt_title', 'Bot 设置'),
      glyph: $r('app.media.ui_settings'),
      action: () => this.openBotSettings()
    }];
    if (this.state === ConnectionState.Connected && this.activeTab === 'items') {
      actions.push({
        label: localized(this.needsOnly ? $r('app.string.bot_item_show_all') : $r('app.string.bot_needs_only')),
        glyph: this.needsOnly ? $r('app.media.ui_list_checks') : $r('app.media.ui_list_filter'),
        action: () => this.needsOnly = !this.needsOnly
      });
    }
    return actions;
  }

  private openBotSettings(): void {
    if (!this.visible || !this.active || this.botSettingsOpen) return;
    this.syncSettingsTarget();
    const hostId = this.settingsDraft.hostId;
    const botId = this.settingsDraft.botId;
    this.settingsPage = 'home';
    this.settingsScope = undefined;
    this.settingsProblem = '';
    const target = this.service!.getHostSnapshot(hostId);
    if (target?.state !== ConnectionState.Connected || target.connectionEpoch !== this.epoch) {
      this.settingsProblem = localized($r('app.string.bot_wait_connection'));
    } else {
      try {
        const rpc = this.service!.rpcFor(hostId);
        this.settingsScope = new BotUpkeepScope(hostId, botId, this.epoch, rpc, scope => {
          if (!this.visible || !this.active || !this.botSettingsOpen || this.settingsProblem || scope !== this.settingsScope) return false;
          const host = this.service!.getHostSnapshot(this.route!.hostId);
          return host?.state === ConnectionState.Connected &&
            scope.matches(this.route!.hostId, this.route!.bot.id, host.connectionEpoch);
        });
      } catch (error) {
        this.settingsProblem = upkeepError(error as Error);
      }
    }
    this.botSettingsOpen = true;
  }

  private dismissSettings(action: DismissSheetAction): void {
    if (this.settingsScope?.writing) return;
    if (action.reason === DismissReason.PRESS_BACK && this.settingsPage !== 'home' && !this.settingsProblem) {
      this.settingsPage = 'home';
      return;
    }
    this.settingsScope = undefined;
    action.dismiss();
  }

  private settingsSaved(scope: BotUpkeepScope, updated: DesktopBot): void {
    if (!scope.current() || updated.id !== scope.botId) return;
    this.bot.name = updated.name;
    this.bot.agent = updated.agent;
    this.bot.paused = updated.paused;
    this.settingsDraft = { hostId: scope.hostId, botId: scope.botId };
    this.settingsScope = undefined;
    this.botSettingsOpen = false;
  }

  private metaChanged(): void {
    if (this.active) {
      if (this.settingsScope && !this.settingsProblem && !this.settingsScope.current()) {
        this.settingsProblem = t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
      }
      this.loadMeta(true);
    } else {
      this.chatsRequest++;
      clearTimeout(this.statusTimer);
      this.retryStatuses = undefined;
      this.chatConfirmed = false;
      this.stopStatuses?.();
      this.stopStatuses = undefined;
      this.chatsLoading = false;
    }
  }

  private async loadMeta(force: boolean = false): Promise<void> {
    if (!this.visible || !this.active || !this.chatIdentity || this.state !== ConnectionState.Connected ||
      (!force && this.chatsEpoch === this.epoch)) {
      return;
    }
    const route = this.route!;
    const epoch = this.epoch;
    this.chatsEpoch = epoch;
    this.chatsLoading = true;
    this.chatConfirmed = false;
    this.metaFailed = false;
    clearTimeout(this.statusTimer);
    const retry = this.retryStatuses;
    this.retryStatuses = undefined;
    const request = ++this.chatsRequest;
    const identity = this.chatIdentity;
    const current = (): boolean => request === this.chatsRequest && this.visible && this.route === route && this.active &&
      this.chatIdentity === identity && this.state === ConnectionState.Connected && this.epoch === epoch;
    try {
      const rpc = this.service!.rpcFor(route.hostId);
      // Retire the timed-out stream before a delayed tree read can accept another frame from it.
      if (force) retry?.();
      const status = await rpc.status();
      if (!current()) return;
      const caps = status.capabilities;
      const mobile = Array.isArray(caps) && caps.includes(BOTS_MOBILE);
      const chats = await readBotConversations(rpc, route.bot, mobile, undefined, false);
      if (!current() || this.service!.rpcFor(route.hostId) !== rpc) return;
      this.botChats = chats;
      const previous = this.stopStatuses;
      let waiting = false;
      let observedGeneration = -1;
      const publish = (statuses?: Map<string, ChatStatus>, ready: boolean = true, failed: boolean = false,
        generation: number = -1): void => {
        if (!current() || this.service!.rpcFor(route.hostId) !== rpc) return;
        if (!ready && !failed && waiting && observedGeneration === generation) return;
        observedGeneration = generation;
        this.retryStatuses = undefined;
        clearTimeout(this.statusTimer);
        this.chatConfirmed = ready && !failed;
        this.metaFailed = failed;
        this.chatsLoading = !this.chatConfirmed && !failed;
        waiting = this.chatsLoading;
        if (waiting) {
          this.statusTimer = setTimeout(() => {
            if (current() && this.chatsLoading && observedGeneration === generation) {
              this.retryStatuses = () => {
                if (this.service!.rpcFor(route.hostId) === rpc) rpc.retryChatStatuses(generation);
              };
              this.chatsLoading = false;
              this.metaFailed = true;
            }
          }, 10000);
        }
        if (!this.chatConfirmed) return;
        this.asks = botChatAsks(chats, statuses);
        this.onBadge?.(epoch, this.asks.length, this.itemCount);
      };
      if (caps?.includes(CHAT_STATUS_FEED)) {
        this.stopStatuses = rpc.observeChatStatuses(publish);
      } else {
        this.stopStatuses = undefined;
        publish();
      }
      previous?.();
    } catch {
      if (current()) {
        this.stopStatuses?.();
        this.stopStatuses = undefined;
        this.chatsLoading = false;
        this.metaFailed = true;
      }
    }
  }

  private botSegmentOptions(): SegmentOption[] {
    // bots.list.needsYou is the item subtotal. A confirmed owned list replaces it.
    const count = (this.itemCount < 0 ? this.needsYouCount : this.itemCount) + this.asks.length;
    return [
      {
        value: 'items',
        label: localized($r('app.string.bot_tab_items')),
        badgeCount: count,
        accessibilityLabel: botItemsLabel(count)
      },
      {
        value: 'chat',
        label: localized($r('app.string.bot_tab_chat'))
      },
      {
        value: 'files',
        label: localized($r('app.string.bot_tab_files'))
      }
    ];
  }

  @Builder
  botSettingsSheet() {
    BotManagementSheet({
      scope: this.settingsScope, active: this.active,
      readOnlyReason: this.settingsProblem,
      page: $settingsPage,
      draft: $settingsDraft,
      hostName: this.service!.getHostSnapshot(this.route!.hostId)?.profile.name ?? '',
      onSaved: (scope: BotUpkeepScope, bot: DesktopBot) => this.settingsSaved(scope, bot)
    })
  }

  @Builder
  botSegmentBar() {
    SegmentedControl({
      options: this.botSegmentOptions(),
      selected: this.activeTab,
      onChange: (value: string) => {
        this.activeTab = value;
        if (value === 'items') {
          this.onItemsChanged();
        }
      }
    })
  }

  @LocalBuilder
  private detailChatRow(bot: DesktopBot, item: BotConversation) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        if (item.home) {
          BotAvatar({ bot, hostId: this.route!.hostId, avatarSize: 24, service: this.service })
        } else {
          Stack({ alignContent: Alignment.Center }) {
            UiIcon({ glyph: botChatGlyph(item), iconSize: 17, tint: $r('app.color.orca_secondary') })
          }.width(24).height(24)
        }
        Text(conversationTitle(item))
          .fontSize(ROW_TITLE_MEDIUM.fontSize)
          .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
          .fontWeight(isChatActivityUnread(item) ? FontWeight.Bold : FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        chatBadges(item, item.origin === 'automation' ? item.lastActiveAt : undefined, !this.visible || !this.active)
        if (item.closed) {
          Text(localized($r('app.string.bot_closed'))).fontSize(12).fontColor($r('app.color.orca_muted'))
        }
        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: 14, right: 14 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .enabled(this.chatConfirmed)
      .onClick(() => {
        if (!this.visible || !this.active || !this.chatConfirmed) return;
        if (item.closed || !item.liveSessionId) {
          const entries = this.botChats.filter(chat => chat.id === item.id);
          if (entries.length === 1 && entries[0] === item) this.onHistory(item);
        } else if (verifiedBotChat(this.bot, item, this.botChats)) {
          this.onChat(item);
        }
      })
  }

  @Builder
  chatsTab() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.metaFailed) {
          Notice({ title: localized($r('app.string.bot_chats_read_failed')), action: localized($r('app.string.action_refresh')),
            onAction: () => this.loadMeta(true) })
        } else if (this.chatsLoading) {
          Notice({ title: localized($r('app.string.bot_loading_chats')) })
        } else if (this.chatConfirmed && !this.botChats.length) {
          Notice({ title: localized($r('app.string.bot_no_chats')) })
        }
        if (this.botChats.length) {
          GroupedCard() {
            BotChatRows({ hostId: this.route!.hostId, bot: this.route!.bot, chats: this.botChats,
              divided: true, chatContent: this.detailChatRow })
          }
        }
      }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 8,
        bottom: withGestureBottom(16, this.gestureBottom, this.keyboardVisible) })
    }.width('100%').layoutWeight(1).align(Alignment.Top).backgroundColor($r('app.color.orca_grouped'))
    .scrollBar(BarState.Off)
  }

  build() {
    Column() {
      if (!this.itemDetail) {
        DetailHeader({
          title: this.bot.name,
          state: this.state,
          status: this.bot.paused ? localized($r('app.string.queue_paused')) : '',
          transport: this.transport,
          showBack: true,
          onBack: this.onBack,
          quickActions: this.settingsActions(),
          avatarBot: this.bot,
          avatarHostId: this.route!.hostId,
          avatarService: this.service
        })
        Column() {
          this.botSegmentBar()
        }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.orca_grouped'))
      }
      if (this.activeTab === 'files') {
        BotFilesPane({
          gestureBottom: this.gestureBottom, keyboardVisible: this.keyboardVisible,
          service: this.service,
          hostId: this.route!.hostId,
          folderWorkspaceId: this.route!.bot.folderWorkspaceId ?? '',
          online: this.state === ConnectionState.Connected,
          epoch: this.epoch,
          wide: this.wide,
          bottomInset: this.bottomInset
        }).layoutWeight(1)
      } else if (this.activeTab === 'chat') {
        this.chatsTab()
      } else {
        BotItemsPage({
          gestureBottom: this.gestureBottom, keyboardVisible: this.keyboardVisible,
          service: this.service,
          hostId: this.route!.hostId,
          bot: this.route!.bot,
          embedded: true,
          active: this.active,
          refreshVersion: this.refreshVersion,
          shownVersion: this.shownVersion,
          needsOnly: this.needsOnly,
          chatAsks: this.asks,
          chatError: this.metaFailed,
          chatLoading: this.chatsLoading,
          chatConfirmed: this.chatConfirmed,
          onAsk: (chat: BotConversation, ask?: BotChatAsk) => {
            const target = ask ? resolveBotAskTarget(ask, this.botChats) : chat;
            if (this.active && this.visible && this.chatConfirmed && verifiedBotChat(this.bot, target, this.botChats) &&
              this.asks.some(entry => entry.chat.id === chat.id && entry.chat.liveSessionId === chat.liveSessionId) &&
              this.service!.getHostSnapshot(this.route!.hostId)?.connectionEpoch === this.epoch) this.onChat(target);
          },
          onCount: (count: number) => {
            this.itemCount = count;
            if (this.chatConfirmed) this.onBadge?.(this.epoch, this.asks.length, count);
          },
          onNeedsOnly: (needs: boolean) => this.needsOnly = needs,
          onDetail: (back?: () => void) => {
            this.itemDetail = !!back;
            this.route!.detailBack = back;
          },
          canCreateAutomation: !!this.route!.originSessionId && this.epoch === this.route!.originEpoch,
          onCreateAutomation: this.onCreateAutomation,
          initialItemNumber: this.route!.itemNumber,
          initialItemUid: this.route!.uid,
          initialQuestionId: this.route!.questionId,
          onItemsChanged: () => { this.loadMeta(true); this.onItemsChanged(); },
          onAutomations: (bot: DesktopBot) => this.onAutomations(bot),
          onChat: (chat: BotConversation) => {
            const snapshot = this.service!.getHostSnapshot(this.route!.hostId);
            if (this.active && this.visible && this.route!.identity === this.chatIdentity &&
              this.bot.id === this.route!.bot.id && snapshot?.connectionEpoch === this.epoch) this.onChat(chat);
          },
          onBack: this.onBack
        }).layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.botSettingsOpen, this.botSettingsSheet(), {
        title: { title: t('bot_mgmt_title', 'Bot 设置') }, height: SheetSize.LARGE, showClose: true,
        onWillDismiss: (action: DismissSheetAction) => this.dismissSettings(action),
        blurStyle: surfaceSheetBlurStyle(),
        backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
        preferType: SheetType.BOTTOM
      })
  }
}

@Component
struct HomeBotCatalogPage {
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @Prop active: boolean = false;
  @Prop sharedNeedsYou: SharedNeedsYou = {};
  @Prop chatRefreshSignal?: BotSyncChange = undefined;
  onRefreshCounts: (hostId: string) => void = () => {};
  @Require service?: OrcaClientService = undefined;
  readChanges?: ReadChanges;
  @Require route?: BotCatalogRoute = undefined;
  onSelection: () => void = () => {};
  @Require scrollPosition: BotListPosition = new BotListPosition();
  onBack: () => void = () => {};
  onDetail: (name: string, param: Object) => void = () => {};
  @State private hostId: string = '';
  @State private botId: string = '';

  aboutToAppear(): void {
    this.hostId = this.route!.hostId;
    this.botId = this.route!.botId;
  }

  private switchHost(host: HostProfile): void {
    if (host.hostId !== this.hostId) {
      this.hostId = host.hostId;
      this.botId = '';
      this.selectionChanged('');
    }
    const state = this.service!.getHostSnapshot(host.hostId)?.state;
    if (state === ConnectionState.Idle || state === ConnectionState.Failed) {
      this.service!.connect(host.hostId).catch(() => {});
    }
  }

  private selectionChanged(id: string): void {
    this.route!.hostId = this.hostId;
    this.route!.botId = id;
    this.onSelection();
  }

  build() {
    BotConversationsPage({
      gestureBottom: this.gestureBottom, keyboardVisible: this.keyboardVisible,
      service: this.service, hostId: this.hostId, active: this.active, botId: this.$botId,
      sharedNeedsYou: this.sharedNeedsYou, chatRefreshSignal: this.chatRefreshSignal,
      onRefreshCounts: () => this.onRefreshCounts(this.hostId),
      readChanges: this.readChanges,
      onSelection: (id: string) => this.selectionChanged(id),
      scrollPosition: this.scrollPosition, showBack: true, onBack: this.onBack,
      onSwitchHost: (host: HostProfile) => this.switchHost(host),
      onOpen: (chat: BotConversation, bot: DesktopBot, verify: boolean) =>
        this.onDetail('home-bot-chat', new BotRoute(this.hostId, chat, bot, verify)),
      onItems: (bot: DesktopBot) => this.onDetail('bot-items', new BotItemsRoute(this.hostId, bot)),
      onGroups: () => this.onDetail('bot-groups', new HostToolsRoute(this.hostId)),
      onAutomations: (bot?: DesktopBot) => this.onDetail('automations', new HostToolsRoute(this.hostId, bot?.id ?? '', bot?.name ?? ''))
    })
  }
}

function botItemsLabel(count: number): string {
  const label = localized($r('app.string.bot_tab_items'));
  return count > 0 ? label + ' · ' + localizedArgs($r('app.string.bot_pending_items'), count.toString()) : label;
}

@Component
struct BotDetail {
  @State private connectionDisplay: ConnectionDisplay = hostConnectionDisplay();
  onPairAgain: () => void = () => {};
  @Prop gestureInset: number = 0;
  @Require service?: OrcaClientService = undefined;
  readChanges?: ReadChanges;
  private stopReads?: () => void;
  private chatsRequest = 0;
  @State private present: boolean = false;
  @State private verifiedEpoch: number = -1;
  private pane?: ViewedPane;
  private visibleId = '';
  @Require route?: BotRoute = undefined;
  isCurrentRoute: () => boolean = () => false;
  onBack: () => void = () => {};
  onReplace: (id: string) => void = () => {};
  onResolved: () => void = () => {};
  onView: (view?: ViewedPane) => void = () => {};
  onItems: (bot: DesktopBot, itemNumber?: number, itemEventId?: string, initialTab?: string,
    uid?: string, ownerBotId?: string, questionId?: string) => void = () => {};
  onItemsChanged: () => void = () => {};
  onSwitchChat: (chat: BotConversation) => void = () => {};
  onAutomations: (bot: DesktopBot) => void = () => {};
  @Require disclosures: DisclosureState = new DisclosureState();
  @Require drafts: Drafts = new Drafts();
  @Prop showBack: boolean = true;
  @Prop activeTasks: AgentActivityRow[] = [];
  onOpenTask: (row: AgentActivityRow) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private epoch: number = 0;
  @State private draft: ChatDraft = new ChatDraft();
  @State private chat: BotConversation = { id: '', title: null, home: false, agent: '' };
  @State private homeReady: boolean = true;
  @State private homeProblem: string = '';
  @State private botChats: BotConversation[] = [];
  @State private supportsItems: boolean = true;
  @State @Watch('publishView') private chatsOpen: boolean = false;
  @State private historyExpanded: boolean = false;
  @State @Watch('publishView') private newTabOpen: boolean = false;
  @State private newTabBusy: boolean = false;
  @State private botTabs?: SessionTabs = undefined;
  private tabRequest = 0;
  private tabStream?: SessionSubscription;
  private streamGeneration = 0;
  private pushedFrames = 0;
  private newTabFrame = 0;
  private pendingTabs?: Promise<SessionTabs | undefined>;
  private pendingSessionId = '';
  @State private chatsLoading: boolean = false;
  @Prop needsYouCount: number = 0;
  onAskCount?: (epoch: number, count: number) => void;
  private stopAskCount?: () => void;
  @State private capabilities: string[] = [];
  @State private webTabs: DrawerWebTab[] = [];
  @State private webTabsSupported: boolean = false;
  @State private webCloseSupported: boolean = true;
  @State private webCreateSupported: boolean = true;
  @State private webLoading: boolean = false;
  @State private webCreating: boolean = false;
  @State private webNotice: string = '';
  @State private closingPage: string = '';
  @State private closedWebPages: string[] = [];
  @State @Watch('publishView') private viewingPage: string = '';
  @State private viewingTab?: DrawerWebTab = undefined;
  @State @Watch('publishView') private viewingTerminal: string = '';
  @State private viewingTerminalTitle: string = '';
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @StorageProp(TAB_ORDER_STORAGE_KEY) private tabOrderRaw: string = serializeTabOrder(DEFAULT_REORDERABLE_TABS);
  private homeRequest = 0;
  private homeEpoch = -1;
  private chatsEpoch = -1;
  private webTabsEpoch = -1;
  private webTabsWorktree = '';
  private webTabsRequest = 0;
  private visible = false;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.homeEpoch = -1;
    this.chatsEpoch = -1;
    this.webTabsEpoch = -1;
    this.webTabsWorktree = '';
    this.homeReady = !this.route!.verifyHome;
    this.setChat(this.route!.chat);
    const route = this.route!;
    route.homePreview?.then(chat => {
      if (!chat?.liveSessionId || !this.visible || this.route !== route || !this.isCurrentRoute() ||
        this.homeReady || !route.verifyHome || this.chat.id || !this.service!.chatTails.localPreview(
          route.hostId, route.identity, chat.liveSessionId, '', '', route.bot.id)) return;
      this.setChat(chat);
      route.chat = chat;
    });
    this.route!.refreshDirectory = () => this.loadBotChats(true);
    this.route!.refreshTabs = (shown: boolean) => {
      const active = shown && this.visible && this.route!.shown && this.isCurrentRoute();
      if (this.present === active && (!active || this.tabStream || this.pendingTabs)) return;
      this.present = active;
      if (!active) {
        this.verifiedEpoch = -1;
        this.route!.selectionEpoch = -1;
        this.stopAskCount?.();
        this.stopAskCount = undefined;
        this.homeEpoch = -1;
        this.homeRequest++;
        this.chatsRequest++;
        this.chatsLoading = false;
        this.chatsEpoch = -1;
        this.pane = undefined;
        this.publishView();
        this.stopTabStream();
        this.webTabsRequest++;
        this.webTabsEpoch = -1;
        this.webLoading = false;
        return;
      }
      this.verifyHome();
      if (this.chatsEpoch !== this.epoch) {
        this.loadBotChats();
      } else {
        this.loadBotTabs();
      }
      this.loadWebTabs();
    };
    this.stopReads = this.readChanges?.observe(change => {
      if (this.present && change.epoch === this.epoch && affectsBot(change, this.route!.hostId, this.route!.bot)) {
        this.loadBotChats(true);
      }
    });
    this.stopObserving = this.service!.observeHosts(() => {
      const snapshot = this.service!.getHostSnapshot(this.route!.hostId);
      if (snapshot?.connectionEpoch !== this.epoch || snapshot?.state !== ConnectionState.Connected) {
        this.stopAskCount?.();
        this.stopAskCount = undefined;
        this.newTabOpen = false;
        this.newTabBusy = false;
        this.stopTabStream();
        this.webTabs = [];
        this.webNotice = '';
        this.webTabsSupported = false;
        this.webCreateSupported = true;
        this.webCloseSupported = true;
        this.chatsRequest++;
        this.verifiedEpoch = -1;
        this.chatsEpoch = -1;
        this.webTabsEpoch = -1;
        this.webTabsWorktree = '';
        this.webLoading = false;
        this.webCreating = false;
        this.closingPage = '';
        this.closedWebPages = [];
        this.viewingTerminal = '';
        this.viewingTerminalTitle = '';
      }
      this.epoch = snapshot?.connectionEpoch ?? 0;
      this.state = snapshot?.state ?? ConnectionState.Idle;
      this.transport = snapshot?.connectionTransport;
      const display = hostConnectionDisplay(snapshot);
      if (display.phase !== this.connectionDisplay.phase || display.title !== this.connectionDisplay.title ||
        display.detail !== this.connectionDisplay.detail || display.actionLabel !== this.connectionDisplay.actionLabel) {
        this.connectionDisplay = display;
      }
      this.syncTabOwner();
      this.publishView();
      if (this.route!.shown && this.isCurrentRoute()) {
        this.present = true;
        this.verifyHome();
        this.loadBotChats();
        this.loadWebTabs();
      }
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopAskCount?.();
    this.stopAskCount = undefined;
    this.route!.refreshDirectory = undefined;
    this.route!.refreshTabs = undefined;
    this.stopTabStream();
    this.publishView();
    this.stopReads?.();
    this.chatsRequest++;
    this.webTabsRequest++;
    this.stopObserving?.();
  }

  private publishView(): void {
    const route = this.route!;
    const live = this.chat.liveSessionId;
    if (this.verifiedEpoch !== this.epoch || !this.present || !this.visible || !this.homeReady ||
      this.viewingPage || this.viewingTerminal || !live || this.readOnly() ||
      this.state !== ConnectionState.Connected) {
      this.pane = undefined;
      this.onView();
      return;
    }
    if (!this.pane || this.pane.epoch !== this.epoch || this.pane.sessionId !== live) {
      this.pane = new ViewedPane(route.hostId, this.epoch,
        botFolderWorktreeTarget(route.bot.folderWorkspaceId).slice(3), live);
      this.pane.bot = route.bot;
      this.pane.refreshBot = () => this.loadBotChats(true);
    }
    this.pane.chat = this.verifiedEpoch === this.epoch ?
      verifiedBotChat(route.bot, this.chat, this.botChats) : undefined;
    // Home can open under its live id. Use the verified directory id for selection, retaining the live renderer.
    if (this.pane.chat && (this.chat.id !== this.pane.chat.id || this.chat.agent !== this.pane.chat.agent)) {
      this.chat = this.pane.chat;
      route.chat = this.pane.chat;
    }
    this.pane.visible = this.visibleId === live;
    this.pane.covered = this.chatsOpen || this.newTabOpen;
    this.onView(this.pane);
  }

  private paneVisibility(id: string, visible: boolean): void {
    if (id === (this.chat.liveSessionId ?? this.chat.id)) {
      this.visibleId = visible ? id : '';
      this.publishView();
    }
  }

  private setChat(chat: BotConversation): void {
    if (this.chat.id && this.chat.id !== chat.id) {
      this.showChat();
      this.historyExpanded = false;
      this.webTabsEpoch = -1;
      this.webTabsWorktree = '';
      this.webTabs = [];
      this.webNotice = '';
    }
    if (chat.id) this.draft = this.drafts.chat(this.route!.hostId, chat.liveSessionId ?? chat.id, this.route!.identity);
    this.chat = chat;
  }

  private async verifyHome(): Promise<void> {
    if (this.homeReady || !this.visible || !this.present || this.state !== ConnectionState.Connected || this.homeEpoch === this.epoch) {
      return;
    }
    const route = this.route!;
    const epoch = this.epoch;
    this.homeEpoch = epoch;
    this.homeProblem = '';
    const check = ++this.homeRequest;
    const current = (): boolean => check === this.homeRequest && this.visible && this.present &&
      this.route === route && this.isCurrentRoute() && this.state === ConnectionState.Connected && this.epoch === epoch;
    try {
      const result = await resolveBotHome(this.service!.rpcFor(route.hostId), route.bot, current);
      if (current()) {
        if (result.kind === 'ready' && result.chat) {
          const chat = result.chat;
          this.setChat(chat);
          route.chat = chat;
          route.stableChatId = this.catalogChatId(chat);
          route.verifyHome = false;
          this.homeReady = true;
          this.publishView();
          if (!this.pane?.chat) {
            this.loadBotChats(true);
          }
          this.onResolved();
          this.loadWebTabs();
        } else if (result.kind === 'missing') {
          this.homeProblem = localized($r('app.string.bot_home_missing'));
        } else if (result.conflict) {
          this.homeEpoch = -1;
          this.homeProblem = localized($r('app.string.bot_home_sync_failed'));
        }
      }
    } catch (error) {
      if (current()) {
        this.homeProblem = friendlyError(error as Error, localized($r('app.string.bot_home_sync_failed')));
      }
    }
  }

  private catalogChatId(chat: BotConversation): string {
    const matches = this.botChats.filter(row => !row.closed && (row.id === chat.id ||
      (row.liveSessionId && row.liveSessionId === (chat.liveSessionId ?? chat.id))));
    return matches.length === 1 ? matches[0].id : '';
  }

  private cancelTabRead(): void {
    this.tabRequest++;
    this.pendingTabs = undefined;
  }

  private stopTabStream(): void {
    this.cancelTabRead();
    this.streamGeneration++;
    this.tabStream?.unsubscribe().catch(() => {});
    this.tabStream = undefined;
  }

  private watchBotTabs(owner: BotTabOwner, worktree: string): void {
    if (this.tabStream) return;
    const generation = ++this.streamGeneration;
    const route = this.route!;
    const current = (): boolean => generation === this.streamGeneration && this.visible && route.shown &&
      this.route === route && this.isCurrentRoute() && this.state === ConnectionState.Connected &&
      sameBotTabOwner(owner, this.tabOwner());
    try {
      const stream = this.service!.rpcFor(owner.hostId).subscribeTabs(worktree, (event, error) => {
        if (!current()) return;
        if (error || event?.type === 'end') {
          this.streamGeneration++;
          this.tabStream?.unsubscribe().catch(() => {});
          this.tabStream = undefined;
          return;
        }
        if (!event || (event.type !== 'snapshot' && event.type !== 'updated') || !isPublishedTabSnapshot(event) ||
          (event.worktree && botFolderWorktreeTarget(event.worktree) !== worktree)) return;
        const frame: SessionTabs = {
          worktree: event.worktree ?? worktree, publicationEpoch: event.publicationEpoch ?? '',
          snapshotVersion: event.snapshotVersion ?? 0, tabs: event.tabs!,
          activeTabId: event.activeTabId ?? null, activeTabType: event.activeTabType ?? null,
          agentSessionsUnverifiable: event.agentSessionsUnverifiable,
          clientHostedPagesUnreconciled: event.clientHostedPagesUnreconciled
        };
        if (this.applyBotTabs(frame)) this.pushedFrames++;
      });
      if (current()) this.tabStream = stream;
      else stream.unsubscribe().catch(() => {});
    } catch {
      // Older hosts may only implement session.tabs.list.
    }
  }

  private applyBotTabs(snapshot?: SessionTabs): boolean {
    const previous = this.botTabs;
    if (snapshot && previous && snapshot.publicationEpoch === previous.publicationEpoch &&
      snapshot.snapshotVersion < previous.snapshotVersion) return false;
    if (snapshot && this.present && this.tabStream && isPublishedTabSnapshot(snapshot)) {
      this.service?.diagnosticsFor?.(this.route!.hostId).markRecovery(RecoveryStage.TabsReady);
    }
    this.route!.tabs = snapshot;
    this.botTabs = snapshot;
    if (!snapshot) {
      this.closedWebPages = [];
    } else if (this.closedWebPages.length) {
      const stillInSnapshot = new Set<string>(snapshot.tabs
        .filter(tab => !tab.closed && tab.type === 'browser' && typeof tab.browserPageId === 'string' && !!tab.browserPageId)
        .map(tab => tab.browserPageId!));
      const nextClosed = this.closedWebPages.filter(pageId => stillInSnapshot.has(pageId));
      if (nextClosed.length !== this.closedWebPages.length) {
        this.closedWebPages = nextClosed;
      }
    }
    if (this.viewingTerminal && snapshot && !snapshot.tabs.some(tab => !tab.closed && tab.type === 'terminal' &&
      tab.terminal === this.viewingTerminal)) {
      this.viewingTerminal = '';
      this.viewingTerminalTitle = '';
    }
    if (snapshot && !snapshot.tabs.length) {
      this.webTabs = [];
      this.syncViewingTab();
    } else if (!this.webTabsSupported && this.webTabsWorktree &&
      this.webTabsWorktree === botFolderWorktreeTarget(this.route!.bot.folderWorkspaceId)) {
      this.applySessionWebTabs(snapshot, this.webTabsWorktree);
    }
    return true;
  }

  private tabOwner(): BotTabOwner {
    return { hostId: this.route!.hostId, folderWorkspaceId: this.route!.bot.folderWorkspaceId ?? '',
      connectionEpoch: this.epoch };
  }

  private syncTabOwner(): BotTabOwner {
    const route = this.route!;
    const owner = this.tabOwner();
    if (!sameBotTabOwner(route.tabOwner, owner)) {
      this.stopTabStream();
      this.webTabs = [];
      this.closedWebPages = [];
      this.viewingTerminal = '';
      this.viewingTerminalTitle = '';
      this.webTabsEpoch = -1;
      route.tabOwner = owner;
      route.tabs = undefined;
    }
    this.botTabs = route.tabs;
    return owner;
  }

  private loadBotTabs(): Promise<SessionTabs | undefined> {
    const route = this.route!;
    const owner = this.syncTabOwner();
    const sessionId = route.chat.liveSessionId || route.chat.id;
    const worktree = botFolderWorktreeTarget(owner.folderWorkspaceId);
    if (!this.visible || !route.shown || !this.isCurrentRoute() || !worktree || this.state !== ConnectionState.Connected) {
      return Promise.resolve(undefined);
    }
    this.watchBotTabs(owner, worktree);
    if (this.pendingTabs && this.pendingSessionId === sessionId) {
      return this.pendingTabs;
    }
    const request = ++this.tabRequest;
    const current = (): boolean => request === this.tabRequest && this.visible && this.route === route &&
      route.shown && this.isCurrentRoute() && this.state === ConnectionState.Connected &&
      sameBotTabOwner(owner, this.tabOwner()) && (route.chat.liveSessionId || route.chat.id) === sessionId;
    this.pendingSessionId = sessionId;
    this.pendingTabs = this.refreshBotTabs(worktree, sessionId, current).finally(() => {
      if (request === this.tabRequest) this.pendingTabs = undefined;
    });
    return this.pendingTabs;
  }

  private async refreshBotTabs(worktree: string, sessionId: string,
    current: () => boolean): Promise<SessionTabs | undefined> {
    const route = this.route!;
    const chat = route.chat;
    const read = async (): Promise<SessionTabs | undefined> => {
      try {
        const before = this.pushedFrames;
        const result = await readBotTabsResult(this.service!.rpcFor(route.hostId), route.bot);
        if (!current()) return undefined;
        // A push may have changed publication epochs while list was in flight.
        if (before !== this.pushedFrames) return this.botTabs;
        if (result.kind === 'placeholder') return undefined;
        if (result.kind === 'unsupported') this.applyBotTabs(undefined);
        else if (result.snapshot) this.applyBotTabs(result.snapshot);
        return this.botTabs;
      } catch {
        // Retain the badge but don't use stale data to restore the chat's agent.
      }
      return undefined;
    };
    if ((this.verifiedEpoch === this.epoch || route.selectionEpoch === this.epoch) &&
      route.selectTab && !route.restored && !route.verifyHome && !chat.closed && sessionId &&
      (!chat.worktreeId || botFolderWorktreeTarget(chat.worktreeId) === worktree)) {
      // A direct open from the catalog has no previous drawer inventory.
      if (!this.botTabs) await read();
      if (!current()) return undefined;
      route.selectTab = false;
      const tab = botChatTab(worktree, this.botTabs, chat);
      try {
        const rpc = this.service!.rpcFor(route.hostId);
        if (tab) {
          await rpc.activateSessionTab(worktree, tab.id);
        } else {
          await rpc.revealBotChat(sessionId, route.bot.folderWorkspaceId!);
        }
      } catch {
        // Older hosts can still display the local conversation without a navigation RPC.
      }
      if (!current()) return undefined;
    }
    return read();
  }

  // Called as soon as the tree arrives, even when the parallel tabs request is still pending.
  private acceptTarget(chats: BotConversation[]): boolean {
    const route = this.route!;
    if (route.verifyHome || !route.chat?.liveSessionId || route.chat.closed ||
      verifiedBotChat(route.bot, route.chat, chats)) return true;
    this.verifiedEpoch = -1;
    route.selectionEpoch = -1;
    this.stopAskCount?.();
    this.stopAskCount = undefined;
    route.selectTab = false;
    this.present = false;
    this.chatsRequest++;
    this.chatsLoading = false;
    this.pane = undefined;
    this.stopTabStream();
    this.publishView();
    this.onBack();
    return false;
  }

  private async loadBotChats(force: boolean = false): Promise<void> {
    if (!this.visible || !this.present || !this.isCurrentRoute() || this.state !== ConnectionState.Connected ||
      (!force && this.chatsEpoch === this.epoch && this.verifiedEpoch === this.epoch)) {
      return;
    }
    const route = this.route!;
    const epoch = this.epoch;
    this.chatsEpoch = epoch;
    this.chatsLoading = true;
    const request = ++this.chatsRequest;
    const current = (): boolean => request === this.chatsRequest && this.visible && this.present && this.route === route &&
      this.isCurrentRoute() && this.state === ConnectionState.Connected && this.epoch === epoch;
    try {
      const rpc = this.service!.rpcFor(route.hostId);
      // Publish the badge independently of status and chat-tree latency. Share the same read for agent restoration.
      const pendingTabs = this.loadBotTabs();
      const status = await rpc.readHostCapabilities();
      if (!current()) {
        return;
      }
      const caps = status.capabilities;
      if (Array.isArray(caps)) {
        this.supportsItems = caps.includes(BOTS_ITEMS);
        this.capabilities = caps;
      }
      const mobile = Array.isArray(caps) && caps.includes(BOTS_MOBILE);
      const directory = await readBotDirectory(rpc, route.bot, mobile, undefined, pendingTabs, chats => {
        if (current()) this.acceptTarget(chats);
      }, force);
      if (current() && !directory.chatsError && this.acceptTarget(directory.chats)) {
        this.botChats = directory.chats;
        if (this.onAskCount) {
          const previous = this.stopAskCount;
          const count = (statuses?: Map<string, ChatStatus>, ready: boolean = true, failed: boolean = false): void => {
            if (current() && ready && !failed) this.onAskCount?.(epoch, botChatAsks(directory.chats, statuses).length);
          };
          if (caps?.includes(CHAT_STATUS_FEED)) {
            try {
              this.stopAskCount = rpc.observeChatStatuses(count);
            } catch {
              // Badge coverage can fail independently of the verified chat directory.
              this.stopAskCount = undefined;
            }
          } else {
            this.stopAskCount = undefined;
            count();
          }
          previous?.();
        }
        this.verifiedEpoch = epoch;
        route.selectionEpoch = epoch;
        if (route.selectTab && !route.verifyHome && !route.restored && !route.chat.closed) this.loadBotTabs();
        this.publishView();
        // Opening a home conversation can return a live session id. Save the catalog id once known.
        const stable = this.catalogChatId(route.chat);
        if (this.homeReady && stable && route.stableChatId !== stable) {
          route.stableChatId = stable;
          this.onResolved();
        }
        this.loadWebTabs();
      }
    } catch {
      // Keep the header usable even if the host fails to list sibling chats.
    } finally {
      if (current()) {
        this.chatsLoading = false;
      }
    }
  }

  private openSourceChat(chatId: string): void {
    const id = chatId.trim();
    if (!id || !this.visible || id === this.chat.id || id === this.chat.liveSessionId || this.state !== ConnectionState.Connected) {
      return;
    }
    const target = this.botChats.find(chat => chat.id === id) ?? this.botChats.find(chat => chat.liveSessionId === id);
    if (!target) {
      return;
    }
    this.onSwitchChat(target);
    this.setChatsOpen(false);
  }

  private browserWorktreeId(): string {
    return botFolderWorktreeTarget(this.chat.worktreeId || this.route!.bot.folderWorkspaceId);
  }

  private browserUnavailable(): string {
    if (!this.capabilities.length) {
      return '';
    }
    return this.capabilities.includes(BROWSER_SCREENCAST) ? '' : localized($r('app.string.browser_unsupported'));
  }

  private viewingTabInfo(): BrowserTabInfo {
    const tab = this.viewingTab;
    return {
      browserPageId: this.viewingPage,
      url: tab ? tab.url : '',
      loading: false
    };
  }

  private viewingTitle(): string {
    const tab = this.viewingTab;
    if (tab) {
      return drawerTabTitle(tab);
    }
    return this.viewingPage ? '网页标签' : conversationTitle(this.chat);
  }

  private syncViewingTab(): void {
    if (!this.viewingPage) {
      this.viewingTab = undefined;
      return;
    }
    for (let i = 0; i < this.webTabs.length; i++) {
      if (this.webTabs[i].browserPageId === this.viewingPage) {
        this.viewingTab = this.webTabs[i];
        return;
      }
    }
  }

  private applySessionWebTabs(snapshot: SessionTabs | undefined, worktree: string): void {
    const sources: DrawerSessionTabSource[] = (snapshot?.tabs ?? [])
      .filter(tab => !tab.closed && (!tab.worktreeId || botFolderWorktreeTarget(tab.worktreeId) === worktree))
      .map((tab: SessionTab): DrawerSessionTabSource => ({
        id: tab.id, type: tab.type, title: tab.title, url: tab.url ?? '',
        browserPageId: tab.browserPageId ?? null, isActive: tab.isActive
      }));
    this.webTabs = sessionBrowserTabs(sources);
    this.syncViewingTab();
  }

  private async loadWebTabs(force: boolean = false): Promise<void> {
    if (!this.visible || !this.route!.shown || !this.isCurrentRoute() || this.state !== ConnectionState.Connected) {
      return;
    }
    const worktreeId = this.browserWorktreeId();
    if (!worktreeId) {
      this.webTabs = [];
      this.webTabsSupported = false;
      this.webLoading = false;
      return;
    }
    const epoch = this.epoch;
    if (!force && this.webTabsEpoch === epoch && this.webTabsWorktree === worktreeId) {
      return;
    }
    this.webTabsEpoch = epoch;
    this.webTabsWorktree = worktreeId;
    const request = ++this.webTabsRequest;
    const route = this.route!;
    const hostId = route.hostId;
    const folder = botFolderWorktreeTarget(route.bot.folderWorkspaceId);
    const current = (): boolean => this.visible && this.route === route && this.isCurrentRoute() &&
      route.hostId === hostId && botFolderWorktreeTarget(route.bot.folderWorkspaceId) === folder && this.epoch === epoch &&
      this.state === ConnectionState.Connected && request === this.webTabsRequest &&
      this.browserWorktreeId() === worktreeId;
    this.webLoading = !this.webTabs.length;
    try {
      const rpc = this.service!.rpcFor(route.hostId);
      const before = this.pushedFrames;
      const listing = await rpc.browser.listTabs(worktreeId, epoch);
      if (!current()) {
        return;
      }
      this.webTabsSupported = listing.supported;
      if (listing.supported) {
        if (before !== this.pushedFrames && this.botTabs?.tabs.length === 0) return;
        this.webTabs = mergeDrawerWebTabs(listing.tabs.map((tab: BrowserRemoteTab): DrawerWebTab => ({
          browserPageId: tab.browserPageId,
          title: tab.title,
          url: tab.url,
          active: tab.active,
          index: tab.index
        })));
        if (this.closedWebPages?.length && this.webTabs.length) {
          const openIds = new Set<string>(this.webTabs.map(tab => tab.browserPageId));
          const remaining = this.closedWebPages.filter(pageId => !openIds.has(pageId));
          if (remaining.length !== this.closedWebPages.length) {
            this.closedWebPages = remaining;
          }
        }
        this.webNotice = '';
        this.syncViewingTab();
        return;
      }
      // Older browser APIs share the Bot inventory. Avoid a competing list during reveal or activation.
      if (folder && worktreeId === folder) {
        await this.pendingTabs;
        if (current()) this.applySessionWebTabs(this.botTabs, worktreeId);
      } else {
        const fallback = await rpc.listTabs(worktreeId).catch(() => undefined);
        if (current() && fallback && isPublishedTabSnapshot(fallback)) this.applySessionWebTabs(fallback, worktreeId);
      }
    } catch (error) {
      if (current()) {
        this.webNotice = friendlyError(error as Error, '无法读取网页标签');
      }
    } finally {
      if (current()) {
        this.webLoading = false;
      }
    }
  }

  private showChat(): void {
    this.viewingPage = '';
    this.viewingTab = undefined;
    this.viewingTerminal = '';
    this.viewingTerminalTitle = '';
  }

  private showWebTab(tab: DrawerWebTab): void {
    if (!tab.browserPageId) {
      return;
    }
    this.viewingTerminal = '';
    this.viewingTerminalTitle = '';
    this.viewingPage = tab.browserPageId;
    this.setChatsOpen(false);
    this.viewingTab = tab;
    this.webNotice = '';
    const worktreeId = this.browserWorktreeId();
    const epoch = this.epoch;
    const hostId = this.route!.hostId;
    if (worktreeId && this.state === ConnectionState.Connected) {
      this.service!.rpcFor(hostId).browser.activateTab(worktreeId, tab.browserPageId, epoch).catch(() => {});
    }
  }

  private showTerminalTab(tab: BotDrawerOtherTab): void {
    if (!tab.supported || !tab.terminal) {
      return;
    }
    this.viewingPage = '';
    this.viewingTab = undefined;
    this.viewingTerminal = tab.terminal;
    this.viewingTerminalTitle = tab.title || localized($r('app.string.session_tab_terminal'));
    this.setChatsOpen(false);
    const worktree = botFolderWorktreeTarget(this.route!.bot.folderWorkspaceId);
    if (worktree && this.state === ConnectionState.Connected) {
      this.service!.rpcFor(this.route!.hostId).activateSessionTab(worktree, tab.tabId).catch(() => {});
    }
  }

  private async closeWebTab(tab: DrawerWebTab): Promise<void> {
    if (this.closingPage || !this.webTabsSupported || !this.webCloseSupported ||
      this.state !== ConnectionState.Connected) {
      return;
    }
    const worktreeId = this.browserWorktreeId();
    if (!worktreeId) {
      return;
    }
    const epoch = this.epoch;
    const hostId = this.route!.hostId;
    const next = closeFallbackTarget(this.webTabs, tab.browserPageId, this.viewingPage);
    this.closingPage = tab.browserPageId;
    this.webNotice = '';
    try {
      const result = await this.service!.rpcFor(hostId).browser.closeTab(worktreeId, tab.browserPageId, epoch);
      if (!this.visible || this.epoch !== epoch || this.browserWorktreeId() !== worktreeId) {
        return;
      }
      if (!result.supported) {
        this.webCloseSupported = false;
        this.webNotice = localized($r('app.string.browser_update_desktop'));
        return;
      }
      if (!result.closed) {
        this.webNotice = '电脑未确认关闭网页标签。';
        await this.loadWebTabs(true);
        return;
      }
      const closedPages = Array.isArray(this.closedWebPages) ? this.closedWebPages : [];
      if (!closedPages.includes(tab.browserPageId)) {
        this.closedWebPages = closedPages.concat([tab.browserPageId]);
      }
      this.webTabs = this.webTabs.filter((row: DrawerWebTab) => row.browserPageId !== tab.browserPageId);
      if (this.viewingPage === tab.browserPageId) {
        if (next) {
          this.viewingPage = next.browserPageId;
          this.viewingTab = next;
          if (this.state === ConnectionState.Connected) {
            this.service!.rpcFor(hostId).browser.activateTab(worktreeId, next.browserPageId, epoch).catch(() => {});
          }
        } else {
          this.showChat();
        }
      }
      await this.loadWebTabs(true);
      this.loadBotTabs?.()?.catch(() => {});
    } catch (error) {
      if (this.visible) {
        if (browserMethodUnavailable(error as Error)) {
          this.webCloseSupported = false;
          this.webNotice = localized($r('app.string.browser_update_desktop'));
        } else {
          this.webNotice = friendlyError(error as Error, '无法关闭网页标签');
        }
      }
    } finally {
      this.closingPage = '';
    }
  }

  private openNewTab(): void {
    if (this.state !== ConnectionState.Connected || this.webCreating || this.newTabBusy) return;
    this.webNotice = '';
    this.setChatsOpen(false);
    this.newTabFrame = this.pushedFrames;
    this.newTabOpen = true;
  }

  private newTabCurrent(route: BotRoute): boolean {
    return this.visible && this.newTabOpen && this.route === route && route.shown &&
      this.state === ConnectionState.Connected;
  }

  private botTabResult(route: BotRoute, result: BotTabResult): void {
    if (!this.newTabCurrent(route)) return;
    const previousOwner = route.tabOwner;
    if (result.bot?.id === route.bot.id) route.bot = result.bot;
    this.syncTabOwner();
    if (result.directory) {
      // An earlier drawer refresh must not overwrite the tree read after the write.
      this.chatsRequest++;
      this.chatsLoading = false;
      this.cancelTabRead();
      if (result.directory.tabs && this.newTabFrame === this.pushedFrames) {
        this.applyBotTabs(result.directory.tabs);
      }
      if (!result.directory.chatsError) {
        if (!this.acceptTarget(result.directory.chats)) return;
        this.botChats = result.directory.chats;
        this.verifiedEpoch = this.epoch;
        this.publishView();
      }
    }
    if (result.chat) {
      this.newTabOpen = false;
      this.showChat();
      this.onSwitchChat(result.chat);
    } else if (previousOwner && !sameBotTabOwner(previousOwner, this.tabOwner())) {
      this.loadBotTabs();
      this.loadWebTabs(true);
    }
  }

  @Builder
  private newTabSheet(route: BotRoute) {
    Column() {
      if (this.webNotice) {
        Notice({ title: this.webNotice })
      }
      NewTabSheet({
        mode: 'bot', service: this.service, hostId: route.hostId, workspaceId: route.bot.folderWorkspaceId ?? '',
        botId: route.bot.id, botAgent: route.bot.agent ?? '', connectionGeneration: this.epoch,
        activeTabId: this.viewingPage || this.chat.liveSessionId || this.chat.id,
        connected: this.state === ConnectionState.Connected, busy: this.webCreating || this.newTabBusy,
        webCreateSupported: this.webTabsSupported && this.webCreateSupported,
        isCurrent: () => this.newTabCurrent(route),
        onBusyChange: (busy: boolean) => this.newTabBusy = busy,
        onBotResult: (result: BotTabResult) => this.botTabResult(route, result),
        onOpenWeb: (url: string) => this.createWebTab(url),
        onClose: () => this.newTabOpen = false
      }).layoutWeight(1)
    }.width('100%').height('100%')
  }

  private async createWebTab(input: string): Promise<void> {
    const route = this.route!;
    if (!this.newTabCurrent(route) || this.webCreating || this.newTabBusy ||
      !this.webTabsSupported || !this.webCreateSupported) {
      return;
    }
    const address = normalizeNewTabUrl(input);
    if (!address) {
      this.webNotice = '请输入有效的 HTTP 或 HTTPS 地址。';
      return;
    }
    const worktreeId = this.browserWorktreeId();
    if (!worktreeId) {
      this.webNotice = '';
      return;
    }
    const epoch = this.epoch;
    const current = (): boolean => this.newTabCurrent(route) && this.epoch === epoch &&
      this.browserWorktreeId() === worktreeId;
    this.webCreating = true;
    this.webNotice = '';
    try {
      const result = await this.service!.rpcFor(route.hostId).browser.openTab(worktreeId, epoch, address);
      if (!current()) {
        return;
      }
      if (!result.supported || !result.browserPageId) {
        this.webCreateSupported = false;
        this.webNotice = localized($r('app.string.browser_update_desktop'));
        return;
      }
      const page = result.browserPageId;
      if (this.closedWebPages?.includes(page)) {
        this.closedWebPages = this.closedWebPages.filter(id => id !== page);
      }
      const existing = this.webTabs.find((row: DrawerWebTab) => row.browserPageId === page);
      if (!existing) {
        this.webTabs = mergeDrawerWebTabs(this.webTabs.concat([{
          browserPageId: page,
          title: '',
          url: address,
          active: true,
          index: this.webTabs.length
        }]));
      }
      this.viewingTerminal = '';
      this.viewingTerminalTitle = '';
      this.viewingPage = page;
      this.viewingTab = this.webTabs.find((row: DrawerWebTab) => row.browserPageId === page);
      this.newTabOpen = false;
      await this.loadWebTabs(true);
      this.syncViewingTab();
    } catch (error) {
      if (current()) {
        if (browserMethodUnavailable(error as Error)) {
          this.webCreateSupported = false;
          this.webNotice = localized($r('app.string.browser_update_desktop'));
        } else {
          this.webNotice = friendlyError(error as Error, '无法新建网页标签');
        }
      }
    } finally {
      if (this.visible && this.route === route && this.epoch === epoch) {
        this.webCreating = false;
      }
    }
  }

  private headerQuickActions(): HeaderQuickAction[] {
    const actions: HeaderQuickAction[] = [];
    if (this.supportsItems) {
      actions.push({
        label: botItemsLabel(this.needsYouCount),
        glyph: $r('app.media.ui_clipboard_list'),
        badgeCount: this.needsYouCount,
        action: () => this.onItems(this.route!.bot, 0, '', 'items')
      });
    } else {
      actions.push({
        label: localized($r('app.string.bot_open')),
        glyph: $r('app.media.ui_info'),
        action: () => this.onItems(this.route!.bot, 0, '', 'chat')
      });
    }
    return actions;
  }

  private tabsAction(): HeaderQuickAction {
    const folder = this.route!.bot.folderWorkspaceId ?? '';
    const closedPages = Array.isArray(this.closedWebPages) ? this.closedWebPages : [];
    const count = botDrawerTabCount(folder, this.botTabs, this.webTabs, this.chat, this.botChats, closedPages);
    const needsYou = botTabsNeedingYou(folder, this.botTabs, this.botChats, closedPages, this.webTabs);
    let label = count === 1 ? localizedArgs($r('app.string.bot_tab_count_one'), count) :
      localizedArgs($r('app.string.bot_tab_count'), count);
    if (needsYou > 0) {
      label += needsYou === 1 ? localizedArgs($r('app.string.bot_tab_needs_you_one'), needsYou) :
        localizedArgs($r('app.string.bot_tab_needs_you_other'), needsYou);
    }
    return {
      label,
      badgeText: tabBadgeText(count),
      action: () => this.setChatsOpen(true)
    };
  }

  private matchesCurrentChat(item: BotConversation): boolean {
    return isCurrentBotChat(this.route!.bot, this.chat, item, this.botChats);
  }

  private isCurrentChat(item: BotConversation): boolean {
    return !this.viewingPage && !this.viewingTerminal && this.matchesCurrentChat(item);
  }

  private drawerInventory(): BotDrawerInventory {
    const closedPages = Array.isArray(this.closedWebPages) ? this.closedWebPages : [];
    return buildBotDrawerInventory(this.route!.bot.folderWorkspaceId ?? '', this.botTabs, this.webTabs,
      this.botChats, this.chat, closedPages);
  }

  private setChatsOpen(open: boolean, revealHistory: boolean = false): void {
    if (open) {
      try {
        this.getUIContext().getFocusController().clearFocus();
      } catch {
        // Ignore when the UI context is unavailable during teardown or unit tests.
      }
      const inventory = this.drawerInventory();
      const viewingHistory = !this.viewingPage && !this.viewingTerminal &&
        inventory.historyChats.some(item => this.matchesCurrentChat(item));
      const unreadHistory = revealHistory && !inventory.activeChats.some(item => !this.matchesCurrentChat(item) &&
        item.activityUnread === true) && inventory.historyChats.some(item => item.activityUnread === true);
      this.historyExpanded = viewingHistory || unreadHistory;
      if (this.verifiedEpoch !== this.epoch) {
        this.onItemsChanged();
        this.loadBotChats(true);
      } else {
        this.loadBotChats(false);
      }
      this.loadWebTabs(true);
    }
    if (this.chatsOpen === open) {
      return;
    }
    if (this.reducedEffects) {
      this.chatsOpen = open;
      return;
    }
    try {
      this.getUIContext().animateTo(motionAnimateParam(PANEL_MS, this.reducedEffects, Curve.EaseOut), () => {
        this.chatsOpen = open;
      });
    } catch {
      this.chatsOpen = open;
    }
  }

  private switcherPartition(): BotDrawerChatPartition {
    const inventory = this.drawerInventory();
    return { active: inventory.activeChats, history: inventory.historyChats };
  }

  private switcherRows(): BotConversation[] {
    return this.drawerInventory().activeChats;
  }

  private switcherHistoryRows(): BotConversation[] {
    return this.drawerInventory().historyChats;
  }

  private switcherWebTabs(): DrawerWebTab[] {
    return this.drawerInventory().webTabs;
  }

  private switcherOtherTabs(): BotDrawerOtherTab[] {
    return this.drawerInventory().otherTabs;
  }

  private hasActiveDrawerTabs(): boolean {
    return this.drawerInventory().hasActiveEntries;
  }

  private otherTabTitle(tab: BotDrawerOtherTab): string {
    if (tab.title) {
      return tab.title;
    }
    switch (tab.type) {
      case 'terminal': return localized($r('app.string.session_tab_terminal'));
      case 'file':
      case 'markdown': return localized($r('app.string.session_tab_file'));
      case 'agent-session': return 'Agent';
      default: return localized($r('app.string.session_tab_label'));
    }
  }

  private otherTabSubtitle(tab: BotDrawerOtherTab): string {
    if (tab.supported) {
      return tab.paneCount > 1 ? localized($r('app.string.session_tab_terminal')) + ' · ' + tab.paneCount.toString() : '';
    }
    return tab.reason === 'pending-terminal' ?
      localized($r('app.string.session_state_pending_terminal')) :
      localized($r('app.string.session_tab_unsupported'));
  }

  @Builder
  private otherTabRow(tab: BotDrawerOtherTab) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(tab.type === 'terminal' ? $r('sys.symbol.code_square') : $r('sys.symbol.doc'))
            .fontSize(17)
            .fontColor([tab.supported && this.viewingTerminal === tab.terminal ?
              $r('app.color.orca_ink') : $r('app.color.orca_secondary')])
        }.width(24).height(24)
        Column({ space: 2 }) {
          Text(this.otherTabTitle(tab))
            .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
            .fontWeight(tab.supported && this.viewingTerminal === tab.terminal ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(tab.supported ? $r('app.color.orca_ink') : $r('app.color.orca_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          if (this.otherTabSubtitle(tab)) {
            Text(this.otherTabSubtitle(tab))
              .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (tab.supported && this.viewingTerminal === tab.terminal) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.orca_accent')])
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').constraintSize({ minHeight: 46 }).padding({ left: 10, right: 12, top: 4, bottom: 4 })
      .borderRadius(RADIUS.control).clip(true)
      .backgroundColor(tab.supported && this.viewingTerminal === tab.terminal ?
        $r('app.color.orca_raised') : Color.Transparent)
      .enabled(tab.supported)
      .opacity(tab.supported ? 1 : 0.72)
      .accessibilityText(this.otherTabTitle(tab) + (this.otherTabSubtitle(tab) ? ' · ' + this.otherTabSubtitle(tab) : ''))
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(tab.supported ? 1 : 0.72) } })
      .onClick(() => this.showTerminalTab(tab))
  }

  @LocalBuilder
  private switcherChatRow(bot: DesktopBot, item: BotConversation) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        if (item.home) {
          BotAvatar({ bot, hostId: this.route!.hostId, avatarSize: 24, service: this.service })
        } else {
          Stack({ alignContent: Alignment.Center }) {
            UiIcon({
              glyph: botChatGlyph(item),
              iconSize: 16,
              tint: this.isCurrentChat(item) ? $r('app.color.orca_ink') : $r('app.color.orca_secondary')
            })
          }.width(24).height(24)
        }
        Text(conversationTitle(item))
          .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
          .fontWeight(isChatActivityUnread(item) ? FontWeight.Bold : FontWeight.Regular)
          .fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        chatBadges(item, item.origin === 'automation' ? item.lastActiveAt : undefined, !this.present || !this.chatsOpen)
        if (item.closed) {
          Text(localized($r('app.string.bot_closed'))).fontSize(12).fontColor($r('app.color.orca_muted'))
        }
        if (this.isCurrentChat(item)) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.orca_accent')])
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').constraintSize({ minHeight: 46 }).padding({ left: 10, right: 12 })
      .borderRadius(RADIUS.control).clip(true)
      .backgroundColor(this.isCurrentChat(item) ?
        $r('app.color.orca_raised') : Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => {
        if (!this.matchesCurrentChat(item)) {
          this.onSwitchChat(item);
        } else if (this.viewingPage || this.viewingTerminal) {
          this.showChat();
          this.route!.selectTab = true;
          this.cancelTabRead();
          this.loadBotTabs();
        }
        this.setChatsOpen(false);
      })
  }

  @Builder
  chatSwitcherDrawer() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor(this.theme === 'dark' ? 'rgba(0, 0, 0, 0.52)' : 'rgba(0, 0, 0, 0.24)')
        .transition(this.reducedEffects ? TransitionEffect.IDENTITY :
          TransitionEffect.OPACITY.animation(motionAnimateParam(PANEL_MS, false, Curve.EaseOut)))
        .onClick(() => this.setChatsOpen(false))
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.route!.bot.name)
              .fontSize(NAV_TITLE.fontSize).lineHeight(lineHeightFp(NAV_TITLE))
              .fontWeight(NAV_TITLE.fontWeight).fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(connectionLabel(this.state))
              .fontSize(NAV_SUBTITLE.fontSize).lineHeight(lineHeightFp(NAV_SUBTITLE))
              .fontColor($r('app.color.orca_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          IconButton({ glyph: $r('app.media.ui_x'), label: localized($r('app.string.action_close')),
            action: () => this.setChatsOpen(false) })
        }.width('100%').padding({ left: 18, right: 8, top: 10, bottom: 4 }).alignItems(VerticalAlign.Center)

        Stack({ alignContent: Alignment.BottomEnd }) {
          Scroll() {
            Column({ space: 12 }) {
              if (this.supportsItems) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 12 }) {
                  UiIcon({ glyph: $r('app.media.ui_clipboard_list'), iconSize: 19, tint: $r('app.color.orca_ink') })
                  Text($r('app.string.bot_tab_items'))
                    .fontSize(ROW_TITLE_MEDIUM.fontSize).lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                    .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                  if (this.needsYouCount > 0) {
                    UnreadDotBadge({ count: this.needsYouCount, showCount: true, tone: 'danger' })
                  }
                  UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
                }.width('100%').alignItems(VerticalAlign.Center)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 10 })
                .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                .accessibilityText(botItemsLabel(this.needsYouCount))
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                .onClick(() => {
                  this.onItems(this.route!.bot, 0, '', 'items');
                  this.setChatsOpen(false);
                })
              GroupedDivider({ insetStart: 8, insetEnd: 8 })
            }

            Column({ space: 4 }) {
              Text($r('app.string.bot_drawer_chats'))
                .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
                .padding({ left: 10, bottom: 4 })
              if (this.chatsLoading && !this.botChats.length) {
                Notice({ title: localized($r('app.string.bot_loading_chats')) })
              }
              Column({ space: 2 }) {
                if (this.switcherRows().length) {
                  BotChatRows({ hostId: this.route!.hostId, bot: this.route!.bot, chats: this.switcherRows(),
                    inset: 10, chatContent: this.switcherChatRow })
                } else if (!this.chatsLoading && !this.webLoading && !this.hasActiveDrawerTabs()) {
                  Text($r('app.string.bot_drawer_no_active_tabs'))
                    .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                    .fontColor($r('app.color.orca_muted')).padding({ left: 10, right: 10, top: 6, bottom: 6 })
                }
              }.width('100%')
            }.width('100%').alignItems(HorizontalAlign.Start)

            if (this.switcherWebTabs().length || this.webNotice || this.webLoading) {
              BotDrawerTabsSection({
                tabs: this.switcherWebTabs(),
                activePageId: this.viewingPage,
                canClose: this.webTabsSupported && this.webCloseSupported &&
                  this.state === ConnectionState.Connected,
                loading: this.webLoading,
                notice: this.webNotice,
                closingPage: this.closingPage,
                onOpenTab: (tab: DrawerWebTab) => this.showWebTab(tab),
                onCloseTab: (tab: DrawerWebTab) => this.closeWebTab(tab)
              })
            }

            if (this.switcherOtherTabs().length) {
              Column({ space: 2 }) {
                ForEach(this.switcherOtherTabs(), (tab: BotDrawerOtherTab) => {
                  this.otherTabRow(tab)
                }, (tab: BotDrawerOtherTab) => JSON.stringify([tab.id, tab.type, tab.title, tab.terminal ?? '',
                  tab.paneCount, tab.supported, tab.reason, this.viewingTerminal === tab.terminal]))
              }.width('100%')
            }

            if (this.switcherHistoryRows().length) {
              GroupedDivider({ insetStart: 8, insetEnd: 8 })
              Column({ space: 4 }) {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 8 }) {
                    Text($r('app.string.bot_drawer_history'))
                      .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                      .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
                    Text(this.switcherHistoryRows().length.toString())
                      .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                      .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
                    Blank()
                    if (!this.historyExpanded && this.switcherHistoryRows().some(item => item.activityUnread === true)) {
                      UnreadDotBadge({ count: 1, showCount: false, tone: 'accent',
                        label: localized($r('app.string.read_state_unread')) })
                    }
                    DisclosureArrow({ expanded: this.historyExpanded })
                  }.width('100%').alignItems(VerticalAlign.Center)
                }.width('100%').constraintSize({ minHeight: 40 }).padding({ left: 10, right: 10 })
                  .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                  .accessibilityText(localized($r('app.string.bot_drawer_history')) + ' · ' +
                    this.switcherHistoryRows().length.toString() + ' · ' +
                    localized(this.historyExpanded ? $r('app.string.home_fold') : $r('app.string.home_expand')))
                  .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                  .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  .onClick(() => { this.historyExpanded = !this.historyExpanded; })
                if (this.historyExpanded) {
                  Column({ space: 2 }) {
                    BotChatRows({ hostId: this.route!.hostId, bot: this.route!.bot, chats: this.switcherHistoryRows(),
                      inset: 10, chatContent: this.switcherChatRow })
                  }.width('100%')
                }
              }.width('100%').alignItems(HorizontalAlign.Start)
            }

            if (drawerWorkspaceRows(this.activeTasks, this.route!.hostId, this.chat.worktreeId ?? '', 6).length) {
              GroupedDivider({ insetStart: 8, insetEnd: 8 })
              Column({ space: 4 }) {
                Text($r('app.string.bot_drawer_other_workspaces'))
                  .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                  .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
                  .padding({ left: 10, bottom: 4 })
                Column({ space: 2 }) {
                  ForEach(drawerWorkspaceRows(this.activeTasks, this.route!.hostId, this.chat.worktreeId ?? '', 6),
                    (row: AgentActivityRow) => {
                      Button({ type: ButtonType.Normal }) {
                        Row({ space: 10 }) {
                          Stack({ alignContent: Alignment.Center }) {
                            if (agentWorking(row.status)) {
                              WorkingSpinnerRing({ ringSize: 14, paused: !this.present || !this.chatsOpen })
                            } else if (agentMonitoring(row.status)) {
                              MonitoringWaveIcon({ iconSize: 13 })
                            } else {
                              SemanticStatusDot({ status: agentSemanticStatus(row.status), dotSize: 7 })
                            }
                          }.width(16).height(20).flexShrink(0)
                          Column({ space: 2 }) {
                            Text(worktreeTitle(row.tree))
                              .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
                              .fontColor($r('app.color.orca_ink'))
                              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                            Text(row.hostName)
                              .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                              .fontColor($r('app.color.orca_muted'))
                              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                          if (formatRelativeTime(row.time)) {
                            Text(formatRelativeTime(row.time))
                              .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                              .fontFeature(TABULAR_NUMS_FEATURE)
                              .fontColor($r('app.color.orca_muted')).flexShrink(0)
                          }
                        }.width('100%').alignItems(VerticalAlign.Center)
                      }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(RADIUS.control)
                        .backgroundColor(Color.Transparent)
                        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                        .onClick(() => {
                          this.setChatsOpen(false);
                          this.onOpenTask(row);
                        })
                    }, (row: AgentActivityRow) => row.hostId + ':' + row.worktreeId)
                }.width('100%')
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            }.width('100%').padding({ left: 10, right: 10, bottom: drawerScrollBottomPadding(true, this.gestureInset) })
              .alignItems(HorizontalAlign.Start)
          }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
          BotDrawerTabsFab({
            visible: true, connected: this.state === ConnectionState.Connected,
            creating: this.webCreating || this.newTabBusy,
            bottomInset: this.gestureInset,
            onNewTab: () => this.openNewTab()
          })
        }.width('100%').layoutWeight(1)
      }
      .width('82%').constraintSize({ maxWidth: 320 }).height('100%')
      .backgroundColor(resolveSurfaceMaterialForPreference('sheet', this.theme === 'dark', this.reducedEffects).backgroundColor)
      .backgroundBlurStyle(surfaceBlurStyle('sheet'), surfaceBlurOptions())
      .border({ width: { left: 0.5 }, color: this.theme === 'dark' ? 'rgba(255, 255, 255, 0.14)' : 'rgba(10, 10, 10, 0.08)' })
      .transition(this.reducedEffects ? TransitionEffect.IDENTITY :
        TransitionEffect.move(TransitionEdge.END).animation(motionAnimateParam(PANEL_MS, false, Curve.EaseOut)))
      if (safeGestureInset(this.gestureInset) > 0) {
        // Keep scrolled drawer rows visible behind the gesture indicator without allowing taps underneath.
        Row().width('100%').height(safeGestureInset(this.gestureInset)).backgroundColor(Color.Transparent)
          .hitTestBehavior(HitTestMode.Block).accessibilityLevel('no')
      }
    }.width('100%').height('100%')
  }

  private readOnly(): boolean {
    return this.chat.closed === true || !this.chat.liveSessionId;
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Column() {
        DetailHeader({ title: conversationTitle(this.chat), state: this.state, status: this.route!.bot.name + (this.route!.bot.paused ? ' · ' + localized($r('app.string.queue_paused')) : ''),
          transport: this.transport, showBack: this.showBack,
          onBack: () => {
            if (this.viewingPage || this.viewingTerminal) {
              this.showChat();
            } else {
              this.onBack();
            }
          }, readOnly: !this.viewingPage && !this.viewingTerminal && this.readOnly(),
          surface: 'orca_chat_canvas',
          avatarBot: this.route!.bot, avatarHostId: this.route!.hostId, avatarService: this.service,
          quickActions: this.headerQuickActions(), tabAction: this.tabsAction() })
        Stack({ alignContent: Alignment.Top }) {
          Column() {
            if (this.viewingPage) {
              Row({ space: 8 }) {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 4 }) {
                    SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(15).fontColor([$r('app.color.orca_ink')])
                    Text('返回聊天').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                  }.alignItems(VerticalAlign.Center)
                }.constraintSize({ minHeight: 36 }).padding({ left: 6, right: 10 }).borderRadius(18)
                  .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
                  .onClick(() => this.showChat())
                Column({ space: 1 }) {
                  Text(this.viewingTitle()).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  if (compactAddress(this.viewingTab ? this.viewingTab.url : '')) {
                    Text(compactAddress(this.viewingTab ? this.viewingTab.url : '')).fontSize(11)
                      .fontColor($r('app.color.orca_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  }
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 4 }).alignItems(VerticalAlign.Center)
              ForEach([this.viewingPage], (page: string) => {
                BrowserPane({ service: this.service, hostId: this.route!.hostId, worktreeId: this.browserWorktreeId(),
                  pageId: page, tab: this.viewingTabInfo(), unavailable: this.browserUnavailable(),
                  online: this.present && this.state === ConnectionState.Connected, connectionEpoch: this.epoch,
                  pagePrompts: this.capabilities.includes(BROWSER_PAGE_PROMPTS),
                  historyState: this.capabilities.includes(BROWSER_HISTORY),
                  canStop: this.capabilities.includes(BROWSER_STOP) }).layoutWeight(1)
              }, (page: string) => this.route!.hostId + ':' + this.browserWorktreeId() + ':' + page)
            } else if (this.viewingTerminal) {
              Row({ space: 8 }) {
                Button({ type: ButtonType.Normal }) {
                  Row({ space: 4 }) {
                    SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(15).fontColor([$r('app.color.orca_ink')])
                    Text(localized($r('app.string.session_back_chat'))).fontSize(13).fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_ink'))
                  }.alignItems(VerticalAlign.Center)
                }.constraintSize({ minHeight: 36 }).padding({ left: 6, right: 10 }).borderRadius(18)
                  .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
                  .onClick(() => this.showChat())
                Text(this.viewingTerminalTitle || localized($r('app.string.session_tab_terminal')))
                  .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 4 }).alignItems(VerticalAlign.Center)
              ForEach([this.viewingTerminal], (terminal: string) => {
                TerminalPane({ service: this.service, hostId: this.route!.hostId, terminal, drafts: this.drafts,
                  online: this.present && this.state === ConnectionState.Connected, connectionEpoch: this.epoch }).layoutWeight(1)
              }, (terminal: string) => this.route!.hostId + ':' + terminal)
            } else if (!this.chat.id) {
              if (!this.homeProblem && this.state === ConnectionState.Connected) {
                CenteredLoadingState({ label: localized($r('app.string.loading_chat')), bottomInset: 0 })
              }
            } else {
              ForEach([this.chat.liveSessionId ?? this.chat.id], (sessionId: string) => {
                ChatPane({ service: this.service, hostId: this.route!.hostId,
                  onBotSent: (host: string, bot: string) =>
                    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.rememberSentBot(host, bot),
                  gestureInset: this.gestureInset, sessionId, agent: this.chat.agent ?? '', onReplace: this.onReplace, botId: this.route!.bot.id,
                  botHome: this.chat.home, botFolderWorkspaceId: this.route!.bot.folderWorkspaceId ?? '',
                  worktreeId: this.chat.worktreeId ?? '', draft: this.draft, readOnly: this.readOnly(),
                  openUnread: isChatActivityUnread(this.chat) || !!this.route?.targetTime,
                  disclosures: this.disclosures, active: this.present,
                  online: this.present && this.homeReady && this.state === ConnectionState.Connected &&
                    (this.readOnly() || this.verifiedEpoch === this.epoch),
                  connectionEpoch: this.epoch,
                  activeTasks: this.activeTasks,
                  canOpenTask: true,
                  onOpenTask: (row: AgentActivityRow) => this.onOpenTask(row),
                  canOpenBotItem: this.supportsItems,
                  caps: this.capabilities,
                  onItemsChanged: this.onItemsChanged,
                  onSourceChat: (chatId: string) => this.openSourceChat(chatId),
                  onVisibleTail: (info: ChatVisibleTailInfo) => {
                    this.pane?.tail(info);
                    this.publishView();
                  },
                  onOpenItem: (itemNumber?: number, itemEventId?: string, uid?: string, ownerBotId?: string, questionId?: string) =>
                    this.onItems(this.route!.bot, itemNumber, itemEventId, 'items', uid, ownerBotId, questionId) }).layoutWeight(1)
                  .onVisibleAreaChange([0], (visible: boolean) => this.paneVisibility(sessionId, visible))
                  .onDisAppear(() => this.paneVisibility(sessionId, false))
              }, (sessionId: string) => detailKey(this.route!.hostId, sessionId))
            }
          }.width('100%').height('100%')

          Column({ space: 6 }) {
            if (this.connectionDisplay.visible) {
              if (this.connectionDisplay.phase === 'pair_required' || this.connectionDisplay.phase === 'unlock_required') {
                Notice({ title: this.connectionDisplay.title, detail: this.connectionDisplay.detail,
                  action: this.connectionDisplay.actionLabel,
                  onAction: () => {
                    if (this.connectionDisplay.phase === 'pair_required') this.onPairAgain();
                    else this.service!.connect(this.route!.hostId).catch(() => {});
                  } })
                  .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
                  .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
                  .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
                  .border(surfaceBorder('capsule', this.theme === 'dark'))
                  .borderRadius(RADIUS.surface).clip(true)
                  .shadow(surfaceShadow('capsule', this.theme === 'dark'))
                  .hitTestBehavior(HitTestMode.Default)
              } else {
                ConnectionBanner({ phase: this.connectionDisplay.phase, message: this.connectionDisplay.title,
                  actionLabel: this.connectionDisplay.actionLabel, showAction: this.connectionDisplay.showAction,
                  floating: true,
                  onAction: () => this.service!.connect(this.route!.hostId).catch(() => {}) })
              }
            } else if (this.homeProblem) {
              Notice({ title: this.homeProblem, action: localized($r('app.string.action_retry')), onAction: () => {
                this.homeEpoch = -1;
                this.verifyHome();
              } })
                .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
                .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
                .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
                .border(surfaceBorder('capsule', this.theme === 'dark'))
                .borderRadius(RADIUS.surface).clip(true)
                .shadow(surfaceShadow('capsule', this.theme === 'dark'))
                .hitTestBehavior(HitTestMode.Default)
            } else if (this.homeReady && !this.readOnly() && this.verifiedEpoch !== this.epoch && !this.chatsLoading) {
              Notice({ title: localized($r('app.string.bot_chats_read_failed')), action: localized($r('app.string.action_retry')),
                onAction: () => this.loadBotChats(true) })
                .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
                .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
                .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
                .border(surfaceBorder('capsule', this.theme === 'dark'))
                .borderRadius(RADIUS.surface).clip(true)
                .shadow(surfaceShadow('capsule', this.theme === 'dark'))
                .hitTestBehavior(HitTestMode.Default)
            }
            if (!this.viewingPage && !this.viewingTerminal && this.homeReady && this.chat.home && this.verifiedEpoch === this.epoch &&
              otherUnreadChats(this.route!.hostId, this.route!.bot, this.chat, this.botChats, this.activeTasks)) {
              Notice({ title: localized($r('app.string.read_state_other_unread')),
                action: localized($r('app.string.read_state_unread_chats')), onAction: () => this.setChatsOpen(true, true) })
                .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
                .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
                .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
                .border(surfaceBorder('capsule', this.theme === 'dark'))
                .borderRadius(RADIUS.surface).clip(true)
                .shadow(surfaceShadow('capsule', this.theme === 'dark'))
                .hitTestBehavior(HitTestMode.Default)
            }
          }.width('100%').alignItems(HorizontalAlign.Center).hitTestBehavior(HitTestMode.None)
        }.width('100%').layoutWeight(1)
      }.width('100%').height('100%')
        .padding({ bottom: this.viewingPage || this.viewingTerminal || !this.chat.id ? this.gestureInset : 0 })
      if (this.chatsOpen) {
        this.chatSwitcherDrawer()
      }
    }.width('100%').height('100%')
    .bindSheet($$this.newTabOpen, this.newTabSheet(this.route!), {
      title: { title: localized($r('app.string.ws_new_tab')) }, height: SheetSize.MEDIUM, showClose: true,
      blurStyle: surfaceSheetBlurStyle(), backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.newTabBusy && !this.webCreating) action.dismiss();
      }
    })
  }
}

// Componentized session row so unread-only changes update bold title & bell in-place without rebuilding WorkingSpinnerRing.
@Component
struct SessionActivityRowItem {
  @Require @Prop row: AgentActivityRow;
  @Prop bot?: DesktopBot = undefined;
  @Prop paused: boolean = false;
  @Prop statusText: string = '';
  @Prop previewText: string = '';
  service?: OrcaClientService = undefined;
  onOpen: (row: AgentActivityRow) => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (agentWorking(this.row.status)) {
            WorkingSpinnerRing({ dots: true, ringSize: 16, label: this.statusText, paused: this.paused })
          } else if (agentMonitoring(this.row.status)) {
            MonitoringWaveIcon({ iconSize: 15, label: this.statusText })
          } else if (this.row.status === 'done' && !this.row.unread) {
            UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 14, tint: $r('app.color.orca_muted') })
              .opacity(0.65)
          } else {
            SemanticStatusDot({
              status: agentSemanticStatus(this.row.status),
              dotSize: 8,
              label: this.statusText
            })
          }
        }.width(18).height(21).flexShrink(0)

        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(this.row.title)
              .fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(this.row.unread ? FontWeight.Bold : FontWeight.Regular)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.bot) {
              BotAvatar({ bot: this.bot, hostId: this.row.hostId, avatarSize: 15, service: this.service })
            } else {
              HarnessIcon({ harness: this.row.agentType ?? '', model: this.row.model ?? '', iconSize: 15 })
            }
          }.width('100%').alignItems(VerticalAlign.Center)

          if (this.previewText) {
            Text(this.previewText)
              .fontSize(ROW_SUBTITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor(agentNeedsYou(this.row.status) ? $r('app.color.orca_status_question') : $r('app.color.orca_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }

          Row({ space: 6 }) {
            Text(worktreeTitle(this.row.tree) + (this.row.hostName ? ' · ' + this.row.hostName : ''))
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (formatRelativeTime(this.row.time)) {
              Text(formatRelativeTime(this.row.time))
                .fontSize(META.fontSize)
                .lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1).flexShrink(0)
            }
          }.width('100%').alignItems(VerticalAlign.Center)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .constraintSize({ minHeight: this.previewText ? 74 : 58 })
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(RADIUS.control)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.row.title + ' · ' + this.statusText + ' · ' + worktreeTitle(this.row.tree) +
      (this.row.unread ? ' · ' + localized($r('app.string.read_state_unread')) : ''))
    .onClick(() => this.onOpen(this.row))
    .focusBox(actionFocus())
    .hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }
}

@Entry({ useSharedStorage: true })
@Component
struct Index {
  @LocalStorageProp('clientReady') @Watch('clientAvailable') clientReady: boolean = false;
  @LocalStorageProp('clientFailed') clientFailed: boolean = false;
  @LocalStorageProp('orcaForeground') @Watch('resumeAgentFeed') foreground: number = 0;
  @LocalStorageLink('pairingUri') @Watch('receivePairing') pairingUri: string = '';
  @LocalStorageLink('orcaAgentClick') @Watch('receiveAgentClick') agentClick: string = '';
  @LocalStorageProp('orcaIsForeground') @Watch('foregroundChanged') private isForeground: boolean = false;
  @StorageProp('orcaLanguageEpoch') private languageEpoch: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @StorageProp(TAB_ORDER_STORAGE_KEY) private tabOrderRaw: string = serializeTabOrder(DEFAULT_REORDERABLE_TABS);
  @LocalStorageProp('orcaSecurityReady') @Watch('securityLoaded') private securityReady: boolean = false;
  @LocalStorageLink('orcaLocked') @Watch('gateChanged') private locked: boolean = false;
  @State private privacyChecked: boolean = false;
  @State @Watch('gateChanged') private privacyAgreed: boolean = false;
  @LocalStorageProp('orcaWindow') @Watch('windowChanged') private metrics: WindowMetrics = {
    width: 0, height: 0, top: 0, bottom: 0, left: 0, right: 0, bottomSafeArea: 0, keyboardVisible: false
  };
  @State private hostId: string = '';
  @State private selectedTree: string = '';
  @State private detailHost: string = '';
  @State private filters: WorkspaceFilters = new WorkspaceFilters();
  @State private botId: string = '';
  @State @Watch('rememberTab') private section: PrimarySection = 'feed';
  @State private usageFromActivity: boolean = false;
  @State private mountedTabs: PrimarySection[] = ['feed'];
  @State private agentFilterHost: string = '';
  @State private agentSortMode: string = 'recent';
  @State private sessionQuery: string = '';
  private sessionCache?: SessionListCache;
  @State @Watch('syncVisibleChat') private sessionFilterOpen: boolean = false;
  @State private onlineProfiles: HostProfile[] = [];
  @State @Watch('syncVisibleChat') private workspaceStartOpen: boolean = false;
  @State private workspaceTarget: string = '';
  @State private workspaceRepos: Repo[] = [];
  @State private workspaceStartError: string = '';
  @State private workspaceDraft: WorkspaceCreateDraft = new WorkspaceCreateDraft();
  private readonly workspaceDrafts = new Map<string, WorkspaceCreateDraft>();
  private workspaceRequest = 0;
  @State private clearedDoneKeys: string[] = [];
  @State private clearedActivityKeys: string[] = [];
  @State private batchBusy: boolean = false;
  @State private hasActiveGroupRoom: boolean = false;
  @State private hasOpeningPreview: boolean = false;
  @State @Watch('rememberTab') private topRoute: string = '';
  @State private selectedBotChat: string = '';
  @State private preferredListWidth?: number = undefined;
  @State @Watch('syncVisibleChat') private sheetOpen: boolean = false;
  @State @Watch('moreOpenChanged') private moreOpen: boolean = false;
  @State private moreDragging: boolean = false;
  @State private moreHidden: ReorderableTabId[] = [];
  @State private moreDraft: ReorderableTabId[] = [];
  @State private threadsBadgeCount: number = 0;
  @State private botsBadgeCount: number = 0;
  @State @Watch('syncVisibleChat') private diagnosticsOpen: boolean = false;
  @State private diagnosticHost: string = '';
  @State private pairing: boolean = false;
  @State private pairingSeed: string = '';
  @State private replaceHostId: string = '';
  @LocalStorageLink('diagnosticPairRequest') @Watch('pairFromDiagnostics') diagnosticPairRequest: string = '';
  private pairAfterDiagnostics: string = '';
  @State @Watch('rememberTab') private shown: number = 0;
  @State private botShown: number = 0;
  @State private agentRows: AgentActivityRow[] = [];
  @State private activeAgentRows: AgentActivityRow[] = [];
  @State private workspaceAgents: AgentActivityRow[] = [];
  @State private agentNotices: AgentNotice[] = [];
  @State private agentErrors: number = 0;
  @State private agentTruncated: boolean = false;
  @State private feedSettled: boolean = false;
  @State private hostActiveCounts: Record<string, number> = {};
  @State private activeTotalCount: number = 0;
  @State private agentProblem: string = '';
  @State private homeBots: HomeBotRow[] = [];
  @State private sharedNeedsYou: SharedNeedsYou = {};
  @State private detailCount?: BotDetailCount = undefined;
  @State private chatRefreshSignal?: BotSyncChange = undefined;
  @State private visibleBotPage: number = 0;
  @State private itemVersion: number = 0;
  @State private pageVisible: boolean = true;
  private preloadVisible = false;
  private readonly feedViewport = new BotViewport();
  private readonly botViewport = new BotViewport();
  private eventRouter?: HostEventRouter;
  private readonly itemCounts = new BotItemCounts(undefined,
    (counts: SharedNeedsYou, _staleHosts: string[]) => this.homeBotCatalog?.setSharedNeedsYou(counts),
    (change: BotSyncChange) => this.routeBotChange(change));
  private sessionRoute?: SessionRoute;
  @State private sessionDrawerOpen: boolean = false;
  private countRoute?: BotRoute | BotItemsRoute;
  private readonly paths = new NavPathStack();
  private drafts = new Drafts();
  private readonly disclosures = new DisclosureState();
  private readonly botScroll = new BotListPosition();
  private client?: OrcaClientService;
  private stopObserving?: () => void;
  private agentFeed?: AgentFeed;
  private readonly readChanges = new ReadChanges();
  private readonly viewed = new ViewedActivity();
  private homeBotCatalog?: HomeBots;
  private security?: SecurityPreferences;
  private appLock?: AppLock;
  private navigationRequest = 0;
  private resumeNotice?: () => void;
  private launch?: LaunchPlaceStore;
  @State private launchPreview?: CachedChatTail = undefined;
  @State private launchDraft: ChatDraft = new ChatDraft();
  private pendingLaunch?: PendingLaunch;
  private launchStarted = false;
  private chosenBot = '';
  @State private openingProblem: string = '';
  @State private openingDraft: ChatDraft = new ChatDraft();
  private openingBotKey = '';
  private openingBotRequest = 0;
  private dragStartWidth: number = 0;

  aboutToAppear(): void {
    this.launch = this.getUIContext().getSharedLocalStorage()?.get<LaunchPlaceStore>('orcaLaunchPlace');
    this.reportChrome();
    this.readSecurity();
    this.clientAvailable();
    this.tryLaunch();
  }

  private chromeSurface(route: string): ChromeSurface {
    const hasChatPreview = !this.locked && this.privacyAgreed &&
      (route === 'launch-preview' ? !!this.launchPreview : this.hasOpeningPreview);
    return resolveChromeSurfaceForRoute(route, this.section, this.hasActiveGroupRoom, hasChatPreview);
  }

  private chromeColor(route: string = this.topRoute): Resource {
    const surface = this.chromeSurface(route);
    if (surface === 'orca_chat_canvas') {
      return $r('app.color.orca_chat_canvas');
    }
    if (surface === 'orca_background') {
      return $r('app.color.orca_background');
    }
    return $r('app.color.orca_grouped');
  }

  private reportChrome(): void {
    const surface: ChromeSurface = this.chromeSurface(this.topRoute);
    AppStorage.setOrCreate<string>('orcaChromeSurface', surface);
  }

  private contentTopInset(): number {
    return this.metrics.desktopTitle ? 0 : this.metrics.top;
  }

  private feedbackTopOffset(): number {
    // Clear the page header (52–56 vp) as well as the system bar or desktop drag strip.
    return (this.metrics.desktopTitle?.height ?? this.metrics.top) + this.rootTitleInset() + 56 + 6;
  }

  private securityLoaded(): void {
    this.readSecurity();
    if (this.preloadVisible) this.syncPreload();
    this.tryLaunch();
  }

  private readSecurity(): void {
    if (!this.securityReady) {
      return;
    }
    const storage = this.getUIContext().getSharedLocalStorage();
    const prefs = storage?.get<SecurityPreferences>('orcaSecurity');
    if (!prefs) {
      // Storage failure already falls back to the normal app; never trap the user behind a gate.
      this.privacyChecked = true;
      this.privacyAgreed = true;
      return;
    }
    this.security = prefs;
    this.appLock = storage?.get<AppLock>('orcaAppLock');
    this.privacyAgreed = prefs.privacyAccepted();
    this.privacyChecked = true;
    this.locked = this.appLock?.isLocked() ?? false;
  }

  private acceptPrivacy(): void {
    if (!this.security) {
      this.privacyAgreed = true;
      return;
    }
    this.security.acceptPrivacy().then(() => {
      this.privacyAgreed = true;
    }).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_save_privacy_failed')) });
    });
  }

  private declinePrivacy(): void {
    this.client?.stopPreload();
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    context.terminateSelf().catch(() => {});
  }

  private unlockCompleted(): void {
    this.locked = false;
  }

  private gateChanged(): void {
    this.checkLaunch();
    this.syncItemCounts();
    this.sessionRoute?.refreshTabs?.(true);
    this.syncPolling();
    if (this.countRoute instanceof BotRoute && this.countRoute.shown) {
      this.countRoute.refreshTabs?.(this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed);
    }
    this.syncVisibleChat();
    this.tryLaunch();
  }

  private interactive(): boolean {
    return this.clientReady && !!this.client && this.metrics.width > 0 && this.metrics.height > 0 &&
      this.securityReady && this.privacyChecked && this.security?.privacyAccepted() === true &&
      !this.appLock?.isLocked() && this.canShowFeedback();
  }

  private tryLaunch(): void {
    if (!this.launch || this.launch.decided || !this.client || !this.interactive()) {
      return;
    }
    const request = this.navigationRequest;
    const allowed = (): boolean => this.navigationRequest === request && this.section === 'feed' &&
      !this.topRoute && !this.paths.size() && !this.pairing && !this.agentClick && !this.pairingUri && this.interactive();
    if (this.launchStarted || !allowed()) return;
    this.launchStarted = true;
    this.launch.restore(this.client, allowed, () => systemDateTime.getUptime(systemDateTime.TimeType.STARTUP),
      (place, local) => {
        if (!allowed() || !local.current()) return;
        const id = place.hostId;
        if (id) {
          this.client!.selectHost(id);
          this.hostId = id;
        }
        this.section = place.tab;
        if (place.kind !== 'tab') {
          const pending = new PendingLaunch(place, local, request);
          this.pendingLaunch = pending;
          this.launch!.onSuperseded = () => this.exitPreview(pending);
          if (local.preview) {
            this.launchDraft = this.drafts.preview(local.preview.hostId, local.preview.sessionId, local.preview.pairing!);
            this.launchPreview = local.preview;
            this.paths.pushPath({ name: 'launch-preview', param: pending }, false);
          }
        }
        this.syncRoute();
        this.checkLaunch();
      });
  }

  private launchCurrent(pending: PendingLaunch): boolean {
    if (!pending.local.current()) return false;
    const page = pending.local.preview;
    return !page || this.client?.chatTails.localPreview(page.hostId, page.pairing!, page.sessionId) === page;
  }

  private exitPreview(pending: PendingLaunch): void {
    if (this.pendingLaunch !== pending) return;
    this.pendingLaunch = undefined;
    this.launch!.onSuperseded = undefined;
    this.launchPreview = undefined;
    this.launchDraft = new ChatDraft();
    if (this.paths.size() && this.paths.getParamByIndex(this.paths.size() - 1) === pending) this.paths.pop(false);
    this.syncRoute();
  }

  private checkLaunch(): void {
    const pending = this.pendingLaunch;
    if (!pending) return;
    if (!this.launchCurrent(pending) || pending.request !== this.navigationRequest) {
      this.exitPreview(pending);
      return;
    }
    const client = this.client!;
    const id = pending.place.hostId!;
    const host = client.getHostSnapshot(id);
    const eligible = (): boolean => this.pendingLaunch === pending && pending.request === this.navigationRequest &&
      this.interactive() && !this.agentClick && !this.pairingUri && !this.pairing && this.section === pending.place.tab &&
      (pending.local.preview ? this.paths.size() === 1 && this.paths.getParamByIndex(0) === pending : !this.paths.size());
    if (!eligible() || host?.state !== ConnectionState.Connected || !host.connectionEpoch) {
      pending.epoch = 0;
      pending.checking++;
      return;
    }
    if (pending.epoch === host.connectionEpoch) return;
    pending.epoch = host.connectionEpoch;
    const check = ++pending.checking;
    const foreground = this.launch?.backgroundVersion;
    const rpc = client.rpcFor(id);
    const current = (): boolean => {
      const latest = client.getHostSnapshot(id);
      return this.launch?.backgroundVersion === foreground && pending.checking === check && eligible() && this.launchCurrent(pending) &&
        latest?.state === ConnectionState.Connected && latest.connectionEpoch === pending.epoch && client.rpcFor(id) === rpc;
    };
    const invalid = (): void => {
      if (current()) this.exitPreview(pending);
    };
    verifyLaunch(pending.place, client, current, invalid).then(target => {
      if (target && target.current()) this.applyLaunch(pending, target);
    }).catch((error: Error) => {
      if (launchDenied(error)) invalid();
    }).finally(() => {
      if (pending.checking === check) pending.epoch = 0;
    });
  }

  private applyLaunch(pending: PendingLaunch, target: VerifiedLaunch): void {
    const place = pending.place;
    const id = place.hostId!;
    const preview = pending.local.preview;
    if (preview?.location && place.kind === 'session' && preview.location.worktreeId !== target.tree?.id) {
      this.exitPreview(pending);
      return;
    }
    // The offline composer has no actions. Transfer only text, never a queued send or attachment.
    if (preview && this.launchDraft.holdPreview()) return;
    if (preview && this.launchDraft.text &&
      (place.kind === 'bot-chat' ? target.bot?.id === place.botId && target.chat?.id === place.chatId :
        place.sessionId === preview.sessionId)) {
      this.drafts.transferPreview(id, target.chat?.liveSessionId ?? target.chat?.id ?? place.sessionId!,
        preview.pairing!, this.launchDraft);
    }
    this.pendingLaunch = undefined;
    this.launch!.onSuperseded = undefined;
    this.launchPreview = undefined;
    this.launchDraft = new ChatDraft();
    if (place.kind === 'session') {
      const session = new SessionRoute(id, target.tree!);
      session.restored = true;
      session.publishedSessionId = place.sessionId!;
      session.restoredTabs = target.tabs;
      if (preview) this.paths.replacePath({ name: 'session', param: session }, false);
      else this.paths.pushPath({ name: 'session', param: session }, false);
    } else if (place.kind === 'bot-chat') {
      const chat = new BotRoute(id, target.chat!, target.bot!);
      chat.restored = true;
      chat.restoreEpoch = this.client!.getHostSnapshot(id)?.connectionEpoch ?? -1;
      chat.selectTab = false;
      const name = place.tab === 'feed' ? 'home-bot-chat' : 'bot-chat';
      if (preview) this.paths.replacePath({ name, param: chat }, false);
      else this.paths.pushPath({ name, param: chat }, false);
    } else if (place.kind === 'bot') {
      if (place.tab === 'bot') {
        this.chosenBot = place.botId!;
        this.botId = this.chosenBot;
      } else {
        this.paths.pushPath({ name: 'home-bot-catalog', param: new BotCatalogRoute(id, place.botId!) }, false);
      }
    } else if (place.kind === 'group') {
      const group = new HostToolsRoute(id, '', '', place.groupId);
      group.restoredGroup = target.group;
      this.paths.pushPath({ name: 'bot-groups', param: group }, false);
    }
    this.syncRoute();
  }

  private currentPlace(): LaunchRoute {
    const pending = this.pendingLaunch;
    if (pending && pending.request === this.navigationRequest && pending.local.current() &&
      (pending.local.preview ? this.paths.getParamByIndex(this.paths.size() - 1) === pending : !this.paths.size())) {
      return pending.place;
    }
    const names = this.paths.getAllPathName();
    const tab = launchTab(this.section, names);
    const top = names.pop() ?? '';
    const param = top ? this.paths.getParamByIndex(this.paths.size() - 1) as Object : undefined;
    if (top === 'session') {
      const session = param as SessionRoute;
      if (session.publishedSessionId) {
        return { tab, kind: 'session', hostId: session.hostId, sessionId: session.publishedSessionId };
      }
    } else if (isBotChatRoute(top)) {
      const bot = param as BotRoute;
      if (bot.stableChatId) {
        return { tab, kind: 'bot-chat', hostId: bot.hostId, botId: bot.bot.id, chatId: bot.stableChatId };
      }
      return { tab, kind: 'bot', hostId: bot.hostId, botId: bot.bot.id };
    } else if (top === 'bot-items') {
      const items = param as BotItemsRoute;
      return { tab, kind: 'bot', hostId: items.hostId, botId: items.bot.id };
    } else if (top === 'home-bot-catalog') {
      const catalog = param as BotCatalogRoute;
      if (catalog.botId) {
        return { tab, kind: 'bot', hostId: catalog.hostId, botId: catalog.botId };
      }
      return launchRoot('bot', catalog.hostId);
    } else if (top === 'bot-groups') {
      const group = param as HostToolsRoute;
      if (group.groupId) {
        return { tab, kind: 'group', hostId: group.hostId, groupId: group.groupId };
      }
      return launchRoot('bot', group.hostId);
    } else if (!top && tab === 'bot' && this.chosenBot) {
      return { tab, kind: 'bot', hostId: this.hostId, botId: this.chosenBot };
    }
    return launchRoot(tab, this.hostId);
  }

  private rememberPlace(): void {
    if (this.launch?.decided && this.client && this.isForeground && this.privacyAgreed && !this.locked) {
      this.launch.remember(this.currentPlace());
    }
  }

  private sessionSelected(route: SessionRoute, id: string): void {
    if (route.publishedSessionId !== id) {
      route.restoredTabs = undefined;
      route.publishedSessionId = id;
      this.rememberPlace();
    }
  }

  private restoreMissing(route: SessionRoute): void {
    if (this.topRoute === 'session' && this.paths.getParamByIndex(this.paths.size() - 1) === route &&
      route.restoredTabs && this.navigationRequest === 0) {
      this.changeSection('feed');
    }
  }

  private groupSelected(route: HostToolsRoute, id: string): void {
    if (id && route.entryMode === 'create') route.entryMode = 'room';
    route.groupId = id;
    route.roomActive = !!id;
    if (this.topRoute === 'bot-groups' && this.paths.getParamByIndex(this.paths.size() - 1) === route) {
      this.hasActiveGroupRoom = route.roomActive;
      this.reportChrome();
    }
    route.restoredGroup = undefined;
    this.rememberPlace();
  }

  private pairFromDiagnostics(): void {
    const hostId = this.diagnosticPairRequest;
    if (!hostId) return;
    this.diagnosticPairRequest = '';
    if (this.diagnosticsOpen) {
      this.pairAfterDiagnostics = hostId;
      this.diagnosticsOpen = false;
    } else {
      this.openPairing(hostId);
    }
  }

  private openPairing(hostId: string = ''): void {
    if (hostId && !this.client?.getHostSnapshot(hostId)) return;
    this.navigationRequest++;
    this.launch?.cancel();
    this.replaceHostId = hostId;
    this.sheetOpen = true;
  }

  private openSessionFilter(): void {
    this.navigationRequest++;
    this.launch?.cancel();
    this.sessionFilterOpen = true;
  }

  private popPage(): void {
    this.client?.notifyUserInteraction?.();
    this.navigationRequest++;
    this.launch?.cancel();
    if (this.topRoute || this.paths.getAllPathName().length) this.paths.pop();
    this.syncRoute();
  }

  aboutToDisappear(): void {
    this.navigationRequest++;
    this.pageVisible = false;
    this.client?.stopPreload();
    this.sessionRoute?.refreshTabs?.(false);
    if (this.countRoute instanceof BotRoute) this.countRoute.refreshTabs?.(false);
    this.resumeNotice?.();
    this.viewed.leave();
    this.launch?.dispose();
    if (this.client) {
      this.client.onPairingRetired = undefined;
      this.client.onMemoryPressure = undefined;
    }
    this.itemCounts.stop();
    this.eventRouter?.stop();
    this.stopObserving?.();
    this.agentFeed?.stop();
    this.homeBotCatalog?.stop();
    this.homeBotCatalog = undefined;
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.syncPolling();
    this.syncItemCounts();
    this.sessionRoute?.refreshTabs?.(false);
    this.checkLaunch();
    this.syncVisibleChat();
    if (this.countRoute instanceof BotRoute) this.countRoute.refreshTabs?.(false);
  }

  onPageShow(): void {
    this.pageVisible = true;
    this.pageReturned();
    this.syncPolling();
    this.syncItemCounts();
    this.tryLaunch();
    this.checkLaunch();
  }

  onBackPress(): boolean {
    this.client?.notifyUserInteraction?.();
    if (this.sessionRoute?.dismissTabs) {
      this.sessionRoute.dismissTabs();
      return true;
    }
    const preview = !!this.launchPreview;
    this.navigationRequest++;
    this.launch?.cancel();
    if (preview) return true;
    if (this.workspaceStartOpen) {
      if (!this.workspaceDraft.busy) this.workspaceStartOpen = false;
      return true;
    }
    if (this.sessionFilterOpen) {
      this.sessionFilterOpen = false;
      return true;
    }
    if (this.moreOpen) {
      this.moreOpen = false;
      return true;
    }
    if (this.diagnosticsOpen) {
      this.diagnosticsOpen = false;
      return true;
    }
    if (this.sheetOpen) {
      if (!this.pairing) {
        this.sheetOpen = false;
      }
      return true;
    }
    if (!this.paths.size() && this.compact() && this.section !== 'feed') {
      this.section = 'feed';
      this.syncRoute();
      return true;
    }
    return false;
  }

  private windowChanged(): void {
    this.rememberTab();
    if (this.topRoute === 'settings' && !this.compact()) {
      this.diagnosticsOpen = false;
      this.diagnosticHost = '';
    }
    this.syncVisibleChat();
    this.tryLaunch();
  }

  private compact(): boolean {
    return widthClass(this.metrics.width, this.metrics.height) === 'compact';
  }

  private expanded(): boolean {
    return widthClass(this.metrics.width, this.metrics.height) === 'expanded';
  }

  private expandedDesktop(): boolean {
    return this.expanded() && !!this.metrics.desktopTitle;
  }

  private showRail(): boolean {
    return this.expanded() && this.clientReady && !!this.client;
  }

  private needsFullTitle(): boolean {
    const title = this.metrics.desktopTitle;
    return !!title && this.showRail() && !fitsTitleBesideRail(this.metrics.width, RAIL_WIDTH, title);
  }

  private viewportBottom(): number {
    return Math.max(0, this.metrics.bottomSafeArea - (this.metrics.gestureBottom ?? 0));
  }

  private bottomInset(): number {
    return this.compact() && !this.metrics.keyboardVisible ? BOTTOM_NAV_HEIGHT : 0;
  }

  private listWidth(preferred: number | undefined = this.preferredListWidth): number {
    const railWidth = this.expanded() ? RAIL_WIDTH : 0;
    const minDetail = this.expanded() ? 440 : 400;
    const maxList = this.expanded() ? 340 : 320;
    const minList = this.expanded() ? 256 : 248;
    const limit = Math.min(maxList, this.metrics.width - railWidth - minDetail - LIST_DIVIDER_WIDTH);
    return Math.max(minList, Math.min(limit, preferred ?? (this.expanded() ? 320 : 280)));
  }

  private desktopDetailStart(): number {
    if (!this.expandedDesktop() || !this.showRail()) {
      return 0;
    }
    const split = wideLayout(this.section, this.topRoute) === 'list';
    return this.metrics.left + RAIL_WIDTH + (split ? this.listWidth() + LIST_DIVIDER_WIDTH : 0);
  }

  private windowSafeArea(): WindowSafeArea | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<WindowSafeArea>('orcaWindowSafeArea');
  }

  private discardHostPages(id: string): void {
    if (this.detailCount?.hostId === id) this.detailCount = undefined;
    const indexes: number[] = [];
    for (let i = 0; i < this.paths.size(); i++) {
      const route = this.paths.getParamByIndex(i) as Object | undefined;
      if ((route instanceof SessionRoute || route instanceof BotRoute || route instanceof BotItemsRoute ||
        route instanceof OpeningSession || route instanceof BotCatalogRoute || route instanceof HostToolsRoute) &&
        route.hostId === id) {
        indexes.push(i);
        if (route instanceof OpeningSession) {
          route.generation++;
          this.openingDraft.retire();
        }
        if (route instanceof SessionRoute || route instanceof BotRoute) route.refreshTabs?.(false);
      }
    }
    if (indexes.length) {
      this.navigationRequest++;
      this.paths.removeByIndexes(indexes);
      this.syncRoute();
    }
    if (this.pendingLaunch?.place.hostId === id) {
      this.launchDraft.retire();
      this.exitPreview(this.pendingLaunch);
    }
  }

  private clientAvailable(): void {
    if (this.clientReady && !this.client) {
      this.client = this.getUIContext().getSharedLocalStorage()?.get<OrcaClientService>('orcaClient');
      if (this.client) {
        this.drafts = this.client.drafts;
        this.client.onMemoryPressure = () => {
          this.client?.preloadLowMemory();
          this.drafts.trim(1);
          this.client?.catalog.sweepIdle();
        };
        this.client.onPairingRetired = (id: string) => {
          this.eventRouter?.dropHost(id);
          this.discardHostPages(id);
        };
        this.eventRouter = new HostEventRouter(
          (change: RoutedHostChange) => this.botChanged({
            hostId: change.hostId,
            epoch: change.epoch,
            version: change.version,
            itemBotIds: change.itemBotIds,
            chatBotIds: change.chatBotIds,
            agentListChanged: change.agentListChanged,
            catalog: change.catalog
          }),
          this.client.catalog
        );
        this.eventRouter.setVisible(this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed);
        this.homeBotCatalog = new HomeBots(this.client, (rows: HomeBotRow[]) => this.publishBotCounts(rows));
        this.homeBotCatalog.setSharedNeedsYou({});
      }
      this.stopObserving = this.client?.observeHosts(() => {
        this.client!.listHostSnapshots().forEach(snapshot => {
          const id = snapshot.profile.hostId;
          const identity = snapshot.fault?.action === 'pair' ? '' : pairingScope(snapshot.profile);
          if (this.drafts.bind(id, identity)) this.discardHostPages(id);
        });
        this.resumeNotice?.();
        const detail = this.sessionRoute ?? (this.countRoute instanceof BotRoute ? this.countRoute : undefined);
        if (detail) {
          const host = this.client!.getHostSnapshot(detail.hostId);
          if (!host || host.fault?.action === 'pair' || pairingScope(host.profile) !== detail.identity) this.popPage();
        }
        this.checkLaunch();
        this.onlineProfiles = this.client!.listHostSnapshots()
          .filter(host => host.state === ConnectionState.Connected).map(host => host.profile);
        this.syncPolling();
        this.syncItemCounts();
        this.syncHomeBots();
        this.syncVisibleChat();
        if (!this.client!.getHostSnapshot(this.hostId)) {
          this.hostId = this.client!.activeHostId ?? this.client!.listHosts()[0]?.hostId ?? '';
          if (this.preloadVisible) this.syncPreload();
          this.filters = new WorkspaceFilters();
          this.botId = '';
          this.chosenBot = '';
        }
      });
      if (this.client) {
        let publishedRows: AgentActivityRow[] | undefined = undefined;
        let publishedWorktrees: AgentActivityRow[] | undefined = undefined;
        this.agentFeed = new AgentFeed(this.client, snapshot => {
          this.agentNotices = snapshot.notices;
          this.agentErrors = snapshot.errors;
          this.agentTruncated = snapshot.truncated;
          this.feedSettled = snapshot.settled;
          this.activeAgentRows = snapshot.activeRows;
          this.hostActiveCounts = snapshot.summary.activeByHost;
          this.threadsBadgeCount = snapshot.summary.needsYouCount;
          this.activeTotalCount = snapshot.summary.runningCount + snapshot.summary.needsYouCount;
          // Dismissing one banner must not rebuild the session list or resync the status notification.
          if (publishedRows === snapshot.rows && publishedWorktrees === snapshot.worktreeRows) return;
          publishedRows = snapshot.rows;
          publishedWorktrees = snapshot.worktreeRows;
          this.agentRows = snapshot.rows;
          if (this.interactive() && this.section === 'feed' && !this.topRoute) {
            const seen = new Set<string>();
            for (const row of snapshot.rows) {
              if (seen.has(row.hostId)) continue;
              seen.add(row.hostId);
              this.client!.diagnosticsFor(row.hostId).markRecovery(row.paneKey ?
                RecoveryStage.FreshData : RecoveryStage.OldContentVisible);
            }
          }
          this.workspaceAgents = snapshot.worktreeRows;
          this.syncAgentStatus(snapshot.rows, snapshot.summary);
          this.syncVisibleChat();
        }, (notice: AgentAlert) => this.deliverNotice(notice), this.readChanges);
        this.agentFeed.start(this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed);
        this.client.bindPreload({
          router: this.eventRouter!, feed: this.agentFeed, options: () => this.homeSyncOptions(),
          decodeAvatar: async (png: string): Promise<void> => {
            const thumbnail = avatarPng(png, true);
            if (!thumbnail) return;
            const source = image.createImageSource(thumbnail.bytes.buffer as ArrayBuffer);
            try {
              const pixels = await source.createPixelMap();
              await pixels.release().catch(() => {});
            } finally {
              await source.release().catch(() => {});
            }
          },
          idleAllowed: () => !this.topRoute && !this.sheetOpen && !this.pendingLaunch && !this.openingBotKey &&
            (this.section === 'feed' || this.section === 'bot' || this.section === 'workspace'),
          workspace: (hostId, identity, epoch, truncated) => createWorkspaceWarmupSpec({
            hostId, identity, epoch, repoIds: this.filters.repoIds, cachedTruncated: truncated
          })
        });
        this.syncPreload();
      }
      this.receivePairing();
      this.receiveAgentClick();
      this.tryLaunch();
    }
  }

  // HomeBots already excludes disabled directories and deduplicates valid (host, Bot) rows.
  private publishBotCounts(rows: HomeBotRow[]): void {
    this.homeBots = rows;
    const counts: SharedNeedsYou = {};
    let total = 0;
    for (const row of rows) {
      if (!row.needsYouCount) continue;
      if (!counts[row.hostId]) counts[row.hostId] = {};
      counts[row.hostId][row.bot.id] = row.needsYouCount;
      total += row.needsYouCount;
    }
    if (JSON.stringify(counts) !== JSON.stringify(this.sharedNeedsYou)) this.sharedNeedsYou = counts;
    this.botsBadgeCount = total;
  }

  private routeBotChange(change: BotSyncChange): void {
    if (this.eventRouter) {
      this.eventRouter.onChange(change);
    } else {
      this.botChanged(change);
    }
  }

  private botChanged(change: BotSyncChange): void {
    const id = change.hostId;
    const host = this.client?.getHostSnapshot(id);
    if (!this.isForeground || host?.state !== ConnectionState.Connected || host.connectionEpoch !== change.epoch) return;
    if (change.agentListChanged) this.agentFeed?.refreshHost(id);
    if (change.catalog && this.client &&
      (!this.eventRouter || this.eventRouter.canAutoRefreshHomeBots(id, false))) {
      this.homeBotCatalog?.sync(this.client.listHostSnapshots(), true, false, false, false, id, this.homeSyncOptions());
    }
    if (change.catalog || change.chatBotIds === undefined || change.chatBotIds.length) {
      this.chatRefreshSignal = change;
    }
    const route = this.countRoute;
    if (route instanceof BotRoute && route.hostId === id && route.shown &&
      (change.catalog || !change.chatBotIds || change.chatBotIds.includes(route.bot.id))) route.refreshDirectory?.();
    if (route instanceof BotItemsRoute && route.hostId === id &&
      (!change.itemBotIds || change.itemBotIds.includes(route.bot.id) ||
        change.chatBotIds === undefined || change.chatBotIds.includes(route.bot.id))) {
      this.itemVersion = change.version;
    }
  }

  private syncHomeBots(refresh: boolean = false): void {
    if (!this.client || !this.homeBotCatalog || !this.pageVisible || !this.isForeground || this.locked ||
      !this.privacyAgreed || this.client.delayingRefresh) {
      return;
    }
    this.homeBotCatalog.sync(this.client.listHostSnapshots(), refresh, false, false, false, undefined,
      this.homeSyncOptions());
  }

  private homeSyncOptions(): HomeBotsSyncOptions {
    const selectedBotId = this.countRoute?.bot.id || this.chosenBot || this.botId;
    const selectedHostId = this.countRoute?.hostId || this.hostId;
    if (this.tabInteractive('feed')) return this.feedViewport.options(selectedBotId, selectedHostId);
    if (this.tabInteractive('bot')) return this.botViewport.options(selectedBotId, selectedHostId);
    return { visibleBotIds: [], selectedBotId, selectedHostId };
  }

  private syncPreload(): void {
    this.client?.updatePreloadView({
      foreground: this.isForeground, visible: this.pageVisible && this.preloadVisible,
      unlocked: !this.locked && !this.appLock?.isLocked(),
      privacyAccepted: this.securityReady && this.privacyChecked && this.privacyAgreed &&
        this.security?.privacyAccepted() === true,
      snapshotsEnabled: snapshots.isEnabled(), hostId: this.detailHost || this.hostId
    });
  }

  private notifier(): AgentNotify | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<AgentNotify>('orcaAgentNotify');
  }

  private syncAgentStatus(rows: AgentActivityRow[], summary?: TaskStatusSummary): void {
    const needsYou = rows.filter(row => row.unread && agentNeedsYou(row.status));
    const running = rows.filter(row => agentRunning(row.status));
    const runningCount = summary ? summary.runningCount : running.length;
    this.notifier()?.syncStatus(runningCount, needsYou.length, needsYou[0] ?? running[0]).catch(() => {});
  }

  private deliverNotice(notice: AgentAlert): void {
    if (this.isForeground) {
      return;
    }
    this.notifier()?.post(notice);
  }

  private receiveAgentClick(): void {
    if (!this.client || !this.agentClick) {
      return;
    }
    const hint = this.agentClick;
    this.launch?.cancel();
    this.navigationRequest++;
    this.agentClick = '';
    const target = decodeAgentNotifyTarget(hint);
    if (target) {
      this.openAgentClick(target, this.navigationRequest);
    }
  }

  private async openAgentClick(target: AgentNotifyTarget, request: number): Promise<void> {
    this.resumeNotice?.();
    const deadline = Date.now() + 20000;
    const connected = (): boolean =>
      this.client?.getHostSnapshot(target.hostId)?.state === ConnectionState.Connected;
    if (!connected() || !this.interactive()) {
      // Reuse the host observer so a reconnect opens the target immediately, without polling.
      await new Promise<void>(resolve => {
        const finish = (): void => {
          clearTimeout(timer);
          this.resumeNotice = undefined;
          resolve();
        };
        const timer = setTimeout(finish, deadline - Date.now());
        this.resumeNotice = () => {
          if (request !== this.navigationRequest || (this.interactive() && connected())) finish();
        };
      });
    }
    if (request !== this.navigationRequest || !this.interactive()) return;
    if (connected() && Date.now() < deadline) {
      await this.openAgent(target, undefined, undefined, true);
    } else {
      this.agentProblem = localized($r('app.string.agent_problem_not_connected'));
    }
  }

  private receivePairing(): void {
    if (this.client && this.pairingUri && !this.pairing) {
      this.navigationRequest++;
      this.launch?.cancel();
      this.pairingSeed = this.pairingUri;
      this.pairingUri = '';
      this.sheetOpen = true;
    }
  }

  private syncRoute(): void {
    this.client?.notifyUserInteraction?.();
    const previous = this.topRoute;
    this.topRoute = this.paths.getAllPathName().pop() ?? '';
    if (this.topRoute) this.usageFromActivity = false;
    // Native gestures can pop a preview without calling popPage().
    if (previous === 'launch-preview' && this.topRoute !== previous && this.pendingLaunch) {
      this.navigationRequest++;
      this.launch?.cancel();
      return;
    }
    if (previous === 'settings' && this.topRoute !== 'settings') {
      this.diagnosticsOpen = false;
      this.diagnosticHost = '';
    }
    const session = this.topRoute === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    const bot = isBotChatRoute(this.topRoute) ?
      this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute : undefined;
    const items = this.topRoute === 'bot-items' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as BotItemsRoute : undefined;
    const opening = this.topRoute === 'opening-session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as OpeningSession : undefined;
    const group = this.topRoute === 'bot-groups' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as HostToolsRoute : undefined;
    this.hasActiveGroupRoom = !!group?.roomActive;
    this.hasOpeningPreview = !!opening?.preview;
    this.detailHost = session?.hostId ?? bot?.hostId ?? items?.hostId ?? opening?.hostId ?? '';
    this.client?.setForegroundTarget?.(this.detailHost || this.pendingLaunch?.place.hostId || '');
    this.selectedTree = session?.tree.id ?? '';
    this.selectedBotChat = bot?.chat.id ?? '';
    if (this.countRoute && this.countRoute instanceof BotRoute && this.countRoute !== bot) this.countRoute.refreshTabs?.(false);
    if (this.sessionRoute && this.sessionRoute !== session) this.sessionRoute.refreshTabs?.(false);
    this.sessionRoute = session;
    const detail = session ?? bot ?? items;
    if (detail && !detail.identity && this.client) detail.identity = pairingScope(this.client.getHostSnapshot(detail.hostId)?.profile);
    this.countRoute = bot ?? items;
    if (this.preloadVisible) this.syncPreload();
    this.syncVisibleChat();
    if (previous === 'bot-items' && bot) {
      this.itemCounts.refresh(bot.hostId);
    }
    this.reportChrome();
    if (this.launch?.decided) {
      this.rememberPlace();
    }
  }

  private foregroundChanged(): void {
    if (this.pendingLaunch) this.checkLaunch();
    this.sessionRoute?.refreshTabs?.(this.isForeground);
    this.syncPolling();
    this.syncVisibleChat();
    this.syncItemCounts();
    if (this.countRoute instanceof BotRoute && this.countRoute.shown) {
      this.countRoute.refreshTabs?.(this.isForeground && this.pageVisible);
    }
    if (this.launch) {
      if (this.isForeground) {
        this.tryLaunch();
      } else if (!this.pendingLaunch && !this.resumeNotice) {
        this.navigationRequest++;
        this.launch.cancel();
      }
    }
  }

  private chatVisibility(route: SessionRoute | BotRoute, id: string, visible: boolean): void {
    if (visible || route.visibleSessionId === id) {
      route.visibleSessionId = visible ? id : '';
      this.syncVisibleChat();
    }
  }

  private viewChanged(route: SessionRoute | BotRoute, view?: ViewedPane): void {
    route.view = view;
    const id = view && !view.terminal && view.visible && !view.covered ? view.sessionId : '';
    this.chatVisibility(route, id || route.visibleSessionId, !!id);
  }

  private detailActive(route: SessionRoute | BotRoute): boolean {
    if (!route.shown || !this.isForeground || !this.pageVisible || this.locked || this.appLock?.isLocked() ||
      !this.privacyAgreed || this.paths.getParamByIndex(this.paths.size() - 1) !== route) return false;
    const host = this.client?.getHostSnapshot(route.hostId);
    return !!route.identity && host?.fault?.action !== 'pair' && pairingScope(host?.profile) === route.identity;
  }

  private destinationVisibility(param: Object, shown: boolean): void {
    if (param instanceof BotItemsRoute || param instanceof BotCatalogRoute) {
      if (shown || this.visibleBotPage === param.pageId) this.visibleBotPage = shown ? param.pageId : 0;
    }
    if (param instanceof SessionRoute || param instanceof BotRoute) {
      param.shown = shown;
      if (!shown) param.refreshTabs?.(false);
      this.syncVisibleChat();
    }
  }

  private destinationFocus(param: Object, focused: boolean): void {
    // Focus leaves the destination for modal sheets owned by nested components, including ChatPane.
    if (param instanceof SessionRoute || param instanceof BotRoute) {
      param.obscured = !focused;
      this.syncVisibleChat();
    }
  }

  private activateRestored(param: Object): void {
    if ((param instanceof SessionRoute || param instanceof BotRoute) && param.restored &&
      this.paths.getParamByIndex(this.paths.size() - 1) === param && this.interactive()) {
      param.restored = false;
      this.syncVisibleChat();
    }
  }

  private syncVisibleChat(): void {
    this.resumeNotice?.();
    if (this.topRoute === 'opening-session') this.resumeOpening();
    const name = this.paths.getAllPathName().pop() ?? '';
    const bot = isBotChatRoute(name);
    const route = bot || name === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute | BotRoute : undefined;
    if (this.canShowFeedback() && route?.visibleSessionId &&
      (!route.view || (route.shown && !route.obscured && !route.restored && route.view.atTail))) {
      this.agentFeed?.setVisibleChat({ hostId: route.hostId, sessionId: route.visibleSessionId,
        conversationId: bot ? (route as BotRoute).chat.id : undefined });
    } else {
      this.agentFeed?.setVisibleChat();
    }
    if (this.viewed) {
      this.syncRead(route);
    }
  }

  private syncRead(route?: SessionRoute | BotRoute): void {
    const view = route?.view;
    const host = route && this.client?.getHostSnapshot(route.hostId);
    const rows = view && this.agentFeed?.confirmedRows(view.hostId, view.epoch);
    if (!route || !view || route.hostId !== view.hostId || !rows || host?.state !== ConnectionState.Connected ||
      (route instanceof BotRoute ? route.verifyHome || route.chat.liveSessionId !== view.sessionId ||
        route.bot.id !== view.bot?.id : route.tree.id !== view.worktreeId || !!view.bot)) {
      this.viewed.leave();
      return;
    }
    const hint = route.target;
    const target: ViewedTarget | undefined = hint && route.targetEpoch === view.epoch && route.targetTime ?
      { hostId: hint.hostId, paneKey: hint.paneKey, worktreeId: hint.worktreeId, through: route.targetTime } : undefined;
    const exposed = route.shown && !route.restored && !route.obscured && this.interactive();
    this.viewed.sync(view, host.connectionEpoch, exposed, rows, target, {
      check: () => {
        this.agentFeed?.refreshHost(view.hostId);
        view.refreshBot?.();
      },
      read: (row: ViewedTarget) => {
        if (row.paneKey === route.target?.paneKey) {
          route.targetTime = undefined;
        }
        return route instanceof BotRoute ? this.botAgentOpened(route, row, row.through) :
          this.markRead(row, row.through, true);
      },
      seen: async (ids: string[]): Promise<boolean> => {
        const rpc = this.client!.rpcFor(view.hostId);
        const ok = await rpc.markBotChatsSeen(ids);
        const current = this.client?.getHostSnapshot(view.hostId);
        if (ok && current?.state === ConnectionState.Connected && current.connectionEpoch === view.epoch &&
          this.client!.rpcFor(view.hostId) === rpc) {
          this.agentFeed?.refreshAfterRead(view.hostId, view.epoch, view.worktreeId, view.bot?.id);
        }
        return ok;
      },
      failed: () => { this.agentProblem = localized($r('app.string.read_state_unconfirmed')); }
    });
  }

  private canShowFeedback(): boolean {
    return this.pageVisible && this.isForeground && this.privacyAgreed && !this.locked && !this.sheetOpen &&
      !this.diagnosticsOpen && !this.moreOpen && !this.sessionFilterOpen && !this.workspaceStartOpen;
  }

  private syncPolling(): void {
    if (this.preloadVisible) this.syncPreload();
    const visible = this.isForeground && this.pageVisible && this.privacyAgreed && !this.locked;
    if (!visible) this.usageFromActivity = false;
    const active = visible && !this.client?.delayingRefresh;
    this.eventRouter?.setVisible(active);
    if (active) {
      this.agentFeed?.resumePolling();
    } else {
      this.agentFeed?.pausePolling();
    }
  }

  private syncItemCounts(): void {
    if (!this.client) return;
    this.itemCounts.syncHosts(this.client.listHostSnapshots(), this.client,
      this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed && !this.client.delayingRefresh);
  }

  private updateDetailCount(route: BotRoute | BotItemsRoute, epoch: number, asks: number, items: number = -1): void {
    const host = this.client?.getHostSnapshot(route.hostId);
    if (this.countRoute !== route || !route.identity || host?.state !== ConnectionState.Connected ||
      host.fault?.action === 'pair' || host.connectionEpoch !== epoch || pairingScope(host.profile) !== route.identity) return;
    const sharedItems = this.sharedNeedsYou[route.hostId]?.[route.bot.id] ?? 0;
    const prior = this.detailCount;
    if (items < 0 && prior?.hostId === route.hostId && prior.botId === route.bot.id &&
      prior.epoch === epoch && prior.identity === route.identity && prior.sharedItems === sharedItems) items = prior.items;
    this.detailCount = { hostId: route.hostId, botId: route.bot.id, epoch, identity: route.identity,
      sharedItems, items, asks };
  }

  private needsYouCount(route: BotRoute | BotItemsRoute): number {
    const shared = this.sharedNeedsYou[route.hostId]?.[route.bot.id] ?? 0;
    const local = this.detailCount;
    if (!local || local.hostId !== route.hostId || local.botId !== route.bot.id || local.identity !== route.identity) return shared;
    const host = this.client?.getHostSnapshot(route.hostId);
    if (host?.state !== ConnectionState.Connected || local.epoch !== host.connectionEpoch ||
      host.fault?.action === 'pair' || pairingScope(host.profile) !== local.identity) return shared;
    return (local.items < 0 || local.sharedItems !== shared ? shared : local.items) + local.asks;
  }

  private pageReturned(): void {
    this.syncRoute();
    if (this.sessionRoute?.shown) this.sessionRoute.refreshTabs?.(true);
    if (this.countRoute instanceof BotRoute && this.countRoute.shown) this.countRoute.refreshTabs?.(true);
    this.shown++;
    this.agentFeed?.refresh();
    this.syncHomeBots(false);
    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.syncBars();
  }

  private replaceBotChat(route: BotRoute, sessionId: string): void {
    const current = this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute | undefined;
    if (!isBotChatRoute(this.topRoute) || current !== route) {
      return;
    }
    const chat: BotConversation = {
      id: route.stableChatId || route.chat.id, liveSessionId: sessionId, title: route.chat.title, home: route.chat.home,
      agent: route.chat.agent, worktreeId: route.chat.worktreeId
    };
    this.paths.replacePath({ name: this.topRoute, param: new BotRoute(route.hostId, chat, route.bot) }, false);
    this.syncRoute();
  }

  private switchBotChat(routeName: string, route: BotRoute, chat: BotConversation): void {
    const current = this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute | undefined;
    if (!isBotChatRoute(this.topRoute) || current !== route) {
      return;
    }
    this.navigationRequest++;
    this.paths.replacePath({ name: routeName, param: new BotRoute(route.hostId, chat, route.bot, false, route) }, false);
    this.syncRoute();
  }

  private openBotItems(hostId: string, bot: DesktopBot, itemNumber: number = 0, itemEventId: string = '',
    initialTab: string = 'items', uid?: string, ownerBotId?: string, questionId?: string): void {
    if (ownerBotId && ownerBotId !== bot.id) {
      this.openOwnedItem(hostId, itemNumber, itemEventId, uid, ownerBotId, questionId);
      return;
    }
    this.navigationRequest++;
    if (this.paths.size() >= 2) {
      const prevName = this.paths.getAllPathName()[this.paths.size() - 2];
      const prevParam = prevName === 'bot-items' ?
        this.paths.getParamByIndex(this.paths.size() - 2) as BotItemsRoute : undefined;
      if (prevParam && prevParam.hostId === hostId && prevParam.bot.id === bot.id) {
        if (!uid && !questionId && (!itemNumber || prevParam.itemNumber === itemNumber)) {
          this.paths.pop();
          this.syncRoute();
          return;
        }
        this.paths.pop(false);
      }
    }
    const route = new BotItemsRoute(hostId, bot, itemNumber, itemEventId, initialTab, uid, ownerBotId, questionId);
    const source = isBotChatRoute(this.paths.getAllPathName().pop() ?? '') ?
      this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute : undefined;
    if (source?.hostId === hostId && source.bot.id === bot.id && !source.chat.closed &&
      source.view && source.view.sessionId === source.chat.liveSessionId) {
      route.originSessionId = source.view.sessionId;
      route.originEpoch = source.view.epoch;
    }
    this.paths.pushPathByName('bot-items', route);
    this.syncRoute();
  }

  private async openOwnedItem(hostId: string, itemNumber?: number, itemEventId?: string,
    uid?: string, ownerBotId?: string, questionId?: string): Promise<void> {
    if (!ownerBotId || (!uid && (itemNumber ?? 0) <= 0)) {
      return;
    }
    const request = ++this.navigationRequest;
    const source = this.paths.getParamByIndex(this.paths.size() - 1) as Object;
    const host = this.client!.getHostSnapshot(hostId);
    if (host?.state !== ConnectionState.Connected) {
      return;
    }
    const current = (): boolean => {
      const next = this.client!.getHostSnapshot(hostId);
      return request === this.navigationRequest && next?.state === ConnectionState.Connected &&
        host.connectionEpoch === next.connectionEpoch && this.paths.size() > 0 &&
        this.paths.getParamByIndex(this.paths.size() - 1) === source;
    };
    try {
      const listing = await this.client!.rpcFor(hostId).listBots();
      if (!current()) {
        return;
      }
      const owner = listing.bots.find(bot => bot.id === ownerBotId);
      if (owner && listing.botsEnabled !== false) {
        this.openBotItems(hostId, owner, itemNumber, itemEventId, 'items', uid, ownerBotId, questionId);
      } else {
        this.agentProblem = localized($r('app.string.bot_item_moved'));
      }
    } catch {
      if (current()) {
        this.agentProblem = localized($r('app.string.bot_item_open_failed'));
      }
    }
  }

  private createAutomationFromItems(items: BotItemsRoute): void {
    const top = this.paths.size() - 1;
    if (top < 1 || this.paths.getParamByIndex(top) !== items || !items.originSessionId ||
      !isBotChatRoute(this.paths.getAllPathName()[top - 1])) return;
    const source = this.paths.getParamByIndex(top - 1) as BotRoute;
    const host = this.client!.getHostSnapshot(items.hostId);
    if (source.hostId !== items.hostId || source.bot.id !== items.bot.id || source.chat.closed ||
      source.chat.liveSessionId !== items.originSessionId || host?.state !== ConnectionState.Connected ||
      host.connectionEpoch !== items.originEpoch) return;
    const draft = this.drafts.chat(items.hostId, items.originSessionId, source.identity);
    if (!draft.text.length && !draft.attachments.length && !draft.fileReferences.length && !draft.pendingSend &&
      !draft.pendingCommand && !draft.busy && !draft.sending && !draft.submitting && !draft.unconfirmedRewindEpoch) {
      draft.replaceText(localized($r('app.string.bot_automation_prompt')));
    }
    this.popPage();
  }

  private openBotItemChat(itemsRoute: BotItemsRoute, chat: BotConversation): void {
    const host = this.client?.getHostSnapshot(itemsRoute.hostId);
    if (!this.interactive() || this.paths.getParamByIndex(this.paths.size() - 1) !== itemsRoute ||
      !itemsRoute.identity || host?.state !== ConnectionState.Connected || host.fault?.action === 'pair' ||
      pairingScope(host.profile) !== itemsRoute.identity || !verifiedBotChat(itemsRoute.bot, chat, [chat])) return;
    this.navigationRequest++;
    const next = new BotRoute(itemsRoute.hostId, chat, itemsRoute.bot);
    next.identity = itemsRoute.identity;
    if (this.paths.size() >= 2) {
      const prevName = this.paths.getAllPathName()[this.paths.size() - 2];
      const prevParam = isBotChatRoute(prevName) ?
        this.paths.getParamByIndex(this.paths.size() - 2) as BotRoute : undefined;
      if (prevParam && prevParam.hostId === itemsRoute.hostId && prevParam.bot.id === itemsRoute.bot.id &&
        (prevParam.stableChatId || prevParam.chat.id) === chat.id) {
        if (prevParam.identity === next.identity && !prevParam.chat.closed &&
          prevParam.chat.liveSessionId === chat.liveSessionId &&
          verifiedBotChat(prevParam.bot, prevParam.chat, [chat])) {
          this.paths.pop();
        } else {
          // Drop the obsolete destination without exposing it, even for one transition frame.
          this.paths.removeByIndexes([this.paths.size() - 2]);
          this.paths.replacePath({ name: prevName, param: next }, false);
        }
        this.syncRoute();
        return;
      }
    }
    this.paths.pushPathByName('bot-chat', next);
    this.syncRoute();
  }

  private resumeAgentFeed(): void {
    this.syncPolling();
    if (this.client?.delayingRefresh || !this.isForeground || !this.pageVisible || this.locked) return;
    this.syncHomeBots(true);
    this.syncAgentStatus(this.agentRows);
  }

  private selectHost(host: HostProfile): void {
    this.navigationRequest++;
    this.launch?.cancel();
    if (host.hostId !== this.hostId) {
      this.hostId = host.hostId;
      this.filters = new WorkspaceFilters();
      this.botId = '';
      this.chosenBot = '';
    }
    this.client!.selectHost(host.hostId);
    if (this.preloadVisible) this.syncPreload();
    this.rememberPlace();
    const state = this.client!.getHostSnapshot(host.hostId)?.state;
    if (state === ConnectionState.Idle || state === ConnectionState.Failed) {
      this.client!.connect(host.hostId).catch(() => {});
    }
  }

  private openHost(host: HostProfile): void {
    this.navigationRequest++;
    this.selectHost(host);
    if (!this.compact()) {
      this.section = 'workspace';
      this.paths.clear(false);
    }
    this.paths.pushPath({ name: 'workspace' }, this.compact());
    this.syncRoute();
  }

  private pairedHost(host: HostProfile): void {
    if (!this.client?.isConnected(host)) return;
    this.sheetOpen = false;
    try {
      this.getUIContext().getPromptAction().showToast({
        message: localizedArgs($r('app.string.pairing_connected_toast'), host.name)
      });
    } catch {
      // Toast display is best-effort when the page is tearing down.
    }
    this.openHost(host);
  }

  private pairingLargePreferred(): boolean {
    if (this.metrics.keyboardVisible) {
      return true;
    }
    if (this.metrics.height > 0 && this.metrics.height < 480) {
      return true;
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const scale = context.config.fontSizeScale;
      return typeof scale === 'number' && scale >= 1.3;
    } catch {
      return false;
    }
  }

  private pairingBottom(): boolean {
    return this.compact();
  }

  private pairingDetents(): [(SheetSize | Length), (SheetSize | Length)?] {
    return this.pairingLargePreferred() ? [SheetSize.LARGE, SheetSize.MEDIUM] :
      [SheetSize.MEDIUM, SheetSize.LARGE];
  }

  private pairingSheetDetents(): [(SheetSize | Length), (SheetSize | Length)?] | undefined {
    return this.pairingBottom() ? this.pairingDetents() : undefined;
  }

  private pairingPreferType(): SheetType {
    return this.pairingBottom() ? SheetType.BOTTOM : SheetType.CENTER;
  }

  private pairingSheetHeight(): number {
    const screen = this.metrics.height > 0 ? this.metrics.height : 640;
    return Math.max(320, Math.min(560, screen - 64));
  }

  private pairingSheetSize(): SheetSize | Length {
    return this.pairingBottom() ? SheetSize.LARGE : this.pairingSheetHeight();
  }

  private pairingSheetWidth(): number {
    const available = this.metrics.width > 0 ? this.metrics.width : 360;
    return Math.min(Math.max(0, available - 32), 480);
  }

  private pairingSheetWidthOption(): Dimension | undefined {
    return this.pairingBottom() ? undefined : this.pairingSheetWidth();
  }

  private startWorkspace(hostId: string = ''): void {
    if (this.workspaceStartOpen) return;
    this.launch?.cancel();
    this.navigationRequest++;
    this.workspaceTarget = '';
    this.workspaceStartError = '';
    this.workspaceRepos = [];
    this.workspaceStartOpen = true;
    const target = hostId || (this.onlineProfiles.length === 1 ? this.onlineProfiles[0].hostId : '');
    if (target) this.chooseWorkspaceHost(target);
  }

  private async chooseWorkspaceHost(hostId: string): Promise<void> {
    if (!this.workspaceStartOpen || !hostId) return;
    const host = this.client!.getHostSnapshot(hostId);
    this.workspaceTarget = hostId;
    this.workspaceStartError = '';
    const request = ++this.workspaceRequest;
    if (host?.state !== ConnectionState.Connected) {
      this.workspaceStartError = localized($r('app.string.agent_problem_target_not_connected'));
      return;
    }
    this.workspaceDraft = this.workspaceDrafts.get(hostId) ?? new WorkspaceCreateDraft();
    this.workspaceDrafts.set(hostId, this.workspaceDraft);
    try {
      const listing = await this.client!.rpcFor(hostId).readRepos(true);
      if (!this.workspaceStartOpen || request !== this.workspaceRequest) return;
      const current = this.client!.getHostSnapshot(hostId);
      if (current?.connectionEpoch !== host.connectionEpoch || current.state !== ConnectionState.Connected) {
        this.workspaceStartError = localized($r('app.string.agent_problem_target_changed'));
        return;
      }
      this.workspaceRepos = listing.repos.filter(creatableRepo);
      if (!this.workspaceRepos.length) this.workspaceStartError = localized($r('app.string.workspace_no_repo'));
    } catch {
      if (this.workspaceStartOpen && request === this.workspaceRequest) {
        this.workspaceStartError = localized($r('app.string.ws_read_repo_failed'));
      }
    }
  }

  @Builder
  private workspaceStartSheet() {
    if (this.workspaceStartError) {
      Notice({ title: this.workspaceStartError, action: localized($r('app.string.action_retry')),
        onAction: () => this.chooseWorkspaceHost(this.workspaceTarget) })
    } else if (!this.workspaceTarget) {
      Scroll() {
        Column({ space: 8 }) {
          Text(this.onlineProfiles.length ? $r('app.string.bot_create_computer') : $r('app.string.state_waiting_computer'))
            .fontSize(15).fontColor($r('app.color.orca_secondary'))
          ForEach(this.onlineProfiles, (host: HostProfile) => {
            Button(this.onlineProfiles.filter(row => row.name === host.name).length > 1 ?
              host.name + ' · ' + host.hostId.slice(-6) : host.name, { type: ButtonType.Normal })
              .width('100%').height(48).borderRadius(RADIUS.control)
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
              .focusBox(actionFocus()).onClick(() => this.chooseWorkspaceHost(host.hostId))
          }, (host: HostProfile) => JSON.stringify([host.hostId, host.name]))
        }.width('100%').padding(SCREEN_INSET)
      }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
    } else if (!this.workspaceRepos.length) {
      Notice({ title: localized($r('app.string.ws_loading')) })
    } else {
      WorkspaceCreateSheet({ service: this.client, hostId: this.workspaceTarget, repos: this.workspaceRepos,
        draft: this.workspaceDraft,
        onCreated: (tree: Worktree, intent: WorkspaceIntent, sessionId: string, agent: string) => {
          if (!this.workspaceStartOpen) return;
          this.workspaceStartOpen = false;
          this.agentFeed?.refreshHost(this.workspaceTarget);
          this.openTree(tree, intent, sessionId, agent, this.workspaceTarget);
        } })
    }
  }

  private sessionWorkspaces(route: SessionRoute, epoch: number): DrawerWorkspace[] {
    if (!this.interactive() || !this.detailActive(route) || route.obscured) return [];
    const host = this.client!.getHostSnapshot(route.hostId);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== epoch) return [];
    const rpc = this.client!.rpcFor(route.hostId);
    const rows = this.agentFeed?.cachedWorkspaceRows(route.hostId, epoch, route.identity) ?? [];
    return drawerWorkspaces(this.client!.catalog, route.hostId, route.identity, epoch, route.tree.id, rows,
      (tree: Worktree) => rpc.visibility.visible(epoch, tree));
  }

  private switchWorkspace(route: SessionRoute, epoch: number, choice: DrawerWorkspace): boolean {
    if (!route.dismissTabs) return false;
    const target = this.sessionWorkspaces(route, epoch).find(item => item.tree.id === choice.tree.id &&
      item.tree.repoId === choice.tree.repoId && item.pending?.paneKey === choice.pending?.paneKey);
    if (!target) return false;
    // Navigate while covered. syncRoute releases the previous drawer once its pane is inactive.
    if (target.pending) {
      this.openAgent(target.pending, target.tree, target.pending.time);
    } else {
      this.openTree(target.tree, 'workspace-only', '', '', route.hostId);
    }
    return true;
  }

  private openTree(tree: Worktree, intent: WorkspaceIntent = 'workspace-only', createdSessionId: string = '',
    createdAgent: string = '', hostId: string = this.hostId): void {
    const launchOnOpen = intent === 'open-existing-agent';
    const current = this.paths.getAllPathName().pop() === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    if (!launchOnOpen && current?.hostId === hostId && current.tree.id === tree.id &&
      current.createdSessionId === createdSessionId) {
      return;
    }
    const route = new SessionRoute(hostId, tree);
    route.launchOnOpen = launchOnOpen;
    if (intent === 'created-session') {
      route.createdSessionId = createdSessionId;
      route.createdAgent = createdAgent;
    }
    this.openDetail('session', route);
  }

  private async startFeedChat(row: HomeBotRow, epoch: number): Promise<void> {
    if (this.openingBotKey || row.bot.paused || this.section !== 'feed') return;
    this.launch?.cancel();
    const request = ++this.navigationRequest;
    const current = (): boolean => {
      const host = this.client!.getHostSnapshot(row.hostId);
      return this.navigationRequest === request && this.section === 'feed' &&
        host?.state === ConnectionState.Connected && host.connectionEpoch === epoch;
    };
    if (!current()) return;
    this.openingBotKey = row.key;
    this.openingBotRequest = request;
    this.agentProblem = '';
    try {
      const opened = await this.client!.rpcFor(row.hostId).startBotConversation(row.bot.id);
      if (!current()) return;
      if (!opened?.sessionId) throw new Error('Missing Bot session');
      this.showHomeBot(row, { id: opened.sessionId, liveSessionId: opened.sessionId,
        title: localized($r('app.string.bot_new_chat')), home: false, agent: opened.agent || row.bot.agent || '',
        worktreeId: row.bot.folderWorkspaceId });
    } catch {
      if (current()) this.agentProblem = localized($r('app.string.bot_open_failed'));
    } finally {
      if (this.openingBotRequest === request) this.openingBotKey = '';
    }
  }

  private refreshGroups(hostId: string, _groupId: string): void {
    if (!this.client?.getHostSnapshot(hostId)) return;
    this.shown++;
    this.syncHomeBots(true);
  }

  private openHomeGroup(hostId: string, groupId: string): void {
    this.openDetail('bot-groups', new HostToolsRoute(hostId, '', '', groupId));
  }

  private openHomeBot(row: HomeBotRow): void {
    this.client?.notifyUserInteraction?.();
    if (!this.interactive()) return;
    const host = this.client!.getHostSnapshot(row.hostId);
    if (!host || host.fault?.action === 'pair') return;
    const client = this.client!;
    const id = row.hostId;
    const bot = row.bot.id;
    const identity = pairingScope(host.profile);
    if (!identity || (row.pairing && row.pairing !== identity)) return;
    this.launch?.cancel();
    let request = (this.navigationRequest ?? 0) + 1;
    this.navigationRequest = request;
    const epoch = host.connectionEpoch;
    const cache = client.chatTails;
    this.agentProblem = '';
    const sameTarget = (): boolean => {
      const now = client.getHostSnapshot(id);
      return request === this.navigationRequest && this.client === client && row.hostId === id && row.bot.id === bot &&
        now?.connectionEpoch === epoch && now?.fault?.action !== 'pair' && pairingScope(now?.profile) === identity;
    };
    beginBotHome(cache, id, row.bot, identity, sameTarget, (chat, verify, preview) => {
      if (!this.interactive() || !sameTarget()) return;
      this.showHomeBot(row, chat, verify, preview);
      // openDetail advances the request. Only this navigation may consume the late preview.
      request = this.navigationRequest;
    });
  }

  private showHomeBot(row: HomeBotRow, chat?: BotConversation, verifyHome: boolean = false,
    preview?: Promise<BotConversation | undefined>): void {
    const name = chat ? 'home-bot-chat' : 'home-bot-catalog';
    const param = chat ? new BotRoute(row.hostId, chat, row.bot, verifyHome) : new BotCatalogRoute(row.hostId, row.bot.id);
    if (param instanceof BotRoute) param.homePreview = preview;
    if (param instanceof BotRoute && param.chat.id === param.chat.liveSessionId) {
      param.stableChatId = '';
    }
    this.openDetail(name, param);
  }

  private async openAgent(target: AgentTarget, tree?: Worktree, time?: number, fromNotice: boolean = false): Promise<void> {
    this.client?.notifyUserInteraction?.();
    if (!this.interactive()) return;
    const notice = fromNotice ? target as AgentNotifyTarget : undefined;
    if (notice?.key) {
      this.agentFeed?.dismiss(notice.key);
      this.notifier()?.cancel(notice);
    }
    const host = this.client!.getHostSnapshot(target.hostId);
    if (!host || host.fault?.action === 'pair' || host.state === ConnectionState.Failed) {
      this.agentProblem = localized($r('app.string.agent_problem_target_not_connected'));
      return;
    }
    if (target.previewPairing && target.previewPairing !== pairingScope(host.profile)) return;
    const workspace = tree ?? this.agentFeed?.confirmedRows(target.hostId, host.connectionEpoch)?.find(row =>
      row.worktreeId === target.worktreeId && row.paneKey === target.paneKey)?.tree;
    const cutoff = fromNotice || (target as AgentActivityRow).paneUnread ? time : undefined;
    this.agentProblem = '';
    // A known worktree needs no Bot discovery or additional worktree.show before navigation.
    if (target.paneKey && workspace?.id === target.worktreeId && !workspace.isArchived && !/^(id:)?folder:/.test(target.worktreeId)) {
      if (host.state === ConnectionState.Connected) this.selectHost(host.profile);
      const route = new SessionRoute(target.hostId, workspace);
      route.target = target;
      route.targetEpoch = host.connectionEpoch;
      route.targetTime = cutoff;
      route.fromNotice = fromNotice;
      this.openDetail('session', route, fromNotice);
      return;
    }
    const top = this.paths.size() ? this.paths.getParamByIndex(this.paths.size() - 1) as Object | undefined : undefined;
    if (top instanceof OpeningSession && top.hostId === target.hostId &&
      top.target.worktreeId === target.worktreeId && top.target.paneKey === target.paneKey) return;
    const identity = pairingScope(host.profile);
    if (!identity) return;
    const sessionId = target.paneKey ? sessionIdForPane(target.paneKey) : '';
    const preview = sessionId ? this.client!.chatTails.localPreview(target.hostId, identity, sessionId) : undefined;
    if (host.state === ConnectionState.Connected) this.selectHost(host.profile);
    const opening = new OpeningSession(target, identity, fromNotice, workspace, cutoff,
      preview && (preview.location?.worktreeId === target.worktreeId || (!target.previewPairing && !preview.location)) ? preview : undefined);
    this.openingDraft = opening.preview ?
      this.drafts.preview(opening.hostId, opening.preview.sessionId, opening.identity) : new ChatDraft();
    this.openingProblem = '';
    this.openDetail('opening-session', opening, fromNotice);
    opening.entering = false;
    await this.resolveAgent(opening);
  }

  private resumeOpening(): void {
    if (this.topRoute !== 'opening-session') return;
    const opening = this.paths.getParamByIndex(this.paths.size() - 1) as OpeningSession;
    if (!(opening instanceof OpeningSession) || opening.entering) return;
    const host = this.client?.getHostSnapshot(opening.hostId);
    if (!host || host.fault?.action === 'pair' || host.state === ConnectionState.Failed ||
      pairingScope(host.profile) !== opening.identity || (opening.preview &&
        this.client?.chatTails.localPreview(opening.hostId, opening.identity, opening.preview.sessionId) !== opening.preview)) {
      this.popPage();
      return;
    }
    if (!this.interactive() || host.state !== ConnectionState.Connected) {
      opening.generation++;
      opening.epoch = -1;
      this.openingProblem = localized($r('app.string.agent_problem_target_not_connected'));
    } else if (opening.epoch !== host.connectionEpoch) {
      this.resolveAgent(opening);
    }
  }

  private async resolveAgent(opening: OpeningSession): Promise<void> {
    const client = this.client!;
    const target = opening.target;
    // Legacy activity summaries have no trustworthy target. Only a new explicit selection can resolve them.
    if (!target.paneKey) {
      this.openingProblem = localized($r('app.string.session_target_unavailable'));
      return;
    }
    const generation = ++opening.generation;
    const request = this.navigationRequest;
    const selected = (): boolean => generation === opening.generation && request === this.navigationRequest &&
      this.paths.getParamByIndex(this.paths.size() - 1) === opening && this.interactive();
    if (!selected()) return;
    const host = client.getHostSnapshot(target.hostId);
    if (host?.state !== ConnectionState.Connected || pairingScope(host.profile) !== opening.identity) {
      this.openingProblem = localized($r('app.string.agent_problem_target_not_connected'));
      return;
    }
    opening.epoch = host.connectionEpoch;
    this.openingProblem = '';
    try {
      const rpc = client.rpcFor(target.hostId);
      const current = (): boolean => {
        const next = client.getHostSnapshot(target.hostId);
        return selected() && next?.state === ConnectionState.Connected && pairingScope(next.profile) === opening.identity &&
          next.connectionEpoch === host.connectionEpoch && client.rpcFor(target.hostId) === rpc;
      };
      const match = await findBotConversation(rpc, host.profile.hostId, target, current).catch(() => undefined);
      if (!current()) return;
      const workspace = match ? undefined : opening.tree ?? await rpc.readWorktree(target.worktreeId);
      if (!current()) return;
      let route: SessionRoute | BotRoute;
      if (match) {
        route = new BotRoute(target.hostId, match.chat, match.bot);
      } else if (workspace && workspace.id === target.worktreeId && !workspace.isArchived) {
        const session = new SessionRoute(target.hostId, workspace);
        session.fromNotice = opening.fromNotice;
        route = session;
      } else {
        this.openingProblem = localized($r('app.string.agent_problem_open_workspace_failed'));
        return;
      }
      route.target = target;
      route.targetEpoch = host.connectionEpoch;
      route.targetTime = opening.time;
      if (opening.preview && this.openingDraft.holdPreview()) {
        this.openingProblem = localized($r('app.string.draft_finish_preview'));
        return;
      }
      if (opening.preview && this.openingDraft.text &&
        (!match || (match.chat.liveSessionId ?? match.chat.id) === opening.preview.sessionId)) {
        this.drafts.transferPreview(target.hostId, opening.preview.sessionId, opening.identity, this.openingDraft);
      }
      this.paths.replacePath({ name: match ? 'bot-chat' : 'session', param: route }, false);
      this.syncRoute();
    } catch {
      if (selected()) this.openingProblem = localized($r('app.string.agent_problem_open_workspace_failed'));
    } finally {
      if (selected() && !this.openingProblem) this.openingProblem = localized($r('app.string.agent_problem_target_changed'));
    }
  }

  // Called by ViewedActivity only after the current pane and its displayed cutoff have met.
  private async botAgentOpened(route: BotRoute, target: AgentTarget | undefined = route.target,
    time: number = route.targetTime ?? 0): Promise<boolean> {
    if (!target || this.countRoute !== route || time <= 0) {
      return false;
    }
    return this.markRead(target, time, true, route.bot.id);
  }

  private async markRead(target: AgentTarget, time: number, automatic: boolean = false, botId?: string): Promise<boolean> {
    try {
      await this.agentFeed!.markRead(target, time, botId);
      return true;
    } catch {
      if (!automatic) {
        this.agentProblem = localized($r('app.string.read_state_unconfirmed'));
      }
      return false;
    }
  }

  private openDetail(name: string, param?: Object, fromNotice: boolean = false): void {
    this.client?.notifyUserInteraction?.();
    if (name === 'bot-groups' && param instanceof HostToolsRoute && param.entryMode === 'create' &&
      (this.paths.getParamByName(name) as Object[]).some(route => route instanceof HostToolsRoute && route.entryMode === 'create')) {
      return;
    }
    this.launch?.cancel();
    this.navigationRequest++;
    const top = this.paths.getAllPathName().pop() ?? '';
    if (name === 'settings' && top === name) {
      return;
    }
    if (top === 'session' && name === top && param instanceof SessionRoute && !param.launchOnOpen && !param.createdSessionId) {
      const prior = this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute;
      const target = param.target?.paneKey;
      if (prior.hostId === param.hostId && prior.tree.id === param.tree.id &&
        (!target || (prior.publishedSessionId ? sessionIdForPane(target) === prior.publishedSessionId :
          target === prior.target?.paneKey))) {
        this.activateRestored(prior);
        return;
      }
    }
    if ((name === 'bot-chat' || name === 'home-bot-chat') && isBotChatRoute(top) && param instanceof BotRoute) {
      const prior = this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute;
      if (prior.hostId === param.hostId && prior.bot.id === param.bot.id && prior.chat.id === param.chat.id &&
        prior.chat.liveSessionId === param.chat.liveSessionId) {
        this.activateRestored(prior);
        return;
      }
    }
    const current = fromNotice && top === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    // The side list remains interactive on wide screens. Cancel must restore the detail it covered.
    const preserveOrigin = name === 'bot-groups' && param instanceof HostToolsRoute &&
      (param.entryMode === 'create' || (param.entryMode === 'room' && top !== 'bot-groups'));
    if (top === 'opening-session') {
      this.paths.replacePath({ name, param }, false);
    } else if (preserveOrigin) {
      this.paths.pushPath({ name, param }, this.compact());
    } else if (replaceTopDetail(this.compact(), top, fromNotice, current?.fromNotice === true)) {
      this.paths.replacePath({ name, param }, this.compact());
    } else if (top !== name || name === 'session' || name === 'bot-chat') {
      this.paths.pushPath({ name, param }, this.compact());
    }
    this.syncRoute();
  }

  private changeSection(section: PrimarySection): void {
    this.client?.notifyUserInteraction?.();
    if (section === 'settings') {
      this.openDetail('settings');
      return;
    }
    this.launch?.cancel();
    this.navigationRequest++;
    // Capture only the visible origin before clearing a compact Activity destination.
    const fromActivity = this.topRoute === 'agent-activity' || (!this.topRoute && this.section === 'activity');
    if (this.paths.getAllPathName().length) {
      this.paths.clear(false);
    } else if (this.section === section) {
      return;
    }
    if (!this.compact() && section === 'workspace') {
      this.paths.pushPath({ name: 'workspace' }, false);
    }
    this.usageFromActivity = section === 'usage' && fromActivity;
    this.section = section;
    this.syncRoute();
  }

  private openDiagnostics(hostId: string): void {
    this.navigationRequest++;
    this.launch?.cancel();
    this.diagnosticHost = hostId;
    this.diagnosticsOpen = true;
  }

  @Builder
  diagnosticsContent() {
    ConnectionDiagnosticsSheet({ service: this.client, hostId: this.diagnosticHost, hostProvidesTitle: true })
  }

  @Builder
  pairingContent() {
    if (this.client) {
      PairingSheet({ service: this.client, seed: this.pairingSeed, pairing: this.$pairing,
        replaceHostId: this.replaceHostId,
        onPaired: (host: HostProfile) => {
          this.pairedHost(host);
        }
      })
    }
  }

  private refreshHome(): void {
    // Both services schedule their own reads. Start each even if the other fails.
    try {
      this.agentFeed?.refresh();
    } catch {
    }
    try {
      this.itemCounts.refresh();
    } catch {
    }
  }

  @Builder
  feed() {
    HomePage({ service: this.client, readChanges: this.readChanges, shown: this.shown, inactive: !this.tabInteractive('feed') || !this.isForeground || !this.pageVisible,
      viewport: this.feedViewport, selectedBotId: this.countRoute?.bot.id || this.chosenBot || this.botId,
      selectedHostId: this.countRoute?.hostId || this.hostId,
      gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
      onRefresh: () => this.refreshHome(),
      sharedNeedsYou: this.sharedNeedsYou, chatRefreshSignal: this.chatRefreshSignal,
      wide: !this.compact(), bottomInset: this.bottomInset(),
      pairing: this.$pairing,
      agentRows: this.agentRows, stripAgentRows: this.workspaceAgents, activeRows: this.activeAgentRows,
      hostActiveCounts: this.hostActiveCounts, activeTotalCount: this.activeTotalCount, feedSettled: this.feedSettled,
      onBotOpen: (row: HomeBotRow) => this.openHomeBot(row),
      onGroupOpen: (hostId: string, groupId: string) => this.openHomeGroup(hostId, groupId),
      onAllBots: () => this.changeSection('bot'),
      onAgentOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
      onAllActivity: () => this.openDetail('agent-activity'),
      onOpenTasks: () => this.openDetail('tasks'),
      onWorkspace: () => this.startWorkspace(),
      onSideChat: (row: HomeBotRow, epoch: number) => this.startFeedChat(row, epoch),
      onSettings: () => this.openDetail('settings'),
      onDiagnostics: (id: string) => this.openDiagnostics(id),
      onAdd: () => this.openPairing(),
      onPairAgain: (id: string) => this.openPairing(id),
      onOpen: (host: HostProfile) => this.openHost(host),
      onPaired: (host: HostProfile) => this.pairedHost(host)
    })
  }

  @Builder
  allActivity() {
    ActivityPage({ rows: this.activityRows(), errors: this.agentErrors, truncated: this.agentTruncated,
      gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible, settled: this.feedSettled,
      paused: !this.isForeground || !this.pageVisible,
      busy: this.batchBusy,
      onBatch: (action: ActivityBatch, rows: AgentActivityRow[]) => this.runActivityBatch(action, rows),
      onOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
      onRead: (row: AgentActivityRow) => this.markRead(row, row.time),
      onBack: () => this.popPage() })
  }

  private activityRows(): AgentActivityRow[] {
    const cleared = new Set(this.clearedActivityKeys);
    return this.agentRows.filter(row => row.unread || agentNeedsYou(row.status) || !cleared.has(agentClearedKey(row)));
  }

  private sessionBatchRows(): AgentActivityRow[] {
    const groups = this.sessionGroups();
    return groups.working.concat(groups.done);
  }

  // Counts, menus and both ForEach lists share one sort per immutable feed/filter snapshot.
  private sessionGroups(): SessionListGroups {
    const rows = this.agentRows;
    const cleared = this.clearedDoneKeys;
    const host = this.agentFilterHost;
    const query = this.sessionQuery;
    const sort = this.agentSortMode;
    const prior = this.sessionCache;
    if (prior && prior.rows === rows && prior.cleared === cleared && prior.host === host &&
      prior.query === query && prior.sort === sort) {
      return prior.groups;
    }
    const lists = partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys);
    const byKey = new Map<string, AgentActivityRow>();
    lists.working.forEach(row => byKey.set(row.key, row));
    lists.done.forEach(row => byKey.set(row.key, row));
    const groups: SessionListGroups = { working: lists.working, done: lists.done, byKey };
    this.sessionCache = { rows, cleared, host, query, sort, groups };
    return groups;
  }

  private sessionMenu(): MenuElement[] {
    const rows = this.sessionBatchRows();
    return [
      { value: localized($r('app.string.activity_mark_all')),
        enabled: rows.some(row => eligibleActivity(row, 'mark-read')),
        action: () => this.runActivityBatch('mark-read', this.sessionBatchRows(), true) },
      { value: localized($r('app.string.sessions_clear_completed')),
        enabled: rows.some(row => eligibleActivity(row, 'clear-done')),
        action: () => this.clearDoneSessions(this.sessionBatchRows()) }
    ];
  }

  private clearDoneSessions(rows: AgentActivityRow[] = this.sessionBatchRows()): void {
    this.runActivityBatch('clear-done', rows, true);
  }

  private showSessionReadResult(confirmed: number, skipped: number, failed: number): void {
    const message = localized($r('app.string.read_state_mark_read')) + ' ' + confirmed +
      ' · ' + localized($r('app.string.pr_skipped')) + ' ' + skipped +
      ' · ' + localized($r('app.string.pr_failure')) + ' ' + failed;
    try {
      this.getUIContext().getPromptAction().showToast({ message });
    } catch {
      // The page may have been detached while waiting for a receipt.
    }
  }

  private async runActivityBatch(action: ActivityBatch, rows: AgentActivityRow[], sessions: boolean = false): Promise<void> {
    if (this.batchBusy || !this.agentFeed || !this.client) return;
    const sessionRead = sessions && action === 'mark-read';
    // Count only visible unread panes. Already-read rows are not skipped writes.
    const unread = sessionRead ? rows.filter(row => row.unread).length : 0;
    const targets = rows.filter(row => eligibleActivity(row, action));
    if (!targets.length) {
      if (sessionRead) this.showSessionReadResult(0, unread, 0);
      return;
    }
    const epochs = new Map(this.client.listHostSnapshots().filter(host => host.state === ConnectionState.Connected)
      .map(host => [host.profile.hostId, host.connectionEpoch]));
    const request = this.navigationRequest;
    const cleared: string[] = [];
    const refresh = new Set<string>();
    this.batchBusy = true;
    let confirmed = 0;
    let failed = 0;
    try {
      for (const row of targets) {
        if (request !== this.navigationRequest) break;
        const epoch = epochs.get(row.hostId);
        const current = this.agentFeed.confirmedRows(row.hostId, epoch ?? -1)?.find(item => item.key === row.key);
        if (epoch === undefined || this.client.getHostSnapshot(row.hostId)?.connectionEpoch !== epoch ||
          !current || row.time !== current.time || !eligibleActivity(current, action)) continue;
        if (sessions) {
          const visible = this.sessionGroups().byKey.get(row.key);
          if (!visible || visible.time !== row.time || !eligibleActivity(visible, action)) continue;
        }
        try {
          if (action === 'mark-read') {
            await this.agentFeed.markRead(row, row.time);
            if (sessionRead) {
              const host = this.client.getHostSnapshot(row.hostId);
              if (host?.state === ConnectionState.Connected && host.connectionEpoch === epoch) confirmed++;
            }
            continue;
          }
          // A later event on another pane must never extend this pane's cutoff.
          const applied = await this.client.rpcFor(row.hostId).clearAgentActivity([row.paneKey], row.time);
          if (this.client.getHostSnapshot(row.hostId)?.connectionEpoch !== epoch) continue;
          if (!applied && action === 'clear-done' && eligibleActivity(row, 'mark-read') &&
            eligibleActivity(current, 'mark-read')) {
            await this.agentFeed?.markRead(row, row.time);
          }
          cleared.push(agentClearedKey(row));
          if (applied) refresh.add(row.hostId);
        } catch {
          failed++;
        }
      }
      if (action === 'clear-done') this.clearedDoneKeys = this.clearedDoneKeys.concat(cleared);
      if (action === 'clear-read') this.clearedActivityKeys = this.clearedActivityKeys.concat(cleared);
      refresh.forEach(hostId => this.agentFeed?.refreshHost(hostId));
      if (sessionRead) {
        if (request === this.navigationRequest) {
          this.showSessionReadResult(confirmed, unread - confirmed - failed, failed);
        }
      } else if (failed) {
        this.agentProblem = localized($r('app.string.activity_batch_failed'));
      }
    } finally {
      this.batchBusy = false;
    }
  }

  // ForEach retains its original argument. Only the identity is stable across feed publications.
  private currentSessionRow(anchor: AgentActivityRow): AgentActivityRow {
    return this.sessionGroups().byKey.get(anchor.key)!;
  }

  private sessionPreviewText(anchor: AgentActivityRow): string {
    const row = this.currentSessionRow(anchor);
    const branch = row.tree.branch?.replace(/^refs\/heads\//, '') ?? '';
    const treeName = worktreeTitle(row.tree);
    if (row.status === 'done') {
      return branch && branch !== treeName ? branch : '';
    }
    const status = this.agentStatusText(row.status);
    if (branch && branch !== treeName) {
      return `${status} · ${branch}`;
    }
    return status;
  }

  private sessionBot(anchor: AgentActivityRow): DesktopBot | undefined {
    return resolveSessionBot(this.currentSessionRow(anchor), this.homeBots);
  }

  private sessionBotOrPlaceholder(row: AgentActivityRow): DesktopBot {
    return resolveSessionBot(row, this.homeBots) ?? { id: '', name: '' };
  }

  private sessionRowKey(row: AgentActivityRow): string {
    return JSON.stringify([row.key, row.hostId]);
  }

  @Builder
  sessionActivityRow(row: AgentActivityRow) {
    SessionActivityRowItem({
      row: this.currentSessionRow(row),
      bot: this.sessionBot(row),
      paused: !this.tabInteractive('agents') || !this.isForeground || !this.pageVisible,
      statusText: this.agentStatusText(this.currentSessionRow(row).status),
      previewText: this.sessionPreviewText(row),
      service: this.client,
      onOpen: (target: AgentActivityRow) => this.openAgent(target, target.tree, target.time || undefined)
    })
  }

  @Builder
  sessionFilterOptionRow(label: string, selected: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Text(label)
          .fontSize(ROW_TITLE.fontSize)
          .lineHeight(lineHeightFp(ROW_TITLE))
          .fontWeight(selected ? FontWeight.Medium : FontWeight.Regular)
          .fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (selected) {
          UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 16, tint: $r('app.color.orca_brand_accent') })
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%').constraintSize({ minHeight: 48 }).padding({ left: 16, right: 14 })
    .borderRadius(RADIUS.control)
    .backgroundColor(Color.Transparent)
    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .onClick(action)
  }

  @Builder
  sessionFilterSheet() {
    Scroll() {
      Column({ space: 14 }) {
        Column({ space: 6 }) {
          Text($r('app.string.agents_filter_computer'))
            .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
            .padding({ left: 4 })
          GroupedCard({ onSheet: true }) {
            this.sessionFilterOptionRow(
              localized($r('app.string.agents_all_computers')),
              !this.agentFilterHost,
              () => { this.agentFilterHost = ''; }
            )
            ForEach(this.agentHosts(), (host: HostProfile) => {
              GroupedDivider({ insetStart: 16 })
              this.sessionFilterOptionRow(
                host.name,
                this.agentFilterHost === host.hostId,
                () => { this.agentFilterHost = host.hostId; }
              )
            }, (host: HostProfile) => host.hostId)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)

        Column({ space: 6 }) {
          Text($r('app.string.ws_sort'))
            .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
            .padding({ left: 4 })
          GroupedCard({ onSheet: true }) {
            this.sessionFilterOptionRow(
              localized($r('app.string.agents_sort_recent')),
              this.agentSortMode === 'recent',
              () => { this.agentSortMode = 'recent'; }
            )
            GroupedDivider({ insetStart: 16 })
            this.sessionFilterOptionRow(
              localized($r('app.string.agents_sort_name')),
              this.agentSortMode === 'name',
              () => { this.agentSortMode = 'name'; }
            )
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 20 }).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  sessionListBody(bottomInset: number) {
    Scroll() {
      Column({ space: 14 }) {
        if (this.sessionGroups().working.length) {
          Column({ space: 6 }) {
            Row({ space: 6 }) {
              Text($r('app.string.agent_status_working'))
                .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
              Text(this.sessionGroups().working.length.toString())
                .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
            }.padding({ left: 4 })
            GroupedCard() {
              ForEach(this.sessionGroups().working,
                (row: AgentActivityRow, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: 44 })
                  }
                  this.sessionActivityRow(row)
                }, (row: AgentActivityRow) => this.sessionRowKey(row))
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        if (this.sessionGroups().done.length) {
          Column({ space: 6 }) {
            Row({ space: 6 }) {
              Text($r('app.string.agent_section_done'))
                .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
                .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
              Text(this.sessionGroups().done.length.toString())
                .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
              Blank()
              Button($r('app.string.sessions_clear_done'), { type: ButtonType.Normal })
                .height(44).padding({ left: 8, right: 6 }).borderRadius(RADIUS.tile)
                .fontSize(SECTION_HEADER.fontSize).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                .enabled(!this.batchBusy && this.sessionBatchRows().some(row => eligibleActivity(row, 'clear-done')))
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                .onClick(() => { this.clearDoneSessions(); })
            }.width('100%').padding({ left: 4 }).alignItems(VerticalAlign.Center)
            GroupedCard() {
              ForEach(this.sessionGroups().done,
                (row: AgentActivityRow, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: 44 })
                  }
                  this.sessionActivityRow(row)
                }, (row: AgentActivityRow) => this.sessionRowKey(row))
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }
        if (!this.sessionGroups().working.length &&
          !this.sessionGroups().done.length) {
          Notice({ title: localized($r('app.string.agent_empty')) })
        }
      }
      .width('100%').constraintSize({ maxWidth: 640 })
      .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 4,
        bottom: withGestureBottom((this.compact() ? 74 : 16) + bottomInset, this.metrics.gestureBottom ?? 0, this.metrics.keyboardVisible) })
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  agentsSection(bottomInset: number = 0) {
    Column() {
      Row() {
        PageTitle({ title: localized($r('app.string.nav_sessions')), showBack: false }).layoutWeight(1)
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 20, tint: $r('app.color.orca_ink') })
        }.width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.detail_more_actions')).enabled(!this.batchBusy)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).bindMenu(this.sessionMenu())
      }.width('100%').padding({ right: 8 })
      if (!this.compact()) {
        Row({ space: 8 }) {
          IconButton({
            glyph: $r('app.media.ui_list_filter'),
            label: localized($r('app.string.agents_filter_computer')),
            filled: sessionFilterActiveCount(this.agentFilterHost, this.agentSortMode) > 0,
            action: () => this.openSessionFilter()
          })
          InlineSearchField({ query: this.sessionQuery, placeholder: t('sessions_search_placeholder', '搜索会话'),
            onQueryChange: (value: string) => this.sessionQuery = value }).layoutWeight(1)
          IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.ws_new')),
            action: () => this.startWorkspace(this.agentFilterHost) })
        }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 8 })
        Column() {
          this.sessionListBody(bottomInset)
        }.width('100%').layoutWeight(1)
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          this.sessionListBody(bottomInset)
          FloatingSearchBar({
            gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
            query: this.sessionQuery,
            placeholder: t('sessions_search_placeholder', '搜索会话'),
            searchA11y: t('sessions_search_placeholder', '搜索会话'),
            filterLabel: localized($r('app.string.agents_filter_computer')),
            filterActive: sessionFilterActiveCount(this.agentFilterHost, this.agentSortMode) > 0,
            filterBadgeCount: sessionFilterActiveCount(this.agentFilterHost, this.agentSortMode),
            showAdd: true,
            addLabel: localized($r('app.string.ws_new')),
            bottomInset: bottomInset,
            onQueryChange: (value: string) => this.sessionQuery = value,
            onFilter: () => this.openSessionFilter(),
            onAdd: () => this.startWorkspace(this.agentFilterHost)
          })
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.sessionFilterOpen, this.sessionFilterSheet(), {
        title: { title: localized($r('app.string.ws_filter')) },
        height: 360,
        showClose: true,
        preferType: SheetType.BOTTOM,
        blurStyle: surfaceSheetBlurStyle(),
        backgroundColor: surfaceSheetBackground(this.theme === 'dark')
      })
  }

  @Builder
  bots() {
    BotConversationsPage({ service: this.client, hostId: this.hostId, active: this.tabInteractive('bot') && this.isForeground && this.pageVisible,
      viewport: this.botViewport,
      gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
      sharedNeedsYou: this.sharedNeedsYou, chatRefreshSignal: this.chatRefreshSignal,
      onRefreshCounts: () => this.itemCounts.refresh(), wide: !this.compact(),
      readChanges: this.readChanges,
      bottomInset: this.bottomInset(), botId: this.$botId, refreshVersion: this.botShown,
      onPair: () => this.openPairing(),
      onCreateGroup: (hostId: string) => this.openDetail('bot-groups', new HostToolsRoute(hostId, '', '', '', 'create')),
      onSelection: (id: string) => {
        this.chosenBot = id;
        this.rememberPlace();
      },
      selectedChat: this.selectedBotChat, selectedHost: this.detailHost, scrollPosition: this.botScroll,
      onSwitchHost: (host: HostProfile) => this.selectHost(host),
      onHomeBotOpen: (row: HomeBotRow) => this.openHomeBot(row),
      onSearchChat: (row: HomeBotRow, chat: BotConversation) => {
        this.launch?.cancel();
        this.navigationRequest++;
        this.showHomeBot(row, chat);
      },
      onGroupOpen: (hostId: string, groupId: string) => this.openHomeGroup(hostId, groupId),
      onOpen: (chat: BotConversation, bot: DesktopBot, verify: boolean) => {
        this.openDetail('bot-chat', new BotRoute(this.hostId, chat, bot, verify));
      },
      onItems: (bot: DesktopBot) => this.openDetail('bot-items', new BotItemsRoute(this.hostId, bot)),
      onGroups: () => this.openDetail('bot-groups', new HostToolsRoute(this.hostId)),
      onAutomations: (bot?: DesktopBot) => bot ?
        this.openDetail('automations', new HostToolsRoute(this.hostId, bot.id, bot.name)) :
        this.changeSection('automation')
    })
  }

  @Builder
  accountUsage() {
    AccountUsagePage({ service: this.client, hostId: this.hostId, bottomInset: this.bottomInset(),
      fromActivity: this.usageFromActivity,
      active: this.tabInteractive('usage') && this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed,
      gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
      onSwitchHost: (host: HostProfile) => this.selectHost(host) })
  }

  @Builder
  automation() {
    AutomationsPage({ service: this.client, hostId: this.hostId, root: true, bottomInset: this.bottomInset(),
      gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
      onSwitchHost: (host: HostProfile) => this.selectHost(host) })
  }

  @Builder
  workspace(back: boolean, embedded: boolean = false) {
    WorkspaceListPage({ service: this.client, hostId: this.hostId, filters: this.filters, shown: this.shown,
      gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
      onPairAgain: (id: string) => this.openPairing(id),
      readChanges: this.readChanges,
      showBack: back, embedded, paused: !this.isForeground || !this.pageVisible || (this.compact() && this.section !== 'workspace' && !back),
      bottomInset: back ? 0 : this.bottomInset(),
      selectedHost: this.detailHost, selectedWorktree: this.selectedTree, agents: this.workspaceAgents,
      onBack: () => this.popPage(),
      wide: !this.compact(),
      onSwitchHost: (host: HostProfile) => {
        if (this.hostId !== host.hostId) {
          this.selectHost(host);
          if (!back && !this.compact()) {
            this.paths.popToName('workspace', false);
            this.syncRoute();
          }
        }
      },
      onOpen: (tree: Worktree) => this.openTree(tree),
      onNewTab: (tree: Worktree) => this.openTree(tree, 'open-existing-agent'),
      onAgentOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
      onChanged: (hostId: string) => this.agentFeed?.refreshHost(hostId),
      onCreated: (tree: Worktree, intent: WorkspaceIntent, sessionId: string, agent: string) => {
        this.agentFeed?.refreshHost(this.hostId);
        this.openTree(tree, intent, sessionId, agent);
      }
    })
  }

  private tabOrder(): ReorderableTabId[] {
    return parseTabOrder(this.tabOrderRaw);
  }

  private compactTabs(): BottomTabId[] {
    return resolveCompactBottomTabs(this.tabOrder(), parseHiddenTabs(this.tabOrderRaw));
  }

  private moreSheetTabs(): ReorderableTabId[] {
    return resolveMoreSheetTabs(this.tabOrder(), parseHiddenTabs(this.tabOrderRaw), this.expanded());
  }

  private themeStore(): ThemeStore | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore');
  }

  private moreOpenChanged(): void {
    if (!this.moreOpen) {
      this.moreDragging = false;
      this.moreDraft = [];
      this.moreHidden = [];
    }
    this.syncVisibleChat();
  }

  private dismissMore(action: DismissSheetAction): void {
    if (this.moreDragging || action.reason === DismissReason.SLIDE_DOWN) {
      return;
    }
    action.dismiss();
  }

  private tabTitle(tabId: BottomTabId): Resource {
    switch (tabId) {
      case 'feed': return $r('app.string.nav_activity');
      case 'bot': return $r('app.string.nav_bots');
      case 'agents': return $r('app.string.nav_sessions');
      case 'workspace': return $r('app.string.nav_workspace');
      case 'usage': return $r('app.string.nav_usage_full');
      case 'activity': return $r('app.string.nav_activity_feed');
      case 'automation': return $r('app.string.nav_automation');
      case 'tasks': return $r('app.string.nav_tasks');
      case 'artifacts': return $r('app.string.nav_artifacts');
      default: return $r('app.string.nav_more');
    }
  }

  private tabGlyph(tabId: BottomTabId): Resource {
    switch (tabId) {
      case 'feed': return $r('app.media.nav_feed');
      case 'bot': return $r('app.media.nav_bots');
      case 'agents': return $r('app.media.nav_agents');
      case 'workspace': return $r('app.media.repo_folder');
      case 'usage': return $r('app.media.nav_usage');
      case 'activity': return $r('app.media.ui_bell');
      case 'automation': return $r('app.media.nav_automation');
      case 'tasks': return $r('app.media.ui_list_checks');
      case 'artifacts': return $r('app.media.ui_layers');
      default: return $r('app.media.ui_ellipsis');
    }
  }

  private tabSelectedGlyph(tabId: BottomTabId): Resource {
    switch (tabId) {
      case 'feed': return $r('app.media.nav_feed_solid');
      case 'bot': return $r('app.media.nav_bots_solid');
      case 'agents': return $r('app.media.nav_agents_solid');
      case 'workspace': return $r('app.media.repo_folder');
      case 'usage': return $r('app.media.nav_usage_solid');
      case 'activity': return $r('app.media.nav_activity_solid');
      case 'automation': return $r('app.media.nav_automation_solid');
      case 'tasks': return $r('app.media.ui_list_checks');
      case 'artifacts': return $r('app.media.ui_layers');
      default: return $r('app.media.ui_ellipsis');
    }
  }

  private handleBottomTabTap(tabId: NavigationTab): void {
    if (tabId === 'more') {
      this.navigationRequest++;
      this.launch?.cancel();
      this.moreDraft = this.tabOrder();
      this.moreHidden = parseHiddenTabs(this.tabOrderRaw);
      this.moreOpen = true;
      return;
    }
    this.changeSection(tabId);
  }

  private openMoreTab(tabId: BottomTabId): void {
    this.finishMore();
    if (tabId === 'more') {
      return;
    }
    if (!this.compact()) {
      this.changeSection(tabId);
      return;
    }
    switch (tabId) {
      case 'activity':
        this.openDetail('agent-activity');
        break;
      case 'artifacts':
        this.openDetail('artifacts');
        break;
      case 'tasks':
        this.openDetail('tasks');
        break;
      case 'automation':
        this.changeSection('automation');
        break;
      default:
        this.changeSection(tabId as PrimarySection);
        break;
    }
  }

  private finishMore(): void {
    if (!this.moreOpen) {
      return;
    }
    const next = this.moreDraft.slice();
    const hidden = this.moreHidden.slice();
    this.moreOpen = false;
    if (serializeTabOrder(next, hidden) !== this.tabOrderRaw) {
      const store = this.themeStore();
      if (store) {
        store.setTabOrder(next, hidden).catch(() => {});
      } else {
        AppStorage.setOrCreate<string>(TAB_ORDER_STORAGE_KEY, serializeTabOrder(next, hidden));
      }
    }
  }

  private isBottomTabActive(tabKey: NavigationTab): boolean {
    return selectedNavigationTab(this.section, this.topRoute, this.moreSheetTabs(),
      this.moreOpen, this.expanded()) === tabKey;
  }

  private bottomTabBadge(tabKey: string): number {
    return tabNeedsYou(tabKey, this.botsBadgeCount, this.threadsBadgeCount,
      tabKey === 'more' ? this.moreSheetTabs() : []);
  }

  private navAccessibilityText(title: Resource, tabKey: NavigationTab): string {
    const badge = this.bottomTabBadge(tabKey);
    return localized(title) + (badge > 0 ? '，' + badge.toString() : '') +
      (this.isBottomTabActive(tabKey) ? localized($r('app.string.a11y_selected')) : '');
  }

  @Builder
  navIcon(tabKey: NavigationTab, glyph: Resource, selectedGlyph: Resource) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.isBottomTabActive(tabKey) && selectedGlyph.id !== glyph.id) {
          Image(selectedGlyph).width(22).height(22).objectFit(ImageFit.Contain)
            .fillColor(this.expanded() ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
            .accessibilityLevel('no')
        } else {
          UiIcon({ glyph, iconSize: 22, tint: this.isBottomTabActive(tabKey) ?
            (this.expanded() ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink')) : $r('app.color.orca_muted') })
        }
      }.width(30).height(24)
      if (this.bottomTabBadge(tabKey) > 0) {
        Stack({ alignContent: Alignment.Center }) {
          Text(this.bottomTabBadge(tabKey) > 99 ? '99+' : this.bottomTabBadge(tabKey).toString())
            .fontSize(10).fontWeight(FontWeight.Medium).fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_on_primary')).maxLines(1)
        }.constraintSize({ minWidth: 16 }).height(16).padding({ left: 4, right: 4 }).borderRadius(8)
          .backgroundColor($r('app.color.orca_badge_red'))
          .offset({ x: 4, y: -3 })
      }
    }.width(32).height(24)
  }

  @Builder
  bottomNavButton(title: Resource, tabKey: BottomTabId, glyph: Resource, selectedGlyph: Resource,
    action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 3 }) {
        this.navIcon(tabKey, glyph, selectedGlyph)
        Text(title)
          .fontSize(TAB_LABEL.fontSize)
          .lineHeight(lineHeightFp(TAB_LABEL))
          .fontWeight(this.isBottomTabActive(tabKey) ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.isBottomTabActive(tabKey) ? $r('app.color.orca_ink') : $r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%')
    }.layoutWeight(1).height(49).padding(0).borderRadius(RADIUS.floating)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.navAccessibilityText(title, tabKey))
    .onClick(action)
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  @Builder
  moreSheet() {
    Column({ space: 10 }) {
      Row() {
        Blank().width(64)
        Text($r('app.string.nav_more'))
          .fontSize(NAV_TITLE.fontSize).lineHeight(lineHeightFp(NAV_TITLE))
          .fontWeight(NAV_TITLE.fontWeight).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).textAlign(TextAlign.Center)
        Button($r('app.string.more_done'), { type: ButtonType.Normal })
          .height(44).width(64).padding({ left: 4, right: 4 })
          .borderRadius(RADIUS.tile)
          .fontSize(ROW_TITLE.fontSize).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .enabled(!this.moreDragging)
          .onClick(() => this.finishMore())
      }.width('100%').height(44).alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 12 }) {
          MoreTabReorderView({
            order: this.moreDraft,
            hidden: this.moreHidden,
            onVisibility: (order: ReorderableTabId[], hidden: ReorderableTabId[]) => {
              this.moreDraft = order;
              this.moreHidden = hidden;
            },
            rail: this.expanded(),
            botBadge: this.botsBadgeCount, threadBadge: this.threadsBadgeCount,
            onOpen: (tabId: BottomTabId) => this.openMoreTab(tabId),
            onDragging: (dragging: boolean) => { this.moreDragging = dragging; },
            onChange: (next: ReorderableTabId[]) => { this.moreDraft = next; },
            onReset: () => {
              this.moreDraft = DEFAULT_REORDERABLE_TABS.slice();
              this.moreHidden = [];
            }
          })
          if (!this.expanded()) {
            GroupedCard({ onSheet: true }) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 12 }) {
                  UiIcon({ glyph: $r('app.media.ui_settings'), iconSize: 20, tint: $r('app.color.orca_ink') })
                  Text($r('app.string.nav_settings'))
                    .fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
                    .fontColor($r('app.color.orca_ink'))
                    .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
                }.width('100%').alignItems(VerticalAlign.Center)
              }.width('100%').height(54).padding({ left: 16, right: 16 })
                .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .stateStyles({
                  pressed: {
                    .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
                    .opacity(PRESS_OPACITY)
                  },
                  normal: { .scale({ x: 1, y: 1 }).opacity(1) }
                })
                .onClick(() => {
                  this.finishMore();
                  this.openDetail('settings');
                })
            }
          }
        }.width('100%').padding({ bottom: 20 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).enableScrollInteraction(!this.moreDragging)
      .scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 16 })
  }

  @Builder
  sideNavButton(title: Resource, tabKey: NavigationTab, glyph: Resource, selectedGlyph: Resource) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 3 }) {
        this.navIcon(tabKey, glyph, selectedGlyph)
        Text(title).fontSize(11).lineHeight('15fp').fontWeight(this.isBottomTabActive(tabKey) ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.isBottomTabActive(tabKey) ? $r('app.color.orca_rail_active') : $r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
    .width('100%').height(54).padding({ top: 6, bottom: 6, left: 2, right: 2 })
    .borderRadius(RADIUS.control).clip(true)
    .accessibilityText(this.navAccessibilityText(title, tabKey))
    .backgroundColor(this.isBottomTabActive(tabKey) ? $r('app.color.orca_rail_selection') : Color.Transparent)
    .onClick(() => this.handleBottomTabTap(tabKey))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({
        pressed: {
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
          .opacity(PRESS_OPACITY)
        },
        normal: { .scale({ x: 1, y: 1 }).opacity(1) }
      })
  }

  @Builder
  primaryNavItems() {
    Row() {
      ForEach(this.compactTabs(), (tabId: BottomTabId) => {
        this.bottomNavButton(this.tabTitle(tabId), tabId,
          this.tabGlyph(tabId), this.tabSelectedGlyph(tabId), () => this.handleBottomTabTap(tabId))
      }, (tabId: BottomTabId) => tabId)
    }.width('100%').height(NAV_BAR_HEIGHT).padding({ left: 6, right: 6 })
      .backgroundColor(resolveSurfaceMaterialForPreference('navBar', this.theme === 'dark', this.reducedEffects).backgroundColor)
      .backgroundBlurStyle(surfaceBlurStyle('navBar'), surfaceBlurOptions())
      .border(surfaceBorder('navBar', this.theme === 'dark'))
      .borderRadius(NAV_BAR_HEIGHT / 2).clip(true)
      .shadow(surfaceShadow('navBar', this.theme === 'dark'))
  }

  private agentHosts(): HostProfile[] {
    return this.client?.listHosts() ?? [];
  }

  private agentsListed(): AgentActivityRow[] {
    // Legacy hosts can mark a workspace unread without identifying any unread pane.
    // Keep that hint on the shared feed, never on individual session rows or batch targets.
    return filterAgentSessions(this.agentRows, this.agentFilterHost, this.sessionQuery, this.agentSortMode)
      .map(row => row.unread && row.paneUnread !== true ? copyAgentRow(row, row.status, false) : row);
  }

  private agentStatusText(status: string): string {
    switch (status) {
      case 'blocked': return localized($r('app.string.agent_status_blocked'));
      case 'waiting': return localized($r('app.string.agent_status_waiting'));
      case 'permission': return localized($r('app.string.agent_status_permission'));
      case 'working': return localized($r('app.string.agent_status_working'));
      case 'monitoring': return localized($r('app.string.agent_status_monitoring'));
      case 'done': return localized($r('app.string.agent_section_done'));
      default: return localized($r('app.string.agent_status_unknown'));
    }
  }

  // The first button centre is 0.5 + 8 + 54/2 = 35.5 vp inside the panel.
  // The title centre is 56/2 = 28 vp below the desktop strip.
  private railMargin(): number {
    return Math.max(10, (this.metrics.desktopTitle?.height ?? 0) - 7.5);
  }

  private rootTitleInset(): number {
    return this.expanded() && !this.metrics.desktopTitle ? 17.5 : 0;
  }

  // A wide detail can select a different sidebar without changing the saved root.
  private rootTab(): PrimarySection {
    return !this.compact() && wideLayout(this.section, this.topRoute) === 'list' ?
      activeSection(this.section, this.topRoute) : this.section;
  }

  private rememberTab(): void {
    const tab = this.rootTab();
    if (!this.mountedTabs.includes(tab)) {
      this.mountedTabs = this.mountedTabs.concat(tab);
    }
    // BotConversationsPage ignores refreshVersion while inactive. Deliver only the latest on reveal.
    if (tab === 'bot' && this.tabInteractive(tab)) this.botShown = this.shown;
  }

  private tabInteractive(tab: PrimarySection): boolean {
    if ((tab === 'feed' || tab === 'bot') && (this.locked || this.privacyAgreed === false)) return false;
    return this.rootTab() === tab && (!this.topRoute ||
      (!this.compact() && wideLayout(this.section, this.topRoute) === 'list'));
  }

  private tabsInPane(pane: string): PrimarySection[] {
    return pane === 'compact' ? this.mountedTabs : this.mountedTabs.filter(tab => wideLayout(tab) === pane);
  }

  @Builder
  tabContent(tab: PrimarySection) {
    if (tab === 'agents') {
      this.agentsSection(this.bottomInset())
    } else if (tab === 'workspace') {
      this.workspace(false)
    } else if (tab === 'bot') {
      this.bots()
    } else if (tab === 'usage') {
      this.accountUsage()
    } else if (tab === 'automation') {
      this.automation()
    } else if (tab === 'activity') {
      ActivityPage({
        gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible, settled: this.feedSettled,
        rows: this.activityRows(), errors: this.agentErrors, truncated: this.agentTruncated,
        paused: !this.tabInteractive('activity') || !this.isForeground || !this.pageVisible,
        busy: this.batchBusy,
        onBatch: (action: ActivityBatch, rows: AgentActivityRow[]) => this.runActivityBatch(action, rows),
        root: true, bottomInset: this.bottomInset(),
        onOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
        onRead: (row: AgentActivityRow) => this.markRead(row, row.time),
        onBack: () => this.changeSection('feed')
      })
    } else if (tab === 'tasks') {
      TasksPage({
        gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
        service: this.client, hostId: this.hostId, root: true, wide: !this.compact(),
        bottomInset: this.bottomInset(), onBack: () => this.changeSection('feed')
      })
    } else if (tab === 'artifacts') {
      ArtifactsPage({
        gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
        service: this.client, hostId: this.hostId, root: true, wide: !this.compact(),
        bottomInset: this.bottomInset(), onBack: () => this.changeSection('feed')
      })
    } else {
      this.feed()
    }
  }

  @Builder
  tabStack(pane: string) {
    Stack() {
      // The stable tab ID owns the subtree. Only visibility changes on a warm switch.
      ForEach(this.tabsInPane(pane), (tab: PrimarySection) => {
        Column() {
          this.tabContent(tab)
        }.width('100%').height('100%')
          .visibility(this.rootTab() === tab ? Visibility.Visible : Visibility.None)
          .enabled(this.tabInteractive(tab))
          .hitTestBehavior(this.tabInteractive(tab) ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.tabInteractive(tab) ? 'auto' : 'no-hide-descendants')
      }, (tab: PrimarySection) => tab)
    }.width('100%').height('100%')
  }

  @Builder
  nativeRoot() {
    if (this.compact()) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          this.tabStack('compact')
        }.width('100%').height('100%').padding({ bottom: this.viewportBottom() })
          .backgroundColor($r('app.color.orca_grouped'))
        // The page canvas continues under the gesture indicator. Only the capsule floats above it.
        if (!this.metrics.keyboardVisible) {
          Column() {
            this.primaryNavItems()
          }.width('100%').padding({ left: 14, right: 14, bottom: this.metrics.bottomSafeArea + NAV_BAR_GAP })
        }
      }.height('100%').width('100%')
    } else {
      Stack() {
        Column() {
          this.tabStack('full')
        }.width('100%').height('100%').padding({ top: this.rootTitleInset(), bottom: this.viewportBottom() })
          .backgroundColor($r('app.color.orca_grouped'))
          .visibility(wideLayout(this.section) === 'full' ? Visibility.Visible : Visibility.None)
        if (wideLayout(this.section) === 'list') {
          DetailPlaceholder({ expandedDesktop: this.expandedDesktop() })
        }
      }.width('100%').height('100%')
    }
  }

  @LocalBuilder
  mediumNavigation() {
    if (!this.expanded() && !this.compact()) {
      Column() {
        this.primaryNavItems()
      }.width('100%').padding(8)
        .hitTestBehavior(this.sessionDrawerOpen ? HitTestMode.Block : HitTestMode.Default)
        .onClick(this.sessionDrawerOpen ? () => this.sessionRoute?.dismissTabs?.() : undefined)
    }
  }

  @Builder
  wideList() {
    Column() {
      this.mediumNavigation()
      Column() {
        this.tabStack('list')
      }.width('100%').layoutWeight(1)
    }.width(this.listWidth()).height('100%').padding({ top: this.rootTitleInset(), bottom: this.viewportBottom() })
      .backgroundColor(this.expandedDesktop() ? $r('app.color.orca_grouped') : $r('app.color.orca_list_surface'))
      .visibility(wideLayout(this.section, this.topRoute) === 'list' ? Visibility.Visible : Visibility.None)
      .enabled(wideLayout(this.section, this.topRoute) === 'list')
      .accessibilityLevel(wideLayout(this.section, this.topRoute) === 'list' ? 'auto' : 'no-hide-descendants')
  }

  @LocalBuilder
  listDivider() {
    Column().width(LIST_DIVIDER_WIDTH).height('100%').backgroundColor($r('app.color.orca_outline'))
      .responseRegion({ x: -4, width: 8.5, height: '100%' })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart(() => this.dragStartWidth = this.listWidth())
        .onActionUpdate(event => {
          this.preferredListWidth = this.listWidth(this.dragStartWidth + event.offsetX);
        }))
  }

  @Builder
  destination(name: string, param: Object) {
    NavDestination() {
      this.detailBody(name, param)
    }.hideTitleBar(true).backgroundColor(this.chromeColor(name))
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Up) this.activateRestored(param);
    })
    .onKeyEvent(() => {
      this.activateRestored(param);
      return false;
    })
    .onFocus(() => this.destinationFocus(param, true))
    .onBlur(() => this.destinationFocus(param, false))
    .onBackPressed(() => {
      if (name === 'bot-groups' && param instanceof HostToolsRoute) {
        return param.groupBack?.() ?? false;
      }
      if (name === 'session' && param instanceof SessionRoute && param.dismissTabs) {
        param.dismissTabs();
        return true;
      }
      if (name !== 'bot-items' || !(param instanceof BotItemsRoute) || !param.detailBack) return false;
      param.detailBack();
      return true;
    })
    .onHidden(() => this.destinationVisibility(param, false))
    .onShown(() => {
      this.destinationVisibility(param, true);
      this.pageReturned();
      if (this.interactive()) launchTiming.visible();
    })
  }

  @Builder
  openingSession(opening: OpeningSession) {
    DetailHeader({ title: localized($r('app.string.sessions_tab_sessions')), onBack: () => this.popPage(),
      readOnly: true, onRefresh: () => this.resolveAgent(opening) })
    if (!opening.target.paneKey) {
      Notice({ title: localized($r('app.string.session_target_unavailable')), action: localized($r('app.string.action_back')),
        onAction: () => this.popPage() })
    } else if (this.openingProblem) {
      Notice({ title: this.openingProblem, action: localized($r('app.string.action_retry')),
        onAction: () => this.resolveAgent(opening) })
    }
    if (opening.preview && !this.locked && this.privacyAgreed &&
      pairingScope(this.client?.getHostSnapshot(opening.hostId)?.profile) === opening.identity) {
      ChatPane({ service: this.client, hostId: opening.hostId, sessionId: opening.preview.sessionId,
        gestureInset: this.metrics.gestureBottom ?? 0, worktreeId: opening.preview.location?.worktreeId ?? '', cacheTabId: opening.preview.location?.tabId ?? '',
        draft: this.openingDraft, disclosures: this.disclosures, online: false, connectionEpoch: 0 }).layoutWeight(1)
    } else if (opening.target.paneKey && !this.openingProblem) {
      CenteredLoadingState({ label: localized($r('app.string.loading_chat')), bottomInset: this.metrics.gestureBottom ?? 0 })
    }
  }

  @Builder
  detailBody(name: string, param: Object) {
    Column() {
      if (name === 'opening-session') {
        this.openingSession(param as OpeningSession)
      } else if (name === 'launch-preview') {
        if (this.launchPreview && !this.locked && this.privacyAgreed && this.launchCurrent(param as PendingLaunch)) {
          DetailHeader({ title: localized($r('app.string.cache_sync_read_only')), readOnly: true,
            state: this.client?.getHostSnapshot(this.launchPreview.hostId)?.state ?? ConnectionState.Idle,
            onBack: () => this.popPage(), onRefresh: () => this.checkLaunch(),
            quickActions: [{ label: localized($r('app.string.action_refresh')), glyph: $r('sys.symbol.arrow_clockwise'),
              action: () => this.checkLaunch() }] })
          ChatPane({ service: this.client, hostId: this.launchPreview.hostId, sessionId: this.launchPreview.sessionId,
            gestureInset: this.metrics.gestureBottom ?? 0, worktreeId: this.launchPreview.location?.worktreeId ?? '', cacheTabId: this.launchPreview.location?.tabId ?? '',
            botId: (param as PendingLaunch).place.botId ?? '', botHome: !!this.launchPreview.homeBotId,
            draft: this.launchDraft, disclosures: this.disclosures, online: false, connectionEpoch: 0 }).layoutWeight(1)
        }
      } else if (name === 'session') {
        SessionDetailPage({ service: this.client, hostId: (param as SessionRoute).hostId,
          workspaceChoices: (epoch: number) => this.sessionWorkspaces(param as SessionRoute, epoch),
          onWorkspace: (epoch: number, choice: DrawerWorkspace) =>
            this.switchWorkspace(param as SessionRoute, epoch, choice),
          gestureInset: this.metrics.gestureBottom ?? 0,
          isCurrentRoute: () => this.detailActive(param as SessionRoute),
          bindVisibility: (handler?: (shown: boolean) => void) => { (param as SessionRoute).refreshTabs = handler; },
          bindDrawer: (dismiss?: () => void) => {
            (param as SessionRoute).dismissTabs = dismiss;
            if (this.sessionRoute === param) this.sessionDrawerOpen = !!dismiss;
          },
          restoredTabs: (param as SessionRoute).restoredTabs,
          restoredSessionId: (param as SessionRoute).restoredTabs ? (param as SessionRoute).publishedSessionId : '',
          onSelection: (id: string) => this.sessionSelected(param as SessionRoute, id),
          onRestoreMissing: () => this.restoreMissing(param as SessionRoute),
          worktree: (param as SessionRoute).tree, selection: (param as SessionRoute).selection, drafts: this.drafts,
          showBack: this.compact() || !!(param as SessionRoute).restoredTabs ||
            this.paths.getAllPathName()[this.paths.size() - 2] === 'agent-activity',
          disclosures: this.disclosures,
          targetPane: (param as SessionRoute).target?.paneKey ?? '',
          openUnread: (param as SessionRoute).fromNotice || !!((param as SessionRoute).targetTime),
          launchOnOpen: (param as SessionRoute).launchOnOpen,
          createdSessionId: (param as SessionRoute).createdSessionId,
          createdAgent: (param as SessionRoute).createdAgent,
          activityRows: this.agentRows,
          onOpenItem: (itemNumber?: number, itemEventId?: string, uid?: string, ownerBotId?: string, questionId?: string) =>
            this.openOwnedItem((param as SessionRoute).hostId, itemNumber, itemEventId, uid, ownerBotId, questionId),
          onView: (view?: ViewedPane) => this.viewChanged(param as SessionRoute, view),
          onBack: () => this.popPage() })
      } else if (isBotChatRoute(name)) {
        BotDetail({ service: this.client, route: param as BotRoute, showBack: this.compact() || name === 'home-bot-chat',
          gestureInset: this.metrics.gestureBottom ?? 0,
          onPairAgain: () => this.openPairing((param as BotRoute).hostId),
          isCurrentRoute: () => this.detailActive(param as BotRoute),
          needsYouCount: this.needsYouCount(param as BotRoute),
          onAskCount: (epoch: number, count: number) => this.updateDetailCount(param as BotRoute, epoch, count),
          onItemsChanged: () => this.itemCounts.refresh((param as BotRoute).hostId),
          readChanges: this.readChanges,
          onView: (view?: ViewedPane) => this.viewChanged(param as BotRoute, view),
          drafts: this.drafts, disclosures: this.disclosures, activeTasks: this.agentRows,
          onOpenTask: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
          onAutomations: (bot: DesktopBot) => this.openDetail('automations',
            new HostToolsRoute((param as BotRoute).hostId, bot.id, bot.name)),
          onBack: () => this.popPage(),
          onReplace: (id: string) => this.replaceBotChat(param as BotRoute, id), onResolved: () => this.syncRoute(),
          onItems: (bot: DesktopBot, itemNumber?: number, itemEventId?: string, initialTab?: string,
            uid?: string, ownerBotId?: string, questionId?: string) =>
            this.openBotItems((param as BotRoute).hostId, bot, itemNumber, itemEventId, initialTab, uid, ownerBotId, questionId),
          onSwitchChat: (chat: BotConversation) => this.switchBotChat(name, param as BotRoute, chat) })
      } else if (name === 'home-bot-catalog') {
        HomeBotCatalogPage({ service: this.client, route: param as BotCatalogRoute, scrollPosition: this.botScroll,
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          readChanges: this.readChanges,
          active: this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed &&
            this.visibleBotPage === (param as BotCatalogRoute).pageId,
          sharedNeedsYou: this.sharedNeedsYou, chatRefreshSignal: this.chatRefreshSignal,
          onRefreshCounts: (id: string) => this.itemCounts.refresh(id),
          onSelection: () => this.rememberPlace(),
          onBack: () => this.popPage(),
          onDetail: (routeName: string, routeParam: Object) => this.openDetail(routeName, routeParam) })
      } else if (name === 'agent-activity') {
        this.allActivity()
      } else if (name === 'artifacts') {
        ArtifactsPage({ service: this.client, hostId: this.hostId, wide: !this.compact(),
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          onBack: () => this.popPage() })
      } else if (name === 'tasks') {
        TasksPage({ service: this.client, hostId: this.hostId, wide: !this.compact(),
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          onBack: () => this.popPage() })
      } else if (name === 'bot-items') {
        BotDetailPage({ service: this.client, route: param as BotItemsRoute, wide: !this.compact(),
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          readChanges: this.readChanges,
          needsYouCount: this.sharedNeedsYou[(param as BotItemsRoute).hostId]?.[(param as BotItemsRoute).bot.id] ?? 0,
          onBadge: (epoch: number, asks: number, items: number) =>
            this.updateDetailCount(param as BotItemsRoute, epoch, asks, items),
          active: this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed &&
            this.visibleBotPage === (param as BotItemsRoute).pageId,
          refreshVersion: this.visibleBotPage === (param as BotItemsRoute).pageId ? this.itemVersion : 0,
          shownVersion: this.shown,
          onItemsChanged: () => this.itemCounts.refresh((param as BotItemsRoute).hostId),
          onAutomations: (bot: DesktopBot) => this.openDetail('automations',
            new HostToolsRoute((param as BotItemsRoute).hostId, bot.id, bot.name)),
          onCreateAutomation: () => this.createAutomationFromItems(param as BotItemsRoute),
          onHistory: (chat: BotConversation) => {
            const owner = param as BotItemsRoute;
            const host = this.client?.getHostSnapshot(owner.hostId);
            if (this.interactive() && this.countRoute === owner && owner.identity && host?.state === ConnectionState.Connected &&
              host.fault?.action !== 'pair' && pairingScope(host.profile) === owner.identity && (chat.closed || !chat.liveSessionId)) {
              this.openDetail('bot-chat', new BotRoute(owner.hostId, chat, owner.bot));
            }
          },
          onChat: (chat: BotConversation) => this.openBotItemChat(param as BotItemsRoute, chat),
          onBack: () => this.popPage() })
      } else if (name === 'bot-groups') {
        BotGroupsPage({ service: this.client, hostId: (param as HostToolsRoute).hostId,
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          active: this.isForeground && this.pageVisible && !this.locked && this.privacyAgreed &&
            this.topRoute === name && this.paths.getParamByIndex(this.paths.size() - 1) === param,
          entryMode: (param as HostToolsRoute).entryMode,
          initialGroupId: (param as HostToolsRoute).groupId,
          restoredGroup: (param as HostToolsRoute).restoredGroup,
          bindBack: (handler?: () => boolean) => { (param as HostToolsRoute).groupBack = handler; },
          onGroupChanged: (hostId: string, groupId: string) => this.refreshGroups(hostId, groupId),
          onSelection: (id: string) => this.groupSelected(param as HostToolsRoute, id),
          onBack: () => {
            // The revealed destination (or navbar) already refreshes through pageReturned.
            if (this.paths.getParamByIndex(this.paths.size() - 1) === param) this.popPage();
          } })
      } else if (name === 'automations') {
        AutomationsPage({ service: this.client, hostId: (param as HostToolsRoute).hostId,
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          initialBotId: (param as HostToolsRoute).initialBotId,
          initialBotName: (param as HostToolsRoute).initialBotName,
          onBack: () => this.popPage() })
      } else if (name === 'settings') {
        SettingsPage({ service: this.client, wide: !this.compact(), active: this.topRoute === 'settings',
          gestureBottom: this.metrics.gestureBottom ?? 0, keyboardVisible: this.metrics.keyboardVisible,
          onPairAgain: (id: string) => this.openPairing(id),
          expandedDesktop: this.expandedDesktop(), titleInset: this.rootTitleInset(),
          listWidth: this.listWidth(), listDivider: this.listDivider, mediumNavigation: this.mediumNavigation,
          onBack: () => this.popPage(), onDiagnostics: (id: string) => this.openDiagnostics(id) })
      } else if (this.compact()) {
        this.workspace(true)
      } else {
        DetailPlaceholder({ expandedDesktop: this.expandedDesktop() })
      }
    }.width('100%').height('100%').padding({ bottom:
      name === 'bot-groups' && !this.hasActiveGroupRoom ? this.metrics.bottomSafeArea : this.viewportBottom() })
      .backgroundColor(this.chromeColor(name))
  }

  @Builder
  desktopTitle() {
    Row() {
      Blank().layoutWeight(1).height('100%')
        .constraintSize({ maxHeight: DESKTOP_TITLE_MAX_HEIGHT })
        .onTouch((event: TouchEvent) => {
          if (event.type === TouchType.Down) {
            event.stopPropagation();
            this.windowSafeArea()?.startTitleMove();
          }
        })
        .gesture(TapGesture({ count: 2 }).onAction(() => {
          this.windowSafeArea()?.toggleTitleWindowSize();
        }))
    }
    .width('100%')
    .height(this.metrics.desktopTitle?.height ?? DESKTOP_TITLE_FALLBACK_HEIGHT)
    .alignItems(VerticalAlign.Top)
    .padding({ left: DESKTOP_TITLE_GUTTER, right: this.metrics.desktopTitle?.rightInset ?? DESKTOP_TITLE_FALLBACK_RIGHT_INSET })
    .backgroundColor(Color.Transparent)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  navigationRail() {
    Column() {
      Column({ space: 4 }) {
        Scroll() {
          Column({ space: 4 }) {
            ForEach(resolveRailTabs(this.tabOrder(), parseHiddenTabs(this.tabOrderRaw)), (tabId: BottomTabId) => {
              this.sideNavButton(this.tabTitle(tabId), tabId, this.tabGlyph(tabId), this.tabSelectedGlyph(tabId))
            }, (tabId: BottomTabId) => tabId)
          }.width('100%')
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
        this.sideNavButton($r('app.string.nav_settings'), 'settings', $r('app.media.ui_settings'), $r('app.media.ui_settings'))
      }.width('100%').height('100%').padding({ top: 8, left: 5, right: 5, bottom: 8 })
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: 0.5, color: $r('app.color.orca_outline') })
        .borderRadius(RADIUS.floating).clip(true)
        .shadow(surfaceShadow('navBar', this.theme === 'dark'))
    }.width(RAIL_WIDTH).height('100%')
      .padding({ top: this.railMargin(), left: 8, right: 8, bottom: this.railMargin() + this.metrics.bottomSafeArea })
  }

  @Builder
  contentPanes() {
    Row() {
      if (this.clientReady && this.client) {
        if (!this.compact()) {
          this.wideList()
          if (wideLayout(this.section, this.topRoute) === 'list') {
            this.listDivider()
          }
        }
        Column() {
          if (wideLayout(this.section, this.topRoute) === 'full') {
            this.mediumNavigation()
          }
          Navigation(this.paths) {
            this.nativeRoot()
          }
          .hideTitleBar(true).mode(NavigationMode.Stack)
          .navDestination(this.destination).width('100%').layoutWeight(1)
          .onVisibleAreaChange([0], (visible: boolean) => {
            this.preloadVisible = visible;
            this.syncPreload();
            if (visible && this.interactive()) launchTiming.visible();
          })
          .onNavBarStateChange(visible => {
            if (visible) {
              this.pageReturned();
            }
          })
        }.height('100%').layoutWeight(1)
      } else {
        Notice({ title: this.clientFailed ? localized($r('app.string.home_hosts_failed')) : localized($r('app.string.home_hosts_loading')),
          detail: this.clientFailed ? (OrcaClientService.openFailure ?
            friendlyError(OrcaClientService.openFailure, localized($r('app.string.home_hosts_failed_hint'))) :
            localized($r('app.string.home_hosts_failed_hint'))) : '' })
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  pageBody() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row() {
        if (this.showRail()) {
          this.navigationRail()
        }
        Column() {
          if (this.metrics.desktopTitle) {
            if (this.needsFullTitle()) {
              // Reserve the same row for the full-width drag target below.
              Row().width('100%').height(this.metrics.desktopTitle.height)
            } else {
              this.desktopTitle()
            }
          }
          this.contentPanes()
        }.layoutWeight(1).height('100%')
      }.width('100%').height('100%')
      if (this.sessionDrawerOpen && !this.compact()) {
        // The rail, list and divider live outside the destination's hit-test area.
        Column().height('100%')
          .width((this.showRail() ? RAIL_WIDTH : 0) +
            (wideLayout(this.section, this.topRoute) === 'list' ? this.listWidth() + LIST_DIVIDER_WIDTH : 0))
          .backgroundColor(this.theme === 'dark' ? 'rgba(0, 0, 0, 0.52)' : 'rgba(0, 0, 0, 0.24)')
          .hitTestBehavior(HitTestMode.Block)
          .onClick(() => this.sessionRoute?.dismissTabs?.())
      }
      if (this.needsFullTitle()) {
        // The first button starts 1 vp below this strip, including on short windows.
        this.desktopTitle()
      }
    }.width('100%').layoutWeight(1)
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) this.client?.notifyUserInteraction();
      // Child menus and sheets on the feed may not have a route of their own.
      if (event.type === TouchType.Down && this.launch && this.interactive() &&
        (!this.launch.decided || (this.pendingLaunch && !this.launchPreview))) {
        this.navigationRequest++;
        this.launch.cancel();
      }
    })
    .bindSheet($$this.workspaceStartOpen, this.workspaceStartSheet(), {
      title: { title: localized($r('app.string.ws_new')) }, height: SheetSize.LARGE, showClose: true,
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.workspaceDraft.busy) action.dismiss();
      },
      onDisappear: () => { this.workspaceRequest++; },
      blurStyle: surfaceSheetBlurStyle(), backgroundColor: surfaceSheetBackground(this.theme === 'dark')
    })
    .bindSheet($$this.diagnosticsOpen, this.diagnosticsContent(), {
      title: { title: $r('app.string.aux_diagnostics_title') },
      height: SheetSize.LARGE, showClose: true,
      onDisappear: () => {
        const hostId = this.pairAfterDiagnostics;
        this.pairAfterDiagnostics = '';
        if (hostId && !this.diagnosticsOpen) this.openPairing(hostId);
      },
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark')
    })
  }

  @Builder
  agentFeedback() {
    if (this.agentProblem) {
      Notice({ title: this.agentProblem, action: localized($r('app.string.action_close')), onAction: () => this.agentProblem = '' })
        .constraintSize({ maxWidth: 460 }).backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.surface)
    } else if (this.agentNotices.length) {
      ForEach(this.agentNotices.slice(0, 1), (notice: AgentNotice) => {
        AgentNoticeBanner({ notice,
          onOpen: (target: AgentNotice) => this.openAgent(target, undefined, target.time, true),
          onDismiss: (target: AgentNotice) => this.agentFeed?.dismiss(target.key)
        })
      }, (notice: AgentNotice) => notice.key)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row() {
        if (this.expandedDesktop()) {
          Column().width(this.desktopDetailStart()).height('100%').backgroundColor($r('app.color.orca_grouped'))
        }
      }.width('100%').height('100%').backgroundColor(this.chromeColor()).hitTestBehavior(HitTestMode.None)
        .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM,
          SafeAreaEdge.START, SafeAreaEdge.END])
      Column() {
        this.pageBody()
      }.width('100%').height('100%').padding({ top: this.contentTopInset(),
        left: this.metrics.left, right: this.metrics.right })
        // Sheets are keyed by their host node. Keep More separate from diagnostics and pairing.
        .bindSheet($$this.moreOpen, this.moreSheet(), {
          height: SheetSize.LARGE, showClose: false, dragBar: false,
          preferType: SheetType.BOTTOM, blurStyle: surfaceSheetBlurStyle(),
          backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
          onWillDismiss: (action: DismissSheetAction) => this.dismissMore(action)
        })
      if (!this.sessionDrawerOpen && this.canShowFeedback() && (this.agentProblem || this.agentNotices.length)) {
        Column() {
          this.agentFeedback()
        }.width('100%').constraintSize({ maxWidth: Math.min(460, Math.max(0, this.metrics.width - 24)) })
          .margin({ top: this.feedbackTopOffset(), left: this.metrics.left + 12, right: this.metrics.right + 12 })
      }
      if (this.privacyChecked && !this.privacyAgreed) {
        PrivacyConsentPage({ bottomSafeArea: this.metrics.bottomSafeArea,
          topSafeArea: Math.max(this.metrics.top, this.metrics.desktopTitle?.height ?? 0),
          onAgree: () => this.acceptPrivacy(), onDecline: () => this.declinePrivacy() })
      }
      if (this.locked && this.appLock) {
        AppLockPage({ appLock: this.appLock, onUnlocked: () => this.unlockCompleted() })
      }
    }
    .width('100%').height('100%')
    .onSizeChange(() => this.windowSafeArea()?.contentResized())
    .bindSheet($$this.sheetOpen, this.pairingContent(), {
      title: { title: localized($r('app.string.home_pair_computer')) },
      showClose: true,
      preferType: this.pairingPreferType(),
      detents: this.pairingSheetDetents(),
      height: this.pairingSheetSize(),
      width: this.pairingSheetWidthOption(),
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.pairing) {
          action.dismiss();
        }
      },
      onDisappear: () => {
        this.pairingSeed = '';
        this.replaceHostId = '';
        this.receivePairing();
        this.pageReturned();
      }
    })
  }
}

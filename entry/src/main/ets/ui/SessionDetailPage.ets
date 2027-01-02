import { RecoveryStage } from '../session/RecoveryMetrics';
import { pairingScope } from '../storage/EncryptedSnapshotCache';
import { OrcaClientService } from '../app/OrcaClientService';
import { ViewedPane, VisibleTail } from '../app/ViewedActivity';
import { AgentLaunchDraft, AgentLaunchSheet } from './AgentLaunchSheet';
import { AgentHistorySheet } from './AgentHistorySheet';
import { AGENT_HISTORY, REVEAL_AGENT_SESSION } from '../rpc/AgentHistory';
import { PHONE_DELETE, PHONE_RESTART_RESUME, chatDeleteRefusal } from '../rpc/AgentSessionExtras';
import { AgentActivityRow, agentMonitoring, agentWorking, sessionIdForPane } from '../rpc/AgentActivity';
import { BOTS_ITEMS, formatRelativeTime } from '../rpc/BotRpc';
import {
  BROWSER_FLOATING_WORKSPACE, BROWSER_HISTORY, BROWSER_PAGE_PROMPTS, BROWSER_SCREENCAST, BROWSER_STOP
} from '../rpc/BrowserProtocol';
import { Repo, RepoList, RuntimeRpc, SessionTab, SessionTabs, SessionTabsEvent, Worktree } from '../rpc/RuntimeRpc';
import { TERMINAL_CREATE_REPLAY } from '../rpc/TerminalStream';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { ChatPane } from './ChatPane';
import { BrowserPane } from './BrowserPane';
import { CenteredLoadingState, ConnectionBanner, Notice, actionFocus } from './Chrome';
import { DetailHeader, HeaderQuickAction } from './DetailHeader';
import { IconButton, UiIcon } from './IconControls';
import {
  drawerFiles, drawerGit, drawerReadKey, drawerSubtitle, DrawerTabRow, drawerTabRows, drawerTabState, drawerTitle,
  DrawerWorkspace
} from './models/SessionDrawer';
import {
  isGenericSessionTitle, sessionHeaderSubtitle, sessionHeaderTitle, sessionProjectName
} from './models/SessionHeader';
import { HarnessIcon, resolveHarnessKind } from './primitives/HarnessIcon';
import { MonitoringWaveIcon, SemanticStatusDot, UnreadDotBadge, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { agentSemanticStatus } from './models/Batch1Polish';
import { BotDrawerTabsFab } from './BotDrawerTabsSection';
import { NewTabSheet } from './NewTabSheet';
import { drawerScrollBottomPadding, safeGestureInset, tabBadgeText } from './models/DrawerTabs';
import { ChatDraft, detailKey, DisclosureState, Drafts, SessionSelection } from './models/DetailState';
import { sessionTabForPane, viewedTabPane } from './models/ChatActions';
import { historyWorkspacePath } from './models/AgentHistoryRows';
import { publishedSession } from './models/LaunchPlace';
import { worktreeTitle } from './models/RecentWorktrees';
import { ConnectionDisplay, connectionLabel, friendlyError, hostConnectionDisplay, resolveConnectionDisplay, sendError } from './models/Presentation';
import {
  hasAuthoritativeTabRead, isPublishedTabSnapshot, missingSessionMethod, normalizeTabName, otherTerminalTabs, publishedTab,
  reconcilePublishedTabs, SESSION_NAME_LIMIT, TabAction, tabActionKey, tabActionObserved, tabActionUnavailable,
  TERMINAL_CLOSE_TARGET, TERMINAL_NAME_LIMIT
} from './models/SessionManagement';
import { buildSessionMenu, SessionMenuGroup, SessionMenuItem } from './models/SessionMenu';
import { closableCompletedTabs, publishedTabCount } from './models/OfficialParity';
import { TerminalPane } from './TerminalPane';
import { WorkspaceTools } from './WorkspaceTools';
import { workspacePath, workspaceReference } from '../rpc/WorkspaceRpc';
import { resolveWorkspaceDiffPath, resolveWorkspaceFileLink } from './models/ChatMarkdown';
import { localized, localizedArgs } from './models/Localized';
import { AGENT_VIEW_PREFERENCE_KEY, parseAgentViewPreference } from './models/Batch3aModels';
import { PANEL_MS, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, motionAnimateParam } from './theme/Motion';
import {
  resolveSurfaceMaterialForPreference, surfaceBlurOptions, surfaceBlurStyle, surfaceBorder, surfaceShadow
} from './theme/SurfaceMaterial';
import { NAV_SUBTITLE, NAV_TITLE, lineHeightFp } from './theme/Typography';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS, SCREEN_INSET, SPACING } from './theme/Theme';

interface SessionView {
  kind: string;
  target: string;
  key: string;
}

function typeLabel(tab: SessionTab): string {
  if (tab.sessionId) {
    return tab.terminal ? localized($r('app.string.session_tab_agent_terminal')) : 'Agent';
  }
  switch (tab.type) {
    case 'terminal': return localized($r('app.string.session_tab_terminal'));
    case 'file':
    case 'markdown': return localized($r('app.string.session_tab_file'));
    case 'browser': return localized($r('app.string.session_tab_page'));
    default: return localized($r('app.string.session_tab_label'));
  }
}

function tabState(tab: SessionTab): string {
  switch (drawerTabState(tab)) {
    case 'interrupted': return localized($r('app.string.session_state_interrupted'));
    case 'permission': return localized($r('app.string.agent_status_permission'));
    case 'monitoring': return localized($r('app.string.agent_status_monitoring'));
    case 'working': return localized($r('app.string.session_state_working'));
    case 'waiting': return localized($r('app.string.agent_status_waiting'));
    case 'blocked': return localized($r('app.string.session_state_blocked'));
    case 'done': return localized($r('app.string.session_state_done'));
    case 'ready': return localized($r('app.string.session_state_ready'));
    case 'error':
    case 'failed': return localized($r('app.string.session_state_failed'));
    case 'pending-handle': return localized($r('app.string.session_state_pending_terminal'));
    default: return tab.isActive ? localized($r('app.string.session_state_active_desktop')) : localized($r('app.string.session_state_idle'));
  }
}

function tabAgent(tab: SessionTab): string {
  return tab.agent ?? tab.agentStatus?.agentType ?? tab.launchAgent ?? '';
}

function tabTitle(tab: SessionTab): string {
  return tab.customTitle || tab.title || typeLabel(tab);
}

@Component
export struct SessionDetailPage {
  @Prop gestureInset: number = 0;
  @Require service?: OrcaClientService = undefined;
  @Require worktree?: Worktree = undefined;
  @Prop hostId: string = '';
  @Require selection: SessionSelection = new SessionSelection();
  @Require drafts: Drafts = new Drafts();
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop showBack: boolean = true;
  @Prop launchOnOpen: boolean = false;
  @Prop targetPane: string = '';
  @Prop openUnread: boolean = false;
  @Prop createdSessionId: string = '';
  @Prop createdAgent: string = '';
  @Prop restoredSessionId: string = '';
  @Prop activityRows: AgentActivityRow[] = [];
  restoredTabs?: SessionTabs;
  isCurrentRoute: () => boolean = () => false;
  bindVisibility?: (handler?: (shown: boolean) => void) => void;
  bindDrawer?: (dismiss?: () => void) => void;
  workspaceChoices: (epoch: number) => DrawerWorkspace[] = () => [];
  onWorkspace: (epoch: number, choice: DrawerWorkspace) => boolean = () => false;
  @State private otherWorkspaces: DrawerWorkspace[] = [];
  @State private present: boolean = false;
  onSelection: (id: string) => void = () => {};
  onRestoreMissing: () => void = () => {};
  onBack: () => void = () => {};
  onView?: (view?: ViewedPane) => void;
  private pane?: ViewedPane;
  private visibleView?: SessionView;
  private paneView?: SessionView;
  onOpenItem: (itemNumber?: number, itemEventId?: string, uid?: string, ownerBotId?: string,
    questionId?: string) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private hostName: string = '';
  @State private transport?: TransportType = undefined;
  @State private connectionDisplay: ConnectionDisplay = resolveConnectionDisplay({ state: ConnectionState.Idle });
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @State @Watch('drawerChanged') private tabsOpen: boolean = false;
  @State private drawerRepo?: Repo = undefined;
  @State private projectRepo?: Repo = undefined;
  private repoScope: string = '';
  @State private chatFirstMessageTitle: string = '';
  private chatTitleSessionId: string = '';
  @State private checksAvailable: boolean = false;
  private checksScope = '';
  @State @Watch('publishView') private launchOpen: boolean = false;
  @State private launchDraft: AgentLaunchDraft = new AgentLaunchDraft();
  @State private agentOpen: boolean = false;
  @State private launchAgent: string = '';
  @State private launchAutoSubmit: boolean = false;
  @State @Watch('refreshDrawerRows') private publishedTabs: SessionTab[] = [];
  @State private drawerRows: DrawerTabRow[] = [];
  private drawerReads = new Map<string, number>();
  private selectionVersion = 0;
  @State private missingTarget: boolean = false;
  @State private activeDraft: ChatDraft = new ChatDraft();
  @State private tabs: SessionTab[] = [];
  @State private selectedId: string = '';
  @State private selected?: SessionTab = undefined;
  @State private views: SessionView[] = [];
  @State private mode: string = 'chat';
  @StorageProp(AGENT_VIEW_PREFERENCE_KEY) private defaultAgentView: string = 'chat';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private connectionEpoch: number = 0;
  @State private terminalBusy: boolean = false;
  @State private terminalCreateId: string = '';
  @State private terminalProblem: string = '';
  @State private browserBusy: boolean = false;
  @State private browserProblem: string = '';
  @State private browserCreateUnavailable: boolean = false;
  @State private secondaryTerminal: string = '';
  @State private wideTerminalArea: boolean = false;
  @State private capabilities?: string[] = undefined;
  @State private capabilitiesFailed: boolean = false;
  @State private tabsReady: boolean = false;
  @State private unavailableWrites: string[] = [];
  @State private tabAction: TabAction = 'rename';
  @State private tabActionTarget?: SessionTab = undefined;
  @State private tabActionEpoch: number = 0;
  private tabActionScope: string = '';
  @State private tabActionBusy: boolean = false;
  @State private tabActionCheck: boolean = false;
  @State private tabActionProblem: string = '';
  @State private completedProblem: string = '';
  @State private tabName: string = '';
  @State private commandMenuRequest: number = 0;
  @State @Watch('publishView') private detailSheetOpen: boolean = false;
  @State private detailSheet: string = 'workspace';
  @State private toolsMode: string = 'files';
  private canCloseFiles: () => boolean = () => true;
  @State private requestedDiff: string = '';
  private submittedTabName: string | null = null;
  private capabilityRequest = 0;
  private desiredTerminalTab = '';
  private desiredBrowserPage = '';
  private browserFocusRequest = 0;
  private browserFocusTimer = -1;
  private visible = false;
  private startedEpoch = 0;
  private stopObserving?: () => void;
  private stream?: SessionSubscription;
  private generation = 0;
  private epoch = '';
  private version = -1;
  private launchSuggested = false;
  private seekingPane = '';
  private created?: SessionTab;
  private identity = '';
  private previewSession = '';
  private exactSession = '';
  private publishedChats = false;
  private defaultModeApplied = false;

  aboutToAppear(): void {
    this.visible = true;
    this.identity = pairingScope(this.service?.getHostSnapshot?.(this.hostId)?.profile);
    this.selectedId = this.selection.tabId;
    this.mode = this.selection.tabId ? this.selection.mode :
      (parseAgentViewPreference(this.defaultAgentView) === 'tui' ? 'terminal' : 'chat');
    this.defaultModeApplied = !this.selection.tabId;
    this.seekingPane = this.targetPane;
    this.exactSession = this.restoredSessionId || (this.seekingPane ? sessionIdForPane(this.seekingPane) : '');
    if (this.exactSession && this.restoredTabs) {
      this.applyTabSnapshot(this.restoredTabs);
    } else if (this.createdSessionId) {
      this.adoptCreatedSession();
    } else if (!this.exactSession || this.seekingPane) {
      this.restoreChatPreview();
    }
    this.bindVisibility?.((shown: boolean) => this.updatePresence(shown));
    this.stopObserving = this.service!.observeHosts(() => this.ensureTabs());
  }

  private isChatOpenUnread(sessionId: string): boolean {
    if (this.selected?.sessionId === sessionId && this.selected?.unread === true) {
      return true;
    }
    const targetSession = this.targetPane ? sessionIdForPane(this.targetPane) : '';
    if (this.openUnread && (!targetSession || targetSession === sessionId)) {
      return true;
    }
    return this.activityRows.some(row =>
      row.hostId === this.hostId &&
      row.worktreeId === (this.worktree?.id ?? '') &&
      sessionIdForPane(row.paneKey) === sessionId &&
      row.paneUnread === true
    );
  }

  private adoptCreatedSession(): void {
    const created: SessionTab = { id: this.createdSessionId, type: 'agent-session',
      title: localized($r('app.string.session_new_title')), isActive: true,
      sessionId: this.createdSessionId, agent: this.createdAgent };
    this.created = created;
    this.select(created, 'chat');
  }

  private restoreChatPreview(): void {
    const target = this.seekingPane ? sessionIdForPane(this.seekingPane) : '';
    if (this.launchOnOpen || this.mode !== 'chat' || (this.seekingPane && !target)) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    if (host?.fault?.action === 'pair') return;
    const page = this.service!.chatTails.localPreview(this.hostId, pairingScope(host?.profile), target,
      this.worktree!.id, this.selectedId);
    if (!page && target) {
      const identity = pairingScope(host?.profile);
      this.service!.chatTails.hydrate(this.hostId, identity, target).then(hit => {
        if (hit?.location && this.visible && this.identity === identity && !this.publishedChats &&
          !this.views.length && this.seekingPane && sessionIdForPane(this.seekingPane) === target &&
          hit.location.worktreeId === this.worktree?.id && (!this.selectedId || hit.location.tabId === this.selectedId)) {
          this.applyChatPreview(hit.sessionId, hit.location.tabId, identity, true);
        }
      });
    }
    if (page?.location) {
      this.selectedId = page.location.tabId;
      this.previewSession = page.sessionId;
      if (target) this.exactSession = target;
      this.activeDraft = this.drafts.chat(this.hostId, page.sessionId, pairingScope(host?.profile));
      this.views = [{ kind: 'chat', target: page.sessionId, key: JSON.stringify([this.selectedId, 'chat', page.sessionId]) }];
    }
  }

  private applyChatPreview(session: string, tab: string, identity: string, exact: boolean): void {
    this.selectedId = tab;
    this.previewSession = session;
    if (exact) this.exactSession = session;
    this.activeDraft = this.drafts.chat(this.hostId, session, identity);
    this.views = [{ kind: 'chat', target: session, key: JSON.stringify([tab, 'chat', session]) }];
  }

  private updatePresence(shown: boolean): void {
    const active = shown && this.visible && this.isCurrentRoute();
    if (active === this.present) return;
    this.present = active;
    if (active) {
      this.ensureTabs();
      return;
    }
    this.capabilityRequest++;
    this.startedEpoch = 0;
    this.tabsReady = false;
    this.tabsOpen = false;
    this.loading = false;
    this.stopTabs();
    this.cancelBrowserFocus();
    this.pane = undefined;
    this.publishView();
  }

  private ensureTabs(): void {
    const host = this.service!.getHostSnapshot(this.hostId);
    const identity = pairingScope(host?.profile);
    if (this.identity !== identity || this.connectionEpoch !== host?.connectionEpoch) {
      this.drawerReads = new Map<string, number>();
      this.checksScope = '';
      this.checksAvailable = false;
      this.drawerRepo = undefined;
      this.projectRepo = undefined;
      this.repoScope = '';
      this.otherWorkspaces = [];
    }
    if (this.identity && this.identity !== identity) {
      this.tabsReady = false;
      this.tabsClosed();
      this.views = [];
      this.tabs = [];
      this.publishedTabs = [];
      this.selected = undefined;
      this.previewSession = '';
      this.startedEpoch = 0;
      this.stopTabs();
    }
    this.identity = identity;
    this.state = host?.state ?? ConnectionState.Idle;
    this.hostName = host?.profile.name ?? '';
    this.transport = host?.connectionTransport;
    const nextDisplay = hostConnectionDisplay(host);
    if (nextDisplay.phase !== this.connectionDisplay.phase ||
      nextDisplay.title !== this.connectionDisplay.title ||
      nextDisplay.detail !== this.connectionDisplay.detail ||
      nextDisplay.showAction !== this.connectionDisplay.showAction ||
      nextDisplay.actionLabel !== this.connectionDisplay.actionLabel) {
      this.connectionDisplay = nextDisplay;
    }
    if (!host || host.fault?.action === 'pair') {
      this.views = [];
      this.tabs = [];
      this.previewSession = '';
    }
    if (this.connectionEpoch !== host?.connectionEpoch || this.state !== ConnectionState.Connected) {
      this.selectionVersion++;
      this.tabsReady = false;
      this.tabsClosed();
    }
    this.connectionEpoch = host?.connectionEpoch ?? 0;
    if (!this.visible || !this.isCurrentRoute()) {
      this.updatePresence(false);
      return;
    }
    this.present = true;
    if (this.state === ConnectionState.Connected) {
      this.resolveProjectRepo();
      if (this.launchOnOpen && !this.createdSessionId && !this.launchSuggested && this.canLaunch()) {
        this.launchSuggested = true;
        this.openNewTab();
      }
      if (this.startedEpoch !== this.connectionEpoch) {
        this.capabilities = undefined;
        this.unavailableWrites = [];
        this.browserCreateUnavailable = false;
        this.readCapabilities();
        this.loadTabs();
      }
    } else {
      this.startedEpoch = 0;
      this.stopTabs();
      this.cancelBrowserFocus();
      this.pane = undefined;
      this.tabsReady = false;
      this.publishView();
      this.loading = false;
    }
  }

  private async readCapabilities(): Promise<void> {
    const request = ++this.capabilityRequest;
    const hostId = this.hostId;
    const epoch = this.connectionEpoch;
    this.capabilitiesFailed = false;
    try {
      if (!this.connectedTo(hostId, epoch)) return;
      const rpc = this.service!.rpcFor(hostId);
      const status = await rpc.status();
      if (request === this.capabilityRequest && this.connectedTo(hostId, epoch) && this.service!.rpcFor(hostId) === rpc) {
        this.capabilities = status.capabilities ?? [];
      }
    } catch (_) {
      if (request === this.capabilityRequest && this.connectedTo(hostId, epoch)) {
        this.capabilitiesFailed = true;
      }
    }
  }

  private connectedTo(hostId: string, epoch: number): boolean {
    const host = this.service!.getHostSnapshot(hostId);
    return this.visible && hostId === this.hostId && host?.state === ConnectionState.Connected &&
      host.connectionEpoch === epoch && host.fault?.action !== 'pair' && !!this.identity &&
      pairingScope(host.profile) === this.identity;
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.bindDrawer?.();
    this.bindVisibility?.();
    this.selectionVersion++;
    this.publishView();
    this.stopObserving?.();
    this.stopTabs();
    this.cancelBrowserFocus();
  }

  private stopTabs(): void {
    this.generation++;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private refresh(): void {
    if (this.state === ConnectionState.Connected) {
      this.readCapabilities();
      this.loadTabs();
    } else {
      this.service!.connect(this.hostId).catch(() => {});
    }
  }

  private async loadTabs(): Promise<void> {
    if (!this.present || !this.isCurrentRoute() || this.state !== ConnectionState.Connected) return;
    const host = this.hostId;
    const epoch = this.connectionEpoch;
    if (!this.connectedTo(host, epoch)) return;
    this.stopTabs();
    this.startedEpoch = this.connectionEpoch;
    const generation = this.generation;
    const worktree = 'id:' + this.worktree!.id;
    let bound: RuntimeRpc | undefined;
    const current = (): boolean => {
      if (generation !== this.generation || !this.present || !this.isCurrentRoute() ||
        !this.connectedTo(host, epoch) || 'id:' + this.worktree?.id !== worktree) return false;
      try {
        return !bound || this.service!.rpcFor(host) === bound;
      } catch {
        return false;
      }
    };
    this.epoch = '';
    this.version = -1;
    this.tabsReady = false;
    this.publishView();
    this.loading = this.views.length === 0;
    this.problem = '';
    let received = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      bound = rpc;
      try {
        this.stream = rpc.subscribeTabs(worktree, (event, error) => {
          if (!current()) {
            return;
          }
          if (error || event?.type === 'end') {
            this.tabsReady = false;
            this.publishView();
            this.problem = error ? friendlyError(error, localized($r('app.string.session_sync_tabs_failed'))) :
              localized($r('app.string.session_sync_ended'));
          } else if (event && isPublishedTabSnapshot(event)) {
            received = true;
            this.applyTabs(event);
            this.loading = false;
            this.problem = '';
          }
        });
      } catch (error) {
        this.problem = friendlyError(error as Error, localized($r('app.string.session_sync_tabs_failed')));
      }
      if (!current()) return;
      const snapshot = await rpc.listTabs(worktree);
      if (current() && !received) {
        if (isPublishedTabSnapshot(snapshot)) {
          this.applyTabSnapshot(snapshot);
        } else if (this.exactSession && !this.views.length) {
          this.missingSession();
        }
      }
    } catch (error) {
      if (current() && !received) {
        this.problem = friendlyError(error as Error, localized($r('app.string.session_read_tabs_failed')));
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private applyTabSnapshot(snapshot: SessionTabs): void {
    this.applyTabs({
      type: 'snapshot', worktree: snapshot.worktree, publicationEpoch: snapshot.publicationEpoch,
      snapshotVersion: snapshot.snapshotVersion,
      activeTabId: snapshot.activeTabId, tabs: snapshot.tabs, agentSessionsUnverifiable: snapshot.agentSessionsUnverifiable,
      clientHostedPagesUnreconciled: snapshot.clientHostedPagesUnreconciled
    });
  }

  private missingSession(listReady: boolean = false): void {
    this.missingTarget = true;
    this.tabsReady = listReady;
    if (!listReady) this.publishedChats = false;
    this.selected = undefined;
    this.views = [];
    this.onView?.();
    this.onRestoreMissing();
  }

  private applyTabs(event: SessionTabsEvent): void {
    if (event.worktree && event.worktree !== this.worktree!.id && event.worktree !== 'id:' + this.worktree!.id) {
      return;
    }
    const epoch = event.publicationEpoch ?? '';
    const version = event.snapshotVersion ?? 0;
    if (epoch === this.epoch && version < this.version) {
      return;
    }
    this.epoch = epoch;
    this.version = version;
    if (event.agentSessionsUnverifiable && (this.exactSession || this.views[0]?.kind === 'chat')) {
      this.tabsReady = false;
      this.publishedChats = false;
      this.publishView();
      return;
    }
    if (this.present && this.stream) this.service?.diagnosticsFor?.(this.hostId).markRecovery(RecoveryStage.TabsReady);
    this.publishedTabs = (event.tabs ?? []).filter(tab => !tab.closed && (!tab.worktreeId ||
      tab.worktreeId === this.worktree!.id || tab.worktreeId === 'id:' + this.worktree!.id));
    this.tabs = reconcilePublishedTabs(event, this.tabs).filter(tab => !tab.closed && (!tab.worktreeId ||
      tab.worktreeId === this.worktree!.id || tab.worktreeId === 'id:' + this.worktree!.id));
    this.publishedChats = !!epoch && !event.agentSessionsUnverifiable && !this.worktree?.isArchived;
    // Keep following the verified session, never the active or first tab of a later snapshot.
    if (this.exactSession) {
      const target = publishedSession(event, this.worktree!.id, this.exactSession);
      if (!target) {
        // Closing an exact target leaves the other published tabs available for explicit selection.
        // Never auto-open another chat or accept an ambiguous match.
        this.missingSession(!!event.worktree && !!epoch &&
          !this.publishedTabs.some(tab => tab.sessionId === this.exactSession));
        return;
      }
      this.tabsReady = true;
      this.missingTarget = false;
      this.select(target, 'chat');
      return;
    }
    if (this.previewSession && !event.agentSessionsUnverifiable) {
      if (!this.tabs.some(tab => tab.sessionId === this.previewSession)) {
        this.service!.chatTails.remove(this.hostId, this.previewSession);
        this.views = [];
      }
      this.previewSession = '';
    }
    if (this.secondaryTerminal && !otherTerminalTabs(this.tabs, '').some(tab => tab.terminal === this.secondaryTerminal)) {
      this.secondaryTerminal = '';
    }
    this.tabsReady = true;
    if (this.seekingPane) {
      const target = sessionTabForPane(this.tabs, this.seekingPane);
      this.missingTarget = !target;
      if (target) {
        this.select(target, sessionIdForPane(this.seekingPane) ? 'chat' : 'terminal');
      } else {
        this.onView?.();
      }
      return;
    }
    if (this.created) {
      const target = this.tabs.find(tab => tab.sessionId === this.created?.sessionId);
      this.select(target ?? this.created, 'chat');
      if (target) {
        this.created = undefined;
      }
      return;
    }
    if (this.desiredBrowserPage && this.focusBrowserPage()) {
      return;
    }
    if (this.desiredTerminalTab) {
      const terminal = this.tabs.find(tab => tab.id === this.desiredTerminalTab ||
        tab.parentTabId === this.desiredTerminalTab);
      if (terminal) {
        this.select(terminal, 'terminal');
        if (terminal.terminal) {
          this.desiredTerminalTab = '';
        }
        return;
      }
    }
    const next = this.tabs.find(tab => tab.id === this.selectedId) ??
      this.tabs.find(tab => tab.id === event.activeTabId) ??
      this.tabs.find(tab => tab.isActive) ?? this.tabs[0];
    this.select(next);
  }

  private targetReady(): void {
    if (this.seekingPane && this.selected && sessionTabForPane(this.tabs, this.seekingPane)?.id === this.selected.id) {
      this.seekingPane = '';
    }
  }

  private createdSession(sessionId: string, agent: string): void {
    this.cancelBrowserFocus();
    this.seekingPane = '';
    this.missingTarget = false;
    const published = this.tabs.find(tab => tab.sessionId === sessionId);
    this.created = published ? undefined : { id: sessionId, type: 'agent-session', title: localized($r('app.string.session_new_title')), isActive: true,
      sessionId, agent };
    this.select(published ?? this.created, 'chat');
    this.tabsClosed();
    this.loadTabs();
  }

  private canLaunch(): boolean {
    return this.state === ConnectionState.Connected && this.worktree?.isArchived !== true;
  }

  private browserSupport(): string {
    if (!this.capabilities) {
      return this.capabilitiesFailed ? localized($r('app.string.browser_caps_refresh')) : localized($r('app.string.browser_caps_checking'));
    }
    return this.capabilities.includes(BROWSER_SCREENCAST) ? '' : localized($r('app.string.browser_unsupported'));
  }

  private browserViewReason(): string {
    if (!this.tabsReady) {
      return localized($r('app.string.browser_wait_tabs'));
    }
    if (this.selected?.clientHost || this.selected?.placement?.kind === 'client') {
      return localized($r('app.string.browser_other_desktop'));
    }
    return this.browserSupport() || (this.selected?.browserPageId ? '' : localized($r('app.string.browser_missing_id')));
  }

  private canCreateBrowser(): boolean {
    return this.canLaunch() && !this.browserSupport() && !this.browserCreateUnavailable &&
      (this.worktree?.id !== 'global-floating-terminal' || this.capabilities?.includes(BROWSER_FLOATING_WORKSPACE) === true);
  }

  private cancelBrowserFocus(): void {
    this.browserFocusRequest++;
    this.desiredBrowserPage = '';
    clearTimeout(this.browserFocusTimer);
  }

  private focusBrowserPage(): boolean {
    const tab = this.tabs.find(row => row.type === 'browser' && row.browserPageId === this.desiredBrowserPage);
    if (!tab) {
      return false;
    }
    this.cancelBrowserFocus();
    this.browserProblem = '';
    this.select(tab, 'browser');
    this.tabsOpen = false;
    return true;
  }

  private async createBrowser(): Promise<void> {
    if (!this.canCreateBrowser() || this.creationBusy()) {
      return;
    }
    this.cancelBrowserFocus();
    const request = this.browserFocusRequest;
    const selection = this.selectionVersion;
    const host = this.hostId;
    const worktree = this.worktree!.id;
    const epoch = this.connectionEpoch;
    const sameWorkspace = (): boolean => this.visible && worktree === this.worktree?.id && host === this.hostId;
    const current = (): boolean => sameWorkspace() && selection === this.selectionVersion &&
      request === this.browserFocusRequest && this.connectedTo(host, epoch);
    this.browserBusy = true;
    this.browserProblem = '';
    try {
      const page = await this.service!.rpcFor(host).browser.createTab(worktree, epoch);
      if (current()) {
        this.seekingPane = '';
        this.created = undefined;
        this.desiredTerminalTab = '';
        this.missingTarget = false;
        this.exactSession = '';
        this.desiredBrowserPage = page;
        if (!this.focusBrowserPage()) {
          this.browserFocusTimer = setTimeout(() => {
            if (current()) {
              this.cancelBrowserFocus();
              this.browserProblem = localized($r('app.string.browser_created'));
            }
          }, 12000);
          this.loadTabs();
        }
      }
    } catch (error) {
      if (current()) {
        this.browserCreateUnavailable = missingSessionMethod(error as Error);
        this.browserProblem = this.browserCreateUnavailable ? localized($r('app.string.browser_update_desktop')) :
          sendError(error as Error, localized($r('app.string.browser_unconfirmed_create')));
        this.loadTabs();
      }
    } finally {
      if (sameWorkspace()) {
        this.browserBusy = false;
      }
    }
  }

  private openTools(mode: string, path: string = ''): void {
    const relative = path ? (mode === 'git' && this.worktree?.path ?
      resolveWorkspaceDiffPath(path, this.worktree.path) : workspacePath(path)) : '';
    if (path && !relative) {
      return;
    }
    this.toolsMode = mode;
    this.requestedDiff = relative;
    this.detailSheet = 'workspace';
    this.detailSheetOpen = true;
  }

  private openWorkspaceFileLink(rawUrl: string): boolean {
    if (!this.worktree?.path || this.state !== ConnectionState.Connected) {
      return false;
    }
    const relative = resolveWorkspaceFileLink(rawUrl, this.worktree.path);
    if (!relative) {
      return false;
    }
    this.openTools('files', relative);
    return true;
  }

  private referenceFile(path: string): void {
    const valid = workspacePath(path);
    if (!valid || this.mode !== 'chat' || !this.selected?.sessionId || this.activeDraft.busy ||
      this.activeDraft.pendingSend || this.activeDraft.pendingCommand) {
      return;
    }
    const text = this.activeDraft.text.trimEnd();
    const reference = workspaceReference(valid);
    if (!this.activeDraft.fileReferences.includes(reference)) {
      this.activeDraft.fileReferences = [...this.activeDraft.fileReferences, reference];
    }
    this.activeDraft.replaceText(text + (text ? '\n' : '') + reference + ' ');
    this.detailSheetOpen = false;
  }

  private async createTerminal(): Promise<void> {
    if (!this.canLaunch() || this.creationBusy()) {
      return;
    }
    this.cancelBrowserFocus();
    const rpc = this.service!.rpcFor(this.hostId);
    const host = this.hostId;
    const epoch = this.connectionEpoch;
    const scope = this.tabScope();
    const selection = this.selectionVersion;
    const current = (): boolean => selection === this.selectionVersion && scope === this.tabScope() &&
      this.connectedTo(host, epoch) && rpc === this.service!.rpcFor(host);
    this.terminalBusy = true;
    this.terminalProblem = '';
    try {
      if (this.capabilities?.includes(TERMINAL_CREATE_REPLAY) && !this.terminalCreateId) {
        this.terminalCreateId = rpc.prepareTerminalCreateId();
      }
      const result = await rpc.createTerminal('id:' + this.worktree!.id, this.terminalCreateId || undefined);
      if (!result.tab?.id || result.tab.type !== 'terminal') {
        throw new Error('Terminal create reply missing tab');
      }
      this.terminalCreateId = '';
      if (current()) {
        this.seekingPane = '';
        this.created = undefined;
        this.desiredTerminalTab = result.tab.id;
        this.select(result.tab, 'terminal');
        this.tabsOpen = false;
        await this.loadTabs();
      }
    } catch (error) {
      if (error instanceof RpcError && error.code !== 'timeout' && error.code !== 'disconnected') {
        this.terminalCreateId = '';
      }
      if (current()) {
        this.terminalProblem = sendError(error as Error, localized($r('app.string.terminal_unconfirmed_create')));
        this.loadTabs();
      }
    } finally {
      this.terminalBusy = false;
    }
  }

  private tabActionReason(action: TabAction, tab: SessionTab, tabs: SessionTab[]): string {
    if (this.worktree?.isArchived) {
      return localized($r('app.string.session_workspace_archived'));
    }
    if (this.unavailableWrites.includes(tabActionKey(action, tab))) {
      return localized($r('app.string.session_need_update_desktop'));
    }
    if (action === 'rename' && tab.type === 'agent-session' && !this.capabilities && this.capabilitiesFailed) {
      return localized($r('app.string.session_refresh_caps'));
    }
    return tabActionUnavailable(action, tab, tabs, this.capabilities);
  }

  private tabScope(): string {
    return detailKey(this.hostId, this.worktree?.id ?? '');
  }

  private beginTabAction(action: TabAction, tab: SessionTab, scope: string, epoch: number): void {
    if (!this.canLaunch() || this.terminalBusy || this.tabActionBusy || !this.tabsReady ||
      scope !== this.tabScope() || epoch !== this.connectionEpoch || tab.id !== this.selectedId) {
      return;
    }
    const current = publishedTab(this.tabs, tab);
    if (!current || this.tabActionReason(action, current, this.tabs)) {
      return;
    }
    this.tabAction = action;
    this.tabActionTarget = current;
    this.tabActionEpoch = epoch;
    this.tabActionScope = scope;
    this.tabActionCheck = false;
    this.tabActionProblem = '';
    this.tabName = current.customTitle ?? current.title;
    this.detailSheet = 'tab';
    this.detailSheetOpen = true;
  }

  private confirmChatDelete(tab: SessionTab): void {
    if (!tab.sessionId || tab.type !== 'agent-session' || !this.tabsReady || !this.canLaunch() ||
      this.tabActionBusy || !this.capabilities?.includes(PHONE_DELETE)) {
      return;
    }
    const epoch = this.connectionEpoch;
    const scope = this.tabScope();
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.agent22_delete_title')),
      message: localizedArgs($r('app.string.agent22_delete_message'), tabTitle(tab)),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.agent22_delete_action')), fontColor: $r('app.color.orca_danger'),
        action: () => this.deleteChat(tab, scope, epoch) }
    });
  }

  private async deleteChat(tab: SessionTab, scope: string, epoch: number): Promise<void> {
    const hostId = this.hostId;
    const sessionId = tab.sessionId;
    if (!sessionId || this.tabActionBusy || !this.visible || scope !== this.tabScope() ||
      !this.connectedTo(hostId, epoch) || this.selectedId !== tab.id ||
      !publishedTab(this.tabs, tab) || !this.capabilities?.includes(PHONE_DELETE)) {
      return;
    }
    this.tabActionBusy = true;
    let problem = '';
    const identity = this.identity;
    let cleanupPending = false;
    try {
      const result = await this.service!.rpcFor(hostId).deleteChat(sessionId);
      if (result.outcome === 'deleted' || result.reason === 'not-found') {
        if (!await this.service!.chatDeleted(hostId, sessionId, epoch, identity)) {
          cleanupPending = true;
          problem = localized($r('app.string.chat_cleanup_pending'));
        }
      } else {
        problem = chatDeleteRefusal(result.reason);
      }
    } catch {
      problem = localized($r('app.string.agent22_delete_tabs_unknown'));
    } finally {
      this.tabActionBusy = false;
    }
    if (this.visible && scope === this.tabScope() && this.connectedTo(hostId, epoch)) {
      if (cleanupPending) {
        const retry = (): void => {
          if (!this.visible || scope !== this.tabScope() || !this.connectedTo(hostId, epoch)) return;
          this.service!.retryChatCleanup(hostId, sessionId, epoch).then(ok => {
            if (!this.visible || scope !== this.tabScope() || !this.connectedTo(hostId, epoch)) return;
            if (!ok) showRetry();
            else this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.chat_cleanup_done')) });
          });
        };
        const showRetry = (): void => {
          this.getUIContext().showAlertDialog({ title: localized($r('app.string.agent22_delete_action')), message: problem,
            primaryButton: { value: localized($r('app.string.action_done')), action: () => {} },
            secondaryButton: { value: localized($r('app.string.action_retry')), action: retry } });
        };
        showRetry();
      } else if (problem) {
        this.getUIContext().showAlertDialog({ title: localized($r('app.string.agent22_delete_action')), message: problem,
          confirm: { value: localized($r('app.string.action_done')), action: () => {} } });
      }
      this.refresh();
    }
  }

  private completedTargets(): SessionTab[] {
    return closableCompletedTabs(this.tabs, this.capabilities, this.unavailableWrites);
  }

  private confirmCloseCompleted(): void {
    const targets = this.completedTargets();
    if (!targets.length || this.tabActionBusy || !this.canLaunch() || !this.tabsReady) {
      return;
    }
    const scope = this.tabScope();
    const epoch = this.connectionEpoch;
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.session_close_completed')),
      message: localizedArgs($r('app.string.session_close_completed_hint'), targets.length),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.session_close_completed_confirm')), fontColor: $r('app.color.orca_danger'),
        action: () => this.closeCompletedTabs(targets, scope, epoch) }
    });
  }

  private async closeCompletedTabs(targets: SessionTab[], scope: string, epoch: number): Promise<void> {
    const hostId = this.hostId;
    const worktreeId = this.worktree?.id ?? '';
    if (!worktreeId || this.tabActionBusy || scope !== this.tabScope() || !this.connectedTo(hostId, epoch)) {
      return;
    }
    const worktree = 'id:' + worktreeId;
    this.tabActionBusy = true;
    this.completedProblem = '';
    let closed = 0;
    try {
      const rpc = this.service!.rpcFor(hostId);
      for (const target of targets) {
        if (!this.connectedTo(hostId, epoch) || scope !== this.tabScope()) {
          return;
        }
        const current = publishedTab(this.tabs, target);
        if (!current || !this.completedTargets().some(tab => tab.id === current.id) ||
          this.tabActionReason('close', current, this.tabs)) {
          continue;
        }
        const terminal = current.type === 'terminal' && this.capabilities?.includes(TERMINAL_CLOSE_TARGET) ?
          current.terminal ?? undefined : undefined;
        await rpc.closeSessionTab(worktree, current.id, terminal);
        closed++;
      }
    } catch (error) {
      if (missingSessionMethod(error as Error)) {
        if (this.connectionEpoch === epoch) {
          this.unavailableWrites = this.unavailableWrites.concat(['close']);
        }
        this.completedProblem = localized($r('app.string.session_update_for_action'));
      } else {
        this.completedProblem = friendlyError(error as Error, localized($r('app.string.session_close_failed')));
      }
    } finally {
      this.tabActionBusy = false;
    }
    if (!this.connectedTo(hostId, epoch) || scope !== this.tabScope()) {
      return;
    }
    try {
      const after = await this.service!.rpcFor(hostId).listTabs(worktree);
      if (this.connectedTo(hostId, epoch) && scope === this.tabScope() &&
        hasAuthoritativeTabRead(after, 'agent-session')) {
        this.applyTabSnapshot(after);
      }
    } catch {
      // The tab subscription remains the source of truth.
    }
    if (closed > 0 && this.visible && this.connectedTo(hostId, epoch)) {
      this.loadTabs();
    }
  }

  private canSubmitTabAction(): boolean {
    return this.canLaunch() && !this.terminalBusy && !this.tabActionBusy &&
      this.tabActionScope === this.tabScope() && (this.tabActionCheck || this.tabActionEpoch === this.connectionEpoch);
  }

  private async submitTabAction(resetTerminalName: boolean = false): Promise<void> {
    const target = this.tabActionTarget;
    const action = this.tabAction;
    if (!target || !this.canSubmitTabAction()) {
      return;
    }
    const name = normalizeTabName(this.tabName);
    const reset = resetTerminalName && target.type === 'terminal';
    const limit = target.type === 'terminal' ? TERMINAL_NAME_LIMIT : SESSION_NAME_LIMIT;
    if (!this.tabActionCheck && action === 'rename' && !reset && (!name || name.length > limit)) {
      this.tabActionProblem = localizedArgs($r('app.string.session_tab_name_invalid'), limit);
      return;
    }
    const hostId = this.hostId;
    const worktreeId = this.worktree!.id;
    const worktree = 'id:' + worktreeId;
    const epoch = this.connectionEpoch;
    const currentPage = (): boolean => this.visible && hostId === this.hostId && worktreeId === this.worktree?.id;
    this.tabActionBusy = true;
    this.tabActionProblem = '';
    let writing = false;
    try {
      const rpc = this.service!.rpcFor(hostId);
      if (!this.tabActionCheck) {
        const before = await rpc.listTabs(worktree);
        if (!this.connectedTo(hostId, epoch) || !currentPage()) {
          return;
        }
        if (!hasAuthoritativeTabRead(before, target.type)) {
          this.tabActionProblem = localized($r('app.string.session_tab_not_synced'));
          return;
        }
        const tab = publishedTab(before.tabs, target);
        if (!tab) {
          this.tabActionProblem = localized($r('app.string.session_tab_changed'));
          return;
        }
        const unavailable = this.tabActionReason(action, tab, before.tabs);
        if (unavailable) {
          this.tabActionProblem = unavailable;
          return;
        }
        this.submittedTabName = reset ? null : name;
        writing = true;
        if (action === 'close') {
          const terminal = tab.type === 'terminal' && this.capabilities?.includes(TERMINAL_CLOSE_TARGET) ?
            tab.terminal ?? undefined : undefined;
          await rpc.closeSessionTab(worktree, tab.id, terminal);
        } else if (tab.type === 'agent-session' && tab.sessionId) {
          await rpc.renameAgentSession(tab.sessionId, name);
        } else if (tab.type === 'terminal' && tab.terminal) {
          await rpc.renameTerminal(tab.terminal, this.submittedTabName);
        }
        writing = false;
        if (!currentPage()) {
          return;
        }
        this.tabActionCheck = true;
        // The desktop can publish the new title asynchronously after acknowledging the write.
        await new Promise<void>(resolve => setTimeout(resolve, 350));
      }

      if (!this.connectedTo(hostId, epoch) || !currentPage()) {
        if (currentPage()) {
          this.tabActionProblem = localized($r('app.string.session_connection_changed'));
        }
        return;
      }
      const generation = this.generation;
      const publication = this.epoch;
      const after = await rpc.listTabs(worktree);
      if (!this.connectedTo(hostId, epoch) || !currentPage()) {
        return;
      }
      if (hasAuthoritativeTabRead(after, target.type) && generation === this.generation &&
        (publication === this.epoch || after.publicationEpoch === this.epoch)) {
        this.applyTabSnapshot(after);
        if (tabActionObserved(this.tabs, target, action, this.submittedTabName)) {
          this.detailSheetOpen = false;
          return;
        }
      }
      this.tabActionProblem = localized($r('app.string.session_result_not_synced'));
    } catch (error) {
      if (!currentPage()) {
        return;
      }
      if (writing && missingSessionMethod(error as Error)) {
        if (this.connectionEpoch === epoch) {
          this.unavailableWrites = this.unavailableWrites.concat([tabActionKey(action, target)]);
        }
        this.tabActionProblem = localized($r('app.string.session_update_for_action'));
      } else if (writing && error instanceof RpcError &&
        ['timeout', 'disconnected', 'protocol'].includes(error.code)) {
        this.tabActionCheck = true;
        this.tabActionProblem = localized($r('app.string.session_no_confirmation'));
      } else if (error instanceof RpcError && error.code === 'tab_close_refused' && error.message === 'stale-terminal') {
        this.tabActionProblem = localized($r('app.string.session_terminal_changed'));
      } else {
        this.tabActionProblem = friendlyError(error as Error, this.tabActionCheck ? localized($r('app.string.session_check_failed')) :
          action === 'close' ? localized($r('app.string.session_close_failed')) : localized($r('app.string.session_rename_failed')));
      }
    } finally {
      this.tabActionBusy = false;
    }
  }

  private creationBusy(): boolean {
    return this.launchDraft.busy || this.terminalBusy || this.browserBusy || this.tabActionBusy;
  }

  private openNewTab(): void {
    if (this.canLaunch() && !this.creationBusy() && !this.launchOpen && this.isCurrentRoute()) {
      this.agentOpen = false;
      this.launchAgent = '';
      this.launchAutoSubmit = false;
      // Keep the pane covered throughout the handoff to the creation sheet.
      this.launchOpen = true;
      this.setTabsOpen(false);
    }
  }

  private drawerChanged(): void {
    this.publishView();
    this.bindDrawer?.(this.tabsOpen ? () => this.setTabsOpen(false) : undefined);
    if (this.tabsOpen) {
      this.refreshDrawerRows();
      this.prepareDrawer();
    } else {
      this.drawerRows = [];
    }
  }

  private refreshDrawerRows(): void {
    if (this.tabsOpen) this.drawerRows = drawerTabRows(this.publishedTabs, this.drawerReads, this.drawerRows);
  }

  private resolveProjectRepo(): void {
    const tree = this.worktree;
    if (!tree || !tree.repoId || tree.id.startsWith('folder:') || tree.id === 'global-floating-terminal') {
      return;
    }
    const host = this.hostId;
    const epoch = this.connectionEpoch;
    if (!this.connectedTo(host, epoch)) {
      return;
    }
    const cached = this.service!.catalog.peek<RepoList>('workspaces', this.identity, host, epoch, 'repos')
      ?.repos.find(repo => repo.id === tree.repoId);
    if (cached) {
      this.projectRepo = cached;
      return;
    }
    const scope = JSON.stringify([host, this.identity, epoch, tree.repoId]);
    if (this.repoScope === scope) {
      return;
    }
    this.repoScope = scope;
    this.loadProjectRepo(host, epoch, tree.repoId, scope);
  }

  private async loadProjectRepo(host: string, epoch: number, repoId: string, scope: string): Promise<void> {
    try {
      const rpc = this.service!.rpcFor(host);
      const listing = await rpc.readRepos();
      if (this.repoScope !== scope || !this.connectedTo(host, epoch) || this.worktree?.repoId !== repoId) {
        return;
      }
      const match = listing?.repos?.find(repo => repo.id === repoId);
      if (match) {
        this.projectRepo = match;
      }
    } catch {
      if (this.repoScope === scope) {
        this.repoScope = '';
      }
    }
  }

  private sessionActivityTitle(tab?: SessionTab): string {
    const sessionId = tab?.sessionId ?? '';
    if (!sessionId || !this.activityRows.length) {
      return '';
    }
    const treeId = this.worktree?.id ?? '';
    for (let i = 0; i < this.activityRows.length; i++) {
      const row = this.activityRows[i];
      if (row.hostId !== this.hostId || row.worktreeId !== treeId) {
        continue;
      }
      if (sessionIdForPane(row.paneKey) === sessionId) {
        const title = row.title?.trim() ?? '';
        if (title && !isGenericSessionTitle(title)) {
          return title;
        }
      }
    }
    return '';
  }

  private headerTitleText(): string {
    const tab = this.selected;
    const firstMsg = tab?.sessionId && tab.sessionId === this.chatTitleSessionId ? this.chatFirstMessageTitle : '';
    return sessionHeaderTitle(
      tab,
      this.worktree!,
      this.mode,
      localized($r('app.string.session_tab_terminal')),
      tab ? typeLabel(tab) : '',
      this.sessionActivityTitle(tab),
      firstMsg
    );
  }

  private headerSubtitleText(): string {
    const project = sessionProjectName(this.worktree, this.projectRepo ?? this.drawerRepo);
    const stateKey = this.selected ? drawerTabState(this.selected) : '';
    const stateLabel = this.selected ? tabState(this.selected) : '';
    return sessionHeaderSubtitle(project, stateKey, stateLabel, this.state === ConnectionState.Connected);
  }

  private prepareDrawer(): void {
    const tree = this.worktree!;
    const epoch = this.connectionEpoch;
    const host = this.hostId;
    if (!this.connectedTo(host, epoch)) return;
    this.otherWorkspaces = this.workspaceChoices(epoch);
    this.drawerRepo = this.service!.catalog.peek<RepoList>('workspaces', this.identity, host, epoch, 'repos')
      ?.repos.find(repo => repo.id === tree.repoId);
    if (!drawerGit(tree, this.drawerRepo) || tree.branch?.trim() === 'HEAD') {
      this.checksScope = '';
      this.checksAvailable = false;
      return;
    }
    // The existing PR page supports GitHub only. Probe once per connected project, retry transient failures.
    const scope = JSON.stringify([host, this.identity, epoch, tree.repoId]);
    if (this.checksScope === scope) return;
    this.checksScope = scope;
    this.checksAvailable = false;
    this.probeChecks(host, epoch, tree.repoId, scope);
  }

  private async probeChecks(host: string, epoch: number, repoId: string, scope: string): Promise<void> {
    try {
      const rpc = this.service!.rpcFor(host);
      const slug = await rpc.workspace.githubRepo('id:' + repoId);
      if (this.checksScope === scope && this.connectedTo(host, epoch) && this.service!.rpcFor(host) === rpc) {
        this.checksAvailable = !!slug?.owner?.trim() && !!slug.repo?.trim();
      }
    } catch {
      if (this.checksScope === scope) this.checksScope = '';
    }
  }

  private drawerActive(): boolean {
    return this.tabsOpen && this.present && this.state === ConnectionState.Connected &&
      this.isCurrentRoute() && !this.detailSheetOpen && !this.launchOpen &&
      this.connectedTo(this.hostId, this.connectionEpoch);
  }

  private chooseWorkspace(choice: DrawerWorkspace): void {
    if (!this.drawerActive()) return;
    if (!this.onWorkspace(this.connectionEpoch, choice)) {
      this.otherWorkspaces = this.workspaceChoices(this.connectionEpoch);
    }
  }

  private openDrawerTool(mode: string): void {
    if (!this.drawerActive() || !drawerFiles(this.worktree!) ||
      (mode !== 'files' && !drawerGit(this.worktree!, this.drawerRepo)) ||
      (mode === 'pr' && !this.checksAvailable)) return;
    this.openTools(mode);
    this.setTabsOpen(false);
  }

  private setTabsOpen(open: boolean): void {
    if (this.tabsOpen === open) return;
    if (open) {
      if (!this.present || !this.isCurrentRoute() || this.state !== ConnectionState.Connected ||
        this.launchOpen || this.detailSheetOpen) return;
      try {
        this.getUIContext().getFocusController().clearFocus();
      } catch {
        // Focus can already be gone when the keyboard is closing.
      }
    }
    if (!this.reducedEffects) {
      try {
        this.getUIContext().animateTo(motionAnimateParam(PANEL_MS, false, Curve.EaseOut), () => {
          this.tabsOpen = open;
        });
        return;
      } catch {
        // Fall back to an immediate change while the window is being resized.
      }
    }
    this.tabsOpen = open;
  }

  private tabsClosed(): void {
    this.tabsOpen = false;
    this.launchOpen = false;
    this.agentOpen = false;
  }

  private tabsAction(): HeaderQuickAction {
    const count = publishedTabCount(this.publishedTabs, this.tabsReady);
    return { label: localized($r('app.string.session_switch_tabs')) + ' · ' +
      localizedArgs($r('app.string.bot_tab_count'), count), badgeText: tabBadgeText(count),
      enabled: this.state === ConnectionState.Connected, action: () => this.setTabsOpen(true) };
  }

  private newTabHeaderAction(): HeaderQuickAction {
    return {
      label: localized($r('app.string.ws_new_tab')),
      glyph: $r('app.media.ui_plus'),
      enabled: this.canLaunch() && !this.creationBusy() && !this.launchOpen,
      action: () => this.openNewTab()
    };
  }

  private canCloseDrawerTab(tab: SessionTab): boolean {
    return this.canLaunch() && !this.terminalBusy && this.tabsReady &&
      !this.tabActionReason('close', tab, this.tabs);
  }

  private async closeDrawerTab(tab: SessionTab): Promise<void> {
    if (!this.drawerActive() || !this.canCloseDrawerTab(tab) || this.tabActionBusy) {
      return;
    }
    const hostId = this.hostId;
    const worktreeId = this.worktree!.id;
    const worktree = 'id:' + worktreeId;
    const epoch = this.connectionEpoch;
    const scope = this.tabScope();
    const currentPage = (): boolean => this.visible && hostId === this.hostId && worktreeId === this.worktree?.id &&
      scope === this.tabScope();
    const notify = (message: string): void => {
      try {
        this.getUIContext().getPromptAction().showToast({ message });
      } catch {
        // Ignore toast errors when the page is tearing down.
      }
    };
    this.tabActionBusy = true;
    let writing = false;
    try {
      const rpc = this.service!.rpcFor(hostId);
      const before = await rpc.listTabs(worktree);
      if (!this.connectedTo(hostId, epoch) || !currentPage()) {
        return;
      }
      if (!hasAuthoritativeTabRead(before, tab.type)) {
        notify(localized($r('app.string.session_tab_not_synced')));
        return;
      }
      const fresh = publishedTab(before.tabs, tab);
      if (!fresh) {
        notify(localized($r('app.string.session_tab_changed')));
        return;
      }
      const unavailable = this.tabActionReason('close', fresh, before.tabs);
      if (unavailable) {
        notify(unavailable);
        return;
      }
      const terminal = fresh.type === 'terminal' && this.capabilities?.includes(TERMINAL_CLOSE_TARGET) ?
        fresh.terminal ?? undefined : undefined;
      writing = true;
      await rpc.closeSessionTab(worktree, fresh.id, terminal);
      writing = false;
      if (!this.connectedTo(hostId, epoch) || !currentPage()) {
        return;
      }
      const generation = this.generation;
      const publication = this.epoch;
      const after = await rpc.listTabs(worktree);
      if (!this.connectedTo(hostId, epoch) || !currentPage()) {
        return;
      }
      if (hasAuthoritativeTabRead(after, fresh.type) && generation === this.generation &&
        (publication === this.epoch || after.publicationEpoch === this.epoch)) {
        this.applyTabSnapshot(after);
      }
    } catch (error) {
      if (!currentPage()) {
        return;
      }
      if (writing && missingSessionMethod(error as Error)) {
        if (this.connectionEpoch === epoch) {
          this.unavailableWrites = this.unavailableWrites.concat([tabActionKey('close', tab)]);
        }
        notify(localized($r('app.string.session_update_for_action')));
      } else if (writing && error instanceof RpcError &&
        ['timeout', 'disconnected', 'protocol'].includes(error.code)) {
        notify(localized($r('app.string.session_no_confirmation')));
      } else if (error instanceof RpcError && error.code === 'tab_close_refused' && error.message === 'stale-terminal') {
        notify(localized($r('app.string.session_terminal_changed')));
      } else {
        notify(friendlyError(error as Error, localized($r('app.string.session_close_failed'))));
      }
    } finally {
      this.tabActionBusy = false;
    }
  }

  private chooseTab(tab: SessionTab, mode: string): void {
    if (!this.drawerActive() || !this.tabsReady || mode === 'unsupported') return;
    const current = publishedTab(this.publishedTabs, tab);
    if (!current || current.browserPageId !== tab.browserPageId ||
      this.publishedTabs.filter(item => item.id === tab.id).length !== 1 ||
      (mode === 'chat' && (!current.sessionId ||
        this.publishedTabs.filter(item => item.sessionId === current.sessionId).length !== 1))) return;
    this.selectionVersion++;
    this.cancelBrowserFocus();
    this.seekingPane = '';
    this.created = undefined;
    this.desiredTerminalTab = '';
    this.missingTarget = false;
    this.select(current, mode);
    this.setTabsOpen(false);
  }

  private select(tab?: SessionTab, mode?: string): void {
    const previous = this.selectedId;
    this.selectedId = tab?.id ?? '';
    this.selection.tabId = this.selectedId;
    this.selected = tab;
    if ((tab?.sessionId ?? '') !== this.chatTitleSessionId) {
      this.chatTitleSessionId = tab?.sessionId ?? '';
      this.chatFirstMessageTitle = '';
    }
    if (tab?.type === 'browser') {
      this.selectMode('browser');
      return;
    }
    const preserveDefaultTerminal = this.defaultModeApplied && previous === '' && this.mode === 'terminal' &&
      !!tab?.terminal;
    if (!preserveDefaultTerminal && (previous !== this.selectedId || this.mode === 'browser')) {
      this.mode = tab?.sessionId ? 'chat' : 'terminal';
    }
    if (this.mode === 'terminal' && !tab?.terminal && tab?.sessionId) {
      this.mode = 'chat';
    } else if (this.mode === 'chat' && !tab?.sessionId && tab?.terminal) {
      this.mode = 'terminal';
    }
    this.selectMode(mode ?? this.mode);
    this.defaultModeApplied = false;
  }

  private selectMode(kind: string): void {
    this.mode = kind;
    this.selection.mode = kind;
    const chat = kind === 'chat' && this.selected?.type === 'agent-session' ? this.selected : undefined;
    if (this.exactSession && chat?.sessionId !== this.exactSession) {
      this.exactSession = '';
    }
    this.onSelection(this.publishedChats && chat?.sessionId && publishedTab(this.tabs, chat) &&
      this.tabs.filter(tab => tab.sessionId === chat.sessionId).length === 1 ? chat.sessionId : '');
    const target = kind === 'browser' ? this.selected?.browserPageId :
      kind === 'chat' ? this.selected?.sessionId : kind === 'terminal' ? this.selected?.terminal : undefined;
    if (!target && kind !== 'browser') {
      this.views = [];
      this.onView?.();
      return;
    }
    if (kind === 'terminal' && target === this.secondaryTerminal) {
      this.secondaryTerminal = '';
    }
    const key = kind === 'browser' ? JSON.stringify([this.hostId, this.worktree?.id, this.selectedId, kind, target]) :
      JSON.stringify([this.selectedId, kind, target]);
    if (key !== this.views[0]?.key) {
      if (kind === 'chat') {
        this.activeDraft = this.drafts.chat(this.hostId, target!, this.identity || '');
      }
      this.views = [{ kind, target: target ?? '', key }];
    }
    this.publishView();
  }

  private publishView(): void {
    if (!this.onView) {
      return;
    }
    const current = this.views[0];
    const tab = this.selected;
    if (!this.visible || !this.tabsReady || !tab || !current || this.missingTarget ||
      this.state !== ConnectionState.Connected || !publishedTab(this.tabs, tab) ||
      (current.kind === 'chat' && (!this.publishedChats || tab.sessionId !== current.target))) {
      this.onView();
      return;
    }
    const key = viewedTabPane(this.tabs, tab, current.kind);
    if (!key) {
      this.onView();
      return;
    }
    if (!this.pane || this.paneView !== current || this.pane.epoch !== this.connectionEpoch ||
      this.pane.paneKey !== key) {
      this.paneView = current;
      this.pane = new ViewedPane(this.hostId, this.connectionEpoch, this.worktree!.id, current.target,
        current.kind === 'terminal' ? key : '');
      const epoch = this.connectionEpoch;
      const reads = this.drawerReads;
      this.pane.onReadConfirmed = (through: number) => {
        if (!this.visible || this.drawerReads !== reads || epoch !== this.connectionEpoch ||
          (current.kind === 'terminal' && tab.sessionId)) return;
        const readKey = drawerReadKey(tab);
        this.drawerReads.set(readKey, Math.max(through, this.drawerReads.get(readKey) ?? 0));
        this.refreshDrawerRows();
      };
    }
    this.pane.tab = tab;
    this.pane.visible = current === this.visibleView;
    this.pane.covered = this.tabsOpen || this.launchOpen || this.detailSheetOpen;
    this.onView(this.pane);
  }

  private viewVisibility(view: SessionView, visible: boolean): void {
    if (this.views[0] === view) {
      this.visibleView = visible ? view : undefined;
      this.publishView();
    }
  }

  private visibleTail(view: SessionView, info: VisibleTail): void {
    if (view !== this.views[0] || view !== this.paneView || info.connectionEpoch !== this.connectionEpoch ||
      info.sessionId !== view.target) {
      return;
    }
    this.pane?.tail(info);
    if (this.pane?.atTail) {
      this.targetReady();
    }
    this.publishView();
  }

  @Builder
  tabMark(tab: SessionTab, mode: string, state: string, unread: boolean) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Row() {
        if (mode === 'browser') {
          UiIcon({ glyph: $r('app.media.ui_globe'), iconSize: 20 })
        } else if ((mode === 'chat' || tab.type === 'terminal') && resolveHarnessKind(tabAgent(tab)) !== 'generic') {
          HarnessIcon({ harness: tabAgent(tab), iconSize: 21 })
        } else if (mode === 'chat' || mode === 'terminal') {
          UiIcon({ glyph: mode === 'chat' ? $r('app.media.ui_message_square') : $r('app.media.ui_terminal'), iconSize: 20 })
        } else if (tab.type === 'markdown') {
          UiIcon({ glyph: $r('app.media.ui_file_text'), iconSize: 20 })
        } else {
          SymbolGlyph($r('sys.symbol.doc')).fontSize(20).fontColor([$r('app.color.orca_ink')])
        }
      }.width(26).height(26).justifyContent(FlexAlign.Center)
      if (agentWorking(state)) {
        Row() {
          WorkingSpinnerRing({ dots: true, ringSize: 10, paused: !this.visible || !this.tabsOpen })
        }
          .width(14).height(14).justifyContent(FlexAlign.Center).borderRadius(7)
          .backgroundColor($r('app.color.orca_background')).translate({ x: 2.5, y: 2.5 })
      } else if (agentMonitoring(state)) {
        Row() {
          MonitoringWaveIcon({ iconSize: 10 })
        }
          .width(14).height(14).justifyContent(FlexAlign.Center).borderRadius(7)
          .backgroundColor($r('app.color.orca_background')).translate({ x: 2.5, y: 2.5 })
      } else if (agentSemanticStatus(state) === 'done' && !unread) {
        Row() {
          UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 9, tint: $r('app.color.orca_muted') })
            .opacity(0.75)
        }
          .width(13).height(13).justifyContent(FlexAlign.Center).borderRadius(6.5)
          .backgroundColor($r('app.color.orca_background')).translate({ x: 2.5, y: 2.5 })
      } else if (agentSemanticStatus(state) !== 'idle') {
        Row() {
          SemanticStatusDot({ status: agentSemanticStatus(state), dotSize: 8 })
        }.padding(1.5).borderRadius(6).backgroundColor($r('app.color.orca_background')).translate({ x: 2, y: 2 })
      }
    }.width(26).height(26).accessibilityLevel('no-hide-descendants')
  }

  @Builder
  tabRow(tab: SessionTab, mode: string, state: string, unread: boolean) {
    Row({ space: 2 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          this.tabMark(tab, mode, state, unread)
          Column({ space: 2 }) {
            Text(tabTitle(tab) + (mode === 'terminal' && tab.sessionId ? ' · ' + localized($r('app.string.session_tab_terminal')) : ''))
              .fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
              .fontWeight(unread ? FontWeight.Bold :
                (tab.id === this.selectedId && mode === this.mode ? FontWeight.Medium : FontWeight.Regular))
              .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            if (mode === 'unsupported') {
              Text(localized($r('app.string.session_tab_unsupported')))
                .fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          if (unread) {
            UnreadDotBadge({ count: 1, dotSize: 7, tone: 'accent' })
          }
        }.width('100%')
      }.layoutWeight(1).constraintSize({ minHeight: 46 })
        .padding({ left: 10, right: this.canCloseDrawerTab(tab) ? 0 : 12, top: 6, bottom: 6 })
        .borderRadius(RADIUS.control)
        .enabled(mode !== 'unsupported')
        .backgroundColor(Color.Transparent)
        .accessibilityText(tabTitle(tab) + ' · ' + (mode === 'terminal' ? localized($r('app.string.session_tab_terminal')) :
          typeLabel(tab)) + (tabAgent(tab) ? ' · ' + tabAgent(tab) : '') +
          (unread ? ' · ' + localized($r('app.string.read_state_unread')) : '') +
          ' · ' + (mode === 'unsupported' ? localized($r('app.string.session_tab_unsupported')) : tabState(tab)) +
          (tab.id === this.selectedId && mode === this.mode ?
            ' · ' + localized($r('app.string.session_current_tab')) : ''))
        .onClick(() => this.chooseTab(tab, mode))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      if (this.canCloseDrawerTab(tab)) {
        IconButton({
          glyph: $r('app.media.ui_x'),
          iconSize: 16,
          muted: true,
          label: localized($r('app.string.session_close_tab')) + ' · ' + tabTitle(tab),
          available: !this.tabActionBusy,
          action: () => this.closeDrawerTab(tab)
        })
      }
    }.width('100%').constraintSize({ minHeight: 46 }).borderRadius(RADIUS.control).clip(true)
      .backgroundColor(tab.id === this.selectedId && mode === this.mode ?
        (this.theme === 'dark' ? 'rgba(255, 255, 255, 0.12)' : 'rgba(0, 0, 0, 0.08)') : Color.Transparent)
      .alignItems(VerticalAlign.Center)
  }

  @Builder
  newTabSheet() {
    if (this.agentOpen) {
      AgentLaunchSheet({ service: this.service, hostId: this.hostId, worktreeId: this.worktree!.id,
        connectionGeneration: this.connectionEpoch, draft: this.launchDraft,
        initialAgent: this.launchAgent, autoSubmit: this.launchAutoSubmit,
        isCurrent: () => this.agentOpen && this.launchOpen && this.canLaunch() && this.isCurrentRoute() &&
          this.connectedTo(this.hostId, this.connectionEpoch),
        onCreated: (sessionId: string, agent: string) => this.createdSession(sessionId, agent) })
    } else {
      NewTabSheet({
        mode: 'workspace', service: this.service, hostId: this.hostId, workspaceId: this.worktree!.id,
        connectionGeneration: this.connectionEpoch,
        connected: this.canLaunch(), busy: this.creationBusy(), webCreateSupported: this.canCreateBrowser(),
        terminalPending: !!this.terminalCreateId,
        hasPendingWorkspaceAgent: !!this.launchDraft.pending,
        isCurrent: () => this.launchOpen && !this.agentOpen && this.canLaunch() && this.isCurrentRoute() &&
          this.connectedTo(this.hostId, this.connectionEpoch),
        onOpenWorkspaceAgent: () => {
          this.launchAgent = '';
          this.launchAutoSubmit = false;
          this.agentOpen = true;
        },
        onSelectWorkspaceAgent: (agent: string) => {
          this.launchAgent = agent;
          this.launchAutoSubmit = true;
          this.agentOpen = true;
        },
        onCreateTerminal: () => {
          this.tabsClosed();
          this.createTerminal();
        },
        onCreateBlankWeb: () => {
          this.tabsClosed();
          this.createBrowser();
        },
        onClose: () => this.tabsClosed()
      })
    }
  }

  @Builder
  drawerTool(mode: string, label: Resource, icon: Resource) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        UiIcon({ glyph: icon, iconSize: 20, tint: $r('app.color.orca_secondary') })
        Text(label).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor(Color.Transparent).borderRadius(RADIUS.control).accessibilityText(localized(label))
      .onClick(() => this.openDrawerTool(mode))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  @Builder
  workspaceRow(choice: DrawerWorkspace) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        UiIcon({ glyph: $r('app.media.repo_folder'), iconSize: 20, tint: $r('app.color.orca_secondary') })
        Column({ space: 2 }) {
          Text(worktreeTitle(choice.tree)).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (choice.pending) {
            Text(localized($r('app.string.bot_items_group_needs_you')) + ' · ' + choice.pending.title)
              .fontColor($r('app.color.orca_status_question')).fontSize(12)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          } else if (choice.time > 0) {
            Text(formatRelativeTime(choice.time)).fontColor($r('app.color.orca_muted')).fontSize(12).maxLines(1)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .backgroundColor(Color.Transparent).borderRadius(RADIUS.control)
      .accessibilityText(worktreeTitle(choice.tree) + (choice.pending ?
        ' · ' + localized($r('app.string.bot_items_group_needs_you')) + ' · ' + choice.pending.title : ''))
      .onClick(() => this.chooseWorkspace(choice))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  @Builder
  tabDrawer() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column().width('100%').height('100%')
        .backgroundColor(this.theme === 'dark' ? 'rgba(0, 0, 0, 0.52)' : 'rgba(0, 0, 0, 0.24)')
        .transition(this.reducedEffects ? TransitionEffect.IDENTITY :
          TransitionEffect.OPACITY.animation(motionAnimateParam(PANEL_MS, false, Curve.EaseOut)))
        .hitTestBehavior(HitTestMode.Block)
        .onClick(() => this.setTabsOpen(false))
      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(drawerTitle(this.worktree!, localized($r('app.string.session_workspace'))))
              .fontSize(NAV_TITLE.fontSize).lineHeight(lineHeightFp(NAV_TITLE))
              .fontWeight(NAV_TITLE.fontWeight).fontColor($r('app.color.orca_ink'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.state === ConnectionState.Connected ?
              drawerSubtitle(this.worktree!, this.drawerRepo) || connectionLabel(this.state) : connectionLabel(this.state))
              .fontSize(NAV_SUBTITLE.fontSize).lineHeight(lineHeightFp(NAV_SUBTITLE))
              .fontColor($r('app.color.orca_secondary')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          IconButton({ glyph: $r('app.media.ui_x'), label: localized($r('app.string.action_close')),
            action: () => this.setTabsOpen(false) })
        }.width('100%').padding({ left: 18, right: 8, top: 10, bottom: 4 }).alignItems(VerticalAlign.Center)
        Stack({ alignContent: Alignment.BottomEnd }) {
          List() {
            if (this.state === ConnectionState.Connected && drawerFiles(this.worktree!)) {
              ListItem() {
                Column() {
                  if (drawerGit(this.worktree!, this.drawerRepo)) {
                    this.drawerTool('git', $r('app.string.session_drawer_source'), $r('app.media.ui_git_branch'))
                  }
                  this.drawerTool('files', $r('app.string.session_tab_file'), $r('app.media.repo_folder'))
                  if (drawerGit(this.worktree!, this.drawerRepo) && this.checksAvailable) {
                    this.drawerTool('pr', $r('app.string.session_drawer_checks'), $r('app.media.ui_list_checks'))
                  }
                  Divider().color($r('app.color.orca_outline')).margin({ top: 6, bottom: 6 })
                }
              }
            }
            if (!this.tabsReady || !this.drawerRows.length) {
              ListItem() {
                Text(this.tabsReady ? $r('app.string.session_empty') : this.problem ||
                  (this.missingTarget ? $r('app.string.session_target_closed') : $r('app.string.session_wait_tabs_publish')))
                  .fontSize(14).fontColor($r('app.color.orca_muted')).padding(12)
              }
            } else {
              ForEach(this.drawerRows, (row: DrawerTabRow) => {
                ListItem() {
                  Column() {
                    if (row.headingCount > 0) {
                      Text(localized(row.group === 0 ? $r('app.string.bot_items_group_needs_you') :
                        row.group === 1 ? $r('app.string.session_drawer_working') : $r('app.string.session_drawer_other')) +
                        ' · ' + row.headingCount.toString())
                        .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_secondary'))
                        .padding({ left: 12, top: 12, bottom: 5 }).width('100%')
                    }
                    this.tabRow(row.tab, row.mode, row.state, row.unread)
                    if (row.tab.sessionId && row.tab.terminal) {
                      this.tabRow(row.tab, 'terminal', row.state, false)
                    }
                  }
                }
              }, (row: DrawerTabRow) => JSON.stringify([drawerReadKey(row.tab), row.tab.browserPageId,
                row.tab.title, row.tab.customTitle, row.tab.isActive, tabAgent(row.tab), row.state,
                row.group, row.headingCount, row.unread]))
            }
            if (this.otherWorkspaces.length) {
              ListItem() {
                Column() {
                  Divider().color($r('app.color.orca_outline')).margin({ top: 8, bottom: 12 })
                  Text($r('app.string.bot_drawer_other_workspaces')).fontSize(13).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_secondary')).padding({ left: 12, bottom: 4 })
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
              ForEach(this.otherWorkspaces, (choice: DrawerWorkspace) => {
                ListItem() {
                  this.workspaceRow(choice)
                }
              }, (choice: DrawerWorkspace) => JSON.stringify([choice.tree.id, choice.tree.displayName,
                choice.pending?.paneKey, choice.pending?.title, choice.time]))
            }
          }.width('100%').height('100%').padding({ left: 12, right: 12, top: 8 })
            .contentEndOffset(drawerScrollBottomPadding(this.worktree?.isArchived !== true, this.gestureInset))
            .scrollBar(BarState.Off)
          BotDrawerTabsFab({ visible: this.worktree?.isArchived !== true, connected: this.canLaunch(),
            creating: this.creationBusy(), bottomInset: this.gestureInset, onNewTab: () => {
              if (this.tabsOpen) this.openNewTab();
            } })
        }.width('100%').layoutWeight(1)
      }
      .width('82%').constraintSize({ maxWidth: 320 }).height('100%')
      .backgroundColor(resolveSurfaceMaterialForPreference('sheet', this.theme === 'dark', this.reducedEffects).backgroundColor)
      .backgroundBlurStyle(surfaceBlurStyle('sheet'), surfaceBlurOptions())
      .border({ width: { left: 0.5 }, color: this.theme === 'dark' ? 'rgba(255, 255, 255, 0.14)' : 'rgba(10, 10, 10, 0.08)' })
      .transition(this.reducedEffects ? TransitionEffect.IDENTITY :
        TransitionEffect.move(TransitionEdge.END).animation(motionAnimateParam(PANEL_MS, false, Curve.EaseOut)))
      if (safeGestureInset(this.gestureInset) > 0) {
        Row().width('100%').height(safeGestureInset(this.gestureInset)).backgroundColor(Color.Transparent)
          .hitTestBehavior(HitTestMode.Block).accessibilityLevel('no')
      }
    }.width('100%').height('100%')
  }

  @Builder
  manageTabSheet() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.tabActionTarget) {
          GroupedCard() {
            Column() {
              Row() {
                Text(tabTitle(this.tabActionTarget)).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_ink')).maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
              GroupedDivider({ insetStart: 14 })
              if (this.tabAction === 'rename') {
                Row() {
                  TextInput({ text: this.tabName, placeholder: localized($r('app.string.session_tab_name_placeholder')) })
                    .layoutWeight(1).height(44).fontSize(16)
                    .fontColor($r('app.color.orca_ink')).placeholderColor($r('app.color.orca_muted'))
                    .padding({ left: 12, right: 12 })
                    .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
                    .borderRadius(RADIUS.control)
                    .backgroundColor($r('app.color.orca_raised'))
                    .accessibilityText(localized($r('app.string.session_tab_name_label')))
                    .maxLength(this.tabActionTarget.type === 'terminal' ? TERMINAL_NAME_LIMIT : SESSION_NAME_LIMIT)
                    .enabled(this.canSubmitTabAction() && !this.tabActionCheck)
                    .focusBox(actionFocus())
                    .onChange(value => {
                      this.tabName = value;
                      this.tabActionProblem = '';
                    })
                }.width('100%').padding({ left: 14, right: 14, top: 4, bottom: 12 })
              } else {
                Text(this.tabActionTarget.type === 'terminal' ? localized($r('app.string.session_close_terminal_hint')) :
                  this.tabActionTarget.type === 'agent-session' ? localized($r('app.string.session_close_agent_hint')) :
                    localized($r('app.string.session_close_tab_hint')))
                  .fontSize(14).lineHeight('20fp').fontColor($r('app.color.orca_muted')).width('100%')
                  .padding({ left: 14, right: 14, top: 10, bottom: 12 })
              }
            }.width('100%')
          }
        }
        if (this.tabActionProblem) {
          Text(this.tabActionProblem).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
        } else if (this.state !== ConnectionState.Connected) {
          Text($r('app.string.session_disconnected')).fontSize(13).fontColor($r('app.color.orca_muted'))
        } else if (this.tabActionEpoch !== this.connectionEpoch && !this.tabActionCheck) {
          Text($r('app.string.session_switch_reopen')).fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        Button(this.tabActionBusy ? localized($r('app.string.session_confirming')) :
          this.tabActionCheck ? localized($r('app.string.session_check_result')) :
            this.tabAction === 'close' ? localized($r('app.string.session_confirm_close_tab')) :
              localized($r('app.string.session_save_name')), { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 48 })
          .borderRadius(RADIUS.control)
          .backgroundColor(this.tabAction === 'close' && !this.tabActionCheck ?
            $r('app.color.orca_danger_surface') : $r('app.color.orca_primary'))
          .fontColor(this.tabAction === 'close' && !this.tabActionCheck ?
            $r('app.color.orca_danger') : $r('app.color.orca_on_primary'))
          .fontSize(16).fontWeight(FontWeight.Medium)
          .enabled(this.canSubmitTabAction())
          .focusBox(actionFocus(!(this.tabAction === 'close' && !this.tabActionCheck)))
          .onClick(() => this.submitTabAction())
        if (this.tabAction === 'rename' && this.tabActionTarget?.type === 'terminal' && !this.tabActionCheck) {
          Row({ space: 8 }) {
            Button(localized($r('app.string.session_restore_terminal_name')), { type: ButtonType.Normal })
              .layoutWeight(1).height(44).padding({ left: 8, right: 8 })
              .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .fontSize(14).fontColor($r('app.color.orca_accent'))
              .enabled(this.canSubmitTabAction()).focusBox(actionFocus())
              .onClick(() => this.submitTabAction(true))
            Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
              .layoutWeight(1).height(44).padding({ left: 8, right: 8 })
              .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .fontSize(14).fontColor($r('app.color.orca_secondary'))
              .enabled(!this.tabActionBusy).focusBox(actionFocus())
              .onClick(() => this.detailSheetOpen = false)
          }.width('100%')
        } else {
          Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
            .height(44).padding({ left: 8, right: 8 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .fontSize(14).fontColor($r('app.color.orca_secondary'))
            .enabled(!this.tabActionBusy).focusBox(actionFocus())
            .alignSelf(ItemAlign.Start)
            .onClick(() => this.detailSheetOpen = false)
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  private historyReason(): string {
    if (!historyWorkspacePath(this.worktree)) {
      return localized($r('app.string.session_workspace_unsupported'));
    }
    if (!this.capabilities) {
      return this.capabilitiesFailed ? localized($r('app.string.session_refresh_caps')) : localized($r('app.string.session_caps_checking'));
    }
    return this.capabilities.includes(AGENT_HISTORY) ? '' : localized($r('app.string.session_need_update_desktop'));
  }

  private historyOpened(snapshot: SessionTabs, sessionId: string): boolean {
    this.cancelBrowserFocus();
    this.applyTabSnapshot(snapshot);
    const tab = this.tabs.find(row => row.type === 'agent-session' && row.sessionId === sessionId);
    if (!tab) {
      return false;
    }
    this.seekingPane = '';
    this.created = undefined;
    this.desiredTerminalTab = '';
    this.missingTarget = false;
    this.select(tab, 'chat');
    this.detailSheetOpen = false;
    return true;
  }

  @Builder
  detailSheetContent() {
    if (this.detailSheet === 'tab') {
      this.manageTabSheet()
    } else if (this.detailSheet === 'history') {
      AgentHistorySheet({ service: this.service, hostId: this.hostId, identity: this.identity, worktreeId: this.worktree!.id,
        path: historyWorkspacePath(this.worktree), online: this.present && this.state === ConnectionState.Connected,
        epoch: this.connectionEpoch, unavailable: this.historyReason(),
        canReveal: this.capabilities?.includes(REVEAL_AGENT_SESSION) === true,
        canResume: this.capabilities?.includes(PHONE_RESTART_RESUME) === true,
        canDelete: this.capabilities?.includes(PHONE_DELETE) === true,
        onOpened: (snapshot: SessionTabs, sessionId: string) => this.historyOpened(snapshot, sessionId) })
    } else if (this.detailSheet === 'terminals') {
      this.terminalLayoutSheet()
    } else {
      this.toolsSheet()
    }
  }

  @Builder
  terminalLayoutSheet() {
    Scroll() {
      Column({ space: 8 }) {
        Button(localized($r('app.string.session_single_terminal')), { type: ButtonType.Normal }).width('100%').height(44)
          .borderRadius(RADIUS.control)
          .backgroundColor(this.secondaryTerminal ? $r('app.color.orca_raised') : $r('app.color.orca_list_selected'))
          .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
          .onClick(() => {
            this.secondaryTerminal = '';
            this.detailSheetOpen = false;
          })
        ForEach(otherTerminalTabs(this.tabs, this.selected?.terminal ?? ''), (tab: SessionTab) => {
          Button(tabTitle(tab), { type: ButtonType.Normal }).width('100%').height(44)
            .borderRadius(RADIUS.control)
            .backgroundColor(tab.terminal === this.secondaryTerminal ?
              $r('app.color.orca_list_selected') : $r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
            .accessibilityText(localizedArgs($r('app.string.session_show_tab'), tabTitle(tab)))
            .onClick(() => {
              this.secondaryTerminal = tab.terminal ?? '';
              this.detailSheetOpen = false;
            })
        }, (tab: SessionTab) => JSON.stringify([tab.terminal, tabTitle(tab)]))
      }.width('100%').padding(16)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  private secondaryWindow(primary: string): SessionTab[] {
    return otherTerminalTabs(this.tabs, primary).filter(tab => tab.terminal === this.secondaryTerminal);
  }

  @Builder
  terminalColumn(terminal: string, title: string, labeled: boolean, view?: SessionView) {
    Column() {
      if (labeled) {
        Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding(6)
          .backgroundColor($r('app.color.orca_panel'))
      }
      TerminalPane({ service: this.service, hostId: this.hostId, terminal, drafts: this.drafts,
        onVisibleTail: (info: VisibleTail) => {
          if (view) this.visibleTail(view, info);
        },
        online: this.present && this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch })
        .layoutWeight(1)
        .onVisibleAreaChange([0], (visible: boolean) => {
          if (view) this.viewVisibility(view, visible);
        })
        .onDisAppear(() => {
          if (view) this.viewVisibility(view, false);
        })
    }.layoutWeight(1).constraintSize({ minWidth: 0, minHeight: 0 }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  terminalLayout(view: SessionView) {
    Flex({ direction: this.wideTerminalArea ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Stretch }) {
      this.terminalColumn(view.target, this.selected ? tabTitle(this.selected) : localized($r('app.string.session_tab_terminal')),
        this.secondaryTerminal.length > 0, view)
      ForEach(this.secondaryWindow(view.target), (tab: SessionTab) => {
        Divider().vertical(this.wideTerminalArea).color($r('app.color.orca_outline'))
        this.terminalColumn(tab.terminal!, tabTitle(tab), true)
      }, (tab: SessionTab) => JSON.stringify([tab.terminal, tabTitle(tab)]))
    }.width('100%').height('100%')
      .onAreaChange((_, area) => {
        this.wideTerminalArea = parseFloat(area.width.toString()) >= 720;
      })
  }

  private openHistory(): void {
    if (this.state === ConnectionState.Connected && !this.historyReason()) {
      this.detailSheet = 'history';
      this.detailSheetOpen = true;
    }
  }

  @Builder
  toolsSheet() {
    WorkspaceTools({ service: this.service, tree: this.worktree, hostId: this.hostId, initialMode: this.toolsMode,
      caps: this.worktree?.isArchived ? [] : this.capabilities ?? [],
      guard: (check: () => boolean) => this.canCloseFiles = check,
      requestedDiff: this.requestedDiff, online: this.present && this.state === ConnectionState.Connected, epoch: this.connectionEpoch,
      canReference: this.mode === 'chat' && !!this.selected?.sessionId && !this.activeDraft.busy &&
        !this.activeDraft.pendingSend && !this.activeDraft.pendingCommand,
      onReference: (path: string) => this.referenceFile(path) })
  }

  private sessionMenuGroups(): SessionMenuGroup[] {
    return buildSessionMenu({
      connected: this.state === ConnectionState.Connected, mode: this.mode, selected: this.selected,
      tabs: this.tabs, tabsReady: this.tabsReady, capabilities: this.capabilities,
      historyReason: this.historyReason(), unavailableWrites: this.unavailableWrites,
      archived: this.worktree?.isArchived === true, busy: this.tabActionBusy || this.terminalBusy,
      canDelete: this.capabilities?.includes(PHONE_DELETE) === true
    });
  }

  private runSessionMenuAction(item: SessionMenuItem): void {
    if (!item.enabled || !this.visible || (item.tabId && item.tabId !== this.selectedId)) {
      return;
    }
    if (item.id === 'commands') {
      this.commandMenuRequest++;
      return;
    }
    if (item.id === 'history') {
      this.openHistory();
      return;
    }
    if (item.id === 'files' || item.id === 'git' || item.id === 'pr') {
      this.openTools(item.id);
      return;
    }
    if (item.id === 'terminal-layout') {
      this.detailSheet = 'terminals';
      this.detailSheetOpen = true;
      return;
    }
    if (item.id === 'view-terminal' && this.selected) {
      this.select(this.selected, 'terminal');
      return;
    }
    if (item.id === 'back-chat' && this.selected) {
      this.select(this.selected, 'chat');
      return;
    }
    if (item.id === 'close-completed') {
      this.confirmCloseCompleted();
      return;
    }
    const tab = this.tabs.find(row => row.id === item.tabId);
    if (!tab) {
      return;
    }
    if (item.id === 'delete') {
      this.confirmChatDelete(tab);
      return;
    }
    if (item.id === 'rename') {
      this.beginTabAction('rename', tab, this.tabScope(), this.connectionEpoch);
      return;
    }
    if (item.id === 'close') {
      this.beginTabAction('close', tab, this.tabScope(), this.connectionEpoch);
    }
  }

  private sessionActions(): MenuElement[] {
    const actions: MenuElement[] = [];
    if (this.state !== ConnectionState.Connected) {
      return actions;
    }
    this.sessionMenuGroups().forEach((group: SessionMenuGroup) => {
      if (!group.items.length) {
        return;
      }
      actions.push({ value: group.label, enabled: false, action: () => {} });
      group.items.forEach((item: SessionMenuItem) => {
        actions.push({ value: item.reason ? item.label + ' · ' + item.reason : item.label,
          enabled: item.enabled, action: () => this.runSessionMenuAction(item) });
      });
    });
    return actions;
  }

  @Builder
  sessionContent() {
    Column() {
      Column() {
        DetailHeader({
          title: this.headerTitleText(),
          newTabAction: this.newTabHeaderAction(),
          tabAction: this.tabsAction(), showBottomBorder: true,
          hostName: this.hostName,
          state: this.state, status: this.headerSubtitleText(), transport: this.transport,
          tabState: this.selected?.chatStatus?.interrupted || this.selected?.agentStatus?.interrupted ? 'interrupted' :
            this.selected?.chatStatus?.state ?? this.selected?.agentStatus?.state ?? this.selected?.status ?? '',
          showBack: this.showBack,
          surface: 'orca_chat_canvas',
          infoTitle: worktreeTitle(this.worktree!),
          branch: this.worktree!.branch?.replace(/^refs\/heads\//, '') ?? '',
          path: this.worktree!.path ?? '',
          actions: this.sessionActions(), onBack: this.onBack, onRefresh: () => this.refresh()
        })
      }.width('100%')
      .bindSheet($$this.launchOpen, this.newTabSheet(), {
        title: { title: this.agentOpen ? localized($r('app.string.session_new_agent')) :
          localized($r('app.string.ws_new_tab')) },
        height: SheetSize.MEDIUM, showClose: true, backgroundColor: $r('app.color.orca_background'),
        onWillDismiss: (action: DismissSheetAction) => {
          if (!this.launchDraft.busy) {
            action.dismiss();
          }
        },
        onDisappear: () => {
          if (!this.launchOpen) {
            this.agentOpen = false;
            this.launchAgent = '';
            this.launchAutoSubmit = false;
          }
        }
      })
      Stack({ alignContent: Alignment.Top }) {
        Column() {
          if (this.views.length > 0) {
            Column() {
              ForEach(this.views, (view: SessionView) => {
                if (view.kind === 'chat') {
                  ChatPane({ service: this.service, hostId: this.hostId, sessionId: view.target,
                    gestureInset: this.gestureInset, draft: this.activeDraft, disclosures: this.disclosures,
                    worktreeId: this.worktree!.id, cacheTabId: this.selected?.id ?? this.selectedId,
                    onDiff: (path: string) => this.openTools('git', path),
                    onOpenFile: (url: string): boolean => this.openWorkspaceFileLink(url),
                    onReplace: (id: string) => {
                      if (this.visible && this.views[0]?.key === view.key) {
                        this.createdSession(id, this.selected ? tabAgent(this.selected) : '');
                      }
                    },
                    agent: this.selected ? tabAgent(this.selected) : '',
                    hostWorking: (this.selected?.chatStatus ?? this.selected?.agentStatus)?.state === 'working',
                    hostInterrupted: (this.selected?.chatStatus ?? this.selected?.agentStatus)?.interrupted === true,
                    openUnread: this.isChatOpenUnread(view.target),
                    commandMenuRequest: this.commandMenuRequest,
                    onVisibleTail: (info: VisibleTail) => this.visibleTail(view, info),
                    onFirstUserMessage: (sessionId: string, title: string) => {
                      if (this.visible && sessionId && sessionId === this.selected?.sessionId) {
                        this.chatTitleSessionId = sessionId;
                        this.chatFirstMessageTitle = title;
                      }
                    },
                    canOpenBotItem: this.capabilities?.includes(BOTS_ITEMS) === true,
                    onOpenItem: this.onOpenItem,
                    active: this.present, online: this.present && this.state === ConnectionState.Connected && this.tabsReady &&
                      (this.publishedChats || this.created?.sessionId === view.target) && this.selected?.sessionId === view.target,
                    connectionEpoch: this.connectionEpoch })
                    .onVisibleAreaChange([0], (visible: boolean) => this.viewVisibility(view, visible))
                    .onDisAppear(() => this.viewVisibility(view, false))
                } else if (view.kind === 'browser') {
                  BrowserPane({ service: this.service, hostId: this.hostId, worktreeId: this.worktree!.id,
                    pageId: view.target, tab: this.selected, unavailable: this.browserViewReason(),
                    online: this.present && this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch,
                    pagePrompts: this.capabilities?.includes(BROWSER_PAGE_PROMPTS) === true,
                    historyState: this.capabilities?.includes(BROWSER_HISTORY) === true,
                    canStop: this.capabilities?.includes(BROWSER_STOP) === true })
                } else {
                  this.terminalLayout(view)
                }
              }, (view: SessionView) => view.key)
            }.width('100%').layoutWeight(1)
          } else if (this.loading && !this.problem) {
            // Parent Column already applies gestureInset while views is empty.
            CenteredLoadingState({ label: localized($r('app.string.session_read_tabs')), bottomInset: 0 })
          } else if (this.missingTarget) {
            Notice({ title: localized($r('app.string.session_target_unavailable')), detail: localized($r('app.string.session_target_closed')), action: localized($r('app.string.action_refresh')),
              onAction: () => this.refresh() })
          } else if (this.selected) {
            Notice({ title: this.selected.type === 'terminal' ? localized($r('app.string.session_wait_terminal_ready')) : localized($r('app.string.session_tab_unsupported')) })
          } else if (this.state === ConnectionState.Connected && !this.tabsReady && !this.problem) {
            Notice({ title: localized($r('app.string.session_wait_tabs_publish')), action: localized($r('app.string.action_refresh')), onAction: () => this.refresh() })
          } else if (this.state === ConnectionState.Connected && !this.problem) {
            Column({ space: 12 }) {
              Text($r('app.string.session_empty')).fontSize(15).fontColor($r('app.color.orca_muted'))
              if (this.canLaunch()) {
                Button(localized($r('app.string.ws_new_tab'))).height(48).padding({ left: 20, right: 20 })
                  .borderRadius(RADIUS.control)
                  .fontColor($r('app.color.orca_on_primary')).backgroundColor($r('app.color.orca_primary'))
                  .enabled(!this.creationBusy()).focusBox(actionFocus(true)).onClick(() => this.openNewTab())
              }
            }.width('100%').layoutWeight(1).padding(16).justifyContent(FlexAlign.Center)
          }
        }.width('100%').height('100%').alignItems(HorizontalAlign.Start)

        Column({ space: 6 }) {
          if (this.connectionDisplay.visible) {
            if (this.connectionDisplay.phase === 'pair_required' || this.connectionDisplay.phase === 'unlock_required') {
              Notice({
                title: this.connectionDisplay.title,
                detail: this.connectionDisplay.detail,
                action: this.connectionDisplay.phase === 'unlock_required' ? this.connectionDisplay.actionLabel : '',
                onAction: () => this.refresh()
              })
                .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
                .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
                .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
                .border(surfaceBorder('capsule', this.theme === 'dark'))
                .borderRadius(RADIUS.surface).clip(true)
                .shadow(surfaceShadow('capsule', this.theme === 'dark'))
                .hitTestBehavior(HitTestMode.Default)
            } else {
              ConnectionBanner({
                phase: this.connectionDisplay.phase,
                message: this.connectionDisplay.title,
                actionLabel: this.connectionDisplay.actionLabel,
                showAction: this.connectionDisplay.showAction,
                floating: true,
                onAction: () => this.refresh()
              })
            }
          } else if (this.problem) {
            Notice({ title: localized($r('app.string.session_sync_problem')), detail: this.problem,
              action: localized($r('app.string.action_retry')), onAction: () => this.refresh() })
              .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
              .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
              .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
              .border(surfaceBorder('capsule', this.theme === 'dark'))
              .borderRadius(RADIUS.surface).clip(true)
              .shadow(surfaceShadow('capsule', this.theme === 'dark'))
              .hitTestBehavior(HitTestMode.Default)
          }
          if (this.terminalProblem) {
            Notice({ title: this.terminalProblem })
              .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
              .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
              .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
              .border(surfaceBorder('capsule', this.theme === 'dark'))
              .borderRadius(RADIUS.surface).clip(true)
              .shadow(surfaceShadow('capsule', this.theme === 'dark'))
              .hitTestBehavior(HitTestMode.Default)
          }
          if (this.browserProblem) {
            Notice({ title: this.browserProblem })
              .width('calc(100% - ' + (SCREEN_INSET * 2).toString() + 'vp)').margin({ top: SPACING.sm })
              .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
              .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
              .border(surfaceBorder('capsule', this.theme === 'dark'))
              .borderRadius(RADIUS.surface).clip(true)
              .shadow(surfaceShadow('capsule', this.theme === 'dark'))
              .hitTestBehavior(HitTestMode.Default)
          }
          if (this.completedProblem) {
            Notice({ title: this.completedProblem })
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
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .padding({ bottom: this.views[0]?.kind === 'chat' ? 0 : this.gestureInset })
    .hitTestBehavior(this.tabsOpen ? HitTestMode.None : HitTestMode.Default)
    .accessibilityLevel(this.tabsOpen ? 'no-hide-descendants' : 'auto')
    .backgroundColor($r('app.color.orca_chat_canvas'))
    .bindSheet($$this.detailSheetOpen, this.detailSheetContent(), {
      title: { title: this.detailSheet === 'history' ? localized($r('app.string.session_agent_history')) :
        this.detailSheet === 'tab' ?
          this.tabAction === 'close' ? localized($r('app.string.session_close_tab')) :
            localized($r('app.string.session_rename')) :
          this.detailSheet === 'terminals' ? localized($r('app.string.session_terminal_layout')) :
            localized($r('app.string.session_workspace')) },
      height: this.detailSheet === 'tab' ? SheetSize.MEDIUM : SheetSize.LARGE,
      showClose: true, backgroundColor: $r('app.color.orca_background'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.tabActionBusy && (this.detailSheet !== 'workspace' || this.canCloseFiles())) {
          action.dismiss();
        }
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      this.sessionContent()
      if (this.tabsOpen) {
        this.tabDrawer()
      }
    }.width('100%').height('100%')
  }
}

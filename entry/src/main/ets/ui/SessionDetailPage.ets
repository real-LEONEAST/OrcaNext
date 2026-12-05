import { OrcaClientService } from '../app/OrcaClientService';
import { AgentLaunchDraft, AgentLaunchSheet } from './AgentLaunchSheet';
import { AgentHistorySheet } from './AgentHistorySheet';
import { AGENT_HISTORY, REVEAL_AGENT_SESSION } from '../rpc/AgentHistory';
import { sessionIdForPane } from '../rpc/AgentActivity';
import {
  BROWSER_FLOATING_WORKSPACE, BROWSER_HISTORY, BROWSER_PAGE_PROMPTS, BROWSER_SCREENCAST, BROWSER_STOP
} from '../rpc/BrowserProtocol';
import { SessionTab, SessionTabs, SessionTabsEvent, Worktree } from '../rpc/RuntimeRpc';
import { TERMINAL_CREATE_REPLAY } from '../rpc/TerminalStream';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { ChatPane } from './ChatPane';
import { BrowserPane } from './BrowserPane';
import { Notice, actionFocus } from './Chrome';
import { DetailHeader } from './DetailHeader';
import { ChatDraft, detailKey, DisclosureState, Drafts, SessionSelection } from './models/DetailState';
import { sessionTabForPane } from './models/ChatActions';
import { historyWorkspacePath } from './models/AgentHistoryRows';
import { worktreeTitle } from './models/RecentWorktrees';
import { connectionLabel, friendlyError, sendError } from './models/Presentation';
import {
  hasAuthoritativeTabRead, isPublishedTabSnapshot, missingSessionMethod, normalizeTabName, otherTerminalTabs, publishedTab,
  reconcilePublishedTabs, SESSION_NAME_LIMIT, TabAction, tabActionKey, tabActionObserved, tabActionUnavailable,
  TERMINAL_CLOSE_TARGET, TERMINAL_NAME_LIMIT
} from './models/SessionManagement';
import { TerminalPane } from './TerminalPane';
import { WorkspaceTools } from './WorkspaceTools';
import { workspacePath, workspaceReference } from '../rpc/WorkspaceRpc';

interface SessionView {
  kind: string;
  target: string;
  key: string;
}

function typeLabel(tab: SessionTab): string {
  if (tab.sessionId) {
    return tab.terminal ? 'Agent / 终端' : 'Agent';
  }
  switch (tab.type) {
    case 'terminal': return '终端';
    case 'file':
    case 'markdown': return '文件';
    case 'browser': return '网页';
    default: return '标签';
  }
}

function tabState(tab: SessionTab): string {
  const status = tab.chatStatus ?? tab.agentStatus;
  if (status?.interrupted) {
    return '已中断';
  }
  switch (status?.state ?? tab.status) {
    case 'working': return '运行中';
    case 'waiting':
    case 'blocked': return '等待操作';
    case 'done': return '已完成';
    case 'ready': return '就绪';
    case 'error':
    case 'failed': return '出错';
    case 'pending-handle': return '等待终端';
    default: return tab.isActive ? '桌面当前标签' : '空闲';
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
  @Require service?: OrcaClientService = undefined;
  @Require worktree?: Worktree = undefined;
  @Prop hostId: string = '';
  @Require selection: SessionSelection = new SessionSelection();
  @Require drafts: Drafts = new Drafts();
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop showBack: boolean = true;
  @Prop launchOnOpen: boolean = false;
  @Prop targetPane: string = '';
  onBack: () => void = () => {};
  onTargetReady: (tab: SessionTab) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private tabsOpen: boolean = false;
  @State private launchOpen: boolean = false;
  @State private launchDraft: AgentLaunchDraft = new AgentLaunchDraft();
  private launchAfterTabs: boolean = false;
  @State private missingTarget: boolean = false;
  @State private activeDraft: ChatDraft = new ChatDraft();
  @State private tabs: SessionTab[] = [];
  @State private selectedId: string = '';
  @State private selected?: SessionTab = undefined;
  @State private views: SessionView[] = [];
  @State private mode: string = 'chat';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private connectionEpoch: number = 0;
  @State private slow: boolean = false;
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
  @State private tabName: string = '';
  @State private commandMenuRequest: number = 0;
  @State private detailSheetOpen: boolean = false;
  @State private detailSheet: string = 'workspace';
  @State private toolsMode: string = 'files';
  @State private requestedDiff: string = '';
  private submittedTabName: string | null = null;
  private capabilityRequest = 0;
  private desiredTerminalTab = '';
  private desiredBrowserPage = '';
  private browserFocusRequest = 0;
  private browserFocusTimer = -1;
  private visible = false;
  private startedEpoch = 0;
  private slowTimer = -1;
  private stopObserving?: () => void;
  private stream?: SessionSubscription;
  private generation = 0;
  private epoch = '';
  private version = -1;
  private launchSuggested = false;
  private seekingPane = '';
  private created?: SessionTab;
  private previewSession = '';

  aboutToAppear(): void {
    this.visible = true;
    this.selectedId = this.selection.tabId;
    this.mode = this.selection.mode;
    this.seekingPane = this.targetPane;
    this.restoreChatPreview();
    this.stopObserving = this.service!.observeHosts(() => this.ensureTabs());
  }

  private restoreChatPreview(): void {
    const target = this.seekingPane ? sessionIdForPane(this.seekingPane) : '';
    if (this.launchOnOpen || this.mode !== 'chat' || (this.seekingPane && !target)) {
      return;
    }
    const page = this.service!.chatTails.workspaceChat(this.hostId, this.worktree!.id, this.selectedId, target);
    if (page?.location) {
      this.selectedId = page.location.tabId;
      this.previewSession = page.sessionId;
      this.activeDraft = this.drafts.chat(this.hostId, page.sessionId);
      this.views = [{ kind: 'chat', target: page.sessionId, key: JSON.stringify([this.selectedId, 'chat', page.sessionId]) }];
    }
  }

  private ensureTabs(): void {
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    this.transport = host?.connectionTransport;
    this.connectionEpoch = host?.connectionEpoch ?? 0;
    if (this.state === ConnectionState.Connected) {
      if (this.launchOnOpen && !this.launchSuggested) {
        this.launchSuggested = true;
        this.launchOpen = true;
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
      this.tabsReady = false;
      this.loading = false;
    }
  }

  private async readCapabilities(): Promise<void> {
    const request = ++this.capabilityRequest;
    const hostId = this.hostId;
    const epoch = this.connectionEpoch;
    this.capabilitiesFailed = false;
    try {
      const status = await this.service!.rpcFor(hostId).status();
      if (request === this.capabilityRequest && this.connectedTo(hostId, epoch)) {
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
      host.connectionEpoch === epoch;
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
    this.stopTabs();
    this.cancelBrowserFocus();
  }

  private stopTabs(): void {
    this.generation++;
    this.stopSlowTimer();
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private stopSlowTimer(): void {
    clearTimeout(this.slowTimer);
    this.slow = false;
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
    this.stopTabs();
    this.startedEpoch = this.connectionEpoch;
    const generation = this.generation;
    const worktree = 'id:' + this.worktree!.id;
    this.epoch = '';
    this.version = -1;
    this.tabsReady = false;
    this.loading = this.views.length === 0;
    if (this.loading) {
      this.slowTimer = setTimeout(() => {
        if (generation === this.generation) {
          this.slow = true;
        }
      }, 4000);
    }
    this.problem = '';
    let received = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      try {
        this.stream = rpc.subscribeTabs(worktree, (event, error) => {
          if (generation !== this.generation) {
            return;
          }
          if (error || event?.type === 'end') {
            this.problem = error ? friendlyError(error, '无法同步会话标签，请重试。') : '会话标签更新已结束。';
          } else if (event && isPublishedTabSnapshot(event)) {
            received = true;
            this.applyTabs(event);
            this.stopSlowTimer();
            this.loading = false;
            this.problem = '';
          }
        });
      } catch (error) {
        this.problem = friendlyError(error as Error, '无法同步会话标签，请重试。');
      }
      const snapshot = await rpc.listTabs(worktree);
      if (generation === this.generation && !received && isPublishedTabSnapshot(snapshot)) {
        this.applyTabSnapshot(snapshot);
      }
    } catch (error) {
      if (generation === this.generation && !received) {
        this.problem = friendlyError(error as Error, '无法读取会话标签，请重试。');
      }
    } finally {
      if (generation === this.generation) {
        this.stopSlowTimer();
        this.loading = false;
      }
    }
  }

  private applyTabSnapshot(snapshot: SessionTabs): void {
    this.applyTabs({
      type: 'snapshot', publicationEpoch: snapshot.publicationEpoch, snapshotVersion: snapshot.snapshotVersion,
      activeTabId: snapshot.activeTabId, tabs: snapshot.tabs, agentSessionsUnverifiable: snapshot.agentSessionsUnverifiable,
      clientHostedPagesUnreconciled: snapshot.clientHostedPagesUnreconciled
    });
  }

  private applyTabs(event: SessionTabsEvent): void {
    const epoch = event.publicationEpoch ?? '';
    const version = event.snapshotVersion ?? 0;
    if (epoch === this.epoch && version < this.version) {
      return;
    }
    this.epoch = epoch;
    this.version = version;
    this.tabs = reconcilePublishedTabs(event, this.tabs);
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
        this.select(target, target.sessionId ? 'chat' : 'terminal');
        if (!target.sessionId && target.terminal) {
          this.targetReady();
        }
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
      this.onTargetReady(this.selected);
      this.seekingPane = '';
    }
  }

  private createdSession(sessionId: string, agent: string): void {
    this.cancelBrowserFocus();
    this.launchOpen = false;
    this.seekingPane = '';
    this.missingTarget = false;
    const published = this.tabs.find(tab => tab.sessionId === sessionId);
    this.created = published ? undefined : { id: sessionId, type: 'agent-session', title: '新会话', isActive: true,
      sessionId, agent };
    this.select(published ?? this.created, 'chat');
    this.loadTabs();
  }

  private canLaunch(): boolean {
    return this.state === ConnectionState.Connected && this.worktree?.isArchived !== true;
  }

  private browserSupport(): string {
    if (!this.capabilities) {
      return this.capabilitiesFailed ? '请刷新会话确认电脑的浏览器能力' : '正在确认电脑的浏览器能力';
    }
    return this.capabilities.includes(BROWSER_SCREENCAST) ? '' : '这台电脑暂不支持远程浏览器画面';
  }

  private browserViewReason(): string {
    if (!this.tabsReady) {
      return '正在等待电脑同步网页标签';
    }
    if (this.selected?.clientHost || this.selected?.placement?.kind === 'client') {
      return '该网页由另一台桌面设备显示，请在对应电脑上打开。';
    }
    return this.browserSupport() || (this.selected?.browserPageId ? '' : '电脑尚未提供这个网页的标识');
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
    this.tabsOpen = false;
    this.select(tab, 'browser');
    return true;
  }

  private async createBrowser(): Promise<void> {
    if (!this.canCreateBrowser() || this.browserBusy || this.tabActionBusy) {
      return;
    }
    this.cancelBrowserFocus();
    const request = this.browserFocusRequest;
    const host = this.hostId;
    const worktree = this.worktree!.id;
    const epoch = this.connectionEpoch;
    const sameWorkspace = (): boolean => this.visible && worktree === this.worktree?.id && host === this.hostId;
    const current = (): boolean => sameWorkspace() && request === this.browserFocusRequest && this.connectedTo(host, epoch);
    this.browserBusy = true;
    this.browserProblem = '';
    try {
      const page = await this.service!.rpcFor(host).browser.createTab(worktree, epoch);
      if (current()) {
        this.seekingPane = '';
        this.created = undefined;
        this.desiredTerminalTab = '';
        this.missingTarget = false;
        this.desiredBrowserPage = page;
        if (!this.focusBrowserPage()) {
          this.browserFocusTimer = setTimeout(() => {
            if (current()) {
              this.cancelBrowserFocus();
              this.browserProblem = '电脑已创建网页标签。请刷新会话后从标签列表打开。';
            }
          }, 12000);
          this.loadTabs();
        }
      }
    } catch (error) {
      if (current()) {
        this.browserCreateUnavailable = missingSessionMethod(error as Error);
        this.browserProblem = this.browserCreateUnavailable ? '请更新桌面 Orca 以从手机新建网页标签。' :
          sendError(error as Error, '电脑未确认新建网页标签，请检查标签列表。');
        this.loadTabs();
      } else if (sameWorkspace() && error instanceof RpcError && ['timeout', 'disconnected'].includes(error.code)) {
        this.browserProblem = '未收到电脑确认。请在连接恢复后查看网页标签。';
      }
    } finally {
      if (sameWorkspace()) {
        this.browserBusy = false;
      }
    }
  }

  private openTools(mode: string, path: string = ''): void {
    const relative = path ? workspacePath(path) : '';
    if (path && !relative) {
      return;
    }
    this.toolsMode = mode;
    this.requestedDiff = relative;
    this.detailSheet = 'workspace';
    this.detailSheetOpen = true;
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
    if (!this.canLaunch() || this.terminalBusy || this.tabActionBusy) {
      return;
    }
    this.cancelBrowserFocus();
    const rpc = this.service!.rpcFor(this.hostId);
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
      if (this.visible) {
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
      if (this.visible) {
        this.terminalProblem = sendError(error as Error, '未能确认终端已创建。请查看电脑返回的标签。');
        this.loadTabs();
      }
    } finally {
      this.terminalBusy = false;
    }
  }

  private tabActionReason(action: TabAction, tab: SessionTab, tabs: SessionTab[]): string {
    if (this.worktree?.isArchived) {
      return '工作区已归档';
    }
    if (this.unavailableWrites.includes(tabActionKey(action, tab))) {
      return '需更新桌面 Orca';
    }
    if (action === 'rename' && tab.type === 'agent-session' && !this.capabilities && this.capabilitiesFailed) {
      return '请刷新会话确认电脑能力';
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
      this.tabActionProblem = '请输入 1 到 ' + limit.toString() + ' 个字符的名称。';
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
          this.tabActionProblem = '电脑尚未同步这个标签，请稍后重试。';
          return;
        }
        const tab = publishedTab(before.tabs, target);
        if (!tab) {
          this.tabActionProblem = '这个标签已变化，请刷新会话后重新打开此操作。';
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
          this.tabActionProblem = '连接有变化，请在连接恢复后核对结果。';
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
      this.tabActionProblem = '电脑尚未同步本次结果，请稍后核对。';
    } catch (error) {
      if (!currentPage()) {
        return;
      }
      if (writing && missingSessionMethod(error as Error)) {
        if (this.connectionEpoch === epoch) {
          this.unavailableWrites = this.unavailableWrites.concat([tabActionKey(action, target)]);
        }
        this.tabActionProblem = '请更新桌面 Orca 以使用此操作。';
      } else if (writing && error instanceof RpcError &&
        ['timeout', 'disconnected', 'protocol'].includes(error.code)) {
        this.tabActionCheck = true;
        this.tabActionProblem = '未收到电脑的确认，请核对结果。';
      } else if (error instanceof RpcError && error.code === 'tab_close_refused' && error.message === 'stale-terminal') {
        this.tabActionProblem = '终端已变化，请刷新会话后再操作。';
      } else {
        this.tabActionProblem = friendlyError(error as Error, this.tabActionCheck ? '无法核对结果，请重试。' :
          action === 'close' ? '电脑未能关闭这个标签。' : '电脑未能保存新名称。');
      }
    } finally {
      this.tabActionBusy = false;
    }
  }

  private closeTabsForLaunch(): void {
    this.launchAfterTabs = true;
    this.tabsOpen = false;
  }

  private tabsClosed(): void {
    if (this.launchAfterTabs) {
      this.launchAfterTabs = false;
      this.launchOpen = this.canLaunch();
    }
  }

  private select(tab?: SessionTab, mode?: string): void {
    const previous = this.selectedId;
    this.selectedId = tab?.id ?? '';
    this.selection.tabId = this.selectedId;
    this.selected = tab;
    if (tab?.type === 'browser') {
      this.selectMode('browser');
      return;
    }
    if (previous !== this.selectedId || this.mode === 'browser') {
      this.mode = tab?.sessionId ? 'chat' : 'terminal';
    }
    if (this.mode === 'terminal' && !tab?.terminal && tab?.sessionId) {
      this.mode = 'chat';
    } else if (this.mode === 'chat' && !tab?.sessionId && tab?.terminal) {
      this.mode = 'terminal';
    }
    this.selectMode(mode ?? this.mode);
  }

  private selectMode(kind: string): void {
    this.mode = kind;
    this.selection.mode = kind;
    const target = kind === 'browser' ? this.selected?.browserPageId :
      kind === 'chat' ? this.selected?.sessionId : kind === 'terminal' ? this.selected?.terminal : undefined;
    if (!target && kind !== 'browser') {
      this.views = [];
      return;
    }
    if (kind === 'terminal' && target === this.secondaryTerminal) {
      this.secondaryTerminal = '';
    }
    const key = kind === 'browser' ? JSON.stringify([this.hostId, this.worktree?.id, this.selectedId, kind, target]) :
      JSON.stringify([this.selectedId, kind, target]);
    if (key !== this.views[0]?.key) {
      if (kind === 'chat') {
        this.activeDraft = this.drafts.chat(this.hostId, target!);
      }
      this.views = [{ kind, target: target ?? '', key }];
    }
  }

  @Builder
  tabRow(tab: SessionTab, mode: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        SymbolGlyph(mode === 'chat' ? $r('sys.symbol.message') : mode === 'terminal' ?
          $r('sys.symbol.code_square') : $r('sys.symbol.doc'))
          .fontSize(21).fontColor([$r('app.color.orca_muted')])
        Column({ space: 3 }) {
          Text(tabTitle(tab) + (mode === 'terminal' && tab.sessionId ? ' · 终端' : ''))
            .fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text([tabAgent(tab), tabState(tab), tab.isActive && tabState(tab) !== '桌面当前标签' ?
            '桌面当前标签' : ''].filter(part => part).join(' · '))
            .fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (tab.id === this.selectedId && mode === this.mode) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(20).fontColor([$r('app.color.orca_accent')])
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor(tab.id === this.selectedId && mode === this.mode ?
        $r('app.color.orca_soft_accent') : Color.Transparent)
      .accessibilityText(tabTitle(tab) + (mode === 'terminal' ? '，终端' : '') +
        '，' + tabState(tab) + (tab.id === this.selectedId && mode === this.mode ? '，当前标签' : ''))
      .onClick(() => {
        this.cancelBrowserFocus();
        this.seekingPane = '';
        this.created = undefined;
        this.desiredTerminalTab = '';
        this.missingTarget = false;
        this.select(tab, mode);
        this.tabsOpen = false;
      })
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  @Builder
  tabSheet() {
    List() {
      if (this.canCreateBrowser()) {
        ListItem() {
          Button(this.browserBusy ? '正在新建网页标签…' : '新建网页标签', { type: ButtonType.Normal })
            .width('100%').height(44).enabled(!this.browserBusy && !this.tabActionBusy)
            .focusBox(actionFocus()).onClick(() => this.createBrowser())
        }
      }
      if (this.browserProblem) {
        ListItem() {
          Text(this.browserProblem).fontSize(13).fontColor($r('app.color.orca_muted')).padding(8)
        }
      }
      if (this.canLaunch()) {
        ListItem() {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 12 }) {
              SymbolGlyph($r('sys.symbol.plus')).fontSize(19).fontColor([$r('app.color.orca_accent')])
              Text('新建 Agent 会话').fontSize(15).fontColor($r('app.color.orca_accent'))
            }.width('100%')
          }.width('100%').height(48).padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent)
            .accessibilityText('新建 Agent 会话').focusBox(actionFocus())
            .onClick(() => this.closeTabsForLaunch())
        }
        ListItem() {
          Button(this.terminalCreateId ? '核对新建终端' : '新建终端', { type: ButtonType.Normal })
            .width('100%').height(44).enabled(!this.terminalBusy).onClick(() => this.createTerminal())
        }
      }
      ForEach(this.tabs, (tab: SessionTab) => {
        ListItem() {
          Column() {
            this.tabRow(tab, tab.type === 'browser' ? 'browser' : tab.sessionId ? 'chat' :
              tab.terminal ? 'terminal' : 'unsupported')
            if (tab.sessionId && tab.terminal) {
              this.tabRow(tab, 'terminal')
            }
          }
        }
      }, (tab: SessionTab) => JSON.stringify(tab))
    }.width('100%').height('100%').padding({ left: 12, right: 12, top: 8, bottom: 12 })
  }

  @Builder
  launchSheet() {
    AgentLaunchSheet({ service: this.service, hostId: this.hostId, worktreeId: this.worktree!.id,
      draft: this.launchDraft, onCreated: (sessionId: string, agent: string) => this.createdSession(sessionId, agent) })
  }

  @Builder
  manageTabSheet() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.tabActionTarget) {
          Text(tabTitle(this.tabActionTarget)).width('100%').fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.tabAction === 'rename') {
            TextInput({ text: this.tabName, placeholder: '输入新名称' }).width('100%')
              .accessibilityText('新名称')
              .maxLength(this.tabActionTarget.type === 'terminal' ? TERMINAL_NAME_LIMIT : SESSION_NAME_LIMIT)
              .enabled(this.canSubmitTabAction() && !this.tabActionCheck)
              .onChange(value => {
                this.tabName = value;
                this.tabActionProblem = '';
              })
          } else {
            Text(this.tabActionTarget.type === 'terminal' ? '关闭后，此终端及其中运行的程序将结束。' :
              this.tabActionTarget.type === 'agent-session' ? '关闭后，此会话中运行的智能体可能停止。' :
                '确认关闭这个标签。')
              .fontSize(14).fontColor($r('app.color.orca_muted')).width('100%')
          }
        }
        if (this.tabActionProblem) {
          Text(this.tabActionProblem).fontSize(13).fontColor($r('app.color.orca_danger')).width('100%')
        } else if (this.state !== ConnectionState.Connected) {
          Text('电脑连接已断开。').fontSize(13).fontColor($r('app.color.orca_muted'))
        } else if (this.tabActionEpoch !== this.connectionEpoch && !this.tabActionCheck) {
          Text('连接已切换，请重新打开此操作。').fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        Button(this.tabActionBusy ? '正在向电脑确认…' : this.tabActionCheck ? '核对结果' :
          this.tabAction === 'close' ? '确认关闭标签' : '保存名称')
          .width('100%').constraintSize({ minHeight: 44 })
          .backgroundColor(this.tabAction === 'close' && !this.tabActionCheck ?
            $r('app.color.orca_danger') : $r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary')).enabled(this.canSubmitTabAction())
          .focusBox(actionFocus(true)).onClick(() => this.submitTabAction())
        if (this.tabAction === 'rename' && this.tabActionTarget?.type === 'terminal' && !this.tabActionCheck) {
          Button('恢复终端默认名称', { type: ButtonType.Normal }).width('100%').height(44)
            .enabled(this.canSubmitTabAction()).focusBox(actionFocus()).onClick(() => this.submitTabAction(true))
        }
        Button('取消', { type: ButtonType.Normal }).width('100%').height(44)
          .enabled(!this.tabActionBusy).focusBox(actionFocus()).onClick(() => this.detailSheetOpen = false)
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  private historyReason(): string {
    if (!historyWorkspacePath(this.worktree)) {
      return '当前工作区暂不支持';
    }
    if (!this.capabilities) {
      return this.capabilitiesFailed ? '请刷新会话确认电脑能力' : '正在确认电脑能力';
    }
    return this.capabilities.includes(AGENT_HISTORY) ? '' : '需更新桌面 Orca';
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
      AgentHistorySheet({ service: this.service, hostId: this.hostId, worktreeId: this.worktree!.id,
        path: historyWorkspacePath(this.worktree), online: this.state === ConnectionState.Connected,
        epoch: this.connectionEpoch, unavailable: this.historyReason(),
        canReveal: this.capabilities?.includes(REVEAL_AGENT_SESSION) === true,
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
        Button('单终端', { type: ButtonType.Normal }).width('100%').height(44)
          .backgroundColor(this.secondaryTerminal ? $r('app.color.orca_raised') : $r('app.color.orca_list_selected'))
          .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
          .onClick(() => {
            this.secondaryTerminal = '';
            this.detailSheetOpen = false;
          })
        ForEach(otherTerminalTabs(this.tabs, this.selected?.terminal ?? ''), (tab: SessionTab) => {
          Button(tabTitle(tab), { type: ButtonType.Normal }).width('100%').height(44)
            .backgroundColor(tab.terminal === this.secondaryTerminal ?
              $r('app.color.orca_list_selected') : $r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_ink')).focusBox(actionFocus())
            .accessibilityText('同时显示 ' + tabTitle(tab))
            .onClick(() => {
              this.secondaryTerminal = tab.terminal ?? '';
              this.detailSheetOpen = false;
            })
        }, (tab: SessionTab) => JSON.stringify([tab.terminal, tabTitle(tab)]))
      }.width('100%').padding(16)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  private secondaryWindow(primary: string): SessionTab[] {
    return otherTerminalTabs(this.tabs, primary).filter(tab => tab.terminal === this.secondaryTerminal);
  }

  @Builder
  terminalColumn(terminal: string, title: string, labeled: boolean) {
    Column() {
      if (labeled) {
        Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding(6)
          .backgroundColor($r('app.color.orca_panel'))
      }
      TerminalPane({ service: this.service, hostId: this.hostId, terminal, drafts: this.drafts,
        online: this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch })
        .layoutWeight(1)
    }.layoutWeight(1).constraintSize({ minWidth: 0, minHeight: 0 }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  terminalLayout(primary: string) {
    Flex({ direction: this.wideTerminalArea ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Stretch }) {
      this.terminalColumn(primary, this.selected ? tabTitle(this.selected) : '终端',
        this.secondaryTerminal.length > 0)
      ForEach(this.secondaryWindow(primary), (tab: SessionTab) => {
        Divider().vertical(this.wideTerminalArea).color($r('app.color.orca_outline'))
        this.terminalColumn(tab.terminal!, tabTitle(tab), true)
      }, (tab: SessionTab) => JSON.stringify([tab.terminal, tabTitle(tab)]))
    }.width('100%').height('100%')
      .onAreaChange((_, area) => {
        this.wideTerminalArea = parseFloat(area.width.toString()) >= 720;
      })
  }

  private addTabAction(actions: MenuElement[], action: TabAction, label: string, tab: SessionTab): void {
    const reason = this.tabsReady && publishedTab(this.tabs, tab) ? this.tabActionReason(action, tab, this.tabs) :
      '等待电脑同步标签';
    const epoch = this.connectionEpoch;
    const scope = this.tabScope();
    actions.push({
      value: reason ? label + ' · ' + reason : label,
      enabled: !reason && !this.tabActionBusy && !this.terminalBusy,
      action: () => this.beginTabAction(action, tab, scope, epoch)
    });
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
      requestedDiff: this.requestedDiff, online: this.state === ConnectionState.Connected, epoch: this.connectionEpoch,
      canReference: this.mode === 'chat' && !!this.selected?.sessionId && !this.activeDraft.busy &&
        !this.activeDraft.pendingSend && !this.activeDraft.pendingCommand,
      onReference: (path: string) => this.referenceFile(path) })
  }

  private sessionActions(): MenuElement[] {
    const actions: MenuElement[] = [];
    if (this.state !== ConnectionState.Connected) {
      return actions;
    }
    if (!this.tabs.length && !this.tabsReady && this.canCreateBrowser()) {
      actions.push({ value: '新建网页标签', enabled: !this.browserBusy && !this.tabActionBusy,
        action: () => this.createBrowser() });
    }
    if (this.mode === 'chat' && this.selected?.sessionId) {
      actions.push({ value: '快捷命令', action: () => this.commandMenuRequest++ });
    }
    if (this.selected?.sessionId && this.selected.terminal) {
      const mode = this.mode === 'chat' ? 'terminal' : 'chat';
      actions.push({ value: mode === 'terminal' ? '查看会话终端' : '返回 Agent 聊天',
        action: () => this.select(this.selected, mode) });
    }
    const tab = this.selected;
    if (tab) {
      this.addTabAction(actions, 'rename', '重命名', tab);
      if (this.mode === 'terminal' && tab.terminal && otherTerminalTabs(this.tabs, tab.terminal).length) {
        actions.push({ value: '终端布局', action: () => {
          this.detailSheet = 'terminals';
          this.detailSheetOpen = true;
        } });
      }
    }
    const historyReason = this.historyReason();
    actions.push({ value: historyReason ? '智能体历史 · ' + historyReason : '智能体历史',
      enabled: !historyReason, action: () => this.openHistory() });
    actions.push({ value: '文件', action: () => this.openTools('files') },
      { value: 'Git 改动', action: () => this.openTools('git') },
      { value: 'PR 检查', action: () => this.openTools('pr') });
    if (tab) {
      this.addTabAction(actions, 'close', '关闭标签', tab);
    }
    return actions;
  }

  build() {
    Column() {
      Column() {
        DetailHeader({
          title: worktreeTitle(this.worktree!),
          state: this.state, status: this.state === ConnectionState.Connected && this.selected ?
            tabState(this.selected) : '', transport: this.transport,
          tabState: this.selected?.chatStatus?.interrupted || this.selected?.agentStatus?.interrupted ? 'interrupted' :
            this.selected?.chatStatus?.state ?? this.selected?.agentStatus?.state ?? this.selected?.status ?? '',
          showBack: this.showBack,
          infoTitle: worktreeTitle(this.worktree!),
          branch: this.worktree!.branch?.replace(/^refs\/heads\//, '') ?? '',
          path: this.worktree!.path ?? '',
          actions: this.sessionActions(), onBack: this.onBack, onRefresh: () => this.refresh()
        })
        .bindSheet($$this.launchOpen, this.launchSheet(), {
          title: { title: '新建 Agent 会话' }, height: SheetSize.MEDIUM, showClose: true,
          backgroundColor: $r('app.color.orca_panel'),
          onWillDismiss: (action: DismissSheetAction) => {
            if (!this.launchDraft.busy) {
              action.dismiss();
            }
          }
        })
      }.width('100%')
      .bindSheet($$this.tabsOpen, this.tabSheet(), {
        title: { title: '会话标签' }, height: SheetSize.MEDIUM, showClose: true,
        backgroundColor: $r('app.color.orca_background'), onDisappear: () => this.tabsClosed()
      })
      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.state === ConnectionState.Connecting || this.state === ConnectionState.Reconnecting ?
          connectionLabel(this.state, this.transport) : '连接已断开',
          action: '重连', onAction: () => this.refresh() })
      } else if (this.slow || this.problem) {
        Notice({ title: this.slow ? '电脑响应较慢' : '会话同步遇到问题', detail: this.problem,
          action: '重试', onAction: () => this.refresh() })
      }
      if (this.terminalProblem) {
        Notice({ title: this.terminalProblem })
      }
      if (this.browserProblem) {
        Notice({ title: this.browserProblem })
      }
      if (this.tabs.length > 0) {
        Row({ space: 8 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              Text(this.selected ? tabTitle(this.selected) +
                (this.mode === 'terminal' && this.selected.sessionId ? ' · 终端' : '') : '会话标签')
                .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              Text(this.tabs.length.toString()).fontSize(12).fontColor($r('app.color.orca_muted'))
                .padding({ left: 5, right: 5, top: 2, bottom: 2 }).borderRadius(5)
                .border({ width: 1, color: $r('app.color.orca_outline') })
            }.width('100%')
          }.layoutWeight(1).height(44).padding({ left: 10, right: 10 }).borderRadius(5)
            .backgroundColor($r('app.color.orca_raised')).accessibilityText('切换会话标签')
            .onClick(() => this.tabsOpen = true).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        }.width('100%').padding({ left: 8, right: 8, top: 2, bottom: 2 })
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
      }
      if (this.views.length > 0) {
        Column() {
          ForEach(this.views, (view: SessionView) => {
            if (view.kind === 'chat') {
              ChatPane({ service: this.service, hostId: this.hostId, sessionId: view.target,
                draft: this.activeDraft, disclosures: this.disclosures,
                worktreeId: this.worktree!.id, cacheTabId: this.selected?.id ?? '',
                onDiff: (path: string) => this.openTools('git', path),
                onReplace: (id: string) => {
                  if (this.visible && this.views[0]?.key === view.key) {
                    this.createdSession(id, this.selected ? tabAgent(this.selected) : '');
                  }
                },
                agent: this.selected ? tabAgent(this.selected) : '',
                hostWorking: (this.selected?.chatStatus ?? this.selected?.agentStatus)?.state === 'working',
                hostInterrupted: (this.selected?.chatStatus ?? this.selected?.agentStatus)?.interrupted === true,
                commandMenuRequest: this.commandMenuRequest,
                onReady: () => this.targetReady(),
                online: this.state === ConnectionState.Connected && this.selected?.sessionId === view.target,
                connectionEpoch: this.connectionEpoch })
            } else if (view.kind === 'browser') {
              BrowserPane({ service: this.service, hostId: this.hostId, worktreeId: this.worktree!.id,
                pageId: view.target, tab: this.selected, unavailable: this.browserViewReason(),
                online: this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch,
                pagePrompts: this.capabilities?.includes(BROWSER_PAGE_PROMPTS) === true,
                historyState: this.capabilities?.includes(BROWSER_HISTORY) === true,
                canStop: this.capabilities?.includes(BROWSER_STOP) === true })
            } else {
              this.terminalLayout(view.target)
            }
          }, (view: SessionView) => view.key)
        }.width('100%').layoutWeight(1)
      } else if (this.loading && !this.slow) {
        Notice({ title: '正在读取会话标签…' })
      } else if (this.missingTarget) {
        Notice({ title: '目标会话暂不可用', detail: '会话可能已在电脑上关闭。', action: '刷新',
          onAction: () => this.refresh() })
      } else if (this.selected) {
        Notice({ title: this.selected.type === 'terminal' ? '等待终端就绪' : '此标签暂不支持打开' })
      } else if (this.state === ConnectionState.Connected && !this.tabsReady && !this.problem && !this.slow) {
        Notice({ title: '等待电脑发布会话标签', action: '刷新', onAction: () => this.refresh() })
      } else if (this.state === ConnectionState.Connected && !this.problem && !this.slow) {
        Column({ space: 12 }) {
          Text('这个工作区还没有会话').fontSize(15).fontColor($r('app.color.orca_muted'))
          if (this.canLaunch()) {
            Button('新建 Agent 会话').height(48).padding({ left: 20, right: 20 })
              .fontColor($r('app.color.orca_on_primary')).backgroundColor($r('app.color.orca_primary'))
              .focusBox(actionFocus(true)).onClick(() => this.launchOpen = true)
            Button(this.terminalCreateId ? '核对新建终端' : '新建终端', { type: ButtonType.Normal })
              .enabled(!this.terminalBusy).onClick(() => this.createTerminal())
          }
          if (this.canCreateBrowser()) {
            Button(this.browserBusy ? '正在新建网页标签…' : '新建网页标签', { type: ButtonType.Normal })
              .enabled(!this.browserBusy && !this.tabActionBusy).focusBox(actionFocus()).onClick(() => this.createBrowser())
          }
        }.width('100%').layoutWeight(1).padding(16).justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.orca_chat_canvas'))
    .bindSheet($$this.detailSheetOpen, this.detailSheetContent(), {
      title: { title: this.detailSheet === 'history' ? '智能体历史' : this.detailSheet === 'tab' ?
        this.tabAction === 'close' ? '关闭标签' : '重命名' :
        this.detailSheet === 'terminals' ? '终端布局' : '工作区' },
      height: this.detailSheet === 'tab' ? SheetSize.MEDIUM : SheetSize.LARGE,
      showClose: true, backgroundColor: $r('app.color.orca_background'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.tabActionBusy) {
          action.dismiss();
        }
      }
    })
  }
}

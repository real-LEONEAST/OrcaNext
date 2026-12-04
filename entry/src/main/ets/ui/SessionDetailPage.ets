import { OrcaClientService } from '../app/OrcaClientService';
import { AgentLaunchDraft, AgentLaunchSheet } from './AgentLaunchSheet';
import { SessionTab, SessionTabsEvent, Worktree } from '../rpc/RuntimeRpc';
import { TERMINAL_CREATE_REPLAY } from '../rpc/TerminalStream';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { ChatPane } from './ChatPane';
import { Notice, actionFocus } from './Chrome';
import { DetailHeader } from './DetailHeader';
import { ChatDraft, DisclosureState, Drafts, SessionSelection } from './models/DetailState';
import { sessionTabForPane } from './models/ChatActions';
import { worktreeTitle } from './models/RecentWorktrees';
import { connectionLabel, friendlyError, sendError } from './models/Presentation';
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
  @State private terminalEditOpen: boolean = false;
  @State private closeTerminalOpen: boolean = false;
  @State private terminalTitle: string = '';
  @State private terminalCreateId: string = '';
  @State private terminalProblem: string = '';
  @State private toolsOpen: boolean = false;
  @State private toolsMode: string = 'files';
  @State private requestedDiff: string = '';
  private terminalTarget = '';
  private terminalCreateReplay = false;
  private desiredTerminalTab = '';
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

  aboutToAppear(): void {
    this.visible = true;
    this.selectedId = this.selection.tabId;
    this.mode = this.selection.mode;
    this.seekingPane = this.targetPane;
    this.stopObserving = this.service!.observeHosts(() => this.ensureTabs());
  }

  private ensureTabs(): void {
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    this.connectionEpoch = host?.connectionEpoch ?? 0;
    if (this.state === ConnectionState.Connected) {
      if (this.launchOnOpen && !this.launchSuggested) {
        this.launchSuggested = true;
        this.launchOpen = true;
      }
      if (this.startedEpoch !== this.connectionEpoch) {
        const epoch = this.connectionEpoch;
        this.service!.rpcFor(this.hostId).status().then(status => {
          if (this.visible && this.connectionEpoch === epoch) {
            this.terminalCreateReplay = status.capabilities?.includes(TERMINAL_CREATE_REPLAY) === true;
          }
        }).catch(() => {});
        this.loadTabs();
      }
    } else {
      this.startedEpoch = 0;
      this.stopTabs();
      this.loading = false;
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
    this.stopTabs();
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
    this.loading = true;
    this.slowTimer = setTimeout(() => {
      if (generation === this.generation) {
        this.slow = true;
      }
    }, 4000);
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
          } else if (event?.tabs) {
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
      if (generation === this.generation && !received) {
        const event: SessionTabsEvent = {
          type: 'snapshot', publicationEpoch: snapshot.publicationEpoch, snapshotVersion: snapshot.snapshotVersion,
          activeTabId: snapshot.activeTabId, tabs: snapshot.tabs
        };
        this.applyTabs(event);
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

  private applyTabs(event: SessionTabsEvent): void {
    const epoch = event.publicationEpoch ?? '';
    const version = event.snapshotVersion ?? 0;
    if (epoch === this.epoch && version < this.version) {
      return;
    }
    this.epoch = epoch;
    this.version = version;
    this.tabs = event.tabs ?? [];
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

  private openTools(mode: string, path: string = ''): void {
    const relative = path ? workspacePath(path) : '';
    if (path && !relative) {
      return;
    }
    this.toolsMode = mode;
    this.requestedDiff = relative;
    this.toolsOpen = true;
  }

  private referenceFile(path: string): void {
    const valid = workspacePath(path);
    if (!valid || this.mode !== 'chat' || !this.selected?.sessionId || this.activeDraft.busy ||
      this.activeDraft.pendingSend || this.activeDraft.pendingCommand) {
      return;
    }
    const text = this.activeDraft.text.trimEnd();
    this.activeDraft.text = text + (text ? '\n' : '') + workspaceReference(valid) + ' ';
    this.toolsOpen = false;
  }

  private async createTerminal(): Promise<void> {
    if (!this.canLaunch() || this.terminalBusy) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    this.terminalBusy = true;
    this.terminalProblem = '';
    try {
      if (this.terminalCreateReplay && !this.terminalCreateId) {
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

  private editTerminal(close: boolean): void {
    if (!this.selected?.terminal || !this.canLaunch() || this.terminalBusy) {
      return;
    }
    this.terminalTarget = this.selected.terminal;
    this.terminalTitle = this.selected.title;
    this.terminalEditOpen = !close;
    this.closeTerminalOpen = close;
  }

  private async writeTerminal(close: boolean): Promise<void> {
    const target = this.terminalTarget;
    if (!this.canLaunch() || this.terminalBusy || !target || !this.tabs.some(tab => tab.terminal === target)) {
      return;
    }
    this.terminalBusy = true;
    this.terminalProblem = '';
    this.terminalEditOpen = false;
    this.closeTerminalOpen = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (close) {
        await rpc.closeTerminal(target);
      } else {
        await rpc.renameTerminal(target, this.terminalTitle.trim() || null);
      }
    } catch (error) {
      if (this.visible) {
        this.terminalProblem = sendError(error as Error, close ? '电脑未能关闭终端。' : '电脑未能重命名终端。');
      }
    } finally {
      this.terminalBusy = false;
      if (this.visible) {
        this.loadTabs();
      }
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
    if (previous !== this.selectedId) {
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
    const target = kind === 'chat' ? this.selected?.sessionId : this.selected?.terminal;
    if (!target) {
      this.views = [];
      return;
    }
    const key = JSON.stringify([this.selectedId, kind, target]);
    if (key !== this.views[0]?.key) {
      if (kind === 'chat') {
        this.activeDraft = this.drafts.chat(this.hostId, target);
      }
      this.views = [{ kind, target, key }];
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
          Text((tab.title || typeLabel(tab)) + (mode === 'terminal' && tab.sessionId ? ' · 终端' : ''))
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
      .accessibilityText((tab.title || typeLabel(tab)) + (mode === 'terminal' ? '，终端' : '') +
        '，' + tabState(tab) + (tab.id === this.selectedId && mode === this.mode ? '，当前标签' : ''))
      .onClick(() => {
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
            this.tabRow(tab, tab.sessionId ? 'chat' : tab.terminal ? 'terminal' : 'unsupported')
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
  terminalEditSheet(close: boolean) {
    Column({ space: 12 }) {
      if (close) {
        Text('关闭会结束这个终端及其中正在运行的程序。').fontColor($r('app.color.orca_ink'))
        Button('确认关闭终端').enabled(this.canLaunch() && !this.terminalBusy)
          .onClick(() => this.writeTerminal(true))
      } else {
        TextInput({ text: this.terminalTitle, placeholder: '终端名称' })
          .maxLength(160).onChange(value => this.terminalTitle = value)
        Button('保存终端名称').enabled(this.canLaunch() && !this.terminalBusy)
          .onClick(() => this.writeTerminal(false))
      }
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  toolsSheet() {
    WorkspaceTools({ service: this.service, tree: this.worktree, hostId: this.hostId, initialMode: this.toolsMode,
      requestedDiff: this.requestedDiff, online: this.state === ConnectionState.Connected, epoch: this.connectionEpoch,
      canReference: this.mode === 'chat' && !!this.selected?.sessionId && !this.activeDraft.busy &&
        !this.activeDraft.pendingSend && !this.activeDraft.pendingCommand,
      onReference: (path: string) => this.referenceFile(path) })
  }

  build() {
    Column() {
      Column() {
        DetailHeader({
          title: worktreeTitle(this.worktree!),
          state: this.state, status: this.selected ? tabState(this.selected) : connectionLabel(this.state),
          tabState: this.selected?.chatStatus?.interrupted || this.selected?.agentStatus?.interrupted ? 'interrupted' :
            this.selected?.chatStatus?.state ?? this.selected?.agentStatus?.state ?? this.selected?.status ?? '',
          showBack: this.showBack,
          infoTitle: worktreeTitle(this.worktree!),
          branch: this.worktree!.branch?.replace(/^refs\/heads\//, '') ?? '',
          path: this.worktree!.path ?? '',
          onBack: this.onBack, onRefresh: () => this.refresh()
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
        Notice({ title: this.state === ConnectionState.Reconnecting ? '正在恢复连接…' : '连接已断开',
          action: '重连', onAction: () => this.refresh() })
      } else if (this.slow || this.problem) {
        Notice({ title: this.slow ? '电脑响应较慢' : '会话同步遇到问题', detail: this.problem,
          action: '重试', onAction: () => this.refresh() })
      }
      if (this.terminalProblem) {
        Notice({ title: this.terminalProblem })
      }
      if (this.tabs.length > 0 || this.state === ConnectionState.Connected) {
        Row({ space: 8 }) {
          if (this.tabs.length > 0) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                Text(this.selected ? (this.selected.title || typeLabel(this.selected)) +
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
          } else {
            Blank()
          }
          if (this.state === ConnectionState.Connected) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.folder')).fontSize(16).fontColor([$r('app.color.orca_muted')])
                Text('文件与改动').fontSize(12).fontColor($r('app.color.orca_ink'))
              }
            }.height(44).padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent)
              .accessibilityText('文件、Git 改动和 PR 检查')
              .bindMenu([
                { value: '文件', action: () => this.openTools('files') },
                { value: '改动', action: () => this.openTools('git') },
                { value: 'PR 检查', action: () => this.openTools('pr') }
              ]).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          }
        }.width('100%').padding({ left: 8, right: 8, top: 2, bottom: 2 })
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
      }
      if (this.mode === 'terminal' && this.selected?.terminal && this.canLaunch()) {
        Row({ space: 8 }) {
          Button('重命名终端', { type: ButtonType.Normal }).enabled(!this.terminalBusy)
            .onClick(() => this.editTerminal(false))
            .bindSheet($$this.terminalEditOpen, this.terminalEditSheet(false), {
              title: { title: '重命名终端' }, height: SheetSize.MEDIUM, showClose: true
            })
          Button('关闭终端', { type: ButtonType.Normal }).enabled(!this.terminalBusy)
            .onClick(() => this.editTerminal(true))
            .bindSheet($$this.closeTerminalOpen, this.terminalEditSheet(true), {
              title: { title: '关闭终端' }, height: SheetSize.MEDIUM, showClose: true
            })
        }.width('100%').justifyContent(FlexAlign.End).padding({ right: 8, top: 4, bottom: 4 })
      }
      if (this.views.length > 0) {
        Column() {
          ForEach(this.views, (view: SessionView) => {
            if (view.kind === 'chat') {
              ChatPane({ service: this.service, hostId: this.hostId, sessionId: view.target,
                draft: this.activeDraft, disclosures: this.disclosures,
                worktreeId: this.worktree!.id, onDiff: (path: string) => this.openTools('git', path),
                onReplace: (id: string) => {
                  if (this.visible && this.views[0]?.key === view.key) {
                    this.createdSession(id, this.selected ? tabAgent(this.selected) : '');
                  }
                },
                agent: this.selected ? tabAgent(this.selected) : '',
                hostWorking: (this.selected?.chatStatus ?? this.selected?.agentStatus)?.state === 'working',
                hostInterrupted: (this.selected?.chatStatus ?? this.selected?.agentStatus)?.interrupted === true,
                onReady: () => this.targetReady(),
                online: this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch })
            } else {
              TerminalPane({ service: this.service, hostId: this.hostId, terminal: view.target, drafts: this.drafts,
                online: this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch })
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
        }.width('100%').layoutWeight(1).padding(16).justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.orca_chat_canvas'))
    .bindSheet($$this.toolsOpen, this.toolsSheet(), {
      title: { title: '工作区' }, height: SheetSize.LARGE, showClose: true,
      backgroundColor: $r('app.color.orca_background')
    })
  }
}

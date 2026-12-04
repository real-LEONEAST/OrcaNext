import { OrcaClientService } from '../app/OrcaClientService';
import { SessionTab, SessionTabsEvent, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { ChatPane } from './ChatPane';
import { TransportType } from '../transport/Transport';
import { ActionIcon, ConnectionBadge, Notice } from './Chrome';
import { Drafts, SessionSelection } from './models/DetailState';
import { friendlyError } from './models/Presentation';
import { TerminalPane } from './TerminalPane';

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
  onBack: () => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private tabs: SessionTab[] = [];
  @State private selectedId: string = '';
  @State private selected?: SessionTab = undefined;
  @State private views: SessionView[] = [];
  @State private mode: string = 'chat';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private connectionEpoch: number = 0;
  @State private slow: boolean = false;
  private startedEpoch = 0;
  private slowTimer = -1;
  private stopObserving?: () => void;
  private stream?: SessionSubscription;
  private generation = 0;
  private epoch = '';
  private version = -1;

  aboutToAppear(): void {
    this.selectedId = this.selection.tabId;
    this.mode = this.selection.mode;
    this.stopObserving = this.service!.observeHosts(() => this.ensureTabs());
  }

  private ensureTabs(): void {
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    this.transport = host?.activeTransport;
    this.connectionEpoch = host?.connectionEpoch ?? 0;
    if (this.state === ConnectionState.Connected) {
      if (this.startedEpoch !== this.connectionEpoch) {
        this.loadTabs();
      }
    } else {
      this.startedEpoch = 0;
      this.stopTabs();
      this.loading = false;
    }
  }

  aboutToDisappear(): void {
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
    const next = this.tabs.find(tab => tab.id === this.selectedId) ??
      this.tabs.find(tab => tab.id === event.activeTabId) ??
      this.tabs.find(tab => tab.isActive) ?? this.tabs[0];
    this.select(next);
  }

  private select(tab?: SessionTab): void {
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
    this.selectMode(this.mode);
  }

  private selectMode(kind: string): void {
    this.mode = kind;
    this.selection.mode = kind;
    const target = kind === 'chat' ? this.selected?.sessionId : this.selected?.terminal;
    this.views = target ? [{ kind, target, key: this.selectedId + '/' + kind + '/' + target }] : [];
  }

  private tabsMenu(): MenuElement[] {
    const menu = this.tabs.map((tab: SessionTab): MenuElement => ({
      value: (tab.id === this.selectedId ? '当前 · ' : '') + (tab.title || typeLabel(tab)) + ' · ' + tabState(tab),
      action: () => this.select(tab)
    }));
    if (this.selected?.sessionId && this.selected?.terminal) {
      menu.push({ value: this.mode === 'chat' ? '切换至终端' : '切换至 Agent 对话',
        action: () => this.selectMode(this.mode === 'chat' ? 'terminal' : 'chat') });
    }
    return menu;
  }

  build() {
    Column() {
      Row() {
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: '返回', action: this.onBack })
        Column({ space: 2 }) {
          Text(this.selected?.title || this.worktree!.displayName || this.worktree!.name || '工作区')
            .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          ConnectionBadge({ state: this.state, transport: this.transport })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.tabs.length > 0) {
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(22).fontColor([$r('app.color.orca_ink')])
          }.height(48).width(48).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('会话标签与显示模式').bindMenu(this.tabsMenu())
        }
        ActionIcon({ glyph: $r('sys.symbol.arrow_clockwise'),
          label: this.state === ConnectionState.Connected ? '刷新会话' : '重连', action: () => this.refresh() })
      }.width('100%').height(52)
      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.state === ConnectionState.Reconnecting ? '正在恢复连接…' : '连接已断开',
          action: '重连', onAction: () => this.refresh() })
      } else if (this.slow || this.problem) {
        Notice({ title: this.slow ? '电脑响应较慢' : '会话同步遇到问题', detail: this.problem,
          action: '重试', onAction: () => this.refresh() })
      }
      if (this.views.length > 0) {
        Column() {
          ForEach(this.views, (view: SessionView) => {
            if (view.kind === 'chat') {
              ChatPane({ service: this.service, hostId: this.hostId, sessionId: view.target, drafts: this.drafts,
                agent: this.selected ? tabAgent(this.selected) : '',
                online: this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch })
            } else {
              TerminalPane({ service: this.service, hostId: this.hostId, terminal: view.target, drafts: this.drafts,
                online: this.state === ConnectionState.Connected, connectionEpoch: this.connectionEpoch })
            }
          }, (view: SessionView) => view.key)
        }.width('100%').layoutWeight(1)
      } else if (this.loading && !this.slow) {
        Notice({ title: '正在读取会话标签…' })
      } else if (this.selected) {
        Notice({ title: this.selected.type === 'terminal' ? '等待终端就绪' : '此标签暂不支持打开' })
      } else if (this.state === ConnectionState.Connected && !this.problem && !this.slow) {
        Notice({ title: '这个工作区还没有会话', detail: '在桌面 Orca 中打开一个对话或终端。' })
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}

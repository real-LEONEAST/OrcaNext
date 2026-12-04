import { OrcaClientService } from '../app/OrcaClientService';
import { SessionTab, SessionTabsEvent, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { ChatPane } from './ChatPane';
import { TransportType } from '../transport/Transport';
import { ConnectionBadge, Notice, PageTitle } from './Chrome';
import { friendlyError } from './models/Presentation';
import { TerminalPane } from './TerminalPane';
import { CHIP_RADIUS } from './theme/Theme';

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

function tabColor(tab: SessionTab): Resource {
  switch (tabState(tab)) {
    case '已完成':
    case '就绪': return $r('app.color.orca_online');
    case '运行中':
    case '等待终端':
    case '等待操作': return $r('app.color.orca_warning');
    case '已中断':
    case '出错': return $r('app.color.orca_danger');
    default: return $r('app.color.orca_muted');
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
  private stopObserving?: () => void;
  private stream?: SessionSubscription;
  private generation = 0;
  private epoch = '';
  private version = -1;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      const previous = this.state;
      const host = this.service!.getHostSnapshot(this.hostId);
      this.state = host?.state ?? ConnectionState.Idle;
      this.transport = host?.activeTransport;
      if (this.state === ConnectionState.Connected && previous !== ConnectionState.Connected) {
        this.loadTabs();
      } else if (previous === ConnectionState.Connected && this.state !== ConnectionState.Connected) {
        this.stopTabs();
        this.loading = false;
      }
    });
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
    this.stopTabs();
  }

  private stopTabs(): void {
    this.generation++;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private async loadTabs(): Promise<void> {
    this.stopTabs();
    const generation = this.generation;
    const worktree = 'id:' + this.worktree!.id;
    this.epoch = '';
    this.version = -1;
    this.loading = true;
    this.problem = '';
    let received = false;
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      this.stream = rpc.subscribeTabs(worktree, (event, error) => {
        if (generation !== this.generation) {
          return;
        }
        if (error || event?.type === 'end') {
          this.problem = error ? friendlyError(error, '无法同步会话标签，请重试。') : '会话标签更新已结束。';
        } else if (event?.tabs) {
          received = true;
          this.applyTabs(event);
          this.loading = false;
          this.problem = '';
        }
      });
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
    const target = kind === 'chat' ? this.selected?.sessionId : this.selected?.terminal;
    this.views = target ? [{ kind, target, key: this.selectedId + '/' + kind + '/' + target }] : [];
  }

  @Builder
  tabChip(tab: SessionTab) {
    Column({ space: 4 }) {
      Text(tab.title || typeLabel(tab)).fontSize(14).fontColor($r('app.color.orca_ink')).fontWeight(FontWeight.Medium)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 5 }) {
        Blank().width(7).height(7).backgroundColor(tabColor(tab)).borderRadius(4)
          .accessibilityText(tabState(tab))
        Text(typeLabel(tab) + (tabAgent(tab) ? ' · ' + tabAgent(tab) : ''))
          .fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .alignItems(HorizontalAlign.Start).constraintSize({ minWidth: 100, maxWidth: 180 })
    .backgroundColor(this.selectedId === tab.id ? $r('app.color.orca_soft_accent') : $r('app.color.orca_panel'))
    .borderRadius(CHIP_RADIUS)
    .border({ width: 1, color: this.selectedId === tab.id ? $r('app.color.orca_accent') : $r('app.color.orca_outline') })
    .onClick(() => this.select(tab))
  }

  @Builder
  modeButton(kind: string, title: string) {
    Button(title, { type: ButtonType.Normal }).height(38).layoutWeight(1).borderRadius(CHIP_RADIUS)
      .backgroundColor(this.mode === kind ? $r('app.color.orca_panel') : $r('app.color.orca_raised'))
      .fontColor(this.mode === kind ? $r('app.color.orca_accent') : $r('app.color.orca_muted'))
      .onClick(() => this.selectMode(kind))
  }

  build() {
    Column({ space: 10 }) {
      PageTitle({ title: this.worktree!.displayName || this.worktree!.name || '工作区', onBack: () => this.onBack() })
      Row({ space: 8 }) {
        Text(this.worktree!.branch?.replace(/^refs\/heads\//, '') || '未命名分支').fontSize(13).fontFamily('monospace')
          .fontColor($r('app.color.orca_muted')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        ConnectionBadge({ state: this.state, transport: this.transport })
      }
      .width('100%')
      if (this.state !== ConnectionState.Connected) {
        Text(this.state === ConnectionState.Reconnecting ? '正在恢复连接…' : '连接已断开，可返回项目页重连。')
          .fontSize(13).fontColor($r('app.color.orca_danger'))
      }
      if (this.problem && this.state === ConnectionState.Connected) {
        Row({ space: 8 }) {
          Text(this.problem).fontSize(13).fontColor($r('app.color.orca_danger')).layoutWeight(1)
          Button('重试').height(34).backgroundColor($r('app.color.orca_soft_accent')).fontColor($r('app.color.orca_accent')).onClick(() => this.loadTabs())
        }.width('100%')
      }
      if (this.tabs.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.tabs, (tab: SessionTab) => {
              this.tabChip(tab)
            }, (tab: SessionTab) => JSON.stringify([
              tab.id, tab.title, tab.terminal ?? '', tab.sessionId ?? '', typeLabel(tab), tabState(tab), tabAgent(tab)
            ]))
          }
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        if (this.selected?.sessionId && this.selected?.terminal) {
          Row({ space: 8 }) {
            this.modeButton('chat', 'Agent 对话')
            this.modeButton('terminal', '终端')
          }.width('100%').padding(3).backgroundColor($r('app.color.orca_raised')).borderRadius(CHIP_RADIUS)
        }
      }
      if (this.views.length > 0) {
        Column() {
          // Keeping each target keyed makes tab changes dispose the previous pane and its stream.
          ForEach(this.views, (view: SessionView) => {
            if (view.kind === 'chat') {
              ChatPane({
                service: this.service, hostId: this.hostId, sessionId: view.target,
                agent: this.selected ? tabAgent(this.selected) : '',
                online: this.state === ConnectionState.Connected
              })
            } else {
              TerminalPane({ service: this.service, hostId: this.hostId, terminal: view.target,
                online: this.state === ConnectionState.Connected })
            }
          }, (view: SessionView) => view.key)
        }
        .width('100%').layoutWeight(1)
      } else if (this.loading) {
        Text('正在读取会话标签…').fontSize(14).fontColor($r('app.color.orca_muted'))
      } else if (this.selected) {
        Notice({ title: this.selected.type === 'terminal' ? '等待终端就绪' : '此标签暂不支持打开',
          detail: '可以切换到一个就绪的对话或终端标签。' })
      } else if (this.state === ConnectionState.Connected && !this.problem) {
        Notice({ title: '这个工作区还没有会话', detail: '在桌面 Orca 中打开一个对话或终端。' })
      }
    }
    .width('100%').height('100%').alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 12, bottom: 8 }).backgroundColor($r('app.color.orca_background'))
  }
}

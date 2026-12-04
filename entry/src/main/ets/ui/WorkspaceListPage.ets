import { OrcaClientService } from '../app/OrcaClientService';
import { Repo, WorkspaceCatalog, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { ConnectionBadge, HostSwitcher, Notice, PageTitle } from './Chrome';
import { friendlyError, pathSummary } from './models/Presentation';
import { CARD_PADDING, CARD_RADIUS, CHIP_RADIUS, PAGE_GAP } from './theme/Theme';

@Component
export struct WorkspaceListPage {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Link repoId: string;
  onBack: () => void = () => {};
  onSwitchHost: (host: HostProfile) => void = () => {};
  onOpen: (worktree: Worktree) => void = () => {};
  onBots: () => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private query: string = '';
  @State private repos: Repo[] = [];
  @State private worktrees: Worktree[] = [];
  @State private truncated: boolean = false;
  @State private refreshing: boolean = false;
  @State private hasCatalog: boolean = false;
  @State private reconnecting: boolean = false;
  @State private problem: string = '';
  private stopObserving?: () => void;
  private generation = 0;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.stopObserving = this.service!.observeHosts(() => {
      const host = this.service!.getHostSnapshot(this.hostId);
      const previous = this.state;
      this.state = host?.state ?? ConnectionState.Idle;
      this.transport = host?.activeTransport;
      if (this.state === ConnectionState.Connected) {
        if (previous !== ConnectionState.Connected) {
          this.refresh();
        }
      } else {
        if (previous === ConnectionState.Connected) {
          this.generation++;
          this.refreshing = false;
        }
        if (host?.lastError) {
          this.problem = friendlyError(host.lastError, '电脑连接失败，请确认桌面 Orca 正在运行后重连。');
        }
      }
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.generation++;
    this.stopObserving?.();
  }

  private async refresh(): Promise<void> {
    if (this.state !== ConnectionState.Connected) {
      return;
    }
    const generation = ++this.generation;
    const repoId = this.repoId;
    const repo = repoId ? 'id:' + repoId : undefined;
    this.refreshing = true;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const cached = rpc.cachedWorkspaceCatalog(repo);
      if (cached) {
        this.showCatalog(cached);
      }
      const catalog = await rpc.readWorkspaceCatalog(repo);
      if (generation !== this.generation) {
        return;
      }
      if (repoId && !catalog.repos.some(item => item.id === repoId)) {
        this.selectRepo('');
        return;
      }
      this.showCatalog(catalog);
    } catch (error) {
      if (generation === this.generation) {
        this.problem = friendlyError(error as Error, '读取项目失败，请稍后刷新。');
      }
    } finally {
      if (generation === this.generation) {
        this.refreshing = false;
      }
    }
  }

  private showCatalog(catalog: WorkspaceCatalog): void {
    this.repos = catalog.repos;
    this.worktrees = catalog.worktrees;
    this.truncated = catalog.truncated;
    this.hasCatalog = true;
  }

  private selectRepo(repoId: string): void {
    if (this.repoId !== repoId) {
      this.repoId = repoId;
      this.worktrees = [];
      this.hasCatalog = false;
      this.refresh();
    }
  }

  private filteredWorktrees(): Worktree[] {
    const query = this.query.trim().toLowerCase();
    if (!query) {
      return this.worktrees;
    }
    return this.worktrees.filter(worktree => {
      const repo = this.repos.find(item => item.id === worktree.repoId);
      return [worktree.displayName, worktree.name, worktree.branch, worktree.path, repo?.displayName]
        .some(value => !!value?.toLowerCase().includes(query));
    });
  }

  private async reconnect(): Promise<void> {
    if (this.reconnecting) {
      return;
    }
    this.problem = '';
    this.reconnecting = true;
    try {
      await this.service!.connect(this.hostId);
    } catch (error) {
      if (this.visible && this.state !== ConnectionState.Reconnecting) {
        this.problem = friendlyError(error as Error, '重连失败，请确认电脑和手机之间的局域网连接。');
      }
    } finally {
      this.reconnecting = false;
    }
  }

  @Builder
  repoChip(id: string, name: string) {
    Button(name)
      .fontSize(14).height(38)
      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
      .constraintSize({ maxWidth: 220 })
      .backgroundColor(this.repoId === id ? $r('app.color.orca_primary') : $r('app.color.orca_panel'))
      .fontColor(this.repoId === id ? $r('app.color.orca_on_primary') : $r('app.color.orca_muted'))
      .onClick(() => this.selectRepo(id))
  }

  @Builder
  workspaceCard(worktree: Worktree) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.repos.find((repo: Repo) => repo.id === worktree.repoId)?.displayName || '仓库')
          .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_accent'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (worktree.isArchived || worktree.isUnread || worktree.isMainWorktree) {
          Text(worktree.isArchived ? '已归档' : worktree.isUnread ? '有未读' : '主工作区')
            .fontSize(12).fontColor(worktree.isUnread && !worktree.isArchived ?
              $r('app.color.orca_accent') : $r('app.color.orca_weak'))
        }
      }.width('100%')
      Row({ space: 8 }) {
        Text(worktree.displayName || worktree.name || '工作区').layoutWeight(1)
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_ink'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('›').fontSize(22).fontColor($r('app.color.orca_weak'))
      }.width('100%')
      Text(worktree.branch?.replace(/^refs\/heads\//, '') || '未命名分支')
        .fontSize(12).fontFamily('monospace').fontColor($r('app.color.orca_ink'))
        .backgroundColor($r('app.color.orca_raised')).borderRadius(CHIP_RADIUS)
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (worktree.path) {
        Text(pathSummary(worktree.path)).fontSize(12).fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').padding(CARD_PADDING)
    .backgroundColor($r('app.color.orca_panel')).borderRadius(CARD_RADIUS)
    .border({ width: 1, color: $r('app.color.orca_outline') })
    .onClick(() => this.onOpen(worktree))
  }

  build() {
    Column({ space: PAGE_GAP }) {
      PageTitle({ title: '项目与工作区', onBack: () => this.onBack() })
      HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
      Row({ space: 6 }) {
        ConnectionBadge({ state: this.state, transport: this.transport })
        Blank()
        Button('刷新').height(42).fontSize(13).padding({ left: 8, right: 8 })
          .backgroundColor($r('app.color.orca_panel')).fontColor($r('app.color.orca_ink'))
          .enabled(this.state === ConnectionState.Connected && !this.refreshing)
          .onClick(() => this.refresh())
        Button('重连').height(42).fontSize(13).padding({ left: 8, right: 8 })
          .backgroundColor($r('app.color.orca_panel')).fontColor($r('app.color.orca_accent'))
          .enabled(!this.reconnecting && this.state !== ConnectionState.Connecting)
          .onClick(() => this.reconnect())
        Button('Bot 对话').height(42).fontSize(13).padding({ left: 8, right: 8 })
          .backgroundColor($r('app.color.orca_soft_accent')).fontColor($r('app.color.orca_accent'))
          .enabled(this.state === ConnectionState.Connected)
          .onClick(() => this.onBots())
      }
      .width('100%')

      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.state === ConnectionState.Reconnecting ? '正在重连' : '等待连接电脑',
          detail: this.problem || '连接后可以查看这台电脑的工作区。' })
      } else if (this.problem && !this.hasCatalog) {
        Notice({ title: '读取失败', detail: this.problem, action: '重试', onAction: () => this.refresh() })
      } else {
        TextInput({ text: this.query, placeholder: '搜索工作区、分支或路径' })
          .accessibilityText('搜索工作区').height(44).fontSize(14).borderRadius(CHIP_RADIUS)
          .backgroundColor($r('app.color.orca_panel')).fontColor($r('app.color.orca_ink'))
          .placeholderColor($r('app.color.orca_weak')).onChange(value => this.query = value)
        Scroll() {
          Row({ space: 8 }) {
            this.repoChip('', '全部')
            ForEach(this.repos, (repo: Repo) => {
              this.repoChip(repo.id, repo.displayName)
            }, (repo: Repo) => JSON.stringify([repo.id, repo.displayName]))
          }
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        if (this.problem) {
          Text(this.problem).fontSize(13).fontColor($r('app.color.orca_danger'))
        }
        if (this.refreshing && !this.hasCatalog) {
          Row({ space: 10 }) {
            LoadingProgress().width(22).height(22).color($r('app.color.orca_accent'))
            Text('正在读取工作区…').fontSize(14).fontColor($r('app.color.orca_muted'))
          }.height(40)
        } else {
          if (this.truncated) {
            Text('当前仅显示部分工作区，可以选定仓库缩小范围。').fontSize(13).fontColor($r('app.color.orca_danger'))
          }
          if (this.filteredWorktrees().length === 0) {
            Notice({ title: this.query.trim() ? '没有匹配的工作区' : '没有可显示的工作区',
              detail: this.query.trim() ? '' : '在桌面 Orca 打开一个工作区，然后在这里刷新。' })
          } else {
            List({ space: 10 }) {
              ForEach(this.filteredWorktrees(), (worktree: Worktree) => {
                ListItem() { this.workspaceCard(worktree) }
              }, (worktree: Worktree) => JSON.stringify([
                worktree.id, worktree.displayName, worktree.name, worktree.repoId, worktree.branch, worktree.path,
                worktree.isArchived, worktree.isUnread, worktree.isMainWorktree
              ]))
            }
            .width('100%').layoutWeight(1).scrollBar(BarState.Off)
          }
        }
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').height('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 12 })
    .backgroundColor($r('app.color.orca_background'))
  }
}

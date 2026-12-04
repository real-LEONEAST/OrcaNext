import { OrcaClientService } from '../app/OrcaClientService';
import { Repo, WorkspaceCatalog, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { ACCENT, BACKGROUND, ConnectionBadge, DANGER, INK, MUTED, Notice, OUTLINE, PANEL,
  PageTitle, SOFT_ACCENT } from './Chrome';
import { friendlyError, pathSummary } from './models/Presentation';

@Component
export struct WorkspaceListPage {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Link repoId: string;
  onBack: () => void = () => {};
  onOpen: (worktree: Worktree) => void = () => {};
  onBots: () => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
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
    this.stopObserving = this.service!.observeConnection((state, error) => {
      const previous = this.state;
      this.state = this.service!.activeHostId === this.hostId ? state : ConnectionState.Idle;
      if (this.state === ConnectionState.Connected) {
        if (previous !== ConnectionState.Connected) {
          this.refresh();
        }
      } else {
        this.generation++;
        this.refreshing = false;
        if (error && (this.state === ConnectionState.Failed || this.state === ConnectionState.Reconnecting)) {
          this.problem = friendlyError(error, '电脑连接失败，请确认桌面 Orca 正在运行后重连。');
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
      const rpc = this.service!.rpc;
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

  private async reconnect(): Promise<void> {
    if (this.reconnecting) {
      return;
    }
    if (this.state === ConnectionState.Reconnecting) {
      this.service!.onForeground();
      return;
    }
    this.problem = '';
    this.reconnecting = true;
    try {
      await this.service!.connect(this.hostId);
    } catch (error) {
      if (this.visible && this.service!.state !== ConnectionState.Reconnecting) {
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
      .backgroundColor(this.repoId === id ? ACCENT : PANEL)
      .fontColor(this.repoId === id ? PANEL : MUTED)
      .onClick(() => this.selectRepo(id))
  }

  @Builder
  workspaceCard(worktree: Worktree) {
    Column({ space: 8 }) {
      Text(worktree.displayName || worktree.name || '工作区')
        .fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.repos.find((repo: Repo) => repo.id === worktree.repoId)?.displayName || '仓库')
        .fontSize(13).fontColor(ACCENT)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(worktree.branch || '未命名分支')
        .fontSize(14).fontColor(INK)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (worktree.path) {
        Text(pathSummary(worktree.path)).fontSize(12).fontColor(MUTED)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').padding(16)
    .backgroundColor(PANEL).borderRadius(16).border({ width: 1, color: OUTLINE })
    .onClick(() => this.onOpen(worktree))
  }

  build() {
    Column({ space: 14 }) {
      PageTitle({ title: '项目与工作区', onBack: () => this.onBack() })
      Column({ space: 12 }) {
        Row({ space: 10 }) {
          Text(this.hostName)
            .fontSize(17).fontWeight(FontWeight.Medium).fontColor(INK)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          ConnectionBadge({ state: this.state })
        }
        .width('100%')
        Row({ space: 8 }) {
          Button('刷新').height(36).backgroundColor(BACKGROUND).fontColor(INK)
            .enabled(this.state === ConnectionState.Connected && !this.refreshing)
            .onClick(() => this.refresh())
          Button('重连').height(36).backgroundColor(SOFT_ACCENT).fontColor(ACCENT)
            .enabled(!this.reconnecting && this.state !== ConnectionState.Connecting)
            .onClick(() => this.reconnect())
          Button('Bots').height(36).backgroundColor(SOFT_ACCENT).fontColor(ACCENT)
            .enabled(this.state === ConnectionState.Connected)
            .onClick(() => this.onBots())
        }
        .width('100%')
      }
      .padding(14).backgroundColor(PANEL).borderRadius(16).width('100%')

      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.state === ConnectionState.Reconnecting ? '正在重连' : '等待连接电脑',
          detail: this.problem || '连接后可以查看这台电脑的工作区。' })
      } else if (this.problem && !this.hasCatalog) {
        Notice({ title: '读取失败', detail: this.problem, action: '重试', onAction: () => this.refresh() })
      } else {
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
          Text(this.problem).fontSize(13).fontColor(DANGER)
        }
        if (this.refreshing && !this.hasCatalog) {
          Row({ space: 10 }) {
            LoadingProgress().width(22).height(22).color(ACCENT)
            Text('正在读取工作区…').fontSize(14).fontColor(MUTED)
          }.height(40)
        } else if (this.worktrees.length === 0) {
          Notice({ title: '没有可显示的工作区', detail: '在桌面 Orca 打开一个工作区，然后在这里刷新。' })
        } else {
          if (this.truncated) {
            Text('当前仅显示部分工作区，可以选定仓库缩小范围。').fontSize(13).fontColor(DANGER)
          }
          List({ space: 10 }) {
            ForEach(this.worktrees, (worktree: Worktree) => {
              ListItem() { this.workspaceCard(worktree) }
            }, (worktree: Worktree) => JSON.stringify([
              worktree.id, worktree.displayName, worktree.name, worktree.repoId, worktree.branch, worktree.path
            ]))
          }
          .width('100%').layoutWeight(1).scrollBar(BarState.Off)
        }
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').height('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 12 })
    .backgroundColor(BACKGROUND)
  }
}

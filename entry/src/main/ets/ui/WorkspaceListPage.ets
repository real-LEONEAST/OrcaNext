import { OrcaClientService } from '../app/OrcaClientService';
import { Repo, RepoList, Worktree, WorktreeList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { WorkspaceStatusChoice, WorktreeEdit } from '../rpc/WorkspaceRpc';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { distinctWorktreeBranch, worktreeTitle } from './models/RecentWorktrees';
import { friendlyError, sendError } from './models/Presentation';
import { isDetailSelected } from './models/UiPolish';
import { WorkspaceCreateDraft, WorkspaceCreateSheet, creatableRepo } from './WorkspaceCreateSheet';

enum WorkspaceGrouping { Repository, Unread, None }
enum WorkspaceOrder { Host, Activity, Name }

const GROUPING_OPTIONS: SelectOption[] = [{ value: '按项目' }, { value: '按未读状态' }, { value: '不分组' }];
const ORDER_OPTIONS: SelectOption[] = [{ value: '电脑列表顺序' }, { value: '最近活动' }, { value: '名称' }];

@Observed
export class WorkspaceFilters {
  repoId: string = '';
  query: string = '';
  status: string = '';
  searching: boolean = false;
  grouping: WorkspaceGrouping = WorkspaceGrouping.Repository;
  order: WorkspaceOrder = WorkspaceOrder.Host;
  collapsed: string[] = [];
}

interface WorkspaceRow {
  key: string;
  title: string;
  group?: string;
  collapsed?: boolean;
  worktree?: Worktree;
}

@Component
struct WorkspaceRowView {
  @ObjectLink row: DataRow<WorkspaceRow>;
  @Prop selectedWorktree: string = '';
  @Prop selectedHost: string = '';
  @Prop hostId: string = '';
  @Prop wide: boolean = false;
  onOpen: (worktree: Worktree) => void = () => {};
  onToggle: (group: string) => void = () => {};
  onManage: (worktree: Worktree) => void = () => {};

  private isSelected(): boolean {
    return isDetailSelected(this.wide, this.hostId, this.selectedHost, this.row.value.worktree?.id ?? '',
      this.selectedWorktree);
  }

  build() {
    if (this.row.value.worktree) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 3 }) {
          Text(this.row.value.title).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor(this.isSelected() ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 8 }) {
            if (distinctWorktreeBranch(this.row.value.worktree)) {
              Text(distinctWorktreeBranch(this.row.value.worktree)).fontSize(12)
                .fontColor($r('app.color.orca_muted')).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.row.value.worktree.isPinned) {
              Text('置顶').fontSize(12).fontColor($r('app.color.orca_accent'))
            }
            if (this.row.value.worktree.isArchived || this.row.value.worktree.isUnread ||
              this.row.value.worktree.isMainWorktree) {
              Text(this.row.value.worktree.isArchived ? '已归档' : this.row.value.worktree.isUnread ? '有未读' : '主工作区')
                .fontSize(12).fontColor(this.row.value.worktree.isUnread && !this.row.value.worktree.isArchived ?
                  $r('app.color.orca_accent') : $r('app.color.orca_muted'))
            }
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(8).backgroundColor(this.isSelected() ? $r('app.color.orca_list_selected') : $r('app.color.orca_panel'))
        .accessibilityText(this.row.value.title + '，' + distinctWorktreeBranch(this.row.value.worktree) +
          (this.isSelected() ? '，当前工作区' : ''))
        .onClick(() => this.onOpen(this.row.value.worktree!))
        .gesture(LongPressGesture().onAction(() => this.onManage(this.row.value.worktree!)))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
    } else {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.folder')).fontSize(16).fontColor([$r('app.color.orca_muted')])
          Text(this.row.value.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          DisclosureArrow({ expanded: !this.row.value.collapsed })
        }
      }.constraintSize({ minHeight: 44 }).width('100%').padding({ left: 4, right: 8, top: 6, bottom: 6 })
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.row.value.title + (this.row.value.collapsed ? '，展开' : '，折叠'))
      .onClick(() => this.onToggle(this.row.value.group ?? ''))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
    }
  }

}

@Component
export struct WorkspaceListPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @ObjectLink @Watch('filtersChanged') filters: WorkspaceFilters;
  @Prop showBack: boolean = true;
  @Prop wide: boolean = false;
  @Prop @Watch('syncHost') shown: number = 0;
  @Prop selectedWorktree: string = '';
  @Prop selectedHost: string = '';
  onBack: () => void = () => {};
  onSwitchHost: (host: HostProfile) => void = () => {};
  onOpen: (worktree: Worktree) => void = () => {};
  onCreated: (worktree: Worktree) => void = () => {};
  onChanged: (hostId: string) => void = () => {};
  private readonly pageId = nextReadPage();
  private readonly repoRead = new PageRead();
  private readonly treeRead = new PageRead();
  private readonly rows = new KeyedDataSource<WorkspaceRow>(row => row.key,
    (left, right) => left.title === right.title && left.collapsed === right.collapsed &&
      left.worktree === right.worktree);
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private repoStatus: ReadState = new ReadState();
  @State private treeStatus: ReadState = new ReadState();
  @State private repos: Repo[] = [];
  @State private filterOpen: boolean = false;
  @State private createOpen: boolean = false;
  @State private createDraft: WorkspaceCreateDraft = new WorkspaceCreateDraft();
  private readonly createDrafts = new Map<string, WorkspaceCreateDraft>();
  @State private rowCount: number = 0;
  @State private truncated: boolean = false;
  @State private hasWorktrees: boolean = false;
  @State private connectionProblem: string = '';
  @State private organizeProblem: string = '';
  @State private organizeOpen: boolean = false;
  @State private organizeBusy: boolean = false;
  @State private organizeTree?: Worktree = undefined;
  @State private organizeName: string = '';
  @State private confirmSleep: boolean = false;
  @State private workspaceStatuses: WorkspaceStatusChoice[] = [];
  private worktrees: Worktree[] = [];
  private stopObserving?: () => void;
  private epoch = 0;
  private scope?: string;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
    this.cancelReads();
  }

  private cancelReads(): void {
    this.repoRead.cancel();
    this.treeRead.cancel();
    this.repoStatus = new ReadState();
    this.treeStatus = new ReadState();
  }

  private hostChanged(): void {
    this.filterOpen = false;
    this.createOpen = false;
    this.epoch = 0;
    this.scope = undefined;
    this.cancelReads();
    this.repos = [];
    this.worktrees = [];
    this.hasWorktrees = false;
    this.truncated = false;
    this.organizeOpen = false;
    this.organizeProblem = '';
    this.organizeTree = undefined;
    this.workspaceStatuses = [];
    this.updateRows();
    this.syncHost();
  }

  private syncHost(): void {
    if (!this.visible) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    if (this.state === ConnectionState.Connected) {
      this.epoch = host?.connectionEpoch ?? 0;
      this.connectionProblem = '';
      this.ensureCatalog();
    } else {
      this.cancelReads();
      this.connectionProblem = host?.lastError ? friendlyError(host.lastError, '无法连接电脑。') : '';
    }
  }

  private ensureCatalog(): void {
    this.loadWorktrees(false);
    this.loadRepos(false);
  }

  private loadWorktrees(force: boolean): void {
    if (this.state !== ConnectionState.Connected) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const all = rpc.cachedWorktrees();
    const scope = all?.truncated && this.filters.repoId ? 'id:' + this.filters.repoId : undefined;
    if (scope !== this.scope) {
      this.scope = scope;
      this.treeRead.cancel();
    }
    const cached = rpc.cachedWorktrees(scope) ?? all;
    if (cached && this.worktrees !== cached.worktrees) {
      this.applyWorktrees(cached);
    }
    this.treeRead.ensure<WorktreeList>(this.pageId, 'worktree.list', this.epoch, !this.filters.repoId, force,
      () => rpc.readWorktrees(scope, force), listing => {
        this.applyWorktrees(listing);
        if (!scope && listing.truncated && this.filters.repoId) {
          this.loadWorktrees(false);
        }
      }, status => this.treeStatus = status, error => friendlyError(error, '无法读取工作区。'));
  }

  private loadRepos(force: boolean): void {
    if (this.state !== ConnectionState.Connected) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const cached = rpc.cachedRepos();
    if (cached && this.repos !== cached.repos) {
      this.repos = cached.repos;
      this.updateRows();
    }
    this.repoRead.ensure<RepoList>(this.pageId, 'repo.list', this.epoch, !this.filters.repoId, force,
      () => rpc.readRepos(force), listing => {
        this.repos = listing.repos;
        if (this.filters.repoId && !this.repos.some(repo => repo.id === this.filters.repoId)) {
          this.filters.repoId = '';
        }
        this.updateRows();
      }, status => this.repoStatus = status, error => friendlyError(error, '无法读取仓库名称。'));
  }

  private applyWorktrees(listing: WorktreeList): void {
    this.worktrees = listing.worktrees;
    this.hasWorktrees = true;
    this.truncated = listing.truncated;
    this.updateRows();
  }

  private filtersChanged(): void {
    this.updateRows();
    if (this.visible) {
      this.loadWorktrees(false);
    }
  }

  private refresh(): void {
    if (this.state === ConnectionState.Connected) {
      this.loadWorktrees(true);
      this.loadRepos(true);
    } else if (this.hostId) {
      this.service!.connect(this.hostId).catch(() => {});
    }
  }

  private compareWorktrees(left: Worktree, right: Worktree): number {
    const pinned = Number(right.isPinned === true) - Number(left.isPinned === true);
    if (pinned !== 0) {
      return pinned;
    }
    switch (this.filters.order) {
      case WorkspaceOrder.Activity:
        return (right.lastActivityAt ?? right.createdAt ?? 0) - (left.lastActivityAt ?? left.createdAt ?? 0);
      case WorkspaceOrder.Name:
        return worktreeTitle(left).localeCompare(worktreeTitle(right));
      default:
        return 0;
    }
  }

  private updateRows(): void {
    const groups = new Map<string, Worktree[]>();
    const titles = new Map(this.repos.map((repo: Repo): [string, string] => [repo.id, repo.displayName]));
    const query = this.filters.query.trim().toLowerCase();
    for (const tree of this.worktrees) {
      if ((this.filters.repoId && this.filters.repoId !== tree.repoId) ||
        (this.filters.status === 'unread' && (!tree.isUnread || tree.isArchived)) ||
        (this.filters.status === 'archived' && !tree.isArchived)) {
        continue;
      }
      if (query && ![tree.displayName, tree.name, tree.branch, tree.path, titles.get(tree.repoId)]
        .some(value => value?.toLowerCase().includes(query))) {
        continue;
      }
      let group = '';
      if (this.filters.grouping === WorkspaceGrouping.Repository && titles.has(tree.repoId)) {
        group = tree.repoId;
      } else if (this.filters.grouping === WorkspaceGrouping.Unread) {
        group = tree.isArchived ? '已归档' : tree.isUnread ? '有未读' : '其他工作区';
      }
      const items = groups.get(group) ?? [];
      items.push(tree);
      groups.set(group, items);
    }
    const rows: WorkspaceRow[] = [];
    groups.forEach((items, group) => {
      const groupKey = this.filters.grouping.toString() + ':' + group;
      const grouped = this.filters.grouping !== WorkspaceGrouping.None;
      const closed = grouped && this.filters.collapsed.includes(groupKey);
      if (grouped) {
        const title = this.filters.grouping === WorkspaceGrouping.Repository ? titles.get(group) || '工作区' : group;
        rows.push({ key: 'group:' + groupKey, group: groupKey, title, collapsed: closed });
      }
      if (!closed) {
        items.sort((left, right) => this.compareWorktrees(left, right));
        items.forEach(tree => rows.push({ key: 'tree:' + tree.id, title: worktreeTitle(tree), worktree: tree }));
      }
    });
    this.rows.replace(rows);
    this.rowCount = rows.length;
  }

  private toggleGroup(group: string): void {
    this.filters.collapsed = this.filters.collapsed.includes(group) ?
      this.filters.collapsed.filter(key => key !== group) : [...this.filters.collapsed, group];
  }

  private openCreate(): void {
    this.createDraft = this.createDrafts.get(this.hostId) ?? new WorkspaceCreateDraft();
    this.createDrafts.set(this.hostId, this.createDraft);
    if (!this.createDraft.pending && this.repos.some(repo => repo.id === this.filters.repoId && creatableRepo(repo))) {
      this.createDraft.repoId = this.filters.repoId;
    }
    this.createOpen = true;
  }

  private openOrganize(tree: Worktree): void {
    if (this.state !== ConnectionState.Connected || this.organizeBusy) {
      return;
    }
    this.organizeTree = tree;
    this.organizeName = worktreeTitle(tree);
    this.confirmSleep = false;
    this.organizeOpen = true;
    const host = this.hostId;
    const epoch = this.epoch;
    this.service!.rpcFor(host).workspace.worktreeStatuses().then(choices => {
      if (this.visible && this.hostId === host && this.epoch === epoch) {
        this.workspaceStatuses = choices;
      }
    }).catch(() => {});
  }

  private async organize(tree: Worktree, action: string, status?: string): Promise<void> {
    const current = this.worktrees.find(row => row.id === tree.id);
    if (!current || this.organizeBusy || this.state !== ConnectionState.Connected) {
      return;
    }
    const host = this.hostId;
    const worktree = 'id:' + current.id;
    this.organizeBusy = true;
    this.organizeProblem = '';
    try {
      const rpc = this.service!.rpcFor(host).workspace;
      if (action === 'sleep') {
        await rpc.sleepWorktree(worktree);
      } else {
        const params: WorktreeEdit = { worktree };
        if (action === 'pin') {
          params.isPinned = !current.isPinned;
        } else if (action === 'read') {
          params.isUnread = !current.isUnread;
          params.acknowledgeAttention = current.isUnread ? true : undefined;
        } else if (action === 'rename' && this.organizeName.trim()) {
          params.displayName = this.organizeName.trim();
        } else if (action === 'status' && status && this.workspaceStatuses.some(choice => choice.id === status)) {
          params.workspaceStatus = status;
        } else {
          return;
        }
        const updated = await rpc.updateWorktree(params);
        if (this.visible && this.hostId === host && updated?.id === current.id) {
          this.worktrees = this.worktrees.map(row => row.id === updated.id ? updated : row);
          this.updateRows();
        }
      }
      this.onChanged(host);
      if (this.hostId === host) {
        this.organizeOpen = false;
      }
    } catch (error) {
      if (this.visible && this.hostId === host) {
        this.organizeProblem = sendError(error as Error, '电脑未能更新工作区。');
      }
    } finally {
      this.organizeBusy = false;
      if (this.visible && this.hostId === host) {
        this.loadWorktrees(true);
      }
    }
  }

  @Builder
  swipeButton(tree: Worktree, action: string) {
    Button(action === 'pin' ? (tree.isPinned ? '取消置顶' : '置顶') :
      (tree.isUnread ? '标为已读' : '标为未读'), { type: ButtonType.Normal })
      .height('100%').padding(12).backgroundColor($r('app.color.orca_soft_accent'))
      .fontColor($r('app.color.orca_ink')).enabled(!this.organizeBusy && this.state === ConnectionState.Connected)
      .onClick(() => this.organize(tree, action))
  }

  @Builder
  organizeSheet() {
    if (this.organizeTree) {
      Column({ space: 10 }) {
        if (this.organizeProblem) {
          Notice({ title: this.organizeProblem })
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          Button(this.organizeTree.isPinned ? '取消置顶' : '置顶').margin(4).enabled(!this.organizeBusy)
            .onClick(() => this.organize(this.organizeTree!, 'pin'))
          Button(this.organizeTree.isUnread ? '标为已读' : '标为未读').margin(4).enabled(!this.organizeBusy)
            .onClick(() => this.organize(this.organizeTree!, 'read'))
        }
        if (!this.organizeTree.isArchived) {
          if (this.workspaceStatuses.length) {
            Select(this.workspaceStatuses.map((choice): SelectOption => ({ value: choice.label })))
              .selected(this.workspaceStatuses.findIndex(choice => choice.id === this.organizeTree?.workspaceStatus))
              .value(this.workspaceStatuses.find(choice => choice.id === this.organizeTree?.workspaceStatus)?.label ?? '移动状态')
              .enabled(!this.organizeBusy).accessibilityText('移动工作区状态').onSelect(index => {
                this.organize(this.organizeTree!, 'status', this.workspaceStatuses[index]?.id);
              })
          }
          TextInput({ text: this.organizeName, placeholder: '工作区名称' }).maxLength(160)
            .enabled(!this.organizeBusy).onChange(value => this.organizeName = value)
          Button('保存名称').enabled(!this.organizeBusy && !!this.organizeName.trim())
            .onClick(() => this.organize(this.organizeTree!, 'rename'))
          if (this.confirmSleep) {
            Text('休眠会停止该工作区活动中的终端和 Agent。').fontColor($r('app.color.orca_ink'))
            Button('确认休眠').enabled(!this.organizeBusy).onClick(() => this.organize(this.organizeTree!, 'sleep'))
          } else {
            Button('休眠工作区', { type: ButtonType.Normal }).enabled(!this.organizeBusy).onClick(() => this.confirmSleep = true)
          }
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  createSheet() {
    WorkspaceCreateSheet({ service: this.service, hostId: this.hostId, repos: this.repos.filter(creatableRepo),
      draft: this.createDraft, onCreated: (tree: Worktree) => {
        this.createOpen = false;
        this.loadWorktrees(true);
        this.onCreated(tree);
      } })
  }

  @Builder
  filtersSheet() {
    Scroll() {
      Column({ space: 10 }) {
        Text('筛选工作区').fontSize(18).fontColor($r('app.color.orca_ink'))
        Text('仓库').fontSize(13).fontColor($r('app.color.orca_muted'))
        Select([{ value: '全部' }, ...this.repos.map((repo: Repo): SelectOption => ({ value: repo.displayName }))])
          .selected(this.repos.findIndex(repo => repo.id === this.filters.repoId) + 1)
          .value(this.repos.find(repo => repo.id === this.filters.repoId)?.displayName ?? '全部')
          .width('100%').accessibilityText('筛选仓库').focusBox(actionFocus())
          .onSelect((index: number) => this.filters.repoId = this.repos[index - 1]?.id ?? '')
        Text('状态').fontSize(13).fontColor($r('app.color.orca_muted'))
        Select([{ value: '全部' }, { value: '有未读' }, { value: '已归档' }])
          .selected(this.filters.status === 'archived' ? 2 : this.filters.status === 'unread' ? 1 : 0)
          .value(this.filters.status === 'archived' ? '已归档' : this.filters.status === 'unread' ? '有未读' : '全部')
          .width('100%').accessibilityText('筛选工作区状态').focusBox(actionFocus())
          .onSelect((index: number) => this.filters.status = ['', 'unread', 'archived'][index])
        Text('分组').fontSize(13).fontColor($r('app.color.orca_muted'))
        Select(GROUPING_OPTIONS)
          .selected(this.filters.grouping).value(GROUPING_OPTIONS[this.filters.grouping].value)
          .width('100%').accessibilityText('工作区分组').focusBox(actionFocus())
          .onSelect((index: number) => this.filters.grouping = index as WorkspaceGrouping)
        Text('排序').fontSize(13).fontColor($r('app.color.orca_muted'))
        Select(ORDER_OPTIONS)
          .selected(this.filters.order).value(ORDER_OPTIONS[this.filters.order].value)
          .width('100%').accessibilityText('工作区排序').focusBox(actionFocus())
          .onSelect((index: number) => this.filters.order = index as WorkspaceOrder)
        Button('完成').height(48).width('100%').fontColor($r('app.color.orca_on_primary'))
          .backgroundColor($r('app.color.orca_primary')).onClick(() => this.filterOpen = false)
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }
  }


  build() {
    Column() {
      Row() {
        if (this.showBack) {
          ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: '返回', action: this.onBack })
        }
        Text('工作区').fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).padding({ left: this.showBack ? 0 : 16 })
        ActionIcon({ glyph: this.filters.searching ? $r('sys.symbol.xmark') : $r('sys.symbol.magnifyingglass'),
          label: this.filters.searching ? '关闭搜索' : '搜索工作区', action: () => {
            this.filters.searching = !this.filters.searching;
            if (!this.filters.searching) {
              this.filters.query = '';
            }
          } })
        ActionIcon({ glyph: $r('sys.symbol.arrow_clockwise'),
          label: this.state === ConnectionState.Connected ? '刷新工作区' : '重连', action: () => this.refresh() })
      }.height(52).width('100%')
        Row() {
        HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
          .constraintSize({ maxWidth: '100%' })
      }.width('100%').padding({ left: 8, right: 12, bottom: 4 })
      if (this.filters.searching) {
        TextInput({ text: this.filters.query, placeholder: '搜索工作区、分支或路径' })
          .accessibilityText('搜索工作区').constraintSize({ minHeight: 44 }).fontSize(15).borderRadius(12)
          .focusBox(actionFocus())
          .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
          .margin({ left: 12, right: 12, bottom: 4 }).onChange(value => this.filters.query = value)
      }
      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.state === ConnectionState.Reconnecting ? '正在重连' : '等待连接电脑',
          detail: this.connectionProblem, action: this.hostId ? '重连' : '', onAction: () => this.refresh() })
      } else {
        ReadNotice({ read: this.treeStatus, subject: '工作区', retry: () => this.loadWorktrees(true) })
        ReadNotice({ read: this.repoStatus, subject: '仓库', retry: () => this.loadRepos(true) })
        if (this.organizeProblem && !this.organizeOpen) {
          Notice({ title: this.organizeProblem, action: '刷新', onAction: () => this.refresh() })
        }
        if (this.truncated) {
          Text('仅显示部分工作区，可按仓库缩小范围。').fontSize(12).fontColor($r('app.color.orca_muted'))
            .padding({ left: 16, right: 16, top: 4, bottom: 4 })
        }
        if (this.rowCount === 0 && (this.treeStatus.phase === 'loading' || this.treeStatus.phase === 'slow')) {
          LoadingSkeleton({ label: '正在读取工作区' })
        } else if (this.rowCount === 0 && this.hasWorktrees && this.treeStatus.phase === 'ready') {
          Notice({ title: this.filters.query || this.filters.repoId || this.filters.status ?
            '没有匹配的工作区' : '还没有工作区' })
        }
      }
      List() {
        LazyForEach(this.rows, (item: DataRow<WorkspaceRow>) => {
          ListItem() {
            WorkspaceRowView({ row: item, wide: this.wide, hostId: this.hostId, selectedHost: this.selectedHost,
              selectedWorktree: this.selectedWorktree,
              onOpen: this.onOpen, onToggle: (group: string) => this.toggleGroup(group),
              onManage: (tree: Worktree) => this.openOrganize(tree) })
          }
          .swipeAction(item.value.worktree ? { start: () => this.swipeButton(item.value.worktree!, 'read'),
            end: () => this.swipeButton(item.value.worktree!, 'pin'), edgeEffect: SwipeEdgeEffect.None } : {})
        }, (row: DataRow<WorkspaceRow>) => row.key)
      }
      .width('100%').layoutWeight(1).cachedCount(3).padding({ left: 12, right: 12, bottom: 8 })
      .divider({ strokeWidth: 0.5, color: $r('app.color.orca_outline'), startMargin: 16, endMargin: 16 })
      Row({ space: 8 }) {
        Button('筛选', { type: ButtonType.Normal }).height(44).fontSize(14)
          .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
          .accessibilityText('筛选工作区').focusBox(actionFocus()).onClick(() => this.filterOpen = true)
          .bindSheet($$this.filterOpen, this.filtersSheet(), { height: SheetSize.LARGE, showClose: true,
            backgroundColor: $r('app.color.orca_panel') })
        Blank()
        if (this.state === ConnectionState.Connected && this.repos.some(creatableRepo)) {
          Button('新建工作区', { type: ButtonType.Normal }).height(44).fontSize(14)
            .backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
            .focusBox(actionFocus(true)).onClick(() => this.openCreate())
        }
      }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 8 })
      .border({ width: { top: 0.5 }, color: $r('app.color.orca_outline') })
      .bindSheet($$this.createOpen, this.createSheet(), {
        title: { title: '新建工作区' }, height: SheetSize.MEDIUM, showClose: true,
        backgroundColor: $r('app.color.orca_panel'),
        onWillDismiss: (action: DismissSheetAction) => {
          if (!this.createDraft.busy) {
            action.dismiss();
          }
        }
      })
    }
    .alignItems(HorizontalAlign.Start).width('100%').height('100%')
    .bindSheet($$this.organizeOpen, this.organizeSheet(), { title: { title: '整理工作区' }, height: SheetSize.MEDIUM,
      showClose: true, backgroundColor: $r('app.color.orca_panel') })
  }
}

import { OrcaClientService } from '../app/OrcaClientService';
import { ReadChanges } from '../app/ViewedActivity';
import { AgentActivityRow } from '../rpc/AgentActivity';
import { agentTitle } from '../rpc/AgentControl';
import { Repo, RepoList, Worktree, WorktreeList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { WorkspaceStatusChoice, WorktreeEdit } from '../rpc/WorkspaceRpc';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { ActionIcon, DisclosureArrow, HostSwitcher, LoadingSkeleton, Notice, ReadNotice, actionFocus } from './Chrome';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { distinctWorktreeBranch, worktreeTitle } from './models/RecentWorktrees';
import { connectionLabel, faultMessage, friendlyError, sendError } from './models/Presentation';
import { isDetailSelected } from './models/UiPolish';
import { WorkspaceCreateDraft, WorkspaceCreateSheet, creatableRepo } from './WorkspaceCreateSheet';
import { workspaceConversationRows, workspaceVisible } from './models/WorkspaceConversationRows';
import {
  WorkspaceActivity, WorkspaceExpansion, sameWorkspaceActivity, workspaceActivity, workspaceAgentsByTree
} from './models/WorkspacePresentation';
import { HarnessMark, ProjectMark } from './WorkspaceIdentity';
import { UiIcon } from './IconControls';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { localized, localizedArgs } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { RADIUS } from './theme/Theme';
import { FloatingSearchBar, InlineSearchField } from './FloatingSearchBar';

enum WorkspaceGrouping { Repository, Unread, None }
enum WorkspaceOrder { Host, Activity, Name }

function groupingOptions(): SelectOption[] {
  return [{ value: localized($r('app.string.ws_group_project')) },
    { value: localized($r('app.string.ws_group_unread')) },
    { value: localized($r('app.string.ws_group_none')) }];
}

function orderOptions(): SelectOption[] {
  return [{ value: localized($r('app.string.ws_order_computer')) },
    { value: localized($r('app.string.ws_order_recent')) },
    { value: localized($r('app.string.ws_order_name')) }];
}

@Observed
export class WorkspaceFilters {
  repoIds: string[] = [];
  query: string = '';
  status: string = '';
  searching: boolean = false;
  grouping: WorkspaceGrouping = WorkspaceGrouping.Repository;
  order: WorkspaceOrder = WorkspaceOrder.Host;
  projectByName: boolean = false;
  showAgents: boolean = true;
  showBranch: boolean = true;
  showBadges: boolean = true;
  readonly expansion = new WorkspaceExpansion();
}

interface WorkspaceRow {
  key: string;
  title: string;
  group?: string;
  collapsed?: boolean;
  worktree?: Worktree;
  repo?: Repo;
  agent?: AgentActivityRow;
  depth?: number;
  branch?: string;
  showBadges?: boolean;
  childCount?: number;
  activity?: WorkspaceActivity;
}

@Component
struct WorkspaceRowView {
  @ObjectLink row: DataRow<WorkspaceRow>;
  @Prop selectedWorktree: string = '';
  @Prop selectedHost: string = '';
  @Prop hostId: string = '';
  @Prop wide: boolean = false;
  onOpen: (worktree: Worktree) => void = () => {};
  onAgentOpen: (row: AgentActivityRow) => void = () => {};
  onToggleWorktree: (worktree: Worktree) => void = () => {};
  onToggle: (group: string) => void = () => {};
  onManage: (worktree: Worktree) => void = () => {};

  private isSelected(): boolean {
    return isDetailSelected(this.wide, this.hostId, this.selectedHost, this.row.value.worktree?.id ?? '',
      this.selectedWorktree);
  }

  private details(): string {
    const row = this.row.value;
    const tree = row.worktree;
    if (row.agent) {
      return row.agent.status === 'monitoring' ? localized($r('app.string.ws_monitoring')) :
        row.agent.unread ? localized($r('app.string.ws_unread')) : '';
    }
    return [row.repo?.displayName, row.branch,
      row.showBadges && tree?.isPinned ? localized($r('app.string.ws_pinned')) : '',
      row.showBadges && tree?.isArchived ? localized($r('app.string.ws_archived')) : '',
      row.showBadges && row.activity?.unread ? localized($r('app.string.ws_has_unread')) : '']
      .filter(part => !!part).join(' · ');
  }

  private activityLabel(): string {
    const activity = this.row.value.activity;
    if (activity?.sleeping) {
      return localized($r('app.string.ws_sleep'));
    }
    switch (activity?.status) {
      case 'question': return localized($r('app.string.agent_section_pending_action'));
      case 'working': return this.row.value.agent?.status === 'monitoring' ? '' : localized($r('app.string.ws_running'));
      default: return '';
    }
  }

  private rowLabel(): string {
    const row = this.row.value;
    return [row.agent ? agentTitle(row.agent.agentType ?? '') : '', row.title, this.details(),
      row.showBadges && row.worktree?.isMainWorktree ? localized($r('app.string.ws_main')) : '',
      this.activityLabel(), row.activity?.time, this.isSelected() ? localized($r('app.string.ws_current')) : '']
      .filter(part => !!part).join(' · ');
  }

  @Builder
  private indicator() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.row.value.activity?.status === 'working') {
        WorkingSpinnerRing({ ringSize: 14 })
      } else if (this.row.value.activity?.sleeping) {
        SymbolGlyph($r('sys.symbol.moon')).fontSize(14).fontColor([$r('app.color.orca_muted')])
          .accessibilityLevel('no')
      } else {
        SemanticStatusDot({ status: this.row.value.activity?.status ?? 'idle', dotSize: 8 })
          .opacity(this.row.value.activity?.status === 'idle' ? 0.45 : 1)
      }
    }.width(24).height(22).flexShrink(0)
  }

  @Builder
  private content() {
    Row({ space: 12 }) {
      if (!this.row.value.childCount) {
        this.indicator()
      }
      Column({ space: 2 }) {
        Row({ space: 6 }) {
          Text(this.row.value.title).fontSize(this.row.value.agent ? 14 : 16)
            .fontWeight(this.row.value.activity?.unread || this.isSelected() ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.isSelected() ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            .constraintSize({ minHeight: 22 })
          if (this.row.value.activity?.harnesses.length) {
            Row({ space: 4 }) {
              ForEach(this.row.value.activity.harnesses, (kind: string) => {
                HarnessMark({ agent: kind, muted: true })
              }, (kind: string) => kind)
            }.height(22)
          }
        }.width('100%').alignItems(VerticalAlign.Top)
        if (this.details() || this.row.value.activity?.time) {
          Row({ space: 6 }) {
            if (this.details()) {
              Text(this.details()).fontSize(12).fontColor($r('app.color.orca_muted')).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            } else {
              Blank()
            }
            if (this.row.value.activity?.time) {
              Text(this.row.value.activity.time).fontSize(13).fontColor($r('app.color.orca_muted'))
                .maxLines(1).constraintSize({ maxWidth: '60%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  build() {
    if (this.row.value.agent) {
      Button({ type: ButtonType.Normal }) {
        this.content()
      }.width('100%').constraintSize({ minHeight: 44 })
        .padding({ left: 16 + (this.row.value.depth ?? 0) * 16, right: 16, top: 8, bottom: 8 })
        .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .accessibilityText(this.rowLabel())
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.onAgentOpen(this.row.value.agent!))
    } else if (this.row.value.worktree) {
      Row() {
        if (this.row.value.childCount) {
          // The 44 vp disclosure target owns the leading 16 vp, the status slot and 4 vp of the gap.
          Button({ type: ButtonType.Normal }) {
            Row() {
              DisclosureArrow({ expanded: !this.row.value.collapsed }).width(16)
              this.indicator()
            }
          }.width(44).height(44).padding({ left: 0, right: 4, top: 0, bottom: 0 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .accessibilityText(localizedArgs($r('app.string.ws_conversations_a11y'),
              this.row.value.collapsed ? localized($r('app.string.ws_expand')) : localized($r('app.string.ws_collapse')),
              this.row.value.title))
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => this.onToggleWorktree(this.row.value.worktree!))
        }
        Button({ type: ButtonType.Normal }) {
          this.content()
        }.layoutWeight(1).constraintSize({ minHeight: 44 })
        .padding({ left: this.row.value.childCount ? 8 : 16, right: 16, top: 11, bottom: 11 })
        .borderRadius(8).backgroundColor(Color.Transparent)
        .accessibilityText(this.rowLabel())
        .onClick(() => this.onOpen(this.row.value.worktree!))
        .gesture(LongPressGesture().onAction(() => this.onManage(this.row.value.worktree!)))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%').alignItems(VerticalAlign.Top).borderRadius(8)
        .backgroundColor(this.isSelected() ? $r('app.color.orca_list_selected') : Color.Transparent)
    } else {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          if (this.row.value.repo?.repoIcon || this.row.value.repo?.badgeColor) {
            ProjectMark({ repo: this.row.value.repo })
          }
          Text(this.row.value.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          DisclosureArrow({ expanded: !this.row.value.collapsed })
        }
      }.constraintSize({ minHeight: 44 }).width('100%').padding({ left: 16, right: 16, top: 6, bottom: 6 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .accessibilityText(this.row.value.title + (this.row.value.collapsed ? ' · ' + localized($r('app.string.ws_expand')) :
        ' · ' + localized($r('app.string.ws_collapse'))))
      .onClick(() => this.onToggle(this.row.value.group ?? ''))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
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
  @Prop embedded: boolean = false;
  @Prop bottomInset: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @Prop @Watch('syncHost') shown: number = 0;
  readChanges?: ReadChanges;
  private stopReads?: () => void;
  @Prop selectedWorktree: string = '';
  @Prop selectedHost: string = '';
  @Prop @Watch('updateRows') agents: AgentActivityRow[] = [];
  onAgentOpen: (row: AgentActivityRow) => void = () => {};
  onBack: () => void = () => {};
  onSwitchHost: (host: HostProfile) => void = () => {};
  onOpen: (worktree: Worktree) => void = () => {};
  onCreated: (worktree: Worktree, sessionId: string, agent: string) => void = () => {};
  onNewTab: (worktree: Worktree) => void = () => {};
  onChanged: (hostId: string) => void = () => {};
  onPairAgain: (hostId: string) => void = () => {};
  private readonly pageId = nextReadPage();
  private readonly repoRead = new PageRead();
  private readonly treeRead = new PageRead();
  private readonly rows = new KeyedDataSource<WorkspaceRow>(row => row.key,
    (left, right) => left.title === right.title && left.collapsed === right.collapsed &&
      left.worktree === right.worktree && left.repo === right.repo && left.agent === right.agent &&
      left.depth === right.depth && left.branch === right.branch && left.showBadges === right.showBadges &&
      left.childCount === right.childCount && sameWorkspaceActivity(left.activity, right.activity));
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private repoStatus: ReadState = new ReadState();
  @State private treeStatus: ReadState = new ReadState();
  @State private repos: Repo[] = [];
  @State private filterOpen: boolean = false;
  @State private projectPickerOpen: boolean = false;
  @State private projectQuery: string = '';
  @State private createOpen: boolean = false;
  @State private newTabOpen: boolean = false;
  @State private createDraft: WorkspaceCreateDraft = new WorkspaceCreateDraft();
  private readonly createDrafts = new Map<string, WorkspaceCreateDraft>();
  @State private rowCount: number = 0;
  @State private truncated: boolean = false;
  @State private hasWorktrees: boolean = false;
  @State private connectionProblem: string = '';
  @State private needsPairing: boolean = false;
  @State private organizeProblem: string = '';
  @State private organizeOpen: boolean = false;
  @State private organizeBusy: boolean = false;
  @State private organizeTree?: Worktree = undefined;
  @State private organizeName: string = '';
  @State private confirmSleep: boolean = false;
  @State private workspaceStatuses: WorkspaceStatusChoice[] = [];
  private worktrees: Worktree[] = [];
  private repoCatalog?: RepoList;
  private repoCatalogVersion = 0;
  private stopObserving?: () => void;
  private epoch = 0;
  private scope?: string;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.stopReads = this.readChanges?.observe(change => {
      if (change.hostId === this.hostId && change.epoch === this.epoch) {
        this.loadWorktrees(true, change.worktrees);
      }
    });
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopReads?.();
    this.stopObserving?.();
    this.cancelReads();
  }

  private cancelReads(): void {
    this.repoCatalogVersion++;
    this.repoCatalog = undefined;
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
    this.transport = host?.connectionTransport;
    this.state = host?.state ?? ConnectionState.Idle;
    this.needsPairing = host?.fault?.action === 'pair';
    this.connectionProblem = host?.fault ? faultMessage(host.fault, localized($r('app.string.ws_connect_failed'))) : '';
    if (this.state === ConnectionState.Connected) {
      this.epoch = host?.connectionEpoch ?? 0;
      this.ensureCatalog();
    } else {
      this.cancelReads();
    }
  }

  private ensureCatalog(): void {
    this.loadWorktrees(false);
    this.loadRepos(false);
  }

  private loadWorktrees(force: boolean, refreshed?: Promise<WorktreeList>): void {
    if (this.state !== ConnectionState.Connected) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const all = rpc.cachedWorktrees();
    const onlyRepo = this.filters.repoIds.length === 1 ? this.filters.repoIds[0] : '';
    const scope = all?.truncated && onlyRepo ? 'id:' + onlyRepo : undefined;
    if (scope !== this.scope) {
      this.scope = scope;
      this.treeRead.cancel();
    }
    const cached = rpc.cachedWorktrees(scope) ?? all;
    if (cached && this.worktrees !== cached.worktrees) {
      this.applyWorktrees(cached);
    }
    this.treeRead.ensure<WorktreeList>(this.pageId, 'worktree.list', this.epoch, !onlyRepo, force,
      () => {
        const epoch = this.epoch;
        const host = this.hostId;
        rpc.refreshSidebarOptions().then(() => {
          if (this.visible && this.hostId === host && this.epoch === epoch && this.state === ConnectionState.Connected) {
            this.updateRows();
          }
        }).catch(() => {});
        return !scope && refreshed ? refreshed : rpc.readWorktrees(scope, force);
      }, listing => {
        this.applyWorktrees(listing);
        if (!scope && listing.truncated && onlyRepo) {
          this.loadWorktrees(false);
        }
      }, status => this.treeStatus = status, error => friendlyError(error, localized($r('app.string.ws_read_failed'))));
  }

  private loadRepos(force: boolean): void {
    if (this.state !== ConnectionState.Connected) {
      return;
    }
    const rpc = this.service!.rpcFor(this.hostId);
    const cached = rpc.cachedRepos();
    if (cached && cached !== this.repoCatalog) {
      this.applyRepos(cached);
    }
    this.repoRead.ensure<RepoList>(this.pageId, 'repo.list', this.epoch, this.filters.repoIds.length === 0, force,
      () => rpc.readRepos(force), listing => {
        this.applyRepos(listing);
        const selected = this.filters.repoIds.filter(id => this.repos.some(repo => repo.id === id));
        if (selected.length !== this.filters.repoIds.length) {
          this.filters.repoIds = selected;
        }
      }, status => this.repoStatus = status, error => friendlyError(error, localized($r('app.string.ws_read_repo_failed'))));
  }

  private applyRepos(catalog: RepoList): void {
    this.service!.rpcFor(this.hostId).visibility.setProjects(this.epoch, catalog.repos);
    if (this.repoCatalog === catalog) {
      return;
    }
    this.repoCatalog = catalog;
    this.repos = catalog.repos;
    this.updateRows();
    if (!catalog.repoIconIds || Object.keys(catalog.repoIconIds).length === 0) {
      return;
    }
    const version = ++this.repoCatalogVersion;
    const current = (): boolean => this.visible && version === this.repoCatalogVersion && this.repoCatalog === catalog;
    this.service!.rpcFor(this.hostId).readRepoImages(catalog, current).then(repos => {
      if (current() && repos !== this.repos) {
        this.repos = repos;
        this.updateRows();
      }
    }).catch(() => {});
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

  private listedWorktrees(): Worktree[] {
    const conversations = workspaceAgentsByTree(this.hostId, this.agents);
    const repos = new Map(this.repos.map((repo: Repo): [string, Repo] => [repo.id, repo]));
    const visibility = this.hostId && this.state === ConnectionState.Connected ?
      this.service?.rpcFor(this.hostId).visibility : undefined;
    return this.worktrees.filter(tree => {
      if (this.filters.status !== 'archived' && visibility && !visibility.visible(this.epoch, tree)) {
        return false;
      }
      return (this.filters.repoIds.length === 0 || this.filters.repoIds.includes(tree.repoId)) &&
        workspaceVisible(this.filters.status, tree.isArchived,
          tree.isUnread || conversations.get(tree.id)?.some(row => row.unread), repos.get(tree.repoId)?.hiddenAt);
    }).sort((left, right) => this.compareWorktrees(left, right));
  }

  private updateRows(): void {
    const now = Date.now();
    const groups = new Map<string, Worktree[]>();
    const repos = new Map(this.repos.map((repo: Repo): [string, Repo] => [repo.id, repo]));
    const conversations = workspaceAgentsByTree(this.hostId, this.agents);
    const childMatches = new Set<string>();
    const query = this.filters.query.trim().toLowerCase();
    this.filters.expansion.begin(this.hostId, query);
    const visibility = this.hostId && this.state === ConnectionState.Connected ?
      this.service?.rpcFor(this.hostId).visibility : undefined;
    for (const tree of this.worktrees) {
      const unread = tree.isUnread || conversations.get(tree.id)?.some(row => row.unread);
      if (this.filters.status !== 'archived' && visibility && !visibility.visible(this.epoch, tree)) {
        continue;
      }
      if ((this.filters.repoIds.length && !this.filters.repoIds.includes(tree.repoId)) ||
        !workspaceVisible(this.filters.status, tree.isArchived, unread,
          repos.get(tree.repoId)?.hiddenAt)) {
        continue;
      }
      if (query && this.filters.showAgents &&
        conversations.get(tree.id)?.some(agent => agent.title.toLowerCase().includes(query))) {
        childMatches.add(tree.id);
      } else if (query && ![tree.displayName, tree.name, tree.branch, tree.path, repos.get(tree.repoId)?.displayName]
        .some(value => value?.toLowerCase().includes(query))) {
        continue;
      }
      let group = '';
      if (this.filters.grouping === WorkspaceGrouping.Repository && repos.has(tree.repoId)) {
        group = tree.repoId;
      } else if (this.filters.grouping === WorkspaceGrouping.Unread) {
        group = tree.isArchived ? localized($r('app.string.ws_archived')) : unread ?
          localized($r('app.string.ws_has_unread')) : localized($r('app.string.ws_other'));
      }
      const items = groups.get(group) ?? [];
      items.push(tree);
      groups.set(group, items);
    }
    const rows: WorkspaceRow[] = [];
    const projectGroups = this.filters.grouping === WorkspaceGrouping.Repository;
    const grouped = this.filters.grouping !== WorkspaceGrouping.None;
    const groupIds = Array.from(groups.keys());
    if (projectGroups && this.filters.projectByName) {
      groupIds.sort((left, right) =>
        (repos.get(left)?.displayName ?? left).localeCompare(repos.get(right)?.displayName ?? right));
    }
    groupIds.forEach(group => {
      const groupKey = this.filters.grouping.toString() + ':' + group;
      const closed = grouped && !this.filters.expansion.groupOpen(groupKey);
      const repo = projectGroups ? repos.get(group) : undefined;
      if (grouped) {
        rows.push({ key: 'group:' + groupKey, group: groupKey,
          title: repo?.displayName ?? (group || localized($r('app.string.ws_workspace'))), collapsed: closed, repo });
      }
      if (!closed) {
        const items = groups.get(group)!;
        items.sort((left, right) => this.compareWorktrees(left, right));
        items.forEach(tree => {
          const agents = conversations.get(tree.id) ?? [];
          const childCount = this.filters.showAgents ? agents.length : 0;
          const collapsed = !this.filters.expansion.treeOpen(tree.id, childMatches.has(tree.id));
          rows.push({ key: 'tree:' + tree.id, title: worktreeTitle(tree), worktree: tree,
            repo: repo ? undefined : repos.get(tree.repoId), collapsed, childCount,
            branch: this.filters.showBranch ? distinctWorktreeBranch(tree) : '',
            showBadges: this.filters.showBadges, activity: workspaceActivity(agents, now, tree) });
          if (childCount && !collapsed) {
            workspaceConversationRows(agents).forEach(row => rows.push({
              key: 'agent:' + row.agent.key, title: row.agent.title, agent: row.agent,
              depth: Math.min(2, row.depth + 1), activity: workspaceActivity([row.agent], now)
            }));
          }
        });
      }
    });
    this.rows.replace(rows);
    this.rowCount = rows.length;
  }

  private toggleWorktree(id: string): void {
    this.filters.expansion.toggle('tree', id);
    this.updateRows();
  }

  private toggleGroup(group: string): void {
    this.filters.expansion.toggle('group', group);
    this.updateRows();
  }

  private openFilters(): void {
    this.projectPickerOpen = false;
    this.projectQuery = '';
    this.filterOpen = true;
  }

  private openCreate(): void {
    this.createDraft = this.createDrafts.get(this.hostId) ?? new WorkspaceCreateDraft();
    this.createDrafts.set(this.hostId, this.createDraft);
    const onlyRepo = this.filters.repoIds.length === 1 ? this.filters.repoIds[0] : '';
    if (!this.createDraft.pending && this.repos.some(repo => repo.id === onlyRepo && creatableRepo(repo))) {
      this.createDraft.repoId = onlyRepo;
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
        this.organizeProblem = sendError(error as Error, localized($r('app.string.ws_update_failed')));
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
    Button(action === 'pin' ? (tree.isPinned ? localized($r('app.string.ws_unpin')) :
      localized($r('app.string.ws_pin'))) :
      (tree.isUnread ? localized($r('app.string.ws_mark_read')) : localized($r('app.string.ws_mark_unread'))),
      { type: ButtonType.Normal })
      .height('100%').padding(12).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_soft_accent'))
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
          Button(this.organizeTree.isPinned ? localized($r('app.string.ws_unpin')) : localized($r('app.string.ws_pin'))).margin(4).enabled(!this.organizeBusy)
            .onClick(() => this.organize(this.organizeTree!, 'pin'))
          Button(this.organizeTree.isUnread ? localized($r('app.string.ws_mark_read')) : localized($r('app.string.ws_mark_unread'))).margin(4).enabled(!this.organizeBusy)
            .onClick(() => this.organize(this.organizeTree!, 'read'))
        }
        if (!this.organizeTree.isArchived) {
          if (this.workspaceStatuses.length) {
            Select(this.workspaceStatuses.map((choice): SelectOption => ({ value: choice.label })))
              .selected(this.workspaceStatuses.findIndex(choice => choice.id === this.organizeTree?.workspaceStatus))
              .value(this.workspaceStatuses.find(choice => choice.id === this.organizeTree?.workspaceStatus)?.label ?? localized($r('app.string.ws_move_status_short')))
              .enabled(!this.organizeBusy).accessibilityText(localized($r('app.string.ws_move_status'))).onSelect(index => {
                this.organize(this.organizeTree!, 'status', this.workspaceStatuses[index]?.id);
              })
          }
          TextInput({ text: this.organizeName, placeholder: localized($r('app.string.ws_name_placeholder')) }).maxLength(160)
            .width('100%').height(48).padding({ left: 14, right: 14 }).fontColor($r('app.color.orca_ink'))
            .placeholderColor($r('app.color.orca_muted')).backgroundColor($r('app.color.orca_raised'))
            .border({ width: 0.5, color: $r('app.color.orca_border_subtle') }).borderRadius(RADIUS.control)
            .enabled(!this.organizeBusy).onChange(value => this.organizeName = value)
          Button(localized($r('app.string.ws_save_name'))).enabled(!this.organizeBusy && !!this.organizeName.trim())
            .onClick(() => this.organize(this.organizeTree!, 'rename'))
          if (this.confirmSleep) {
            Text($r('app.string.ws_sleep_hint')).fontColor($r('app.color.orca_ink'))
            Button(localized($r('app.string.ws_sleep_confirm'))).enabled(!this.organizeBusy).onClick(() => this.organize(this.organizeTree!, 'sleep'))
          } else {
            Button(localized($r('app.string.ws_sleep')), { type: ButtonType.Normal })
              .borderRadius(RADIUS.control).enabled(!this.organizeBusy).onClick(() => this.confirmSleep = true)
          }
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  createSheet() {
    WorkspaceCreateSheet({ service: this.service, hostId: this.hostId, repos: this.repos.filter(creatableRepo),
      draft: this.createDraft, onCreated: (tree: Worktree, sessionId: string, agent: string) => {
        this.createOpen = false;
        this.loadWorktrees(true);
        this.onCreated(tree, sessionId, agent);
      } })
  }

  @Builder
  newTabSheet() {
    Scroll() {
      Column({ space: 8 }) {
        Text($r('app.string.ws_new_tab_note')).fontSize(13).fontColor($r('app.color.orca_muted'))
          .width('100%').padding({ bottom: 4 })
        ForEach(this.listedWorktrees(), (tree: Worktree) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.folder')).fontSize(18).fontColor([$r('app.color.orca_muted')])
                .accessibilityLevel('no')
              Column({ space: 2 }) {
                Text(worktreeTitle(tree)).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                if (distinctWorktreeBranch(tree)) {
                  Text(distinctWorktreeBranch(tree)).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              SymbolGlyph($r('sys.symbol.plus')).fontSize(18).fontColor([$r('app.color.orca_accent')])
            }.width('100%')
          }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
            .accessibilityText(localizedArgs($r('app.string.ws_new_tab_open'), worktreeTitle(tree)))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .onClick(() => {
              this.newTabOpen = false;
              this.onNewTab(tree);
            })
        }, (tree: Worktree) => tree.id)
        if (this.listedWorktrees().length === 0) {
          Text($r('app.string.ws_empty')).fontSize(14).fontColor($r('app.color.orca_muted')).padding(8)
        }
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ top: 4, bottom: 4 })
        Button($r('app.string.ws_new'), { type: ButtonType.Normal }).width('100%').height(48)
          .borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
          .enabled(this.state === ConnectionState.Connected && this.repos.some(creatableRepo))
          .focusBox(actionFocus(true)).onClick(() => {
            this.newTabOpen = false;
            this.openCreate();
          })
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  private matchesProject(repo: Repo): boolean {
    return repo.displayName.toLowerCase().includes(this.projectQuery.trim().toLowerCase());
  }

  private projectSelected(repo: Repo): boolean {
    return !this.filters.repoIds.length || this.filters.repoIds.includes(repo.id);
  }

  private canToggleProject(repo: Repo): boolean {
    return !this.projectSelected(repo) || (this.filters.repoIds.length || this.repos.length) > 1;
  }

  private setProject(repo: Repo, checked: boolean): void {
    if (!this.canToggleProject(repo)) {
      return;
    }
    const previous = this.filters.repoIds.length ? this.filters.repoIds : this.repos.map(project => project.id);
    const next = previous.filter(id => id !== repo.id);
    if (checked) {
      next.push(repo.id);
    }
    if (next.length) {
      this.filters.repoIds = next.length === this.repos.length ? [] : next;
    }
  }

  @Builder
  cardOption(title: string, on: boolean, action: (on: boolean) => void) {
    Row() {
      Text(title).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: on }).accessibilityText(title)
        .onChange(action)
    }.width('100%').constraintSize({ minHeight: 44 })
  }

  @Builder
  filtersSheet() {
    if (this.projectPickerOpen) {
      Scroll() {
        Column({ space: 8 }) {
          Button(localized($r('app.string.ws_back_filters'))).height(44).focusBox(actionFocus()).onClick(() => this.projectPickerOpen = false)
          TextInput({ text: this.projectQuery, placeholder: localized($r('app.string.ws_search_projects')) }).height(44).width('100%')
            .padding({ left: 14, right: 14 }).fontColor($r('app.color.orca_ink'))
            .placeholderColor($r('app.color.orca_muted')).backgroundColor($r('app.color.orca_raised'))
            .border({ width: 0.5, color: $r('app.color.orca_border_subtle') }).borderRadius(22)
            .onChange(text => this.projectQuery = text)
          Button(localized($r('app.string.ws_select_all_projects'))).width('100%').height(44).onClick(() => this.filters.repoIds = [])
          ForEach(this.repos.filter(repo => this.matchesProject(repo)), (repo: Repo) => {
            Row({ space: 8 }) {
              ProjectMark({ repo })
              Text(repo.displayName).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                .onClick(() => this.setProject(repo, !this.projectSelected(repo)))
              Checkbox({ name: repo.id }).select(this.projectSelected(repo)).enabled(this.canToggleProject(repo))
                .accessibilityText(repo.displayName)
                .onChange(checked => this.setProject(repo, checked))
            }.width('100%').constraintSize({ minHeight: 44 })
          }, (repo: Repo) => repo.id)
          if (this.projectQuery && !this.repos.some(repo => this.matchesProject(repo))) {
            Text($r('app.string.ws_no_matching_projects')).fontColor($r('app.color.orca_muted'))
          }
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.scrollBar(BarState.Off)
    } else {
      this.filterOverview()
    }
  }

  @Builder
  filterOverview() {
    Scroll() {
      Column({ space: 10 }) {
        Text($r('app.string.ws_filter_title')).fontSize(18).fontColor($r('app.color.orca_ink'))
        Button(this.filters.repoIds.length ?
          localizedArgs($r('app.string.ws_projects_selected'), this.filters.repoIds.length) :
          localized($r('app.string.ws_projects_all')))
          .height(44).width('100%').focusBox(actionFocus()).onClick(() => {
            this.projectQuery = '';
            this.projectPickerOpen = true;
          })
        Text($r('app.string.ws_status')).fontSize(13).fontColor($r('app.color.orca_muted'))
        Select([{ value: localized($r('app.string.ws_all')) }, { value: localized($r('app.string.ws_has_unread')) },
          { value: localized($r('app.string.ws_archived')) }])
          .selected(this.filters.status === 'archived' ? 2 : this.filters.status === 'unread' ? 1 : 0)
          .value(this.filters.status === 'archived' ? localized($r('app.string.ws_archived')) :
            this.filters.status === 'unread' ? localized($r('app.string.ws_has_unread')) : localized($r('app.string.ws_all')))
          .width('100%').accessibilityText(localized($r('app.string.ws_filter_status_a11y'))).focusBox(actionFocus())
          .onSelect((index: number) => this.filters.status = ['', 'unread', 'archived'][index])
        Text($r('app.string.ws_group')).fontSize(13).fontColor($r('app.color.orca_muted'))
        Select(groupingOptions())
          .selected(this.filters.grouping).value(groupingOptions()[this.filters.grouping].value)
          .width('100%').accessibilityText(localized($r('app.string.ws_group_a11y'))).focusBox(actionFocus())
          .onSelect((index: number) => this.filters.grouping = index as WorkspaceGrouping)
        Text($r('app.string.ws_sort')).fontSize(13).fontColor($r('app.color.orca_muted'))
        Select(orderOptions())
          .selected(this.filters.order).value(orderOptions()[this.filters.order].value)
          .width('100%').accessibilityText(localized($r('app.string.ws_sort_a11y'))).focusBox(actionFocus())
          .onSelect((index: number) => this.filters.order = index as WorkspaceOrder)
        if (this.filters.grouping === WorkspaceGrouping.Repository) {
          Text($r('app.string.ws_project_sort')).fontSize(13).fontColor($r('app.color.orca_muted'))
          Select([{ value: localized($r('app.string.ws_order_computer')) },
            { value: localized($r('app.string.ws_project_name')) }])
            .selected(this.filters.projectByName ? 1 : 0).value(this.filters.projectByName ? localized($r('app.string.ws_project_name')) :
              localized($r('app.string.ws_order_computer')))
            .width('100%').accessibilityText(localized($r('app.string.ws_project_sort')))
            .onSelect(index => this.filters.projectByName = index === 1)
        }
        Text($r('app.string.ws_cards')).fontSize(13).fontColor($r('app.color.orca_muted'))
        this.cardOption(localized($r('app.string.ws_agents')), this.filters.showAgents, (on: boolean) => this.filters.showAgents = on)
        this.cardOption(localized($r('app.string.ws_branch')), this.filters.showBranch, (on: boolean) => this.filters.showBranch = on)
        this.cardOption(localized($r('app.string.ws_badges')), this.filters.showBadges, (on: boolean) => this.filters.showBadges = on)
        Button(localized($r('app.string.action_done'))).height(48).width('100%').fontColor($r('app.color.orca_on_primary'))
          .backgroundColor($r('app.color.orca_primary')).onClick(() => this.filterOpen = false)
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.scrollBar(BarState.Off)
  }


  build() {
    Column() {
      if (!this.embedded) {
        Row() {
          if (this.showBack) {
            ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
          }
          Text($r('app.string.ws_title')).fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .layoutWeight(1).padding({ left: this.showBack ? 0 : 16 })
          ActionIcon({ glyph: $r('sys.symbol.arrow_clockwise'),
            label: this.state === ConnectionState.Connected ? localized($r('app.string.ws_refresh')) : localized($r('app.string.ws_reconnect')), action: () => this.refresh() })
        }.height(52).width('100%')
        Row() {
          HostSwitcher({ service: this.service, hostId: this.hostId, showTransport: true, onSelect: this.onSwitchHost })
            .constraintSize({ maxWidth: '100%' })
        }.width('100%').padding({ left: 8, right: 12, bottom: 4 })
      } else {
        Row() {
          HostSwitcher({ service: this.service, hostId: this.hostId, showTransport: true, onSelect: this.onSwitchHost })
            .layoutWeight(1).constraintSize({ maxWidth: '100%' })
          ActionIcon({ glyph: $r('sys.symbol.arrow_clockwise'),
            label: this.state === ConnectionState.Connected ? localized($r('app.string.ws_refresh')) : localized($r('app.string.ws_reconnect')), action: () => this.refresh() })
        }.width('100%').padding({ left: 8, right: 4, bottom: 2 })
      }
      if (this.state !== ConnectionState.Connected) {
        Notice({ title: this.state === ConnectionState.Connecting || this.state === ConnectionState.Reconnecting ?
          connectionLabel(this.state, this.transport) : localized($r('app.string.ws_wait_connection')),
          detail: this.connectionProblem, action: this.needsPairing ? localized($r('app.string.pairing_again')) :
            this.hostId ? localized($r('app.string.ws_reconnect')) : '',
          onAction: () => this.needsPairing ? this.onPairAgain(this.hostId) : this.refresh() })
      } else {
        if (this.connectionProblem) {
          Notice({ title: this.connectionProblem, action: this.needsPairing ? localized($r('app.string.pairing_again')) : '',
            onAction: () => this.onPairAgain(this.hostId) })
        }
        ReadNotice({ read: this.treeStatus, subject: localized($r('app.string.ws_workspace')), retry: () => this.loadWorktrees(true) })
        ReadNotice({ read: this.repoStatus, subject: localized($r('app.string.ws_repo')), retry: () => this.loadRepos(true) })
        if (this.organizeProblem && !this.organizeOpen) {
          Notice({ title: this.organizeProblem, action: localized($r('app.string.action_refresh')), onAction: () => this.refresh() })
        }
        if (this.truncated) {
          Text($r('app.string.ws_partial')).fontSize(12).fontColor($r('app.color.orca_muted'))
            .padding({ left: 16, right: 16, top: 4, bottom: 4 })
        }
        if (this.rowCount === 0 && (this.treeStatus.phase === 'loading' || this.treeStatus.phase === 'slow')) {
          LoadingSkeleton({ label: localized($r('app.string.ws_loading')) })
        } else if (this.rowCount === 0 && this.hasWorktrees && this.treeStatus.phase === 'ready') {
          Notice({ title: this.filters.query || this.filters.repoIds.length || this.filters.status ?
            localized($r('app.string.ws_no_match')) : localized($r('app.string.ws_empty')) })
          if (this.wide && !this.filters.query && !this.filters.repoIds.length && !this.filters.status &&
            this.repos.some(creatableRepo)) {
            Button($r('app.string.ws_new'), { type: ButtonType.Normal })
              .height(44).padding({ left: 14, right: 14 }).margin({ left: 16 })
              .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_panel'))
              .fontColor($r('app.color.orca_ink')).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .onClick(() => this.openCreate())
          }
        }
      }
      if (this.wide) {
        List() {
          LazyForEach(this.rows, (item: DataRow<WorkspaceRow>) => {
            ListItem() {
              WorkspaceRowView({ row: item, wide: this.wide, hostId: this.hostId, selectedHost: this.selectedHost,
                selectedWorktree: this.selectedWorktree,
                onOpen: this.onOpen, onAgentOpen: this.onAgentOpen,
                onToggleWorktree: (tree: Worktree) => this.toggleWorktree(tree.id),
                onToggle: (group: string) => this.toggleGroup(group),
                onManage: (tree: Worktree) => this.openOrganize(tree) })
            }
            .swipeAction(item.value.worktree ? { start: () => this.swipeButton(item.value.worktree!, 'read'),
              end: () => this.swipeButton(item.value.worktree!, 'pin'), edgeEffect: SwipeEdgeEffect.None } : {})
          }, (row: DataRow<WorkspaceRow>) => row.key)
        }
        .scrollBar(BarState.Off)
        .width('100%').layoutWeight(1).cachedCount(3).padding({ bottom: 8 })
        Row({ space: 8 }) {
          Button({ type: ButtonType.Circle }) {
            UiIcon({ glyph: $r('app.media.ui_list_filter'), iconSize: 19,
              tint: this.filters.repoIds.length || this.filters.status ? $r('app.color.orca_accent') : $r('app.color.orca_ink') })
          }.width(44).height(44).padding(0).flexShrink(0).backgroundColor(Color.Transparent)
            .border({ width: 0.5, color: $r('app.color.orca_separator') }).borderRadius(22).clip(true)
            .accessibilityText(localized($r('app.string.ws_filter_title')))
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).onClick(() => this.openFilters())
          InlineSearchField({ query: this.filters.query, placeholder: localized($r('app.string.ws_search')),
            onQueryChange: (value: string) => this.filters.query = value })
            .layoutWeight(1)
          Button({ type: ButtonType.Circle }) {
            UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 20, tint: $r('app.color.orca_on_create_action') })
          }.width(44).height(44).padding(0).flexShrink(0).backgroundColor($r('app.color.orca_create_action'))
            .accessibilityText(localized($r('app.string.ws_new_tab')) + ' · ' + localized($r('app.string.ws_new')))
            .enabled(this.state === ConnectionState.Connected)
            .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            .onClick(() => this.newTabOpen = true)
        }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 8 })
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          List() {
            LazyForEach(this.rows, (item: DataRow<WorkspaceRow>) => {
              ListItem() {
                WorkspaceRowView({ row: item, wide: this.wide, hostId: this.hostId, selectedHost: this.selectedHost,
                  selectedWorktree: this.selectedWorktree,
                  onOpen: this.onOpen, onAgentOpen: this.onAgentOpen,
                  onToggleWorktree: (tree: Worktree) => this.toggleWorktree(tree.id),
                  onToggle: (group: string) => this.toggleGroup(group),
                  onManage: (tree: Worktree) => this.openOrganize(tree) })
              }
              .swipeAction(item.value.worktree ? { start: () => this.swipeButton(item.value.worktree!, 'read'),
                end: () => this.swipeButton(item.value.worktree!, 'pin'), edgeEffect: SwipeEdgeEffect.None } : {})
            }, (row: DataRow<WorkspaceRow>) => row.key)
          }
          .scrollBar(BarState.Off)
          .width('100%').height('100%').cachedCount(3).padding({ bottom: 68 + this.bottomInset })
          FloatingSearchBar({
            query: this.filters.query,
            placeholder: localized($r('app.string.ws_search_placeholder')),
            searchA11y: localized($r('app.string.ws_search')),
            filterLabel: localized($r('app.string.ws_filter_title')),
            filterActive: this.filters.repoIds.length > 0 || !!this.filters.status,
            filterBadgeCount: this.filters.repoIds.length + (this.filters.status ? 1 : 0),
            showAdd: true,
            addLabel: localized($r('app.string.ws_new_tab')),
            addEnabled: this.state === ConnectionState.Connected,
            bottomInset: this.bottomInset,
            onQueryChange: (value: string) => this.filters.query = value,
            onFilter: () => this.openFilters(),
            onAdd: () => this.newTabOpen = true
          })
        }.width('100%').layoutWeight(1)
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet($$this.filterOpen, this.filtersSheet(), { height: SheetSize.LARGE, showClose: true,
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark') })
    .bindSheet($$this.newTabOpen, this.newTabSheet(), {
      title: { title: localized($r('app.string.ws_new_tab')) }, height: SheetSize.MEDIUM, showClose: true,
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark')
    })
    .bindSheet($$this.createOpen, this.createSheet(), {
      title: { title: localized($r('app.string.ws_new')) }, height: SheetSize.MEDIUM, showClose: true,
      backgroundColor: $r('app.color.orca_panel'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.createDraft.busy) {
          action.dismiss();
        }
      }
    })
    .bindSheet($$this.organizeOpen, this.organizeSheet(), { title: { title: localized($r('app.string.ws_organize')) }, height: SheetSize.MEDIUM,
      showClose: true, backgroundColor: $r('app.color.orca_panel') })
  }
}

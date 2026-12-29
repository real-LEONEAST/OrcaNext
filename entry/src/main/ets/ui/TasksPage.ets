import { pairingScope, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import { common, Want } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { formatRelativeTime } from '../rpc/BotRpc';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, LoadingSkeleton, Notice, PageTitle, actionFocus } from './Chrome';
import { FloatingSearchBar } from './FloatingSearchBar';
import { IconButton, UiIcon } from './IconControls';
import {
  TaskCheckRow,
  TaskCheckState,
  TaskItem,
  aggregateChecksState,
  checkRunState,
  safeHttpUrl,
  taskAuthorLabel,
  taskIndicatorLabel,
  taskStateLabel
} from './models/Batch3Routes';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import {
  TaskFilters, TaskGroup, TaskSort, TaskStatus, TaskStream, TaskTab, personalTasks, taskBadge, taskGroups,
  taskLoadKey, taskQueries, taskQueryTooLong, withoutTaskPreset
} from './models/TaskFilters';
import {
  TaskFailure, TaskRequest, TaskRow, TaskSnapshot, TaskSource, TaskSources, selectTasks, taskSources, withTaskSlot
} from './models/TaskSources';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { SegmentOption, SegmentedControl } from './primitives/SegmentedControl';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, SECTION_HEADER, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

@Component
export struct TasksPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop @Watch('hostChanged') repo: string = '';
  @Prop root: boolean = false;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private refreshing: boolean = false;
  @State private problem: string = '';
  @State private hint: string = '';
  @State private catalog: TaskSource[] = [];
  @State private filters: TaskFilters = new TaskFilters();
  @State private draft: TaskFilters = new TaskFilters();
  @State private filterOpen: boolean = false;
  @State private pickingRepos: boolean = false;
  @State private input: string = '';
  @State private queryTooLong: boolean = false;
  @State private groups: TaskGroup[] = [];
  @State private narrow: boolean = false;
  @State private selectionReset: boolean = false;
  @State private lostRepos: number = 0;
  @State private result: TaskSnapshot = new TaskSnapshot();
  private search: string = '';
  private searchTimer: number = -1;
  private scrolled: boolean = false;
  @State private expandedId: string = '';
  @State private checks: TaskCheckRow[] = [];
  @State private checksLoading: boolean = false;
  @State private checksProblem: string = '';
  private feed?: TaskSources;
  private client?: RuntimeRpc;
  private checksCache = new Map<string, TaskCheckRow[]>();
  private visible = false;
  @State private stale: boolean = true;
  @State private lastSyncedAt: number = 0;
  private identity = '';
  private previewKey = '';
  private revision = 0;
  private checkRevision = 0;
  private epoch = 0;
  private stopWatching?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.stopWatching = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopWatching?.();
    this.disconnect();
  }

  private resetChecks(): void {
    this.checkRevision++;
    this.expandedId = '';
    this.checks = [];
    this.checksLoading = false;
    this.checksProblem = '';
  }

  private snapshotKey(): string {
    return snapshotKind('tasks', this.identity, JSON.stringify([this.repo, taskLoadKey(this.filters, this.search)]));
  }

  private restoreTasks(): void {
    const key = this.snapshotKey();
    if (!key || this.previewKey === key || this.lastSyncedAt) return;
    this.previewKey = key;
    snapshots.read(this.hostId, key).then(page => {
      if (!this.visible || this.previewKey !== key || this.snapshotKey() !== key || this.lastSyncedAt ||
        this.result.rows.length || !page?.payload.tasks?.length) return;
      const restored = new TaskSnapshot();
      restored.rows = page.payload.tasks;
      this.result = restored;
      this.lastSyncedAt = page.savedAt;
      this.stale = true;
      this.projectRows();
    });
  }

  private clearResults(): void {
    this.lastSyncedAt = 0;
    this.previewKey = '';
    this.result = new TaskSnapshot();
    this.groups = [];
  }

  private cancelReads(): void {
    this.revision++;
    this.resetChecks();
    this.checksCache.clear();
    this.loading = false;
    this.refreshing = false;
    this.feed = undefined;
    this.stale = true;
    this.scrolled = false;
    this.problem = '';
    this.hint = '';
    this.selectionReset = false;
    this.lostRepos = 0;
  }

  private disconnect(): void {
    this.cancelSearch();
    this.input = this.search;
    this.queryTooLong = taskQueryTooLong(this.filters, this.search);
    this.filterOpen = false;
    this.cancelReads();
    this.online = false;
    this.epoch = 0;
    this.client = undefined;
    this.catalog = [];
  }

  private hostChanged(): void {
    this.disconnect();
    this.clearResults();
    this.identity = '';
    this.filters = new TaskFilters();
    this.input = '';
    this.search = '';
    this.queryTooLong = false;
    this.syncHost();
  }

  private connectedRpc(): RuntimeRpc | undefined {
    try {
      return this.service!.rpcFor(this.hostId);
    } catch {
      return undefined;
    }
  }

  private syncHost(): void {
    if (!this.visible) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    const identity = host?.fault?.action === 'pair' ? '' : pairingScope(host?.profile);
    if (identity !== this.identity || !host || host.fault?.action === 'pair') {
      this.disconnect();
      this.clearResults();
      this.identity = identity;
    }
    this.restoreTasks();
    const rpc = this.connectedRpc();
    if (!rpc || host?.state !== ConnectionState.Connected) {
      if (this.online) {
        this.disconnect();
      }
    } else if (rpc !== this.client || host.connectionEpoch !== this.epoch) {
      this.catalog = [];
      this.client = rpc;
      this.epoch = host.connectionEpoch;
      this.online = true;
      this.load('initial');
    }
  }

  private requestGuard(rpc: RuntimeRpc): () => boolean {
    const hostId = this.hostId;
    const epoch = this.epoch;
    const revision = this.revision;
    const fixed = this.repo;
    return (): boolean => {
      if (!this.visible || !this.online || hostId !== this.hostId || revision !== this.revision ||
        fixed !== this.repo || rpc !== this.client || epoch !== this.epoch) {
        return false;
      }
      const host = this.service!.getHostSnapshot(hostId);
      return host?.state === ConnectionState.Connected && host.connectionEpoch === epoch && rpc === this.connectedRpc();
    };
  }

  private async load(request: TaskRequest, retryKey: string = ''): Promise<void> {
    const rpc = this.client;
    const first = request === 'initial' || request === 'refresh';
    if (!this.visible || !this.online || !rpc || this.queryTooLong || (!first && (this.loading || !this.feed))) {
      return;
    }
    if (first) {
      this.cancelReads();
      this.restoreTasks();
    }
    const current = this.requestGuard(rpc);
    this.scrolled = false;
    this.loading = true;
    this.refreshing = request === 'refresh';
    try {
      if (first) {
        if (this.refreshing || !this.catalog.length) {
          const catalog = await withTaskSlot(this.hostId, current, () => rpc.listRepos());
          if (!current()) {
            return;
          }
          if (!catalog || !Array.isArray(catalog.repos)) {
            this.catalog = [];
            this.problem = localized($r('app.string.tasks_repo_list_failed'));
            return;
          }
          this.catalog = taskSources(this.hostId, catalog.repos, this.repo);
        }
        const selected = selectTasks(this.catalog, this.filters.keys);
        if (selected.lost || selected.reset || !selected.sources.length) this.clearResults();
        if (!selected.sources.length) {
          this.stale = false;
          this.lastSyncedAt = Date.now();
          snapshots.write(this.hostId, this.snapshotKey(), { tasks: [] });
        }
        this.filters.keys = selected.keys;
        this.selectionReset = selected.reset;
        this.lostRepos = selected.lost;
        this.feed = new TaskSources(selected.sources, rpc.tasks, taskQueries(this.filters, this.search));
      }
      await this.feed!.load(request, current, (result: TaskSnapshot) => {
        if (current()) {
          const complete = result.completed === result.total;
          if (this.lastSyncedAt && !complete) return;
          if (this.result.rows.length && this.lastSyncedAt && result.failures.length && (first || this.stale)) {
            // A partial fan-out cannot prove that missing rows were removed.
            result.rows = this.result.rows;
            result.newestBoundary = this.result.newestBoundary;
            this.stale = true;
          } else if (complete && result.successful) {
            this.stale = false;
            this.lastSyncedAt = Date.now();
            this.previewKey = '';
            if (!result.failures.length) {
              snapshots.write(this.hostId, this.snapshotKey(), { tasks: result.rows });
            }
          }
          if (this.expandedId) {
            const before = this.result.rows.find(row => row.id === this.expandedId);
            const after = result.rows.find(row => row.id === this.expandedId);
            if (before?.task.headSha !== after?.task.headSha) {
              this.resetChecks();
            }
          }
          const sameRows = this.result.rows === result.rows ||
            JSON.stringify(this.result.rows) === JSON.stringify(result.rows);
          this.result = result;
          if (!sameRows) this.projectRows();
        }
      }, retryKey);
    } catch {
      if (current()) {
        this.catalog = [];
        this.problem = localized($r('app.string.tasks_repo_list_failed'));
      }
    } finally {
      if (current()) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  private tabs(): SegmentOption[] {
    return [
      { value: 'forYou', label: localized($r('app.string.tasks_filter_for_you')) },
      { value: 'issue', label: localized($r('app.string.tasks_filter_issues')) },
      { value: 'pr', label: localized($r('app.string.tasks_filter_prs')) }
    ];
  }

  private statuses(): SegmentOption[] {
    const options: SegmentOption[] = [{ value: 'open', label: localized($r('app.string.tasks_filter_open')) }];
    if (this.draft.tab === 'pr') {
      options.push({ value: 'merged', label: localized($r('app.string.tasks_filter_merged')) });
    }
    options.push({ value: 'closed', label: localized($r('app.string.tasks_filter_closed')) });
    return options;
  }

  private streamLabel(stream: TaskStream): string {
    switch (stream) {
      case 'review': return localized($r('app.string.tasks_filter_review_requested'));
      case 'mine': return localized($r('app.string.tasks_filter_my_prs'));
      case 'assigned': return localized($r('app.string.tasks_filter_assigned'));
      default: return '';
    }
  }

  private cancelSearch(): void {
    if (this.searchTimer !== -1) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  private editSearch(value: string): void {
    this.cancelSearch();
    this.input = value;
    if (!value.trim()) {
      this.submitSearch();
    } else {
      this.searchTimer = setTimeout(() => this.submitSearch(), 300);
    }
  }

  private submitSearch(): void {
    this.commitFilters(this.filters, this.input);
  }

  private switchTab(value: string): void {
    if (!this.filters.allTypes && value === this.filters.tab) {
      return;
    }
    const next = new TaskFilters(this.filters);
    next.tab = value as TaskTab;
    next.status = 'open';
    next.allTypes = false;
    if (personalTasks(next)) {
      next.sort = 'newest';
    }
    this.commitFilters(next, withoutTaskPreset(this.input));
  }

  private openFilters(): void {
    this.draft = new TaskFilters(this.filters);
    this.pickingRepos = false;
    this.filterOpen = true;
  }

  private resetDraft(): void {
    const next = new TaskFilters();
    next.tab = this.filters.tab;
    this.draft = next;
  }

  private setAllTypes(value: boolean): void {
    this.draft.allTypes = value;
    this.draft.status = 'open';
    if (personalTasks(this.draft)) {
      this.draft.sort = 'newest';
    }
  }

  private toggleRepo(key: string): void {
    if (this.repo.trim() || !this.catalog.some(source => source.available && source.key === key)) {
      return;
    }
    const keys = this.draft.keys;
    this.draft.keys = keys.includes(key) ? keys.filter(other => other !== key) : keys.concat(key);
  }

  private applyFilters(): void {
    this.filterOpen = false;
    const next = new TaskFilters(this.draft);
    next.keys = this.repo.trim() ? [] : selectTasks(this.catalog, next.keys).keys;
    const changePreset = next.status !== this.filters.status || next.allTypes !== this.filters.allTypes;
    this.commitFilters(next, changePreset ? withoutTaskPreset(this.input) : this.input);
  }

  private commitFilters(next: TaskFilters, value: string): void {
    this.cancelSearch();
    this.scrolled = false;
    this.input = value;
    const text = value.trim();
    const tooLong = taskQueryTooLong(next, text);
    const reload = !tooLong && (this.queryTooLong ||
      taskLoadKey(next, text) !== taskLoadKey(this.filters, this.search));
    this.filters = next;
    this.search = text;
    this.queryTooLong = tooLong;
    if (tooLong || reload) {
      this.cancelReads();
      this.clearResults();
      if (tooLong) return;
      this.restoreTasks();
      this.load('initial');
    } else {
      this.projectRows();
    }
  }

  private projectRows(): void {
    this.groups = taskGroups(this.result.rows, this.filters, this.search, this.result.newestBoundary);
    if (this.expandedId && !this.groups.some(group => group.rows.some(row => row.id === this.expandedId))) {
      this.resetChecks();
    }
  }

  private reachEnd(): void {
    if (this.scrolled && !this.loading && this.groups.length && this.result.hasMore) {
      this.load('more');
    }
  }

  private repoLabel(filters: TaskFilters = this.filters): string {
    const selected = selectTasks(this.catalog, filters.keys);
    if (this.repo.trim()) {
      return selected.sources[0]?.label ?? localized($r('app.string.tasks_repo_unavailable'));
    }
    if (!selected.keys.length) {
      return localized($r('app.string.tasks_repo_all'));
    }
    return selected.sources.length === 1 ? selected.sources[0].label :
      localizedArgs($r('app.string.tasks_filter_selected_count'), selected.sources.length);
  }

  private unavailableCount(): number {
    return this.filters.keys.length ? 0 : this.catalog.filter(source => !source.available).length;
  }

  private failureLabel(failure: TaskFailure): string {
    if (failure.status === 'unavailable') {
      return localized($r('app.string.tasks_repo_unsupported'));
    }
    if (failure.status === 'unauthorized') {
      return localized($r('app.string.tasks_repo_unauthorized'));
    }
    return localized($r('app.string.tasks_repo_incomplete'));
  }

  private toggleItem(clicked: TaskRow): void {
    if (!this.online || this.stale) return;
    const row = this.result.rows.find(candidate => candidate.id === clicked.id);
    if (!row) {
      return;
    }
    const close = this.expandedId === row.id;
    this.resetChecks();
    if (close) {
      return;
    }
    this.expandedId = row.id;
    if (row.task.type === 'pr') {
      const cached = this.checksCache.get(JSON.stringify([row.id, row.task.headSha]));
      if (cached) {
        this.checks = cached;
      } else {
        this.loadChecks(row.task, row.id);
      }
    }
  }

  private async loadChecks(item: TaskItem, key: string): Promise<void> {
    const rpc = this.client;
    if (!rpc) {
      return;
    }
    const active = this.requestGuard(rpc);
    const revision = ++this.checkRevision;
    const current = (): boolean => active() && this.expandedId === key && revision === this.checkRevision;
    this.checksLoading = true;
    try {
      const page = await withTaskSlot(this.hostId, current, () => rpc.tasks.prChecks(item.repo, item, false));
      if (!current() || !page) {
        return;
      }
      if (page.status === 'ok') {
        this.checksCache.set(JSON.stringify([key, item.headSha]), page.checks);
        this.checks = page.checks;
      } else {
        this.checksProblem = page.message;
      }
    } catch {
      if (current()) {
        this.checksProblem = '暂时无法读取检查状态';
      }
    } finally {
      if (current()) {
        this.checksLoading = false;
      }
    }
  }

  private async copyLink(url: string): Promise<void> {
    if (!this.online || this.stale) return;
    const safe = safeHttpUrl(url);
    if (!safe) {
      this.hint = '暂无可复制的链接';
      return;
    }
    try {
      await pasteboard.getSystemPasteboard().setData(
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, safe));
      this.hint = '已复制链接';
    } catch (error) {
      this.hint = '复制链接失败';
    }
  }

  private openExternal(url: string): void {
    if (!this.online || this.stale) return;
    const safe = safeHttpUrl(url);
    if (!safe) {
      this.hint = '链接无效，无法打开';
      return;
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = { action: 'ohos.want.action.viewData', uri: safe };
      context.startAbility(want).catch((error: BusinessError) => {
        this.hint = '无法打开系统浏览器';
      });
    } catch (error) {
      this.hint = '无法打开系统浏览器';
    }
  }

  private taskColor(item: TaskItem): Resource {
    switch (item.state) {
      case 'draft': return $r('app.color.orca_muted');
      case 'merged': return $r('app.color.orca_syntax_function');
      case 'closed': return item.type === 'issue' ? $r('app.color.orca_accent') : $r('app.color.orca_danger');
      default: return $r('app.color.orca_online');
    }
  }

  private subtitle(item: TaskRow): string {
    return [taskStateLabel(item.task.state), item.source.label + ' #' + item.task.number,
      taskAuthorLabel(item.task)].join(' · ');
  }

  private groupTitle(group: TaskGroup): string {
    return group.label || this.streamLabel(group.stream) + (group.stream === 'review' ? ' · ' + group.rows.length : '');
  }

  private groupRows(key: string): TaskRow[] {
    return this.groups.find(group => group.key === key)?.rows ?? [];
  }

  private bottomPadding(): number {
    const gesture = this.keyboardVisible ? 0 :
      (Number.isFinite(this.gestureBottom) && this.gestureBottom > 0 ? this.gestureBottom : 0);
    return (this.wide ? 16 : 74 + Math.max(0, this.bottomInset)) + gesture;
  }

  private checkSemantic(state: TaskCheckState): 'done' | 'failed' | 'idle' {
    if (state === 'pass') {
      return 'done';
    }
    if (state === 'fail') {
      return 'failed';
    }
    return 'idle';
  }

  @Builder
  indicator(item: TaskItem) {
    if (item.type === 'issue') {
      UiIcon({
        glyph: item.state === 'closed' ? $r('app.media.ui_check_circle') : $r('app.media.ui_circle'),
        tint: this.taskColor(item), iconSize: 18
      })
    } else {
      Shape() {
        Path().commands('M4 6V12 M10 4H12Q14 4 14 6V12 M11 1L8 4L11 7')
        Path().commands('M2 4a2 2 0 1 0 4 0a2 2 0 1 0 -4 0 M2 14a2 2 0 1 0 4 0a2 2 0 1 0 -4 0 ' +
          'M12 14a2 2 0 1 0 4 0a2 2 0 1 0 -4 0')
      }
      .width(18).height(18).viewPort({ x: 0, y: 0, width: '18px', height: '18px' })
      .stroke(this.taskColor(item)).strokeWidth('1.5px').fill(Color.Transparent)
      .accessibilityLevel('no')
    }
  }

  @Builder
  checkRow(check: TaskCheckRow) {
    Row({ space: 8 }) {
      if (checkRunState(check.status, check.conclusion) === 'pending') {
        WorkingSpinnerRing({ ringSize: 13, label: check.name })
      } else {
        SemanticStatusDot({
          status: this.checkSemantic(checkRunState(check.status, check.conclusion)),
          dotSize: 6,
          label: check.name
        })
      }
      Text(check.name)
        .fontSize(13)
        .fontColor($r('app.color.orca_ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(taskIndicatorLabel(checkRunState(check.status, check.conclusion)))
        .fontSize(12)
        .fontColor($r('app.color.orca_muted'))
      if (safeHttpUrl(check.url)) {
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_external_link'), iconSize: 18, tint: $r('app.color.orca_muted') })
        }
        .width(44)
        .height(44)
        .padding(0)
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent)
        .focusBox(actionFocus())
        .accessibilityText(t('page_ui_open_check_details', '打开检查详情'))
        .onClick(() => this.openExternal(check.url))
      }
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 4, top: 2, bottom: 2 })
  }

  @Builder
  expanded(item: TaskItem) {
    Column({ space: 10 }) {
      if (item.type === 'pr') {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(t('page_ui_checks_summary', '检查'))
              .fontSize(SECTION_HEADER.fontSize)
              .lineHeight(lineHeightFp(SECTION_HEADER))
              .fontWeight(SECTION_HEADER.fontWeight)
              .fontColor($r('app.color.orca_secondary'))
            if (this.checks.length) {
              Text(taskIndicatorLabel(aggregateChecksState(this.checks)) + ' · ' + this.checks.length.toString())
                .fontSize(META.fontSize)
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
            }
          }.width('100%')
          if (this.checksLoading) {
            Row({ space: 8 }) {
              WorkingSpinnerRing({ ringSize: 14, label: t('page_ui_reading_checks', '正在读取检查') })
              Text(t('page_ui_reading_checks_state', '正在读取检查状态…'))
                .fontSize(13).fontColor($r('app.color.orca_muted'))
            }.width('100%').constraintSize({ minHeight: 44 })
          } else if (this.checksProblem) {
            Text(this.checksProblem)
              .fontSize(13)
              .fontColor($r('app.color.orca_muted'))
              .width('100%')
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          } else if (this.checks.length) {
            Column() {
              ForEach(this.checks, (check: TaskCheckRow, index: number) => {
                if (index > 0) {
                  Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle'))
                    .margin({ left: 12, right: 12 }).accessibilityLevel('no')
                }
                this.checkRow(check)
              }, (check: TaskCheckRow) => check.name + ':' + check.status + ':' + check.conclusion)
            }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.control).clip(true)
          } else {
            Text(t('page_ui_no_checks', '该 PR 暂无检查记录'))
              .fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
              .padding({ left: 2, top: 2, bottom: 2 })
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if (item.branchName || item.headSha) {
        Column({ space: 4 }) {
          if (item.branchName) {
            Row({ space: 8 }) {
              Text(t('page_ui_branch', '分支'))
                .fontSize(12).fontColor($r('app.color.orca_muted')).width(44)
              Text(item.branchName)
                .fontSize(13).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%')
          }
          if (item.headSha) {
            Row({ space: 8 }) {
              Text('SHA')
                .fontSize(12).fontColor($r('app.color.orca_muted')).width(44)
              Text(item.headSha.slice(0, 12))
                .fontSize(13).fontFamily('monospace').fontColor($r('app.color.orca_secondary'))
                .layoutWeight(1).maxLines(1).copyOption(CopyOptions.LocalDevice)
            }.width('100%')
          }
        }.width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .backgroundColor($r('app.color.orca_raised')).borderRadius(RADIUS.control)
      }
      if (item.labels.length) {
        Column({ space: 4 }) {
          Text(t('page_ui_labels', '标签'))
            .fontSize(12).fontColor($r('app.color.orca_muted')).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(item.labels, (label: string) => {
              Text(label)
                .fontSize(12)
                .fontColor($r('app.color.orca_secondary'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(10)
                .backgroundColor($r('app.color.orca_raised'))
                .margin({ right: 6, bottom: 4 })
            }, (label: string) => label)
          }.width('100%')
        }.width('100%')
      }
      Row({ space: 4 }) {
        Button('复制链接', { type: ButtonType.Normal })
          .height(44)
          .padding({ left: 8, right: 8 })
          .borderRadius(RADIUS.control)
          .fontSize(14)
          .fontColor($r('app.color.orca_accent'))
          .backgroundColor(Color.Transparent)
          .focusBox(actionFocus())
          .onClick(() => this.copyLink(item.url))
        Button('在浏览器打开', { type: ButtonType.Normal })
          .height(44)
          .padding({ left: 8, right: 8 })
          .borderRadius(RADIUS.control)
          .fontSize(14)
          .fontColor($r('app.color.orca_accent'))
          .backgroundColor(Color.Transparent)
          .focusBox(actionFocus())
          .onClick(() => this.openExternal(item.url))
      }.width('100%')
    }
    .width('100%')
    .padding({ left: 14, right: 10, top: 0, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  taskRow(item: TaskItem) {
    Row({ space: 8 }) {
      Text(item.title)
        .fontSize(ROW_TITLE_MEDIUM.fontSize)
        .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink'))
        .layoutWeight(1)
        .maxLines(this.narrow ? 2 : 1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (item.updatedAt || item.createdAt) {
        Text(formatRelativeTime(item.updatedAt || item.createdAt))
          .fontSize(META.fontSize)
          .fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor($r('app.color.orca_muted'))
          .flexShrink(0)
      }
    }.width('100%')
  }

  @Builder
  taskCard(item: TaskRow) {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            this.indicator(item.task)
          }.width(18).height(20).flexShrink(0)
          Column({ space: 3 }) {
            this.taskRow(item.task)
            Text(this.subtitle(item))
              .fontSize(ROW_SUBTITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          DisclosureArrow({ expanded: this.expandedId === item.id })
        }.width('100%')
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent)
      .focusBox(actionFocus())
      .hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText((item.task.type === 'pr' ? 'PR' : 'Issue') + ' · ' + item.task.title + ' · ' + this.subtitle(item))
      .enabled(this.online && !this.stale)
      .onClick(() => this.toggleItem(item))
      if (this.expandedId === item.id) {
        this.expanded(item.task)
      }
    }
    .width('100%')
  }

  @Builder
  repoPicker() {
    GroupedCard({ onSheet: true }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Text($r('app.string.tasks_repo_all')).layoutWeight(1).fontSize(16).fontColor($r('app.color.orca_ink'))
          if (!selectTasks(this.catalog, this.draft.keys).keys.length) {
            UiIcon({ glyph: $r('app.media.ui_check'), tint: $r('app.color.orca_accent'), iconSize: 18 })
          }
        }.width('100%')
      }
      .width('100%').height(48).padding({ left: 14, right: 18 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).onClick(() => this.draft.keys = [])
      ForEach(this.catalog, (source: TaskSource) => {
        GroupedDivider()
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(source.label).fontSize(16).fontColor($r('app.color.orca_ink'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (!source.available) {
              Text($r('app.string.tasks_repo_unavailable')).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
            }
          }.alignItems(HorizontalAlign.Start).layoutWeight(1).onClick(() => this.toggleRepo(source.key))
          Checkbox({ name: source.label })
            .select(this.draft.keys.includes(source.key))
            .accessibilityText(source.label)
            .onChange((checked: boolean) => {
              if (checked !== this.draft.keys.includes(source.key)) {
                this.toggleRepo(source.key);
              }
            })
        }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 10, top: 4, bottom: 4 })
        .enabled(source.available).opacity(source.available ? 1 : 0.55)
      }, (source: TaskSource) => source.key + ':' + source.label + ':' + source.available)
    }
  }

  @Builder
  filterOverview() {
    GroupedCard({ onSheet: true }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Text($r('app.string.tasks_repo_filter')).fontSize(16).fontColor($r('app.color.orca_ink'))
          Text(this.repoLabel(this.draft)).layoutWeight(1).fontSize(14).fontColor($r('app.color.orca_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.End)
          if (!this.repo.trim()) {
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_muted') })
          }
        }.width('100%')
      }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 14, right: 14 })
      .borderRadius(RADIUS.control)
      .enabled(!this.repo.trim() && this.catalog.length > 0).focusBox(actionFocus())
      .backgroundColor(Color.Transparent).onClick(() => this.pickingRepos = true)
      GroupedDivider()
      Row({ space: 10 }) {
        Text($r('app.string.tasks_filter_all_types')).fontSize(16).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.draft.allTypes })
          .accessibilityText(localized($r('app.string.tasks_filter_all_types')))
          .onChange((on: boolean) => this.setAllTypes(on))
      }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 14, right: 14 })
    }
    if (!this.draft.allTypes && this.draft.tab !== 'forYou') {
      Text($r('app.string.tasks_filter_status')).fontSize(14).fontColor($r('app.color.orca_secondary'))
      SegmentedControl({
        options: this.statuses(), selected: this.draft.status, onSheet: true,
        onChange: (value: string) => this.draft.status = value as TaskStatus
      })
    }
    if (!personalTasks(this.draft)) {
      Text($r('app.string.tasks_filter_sort')).fontSize(14).fontColor($r('app.color.orca_secondary'))
      SegmentedControl({
        options: [
          { value: 'newest', label: localized($r('app.string.tasks_filter_newest')) },
          { value: 'repository', label: localized($r('app.string.tasks_filter_by_repo')) }
        ],
        selected: this.draft.sort, onSheet: true,
        onChange: (value: string) => this.draft.sort = value as TaskSort
      })
    }
  }

  @Builder
  filtersSheet() {
    Column({ space: 12 }) {
      Row({ space: 6 }) {
        Button(localized(this.pickingRepos ? $r('app.string.action_back') : $r('app.string.tasks_filter_reset')), { type: ButtonType.Normal })
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).fontSize(15)
          .height(44).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control).focusBox(actionFocus())
          .onClick(() => {
            if (this.pickingRepos) {
              this.pickingRepos = false;
            } else {
              this.resetDraft();
            }
          })
        Text(this.pickingRepos ? $r('app.string.tasks_repo_filter') : $r('app.string.tasks_filter_more'))
          .fontWeight(FontWeight.Medium).fontSize(17).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button(localized($r('app.string.tasks_filter_done')), { type: ButtonType.Normal })
          .height(44).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control)
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_accent'))
          .backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).onClick(() => this.applyFilters())
      }.width('100%')
      Scroll() {
        Column({ space: 14 }) {
          if (this.pickingRepos) {
            this.repoPicker()
          } else {
            this.filterOverview()
          }
        }.alignItems(HorizontalAlign.Start).width('100%').padding({ bottom: 24 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').constraintSize({ maxWidth: 640 }).padding(16)
  }

  @Builder
  searchBar() {
    FloatingSearchBar({
      query: this.input,
      placeholder: localized($r('app.string.tasks_filter_search_placeholder')),
      filterLabel: localized($r('app.string.tasks_filter_more')) + ' · ' + this.repoLabel(),
      filterActive: taskBadge(this.filters) > 0,
      filterBadgeCount: taskBadge(this.filters),
      bottomInset: this.wide ? 0 : Math.max(0, this.bottomInset),
      gestureBottom: this.gestureBottom,
      keyboardVisible: this.keyboardVisible,
      onQueryChange: (value: string) => this.editSearch(value),
      onSubmit: () => this.submitSearch(),
      onFilter: () => this.openFilters()
    })
  }

  @Builder
  navigation() {
    Column({ space: 6 }) {
      if (this.filters.allTypes) {
        // Mixed browsing is an extension. Keep all three tabs reachable
        // without falsely selecting the first segment.
        Row() {
          ForEach(this.tabs(), (tab: SegmentOption) => {
            Button(tab.label, { type: ButtonType.Normal }).fontSize(14).height(34)
              .layoutWeight(1).padding(4).borderRadius(RADIUS.control)
              .fontColor($r('app.color.orca_secondary')).backgroundColor(Color.Transparent)
              .focusBox(actionFocus()).onClick(() => this.switchTab(tab.value))
          }, (tab: SegmentOption) => tab.value)
        }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.control)
      } else {
        SegmentedControl({
          options: this.tabs(), selected: this.filters.tab, compact: true, showBorder: true,
          onChange: (value: string) => this.switchTab(value)
        })
      }
      if (this.filters.allTypes || this.repo.trim() || this.filters.keys.length) {
        Text((this.filters.allTypes ? localized($r('app.string.tasks_filter_all_types')) + ' · ' : '') +
          this.repoLabel()).fontSize(META.fontSize).fontColor($r('app.color.orca_secondary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 16, right: 16, top: 2, bottom: 6 })
      .alignItems(HorizontalAlign.Start)
  }

  @Builder
  taskList() {
    if (this.selectionReset) {
      Notice({ title: localized($r('app.string.tasks_repo_selection_reset')) })
    } else if (this.lostRepos || this.unavailableCount()) {
      Text(localized($r('app.string.tasks_repo_unavailable')) + ' · ' + (this.lostRepos || this.unavailableCount()))
        .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    }
    if (this.result.personalUnsupported) {
      Notice({ title: localized($r('app.string.tasks_filter_for_you_unsupported')),
        action: localized($r('app.string.tasks_filter_issues')), onAction: () => this.switchTab('issue') })
    }
    if (this.result.loadedOnly) {
      Notice({ title: localized($r('app.string.tasks_filter_loaded_only')) })
    }
    if (this.lastSyncedAt && !this.online && (this.stale || this.loading)) {
      Text(localized($r('app.string.cache_sync_last')) + ' · ' + formatRelativeTime(this.lastSyncedAt))
        .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    } else if (this.loading && this.result.total > 0 && !this.result.rows.length) {
      Text(localizedArgs($r('app.string.tasks_repo_progress'), this.result.completed, this.result.total))
        .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    }
    if (this.loading && !this.lastSyncedAt && !this.result.rows.length) {
      LoadingSkeleton({ label: '正在读取任务', rows: [0, 1, 2] })
    } else if (!this.result.total && !this.stale && !this.loading) {
      Notice({ title: localized($r('app.string.tasks_repo_empty_repos')) })
    } else if (this.result.failures.length) {
      Notice({ title: localized(this.result.successful ? $r('app.string.tasks_repo_partial_error') :
        $r('app.string.tasks_repo_all_failed')) })
    }
    if (this.groups.length) {
      ForEach(this.groups, (group: TaskGroup) => {
        if (this.groupTitle(group)) {
          Text(this.groupTitle(group)).fontSize(14).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_secondary')).padding({ left: 8, top: 4 })
        }
        GroupedCard() {
          ForEach(this.groupRows(group.key), (item: TaskRow, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
            }
            this.taskCard(item)
          }, (item: TaskRow, index: number) =>
            JSON.stringify([item.id, index === 0, item.task.updatedAt, item.task.headSha]))
        }
      }, (group: TaskGroup) =>
        JSON.stringify([group.key, group.label, group.stream === 'review' ? group.rows.length : 0]))
    } else if (!this.stale && !this.loading && this.result.successful && !this.result.failures.length) {
      Notice({ title: localized($r('app.string.tasks_filter_no_results')) })
    }
    if (this.online && !this.stale && !this.loading && this.result.hasMore) {
      Button(localized($r('app.string.tasks_repo_load_more')), { type: ButtonType.Normal })
        .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
        .fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_panel'))
        .focusBox(actionFocus()).onClick(() => this.load('more'))
    }
    if (this.online && !this.loading) {
      ForEach(this.result.failures, (failure: TaskFailure) => {
        Notice({
          title: failure.source.label + (failure.stream === 'list' ? '' : ' · ' + this.streamLabel(failure.stream)),
          detail: this.failureLabel(failure), action: localized($r('app.string.tasks_repo_retry')),
          onAction: () => this.load('retry', failure.key)
        })
      }, (failure: TaskFailure) => failure.key + ':' + failure.status)
    }
  }

  build() {
    Column() {
      Row() {
        PageTitle({ title: '任务', showBack: !this.root, onBack: this.onBack }).layoutWeight(1)
        IconButton({
          glyph: $r('app.media.ui_refresh_cw'), label: '刷新任务',
          available: this.online && !this.refreshing && !this.queryTooLong,
          action: () => this.load('refresh')
        })
      }.width('100%').padding({ right: 4 })
      if (this.wide) {
        this.searchBar()
      }
      this.navigation()
      Stack({ alignContent: Alignment.Bottom }) {
        Scroll() {
          Column({ space: 10 }) {
            if (this.hint) {
              Notice({ title: this.hint })
            }
            if (this.queryTooLong) {
              Notice({ title: localized($r('app.string.tasks_filter_query_too_long')) })
            } else {
              if (!this.online && !this.lastSyncedAt) {
                Notice({ title: '电脑未连接，连接后可查看任务' })
              } else if (this.problem) {
                Notice({ title: this.problem, action: localized($r('app.string.tasks_repo_retry')),
                  onAction: () => this.load('refresh') })
              }
              if ((this.online && !this.problem) || this.lastSyncedAt) {
                this.taskList()
              }
            }
          }
          .width('100%').constraintSize({ maxWidth: 640 })
          .padding({ left: 16, right: 16, top: 4, bottom: this.bottomPadding() })
          .alignItems(HorizontalAlign.Start)
        }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
        .onScrollStart(() => this.scrolled = !this.loading)
        .onReachEnd(() => this.reachEnd())
        if (!this.wide) {
          this.searchBar()
        }
      }.width('100%').layoutWeight(1)
    }
    .width('100%').height('100%')
    .onAreaChange((_old: Area, area: Area) => this.narrow = Number(area.width) < 420)
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet($$this.filterOpen, this.filtersSheet(), {
      height: SheetSize.LARGE, showClose: false, backgroundColor: $r('app.color.orca_sheet_surface')
    })
  }
}

import { common, Want } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { formatRelativeTime } from '../rpc/BotRpc';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, LoadingSkeleton, Notice, PageTitle, actionFocus } from './Chrome';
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
  taskIndicatorState,
  taskStateLabel
} from './models/Batch3Routes';
import { localized, localizedArgs } from './models/Localized';
import {
  TaskFailure, TaskRequest, TaskRow, TaskSnapshot, TaskSource, TaskSources, selectTasks, taskSources, withTaskSlot
} from './models/TaskSources';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { SegmentOption, SegmentedControl } from './primitives/SegmentedControl';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

const TASK_SEGMENTS: SegmentOption[] = [
  { value: 'all', label: '全部' },
  { value: 'pr', label: 'PR' },
  { value: 'issue', label: 'Issue' }
];

@Component
export struct TasksPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('hostChanged') hostId: string = '';
  @Prop @Watch('hostChanged') repo: string = '';
  @Prop root: boolean = false;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private refreshing: boolean = false;
  @State private problem: string = '';
  @State private hint: string = '';
  @State private catalog: TaskSource[] = [];
  @State private selection: string = '';
  @State private selectionReset: boolean = false;
  @State private result: TaskSnapshot = new TaskSnapshot();
  @State private segment: string = 'all';
  @State private expandedId: string = '';
  @State private checks: TaskCheckRow[] = [];
  @State private checksLoading: boolean = false;
  @State private checksProblem: string = '';
  private feed?: TaskSources;
  private client?: RuntimeRpc;
  private checksCache = new Map<string, TaskCheckRow[]>();
  private visible = false;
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

  private invalidate(): void {
    this.revision++;
    this.resetChecks();
    this.checksCache.clear();
    this.loading = false;
    this.refreshing = false;
    this.feed = undefined;
    this.result = new TaskSnapshot();
    this.problem = '';
    this.hint = '';
    this.selectionReset = false;
  }

  private disconnect(): void {
    this.invalidate();
    this.online = false;
    this.epoch = 0;
    this.client = undefined;
    this.catalog = [];
  }

  private hostChanged(): void {
    this.disconnect();
    this.selection = '';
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
    const selection = this.selection;
    return (): boolean => {
      if (!this.visible || !this.online || hostId !== this.hostId || revision !== this.revision ||
        selection !== this.selection || rpc !== this.client || epoch !== this.epoch) {
        return false;
      }
      const host = this.service!.getHostSnapshot(hostId);
      return host?.state === ConnectionState.Connected && host.connectionEpoch === epoch && rpc === this.connectedRpc();
    };
  }

  private async load(request: TaskRequest, retryKey: string = ''): Promise<void> {
    const rpc = this.client;
    const first = request === 'initial' || request === 'refresh';
    if (!this.visible || !this.online || !rpc || (!first && (this.loading || !this.feed))) {
      return;
    }
    if (first) {
      this.invalidate();
    } else {
      this.revision++;
      this.resetChecks();
      this.checksCache.clear();
    }
    let current = this.requestGuard(rpc);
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
        const selected = selectTasks(this.catalog, this.selection);
        this.selection = selected.key;
        this.selectionReset = selected.reset;
        current = this.requestGuard(rpc);
        this.feed = new TaskSources(selected.sources, rpc.tasks);
      }
      await this.feed!.load(request, current, (result: TaskSnapshot) => {
        if (current()) {
          if (this.expandedId) {
            const before = this.result.rows.find(row => row.id === this.expandedId);
            const after = result.rows.find(row => row.id === this.expandedId);
            if (before?.task.headSha !== after?.task.headSha) {
              this.checksCache.delete(this.expandedId);
              this.resetChecks();
            }
          }
          this.result = result;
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

  private chooseRepo(key: string): void {
    if (this.repo.trim() || this.selection === key ||
      (key && !this.catalog.some(source => source.available && source.key === key))) {
      return;
    }
    this.selection = key;
    this.load('initial');
  }

  private repoLabel(): string {
    const source = this.catalog.find(row => row.available && (this.repo.trim() !== '' || row.key === this.selection));
    return source?.label ?? localized(this.repo.trim() ? $r('app.string.tasks_repo_unavailable') :
      $r('app.string.tasks_repo_all'));
  }

  private repoMenu(): MenuElement[] {
    const menu: MenuElement[] = [{
      value: localized($r('app.string.tasks_repo_all')), action: () => this.chooseRepo('')
    }];
    for (const source of this.catalog) {
      menu.push({
        value: source.label + (source.available ? '' : ' · ' + localized($r('app.string.tasks_repo_unavailable'))),
        enabled: source.available,
        action: () => this.chooseRepo(source.key)
      });
    }
    return menu;
  }

  private unavailableCount(): number {
    return this.selection ? 0 : this.catalog.filter(source => !source.available).length;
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
      const cached = this.checksCache.get(row.id);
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
        this.checksCache.set(key, page.checks);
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

  private indicatorOf(row: TaskRow): TaskCheckState {
    return taskIndicatorState(row.task, this.expandedId === row.id ? this.checks : this.checksCache.get(row.id) ?? []);
  }

  private visibleRows(): TaskRow[] {
    const segment = this.segment;
    return this.result.rows.filter(row => segment === 'all' || row.task.type === segment);
  }

  private bottomPadding(): number {
    return this.wide ? 16 : 24 + Math.max(0, this.bottomInset);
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
  indicator(item: TaskRow) {
    if (this.indicatorOf(item) === 'pending') {
      WorkingSpinnerRing({ ringSize: 16, label: item.task.title })
    } else {
      SemanticStatusDot({ status: this.checkSemantic(this.indicatorOf(item)), dotSize: 8, label: item.task.title })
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
          UiIcon({ glyph: $r('app.media.ui_external_link'), iconSize: 15, tint: $r('app.color.orca_muted') })
        }
        .width(32)
        .height(32)
        .padding(0)
        .borderRadius(RADIUS.tile)
        .backgroundColor(Color.Transparent)
        .focusBox(actionFocus())
        .accessibilityText('打开检查详情')
        .onClick(() => this.openExternal(check.url))
      }
    }.width('100%').padding({ top: 4, bottom: 4 })
  }

  @Builder
  expanded(item: TaskItem) {
    Column({ space: 8 }) {
      if (item.type === 'pr') {
        if (this.checksLoading) {
          Row({ space: 8 }) {
            WorkingSpinnerRing({ ringSize: 14, label: '正在读取检查' })
            Text('正在读取检查状态…').fontSize(13).fontColor($r('app.color.orca_muted'))
          }.width('100%')
        } else if (this.checksProblem) {
          Text(this.checksProblem).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
        } else if (this.checks.length) {
          Text('检查摘要 · ' + taskIndicatorLabel(aggregateChecksState(this.checks)))
            .fontSize(12)
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
          ForEach(this.checks, (check: TaskCheckRow) => {
            this.checkRow(check)
          }, (check: TaskCheckRow) => check.name + ':' + check.status + ':' + check.conclusion)
        } else {
          Text('该 PR 暂无检查记录').fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
        }
      }
      if (item.labels.length) {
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
      }
      Row({ space: 8 }) {
        Button('复制链接', { type: ButtonType.Normal })
          .height(38)
          .borderRadius(RADIUS.control)
          .fontSize(13)
          .fontColor($r('app.color.orca_accent'))
          .backgroundColor($r('app.color.orca_raised'))
          .focusBox(actionFocus())
          .onClick(() => this.copyLink(item.url))
        Button('在浏览器打开', { type: ButtonType.Normal })
          .height(38)
          .borderRadius(RADIUS.control)
          .fontSize(13)
          .fontColor($r('app.color.orca_on_primary'))
          .backgroundColor($r('app.color.orca_primary'))
          .focusBox(actionFocus(true))
          .onClick(() => this.openExternal(item.url))
      }.width('100%')
    }
    .width('100%')
    .padding({ left: 38, right: 14, top: 0, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  taskRow(item: TaskItem) {
    Row({ space: 8 }) {
      Text('#' + item.number.toString() + ' · ' + item.title)
        .fontSize(ROW_TITLE_MEDIUM.fontSize)
        .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (item.updatedAt > 0) {
        Text(formatRelativeTime(item.updatedAt))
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
            this.indicator(item)
          }.width(18).height(20).flexShrink(0)
          Column({ space: 3 }) {
            this.taskRow(item.task)
            Text(localizedArgs($r('app.string.tasks_repo_source'), item.source.label))
              .fontSize(META.fontSize)
              .fontColor($r('app.color.orca_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text([item.task.type === 'pr' ? 'PR' : 'Issue', taskStateLabel(item.task.state),
              taskIndicatorLabel(this.indicatorOf(item)), taskAuthorLabel(item.task)].join(' · '))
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
      .constraintSize({ minHeight: 62 })
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent)
      .focusBox(actionFocus())
      .hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(item.source.label + ' · #' + item.task.number.toString() + ' ' + item.task.title)
      .onClick(() => this.toggleItem(item))
      if (this.expandedId === item.id) {
        this.expanded(item.task)
      }
    }
    .width('100%')
  }

  @Builder
  repoPicker() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        UiIcon({ glyph: $r('app.media.ui_sliders_horizontal'), iconSize: 16, tint: $r('app.color.orca_accent') })
        Text(this.repoLabel())
          .layoutWeight(1)
          .fontSize(ROW_SUBTITLE.fontSize)
          .fontColor($r('app.color.orca_ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.repo.trim()) {
          UiIcon({ glyph: $r('app.media.ui_chevron_down'), iconSize: 16, tint: $r('app.color.orca_muted') })
        }
      }.width('100%')
    }
    .width('100%').constraintSize({ minHeight: 44 })
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor($r('app.color.orca_panel'))
    .border({ width: 1, color: $r('app.color.orca_border_subtle') })
    .borderRadius(RADIUS.control)
    .enabled(this.online && !this.repo.trim() && this.catalog.length > 0)
    .accessibilityText(localized($r('app.string.tasks_repo_filter')) + ' · ' + this.repoLabel())
    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
    .bindMenu(this.repoMenu())
  }

  @Builder
  taskList() {
    if (this.selectionReset) {
      Notice({ title: localized($r('app.string.tasks_repo_selection_reset')) })
    }
    if (this.unavailableCount() > 0) {
      Text(localized($r('app.string.tasks_repo_unavailable')) + ' · ' + this.unavailableCount())
        .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    }
    if (this.loading && this.result.total > 0) {
      Text(localizedArgs($r('app.string.tasks_repo_progress'), this.result.completed, this.result.total))
        .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    }
    if (this.loading && !this.result.rows.length) {
      LoadingSkeleton({ label: '正在读取任务', rows: [0, 1, 2] })
    } else if (!this.result.total) {
      Notice({ title: localized($r('app.string.tasks_repo_empty_repos')) })
    } else if (this.result.failures.length) {
      Notice({ title: localized(this.result.successful ? $r('app.string.tasks_repo_partial_error') :
        $r('app.string.tasks_repo_all_failed')) })
    }
    if (this.visibleRows().length) {
      GroupedCard() {
        ForEach(this.visibleRows(), (item: TaskRow, index: number) => {
          if (index > 0) {
            GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
          }
          this.taskCard(item)
        }, (item: TaskRow) => item.id + ':' + item.task.updatedAt)
      }
      Notice({ title: '只读列表 · 点击条目查看检查摘要与只读操作' })
    } else if (!this.loading && this.result.successful && !this.result.failures.length) {
      Notice({ title: localized($r('app.string.tasks_repo_empty_page')) })
    }
    if (!this.loading && this.result.successful && this.result.firstPage) {
      Text($r('app.string.tasks_repo_first_page')).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    }
    if (!this.loading && this.result.hasMore) {
      Button(localized($r('app.string.tasks_repo_load_more')), { type: ButtonType.Normal })
        .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
        .fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_panel'))
        .focusBox(actionFocus()).onClick(() => this.load('more'))
    }
    if (!this.loading) {
      ForEach(this.result.failures, (failure: TaskFailure) => {
        Notice({
          title: failure.source.label, detail: this.failureLabel(failure),
          action: localized($r('app.string.tasks_repo_retry')),
          onAction: () => this.load('retry', failure.source.key)
        })
      }, (failure: TaskFailure) => failure.source.key + ':' + failure.status)
    }
  }

  build() {
    Column() {
      Row() {
        PageTitle({ title: '任务', showBack: !this.root, onBack: this.onBack }).layoutWeight(1)
        IconButton({
          glyph: $r('app.media.ui_refresh_cw'),
          label: '刷新任务',
          available: this.online && !this.refreshing,
          action: () => {
            this.load('refresh');
          }
        })
      }.width('100%').padding({ right: 4 })
      Column({ space: 8 }) {
        this.repoPicker()
        SegmentedControl({
          options: TASK_SEGMENTS,
          selected: this.segment,
          compact: true,
          showBorder: true,
          onChange: (value: string) => {
            this.segment = value;
          }
        })
      }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 16, right: 16, top: 2, bottom: 6 })
        .alignItems(HorizontalAlign.Start)
      Scroll() {
        Column({ space: 10 }) {
          if (this.hint) {
            Notice({ title: this.hint })
          }
          if (!this.online) {
            Notice({ title: '电脑未连接，连接后可查看任务' })
          } else if (this.problem) {
            Notice({ title: this.problem, action: localized($r('app.string.tasks_repo_retry')),
              onAction: () => this.load('refresh') })
          } else {
            this.taskList()
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .padding({ left: 16, right: 16, top: 4, bottom: this.bottomPadding() })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
  }
}

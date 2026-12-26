import { common, Want } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { formatRelativeTime } from '../rpc/BotRpc';
import { Repo, RepoList } from '../rpc/RuntimeRpc';
import { TasksRpc } from '../rpc/TasksRpc';
import { ConnectionState } from '../session/HostSession';
import { DisclosureArrow, LoadingSkeleton, Notice, PageTitle, actionFocus } from './Chrome';
import { IconButton, UiIcon } from './IconControls';
import {
  TaskCheckRow,
  TaskCheckState,
  TaskItem,
  aggregateChecksState,
  checkRunState,
  errorMessageOf,
  filterTasks,
  safeHttpUrl,
  taskAuthorLabel,
  taskIndicatorLabel,
  taskIndicatorState,
  taskStateLabel
} from './models/Batch3Routes';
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
  @Prop repo: string = '';
  @Prop root: boolean = false;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private loading: boolean = false;
  @State private refreshing: boolean = false;
  @State private problem: string = '';
  @State private notice: string = '';
  @State private hint: string = '';
  @State private items: TaskItem[] = [];
  @State private segment: string = 'all';
  @State private repoPath: string = '';
  @State private repoLabel: string = '';
  @State private expandedId: string = '';
  @State private checks: TaskCheckRow[] = [];
  @State private checksLoading: boolean = false;
  @State private checksProblem: string = '';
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
    this.revision++;
    this.checkRevision++;
    this.stopWatching?.();
  }

  private hostChanged(): void {
    this.revision++;
    this.checkRevision++;
    this.epoch = 0;
    this.loading = false;
    this.refreshing = false;
    this.items = [];
    this.repoPath = '';
    this.repoLabel = '';
    this.expandedId = '';
    this.checks = [];
    this.problem = '';
    this.notice = '';
    this.hint = '';
    this.syncHost();
  }

  private syncHost(): void {
    if (!this.visible) {
      return;
    }
    const host = this.service!.getHostSnapshot(this.hostId);
    this.online = host?.state === ConnectionState.Connected;
    if (!this.online) {
      this.epoch = 0;
      this.revision++;
      this.loading = false;
    } else if (host && host.connectionEpoch !== this.epoch) {
      this.epoch = host.connectionEpoch;
      this.load(false);
    }
  }

  private rpc(): TasksRpc {
    return this.service!.rpcFor(this.hostId).tasks;
  }

  private async resolveRepo(): Promise<string> {
    const fixed = this.repo.trim();
    if (fixed) {
      this.repoLabel = fixed;
      return fixed;
    }
    try {
      const catalog: RepoList = await this.service!.rpcFor(this.hostId).listRepos();
      const visibleRepos: Repo[] = (catalog.repos ?? []).filter((repo: Repo) =>
        !repo.hiddenAt && !!repo.path && !!repo.displayName);
      if (visibleRepos.length) {
        this.repoLabel = visibleRepos[0].displayName;
        return visibleRepos[0].path;
      }
    } catch (error) {
      this.hint = errorMessageOf(error as Error, '暂时无法读取仓库列表');
    }
    return '';
  }

  private async load(refresh: boolean): Promise<void> {
    if (!this.online || this.loading) {
      return;
    }
    const revision = ++this.revision;
    const current = (): boolean => this.visible && this.online && revision === this.revision;
    this.loading = true;
    this.hint = '';
    if (refresh) {
      this.refreshing = true;
    }
    this.problem = '';
    this.notice = '';
    try {
      if (!this.repoPath || refresh) {
        const path = await this.resolveRepo();
        if (!current()) {
          return;
        }
        if (!path) {
          this.items = [];
          this.notice = '暂无可用的 GitHub 仓库';
          return;
        }
        this.repoPath = path;
      }
      const page = await this.rpc().listWorkItems(this.repoPath, 30, '', 1, refresh);
      if (!current()) {
        return;
      }
      if (page.status === 'ok') {
        this.items = page.items;
        if (page.message) {
          this.hint = '部分任务读取失败：' + page.message;
        }
      } else {
        this.items = [];
        if (page.status === 'error') {
          this.problem = page.message || '暂时无法读取任务列表';
        } else {
          this.notice = page.message || '当前主机版本不支持任务列表';
        }
      }
    } catch (error) {
      if (current()) {
        this.problem = errorMessageOf(error as Error, '暂时无法读取任务列表');
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
      if (current() && refresh) {
        this.refreshing = false;
      }
    }
  }

  private toggleItem(item: TaskItem): void {
    if (this.expandedId === item.id) {
      this.expandedId = '';
      this.checks = [];
      this.checksProblem = '';
      this.checksLoading = false;
      return;
    }
    this.expandedId = item.id;
    this.checks = [];
    this.checksProblem = '';
    this.checksLoading = false;
    if (item.type === 'pr') {
      this.loadChecks(item);
    }
  }

  private async loadChecks(item: TaskItem): Promise<void> {
    const revision = ++this.checkRevision;
    const current = (): boolean => this.visible && this.expandedId === item.id && revision === this.checkRevision;
    this.checksLoading = true;
    this.checksProblem = '';
    try {
      const page = await this.rpc().prChecks(this.repoPath, item, false);
      if (!current()) {
        return;
      }
      if (page.status === 'ok') {
        this.checks = page.checks;
      } else {
        this.checks = [];
        if (page.status === 'error') {
          this.checksProblem = page.message || '暂时无法读取检查状态';
        } else {
          this.checksProblem = page.message || '当前版本暂不显示检查状态';
        }
      }
    } catch (error) {
      if (current()) {
        this.checksProblem = errorMessageOf(error as Error, '暂时无法读取检查状态');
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

  private checksFor(item: TaskItem): TaskCheckRow[] {
    return this.expandedId === item.id ? this.checks : [];
  }

  private indicatorOf(item: TaskItem): TaskCheckState {
    return taskIndicatorState(item, this.checksFor(item));
  }

  private visibleRows(): TaskItem[] {
    return filterTasks(this.items, this.segment, '');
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
  indicator(item: TaskItem) {
    if (this.indicatorOf(item) === 'pending') {
      WorkingSpinnerRing({ ringSize: 16, label: item.title })
    } else {
      SemanticStatusDot({ status: this.checkSemantic(this.indicatorOf(item)), dotSize: 8, label: item.title })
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
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            this.indicator(item)
          }.width(18).height(20).flexShrink(0)
          Column({ space: 3 }) {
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
            Text([item.type === 'pr' ? 'PR' : 'Issue', taskStateLabel(item.state),
              taskIndicatorLabel(this.indicatorOf(item)), taskAuthorLabel(item)].join(' · '))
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
      .accessibilityText('#' + item.number.toString() + ' ' + item.title)
      .onClick(() => this.toggleItem(item))
      if (this.expandedId === item.id) {
        this.expanded(item)
      }
    }
    .width('100%')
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
            this.load(true);
          }
        })
      }.width('100%').padding({ right: 4 })
      Column({ space: 8 }) {
        if (this.repoLabel) {
          Text('仓库 · ' + this.repoLabel)
            .fontSize(13)
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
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
          if (this.problem) {
            Notice({ title: this.problem, action: '重试', onAction: () => this.load(true) })
          } else if (!this.online) {
            Notice({ title: '电脑未连接，连接后可查看任务' })
          } else if (this.notice) {
            Notice({ title: this.notice })
          }
          if (this.hint) {
            Notice({ title: this.hint })
          }
          if (this.loading && !this.items.length) {
            LoadingSkeleton({ label: '正在读取任务', rows: [0, 1, 2] })
          } else if (this.online && !this.problem && !this.notice) {
            if (this.visibleRows().length) {
              GroupedCard() {
                ForEach(this.visibleRows(), (item: TaskItem, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                  }
                  this.taskRow(item)
                }, (item: TaskItem) => item.id)
              }
              Notice({ title: '只读列表 · 点击条目查看检查摘要与只读操作' })
            } else if (!this.loading) {
              Notice({ title: this.segment === 'all' ? '暂无任务' : '当前筛选下暂无任务' })
            }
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

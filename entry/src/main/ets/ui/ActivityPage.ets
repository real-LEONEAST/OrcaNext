import { AgentActivityRow, agentMonitoring, agentNeedsYou, agentRunning, agentWorking } from '../rpc/AgentActivity';
import { formatRelativeTime } from '../rpc/BotRpc';
import { LoadingSkeleton, PageTitle, actionFocus } from './Chrome';
import { worktreeTitle } from './models/RecentWorktrees';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { UiIcon } from './IconControls';
import {
  agentSemanticStatus,
  shouldShowActivityEmpty,
  withGestureBottom
} from './models/Batch1Polish';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { MonitoringWaveIcon, SemanticStatusDot, UnreadBellIcon, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import {
  resolveSurfaceMaterialForPreference,
  surfaceBlurOptions,
  surfaceBlurStyle,
  surfaceBorder,
  surfaceShadow
} from './theme/SurfaceMaterial';
import { RADIUS } from './theme/Theme';
import { META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

export type ActivityBatch = 'mark-read' | 'clear-read' | 'clear-done';

export function eligibleActivity(row: AgentActivityRow, action: ActivityBatch): boolean {
  if (!row.hostId || !row.paneKey || !row.worktreeId || !Number.isFinite(row.time) || row.time <= 0 ||
    agentNeedsYou(row.status) || (!agentRunning(row.status) && row.status !== 'done')) return false;
  if (action === 'clear-done') return row.status === 'done';
  return action === 'clear-read' ? !row.unread : row.unread && row.paneUnread !== false;
}

@Component
export struct ActivityPage {
  @Prop rows: AgentActivityRow[] = [];
  @Prop busy: boolean = false;
  @Prop paused: boolean = false;
  onBatch: (action: ActivityBatch, rows: AgentActivityRow[]) => void = () => {};
  @Prop errors: number = 0;
  @Prop truncated: boolean = false;
  @Prop root: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @Prop settled: boolean = true;
  onOpen: (row: AgentActivityRow) => void = () => {};
  onRead: (row: AgentActivityRow) => void = () => {};
  onBack: () => void = () => {};
  @State private unreadOnly: boolean = false;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;

  private visibleRows(): AgentActivityRow[] {
    return this.unreadOnly ? this.rows.filter(row => row.unread) : this.rows;
  }

  private batchMenu(): MenuElement[] {
    return [
      { value: localized($r('app.string.activity_mark_all')),
        enabled: this.visibleRows().some(row => eligibleActivity(row, 'mark-read')),
        action: () => this.onBatch('mark-read', this.visibleRows()) },
      { value: localized($r('app.string.activity_clear_read')),
        enabled: this.visibleRows().some(row => eligibleActivity(row, 'clear-read')),
        action: () => this.onBatch('clear-read', this.visibleRows()) }
    ];
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        Row() {
          PageTitle({ title: localized($r('app.string.nav_activity_feed')), showBack: !this.root,
            onBack: this.onBack }).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 20, tint: $r('app.color.orca_ink') })
          }.width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .accessibilityText($r('app.string.detail_more_actions')).enabled(!this.busy)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).bindMenu(this.batchMenu())
        }.width('100%').padding({ right: 8 })
        Scroll() {
          Column({ space: 10 }) {
            if (this.visibleRows().length) {
              GroupedCard() {
                ForEach(this.visibleRows(), (row: AgentActivityRow, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                  }
                  Row() {
                    Column() {
                      ActivityRowItem({ row, paused: this.paused, onOpen: this.onOpen })
                    }.layoutWeight(1)
                    if (eligibleActivity(row, 'mark-read')) {
                      Button({ type: ButtonType.Normal }) {
                        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([$r('app.color.orca_accent')])
                      }.width(44).height(44).borderRadius(RADIUS.control)
                        .backgroundColor(Color.Transparent).focusBox(actionFocus())
                        .accessibilityText(localized($r('app.string.read_state_mark_read')) + ' · ' + row.title)
                        .enabled(!this.busy).onClick(() => this.onRead(row))
                    }
                  }.width('100%')
                }, (row: AgentActivityRow) => row.key)
              }
            } else if (!shouldShowActivityEmpty(this.settled, this.visibleRows().length)) {
              LoadingSkeleton({ label: localized($r('app.string.loading')), rows: [0, 1] })
            } else {
              Text(this.unreadOnly ? $r('app.string.activity_no_unread') : (this.errors ? $r('app.string.activity_error') :
                this.truncated ? $r('app.string.activity_truncated') : $r('app.string.activity_empty')))
                .fontSize(13).fontColor($r('app.color.orca_muted')).padding({ left: 4, top: 12 })
            }
          }.width('100%').constraintSize({ maxWidth: 640 })
            .padding({ left: 12, right: 12,
              bottom: withGestureBottom(88 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }.width('100%').height('100%')
      Button({ type: ButtonType.Capsule }) {
        Text(t(this.unreadOnly ? 'ws_all' : 'read_state_unread', this.unreadOnly ? '全部' : '未读'))
          .fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor(this.unreadOnly ? $r('app.color.orca_on_create_action') : $r('app.color.orca_ink'))
      }.height(38).padding({ left: 16, right: 16 })
        .backgroundColor(this.unreadOnly ? $r('app.color.orca_create_action') :
          resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
        .backgroundBlurStyle(this.unreadOnly ? BlurStyle.NONE : surfaceBlurStyle('capsule'), surfaceBlurOptions())
        .border(this.unreadOnly ? { width: 0 } : surfaceBorder('capsule', this.theme === 'dark'))
        .borderRadius(19).clip(true)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .responseRegion({ x: 0, y: -3, width: '100%', height: 44 })
        .margin({ right: 18,
          bottom: withGestureBottom(18 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
        .focusBox(actionFocus(this.unreadOnly)).hoverEffect(HoverEffect.Highlight)
        .stateStyles({
          pressed: {
            .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
            .opacity(PRESS_OPACITY)
          },
          normal: { .scale({ x: 1, y: 1 }).opacity(1) }
        })
        .accessibilityText(localized(this.unreadOnly ? $r('app.string.ws_all') : $r('app.string.read_state_unread_only')))
        .onClick(() => this.unreadOnly = !this.unreadOnly)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}

@Component
struct ActivityRowItem {
  @Require @Prop row: AgentActivityRow;
  @Prop paused: boolean = false;
  onOpen: (row: AgentActivityRow) => void = () => {};

  @Builder
  activityRow(row: AgentActivityRow) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (agentWorking(row.status)) {
            WorkingSpinnerRing({ ringSize: 16, paused: this.paused, label: row.title })
          } else if (agentMonitoring(row.status)) {
            MonitoringWaveIcon({ iconSize: 15, label: row.title })
          } else {
            SemanticStatusDot({ status: agentSemanticStatus(row.status), dotSize: 8, label: row.title })
          }
        }.width(18).height(20).flexShrink(0)
        Column({ space: 3 }) {
          Row({ space: 8 }) {
            Text(row.title).fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(row.unread ? FontWeight.Bold : FontWeight.Regular)
              .fontColor($r('app.color.orca_ink')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (row.unread) {
              UnreadBellIcon({ iconSize: 12 })
            }
            if (row.time > 0) {
              Text(formatRelativeTime(row.time)).fontSize(META.fontSize)
                .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
                .flexShrink(0)
            }
          }.width('100%').alignItems(VerticalAlign.Center)
          Text([agentNeedsYou(row.status) ? localized($r('app.string.activity_attention')) :
            !row.paneKey || row.status === 'unverifiable' ?
            localized($r('app.string.cache_sync_read_only')) : row.status, row.hostName,
            worktreeTitle(row.tree)].filter(part => part).join(' · '))
            .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
            .fontColor(row.unread ? $r('app.color.orca_secondary') : $r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 64 }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(row.title + (row.unread ? ' · ' + localized($r('app.string.read_state_unread')) : ''))
      .enabled(row.status !== 'unverifiable' && !!row.paneKey)
      .onClick(() => this.onOpen(row))
  }

  build() {
    this.activityRow(this.row)
  }
}

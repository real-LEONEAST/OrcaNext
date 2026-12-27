import { AgentActivityRow, agentNeedsYou, agentRunning } from '../rpc/AgentActivity';
import { formatRelativeTime } from '../rpc/BotRpc';
import { PageTitle, actionFocus } from './Chrome';
import { worktreeTitle } from './models/RecentWorktrees';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { agentSemanticStatus } from './models/Batch1Polish';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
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

@Component
export struct ActivityPage {
  @Prop rows: AgentActivityRow[] = [];
  @Prop errors: number = 0;
  @Prop truncated: boolean = false;
  @Prop root: boolean = false;
  @Prop bottomInset: number = 0;
  onOpen: (row: AgentActivityRow) => void = () => {};
  onRead: (row: AgentActivityRow) => void = () => {};
  onBack: () => void = () => {};
  @State private unreadOnly: boolean = false;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;

  private visibleRows(): AgentActivityRow[] {
    return this.unreadOnly ? this.rows.filter(row => row.unread) : this.rows;
  }

  @Builder
  activityRow(row: AgentActivityRow) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (agentRunning(row.status)) {
            WorkingSpinnerRing({ ringSize: 16, label: row.title })
          } else {
            SemanticStatusDot({ status: agentSemanticStatus(row.status), dotSize: 8, label: row.title })
          }
        }.width(18).height(20).flexShrink(0)
        Column({ space: 3 }) {
          Row({ space: 8 }) {
            Text(row.title).fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(row.unread ? FontWeight.Medium : FontWeight.Regular)
              .fontColor($r('app.color.orca_ink')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (row.time > 0) {
              Text(formatRelativeTime(row.time)).fontSize(META.fontSize)
                .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
                .flexShrink(0)
            }
          }.width('100%')
          Text([agentNeedsYou(row.status) ? '需要你处理' : row.status, row.hostName,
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
      .onClick(() => this.onOpen(row))
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        PageTitle({ title: '活动', showBack: !this.root, onBack: this.onBack })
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
                      this.activityRow(row)
                    }.layoutWeight(1)
                    if (row.unread && row.time > 0) {
                      Button({ type: ButtonType.Normal }) {
                        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([$r('app.color.orca_accent')])
                      }.width(44).height(44).borderRadius(RADIUS.control)
                        .backgroundColor(Color.Transparent).focusBox(actionFocus())
                        .accessibilityText(localized($r('app.string.read_state_mark_read')) + ' · ' + row.title)
                        .onClick(() => this.onRead(row))
                    }
                  }.width('100%')
                }, (row: AgentActivityRow) => row.key + '/' + row.time.toString() + '/' + row.unread.toString())
              }
            } else {
              Text(this.unreadOnly ? '没有未读活动' : (this.errors ? '活动暂时不可用' :
                this.truncated ? '活动列表已截断' : '暂无活动'))
                .fontSize(13).fontColor($r('app.color.orca_muted')).padding({ left: 4, top: 12 })
            }
          }.width('100%').constraintSize({ maxWidth: 640 })
            .padding({ left: 12, right: 12, bottom: 88 + this.bottomInset })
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
        .margin({ right: 18, bottom: 18 + this.bottomInset })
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

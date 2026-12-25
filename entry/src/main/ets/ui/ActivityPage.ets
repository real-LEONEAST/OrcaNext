import { AgentActivityRow, agentNeedsYou, agentRunning } from '../rpc/AgentActivity';
import { formatRelativeTime } from '../rpc/BotRpc';
import { PageTitle, actionFocus } from './Chrome';
import { worktreeTitle } from './models/RecentWorktrees';
import { agentSemanticStatus } from './models/Batch1Polish';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { SemanticStatusDot, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { surfaceFallbackColor, surfaceShadow, surfaceBorder } from './theme/SurfaceMaterial';
import { META, ROW_SUBTITLE, ROW_TITLE_MEDIUM, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

@Component
export struct ActivityPage {
  @Prop rows: AgentActivityRow[] = [];
  @Prop errors: number = 0;
  @Prop truncated: boolean = false;
  onOpen: (row: AgentActivityRow) => void = () => {};
  onRead: (row: AgentActivityRow) => void = () => {};
  onBack: () => void = () => {};
  @State private unreadOnly: boolean = false;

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
            .opacity(row.unread ? 1 : 0.72).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 64 }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(0.72) }, normal: { .opacity(1) } })
      .accessibilityText(row.title + (row.unread ? ' · 未读' : ' · 已读'))
      .onClick(() => {
        if (row.unread && row.time > 0) {
          this.onRead(row);
        }
        this.onOpen(row);
      })
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        PageTitle({ title: '活动', onBack: this.onBack })
        Scroll() {
          Column({ space: 10 }) {
            if (this.visibleRows().length) {
              GroupedCard() {
                ForEach(this.visibleRows(), (row: AgentActivityRow, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                  }
                  this.activityRow(row)
                }, (row: AgentActivityRow) => row.key + '/' + row.time.toString() + '/' + row.unread.toString())
              }
            } else {
              Text(this.unreadOnly ? '没有未读活动' : (this.errors ? '活动暂时不可用' :
                this.truncated ? '活动列表已截断' : '暂无活动'))
                .fontSize(13).fontColor($r('app.color.orca_muted')).padding({ left: 4, top: 12 })
            }
          }.width('100%').constraintSize({ maxWidth: 640 })
            .padding({ left: 12, right: 12, bottom: 88 })
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }.width('100%').height('100%')
      Button({ type: ButtonType.Normal }) {
        Text(this.unreadOnly ? '全部' : '未读').fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
      }.height(38).padding({ left: 16, right: 16 }).borderRadius(19)
        .backgroundColor(surfaceFallbackColor('capsule')).border(surfaceBorder('capsule', false))
        .shadow(surfaceShadow('capsule', false)).margin({ right: 18, bottom: 18 })
        .focusBox(actionFocus()).accessibilityText(this.unreadOnly ? '显示全部活动' : '只显示未读活动')
        .onClick(() => this.unreadOnly = !this.unreadOnly)
    }.width('100%').height('100%')
  }
}

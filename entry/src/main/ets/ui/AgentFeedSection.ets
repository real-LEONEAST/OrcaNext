import { agentMonitoring, agentNeedsYou, agentRunning, agentWorking, AgentActivityRow, AgentNotice } from '../rpc/AgentActivity';
import { formatRelativeTime } from '../rpc/BotRpc';
import { ActionIcon, actionFocus } from './Chrome';
import { agentSemanticStatus } from './models/Batch1Polish';
import { localized, localizedArgs } from './models/Localized';
import { worktreeTitle } from './models/RecentWorktrees';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { HarnessIcon } from './primitives/HarnessIcon';
import { MonitoringWaveIcon, SemanticStatusDot, UnreadBellIcon, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  META,
  ROW_SUBTITLE,
  ROW_TITLE_MEDIUM,
  SECTION_HEADER,
  TABULAR_NUMS_FEATURE,
  lineHeightFp
} from './theme/Typography';

@Component
export struct ActiveConversationRow {
  @Require @Prop row: AgentActivityRow;
  @Prop paused: boolean = false;
  onOpen: (row: AgentActivityRow) => void = () => {};

  private statusLabel(): string {
    switch (this.row.status) {
      case 'blocked': return localized($r('app.string.agent_status_blocked'));
      case 'waiting': return localized($r('app.string.agent_status_waiting'));
      case 'permission': return localized($r('app.string.agent_status_permission'));
      case 'working': return localized($r('app.string.agent_status_working'));
      case 'monitoring': return localized($r('app.string.agent_status_monitoring'));
      case 'done': return localized($r('app.string.agent_section_done'));
      default: return localized($r('app.string.agent_status_unknown'));
    }
  }

  private previewLine(): string {
    const label = this.statusLabel();
    const branch = this.row.tree.branch?.replace(/^refs\/heads\//, '') ?? '';
    const treeName = worktreeTitle(this.row.tree);
    if (branch && branch !== treeName) {
      return `${label} · ${branch}`;
    }
    if (this.row.hostName) {
      return `${label} · ${this.row.hostName}`;
    }
    return label;
  }

  private timeText(): string {
    return formatRelativeTime(this.row.time);
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (agentWorking(this.row.status)) {
            WorkingSpinnerRing({ dots: true, ringSize: 16, paused: this.paused, label: this.statusLabel() })
          } else if (agentMonitoring(this.row.status)) {
            MonitoringWaveIcon({ iconSize: 15, label: this.statusLabel() })
          } else {
            SemanticStatusDot({ status: agentSemanticStatus(this.row.status), dotSize: 8, label: this.statusLabel() })
          }
        }.width(18).height(21).flexShrink(0)

        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text(this.row.title)
              .fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(this.row.unread ? FontWeight.Bold : FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.timeText()) {
              Text(this.timeText())
                .fontSize(META.fontSize)
                .lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .flexShrink(0)
            }
          }.width('100%').alignItems(VerticalAlign.Center)

          Text(this.previewLine())
            .fontSize(ROW_SUBTITLE.fontSize)
            .lineHeight(lineHeightFp(ROW_SUBTITLE))
            .fontColor(agentNeedsYou(this.row.status) ? $r('app.color.orca_status_question') : $r('app.color.orca_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Row({ space: 6 }) {
            HarnessIcon({ harness: this.row.agentType ?? '', model: this.row.model ?? '', iconSize: 15 })
            Text(worktreeTitle(this.row.tree))
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.row.unread) {
              UnreadBellIcon({ iconSize: 12 })
            }
          }.width('100%').alignItems(VerticalAlign.Center)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .constraintSize({ minHeight: 74 })
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(RADIUS.control)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.row.title + ' · ' + this.statusLabel() + ' · ' + this.row.hostName + ' · ' +
      worktreeTitle(this.row.tree) + (this.row.unread ? ' · ' + localized($r('app.string.unread')) : ''))
    .onClick(() => this.onOpen(this.row))
    .focusBox(actionFocus())
    .hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }
}

@Component
export struct AgentFeedSection {
  @Prop rows: AgentActivityRow[] = [];
  @Prop errors: number = 0;
  @Prop truncated: boolean = false;
  @Prop paused: boolean = false;
  onOpen: (row: AgentActivityRow) => void = () => {};
  onRead: (row: AgentActivityRow) => void = () => {};

  @Builder
  rowItem(row: AgentActivityRow) {
    Row({ space: 4 }) {
      Column() {
        ActiveConversationRow({ row: this.rows.find(item => item.key === row.key) ?? row,
          paused: this.paused, onOpen: this.onOpen })
      }.layoutWeight(1)
      if (row.unread && row.time > 0) {
        ActionIcon({ glyph: $r('sys.symbol.checkmark'), label: localizedArgs($r('app.string.agent_mark_read'), row.title),
          action: () => this.onRead(row) })
      }
    }.width('100%').padding({ right: row.unread && row.time > 0 ? 4 : 0 })
  }

  @Builder
  section(title: string, rows: AgentActivityRow[]) {
    if (rows.length) {
      Row({ space: 6 }) {
        Text(title)
          .fontSize(SECTION_HEADER.fontSize)
          .lineHeight(lineHeightFp(SECTION_HEADER))
          .fontWeight(SECTION_HEADER.fontWeight)
          .fontColor($r('app.color.orca_secondary'))
        Text(rows.length.toString())
          .fontSize(META.fontSize)
          .lineHeight(lineHeightFp(META))
          .fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor($r('app.color.orca_muted'))
      }.padding({ left: 4, top: 14, bottom: 6 })
      GroupedCard() {
        ForEach(rows.map(row => row.key), (key: string, index: number) => {
          if (index > 0) {
            GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
          }
          this.rowItem(rows.find(row => row.key === key)!)
        }, (key: string) => key)
      }
    }
  }

  build() {
    Column() {
      this.section(localized($r('app.string.agent_section_pending_approval')), this.rows.filter(row => row.status === 'blocked'))
      this.section(localized($r('app.string.agent_section_pending_answer')), this.rows.filter(row => row.status === 'waiting'))
      this.section(localized($r('app.string.agent_section_pending_action')), this.rows.filter(row => row.status === 'permission'))
      this.section(localized($r('app.string.agent_section_running')), this.rows.filter(row => agentRunning(row.status)))
      this.section(localized($r('app.string.agent_section_done')), this.rows.filter(row => row.status === 'done'))
      this.section(localized($r('app.string.agent_section_unverified')), this.rows.filter(row => row.status === 'unverifiable'))
      if (!this.rows.length || this.errors || this.truncated) {
        Text(this.errors ? localized($r('app.string.agent_partial_unavailable')) :
          this.truncated ? localized($r('app.string.agent_partial_truncated')) :
            localized($r('app.string.agent_empty')))
          .fontSize(13).fontColor($r('app.color.orca_muted')).padding({ left: 4, top: 8, bottom: 6 })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct AgentNoticeBanner {
  @Require @Prop notice?: AgentNotice = undefined;
  onOpen: (notice: AgentNotice) => void = () => {};
  onDismiss: (notice: AgentNotice) => void = () => {};
  private dismissTimer: number = -1;

  aboutToAppear(): void {
    const notice = this.notice!;
    this.dismissTimer = setTimeout(() => this.onDismiss(notice), 5000);
  }

  aboutToDisappear(): void {
    clearTimeout(this.dismissTimer);
  }

  build() {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 4 }) {
          Text(this.notice!.hostName + ' · ' + this.notice!.title)
            .fontSize(ROW_TITLE_MEDIUM.fontSize)
            .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.notice!.body) {
            Text(this.notice!.body)
              .fontSize(ROW_SUBTITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_secondary'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).constraintSize({ minHeight: 48 }).padding({ left: 12, right: 4, top: 6, bottom: 6 })
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.onOpen(this.notice!))
      ActionIcon({ glyph: $r('sys.symbol.xmark'), label: localized($r('app.string.agent_dismiss')), action: () => this.onDismiss(this.notice!) })
        .borderRadius(RADIUS.floating).clip(true)
    }.width('100%').constraintSize({ maxWidth: 460 }).padding(4)
    .backgroundColor($r('app.color.orca_panel')).border({ width: 0.5, color: $r('app.color.orca_floating_border') })
    .borderRadius(RADIUS.surface)
    .shadow(ShadowStyle.OUTER_DEFAULT_SM)
  }
}

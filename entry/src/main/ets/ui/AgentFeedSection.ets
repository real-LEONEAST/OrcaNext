import { agentRunning, AgentActivityRow, AgentNotice } from '../rpc/AgentActivity';
import { ActionIcon, actionFocus } from './Chrome';
import { localized, localizedArgs } from './models/Localized';
import { worktreeTitle } from './models/RecentWorktrees';

@Component
export struct ActiveConversationRow {
  @Require @Prop row: AgentActivityRow;
  onOpen: (row: AgentActivityRow) => void = () => {};

  private statusLabel(): string {
    switch (this.row.status) {
      case 'blocked': return localized($r('app.string.agent_status_blocked'));
      case 'waiting': return localized($r('app.string.agent_status_waiting'));
      case 'permission': return localized($r('app.string.agent_status_permission'));
      case 'working': return localized($r('app.string.agent_status_working'));
      case 'monitoring': return localized($r('app.string.agent_status_monitoring'));
      default: return localized($r('app.string.agent_status_unknown'));
    }
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Stack() {
          if (agentRunning(this.row.status)) {
            LoadingProgress().width(16).height(16).color($r('app.color.orca_accent'))
          } else {
            Blank().width(7).height(7).borderRadius(4).backgroundColor($r('app.color.orca_danger'))
          }
        }.width(16).height(16).accessibilityLevel('no-hide-descendants')
        Column({ space: 3 }) {
          Text(this.row.title).fontSize(14).fontWeight(this.row.unread ? FontWeight.Medium : FontWeight.Regular)
            .fontColor($r('app.color.orca_ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text() {
            Span(this.statusLabel()).fontColor(agentRunning(this.row.status) ?
              $r('app.color.orca_muted') : $r('app.color.orca_danger'))
            Span(' · ' + this.row.hostName + ' · ' + worktreeTitle(this.row.tree))
              .fontColor($r('app.color.orca_muted'))
          }.fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor(Color.Transparent)
    .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
    .accessibilityText(this.row.title + ' · ' + this.statusLabel() + ' · ' + this.row.hostName + ' · ' +
      worktreeTitle(this.row.tree) + (this.row.unread ? ' · ' + localized($r('app.string.unread')) : ''))
    .onClick(() => this.onOpen(this.row)).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
  }
}

@Component
export struct AgentFeedSection {
  @Prop rows: AgentActivityRow[] = [];
  @Prop errors: number = 0;
  @Prop truncated: boolean = false;
  onOpen: (row: AgentActivityRow) => void = () => {};
  onRead: (row: AgentActivityRow) => void = () => {};

  @Builder
  section(title: string, rows: AgentActivityRow[], dot: ResourceColor) {
    if (rows.length) {
      Row({ space: 6 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text(rows.length.toString()).fontSize(12).fontColor($r('app.color.orca_muted'))
      }.padding({ left: 4, top: 12, bottom: 6 })
      Column() {
        ForEach(rows, (row: AgentActivityRow, index: number) => {
          if (index > 0) {
            Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 29, right: 12 })
          }
          Row({ space: 4 }) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 10 }) {
                Blank().width(7).height(7).borderRadius(4).backgroundColor(dot).margin({ top: 7 })
                Column({ space: 3 }) {
                  Text(row.title).fontSize(14).fontWeight(row.unread ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor($r('app.color.orca_ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(row.hostName + ' · ' + worktreeTitle(row.tree)).fontSize(12).fontColor($r('app.color.orca_muted'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              }.width('100%').alignItems(VerticalAlign.Top)
            }.layoutWeight(1).constraintSize({ minHeight: 50 }).padding({ left: 12, right: 8, top: 6, bottom: 6 })
              .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .accessibilityText(row.title + ' · ' + row.hostName + ' · ' + worktreeTitle(row.tree) +
                (row.unread ? ' · ' + localized($r('app.string.unread')) : ''))
              .onClick(() => this.onOpen(row))
            if (row.unread && row.time > 0) {
              ActionIcon({ glyph: $r('sys.symbol.checkmark'), label: localizedArgs($r('app.string.agent_mark_read'), row.title),
                action: () => this.onRead(row) })
            }
          }.width('100%').padding({ right: 4 })
        }, (row: AgentActivityRow) => JSON.stringify([row.key, row.title, row.hostName, row.tree.displayName,
          row.time, row.unread]))
      }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
    }
  }

  build() {
    Column() {
      this.section(localized($r('app.string.agent_section_pending_approval')), this.rows.filter(row => row.status === 'blocked'), $r('app.color.orca_danger'))
      this.section(localized($r('app.string.agent_section_pending_answer')), this.rows.filter(row => row.status === 'waiting'), $r('app.color.orca_danger'))
      this.section(localized($r('app.string.agent_section_pending_action')), this.rows.filter(row => row.status === 'permission'), $r('app.color.orca_warning'))
      this.section(localized($r('app.string.agent_section_running')), this.rows.filter(row => agentRunning(row.status)), $r('app.color.orca_warning'))
      this.section(localized($r('app.string.agent_section_done')), this.rows.filter(row => row.status === 'done'), $r('app.color.orca_online'))
      this.section(localized($r('app.string.agent_section_unverified')), this.rows.filter(row => row.status === 'unverifiable'), $r('app.color.orca_muted'))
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

  build() {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 4 }) {
          Text(this.notice!.hostName + ' · ' + this.notice!.title).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.notice!.body) {
            Text(this.notice!.body).fontSize(13).fontColor($r('app.color.orca_muted'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).constraintSize({ minHeight: 48 }).padding({ left: 10, right: 4, top: 5, bottom: 5 })
        .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .onClick(() => this.onOpen(this.notice!))
      ActionIcon({ glyph: $r('sys.symbol.xmark'), label: localized($r('app.string.agent_dismiss')), action: () => this.onDismiss(this.notice!) })
    }.width('100%').constraintSize({ maxWidth: 460 }).padding(4).borderRadius(12)
    .backgroundColor($r('app.color.orca_panel')).border({ width: 1, color: $r('app.color.orca_outline') })
    .shadow(ShadowStyle.OUTER_DEFAULT_SM)
  }
}

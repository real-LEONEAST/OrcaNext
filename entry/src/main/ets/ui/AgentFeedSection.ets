import { AgentActivityRow, AgentNotice } from '../rpc/AgentActivity';
import { ActionIcon, actionFocus } from './Chrome';
import { worktreeTitle } from './models/RecentWorktrees';

@Component
export struct AgentFeedSection {
  @Prop rows: AgentActivityRow[] = [];
  @Prop errors: number = 0;
  @Prop truncated: boolean = false;
  onOpen: (row: AgentActivityRow) => void = () => {};
  onRead: (row: AgentActivityRow) => void = () => {};

  @Builder
  section(title: string, rows: AgentActivityRow[]) {
    if (rows.length) {
      Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_muted'))
        .padding({ left: 16, right: 16, top: 12, bottom: 4 })
      ForEach(rows, (row: AgentActivityRow) => {
        Row({ space: 4 }) {
          Button({ type: ButtonType.Normal }) {
            Column({ space: 4 }) {
              Text(row.title).fontSize(15).fontWeight(row.unread ? FontWeight.Medium : FontWeight.Regular)
                .fontColor($r('app.color.orca_ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(row.hostName + ' · ' + worktreeTitle(row.tree)).fontSize(13).fontColor($r('app.color.orca_muted'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%').alignItems(HorizontalAlign.Start)
          }.layoutWeight(1).constraintSize({ minHeight: 56 }).padding({ left: 16, right: 8, top: 6, bottom: 6 })
            .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .accessibilityText(row.title + '，' + row.hostName + '，' + worktreeTitle(row.tree) +
              (row.unread ? '，未读' : ''))
            .onClick(() => this.onOpen(row))
          if (row.unread && row.time > 0) {
            ActionIcon({ glyph: $r('sys.symbol.checkmark'), label: '标记已读 ' + row.title,
              action: () => this.onRead(row) })
          }
        }.width('100%').padding({ right: 8 })
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 16, right: 16 })
      }, (row: AgentActivityRow) => JSON.stringify([row.key, row.title, row.hostName, row.tree.displayName,
        row.time, row.unread]))
    }
  }

  build() {
    Column() {
      Text('Agent 动态').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        .padding({ left: 16, right: 16, top: 10, bottom: 6 })
      this.section('待审批', this.rows.filter(row => row.status === 'blocked'))
      this.section('待回答', this.rows.filter(row => row.status === 'waiting'))
      this.section('等待处理', this.rows.filter(row => row.status === 'permission'))
      this.section('运行中', this.rows.filter(row => row.status === 'working'))
      this.section('已完成', this.rows.filter(row => row.status === 'done'))
      if (!this.rows.length || this.errors || this.truncated) {
        Text(this.errors ? '部分电脑的 Agent 动态暂不可用。' :
          this.truncated ? '部分工作区的动态未列出。' : '暂无 Agent 动态。')
          .fontSize(13).fontColor($r('app.color.orca_muted')).padding({ left: 16, right: 16, top: 6, bottom: 10 })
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
      ActionIcon({ glyph: $r('sys.symbol.xmark'), label: '关闭提醒', action: () => this.onDismiss(this.notice!) })
    }.width('100%').constraintSize({ maxWidth: 460 }).padding(4).borderRadius(12)
    .backgroundColor($r('app.color.orca_panel')).border({ width: 1, color: $r('app.color.orca_outline') })
    .shadow(ShadowStyle.OUTER_DEFAULT_SM)
  }
}

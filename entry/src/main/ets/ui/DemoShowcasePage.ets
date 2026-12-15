import { localized } from './models/Localized';

interface DemoRow {
  title: string;
  detail: string;
  status: string;
}

@Extend(Text)
function demoBodyText() {
  .fontSize(14).lineHeight(21).fontColor($r('app.color.orca_ink'))
}

// Fixed, sanitized data for screenshots and store listing. This page never touches RPC.
@Component
export struct DemoShowcasePage {
  onClose: () => void = () => {};

  private rows(): DemoRow[] {
    return [
      {
        title: localized($r('app.string.demo_workspace_one')),
        detail: localized($r('app.string.demo_workspace_one_detail')),
        status: localized($r('app.string.demo_status_running'))
      },
      {
        title: localized($r('app.string.demo_workspace_two')),
        detail: localized($r('app.string.demo_workspace_two_detail')),
        status: localized($r('app.string.demo_status_waiting'))
      },
      {
        title: localized($r('app.string.demo_workspace_three')),
        detail: localized($r('app.string.demo_workspace_three_detail')),
        status: localized($r('app.string.demo_status_done'))
      }
    ];
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text($r('app.string.demo_banner')).fontSize(12).lineHeight(18).layoutWeight(1)
          .fontColor($r('app.color.orca_muted'))
        Button(localized($r('app.string.action_close')), { type: ButtonType.Normal }).height(36).fontSize(12)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
          .onClick(() => this.onClose())
      }.width('100%').padding({ left: 16, right: 8, top: 8 })

      Row({ space: 10 }) {
        Text('O').fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_on_primary'))
          .width(38).height(38).textAlign(TextAlign.Center).borderRadius(10)
          .backgroundColor($r('app.color.orca_primary'))
        Column({ space: 2 }) {
          Text($r('app.string.demo_host')).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink'))
          Text($r('app.string.demo_host_detail')).fontSize(12).fontColor($r('app.color.orca_muted'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').padding(12).borderRadius(12).backgroundColor($r('app.color.orca_panel'))

      ForEach(this.rows(), (row: DemoRow) => {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(row.title).fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1)
              .fontColor($r('app.color.orca_ink'))
            Text(row.status).fontSize(11).fontColor($r('app.color.orca_accent'))
          }.width('100%')
          Text(row.detail).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(12)
          .backgroundColor($r('app.color.orca_panel'))
      }, (row: DemoRow) => row.title)

      Column({ space: 10 }) {
        Text($r('app.string.demo_conversation')).fontSize(13).fontColor($r('app.color.orca_muted'))
          .width('100%')
        Text($r('app.string.demo_message_user')).demoBodyText().padding(10).borderRadius(10)
          .backgroundColor($r('app.color.orca_soft_accent')).alignSelf(ItemAlign.End)
        Text($r('app.string.demo_message_agent')).demoBodyText().padding(10).borderRadius(10)
          .backgroundColor($r('app.color.orca_raised')).alignSelf(ItemAlign.Start)
      }.width('100%').alignItems(HorizontalAlign.Start)

      Text($r('app.string.demo_footer')).fontSize(11).fontColor($r('app.color.orca_muted'))
        .width('100%').textAlign(TextAlign.Center).padding({ top: 4, bottom: 12 })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 12, right: 12 })
      .backgroundColor($r('app.color.orca_grouped'))
  }
}

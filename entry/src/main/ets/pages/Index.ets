@Entry({ useSharedStorage: true })
@Component
struct Index {
  @LocalStorageProp('clientReady') clientReady: boolean = false;

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.app_name'))
        .fontSize(42)
        .fontWeight(FontWeight.Bold)
        .fontColor('#12243D')
        .textAlign(TextAlign.Center)
      Text(this.clientReady ? $r('app.string.stage_status') : $r('app.string.client_unavailable'))
        .fontSize(16)
        .fontColor('#48617D')
        .textAlign(TextAlign.Center)
    }
    .padding({ left: 24, right: 24 })
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.start_window_background'))
  }
}

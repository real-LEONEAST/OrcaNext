@Entry
@Component
struct Index {
  build() {
    Column({ space: 12 }) {
      Text($r('app.string.app_name'))
        .fontSize(42)
        .fontWeight(FontWeight.Bold)
        .fontColor('#12243D')
        .textAlign(TextAlign.Center)
      Text($r('app.string.stage_status'))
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

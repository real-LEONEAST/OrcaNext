const POLICY_TEXT = 'OrcaNext 是开源的 Orca 移动伴侣，仅在你主动配对后连接你自己的电脑。\n\n' +
  '1. 配对凭据与主机信息只保存在本机安全存储中，用于重连和识别电脑，不会上传到我们的服务器。\n' +
  '2. 对话、工作区与终端内容只在你与已配对的电脑之间传输，应用不保存完整聊天记录。\n' +
  '3. 系统通知只包含通用提醒，不展示工作区名称、电脑名称或聊天内容。\n' +
  '4. 连接诊断默认关闭；开启后只在内存中记录脱敏的连接阶段与耗时，不记录主机名、令牌或会话标题。\n' +
  '5. 应用锁默认关闭；开启后使用系统人脸、指纹或锁屏口令验证，生物特征不会离开系统安全模块。\n' +
  '6. 本项目不接入广告或第三方统计 SDK，也不会向第三方出售或共享你的数据。\n\n' +
  '你可以随时在「设置」中关闭系统通知、实况窗、应用锁与连接诊断，或解除电脑配对以删除本地凭据。';

@Component
export struct PrivacyConsentPage {
  onAgree: () => void = () => {};
  onDecline: () => void = () => {};

  build() {
    Column() {
      Column({ space: 10 }) {
        Text('隐私政策与用户协议')
          .fontSize(24).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text('开始使用前，请阅读并同意以下说明。')
          .fontSize(14).fontColor($r('app.color.orca_muted'))
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 8, bottom: 12 })

      Scroll() {
        Text(POLICY_TEXT)
          .fontSize(14).lineHeight(22).fontColor($r('app.color.orca_ink')).width('100%')
      }
      .layoutWeight(1).width('100%').align(Alignment.Top)
      .padding(16).borderRadius(16).backgroundColor($r('app.color.orca_panel'))

      Row({ space: 12 }) {
        Button('不同意并退出')
          .fontSize(15).fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_list_surface'))
          .layoutWeight(1).height(46).onClick(() => this.onDecline())
        Button('同意并继续')
          .fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1).height(46)
          .onClick(() => this.onAgree())
      }.width('100%').margin({ top: 16 })

      Text('同意后可在「设置 › 隐私政策」中再次查看。')
        .fontSize(12).fontColor($r('app.color.orca_muted')).margin({ top: 10 })
    }
    .width('100%').height('100%').padding({ left: 20, right: 20, top: 24, bottom: 20 })
    .backgroundColor($r('app.color.orca_background'))
  }
}

import { HarmonyPush, PushRow, PushSettingsState, pushPhaseLabel } from '../app/HarmonyPush';
import { IconListRow } from './IconControls';

@Component
export struct HarmonyPushSheet {
  push?: HarmonyPush;
  @State private rows: PushRow[] = [];
  @State private state: PushSettingsState = 'loading';
  private stopObserving?: () => void;
  private stopInspecting?: () => void;

  aboutToAppear(): void {
    const push = this.push;
    if (!push) {
      this.state = 'failed';
      return;
    }
    this.stopObserving = push.observe(() => {
      this.rows = push.rows();
      this.state = push.settingsState;
    });
    this.stopInspecting = push.inspect();
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
    this.stopInspecting?.();
  }

  private async test(row: PushRow): Promise<void> {
    const result = await this.push?.test(row.hostId);
    if (result) this.getUIContext().getPromptAction().showToast({ message: result });
  }

  @Builder
  host(row: PushRow) {
    Column({ space: 2 }) {
      Column({ space: 6 }) {
        Text(row.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text(pushPhaseLabel(row.phase) + (row.providerCode ? '（' + row.providerCode + '）' : ''))
          .fontSize(14).fontColor($r('app.color.orca_muted'))
        if (row.testOnly) {
          Text('这台电脑只开放测试通知。').fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        if (row.preference === 'removing') {
          Text('电脑确认后停止推送。也可在电脑上撤销配对，登记最多有效 7 天。')
            .fontSize(13).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 14, right: 14, top: 12, bottom: 4 })

      if (!row.preference && row.canEnable) {
        IconListRow({ glyph: $r('app.media.nav_feed'), label: '启用', available: !row.busy, arrow: false,
          action: () => { this.push?.enable(row.hostId); } })
      }
      if (row.canTest) {
        IconListRow({ glyph: $r('app.media.ui_send'), label: '发送测试通知', available: !row.busy, arrow: false,
          action: () => { this.test(row); } })
      }
      if (row.online && !row.canTest && (row.preference !== undefined || !row.canEnable)) {
        IconListRow({ glyph: $r('app.media.ui_refresh_cw'), label: row.phase === 'permission' ? '授权并重试' : '重新检查',
          available: !row.busy, arrow: false, action: () => { this.push?.retry(row.hostId); } })
      }
      if (row.preference === 'enabled') {
        IconListRow({ glyph: $r('app.media.ui_x'), label: '关闭', available: !row.busy, arrow: false,
          action: () => { this.push?.disable(row.hostId); } })
      }
    }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12)
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('需要电脑启用华为适配，并使用已为应用包名开通 Push Kit 的签名。正式工作提醒需要 AppGallery Connect 的 WORK 自分类权益。华为用设备 Push Token 投递通用提醒，跳转编号为随机值。')
          .fontSize(14).lineHeight(20).fontColor($r('app.color.orca_muted')).width('100%')
        if (this.state === 'loading') {
          Text('正在读取通知设置…').fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (this.state === 'failed') {
          Text('无法读取离线通知设置。').fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (!this.rows.length) {
          Text('配对电脑后可以检查推送支持。').fontSize(14).fontColor($r('app.color.orca_muted'))
        } else {
          ForEach(this.rows, (row: PushRow) => {
            this.host(row)
          }, (row: PushRow) => JSON.stringify([row.hostId, row.name, row.phase, row.preference, row.testOnly,
            row.busy, row.online, row.canEnable, row.canTest, row.providerCode]))
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 16, right: 16, bottom: 16 })
    }.width('100%').align(Alignment.Top)
  }
}

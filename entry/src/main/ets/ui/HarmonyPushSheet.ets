import { HarmonyPush, PushRow, PushSettingsState, pushPhaseLabel } from '../app/HarmonyPush';
import { IconListRow } from './IconControls';
import { localized } from './models/Localized';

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
          Text($r('app.string.aux_push_test_only')).fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        if (row.preference === 'removing') {
          Text($r('app.string.aux_push_stop_hint'))
            .fontSize(13).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 14, right: 14, top: 12, bottom: 4 })

      if (!row.preference && row.canEnable) {
        IconListRow({ glyph: $r('app.media.nav_feed'), label: localized($r('app.string.aux_enable')), available: !row.busy, arrow: false,
          action: () => { this.push?.enable(row.hostId); } })
      }
      if (row.canTest) {
        IconListRow({ glyph: $r('app.media.ui_send'), label: localized($r('app.string.aux_send_test')), available: !row.busy, arrow: false,
          action: () => { this.test(row); } })
      }
      if (row.online && !row.canTest && (row.preference !== undefined || !row.canEnable)) {
        IconListRow({ glyph: $r('app.media.ui_refresh_cw'), label: row.phase === 'permission' ? localized($r('app.string.aux_grant_retry')) : localized($r('app.string.aux_recheck')),
          available: !row.busy, arrow: false, action: () => { this.push?.retry(row.hostId); } })
      }
      if (row.preference === 'enabled') {
        IconListRow({ glyph: $r('app.media.ui_x'), label: localized($r('app.string.aux_close')), available: !row.busy, arrow: false,
          action: () => { this.push?.disable(row.hostId); } })
      }
    }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12)
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text($r('app.string.aux_push_requirement'))
          .fontSize(14).lineHeight(20).fontColor($r('app.color.orca_muted')).width('100%')
        if (this.state === 'loading') {
          Text($r('app.string.aux_push_loading')).fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (this.state === 'failed') {
          Text($r('app.string.aux_push_failed')).fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (!this.rows.length) {
          Text($r('app.string.aux_push_pair_hint')).fontSize(14).fontColor($r('app.color.orca_muted'))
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

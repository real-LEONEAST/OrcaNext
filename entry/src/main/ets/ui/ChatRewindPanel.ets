import { Notice, actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { RADIUS } from './theme/Theme';

@Component
export struct RewindConfirmation {
  @Prop checking: boolean = false;
  @Prop files?: boolean = undefined;
  @Prop supportsCheckpoints: boolean = false;
  @Prop available: boolean = false;
  onRewind: () => void = () => {};
  onCancel: () => void = () => {};

  build() {
    Column({ space: 10 }) {
      Text($r('app.string.agent22_rewind_explanation')).width('100%').fontColor($r('app.color.orca_ink'))
      if (this.checking) {
        Text($r('app.string.agent22_rewind_checking')).fontColor($r('app.color.orca_muted'))
      } else if (this.files === true) {
        Text($r('app.string.agent22_rewind_checkpoint_readonly')).fontColor($r('app.color.orca_warning'))
      } else if (this.supportsCheckpoints) {
        Text(this.files === false ? $r('app.string.agent22_rewind_no_checkpoint') :
          $r('app.string.agent22_rewind_checkpoint_unconfirmed')).fontColor($r('app.color.orca_muted'))
      }
      Button($r('app.string.agent22_rewind_chat_only'), { type: ButtonType.Normal }).width('100%').borderRadius(RADIUS.control)
        .enabled(this.available).focusBox(actionFocus()).onClick(() => this.onRewind())
      Button($r('app.string.action_cancel'), { type: ButtonType.Normal }).width('100%').borderRadius(RADIUS.control)
        .focusBox(actionFocus()).onClick(() => this.onCancel())
    }.padding(16).width('100%')
  }
}

@Component
export struct PendingRewindNotice {
  @Prop online: boolean = false;
  @Prop checking: boolean = false;
  @Prop canRelease: boolean = false;
  @Prop checkFailed: boolean = false;
  onCheck: () => void = () => {};
  onRelease: () => void = () => {};

  build() {
    Column({ space: 2 }) {
      Notice({ title: localized($r('app.string.agent22_rewind_pending')),
        detail: this.checking ? localized($r('app.string.agent22_rewind_status_checking')) :
          this.canRelease ? localized($r('app.string.agent22_rewind_status_same')) :
            this.checkFailed ? localized($r('app.string.agent22_rewind_status_failed')) : '',
        action: this.online && !this.checking ? localized($r('app.string.agent22_rewind_check_status')) : '',
        onAction: this.onCheck })
      if (this.canRelease) {
        Button($r('app.string.agent22_rewind_release'), { type: ButtonType.Normal }).height(44).borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_danger'))
          .focusBox(actionFocus()).onClick(() => this.onRelease())
      }
    }.width('100%')
  }
}

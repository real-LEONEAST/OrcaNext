import { Notice, actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SPACING } from './theme/Theme';
import { BODY, BUTTON, BUTTON_COMPACT, CHAT_META, lineHeightFp } from './theme/Typography';

@Component
export struct RewindConfirmation {
  @Prop checking: boolean = false;
  @Prop files?: boolean = undefined;
  @Prop supportsCheckpoints: boolean = false;
  @Prop available: boolean = false;
  onRewind: () => void = () => {};
  onCancel: () => void = () => {};

  private showWarning(): boolean {
    return this.checking || this.files === true || this.supportsCheckpoints;
  }

  private warningText(): Resource {
    if (this.checking) {
      return $r('app.string.agent22_rewind_checking');
    }
    if (this.files === true) {
      return $r('app.string.agent22_rewind_checkpoint_readonly');
    }
    return this.files === false ? $r('app.string.agent22_rewind_no_checkpoint') :
      $r('app.string.agent22_rewind_checkpoint_unconfirmed');
  }

  private warningColor(): Resource {
    if (this.files === true && !this.checking) {
      return $r('app.color.orca_warning');
    }
    return $r('app.color.orca_secondary');
  }

  build() {
    Column({ space: SPACING.md }) {
      Text($r('app.string.agent22_rewind_explanation'))
        .fontSize(BODY.fontSize)
        .lineHeight(lineHeightFp(BODY))
        .fontColor($r('app.color.orca_ink'))
        .width('100%')
      if (this.showWarning()) {
        Column() {
          Text(this.warningText())
            .fontSize(CHAT_META.fontSize)
            .lineHeight(lineHeightFp(CHAT_META))
            .fontColor(this.warningColor())
            .width('100%')
        }
        .width('100%')
        .padding({ left: SPACING.md, right: SPACING.md, top: SPACING.sm, bottom: SPACING.sm })
        .backgroundColor(this.files === true && !this.checking ?
          $r('app.color.orca_danger_surface') : $r('app.color.orca_soft_accent'))
        .borderRadius(RADIUS.control)
        .alignItems(HorizontalAlign.Start)
      }
      Column({ space: SPACING.sm }) {
        Button({ type: ButtonType.Normal }) {
          Text($r('app.string.agent22_rewind_chat_only'))
            .fontSize(BUTTON.fontSize)
            .lineHeight(lineHeightFp(BUTTON))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_on_create_action'))
        }
        .width('100%')
        .constraintSize({ minHeight: 48 })
        .borderRadius(RADIUS.control)
        .backgroundColor(this.available ? $r('app.color.orca_create_action') : $r('app.color.orca_send_disabled'))
        .opacity(this.available ? 1 : 0.55)
        .enabled(this.available)
        .focusBox(actionFocus(true))
        .hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.onRewind())
        Button({ type: ButtonType.Normal }) {
          Text($r('app.string.action_cancel'))
            .fontSize(BUTTON.fontSize)
            .lineHeight(lineHeightFp(BUTTON))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_accent'))
        }
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent)
        .focusBox(actionFocus())
        .hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.onCancel())
      }.width('100%')
    }.padding(SPACING.lg).width('100%').alignItems(HorizontalAlign.Start)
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
        Button({ type: ButtonType.Normal }) {
          Text($r('app.string.agent22_rewind_release'))
            .fontSize(BUTTON_COMPACT.fontSize)
            .lineHeight(lineHeightFp(BUTTON_COMPACT))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_danger'))
        }
        .constraintSize({ minHeight: 44 })
        .padding({ left: SPACING.md, right: SPACING.md })
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent)
        .focusBox(actionFocus())
        .hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.onRelease())
      }
    }.width('100%')
  }
}

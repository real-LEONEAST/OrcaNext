import { drawing } from '@kit.ArkGraphics2D';
import { ColorMetrics } from '@kit.ArkUI';
import { actionFocus } from './Chrome';
import { DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import { RADIUS } from './theme/Theme';

@Component
export struct UiIcon {
  @Require @Prop glyph: Resource = $r('app.media.ui_info');
  @Prop tint: Resource = $r('app.color.orca_ink');
  @Prop iconSize: number = 20;

  private tintFilter(): drawing.ColorFilter {
    const color = ColorMetrics.resourceColor(this.tint);
    return drawing.ColorFilter.createBlendModeColorFilter({
      alpha: 255, red: color.red, green: color.green, blue: color.blue
    }, drawing.BlendMode.SRC_IN);
  }

  build() {
    Image(this.glyph).width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain).colorFilter(this.tintFilter())
      .accessibilityLevel('no')
  }
}

@Component
export struct IconButton {
  @Require @Prop glyph: Resource = $r('app.media.ui_info');
  @Prop label: string = '';
  @Prop available: boolean = true;
  @Prop solid: boolean = false;
  @Prop filled: boolean = false;
  @Prop danger: boolean = false;
  @Prop showLabel: boolean = false;
  @Prop muted: boolean = false;
  @Prop iconSize: number = 19;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  action: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        UiIcon({ glyph: this.glyph, iconSize: this.iconSize, tint: this.solid ? $r('app.color.orca_send_ink') :
          this.danger ? $r('app.color.orca_danger') :
          this.muted ? $r('app.color.orca_muted') : $r('app.color.orca_ink') })
        if (this.showLabel) {
          Text(this.label).fontSize(13).maxLines(1).fontWeight(FontWeight.Medium)
            .fontColor(this.solid ? $r('app.color.orca_send_ink') :
              this.danger ? $r('app.color.orca_danger') :
              this.muted ? $r('app.color.orca_muted') : $r('app.color.orca_ink'))
        }
      }.justifyContent(FlexAlign.Center)
    }.constraintSize({ minWidth: 44, minHeight: 44 }).padding({ left: this.showLabel ? 10 : 0,
      right: this.showLabel ? 10 : 0 }).borderRadius(22)
      .enabled(this.available).opacity(this.available ? 1 : DISABLED_OPACITY)
      .backgroundColor(this.solid ? $r('app.color.orca_primary') :
        this.filled ? $r('app.color.orca_raised') : Color.Transparent)
      .accessibilityText(this.label).onClick(() => this.action())
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(this.solid))
      .stateStyles({
        pressed: {
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
          .opacity(PRESS_OPACITY)
        },
        normal: { .scale({ x: 1, y: 1 }).opacity(1) }
      })
  }
}

@Component
export struct IconListRow {
  @Require @Prop glyph: Resource = $r('app.media.ui_info');
  @Prop label: string = '';
  @Prop detail: string = '';
  @Prop available: boolean = true;
  @Prop selected: boolean = false;
  @Prop arrow: boolean = true;
  action: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        UiIcon({ glyph: this.glyph, iconSize: 19, tint: $r('app.color.orca_muted') })
        Text(this.label).fontSize(15).maxLines(2).layoutWeight(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.orca_ink'))
        if (this.detail) {
          Text(this.detail).fontSize(13).maxLines(2).constraintSize({ maxWidth: '42%' })
            .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.orca_muted'))
        }
        if (this.arrow || this.selected) {
          UiIcon({ glyph: this.selected ? $r('app.media.ui_check') : $r('app.media.ui_chevron_right'), iconSize: 16,
            tint: this.selected ? $r('app.color.orca_accent') : $r('app.color.orca_muted') })
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 12, top: 5, bottom: 5 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent).enabled(this.available).opacity(this.available ? 1 : 0.55)
      .accessibilityText([this.label, this.detail, this.selected ? '已选中' : ''].filter(value => value).join('，'))
      .onClick(() => this.action()).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }
}

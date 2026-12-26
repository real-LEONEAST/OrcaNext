import { actionFocus } from '../Chrome';
import { UiIcon } from '../IconControls';
import {
  DISABLED_OPACITY,
  PRESS_OPACITY,
  REDUCED_EFFECTS_STORAGE_KEY,
  SEGMENT_MS,
  motionAnimateParam
} from '../theme/Motion';
import { BUTTON_COMPACT, lineHeightFp } from '../theme/Typography';
import {
  SEGMENT_INNER_RADIUS,
  SEGMENT_OUTER_RADIUS,
  SEGMENT_TRACK_PADDING,
  resolveSegmentThumbLayout,
  resolveSelectedSegmentIndex
} from './PrimitiveModels';
import { UnreadDotBadge } from './StatusIndicator';

export { SEGMENT_INNER_RADIUS, SEGMENT_OUTER_RADIUS, SEGMENT_TRACK_PADDING };

export interface SegmentOption {
  value: string;
  label: string;
  glyph?: Resource;
  badgeCount?: number;
  accessibilityLabel?: string;
}

@Component
export struct SegmentedControl {
  @Prop @Watch('syncThumb') options: SegmentOption[] = [];
  @Prop @Watch('syncThumb') selected: string = '';
  @Prop onSheet: boolean = false;
  @Prop showBorder: boolean = true;
  @Prop compact: boolean = false;
  @Prop disabled: boolean = false;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) reducedEffects: boolean = false;
  onChange: (value: string) => void = () => {};

  @State private trackWidth: number = 0;
  @State private thumbOffsetX: number = 0;
  @State private hasMeasured: boolean = false;

  private selectedIndex(): number {
    const values = this.options.map((item: SegmentOption) => item.value);
    return resolveSelectedSegmentIndex(values, this.selected);
  }

  private thumbWidth(): number {
    return resolveSegmentThumbLayout(this.selectedIndex(), this.options.length, this.trackWidth).width;
  }

  private targetOffsetX(): number {
    return resolveSegmentThumbLayout(this.selectedIndex(), this.options.length, this.trackWidth).offsetX;
  }

  private syncThumb(): void {
    const nextOffset = this.targetOffsetX();
    if (!this.hasMeasured || this.reducedEffects) {
      this.thumbOffsetX = nextOffset;
      return;
    }
    try {
      this.getUIContext().animateTo(motionAnimateParam(SEGMENT_MS, this.reducedEffects, Curve.EaseOut), () => {
        this.thumbOffsetX = nextOffset;
      });
    } catch {
      this.thumbOffsetX = nextOffset;
    }
  }

  private selectOption(value: string): void {
    if (this.disabled || value === this.selected) {
      return;
    }
    this.onChange(value);
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.hasMeasured && this.thumbWidth() > 0) {
        Blank()
          .width(this.thumbWidth())
          .height(this.compact ? 30 : 34)
          .borderRadius(SEGMENT_INNER_RADIUS)
          .backgroundColor(this.onSheet ? $r('app.color.orca_translucent_fill') : $r('app.color.orca_raised'))
          .translate({ x: this.thumbOffsetX })
          .accessibilityLevel('no')
      }

      Row() {
        ForEach(this.options, (option: SegmentOption, index: number) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              if (option.glyph) {
                UiIcon({
                  glyph: option.glyph,
                  iconSize: 15,
                  tint: this.selectedIndex() === index ? $r('app.color.orca_ink') : $r('app.color.orca_secondary')
                })
              }
              Text(option.label)
                .fontSize(BUTTON_COMPACT.fontSize)
                .lineHeight(lineHeightFp(BUTTON_COMPACT))
                .fontWeight(BUTTON_COMPACT.fontWeight)
                .fontColor(this.selectedIndex() === index ? $r('app.color.orca_ink') : $r('app.color.orca_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .flexShrink(1)
              if ((option.badgeCount ?? 0) > 0) {
                UnreadDotBadge({ count: option.badgeCount, showCount: true, tone: 'danger' })
                  .flexShrink(0)
              }
            }
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
          }
          .layoutWeight(1)
          .height(this.compact ? 30 : 34)
          .padding({ left: 8, right: 8 })
          .borderRadius(SEGMENT_INNER_RADIUS)
          .backgroundColor(!this.hasMeasured && this.selectedIndex() === index
            ? (this.onSheet ? $r('app.color.orca_translucent_fill') : $r('app.color.orca_raised'))
            : Color.Transparent)
          .enabled(!this.disabled)
          .stateStyles({
            pressed: { .opacity(PRESS_OPACITY) },
            normal: { .opacity(1) }
          })
          .hoverEffect(HoverEffect.Highlight)
          .focusBox(actionFocus())
          .accessibilityText(option.accessibilityLabel ?? option.label)
          .accessibilitySelected(this.selectedIndex() === index)
          .onClick(() => this.selectOption(option.value))
        }, (option: SegmentOption) => option.value + ':' + option.label + ':' + (option.badgeCount ?? 0))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(SEGMENT_TRACK_PADDING)
    .borderRadius(SEGMENT_OUTER_RADIUS)
    .backgroundColor(this.onSheet ? $r('app.color.orca_sheet_group') : $r('app.color.orca_background'))
    .border(this.showBorder ? {
      width: 0.5,
      color: this.theme === 'dark' ? $r('app.color.orca_composer_border') : $r('app.color.orca_border_subtle')
    } : { width: 0 })
    .opacity(this.disabled ? DISABLED_OPACITY : 1)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const measured = Number(newArea.width);
      if (measured > 0 && measured !== this.trackWidth) {
        this.trackWidth = measured;
        this.thumbOffsetX = this.targetOffsetX();
        this.hasMeasured = true;
      }
    })
  }
}

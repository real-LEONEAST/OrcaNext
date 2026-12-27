import { UiIcon } from '../IconControls';
import { SPACING } from '../theme/Theme';
import { META, TABULAR_NUMS_FEATURE, lineHeightFp } from '../theme/Typography';

export type CompactStatusTone = 'neutral' | 'done' | 'working' | 'question' | 'danger';

export const COMPACT_STATUS_ICON_SIZE = 16;
export const COMPACT_STATUS_AVATAR_SIZE = 18;
export const COMPACT_STATUS_CHEVRON_SIZE = 12;
export const COMPACT_STATUS_GAP = SPACING.xsm;
export const COMPACT_STATUS_VERTICAL_PADDING = SPACING.xxs;
export const COMPACT_STATUS_MIN_INTERACTIVE_HEIGHT = 32;

@Component
export struct CompactStatusRow {
  @Prop iconGlyph: Resource = $r('app.media.ui_info');
  @Prop iconSize: number = COMPACT_STATUS_ICON_SIZE;
  @Prop showIcon: boolean = true;
  @Prop useIconSlot: boolean = false;
  @BuilderParam iconSlot: () => void = this.emptyIcon;
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop suffix: string = '';
  @Prop showChevron: boolean = false;
  @Prop expanded: boolean = false;
  @Prop tone: CompactStatusTone = 'neutral';
  @Prop interactive: boolean = false;
  @Prop prominentTitle: boolean = true;
  @Prop allowTwoLines: boolean = false;
  @Prop tabularNumbers: boolean = true;
  @Prop a11yLabel: string = '';
  @Prop expandStateLabel: string = '';
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';

  @Builder
  private emptyIcon(): void {
  }

  private mutedColor(): Resource {
    return this.theme === 'dark' ? $r('app.color.orca_secondary') : $r('app.color.orca_muted');
  }

  private iconTint(): Resource {
    switch (this.tone) {
      case 'done': return $r('app.color.orca_status_done');
      case 'working': return $r('app.color.orca_status_working');
      case 'question': return $r('app.color.orca_status_question');
      case 'danger': return $r('app.color.orca_danger');
      default: return this.mutedColor();
    }
  }

  private titleColor(): Resource {
    if (this.tone === 'danger') {
      return $r('app.color.orca_danger');
    }
    return this.prominentTitle ? $r('app.color.orca_chat_ink') : $r('app.color.orca_secondary');
  }

  private suffixColor(): Resource {
    switch (this.tone) {
      case 'done': return $r('app.color.orca_status_done');
      case 'working': return $r('app.color.orca_status_working');
      case 'question': return $r('app.color.orca_status_question');
      case 'danger': return $r('app.color.orca_danger');
      default: return this.mutedColor();
    }
  }

  private feature(): string {
    return this.tabularNumbers ? TABULAR_NUMS_FEATURE : 'normal';
  }

  private resolvedA11yText(): string {
    const base = this.a11yLabel.length > 0 ? this.a11yLabel
      : [this.title, this.summary, this.suffix].filter((value: string) => value.length > 0).join('，');
    if (this.expandStateLabel.length === 0) {
      return base;
    }
    return base.length > 0 ? base + '，' + this.expandStateLabel : this.expandStateLabel;
  }

  build() {
    Row({ space: COMPACT_STATUS_GAP }) {
      if (this.showIcon) {
        if (this.useIconSlot) {
          this.iconSlot()
        } else {
          UiIcon({ glyph: this.iconGlyph, iconSize: this.iconSize, tint: this.iconTint() })
        }
      }
      Text(this.title)
        .fontSize(META.fontSize)
        .lineHeight(lineHeightFp(META))
        .fontWeight(this.prominentTitle ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.titleColor())
        .layoutWeight(1)
        .constraintSize({ minWidth: 0, maxWidth: this.summary.length > 0 ? '60%' : '100%' })
        .maxLines(this.allowTwoLines ? 2 : 1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.summary.length > 0) {
        Text(this.summary)
          .fontSize(META.fontSize)
          .lineHeight(lineHeightFp(META))
          .fontWeight(FontWeight.Regular)
          .fontColor(this.mutedColor())
          .fontFeature(this.feature())
          .layoutWeight(1)
          .constraintSize({ minWidth: 0, maxWidth: '40%' })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.suffix.length > 0) {
        Text(this.suffix)
          .fontSize(META.fontSize)
          .lineHeight(lineHeightFp(META))
          .fontWeight(FontWeight.Regular)
          .fontColor(this.suffixColor())
          .fontFeature(this.feature())
          .flexShrink(0)
          .maxLines(1)
      }
      if (this.showChevron) {
        Row() {
          UiIcon({
            glyph: $r('app.media.ui_chevron_right'),
            iconSize: COMPACT_STATUS_CHEVRON_SIZE,
            tint: this.mutedColor()
          })
        }
        .width(COMPACT_STATUS_CHEVRON_SIZE)
        .height(COMPACT_STATUS_CHEVRON_SIZE)
        .rotate({ angle: this.expanded ? 90 : 0 })
        .accessibilityLevel('no')
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 0, right: 0, top: COMPACT_STATUS_VERTICAL_PADDING, bottom: COMPACT_STATUS_VERTICAL_PADDING })
    .constraintSize({ minWidth: 0, minHeight: this.interactive ? COMPACT_STATUS_MIN_INTERACTIVE_HEIGHT : 0 })
    .backgroundColor(Color.Transparent)
    .accessibilityLevel(this.resolvedA11yText().length > 0 ? 'auto' : 'no')
    .accessibilityText(this.resolvedA11yText())
  }
}

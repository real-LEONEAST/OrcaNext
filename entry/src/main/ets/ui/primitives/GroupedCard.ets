import { CARD_RADIUS } from '../theme/Theme';
import {
  DIVIDER_INSET_AVATAR,
  DIVIDER_INSET_ICON,
  DIVIDER_INSET_NONE,
  DIVIDER_INSET_TEXT,
  DividerInsetPreset,
  resolveDividerInset
} from './PrimitiveModels';

export {
  DIVIDER_INSET_AVATAR,
  DIVIDER_INSET_ICON,
  DIVIDER_INSET_NONE,
  DIVIDER_INSET_TEXT,
  DividerInsetPreset,
  resolveDividerInset
};

@Component
export struct GroupedCard {
  @Prop onSheet: boolean = false;
  @Prop cardRadius: number = CARD_RADIUS;
  @Prop showBorder: boolean = false;
  @Prop contentPadding: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  private emptyContent(): void {
  }

  private borderSpec(): BorderOptions {
    if (this.theme === 'dark') {
      return { width: 0.5, color: $r('app.color.orca_composer_border') };
    }
    return this.showBorder ? { width: 0.5, color: $r('app.color.orca_border_subtle') } : { width: 0 };
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .borderRadius(this.cardRadius)
    .clip(true)
    .padding(this.contentPadding)
    .backgroundColor(this.onSheet ? $r('app.color.orca_sheet_group') : $r('app.color.orca_panel'))
    .border(this.borderSpec())
  }
}

@Component
export struct GroupedDivider {
  @Prop insetStart: number = DIVIDER_INSET_TEXT;
  @Prop insetEnd: number = 0;
  @Prop subtle: boolean = true;

  build() {
    Divider()
      .strokeWidth(0.5)
      .color(this.subtle ? $r('app.color.orca_border_subtle') : $r('app.color.orca_separator'))
      .margin({ left: Math.max(0, this.insetStart), right: Math.max(0, this.insetEnd) })
      .accessibilityLevel('no')
  }
}

import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { withGestureBottom } from './models/Batch1Polish';
import { localized } from './models/Localized';
import { DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import {
  resolveSurfaceMaterialForPreference,
  surfaceBlurOptions,
  surfaceBlurStyle,
  surfaceBorder,
  surfaceShadow
} from './theme/SurfaceMaterial';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import { COUNT_BADGE, ROW_TITLE, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

const BAR_HEIGHT = 46;

// Let the outside row own the outline and clip the native Search background in every focus state.
@Component
export struct InlineSearchField {
  @Prop query: string = '';
  @Prop placeholder: string = '';
  controller?: SearchController = undefined;
  onQueryChange: (value: string) => void = () => {};

  build() {
    Row() {
      Search({ value: this.query, placeholder: this.placeholder, controller: this.controller })
        .width('100%').height(44).borderRadius(22)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_ink'))
        .placeholderColor($r('app.color.orca_muted')).textFont({ size: 15 })
        .searchIcon({ size: 18, color: $r('app.color.orca_muted') })
        .cancelButton({ style: CancelButtonStyle.INPUT, icon: { size: 16, color: $r('app.color.orca_muted') } })
        .accessibilityText(this.placeholder).focusBox(actionFocus())
        .onChange(value => this.onQueryChange(value)).onSubmit(() => this.controller?.stopEditing())
    }.width('100%').height(BAR_HEIGHT).padding({ left: 4, right: 4 })
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
      .borderRadius(BAR_HEIGHT / 2).clip(true)
  }
}

@Component
export struct FloatingSearchBar {
  @Prop query: string = '';
  @Prop placeholder: string = '';
  @Prop searchA11y: string = '';
  @Prop showFilter: boolean = true;
  @Prop filterLabel: string = '';
  @Prop filterActive: boolean = false;
  @Prop filterBadgeCount: number = 0;
  @Prop showAdd: boolean = false;
  @Prop addLabel: string = '';
  @Prop addEnabled: boolean = true;
  @Prop readOnlyTrigger: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  onQueryChange: (value: string) => void = () => {};
  onSubmit: () => void = () => {};
  onSearchTap: () => void = () => {};
  onFilter: () => void = () => {};
  onAdd: () => void = () => {};

  private capsuleBg(): string {
    return resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor;
  }

  build() {
    Row({ space: 10 }) {
      if (this.showFilter) {
        Stack({ alignContent: Alignment.TopEnd }) {
          Button({ type: ButtonType.Circle }) {
            UiIcon({
              glyph: $r('app.media.ui_list_filter'),
              iconSize: 19,
              tint: this.filterActive ? $r('app.color.orca_brand_accent') : $r('app.color.orca_ink')
            })
          }
          .width(BAR_HEIGHT).height(BAR_HEIGHT).padding(0)
          .backgroundColor(this.capsuleBg())
          .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
          .border(surfaceBorder('capsule', this.theme === 'dark'))
          .borderRadius(BAR_HEIGHT / 2).clip(true)
          .shadow(surfaceShadow('capsule', this.theme === 'dark'))
          .accessibilityText(this.filterLabel)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .stateStyles({
            pressed: {
              .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
              .opacity(PRESS_OPACITY)
            },
            normal: { .scale({ x: 1, y: 1 }).opacity(1) }
          })
          .onClick(() => this.onFilter())

          if (this.filterBadgeCount > 0) {
            Stack({ alignContent: Alignment.Center }) {
              Text(this.filterBadgeCount > 9 ? '9+' : this.filterBadgeCount.toString())
                .fontSize(10)
                .fontWeight(COUNT_BADGE.fontWeight)
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_on_primary'))
                .maxLines(1)
            }.constraintSize({ minWidth: 18 }).height(18).padding({ left: 4, right: 4 }).borderRadius(9)
              .backgroundColor($r('app.color.orca_brand_accent'))
              .offset({ x: 2, y: -2 }).hitTestBehavior(HitTestMode.None)
          } else if (this.filterActive) {
            Blank().width(8).height(8).borderRadius(4).backgroundColor($r('app.color.orca_brand_accent'))
              .offset({ x: -1, y: 1 }).hitTestBehavior(HitTestMode.None)
          }
        }.width(BAR_HEIGHT).height(BAR_HEIGHT).flexShrink(0)
      }

      if (this.readOnlyTrigger) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(17)
              .fontColor([$r('app.color.orca_muted')])
              .accessibilityLevel('no')
            Text(this.placeholder)
              .fontSize(ROW_TITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Center)
        }
        .layoutWeight(1)
        .height(BAR_HEIGHT)
        .padding({ left: 16, right: 16 })
        .backgroundColor(this.capsuleBg())
        .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
        .border(surfaceBorder('capsule', this.theme === 'dark'))
        .borderRadius(BAR_HEIGHT / 2).clip(true)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .accessibilityText(this.searchA11y || this.placeholder)
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({
          pressed: {
            .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
            .opacity(PRESS_OPACITY)
          },
          normal: { .scale({ x: 1, y: 1 }).opacity(1) }
        })
        .onClick(() => this.onSearchTap())
      } else {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass'))
            .fontSize(17)
            .fontColor([$r('app.color.orca_muted')])
            .accessibilityLevel('no')
          TextInput({ text: this.query, placeholder: this.placeholder })
            .accessibilityText(this.searchA11y || this.placeholder)
            .layoutWeight(1)
            .height(42)
            .fontSize(15)
            .borderRadius(RADIUS.control)
            .padding(0)
            .backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_ink'))
            .placeholderColor($r('app.color.orca_muted'))
            .focusBox(actionFocus())
            .onChange(value => this.onQueryChange(value))
            .onSubmit(() => this.onSubmit())
          if (this.query.length > 0) {
            Button({ type: ButtonType.Circle }) {
              UiIcon({ glyph: $r('app.media.ui_x'), iconSize: 15, tint: $r('app.color.orca_muted') })
            }.width(30).height(30).padding(0).backgroundColor(Color.Transparent)
              .accessibilityText(localized($r('app.string.action_close')))
              .focusBox(actionFocus())
              .onClick(() => this.onQueryChange(''))
          }
        }
        .layoutWeight(1)
        .height(BAR_HEIGHT)
        .padding({ left: 15, right: 8 })
        .backgroundColor(this.capsuleBg())
        .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
        .border(surfaceBorder('capsule', this.theme === 'dark'))
        .borderRadius(BAR_HEIGHT / 2).clip(true)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
      }

      if (this.showAdd) {
        Button({ type: ButtonType.Circle }) {
          UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 20, tint: $r('app.color.orca_on_primary') })
        }
        .width(BAR_HEIGHT).height(BAR_HEIGHT).padding(0).flexShrink(0).borderRadius(BAR_HEIGHT / 2)
        .backgroundColor($r('app.color.orca_primary'))
        .enabled(this.addEnabled).opacity(this.addEnabled ? 1 : DISABLED_OPACITY)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .accessibilityText(this.addLabel)
        .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
        .stateStyles({
          pressed: {
            .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
            .opacity(PRESS_OPACITY)
          },
          normal: { .scale({ x: 1, y: 1 }).opacity(1) }
        })
        .onClick(() => this.onAdd())
      }
    }
    .width('100%').constraintSize({ maxWidth: 640 })
    .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: 6,
      bottom: withGestureBottom(10 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
  }
}

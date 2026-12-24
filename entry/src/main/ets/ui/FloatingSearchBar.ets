import { actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { resolveSurfaceMaterial, surfaceBlurOptions, surfaceBlurStyle, surfaceBorder, surfaceShadow } from './theme/SurfaceMaterial';

@Component
export struct FloatingSearchBar {
  @Prop query: string = '';
  @Prop placeholder: string = '';
  @Prop searchA11y: string = '';
  @Prop filterLabel: string = '';
  @Prop filterActive: boolean = false;
  @Prop filterBadgeCount: number = 0;
  @Prop showAdd: boolean = false;
  @Prop addLabel: string = '';
  @Prop addEnabled: boolean = true;
  @Prop bottomInset: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  onQueryChange: (value: string) => void = () => {};
  onSubmit: () => void = () => {};
  onFilter: () => void = () => {};
  onAdd: () => void = () => {};

  build() {
    Row({ space: 8 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(18)
            .fontColor([this.filterActive ? $r('app.color.orca_accent') : $r('app.color.orca_ink')])
        }
        .width(44).height(44).padding(0)
        .backgroundColor(resolveSurfaceMaterial('capsule', this.theme === 'dark').backgroundColor)
        .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
        .border(surfaceBorder('capsule', this.theme === 'dark'))
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .accessibilityText(this.filterLabel)
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .scale({ x: 0.96, y: 0.96 }) } })
        .onClick(() => this.onFilter())

        if (this.filterBadgeCount > 0) {
          Stack({ alignContent: Alignment.Center }) {
            Text(this.filterBadgeCount > 9 ? '9+' : this.filterBadgeCount.toString())
              .fontSize(10).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_on_primary')).maxLines(1)
          }.constraintSize({ minWidth: 16 }).height(16).padding({ left: 4, right: 4 }).borderRadius(8)
            .backgroundColor($r('app.color.orca_primary'))
            .offset({ x: 2, y: -2 }).hitTestBehavior(HitTestMode.None)
        } else if (this.filterActive) {
          Blank().width(8).height(8).borderRadius(4).backgroundColor($r('app.color.orca_primary'))
            .offset({ x: -1, y: 1 }).hitTestBehavior(HitTestMode.None)
        }
      }.width(44).height(44).flexShrink(0)

      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(17).fontColor([$r('app.color.orca_muted')])
          .accessibilityLevel('no')
        TextInput({ text: this.query, placeholder: this.placeholder })
          .accessibilityText(this.searchA11y || this.placeholder)
          .layoutWeight(1).height(40).fontSize(15).borderRadius(0).padding(0)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_ink'))
          .placeholderColor($r('app.color.orca_muted'))
          .focusBox(actionFocus())
          .onChange(value => this.onQueryChange(value))
          .onSubmit(() => this.onSubmit())
        if (this.query.length > 0) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(14).fontColor([$r('app.color.orca_muted')])
          }.width(30).height(30).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.action_close')))
            .focusBox(actionFocus())
            .onClick(() => this.onQueryChange(''))
        }
      }
      .layoutWeight(1).height(44).padding({ left: 13, right: 6 }).borderRadius(22)
      .backgroundColor(resolveSurfaceMaterial('capsule', this.theme === 'dark').backgroundColor)
      .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
      .border(surfaceBorder('capsule', this.theme === 'dark'))
      .shadow(surfaceShadow('capsule', this.theme === 'dark'))

      if (this.showAdd) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.plus')).fontSize(20).fontColor([$r('app.color.orca_on_primary')])
        }
        .width(44).height(44).padding(0).flexShrink(0)
        .backgroundColor($r('app.color.orca_primary'))
        .enabled(this.addEnabled).opacity(this.addEnabled ? 1 : 0.45)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .accessibilityText(this.addLabel)
        .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .scale({ x: 0.96, y: 0.96 }) } })
        .onClick(() => this.onAdd())
      }
    }
    .width('100%').constraintSize({ maxWidth: 640 })
    .padding({ left: 12, right: 12, top: 4, bottom: 8 + this.bottomInset })
  }
}

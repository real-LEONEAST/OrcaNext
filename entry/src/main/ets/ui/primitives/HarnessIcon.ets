import { UiIcon } from '../IconControls';
import { harnessGlyph } from './HarnessGlyph';
import { HarnessKind, resolveHarnessKind } from './PrimitiveModels';

export { HarnessKind, resolveHarnessKind };

@Component
export struct HarnessIcon {
  @Prop harness: string = '';
  @Prop model: string = '';
  @Prop iconSize: number = 18;
  @Prop muted: boolean = false;
  @Prop fallbackTint: Resource = $r('app.color.orca_muted');
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';

  // Pass distinct resources when the theme changes so UiIcon rebuilds its color filter.
  private vectorTint(kind: HarnessKind): Resource {
    if (this.muted) {
      return this.theme === 'dark' ? $r('app.color.orca_secondary') : $r('app.color.orca_muted');
    }
    if (kind === 'generic') {
      return this.fallbackTint;
    }
    if (kind === 'deveco') {
      return this.theme === 'dark' ? $r('app.color.orca_accent') : $r('app.color.orca_brand_accent');
    }
    return this.theme === 'dark' ? $r('app.color.orca_ink') : $r('app.color.orca_chat_ink');
  }

  private kind(): HarnessKind {
    return resolveHarnessKind(this.harness, this.model);
  }

  build() {
    UiIcon({ glyph: harnessGlyph(this.kind()), iconSize: this.iconSize, tint: this.vectorTint(this.kind()) })
  }
}

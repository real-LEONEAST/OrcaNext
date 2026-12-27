import { UiIcon } from '../IconControls';
import { harnessBrandColored, harnessGlyph } from './HarnessGlyph';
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
    if (harnessBrandColored(this.kind())) {
      Image(harnessGlyph(this.kind()))
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .borderRadius(this.kind() === 'antigravity' ? Math.max(2, Math.round(this.iconSize * 0.22)) : 0)
        .opacity(this.muted ? 0.72 : 1)
        .accessibilityLevel('no')
    } else {
      UiIcon({ glyph: harnessGlyph(this.kind()), iconSize: this.iconSize, tint: this.vectorTint(this.kind()) })
    }
  }
}

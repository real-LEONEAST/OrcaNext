import { UiIcon } from '../IconControls';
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

  private kind(): HarnessKind {
    return resolveHarnessKind(this.harness, this.model);
  }

  // Pass distinct resources when the theme changes so UiIcon rebuilds its SVG color filter.
  private vectorTint(): Resource {
    if (this.muted) {
      return this.theme === 'dark' ? $r('app.color.orca_secondary') : $r('app.color.orca_muted');
    }
    if (this.kind() === 'deveco') {
      return this.theme === 'dark' ? $r('app.color.orca_accent') : $r('app.color.orca_brand_accent');
    }
    return this.theme === 'dark' ? $r('app.color.orca_ink') : $r('app.color.orca_chat_ink');
  }

  build() {
    if (this.muted && (this.kind() === 'codex' || this.kind() === 'claude')) {
      UiIcon({ glyph: this.kind() === 'codex' ? $r('app.media.orca_harness_codex') :
        $r('app.media.orca_harness_claude'), iconSize: this.iconSize, tint: this.vectorTint() })
    } else if (this.kind() === 'codex') {
      Image($r('app.media.orca_harness_codex'))
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .accessibilityLevel('no')
    } else if (this.kind() === 'claude') {
      Image($r('app.media.orca_harness_claude'))
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .accessibilityLevel('no')
    } else if (this.kind() === 'antigravity') {
      Image($r('app.media.orca_harness_antigravity'))
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .borderRadius(Math.max(2, Math.round(this.iconSize * 0.22)))
        .accessibilityLevel('no')
    } else if (this.kind() === 'opencode') {
      UiIcon({ glyph: $r('app.media.orca_harness_opencode'), iconSize: this.iconSize, tint: this.vectorTint() })
    } else if (this.kind() === 'deveco') {
      UiIcon({ glyph: $r('app.media.orca_harness_deveco'), iconSize: this.iconSize, tint: this.vectorTint() })
    } else {
      UiIcon({
        glyph: $r('app.media.ui_terminal'),
        iconSize: this.iconSize,
        tint: this.fallbackTint
      })
    }
  }
}

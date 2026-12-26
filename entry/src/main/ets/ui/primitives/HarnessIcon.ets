import { UiIcon } from '../IconControls';
import { HarnessKind, resolveHarnessKind } from './PrimitiveModels';

export { HarnessKind, resolveHarnessKind };

@Component
export struct HarnessIcon {
  @Prop harness: string = '';
  @Prop model: string = '';
  @Prop iconSize: number = 18;
  @Prop fallbackTint: Resource = $r('app.color.orca_muted');

  private kind(): HarnessKind {
    return resolveHarnessKind(this.harness, this.model);
  }

  build() {
    if (this.kind() === 'codex') {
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
      UiIcon({ glyph: $r('app.media.orca_harness_opencode'), iconSize: this.iconSize, tint: $r('app.color.orca_ink') })
    } else if (this.kind() === 'deveco') {
      UiIcon({ glyph: $r('app.media.orca_harness_deveco'), iconSize: this.iconSize, tint: $r('app.color.orca_brand_accent') })
    } else {
      UiIcon({
        glyph: $r('app.media.ui_terminal'),
        iconSize: this.iconSize,
        tint: this.fallbackTint
      })
    }
  }
}

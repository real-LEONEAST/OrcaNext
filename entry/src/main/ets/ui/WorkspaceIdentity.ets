import type { Repo } from '../rpc/RuntimeRpc';

@Component
export struct ProjectMark {
  @Prop repo?: Repo = undefined;
  @State private failedSource: string = '';

  private imageSource(): string {
    const src = this.repo?.repoIcon?.src ?? '';
    return this.repo?.repoIcon?.type === 'image' && src.length < 512000 &&
      /^data:image\/(?:png|jpeg|webp);base64,[A-Za-z0-9+/]+=*$/.test(src) ? src : '';
  }

  private label(): string {
    const icon = this.repo?.repoIcon;
    if (icon?.type === 'emoji' && icon.emoji?.trim()) {
      return icon.emoji;
    }
    if (icon?.type === 'letters' && icon.text?.trim()) {
      return Array.from(icon.text.trim()).slice(0, 2).join('');
    }
    return Array.from(this.repo?.displayName.trim() || '').slice(0, 1).join('').toUpperCase();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.imageSource() && this.failedSource !== this.imageSource()) {
        Image(this.imageSource()).width(26).height(26).objectFit(ImageFit.Cover)
          .onError(() => this.failedSource = this.imageSource())
      } else if (this.repo?.repoIcon?.type === 'lucide' || !this.label()) {
        SymbolGlyph($r('sys.symbol.folder')).fontSize(16).fontColor([$r('app.color.orca_accent')])
      } else {
        Text(this.label()).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_accent'))
          .maxLines(1)
      }
    }.width(26).height(26).borderRadius(6).clip(true).backgroundColor($r('app.color.orca_raised'))
      .accessibilityLevel('no')
  }
}

@Component
export struct HarnessMark {
  @Prop agent: string = '';

  build() {
    if (this.agent === 'codex') {
      Image($r('app.media.orca_harness_codex')).width(17).height(17).accessibilityLevel('no')
    } else if (this.agent === 'claude' || this.agent === 'claude-agent-teams') {
      Image($r('app.media.orca_harness_claude')).width(17).height(17).accessibilityLevel('no')
    } else {
      SymbolGlyph($r('sys.symbol.code_square')).fontSize(16).fontColor([$r('app.color.orca_accent')])
        .accessibilityLevel('no')
    }
  }
}

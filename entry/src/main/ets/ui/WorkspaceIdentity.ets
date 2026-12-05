import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { fromBase64 } from '../protocol/Bytes';
import type { Repo } from '../rpc/RuntimeRpc';

function projectGlyph(name: string): Resource {
  switch (name) {
    case 'Code2': return $r('app.media.repo_code_xml');
    case 'SquareTerminal': return $r('app.media.repo_square_terminal');
    case 'Bot': return $r('app.media.repo_bot');
    case 'Package': return $r('app.media.repo_package');
    case 'Database': return $r('app.media.repo_database');
    case 'Globe': return $r('app.media.repo_globe');
    case 'Server': return $r('app.media.repo_server');
    case 'Layers': return $r('app.media.repo_layers');
    case 'Box': return $r('app.media.repo_box');
    case 'Braces': return $r('app.media.repo_braces');
    case 'Briefcase': return $r('app.media.repo_briefcase');
    case 'Building2': return $r('app.media.repo_building_2');
    case 'Cpu': return $r('app.media.repo_cpu');
    case 'Gauge': return $r('app.media.repo_gauge');
    case 'Palette': return $r('app.media.repo_palette');
    case 'Rocket': return $r('app.media.repo_rocket');
    case 'Shapes': return $r('app.media.repo_shapes');
    case 'Sparkles': return $r('app.media.repo_sparkles');
    case 'Wrench': return $r('app.media.repo_wrench');
    default: return $r('app.media.repo_folder');
  }
}

@Component
export struct ProjectMark {
  @Prop @Watch('loadAvatar') repo?: Repo = undefined;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @State private avatar?: image.PixelMap = undefined;
  private avatarSource: string = '';
  private revision = 0;

  aboutToAppear(): void {
    this.loadAvatar();
  }

  aboutToDisappear(): void {
    this.revision++;
    this.avatarSource = '';
    this.releaseAvatar();
  }

  private releaseAvatar(): void {
    const previous = this.avatar;
    this.avatar = undefined;
    previous?.release().catch(() => {});
  }

  private async loadAvatar(): Promise<void> {
    const url = this.repo?.repoIcon?.type === 'image' ? this.repo.repoIcon.src ?? '' : '';
    if (url === this.avatarSource) {
      return;
    }
    this.avatarSource = url;
    const revision = ++this.revision;
    this.releaseAvatar();
    if (url.length > 400 * 1024 || !/^data:image\/(?:png|jpeg|webp|gif);base64,[A-Za-z0-9+/=\s]+$/i.test(url)) {
      return;
    }
    let source: image.ImageSource | undefined;
    try {
      const bytes = fromBase64(url.slice(url.indexOf(',') + 1).replace(/\s/g, ''));
      source = image.createImageSource(bytes.buffer as ArrayBuffer);
      const info = await source.getImageInfo();
      if (revision !== this.revision || !info.size.width || !info.size.height ||
        info.size.width > 4096 || info.size.height > 4096) {
        return;
      }
      const scale = Math.min(1, 78 / Math.max(info.size.width, info.size.height));
      const avatar = await source.createPixelMap({ desiredSize: {
        width: Math.max(1, Math.round(info.size.width * scale)),
        height: Math.max(1, Math.round(info.size.height * scale))
      } });
      if (revision === this.revision) {
        this.avatar = avatar;
      } else {
        await avatar.release();
      }
    } catch (_) {
      // Use the folder fallback when the host image cannot be decoded.
    } finally {
      await source?.release().catch(() => {});
    }
  }

  private badgeColor(): string {
    const hex = this.repo?.badgeColor?.trim().replace(/^#/, '') ?? '';
    if (/^[0-9a-f]{3}$/i.test(hex)) {
      return '#' + hex.split('').map(char => char + char).join('');
    }
    return /^[0-9a-f]{6}$/i.test(hex) ? '#' + hex : '#737373';
  }

  private letterColor(): string {
    const hex = this.badgeColor();
    const target = this.theme === 'dark' ? 255 : 0;
    return '#' + [1, 3, 5].map(offset => {
      const channel = Number.parseInt(hex.slice(offset, offset + 2), 16);
      return Math.round(channel * 0.35 + target * 0.65).toString(16).padStart(2, '0');
    }).join('');
  }

  private glyphTint(): drawing.ColorFilter {
    const hex = this.badgeColor();
    return drawing.ColorFilter.createBlendModeColorFilter({
      alpha: 255,
      red: Number.parseInt(hex.slice(1, 3), 16),
      green: Number.parseInt(hex.slice(3, 5), 16),
      blue: Number.parseInt(hex.slice(5, 7), 16)
    }, drawing.BlendMode.SRC_IN);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.avatar) {
        Image(this.avatar).width(26).height(26).objectFit(ImageFit.Cover)
      } else if (this.repo?.repoIcon?.type === 'emoji' && this.repo.repoIcon.emoji) {
        Text(this.repo.repoIcon.emoji).fontSize(20).maxLines(1)
      } else if (this.repo?.repoIcon?.type === 'letters' && this.repo.repoIcon.text) {
        Text(Array.from(this.repo.repoIcon.text).slice(0, 2).join('')).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor(this.letterColor()).maxLines(1)
      } else {
        Image(projectGlyph(this.repo?.repoIcon?.name ?? '')).width(20).height(20).colorFilter(this.glyphTint())
      }
    }.width(26).height(26).borderRadius(6).clip(true)
      .backgroundColor(this.repo?.repoIcon?.type === 'letters' ? '#33' + this.badgeColor().slice(1) : Color.Transparent)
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

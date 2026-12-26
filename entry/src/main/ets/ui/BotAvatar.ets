import { image } from '@kit.ImageKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import { fromBase64 } from '../protocol/Bytes';
import type { DesktopBot } from '../rpc/RuntimeRpc';
import { botAvatarAppearance, BotAvatarAppearance } from './models/BotAvatar';

const DEFAULT_AVATAR_SIZE = 38;
const AVATAR_ASSETS = 'bot-avatars/';

@Component
export struct BotAvatar {
  @Require @Prop @Watch('syncAvatar') bot: DesktopBot;
  @Require @Prop @Watch('syncAvatar') hostId: string;
  @Prop avatarSize: number = DEFAULT_AVATAR_SIZE;
  @Prop circular: boolean = false;
  service?: OrcaClientService;
  @State private appearance: BotAvatarAppearance = botAvatarAppearance({ id: '', name: '' }, '');
  @State private picture?: image.PixelMap = undefined;
  private pictureKey = '';
  private generation = 0;

  aboutToAppear(): void {
    this.syncAvatar();
  }

  aboutToDisappear(): void {
    this.generation++;
    this.pictureKey = '';
    this.releasePicture();
  }

  private releasePicture(): void {
    const picture = this.picture;
    this.picture = undefined;
    picture?.release().catch(() => {});
  }

  private syncAvatar(): void {
    const appearance = botAvatarAppearance(this.bot, this.hostId);
    this.appearance = appearance;
    const key = appearance.upload ? JSON.stringify([this.hostId, this.bot.id, appearance.upload]) : '';
    if (key === this.pictureKey) {
      return;
    }
    this.pictureKey = key;
    const generation = ++this.generation;
    this.releasePicture();
    if (key) {
      this.loadPicture(this.hostId, this.bot.id, appearance.upload, generation);
    }
  }

  private async loadPicture(hostId: string, botId: string, upload: string, generation: number): Promise<void> {
    let source: image.ImageSource | undefined;
    try {
      const png = await this.service?.rpcFor(hostId).readBotAvatar(botId, upload);
      if (!png || generation !== this.generation) {
        return;
      }
      const bytes = fromBase64(png);
      const header = new DataView(bytes.buffer as ArrayBuffer, bytes.byteOffset, bytes.byteLength);
      if (bytes.length < 24 || bytes.length > 2 * 1024 * 1024 ||
        header.getUint32(0) !== 0x89504e47 || header.getUint32(4) !== 0x0d0a1a0a ||
        header.getUint32(12) !== 0x49484452) {
        return;
      }
      const size = header.getUint32(16);
      if (!size || size > 2000 || size !== header.getUint32(20)) {
        return;
      }
      source = image.createImageSource(bytes.buffer as ArrayBuffer);
      const target = Math.min(size, Math.round(this.avatarSize) * 3);
      const picture = await source.createPixelMap({ desiredSize: { width: target, height: target } });
      if (generation === this.generation) {
        this.picture = picture;
      } else {
        await picture.release();
      }
    } catch {
      // Older hosts and broken uploads retain the bot's initial.
    } finally {
      if (generation === this.generation && !this.picture) {
        this.pictureKey = '';
      }
      await source?.release().catch(() => {});
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.picture) {
        Image(this.picture).width(this.avatarSize).height(this.avatarSize).objectFit(ImageFit.Cover)
      } else if (this.appearance.mascot) {
        if (this.appearance.dark) {
          Image($rawfile(AVATAR_ASSETS + this.appearance.mascot + '-rim.webp')).width(this.avatarSize).height(this.avatarSize)
        }
        if (this.appearance.outfit !== 'reviewer') {
          Image($rawfile(AVATAR_ASSETS + this.appearance.mascot + '.webp')).width(this.avatarSize).height(this.avatarSize)
        }
        if (this.appearance.outfit) {
          Image($rawfile(AVATAR_ASSETS + 'outfit-' + this.appearance.outfit + '.webp'))
            .width(5 * this.avatarSize).height(4 * this.avatarSize).objectFit(ImageFit.Fill)
            .position({ x: -this.appearance.outfitColumn * this.avatarSize, y: -this.appearance.outfitRow * this.avatarSize })
        }
      } else {
        Text(this.appearance.text)
          .fontSize(this.circular ? Math.round(this.avatarSize * 0.6) : Math.max(13, Math.round(this.avatarSize * 0.52)))
          .fontWeight(this.circular ? 600 : FontWeight.Medium).maxLines(1)
          .fontColor(this.circular ? $r('app.color.orca_secondary') : this.appearance.dark ? '#f8fafc' : '#263448')
      }
    }.width(this.avatarSize).height(this.avatarSize)
      .borderRadius(this.circular ? this.avatarSize / 2 : Math.max(7, Math.round(this.avatarSize * 0.24)))
      .clip(true)
      .backgroundColor(this.circular && !this.picture && !this.appearance.mascot
        ? $r('app.color.orca_raised') : this.appearance.color)
      .accessibilityLevel('no')
  }
}

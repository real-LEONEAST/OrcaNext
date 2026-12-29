import { image } from '@kit.ImageKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import { toBase64 } from '../protocol/Bytes';
import type { DesktopBot, RuntimeRpc } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { AVATAR_EDGE, AVATAR_PNG_BYTES } from '../storage/CachePolicy';
import { avatarPng, AvatarPng, AvatarTarget, botAvatars } from '../storage/BotAvatarCache';
import { pairingScope, snapshots } from '../storage/EncryptedSnapshotCache';
import { botAvatarAppearance, BotAvatarAppearance } from './models/BotAvatar';

const DEFAULT_AVATAR_SIZE = 38;
const AVATAR_ASSETS = 'bot-avatars/';

async function decodeAvatar(png: AvatarPng): Promise<image.PixelMap> {
  const source = image.createImageSource(png.bytes.buffer as ArrayBuffer);
  try {
    const edge = Math.min(png.size, AVATAR_EDGE);
    return await source.createPixelMap({ desiredSize: { width: edge, height: edge } });
  } finally {
    await source.release().catch(() => {});
  }
}

async function resizeAvatar(source: AvatarPng): Promise<string> {
  const pixels = await decodeAvatar(source);
  let packer: image.ImagePacker | undefined;
  try {
    packer = image.createImagePacker();
    const bytes = await packer.packToData(pixels, { format: 'image/png', quality: 100 });
    return bytes.byteLength <= AVATAR_PNG_BYTES ? toBase64(new Uint8Array(bytes)) : '';
  } catch {
    // A failed encoder produces no cache entry. The cell keeps its fallback avatar.
    return '';
  } finally {
    await packer?.release().catch(() => {});
    await pixels.release().catch(() => {});
  }
}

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
  private visible = false;
  private stopHosts?: () => void;
  private stopClear?: () => void;
  private rpc?: RuntimeRpc;
  private epoch = -1;
  private loading = false;
  private attempts = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.syncAvatar();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopWatching();
  }

  private stopWatching(): void {
    this.stopHosts?.();
    this.stopClear?.();
    this.stopHosts = undefined;
    this.stopClear = undefined;
    this.rpc = undefined;
    this.epoch = -1;
    this.attempts = 0;
    this.pictureKey = '';
    this.releasePicture();
  }

  private releasePicture(): void {
    this.generation++;
    this.loading = false;
    const picture = this.picture;
    this.picture = undefined;
    picture?.release().catch(() => {});
  }

  private syncAvatar(): void {
    this.appearance = botAvatarAppearance(this.bot, this.hostId);
    if (!this.visible || !this.appearance.upload || !this.hostId || !this.service) {
      this.stopWatching();
      return;
    }
    if (this.stopHosts) {
      this.hostChanged();
      return;
    }
    this.stopClear = snapshots.observeClear(host => {
      if (host === undefined || host === this.hostId) {
        this.attempts = 2;
        this.releasePicture();
      }
    });
    // observeHosts publishes immediately, including before the socket is ready.
    this.stopHosts = this.service.observeHosts(() => this.hostChanged());
  }

  private hostChanged(): void {
    const host = this.service?.getHostSnapshot(this.hostId);
    const identity = host?.state === ConnectionState.Failed || host?.fault?.action === 'pair' ?
      '' : pairingScope(host?.profile);
    const upload = this.appearance.upload;
    const key = identity && upload ? JSON.stringify([identity, this.hostId, this.bot.id, upload]) : '';
    let rpc: RuntimeRpc | undefined;
    if (key && host?.state === ConnectionState.Connected) {
      try {
        rpc = this.service?.rpcFor(this.hostId);
      } catch {
        // Remain subscribed while the host is being attached.
      }
    }
    const epoch = rpc?.connectionEpoch ?? -1;
    const changed = key !== this.pictureKey;
    if (!changed && this.picture) return;
    const same = !changed && this.rpc === rpc && this.epoch === epoch;
    // A ready publication may follow the first connected frame in the same
    // epoch. Allow one more attempt without retrying on every host update.
    if (same && (this.loading || !rpc || this.attempts >= 2)) return;
    this.attempts = same ? this.attempts + 1 : 1;
    this.rpc = rpc;
    this.epoch = epoch;
    this.pictureKey = key;
    this.releasePicture();
    if (key) {
      this.loading = true;
      this.loadPicture({ hostId: this.hostId, identity, botId: this.bot.id, upload }, rpc, this.generation);
    }
  }

  private async loadPicture(target: AvatarTarget, rpc: RuntimeRpc | undefined, generation: number): Promise<void> {
    try {
      let png = await botAvatars.read(target);
      if (generation !== this.generation) return;
      if (!png && rpc) png = await botAvatars.fetch(target, rpc, resizeAvatar);
      if (!png || generation !== this.generation) return;
      const source = avatarPng(png, true);
      if (!source) return;
      const picture = await decodeAvatar(source);
      if (generation === this.generation) {
        this.picture = picture;
      } else {
        await picture.release();
      }
    } catch {
      // Keep the fallback while waiting for the next ready signal.
    } finally {
      if (generation === this.generation) this.loading = false;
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

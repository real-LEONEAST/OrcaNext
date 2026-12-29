import { CACHE_AGE_MS, PHOTO_BYTES, PHOTO_MEMORY_LIMIT } from './CachePolicy';
import { digest, snapshots } from './EncryptedSnapshotCache';
import type { ChatDraftAttachment } from '../ui/models/AttachmentTransfer';
import { immutableChatAttachment } from '../ui/models/ChatImageReads';

interface SentPhoto {
  savedAt: number;
  data: string;
}

function keyPrefix(host: string, pairing: string, session: string): string {
  return digest(host) + '-p2-' + digest(JSON.stringify([pairing, session])) + '-';
}

function usable(photo?: SentPhoto): boolean {
  if (!photo || !Number.isSafeInteger(photo.savedAt)) return false;
  const age = Date.now() - photo.savedAt;
  return age >= 0 && age < CACHE_AGE_MS && typeof photo.data === 'string' && photo.data.length < PHOTO_BYTES &&
    /^data:image\/jpeg;base64,[a-z0-9+/]+=*$/i.test(photo.data);
}

// Only a bounded, re-encoded derivative of a verified upload can be reused.
// Never persist its picker URI, original, host path, or pending operation.
export class SentImagePreviews {
  private readonly recent = new Map<string, SentPhoto>();
  private revision = 0;

  private keep(name: string, photo: SentPhoto): void {
    this.recent.delete(name);
    this.recent.set(name, photo);
    if (this.recent.size > PHOTO_MEMORY_LIMIT) this.recent.delete(Array.from(this.recent.keys())[0]);
  }

  remember(host: string, pairing: string, session: string, items: ChatDraftAttachment[], committed: boolean): void {
    if (!pairing || !host || !session || !snapshots.isEnabled()) return;
    const revision = this.revision;
    const files = snapshots.files;
    items.forEach(item => {
      const path = item.transfer.uploaded?.path;
      if (!item.image || !item.thumbnail || !path || !immutableChatAttachment(path) ||
        item.transfer.phase !== 'ready') return;
      const name = keyPrefix(host, pairing, session) + digest(path);
      const photo: SentPhoto = { savedAt: Date.now(), data: item.thumbnail };
      if (!usable(photo)) return;
      this.keep(name, photo);
      if (committed) {
        files.run(async () => {
          await files.replace(name, JSON.stringify(photo), PHOTO_BYTES, () => revision === this.revision &&
            snapshots.isEnabled() && files === snapshots.files);
        }).catch(() => {});
      }
    });
  }

  async read(host: string, pairing: string, session: string, path: string, active: () => boolean): Promise<string> {
    if (!host || !pairing || !session || !immutableChatAttachment(path) || !active() || !snapshots.isEnabled()) return '';
    const key = keyPrefix(host, pairing, session) + digest(path);
    const cached = this.recent.get(key);
    if (cached && usable(cached)) {
      this.keep(key, cached);
      return cached.data;
    }
    const files = snapshots.files;
    const revision = this.revision;
    const valid = (): boolean => active() && revision === this.revision && snapshots.isEnabled() && files === snapshots.files;
    let result = '';
    await files.run(async () => {
      if (!valid()) return;
      const raw = await files.read(key, PHOTO_BYTES);
      if (!valid() || !raw) return;
      const photo = JSON.parse(raw) as SentPhoto;
      if (!usable(photo)) {
        await files.remove(key);
        return;
      }
      this.keep(key, photo);
      result = photo.data;
    }).catch(() => {});
    return valid() ? result : '';
  }

  clear(host: string = '', pairing: string = '', session: string = ''): void {
    this.revision++;
    const prefix = session ? keyPrefix(host, pairing, session) : host ? digest(host) + '-' : '';
    this.recent.forEach((_entry, name) => { if (name.startsWith(prefix)) this.recent.delete(name); });
    if (session) {
      const files = snapshots.files;
      files.run(() => files.clear(prefix)).catch(() => {});
    }
  }
}

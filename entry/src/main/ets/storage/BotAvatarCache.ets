import { fromBase64 } from '../protocol/Bytes';
import type { RuntimeRpc } from '../rpc/RuntimeRpc';
import { isAvatarUpload } from '../ui/models/BotAvatar';
import { AVATAR_EDGE, AVATAR_MEMORY_LIMIT, AVATAR_PNG_BYTES, AVATAR_UPLOAD_BYTES, CACHE_AGE_MS } from './CachePolicy';
import { digest, EncryptedSnapshotCache, snapshots } from './EncryptedSnapshotCache';

const RECORD_BYTES = Math.ceil(AVATAR_PNG_BYTES / 3) * 4 + 256;
const MAX_TRANSFERS = 4;

export interface AvatarTarget {
  hostId: string;
  identity: string;
  botId: string;
  upload: string;
}

interface Thumbnail {
  savedAt: number;
  png: string;
}

interface PendingAvatar {
  rpc: RuntimeRpc;
  epoch: number;
  result: Promise<string | undefined>;
}

export interface AvatarPng {
  bytes: Uint8Array;
  size: number;
}

// Validate before invoking the native decoder. Only its re-encoded, scaled
// output can enter the cache, never host-supplied chunks or trailing data.
export function avatarPng(png: string, thumbnail: boolean = false): AvatarPng | undefined {
  const limit = thumbnail ? AVATAR_PNG_BYTES : AVATAR_UPLOAD_BYTES;
  if (typeof png !== 'string' || png.length > Math.ceil(limit / 3) * 4 || !png.startsWith('iVBORw0KGgo')) {
    return undefined;
  }
  let bytes: Uint8Array;
  try {
    bytes = fromBase64(png);
  } catch {
    return undefined;
  }
  if (bytes.length < 57 || bytes.length > limit) return undefined;
  const header = new DataView(bytes.buffer as ArrayBuffer, bytes.byteOffset, bytes.byteLength);
  const size = header.getUint32(16);
  if (header.getUint32(0) !== 0x89504e47 || header.getUint32(4) !== 0x0d0a1a0a ||
    header.getUint32(8) !== 13 || header.getUint32(12) !== 0x49484452 ||
    !size || size > (thumbnail ? AVATAR_EDGE : 2000) || size !== header.getUint32(20)) return undefined;
  let data = false;
  for (let offset = 33; offset + 12 <= bytes.length;) {
    const length = header.getUint32(offset);
    const type = header.getUint32(offset + 4);
    offset += length + 12;
    if (offset > bytes.length || type === 0x49484452) return undefined;
    if (type === 0x49444154 && length > 0) data = true;
    if (type === 0x49454e44) {
      return data && !length && offset === bytes.length ? { bytes, size } : undefined;
    }
  }
  return undefined;
}

function validTime(savedAt: number): boolean {
  const age = Date.now() - savedAt;
  return Number.isSafeInteger(savedAt) && age >= 0 && age < CACHE_AGE_MS;
}

function avatarName(target: AvatarTarget): string {
  if (!target.identity || !target.hostId || !target.botId || !isAvatarUpload(target.upload)) return '';
  return digest(target.hostId) + '-a1-' + digest(JSON.stringify([target.identity, target.botId, target.upload]));
}

type ResizeAvatar = (source: AvatarPng) => Promise<string>;

export class BotAvatarCache {
  private readonly store: EncryptedSnapshotCache;
  private readonly memory = new Map<string, Thumbnail>();
  private readonly reading = new Map<string, Promise<string | undefined>>();
  private readonly fetching = new Map<string, PendingAvatar>();
  private transfers = 0;
  private readonly waiting: Array<() => void> = [];

  constructor(store: EncryptedSnapshotCache) {
    this.store = store;
    store.observeClear(hostId => {
      const prefix = hostId === undefined ? '' : digest(hostId) + '-';
      this.memory.forEach((_entry, name) => { if (name.startsWith(prefix)) this.memory.delete(name); });
      this.reading.forEach((_read, name) => { if (name.startsWith(prefix)) this.reading.delete(name); });
      this.fetching.forEach((_read, name) => { if (name.startsWith(prefix)) this.fetching.delete(name); });
    });
  }

  private keep(name: string, entry: Thumbnail): void {
    this.memory.delete(name);
    this.memory.set(name, entry);
    if (this.memory.size > AVATAR_MEMORY_LIMIT) this.memory.delete(Array.from(this.memory.keys())[0]);
  }

  // Bound the number of large sources held while native decoding is pending.
  // A queued cell joins by key instead of evicting an older in-flight request.
  private async acquire(): Promise<void> {
    if (this.transfers < MAX_TRANSFERS) {
      this.transfers++;
      return;
    }
    await new Promise<void>(resolve => { this.waiting.push(() => resolve()); });
  }

  private release(): void {
    const next = this.waiting.shift();
    if (next) next();
    else this.transfers--;
  }

  async peekAvatar(target: AvatarTarget): Promise<string | undefined> {
    const name = avatarName(target);
    const files = this.store.files;
    const generation = files.peekGeneration();
    if (!name || !this.store.isEnabled() || generation < 0 || !/^[0-9a-f]{64}$/.test(target.identity)) return undefined;
    const cached = this.memory.get(name);
    if (cached && validTime(cached.savedAt)) return cached.png;
    try {
      const text = await files.peek(name, RECORD_BYTES);
      if (!text || generation !== files.peekGeneration() || files !== this.store.files ||
        name !== avatarName(target) || this.memory.get(name) !== cached) return undefined;
      const entry = JSON.parse(text) as Thumbnail;
      return validTime(entry.savedAt) && avatarPng(entry.png, true) ? entry.png : undefined;
    } catch {
      return undefined;
    }
  }

  read(target: AvatarTarget): Promise<string | undefined> {
    const name = avatarName(target);
    if (!name || !this.store.isEnabled()) return Promise.resolve(undefined);
    const cached = this.memory.get(name);
    const files = this.store.files;
    if (cached && validTime(cached.savedAt)) {
      this.keep(name, cached);
      files.run(async () => { files.touch(name); }).catch(() => {});
      return Promise.resolve(cached.png);
    }
    this.memory.delete(name);
    const pending = this.reading.get(name);
    if (pending) return pending;
    let png: string | undefined;
    const result: Promise<string | undefined> = files.run(async () => {
      if (this.reading.get(name) !== result) return;
      const text = await files.read(name, RECORD_BYTES);
      if (!text || this.reading.get(name) !== result) return;
      const entry = JSON.parse(text) as Thumbnail;
      if (!entry || !validTime(entry.savedAt) || !avatarPng(entry.png, true)) {
        await files.remove(name);
        return;
      }
      this.keep(name, entry);
      files.touch(name);
      png = entry.png;
    }).then(() => this.reading.get(name) === result ? png : undefined).catch(() => undefined).finally(() => {
      if (this.reading.get(name) === result) this.reading.delete(name);
    });
    this.reading.set(name, result);
    return result;
  }

  // Shared conversion outlives a particular list cell. An epoch change, host
  // retirement, or preview clear fences all late network and encoder replies.
  fetch(target: AvatarTarget, rpc: RuntimeRpc, resize: ResizeAvatar): Promise<string | undefined> {
    const name = avatarName(target);
    if (!name) return Promise.resolve(undefined);
    const epoch = rpc.connectionEpoch;
    const pending = this.fetching.get(name);
    if (pending && pending.rpc === rpc && pending.epoch === epoch) return pending.result;
    const hostId = target.hostId;
    const identity = target.identity;
    const botId = target.botId;
    const upload = target.upload;
    const enabled = this.store.isEnabled();
    const current = (): boolean => this.fetching.get(name)?.result === result && rpc.connectionEpoch === epoch;
    const result: Promise<string | undefined> = this.acquire().then(async (): Promise<string | undefined> => {
      if (!current()) return undefined;
      const raw = await rpc.readBotAvatar(botId, upload, hostId, identity);
      if (!raw || !current()) return undefined;
      const source = avatarPng(raw);
      if (!source) return undefined;
      const png = await resize(source);
      if (!current() || !avatarPng(png, true)) return undefined;
      if (enabled && this.store.isEnabled()) {
        const files = this.store.files;
        const entry: Thumbnail = { savedAt: Date.now(), png };
        this.reading.delete(name);
        this.keep(name, entry);
        files.run(async () => {
          await files.replace(name, JSON.stringify(entry), RECORD_BYTES, () => this.memory.get(name) === entry);
        }).catch(() => {});
      }
      return png;
    }).catch(() => undefined).finally(() => {
      this.release();
      if (this.fetching.get(name)?.result === result) this.fetching.delete(name);
    });
    this.fetching.set(name, { rpc, epoch, result });
    return result;
  }
}

export const botAvatars = new BotAvatarCache(snapshots);

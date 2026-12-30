import { imageDataSource } from '../../rpc/ChatMedia';
import { botAttachmentFile } from '../../rpc/BotItemAttachments';
import { botFolderWorktreeTarget } from '../../rpc/BotRpc';
import type { RuntimeRpc } from '../../rpc/RuntimeRpc';

export const CHAT_IMAGE_CACHE_ENTRIES = 12;
export const CHAT_IMAGE_CACHE_BYTES = 32 * 1024 * 1024;
export const CHAT_IMAGE_CONCURRENCY = 2;
export const CHAT_IMAGE_SOURCE_MAX_CHARS = 4096;

export interface ChatImageIdentity {
  hostId: string;
  connectionEpoch: number;
  sessionId: string;
  worktreeId: string;
  source: string;
  allowOutsideWorktree?: boolean;
}

export interface ChatImageDecoded<P> {
  pixel: P;
  bytes: number;
  width: number;
  height: number;
}

export interface LocalChatPreview {
  preview: string;
  fallback?: () => Promise<string>;
}

export interface ChatImageSubscriber<P> {
  onLoaded: (pixel: P, width: number, height: number, original?: string) => void;
  onFailed: () => void;
  onInvalidated?: () => void;
  current?: () => boolean;
  reuseVisible?: boolean;
}

export interface ChatImageReadAdapter<P> {
  current?: (identity: ChatImageIdentity) => boolean;
  read: (identity: ChatImageIdentity, active: () => boolean) => Promise<string | LocalChatPreview>;
  decode: (data: string, active: () => boolean) => Promise<ChatImageDecoded<P> | undefined>;
  release: (pixel: P) => void;
  maxConcurrent?: number;
  maxEntries?: number;
  maxBytes?: number;
}

export class ChatImageTicket {
  private active: boolean = true;
  private readonly cancelAction: () => void;

  constructor(cancelAction: () => void) {
    this.cancelAction = cancelAction;
  }

  cancel(): void {
    if (this.active) {
      this.active = false;
      this.cancelAction();
    }
  }
}

class ChatImageSubscription<P> {
  readonly id: number;
  readonly listener: ChatImageSubscriber<P>;
  readonly pendingKey: string;
  canceled: boolean = false;
  pending?: ChatImagePending<P> = undefined;
  claim?: ChatImageClaim<P> = undefined;

  constructor(id: number, listener: ChatImageSubscriber<P>, pendingKey: string) {
    this.id = id;
    this.listener = listener;
    this.pendingKey = pendingKey;
  }
}

class ChatImagePending<P> {
  readonly key: string;
  readonly identity: ChatImageIdentity;
  readonly subscribers: Map<number, ChatImageSubscription<P>> = new Map<number, ChatImageSubscription<P>>();
  canceled: boolean = false;

  constructor(key: string, identity: ChatImageIdentity) {
    this.key = key;
    this.identity = identity;
  }
}

class ChatImageClaim<P> {
  readonly pixel: P;
  readonly bytes: number;
  readonly width: number;
  readonly height: number;
  users: number = 0;
  cached: boolean = false;
  released: boolean = false;
  readonly key: string;
  stamp: number = 0;

  constructor(key: string, decoded: ChatImageDecoded<P>) {
    this.key = key;
    this.pixel = decoded.pixel;
    this.bytes = decoded.bytes;
    this.width = decoded.width;
    this.height = decoded.height;
  }
}

export function chatImageKey(identity: ChatImageIdentity): string {
  return JSON.stringify([identity.hostId, identity.connectionEpoch, identity.sessionId, identity.worktreeId,
    identity.source, identity.allowOutsideWorktree === true]);
}

// Bot chat rows carry the raw folder id. RuntimeRpc adds the outer "id:" itself.
export function chatImageWorktreeId(worktreeId: string, botFolderWorkspaceId: string): string {
  const tree = worktreeId.startsWith('id:') ? worktreeId.slice(3) : worktreeId;
  const folder = botFolderWorktreeTarget(botFolderWorkspaceId).slice(3);
  return folder && (!tree || tree === folder.slice('folder:'.length)) ? folder : tree;
}

function browserScreenshot(path: string): boolean {
  const name = /\/orca-browser-screenshots\/[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}-screenshot\.png$/i.exec(path);
  if (!name) return false;
  const temp = path.slice(0, name.index);
  return /^[a-z]:\/(?:[^/]+\/)*(?:temp|tmp)$/i.test(temp) ||
    /^\/(?:private\/)?(?:tmp|var\/folders\/[^/]+\/[^/]+\/T)$/.test(temp);
}

export function allowedChatImageSource(source: string): boolean {
  if (typeof source !== 'string' || !source.length) {
    return false;
  }
  if (source.startsWith('data:')) {
    return imageDataSource(source) !== '';
  }
  if (source.length > CHAT_IMAGE_SOURCE_MAX_CHARS || /[\x00-\x1f\x7f-\x9f]/.test(source) || source.includes('://')) {
    return false;
  }
  const path = source.replace(/\\/g, '/');
  if (path.startsWith('//') || !/\.(png|jpe?g|gif|webp|avif|bmp|tiff?|heic|heif|ico)$/i.test(path)) {
    return false;
  }
  if (/(?:^|\/)agent-session-attachments(?:\/|$)/i.test(path)) {
    return path.split('/').includes('agent-session-attachments') && immutableChatAttachment(source);
  }
  const local = path.replace(/^[a-z]:\//i, '/');
  if (local.includes(':') || local.includes('//') || local.startsWith('~') || source.startsWith('\\') ||
    /%(?:2e|2f|5c|00)/i.test(local) || local.endsWith('/') || local.endsWith('.') ||
    local.split('/').some(part => part !== '.' && /[. ]$/.test(part))) {
    return false;
  }
  if (/(?:^|\/)orca-browser-screenshots(?:\/|$)/i.test(path)) {
    return browserScreenshot(path);
  }
  return true;
}

// Only a host image operation can delegate the absolute-path check to the host.
// Inline data and opaque attachment-store references use separate routes.
export async function readScopedChatImage(rpc: RuntimeRpc, worktree: string, source: string,
  active: () => boolean, allowOutsideWorktree: boolean = false): Promise<string> {
  if (!active() || !allowedChatImageSource(source)) {
    return '';
  }
  const worktreeId = chatImageWorktreeId(worktree, '');
  if (!source.startsWith('data:') && !immutableChatAttachment(source)) {
    if (!worktreeId) {
      return '';
    }
    const path = source.replace(/\\/g, '/');
    if (allowOutsideWorktree !== true && /^(?:[a-z]:)?\//i.test(path)) {
      const tree = await rpc.readWorktree(worktreeId);
      const root = tree.path.replace(/\\/g, '/').replace(/\/$/, '');
      if (!active() || tree.id !== worktreeId || !root || !path.startsWith(root + '/')) {
        return '';
      }
    }
  }
  const data = await rpc.readChatImage(worktreeId, source, active);
  return active() ? data : '';
}

export function allowedChatImageData(data: string): boolean {
  if (typeof data !== 'string' || !data.length) {
    return false;
  }
  return imageDataSource(data) !== '';
}

// Preserve the type of a legacy upload even in a sanitized history row without its path.
export function chatBlockType(kind: string, role: string, location: string): string {
  if (kind === 'imageRef' || (kind === 'attachment' && role === 'user' &&
    immutableChatAttachment(location) && allowedChatImageSource(location))) return 'image-ref';
  return kind;
}

export function immutableChatAttachment(source: string): boolean {
  return botAttachmentFile(source) !== undefined;
}

function safeFileNameCandidate(value: string): string {
  if (typeof value !== 'string') {
    return '';
  }
  const trimmed = value.trim();
  if (!trimmed || /^data:/i.test(trimmed) || /[\x00-\x1f\x7f]/.test(trimmed)) {
    return '';
  }
  const parts = trimmed.split(/[\\/]/);
  let name = (parts[parts.length - 1] ?? '').trim();
  if (!name || name === '.' || name === '..' || /^data:/i.test(name) || /base64,/i.test(name)) {
    return '';
  }
  if (/^[a-z][a-z0-9+.-]*:/i.test(name)) {
    return '';
  }
  if (name.length > 120) {
    name = name.slice(0, 120);
  }
  return name;
}

export function safeImageFileName(title: string, source: string): string {
  const named = safeFileNameCandidate(title);
  if (named) {
    return named;
  }
  return safeFileNameCandidate(source);
}

export class ChatImageReads<P> {
  private readonly adapter: ChatImageReadAdapter<P>;
  private readonly maxConcurrent: number;
  private readonly maxEntries: number;
  private readonly maxBytes: number;
  private readonly pending = new Map<string, ChatImagePending<P>>();
  private readonly cache = new Map<string, ChatImageClaim<P>>();
  private readonly liveClaims = new Set<ChatImageClaim<P>>();
  private readonly subscribers = new Set<ChatImageSubscription<P>>();
  private queue: ChatImagePending<P>[] = [];
  private running: number = 0;
  private cacheBytes: number = 0;
  private generation: number = 0;
  private clock: number = 0;
  private sequence: number = 0;

  constructor(options: ChatImageReadAdapter<P>) {
    this.adapter = options;
    const concurrent = options.maxConcurrent ?? CHAT_IMAGE_CONCURRENCY;
    this.maxConcurrent = concurrent > 0 ? concurrent : CHAT_IMAGE_CONCURRENCY;
    const entries = options.maxEntries ?? CHAT_IMAGE_CACHE_ENTRIES;
    this.maxEntries = entries > 0 ? entries : 0;
    const bytes = options.maxBytes ?? CHAT_IMAGE_CACHE_BYTES;
    this.maxBytes = bytes > 0 ? bytes : 0;
  }

  request(identity: ChatImageIdentity, online: boolean, visible: boolean,
    listener: ChatImageSubscriber<P>): ChatImageTicket {
    if (!online || !visible || !allowedChatImageSource(identity.source) ||
      (this.adapter.current && !this.adapter.current(identity)) || (listener.current && !listener.current())) {
      listener.onFailed();
      return new ChatImageTicket(() => {});
    }
    const key = chatImageKey(identity);
    const sub = new ChatImageSubscription<P>(++this.sequence, listener, key);
    this.subscribers.add(sub);
    // A tapped workspace image may borrow its still-visible thumbnail, never cache a mutable path.
    const cached = this.cache.get(key) ?? (listener.reuseVisible ?
      Array.from(this.liveClaims).find(claim => claim.key === key && claim.users > 0) : undefined);
    if (cached && !cached.released) {
      cached.stamp = ++this.clock;
      cached.users++;
      sub.claim = cached;
      listener.onLoaded(cached.pixel, cached.width, cached.height);
      return new ChatImageTicket(() => {
        this.cancelSubscription(sub);
      });
    }
    let load = this.pending.get(key);
    if (!load) {
      load = new ChatImagePending<P>(key, identity);
      this.pending.set(key, load);
      this.queue.push(load);
    }
    sub.pending = load;
    load.subscribers.set(sub.id, sub);
    this.pump();
    return new ChatImageTicket(() => {
      this.cancelSubscription(sub);
    });
  }

  // Only immutable neighbours can outlive a page. Leave room for the foreground preview.
  preheat(identity: ChatImageIdentity, current: () => boolean, maxPreviewBytes: number): ChatImageTicket | undefined {
    if (!immutableChatAttachment(identity.source) || this.maxEntries < 3 || this.maxBytes < 3 * maxPreviewBytes ||
      this.queue.length > 0 || !current()) return undefined;
    return this.request(identity, true, true, { current, onLoaded: () => {}, onFailed: () => {} });
  }

  invalidateStale(): void {
    for (const sub of Array.from(this.subscribers)) {
      if (!sub.canceled && sub.listener.current && !sub.listener.current()) {
        sub.listener.onInvalidated?.();
        this.cancelSubscription(sub);
      }
    }
  }

  clear(): void {
    this.generation++;
    // Detach all borrowed Image sources synchronously before releasing any remaining claim.
    const subscribers = Array.from(this.subscribers);
    for (const sub of subscribers) {
      if (!sub.canceled) sub.listener.onInvalidated?.();
    }
    for (const sub of subscribers) this.cancelSubscription(sub);
    this.pending.forEach((load: ChatImagePending<P>) => {
      load.canceled = true;
      load.subscribers.forEach((sub: ChatImageSubscription<P>, _id: number) => {
        sub.pending = undefined;
      });
      load.subscribers.clear();
    });
    this.pending.clear();
    this.queue = [];
    this.cache.clear();
    this.cacheBytes = 0;
    const claims = Array.from(this.liveClaims);
    for (const claim of claims) {
      this.releaseClaim(claim);
    }
  }

  private cancelSubscription(sub: ChatImageSubscription<P>): void {
    if (sub.canceled) {
      return;
    }
    sub.canceled = true;
    this.subscribers.delete(sub);
    const load = sub.pending;
    if (load && !load.canceled) {
      load.subscribers.delete(sub.id);
      if (load.subscribers.size === 0) {
        load.canceled = true;
        if (this.pending.get(sub.pendingKey) === load) {
          this.pending.delete(sub.pendingKey);
        }
        const index = this.queue.indexOf(load);
        if (index >= 0) {
          this.queue.splice(index, 1);
        }
      }
    }
    sub.pending = undefined;
    const claim = sub.claim;
    if (claim && !claim.released) {
      claim.users = Math.max(0, claim.users - 1);
      if (claim.users === 0 && !claim.cached) {
        this.releaseClaim(claim);
      }
    }
  }

  private pump(): void {
    while (this.running < this.maxConcurrent && this.queue.length > 0) {
      const next = this.queue.shift();
      if (!next) {
        break;
      }
      if (next.canceled || next.subscribers.size === 0 || this.pending.get(next.key) !== next) {
        continue;
      }
      this.running++;
      this.run(next).catch(() => {});
    }
  }

  private async run(load: ChatImagePending<P>): Promise<void> {
    const generation = this.generation;
    const active = (): boolean => !load.canceled && generation === this.generation &&
      (!this.adapter.current || this.adapter.current(load.identity)) &&
      Array.from(load.subscribers.values()).some(sub => !sub.listener.current || sub.listener.current());
    try {
      if (!active()) {
        return;
      }
      const source = await this.adapter.read(load.identity, active);
      if (!active()) {
        return;
      }
      let original = typeof source === 'string' ? source : undefined;
      const data = typeof source === 'string' ? source : source.preview;
      let decoded = allowedChatImageData(data) ? await this.adapter.decode(data, active).catch(() => undefined) : undefined;
      // A syntactically valid JPEG derivative can still fail native decoding.
      if (!decoded && typeof source !== 'string' && source.fallback && active()) {
        original = await source.fallback();
        if (active() && allowedChatImageData(original)) decoded = await this.adapter.decode(original, active);
      }
      if (!active()) {
        if (decoded) {
          this.releasePixel(decoded.pixel);
        }
        return;
      }
      if (!decoded) {
        this.fail(load);
        return;
      }
      // Pass through the just-read original only for this delivery. Never cache full-resolution bytes.
      this.deliver(load, decoded, original);
    } catch (_) {
      if (active()) {
        this.fail(load);
      }
    } finally {
      this.running = Math.max(0, this.running - 1);
      if (this.pending.get(load.key) === load) {
        this.pending.delete(load.key);
        for (const sub of Array.from(load.subscribers.values())) {
          sub.listener.onInvalidated?.();
          this.cancelSubscription(sub);
        }
      }
      this.pump();
    }
  }

  private deliver(load: ChatImagePending<P>, decoded: ChatImageDecoded<P>, original?: string): void {
    const claim = new ChatImageClaim<P>(load.key, decoded);
    this.liveClaims.add(claim);
    if (immutableChatAttachment(load.identity.source)) {
      this.placeCache(load.key, claim);
    }
    const subscribers = Array.from(load.subscribers.values());
    this.pending.delete(load.key);
    load.subscribers.clear();
    claim.users = subscribers.length;
    if (claim.users <= 0) {
      this.releaseClaim(claim);
      return;
    }
    for (const sub of subscribers) {
      sub.pending = undefined;
      sub.claim = claim;
    }
    for (const sub of subscribers) {
      if (!sub.canceled) {
        if (sub.listener.current && !sub.listener.current()) {
          sub.listener.onInvalidated?.();
          this.cancelSubscription(sub);
        } else {
          sub.listener.onLoaded(claim.pixel, claim.width, claim.height, original);
        }
      }
    }
  }

  private fail(load: ChatImagePending<P>): void {
    const subscribers = Array.from(load.subscribers.values());
    load.canceled = true;
    load.subscribers.clear();
    if (this.pending.get(load.key) === load) {
      this.pending.delete(load.key);
    }
    for (const sub of subscribers) {
      sub.pending = undefined;
      this.subscribers.delete(sub);
      if (!sub.canceled) {
        sub.listener.onFailed();
      }
    }
  }

  private placeCache(key: string, claim: ChatImageClaim<P>): boolean {
    if (this.maxEntries <= 0 || this.maxBytes <= 0 || claim.bytes > this.maxBytes) {
      return false;
    }
    while (this.cache.size >= this.maxEntries || this.cacheBytes + claim.bytes > this.maxBytes) {
      const victim = this.oldestCached();
      if (!victim) {
        return false;
      }
      this.cache.delete(victim.key);
      this.cacheBytes = Math.max(0, this.cacheBytes - victim.bytes);
      victim.cached = false;
      if (victim.users <= 0) {
        this.releaseClaim(victim);
      }
    }
    claim.cached = true;
    claim.stamp = ++this.clock;
    this.cache.set(key, claim);
    this.cacheBytes += claim.bytes;
    return true;
  }

  private oldestCached(): ChatImageClaim<P> | undefined {
    const entries: ChatImageClaim<P>[] = [];
    this.cache.forEach((claim: ChatImageClaim<P>) => {
      entries.push(claim);
    });
    if (!entries.length) {
      return undefined;
    }
    let oldest = entries[0];
    for (const claim of entries) {
      if (claim.stamp < oldest.stamp) {
        oldest = claim;
      }
    }
    return oldest;
  }

  private releaseClaim(claim: ChatImageClaim<P>): void {
    if (claim.released) {
      return;
    }
    claim.released = true;
    claim.cached = false;
    this.liveClaims.delete(claim);
    if (this.cache.get(claim.key) === claim) {
      this.cache.delete(claim.key);
      this.cacheBytes = Math.max(0, this.cacheBytes - claim.bytes);
    }
    this.releasePixel(claim.pixel);
  }

  private releasePixel(pixel: P): void {
    try {
      this.adapter.release(pixel);
    } catch (_) {
      // Releasing an already discarded bitmap must not break the queue.
    }
  }
}

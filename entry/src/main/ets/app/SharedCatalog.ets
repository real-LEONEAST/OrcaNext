import { RpcError } from '../rpc/RpcConnection';

export type CatalogCategory =
  'bots' | 'botConversations' | 'workspaces' | 'activeTasks' | 'tabSnapshot' | 'hostCapabilities';

export const CATALOG_IDLE_EVICT_MS = 10 * 60 * 1000;

export function catalogFreshMs(category: CatalogCategory): number {
  switch (category) {
    case 'bots': return 30000;
    case 'botConversations': return 15000;
    case 'workspaces': return 30000;
    case 'activeTasks': return 0;
    case 'tabSnapshot': return 0;
    case 'hostCapabilities': return Number.POSITIVE_INFINITY;
  }
}

export interface CatalogReadRequest {
  category: CatalogCategory;
  identity: string;
  hostId: string;
  epoch: number;
  scope: string;
  force?: boolean;
  freshMs?: number;
  currentEpoch?: () => number;
  currentIdentity?: () => string;
}

export interface CatalogStats {
  entries: number;
  inFlight: number;
  hits: number;
  coalesced: number;
  fetches: number;
  evictions: number;
  rejectedEpoch: number;
}

interface PendingCatalogRead {
  epoch: number;
  generation: number;
  promise: Promise<Object>;
}

// Per-controller counters only. Never include keys, titles, host ids or RPC payloads.
export interface PreviewStats {
  warmHits: number;
  snapshotHits: number;
  misses: number;
  discarded: number;
}

export class PreviewCounters {
  warmHits = 0;
  snapshotHits = 0;
  misses = 0;
  discarded = 0;

  stats(): PreviewStats {
    return { warmHits: this.warmHits, snapshotHits: this.snapshotHits,
      misses: this.misses, discarded: this.discarded };
  }
}

class CatalogEntry {
  readonly key: string;
  readonly category: CatalogCategory;
  readonly identity: string;
  readonly hostId: string;
  readonly scope: string;
  epoch: number;
  generation: number = 0;
  hasValue: boolean = false;
  value?: Object;
  fetchedAt: number = 0;
  lastAccessAt: number = 0;
  stale: boolean = true;
  observers: number = 0;
  inFlight?: PendingCatalogRead;

  constructor(key: string, category: CatalogCategory, identity: string, hostId: string, scope: string,
    epoch: number, now: number) {
    this.key = key;
    this.category = category;
    this.identity = identity;
    this.hostId = hostId;
    this.scope = scope;
    this.epoch = epoch;
    this.lastAccessAt = now;
  }
}

export function catalogEntryKey(category: CatalogCategory, identity: string, hostId: string, scope: string): string {
  return JSON.stringify([category, identity, hostId, scope]);
}

export class SharedCatalog {
  private readonly entries = new Map<string, CatalogEntry>();
  private readonly disabled = new Set<CatalogCategory>();
  private readonly now: () => number;
  private hits = 0;
  private coalesced = 0;
  private fetches = 0;
  private evictions = 0;
  private rejectedEpoch = 0;

  constructor(now: () => number = () => Date.now()) {
    this.now = now;
  }

  // Per-category fallback switch: disabling a category immediately falls back to direct RPC reads.
  setCategoryEnabled(category: CatalogCategory, enabled: boolean): void {
    if (enabled) {
      this.disabled.delete(category);
      return;
    }
    this.disabled.add(category);
    this.purgeCategory(category);
  }

  isCategoryEnabled(category: CatalogCategory): boolean {
    return !this.disabled.has(category);
  }

  disabledCategories(): CatalogCategory[] {
    return Array.from(this.disabled);
  }

  stats(): CatalogStats {
    let inFlight = 0;
    this.entries.forEach(entry => {
      if (entry.inFlight) {
        inFlight++;
      }
    });
    return {
      entries: this.entries.size,
      inFlight,
      hits: this.hits,
      coalesced: this.coalesced,
      fetches: this.fetches,
      evictions: this.evictions,
      rejectedEpoch: this.rejectedEpoch
    };
  }

  private validEpoch(epoch: number): boolean {
    return typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0;
  }

  private cloneResult<T>(value: T, clone?: (item: T) => T): T {
    return clone ? clone(value) : value;
  }

  private current(request: CatalogReadRequest): boolean {
    return this.isCategoryEnabled(request.category) && this.validEpoch(request.epoch) &&
      (!request.currentEpoch || request.currentEpoch() === request.epoch) &&
      (!request.currentIdentity || request.currentIdentity() === request.identity);
  }

  private entryFor(request: CatalogReadRequest, now: number): CatalogEntry {
    const key = catalogEntryKey(request.category, request.identity, request.hostId, request.scope);
    let entry = this.entries.get(key);
    if (!entry) {
      entry = new CatalogEntry(key, request.category, request.identity, request.hostId, request.scope,
        request.epoch, now);
      this.entries.set(key, entry);
    } else if (entry.epoch !== request.epoch) {
      // Connection epoch changed: retire stale values and previous in-flight reads immediately.
      entry.epoch = request.epoch;
      entry.generation++;
      entry.hasValue = false;
      entry.value = undefined;
      entry.stale = true;
      entry.inFlight = undefined;
    }
    entry.lastAccessAt = now;
    return entry;
  }

  // Direct workspace reads also seed this catalog. Share the same invalidation
  // boundary so a superseded direct response cannot repopulate a stale entry.
  guard(request: CatalogReadRequest): () => boolean {
    if (!this.current(request)) return () => false;
    const entry = this.entryFor(request, this.now());
    const generation = entry.generation;
    return () => this.current(request) && this.entries.get(entry.key) === entry &&
      entry.generation === generation && entry.epoch === request.epoch && entry.identity === request.identity;
  }

  // Preview consumers bind to one exact generation. Unlike a normal directory
  // read, even a freshly reconciled replacement must not satisfy an old ticket.
  async readFresh<T extends Object>(request: CatalogReadRequest, fetch: () => Promise<T>,
    clone?: (item: T) => T): Promise<T> {
    const valid = this.guard(request);
    if (!valid()) throw new RpcError('disconnected', 'Shared catalog read was superseded');
    const value = await this.read<T>(request, fetch, clone);
    if (!valid()) throw new RpcError('disconnected', 'Shared catalog read was superseded');
    return value;
  }

  read<T extends Object>(request: CatalogReadRequest, fetch: () => Promise<T>, clone?: (item: T) => T): Promise<T> {
    if (!this.isCategoryEnabled(request.category) || !this.validEpoch(request.epoch)) {
      this.fetches++;
      return fetch().then(value => this.cloneResult(value, clone));
    }
    const now = this.now();
    this.sweepIdle(now);
    const entry = this.entryFor(request, now);
    const key = entry.key;
    const startedGeneration = entry.generation;
    const deliver = (value: Object): T => {
      if (this.entries.get(key) === entry && entry.epoch === request.epoch && this.current(request)) {
        if (entry.generation === startedGeneration) return this.cloneResult(value as T, clone);
        // A reconciliation may have already completed while the old RPC was
        // still on the wire. Only its fresh replacement can satisfy this read.
        const replacement = this.lookup<T>(request, clone);
        if (replacement !== undefined) return replacement;
      }
      throw new RpcError('disconnected', 'Shared catalog read was superseded');
    };
    // Force skips a completed value and joins an equivalent RPC on the wire.
    // Mutations and stream gaps invalidate the generation and detach that RPC.
    const active = entry.inFlight;
    if (active && active.epoch === request.epoch && active.generation === entry.generation) {
      this.coalesced++;
      return active.promise.then(deliver);
    }
    const ttl = request.freshMs !== undefined ? request.freshMs : catalogFreshMs(request.category);
    const force = request.force === true;
    const fresh = entry.hasValue && !entry.stale && ttl > 0 &&
      (ttl === Number.POSITIVE_INFINITY || (now - entry.fetchedAt) < ttl);
    if (!force && fresh) {
      this.hits++;
      return Promise.resolve(entry.value as T).then(deliver);
    }
    const startedEpoch = request.epoch;
    const target = entry;
    this.fetches++;
    const promise: Promise<Object> = fetch().then((value: T): Object => {
      const liveEpoch = request.currentEpoch ? request.currentEpoch() : startedEpoch;
      const liveIdentity = request.currentIdentity ? request.currentIdentity() : request.identity;
      if (liveEpoch !== startedEpoch || target.epoch !== startedEpoch || liveIdentity !== request.identity ||
        this.entries.get(key) !== target) {
        this.rejectedEpoch++;
        throw new RpcError('disconnected', 'Shared catalog read was superseded');
      }
      const stored = this.cloneResult(value, clone);
      // Only commit to cache when no mutation/invalidation happened after this read began.
      if (target.epoch === startedEpoch && target.generation === startedGeneration &&
        this.isCategoryEnabled(request.category)) {
        const finishedAt = this.now();
        target.value = stored;
        target.hasValue = true;
        target.fetchedAt = finishedAt;
        target.lastAccessAt = finishedAt;
        target.stale = false;
      }
      return stored;
    }).finally(() => {
      if (target.inFlight?.promise === promise) {
        target.inFlight = undefined;
      }
    });
    target.inFlight = { epoch: startedEpoch, generation: startedGeneration, promise };
    return promise.then(deliver);
  }

  peek<T extends Object>(category: CatalogCategory, identity: string, hostId: string, epoch: number,
    scope: string, clone?: (item: T) => T, allowStale: boolean = false): T | undefined {
    return this.lookup<T>({ category, identity, hostId, epoch, scope }, clone, allowStale);
  }

  peekFresh<T extends Object>(request: CatalogReadRequest, clone?: (item: T) => T): T | undefined {
    return request.force ? undefined : this.lookup<T>(request, clone, false);
  }

  private lookup<T extends Object>(request: CatalogReadRequest, clone?: (item: T) => T,
    allowStale: boolean = false): T | undefined {
    if (!this.current(request)) {
      return undefined;
    }
    const now = this.now();
    this.sweepIdle(now);
    const key = catalogEntryKey(request.category, request.identity, request.hostId, request.scope);
    const entry = this.entries.get(key);
    if (!entry || !entry.hasValue || entry.epoch !== request.epoch) {
      return undefined;
    }
    const ttl = Math.min(catalogFreshMs(request.category), request.freshMs ?? Number.POSITIVE_INFINITY);
    const fresh = !entry.stale && ttl > 0 && (ttl === Number.POSITIVE_INFINITY || (now - entry.fetchedAt) < ttl);
    if (!allowStale && !fresh) {
      return undefined;
    }
    entry.lastAccessAt = now;
    return this.cloneResult(entry.value as T, clone);
  }

  seed<T extends Object>(category: CatalogCategory, identity: string, hostId: string, epoch: number,
    scope: string, value: T, clone?: (item: T) => T): void {
    if (!this.isCategoryEnabled(category) || !this.validEpoch(epoch)) {
      return;
    }
    const now = this.now();
    const key = catalogEntryKey(category, identity, hostId, scope);
    let entry = this.entries.get(key);
    if (!entry) {
      entry = new CatalogEntry(key, category, identity, hostId, scope, epoch, now);
      this.entries.set(key, entry);
    } else if (entry.epoch !== epoch) {
      entry.epoch = epoch;
      entry.generation++;
      entry.inFlight = undefined;
    }
    entry.value = this.cloneResult(value, clone);
    entry.hasValue = true;
    entry.fetchedAt = now;
    entry.lastAccessAt = now;
    entry.stale = false;
  }

  observe(category: CatalogCategory, identity: string, hostId: string, epoch: number, scope: string): () => void {
    const now = this.now();
    const key = catalogEntryKey(category, identity, hostId, scope);
    let entry = this.entries.get(key);
    if (!entry) {
      entry = new CatalogEntry(key, category, identity, hostId, scope, epoch, now);
      this.entries.set(key, entry);
    }
    entry.observers++;
    entry.lastAccessAt = now;
    let released = false;
    return () => {
      if (released) {
        return;
      }
      released = true;
      const current = this.entries.get(key);
      if (current && current === entry && current.observers > 0) {
        current.observers--;
        current.lastAccessAt = this.now();
      }
    };
  }

  hasObservers(hostId: string, category?: CatalogCategory, scope?: string): boolean {
    let found = false;
    this.entries.forEach(entry => {
      if (entry.hostId !== hostId) return;
      if (category && entry.category !== category) return;
      if (scope !== undefined && entry.scope !== scope) return;
      if (entry.observers > 0) found = true;
    });
    return found;
  }

  // Mark entries stale without erasing readable snapshots; bumpGeneration prevents pre-mutation reads from committing.
  invalidate(hostId: string, category?: CatalogCategory, scope?: string, bumpGeneration: boolean = true): void {
    this.entries.forEach(entry => {
      if (entry.hostId !== hostId) return;
      if (category && entry.category !== category) return;
      if (scope !== undefined && entry.scope !== scope) return;
      entry.stale = true;
      if (bumpGeneration) {
        entry.generation++;
        entry.inFlight = undefined;
      }
    });
  }

  // Bump generation while retaining readable snapshots so a live change during an in-flight read
  // cannot let the stale pre-change reply overwrite the cache or suppress the follow-up read.
  markStale(hostId: string, category?: CatalogCategory, scope?: string): void {
    this.invalidate(hostId, category, scope, true);
  }

  purgeCategory(category: CatalogCategory): void {
    const keys: string[] = [];
    this.entries.forEach((entry, key) => {
      if (entry.category === category) {
        entry.generation++;
        entry.inFlight = undefined;
        keys.push(key);
      }
    });
    keys.forEach(key => this.entries.delete(key));
  }

  purgeHost(hostId: string): void {
    const keys: string[] = [];
    this.entries.forEach((entry, key) => {
      if (entry.hostId === hostId) {
        entry.generation++;
        entry.inFlight = undefined;
        keys.push(key);
      }
    });
    keys.forEach(key => this.entries.delete(key));
  }

  purgeAll(): void {
    this.entries.forEach(entry => {
      entry.generation++;
      entry.inFlight = undefined;
    });
    this.entries.clear();
  }

  sweepIdle(now: number = this.now(), maxIdleMs: number = CATALOG_IDLE_EVICT_MS): number {
    const remove: string[] = [];
    this.entries.forEach((entry, key) => {
      if (entry.category === 'hostCapabilities') return;
      if (entry.observers === 0 && !entry.inFlight && (now - entry.lastAccessAt) >= maxIdleMs) {
        remove.push(key);
      }
    });
    remove.forEach(key => {
      this.entries.delete(key);
      this.evictions++;
    });
    return remove.length;
  }
}

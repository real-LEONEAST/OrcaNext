// One instance per client. The owner supplies current state and a single,
// bounded, side-effect-free RPC per request. This module never owns a socket.
export const MAX_PREFETCH_INFLIGHT = 2;
export const MAX_RELAY_INFLIGHT = 1;
export const MAX_LAN_INFLIGHT = 1;
export const MAX_PREFETCH_QUEUE = 12;
export const MAX_IDLE_BURST = 6;
export const WINDOW_MS = 2000;
export const MAX_WINDOW_BYTES = 512 * 1024;
export const FAILURE_COOLDOWN_MS = 30000;
export const MAX_RAM_ENTRIES = 16;
export const MAX_RAM_BYTES = 2 * 1024 * 1024;

export type PreloadCategory = 'directories' | 'avatars' | 'chatTail';
export type PreloadTransport = 'lan' | 'relay';

export interface PreloadKey {
  readonly pairingScope: string;
  readonly hostId: string;
  readonly rpcInstanceId: string;
  readonly connectionEpoch: number;
  readonly category: PreloadCategory;
  readonly resource: string;
  // The caller includes all filters, cursor, limit, versions and capability mode.
  readonly canonicalParams: string;
  readonly dataGen: number;
  readonly privacyGen: number;
}

export interface PreloadEnvironment extends PreloadKey {
  readonly foreground: boolean;
  readonly visible: boolean;
  readonly privacyAccepted: boolean;
  readonly unlocked: boolean;
  readonly snapshotsEnabled: boolean;
  readonly hostPaired: boolean;
  readonly hostStablyConnected: boolean;
  readonly hostProbing: boolean;
  readonly hostFastDialing: boolean;
  readonly hostBackingOff: boolean;
  readonly hostRateLimited: boolean;
  readonly retryNotBeforeMs?: number;
  readonly transport: PreloadTransport;
}

export interface PreloadResult {
  // Serialized, immutable projection. Absence means failure. Decode only into
  // a consumer-owned preview, never share a mutable timeline with the reader.
  readonly projection?: string;
  readonly bytes?: number;
  readonly retryNotBeforeMs?: number;
}

export interface PreloadRequest {
  readonly key: PreloadKey;
  readonly upperBoundBytes: number;
  readonly freshMs: number;
  readonly priority?: number;
  // Call valid() after any internal await. The RPC owns its actual timeout.
  readonly fetch: (valid: () => boolean) => Promise<PreloadResult>;
  // Only a current job that actually settled reports an outcome. Retired jobs
  // and requests never admitted to the queue leave the local preview alone.
  readonly onSettled?: (published: boolean) => void;
}

export interface PreloadOptions {
  enabled?: boolean;
  directories?: boolean;
  avatars?: boolean;
  chatTail?: boolean;
  lanInflight?: number;
}

export interface PreloadTicket {
  readonly ready: Promise<void>;
  // Call synchronously at the point of use, after awaiting ready.
  readonly adopt: () => string | undefined;
}

export interface PreloadStats {
  readonly queued: number;
  readonly inFlight: number;
  readonly lan: number;
  readonly relay: number;
  readonly windowBytes: number;
  readonly reservedBytes: number;
  readonly ramEntries: number;
  readonly ramBytes: number;
  readonly dispatched: number;
  readonly coalesced: number;
  readonly foregroundJoins: number;
  readonly dropped: number;
  readonly failures: number;
  readonly evictions: number;
}

type Snapshot = (key: PreloadKey) => PreloadEnvironment | undefined;

interface Preview {
  key: PreloadKey;
  serial: number;
  value: string;
  expires: number;
  bytes: number;
}

interface Charge {
  at: number;
  bytes: number;
}

class Job {
  readonly id: string;
  readonly serial: number;
  readonly request: PreloadRequest;
  readonly priority: number;
  readonly ready: Promise<void>;
  finish: () => void = () => {};
  foreground = false;

  constructor(id: string, serial: number, request: PreloadRequest) {
    this.id = id;
    this.serial = serial;
    this.request = request;
    this.priority = request.priority ?? 0;
    this.ready = new Promise<void>(resolve => {
      this.finish = resolve;
    });
  }
}

function keyOf(key: PreloadKey): string {
  return JSON.stringify([key.pairingScope, key.hostId, key.rpcInstanceId, key.connectionEpoch,
    key.category, key.resource, key.canonicalParams, key.dataGen, key.privacyGen]);
}

function gate(env: PreloadEnvironment): boolean {
  return env.foreground && env.visible && env.privacyAccepted && env.unlocked && env.snapshotsEnabled &&
    env.hostPaired && env.hostStablyConnected && !env.hostProbing && !env.hostFastDialing &&
    !env.hostBackingOff && !env.hostRateLimited && (env.retryNotBeforeMs ?? 0) <= Date.now() &&
    (env.transport === 'lan' || env.transport === 'relay');
}

export class PreloadCoordinator {
  private readonly snapshot: Snapshot;
  private readonly disabled = new Set<PreloadCategory>();
  private readonly lanLimit: number;
  private readonly queue: Job[] = [];
  private readonly jobs = new Map<string, Job>();
  private readonly previews = new Map<string, Preview>();
  private readonly cooldown = new Map<string, number>();
  private readonly charges: Charge[] = [];
  private active = false;
  private serial = 0;
  private draining = false;
  private wake = -1;
  private lan = 0;
  private relay = 0;
  private reserved = 0;
  private spent = 0;
  private ram = 0;
  private dispatched = 0;
  private coalesced = 0;
  private foregroundJoins = 0;
  private dropped = 0;
  private failures = 0;
  private evictions = 0;

  constructor(snapshot: Snapshot, options: PreloadOptions = {}) {
    this.snapshot = snapshot;
    this.active = options.enabled === true;
    this.lanLimit = options.lanInflight === 2 ? 2 : MAX_LAN_INFLIGHT;
    if (options.directories === false) this.disabled.add('directories');
    if (options.avatars === false) this.disabled.add('avatars');
    if (options.chatTail === false) this.disabled.add('chatTail');
  }

  get enabled(): boolean {
    return this.active;
  }

  set enabled(enabled: boolean) {
    this.active = enabled;
    if (!enabled) this.freezeAndCancelQueued();
  }

  setCategoryEnabled(category: PreloadCategory, enabled: boolean): void {
    if (enabled) {
      this.disabled.delete(category);
    } else {
      this.disabled.add(category);
      this.invalidate(key => key.category === category);
    }
  }

  // Call on gate changes, including short-lived transitions between RPCs.
  // The snapshot is also pulled at every admission, dispatch and use.
  refreshGate(): void {
    this.jobs.forEach(job => this.current(job));
    this.previews.forEach((preview, id) => this.validate(preview.key, id));
  }

  freezeAndCancelQueued(): void {
    this.invalidate(() => true);
  }

  invalidateHost(hostId?: string): void {
    this.invalidate(key => hostId === undefined || key.hostId === hostId);
  }

  clear(): void {
    this.freezeAndCancelQueued();
    this.cooldown.clear();
    // Keep real wire occupancy and recent bytes even across a cache clear.
  }

  onLowMemory(): void {
    this.clear();
  }

  // One call is one idle round. Unknown sizes are never admitted. Reserve
  // the supplied upper bound until settlement, even across window boundaries.
  enqueueIdle(requests: PreloadRequest[]): number {
    this.refreshGate();
    const now = Date.now();
    this.cooldown.forEach((until, id) => {
      if (until <= now) this.cooldown.delete(id);
    });
    let added = 0;
    for (const request of requests) {
      if (added >= MAX_IDLE_BURST) break;
      const key = request.key;
      const id = keyOf(key);
      if (!this.validate(key, id) || this.cooldown.has(id) ||
        !Number.isSafeInteger(request.upperBoundBytes) || request.upperBoundBytes <= 0 ||
        request.upperBoundBytes > MAX_WINDOW_BYTES || !(request.freshMs > 0)) {
        this.dropped++;
        continue;
      }
      if (this.jobs.has(id) || this.fresh(id)) {
        this.coalesced++;
        continue;
      }
      const priority = request.priority ?? 0;
      if (this.queue.length === MAX_PREFETCH_QUEUE) {
        const last = this.queue[this.queue.length - 1];
        if (last.priority >= priority) {
          this.dropped++;
          continue;
        }
        this.retire(last);
      }
      const job = new Job(id, ++this.serial, request);
      const before = this.queue.findIndex(other => other.priority < priority);
      this.queue.splice(before < 0 ? this.queue.length : before, 0, job);
      this.jobs.set(id, job);
      added++;
    }
    this.drain();
    return added;
  }

  // A miss is synchronous: the caller runs its own foreground read immediately.
  // A queued match is promoted to a user read and bypasses low-priority slots.
  // An already issued RPC keeps its original slot until it really settles.
  notifyUserInteraction(priorityKey?: PreloadKey): PreloadTicket | undefined {
    const id = priorityKey ? keyOf(priorityKey) : '';
    for (const job of this.queue.slice()) {
      if (job.id !== id) this.retire(job);
    }
    if (!priorityKey || !this.validate(priorityKey, id)) return undefined;
    const preview = this.fresh(id);
    if (preview) return this.ticket(id, preview.serial, Promise.resolve());
    const job = this.jobs.get(id);
    if (!job || !this.current(job)) return undefined;
    this.foregroundJoins++;
    if (job.foreground) return this.ticket(id, job.serial, job.ready);
    job.foreground = true;
    const index = this.queue.indexOf(job);
    if (index >= 0) {
      this.queue.splice(index, 1);
      this.stopWake();
      this.run(job);
    }
    return this.ticket(id, job.serial, job.ready);
  }

  peekFresh(key: PreloadKey): string | undefined {
    const id = keyOf(key);
    if (!this.validate(key, id)) return undefined;
    return this.fresh(id)?.value;
  }

  isCoolingDown(key: PreloadKey): boolean {
    return (this.cooldown.get(keyOf(key)) ?? 0) > Date.now();
  }

  stats(): PreloadStats {
    this.trimWindow();
    return {
      queued: this.queue.length, inFlight: this.lan + this.relay, lan: this.lan, relay: this.relay,
      windowBytes: this.spent, reservedBytes: this.reserved, ramEntries: this.previews.size, ramBytes: this.ram,
      dispatched: this.dispatched, coalesced: this.coalesced, foregroundJoins: this.foregroundJoins,
      dropped: this.dropped, failures: this.failures, evictions: this.evictions
    };
  }

  private ticket(id: string, serial: number, ready: Promise<void>): PreloadTicket {
    return {
      ready,
      adopt: (): string | undefined => {
        const preview = this.previews.get(id);
        if (!preview || preview.serial !== serial || !this.validate(preview.key, id)) return undefined;
        return this.fresh(id)?.value;
      }
    };
  }

  private validate(key: PreloadKey, id: string): PreloadEnvironment | undefined {
    if (!this.active || this.disabled.has(key.category)) return undefined;
    try {
      const env = this.snapshot(key);
      if (!env || !gate(env)) {
        this.freezeAndCancelQueued();
        return undefined;
      }
      if (key.pairingScope.trim() && key.hostId.trim() && key.rpcInstanceId.trim() &&
        Number.isSafeInteger(key.connectionEpoch) && key.connectionEpoch > 0 &&
        Number.isSafeInteger(key.dataGen) && Number.isSafeInteger(key.privacyGen) &&
        keyOf(key) === id && keyOf(env) === id) {
        return env;
      }
    } catch {
      this.freezeAndCancelQueued();
      return undefined;
    }
    const job = this.jobs.get(id);
    if (job) this.retire(job);
    this.removePreview(id);
    return undefined;
  }

  private current(job: Job): boolean {
    return this.jobs.get(job.id) === job && this.validate(job.request.key, job.id) !== undefined;
  }

  private retire(job: Job): void {
    this.jobs.delete(job.id);
    const index = this.queue.indexOf(job);
    if (index >= 0) this.queue.splice(index, 1);
    if (!this.queue.length) this.stopWake();
    this.dropped++;
    job.finish();
  }

  private invalidate(matches: (key: PreloadKey) => boolean): void {
    this.jobs.forEach(job => {
      if (matches(job.request.key)) this.retire(job);
    });
    this.previews.forEach((preview, id) => {
      if (matches(preview.key)) this.removePreview(id);
    });
  }

  private trimWindow(): void {
    const cutoff = Date.now() - WINDOW_MS;
    while (this.charges.length && this.charges[0].at <= cutoff) {
      this.spent -= this.charges[0].bytes;
      this.charges.shift();
    }
  }

  private stopWake(): void {
    if (this.wake !== -1) clearTimeout(this.wake);
    this.wake = -1;
  }

  private drain(): void {
    if (this.draining) return;
    this.draining = true;
    this.stopWake();
    this.trimWindow();
    try {
      for (const job of this.queue.slice()) {
        if (this.lan + this.relay >= MAX_PREFETCH_INFLIGHT) break;
        const index = this.queue.indexOf(job);
        if (index < 0) continue;
        const env = this.validate(job.request.key, job.id);
        if (!env) continue;
        if (env.transport === 'lan' ? this.lan >= this.lanLimit : this.relay >= MAX_RELAY_INFLIGHT) continue;
        if (this.spent + this.reserved + job.request.upperBoundBytes > MAX_WINDOW_BYTES) {
          if (this.charges.length && this.wake === -1) {
            this.wake = setTimeout(() => this.drain(), Math.max(1, this.charges[0].at + WINDOW_MS - Date.now()));
          }
          continue;
        }
        this.queue.splice(index, 1);
        if (env.transport === 'lan') this.lan++;
        else this.relay++;
        this.reserved += job.request.upperBoundBytes;
        this.dispatched++;
        this.run(job, env.transport);
      }
    } finally {
      this.draining = false;
    }
  }

  private async run(job: Job, slot?: PreloadTransport): Promise<void> {
    const request = job.request;
    let bytes = request.upperBoundBytes;
    try {
      const reply = await request.fetch(() => this.current(job));
      // Count the response even if it arrived after cancellation or was larger
      // than expected. A stale reply never creates a projection or a cooldown.
      if (reply.bytes !== undefined && Number.isSafeInteger(reply.bytes) && reply.bytes >= 0) bytes = reply.bytes;
      if (!this.current(job)) return;
      if (typeof reply.projection !== 'string' || (reply.retryNotBeforeMs ?? 0) > Date.now()) {
        this.fail(job, reply.retryNotBeforeMs);
        return;
      }
      this.publish(job, reply.projection);
    } catch (error) {
      if (this.current(job)) this.fail(job, (error as PreloadResult)?.retryNotBeforeMs);
    } finally {
      if (slot !== undefined) {
        if (slot === 'lan') this.lan--;
        else this.relay--;
        this.reserved -= request.upperBoundBytes;
        this.charges.push({ at: Date.now(), bytes });
        this.spent += bytes;
      }
      if (this.jobs.get(job.id) === job) {
        this.jobs.delete(job.id);
        try {
          request.onSettled?.(this.previews.get(job.id)?.serial === job.serial);
        } catch {
          // Optional consumers cannot interrupt ticket resolution or queue progress.
        }
      }
      job.finish();
      this.drain();
    }
  }

  private fail(job: Job, retryNotBeforeMs: number = 0): void {
    this.failures++;
    const deadline = Number.isFinite(retryNotBeforeMs) ? retryNotBeforeMs : 0;
    this.cooldown.set(job.id, Math.max(Date.now() + FAILURE_COOLDOWN_MS, deadline));
  }

  private publish(job: Job, value: string): void {
    if (!this.current(job)) return;
    const bytes = (job.id.length + value.length) * 2;
    if (bytes > MAX_RAM_BYTES) {
      this.dropped++;
      return;
    }
    this.removePreview(job.id);
    while (this.previews.size >= MAX_RAM_ENTRIES || this.ram + bytes > MAX_RAM_BYTES) {
      this.removePreview(Array.from(this.previews.keys())[0]);
      this.evictions++;
    }
    this.previews.set(job.id, {
      key: job.request.key, serial: job.serial, value, bytes, expires: Date.now() + job.request.freshMs
    });
    this.ram += bytes;
  }

  private fresh(id: string): Preview | undefined {
    const preview = this.previews.get(id);
    if (!preview) return undefined;
    if (preview.expires <= Date.now()) {
      this.removePreview(id);
      return undefined;
    }
    this.previews.delete(id);
    this.previews.set(id, preview);
    return preview;
  }

  private removePreview(id: string): void {
    const preview = this.previews.get(id);
    if (!preview) return;
    this.previews.delete(id);
    this.ram -= preview.bytes;
  }
}

import type { BotNeedsYou, RuntimeClientEvent, RuntimeRpc } from '../rpc/RuntimeRpc';
import type { SessionSubscription } from '../session/HostSession';

export interface BotItemCount {
  hostId: string;
  botId: string;
  count: number;
  updatedAt: number;
}

const FALLBACK_MS = 60000;
const RETRY_MS = 15000;

class CountWatch {
  readonly hostId: string;
  readonly botId: string;
  readonly epoch: number;
  readonly rpc: RuntimeRpc;
  stream?: SessionSubscription;
  timer = -1;
  dueAt = 0;
  reading = false;
  queued = false;
  revision = 0;
  serverAt = 0;

  constructor(hostId: string, botId: string, epoch: number, rpc: RuntimeRpc) {
    this.hostId = hostId;
    this.botId = botId;
    this.epoch = epoch;
    this.rpc = rpc;
  }
}

// Navigation keeps covered destinations alive. Only the foreground destination owns a stream.
export class BotItemCounts {
  private readonly last = new Map<string, BotItemCount>();
  private readonly publish: (value?: BotItemCount) => void;
  private active?: CountWatch;

  constructor(publish: (value?: BotItemCount) => void) {
    this.publish = publish;
  }

  sync(hostId: string, botId: string, epoch: number, rpc?: RuntimeRpc): void {
    const current = this.active;
    if (current && current.hostId === hostId && current.botId === botId &&
      current.epoch === epoch && current.rpc === rpc) {
      return;
    }
    this.stop();
    this.publish(this.last.get(JSON.stringify([hostId, botId])));
    if (!rpc) {
      return;
    }
    const watch = new CountWatch(hostId, botId, epoch, rpc);
    this.active = watch;
    try {
      watch.stream = rpc.subscribeClientEvents((event?: RuntimeClientEvent, error?: Error) => {
        if (this.active !== watch) {
          return;
        }
        if (error || event?.type === 'end') {
          watch.stream = undefined;
          this.refresh();
        } else if (event?.type === 'ready' && !watch.reading) {
          // The first list can finish before the server has installed the subscription.
          this.refresh();
        } else if (event?.type === 'botsChanged') {
          if (!event.needsYou || !this.accept(watch, event.needsYou)) {
            this.refresh();
          }
        }
      });
    } catch {
      // Older hosts can still provide a snapshot via bots.list.
    }
    this.refresh();
  }

  stop(): void {
    const watch = this.active;
    this.active = undefined;
    if (watch) {
      clearTimeout(watch.timer);
      watch.stream?.unsubscribe().catch(() => {});
    }
  }

  refresh(): void {
    const watch = this.active;
    if (!watch) {
      return;
    }
    if (watch.reading) {
      // A write or invalidation during a read needs one more snapshot after that read.
      watch.queued = true;
      return;
    }
    this.read(watch);
  }

  private async read(watch: CountWatch): Promise<void> {
    watch.reading = true;
    const revision = watch.revision;
    try {
      const listing = await watch.rpc.listBots();
      if (this.active === watch && watch.revision === revision && listing.needsYou) {
        this.accept(watch, { counts: listing.needsYou, at: listing.needsYouAt, staleInMs: listing.needsYouStaleInMs });
      }
    } catch {
      // An unsuccessful read says nothing about the last confirmed count.
    } finally {
      watch.reading = false;
      if (this.active === watch) {
        if (watch.queued) {
          watch.queued = false;
          this.refresh();
        } else if (watch.revision === revision && (!watch.dueAt || watch.dueAt > Date.now() + RETRY_MS)) {
          // Keep any earlier snooze deadline when a manual refresh fails.
          this.schedule(watch, RETRY_MS);
        }
      }
    }
  }

  private accept(watch: CountWatch, snapshot: BotNeedsYou): boolean {
    const counts = snapshot.counts;
    if (!counts || typeof counts !== 'object' || Array.isArray(counts)) {
      return false;
    }
    // A successful, sparse mapping omits owners with zero pending items.
    const count = counts[watch.botId] === undefined ? 0 : counts[watch.botId];
    if (!Number.isSafeInteger(count) || count < 0) {
      return false;
    }
    if (snapshot.at !== undefined && Number.isFinite(snapshot.at)) {
      if (snapshot.at < watch.serverAt) {
        return true;
      }
      watch.serverAt = snapshot.at;
    }
    watch.revision++;
    const value: BotItemCount = { hostId: watch.hostId, botId: watch.botId, count, updatedAt: Date.now() };
    this.last.set(JSON.stringify([watch.hostId, watch.botId]), value);
    this.publish(value);
    const stale = snapshot.staleInMs;
    this.schedule(watch, stale !== undefined && Number.isFinite(stale) ? Math.max(100, stale) : undefined);
    return true;
  }

  private schedule(watch: CountWatch, delay?: number): void {
    clearTimeout(watch.timer);
    watch.dueAt = 0;
    if (delay === undefined && watch.stream) {
      return;
    }
    const limit = watch.stream ? 2147483647 : FALLBACK_MS;
    const wait = Math.min(delay ?? FALLBACK_MS, limit);
    watch.dueAt = Date.now() + wait;
    watch.timer = setTimeout(() => {
      watch.dueAt = 0;
      if (this.active === watch) {
        this.refresh();
      }
    }, wait);
  }
}

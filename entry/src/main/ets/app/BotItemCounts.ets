import { BotNeedsYou, changedBotIds, RuntimeClientEvent, RuntimeRpc } from '../rpc/RuntimeRpc';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { pairingScope } from '../storage/EncryptedSnapshotCache';
import { EVENT_COALESCE_MS, nextFallbackDelay } from './HostEventRouter';
import type { HostSnapshot, OrcaClientService } from './OrcaClientService';

export interface BotItemCount {
  hostId: string;
  botId: string;
  count: number;
  updatedAt: number;
}

export type SharedNeedsYou = Record<string, Record<string, number>>;

// Both scopes use undefined for the whole host and [] for no Bots.
export interface BotSyncChange {
  hostId: string;
  epoch: number;
  version: number;
  itemBotIds?: string[];
  chatBotIds?: string[];
  agentListChanged: boolean;
  catalog: boolean;
}

const FALLBACK_MS = 60000;
const RETRY_MS = 15000;

class CountWatch {
  readonly hostId: string;
  readonly identity: string;
  readonly epoch: number;
  readonly rpc: RuntimeRpc;
  counts?: Record<string, number>;
  stale = true;
  paused = false;
  stream?: SessionSubscription;
  streamVersion = 0;
  ready = false;
  reconnect = -1;
  backoff = 1000;
  timer = -1;
  deferTimer = -1;
  dueAt = 0;
  reading = false;
  queued = false;
  deferred = false;
  revision = 0;
  serverAt = 0;
  lastEventReadAt = 0;
  consecutiveFailures = 0;

  constructor(hostId: string, identity: string, epoch: number, rpc: RuntimeRpc) {
    this.hostId = hostId;
    this.identity = identity;
    this.epoch = epoch;
    this.rpc = rpc;
  }
}

function affected(ids?: string[]): boolean {
  return ids === undefined || ids.length > 0;
}

export class BotItemCounts {
  private readonly watches = new Map<string, CountWatch>();
  private readonly publish?: (value?: BotItemCount) => void;
  private readonly publishHosts?: (counts: SharedNeedsYou, staleHosts: string[]) => void;
  private readonly invalidate?: (change: BotSyncChange) => void;
  private version = 0;
  private botId = '';

  constructor(publish?: (value?: BotItemCount) => void,
    publishHosts?: (counts: SharedNeedsYou, staleHosts: string[]) => void,
    invalidate?: (change: BotSyncChange) => void) {
    this.publish = publish;
    this.publishHosts = publishHosts;
    this.invalidate = invalidate;
  }

  syncHosts(hosts: HostSnapshot[], client: OrcaClientService, foreground: boolean = true): void {
    const keep = new Set<string>();
    let changed = false;
    for (const host of hosts) {
      if (host.state !== ConnectionState.Connected || host.fault?.action === 'pair') continue;
      const id = host.profile.hostId;
      const identity = pairingScope(host.profile);
      keep.add(id);
      let watch = this.watches.get(id);
      if (watch && (watch.epoch !== host.connectionEpoch || watch.identity !== identity)) {
        this.detach(watch);
        watch = undefined;
        changed = true;
      }
      if (!foreground) {
        if (watch && !watch.paused) {
          this.pause(watch);
          changed = true;
        }
        continue;
      }
      let rpc: RuntimeRpc;
      try {
        rpc = client.rpcFor(id);
      } catch {
        if (watch && !watch.paused) {
          this.pause(watch);
          changed = true;
        }
        continue;
      }
      if (!watch || watch.paused || watch.rpc !== rpc) {
        const resuming = !!watch;
        if (watch) this.detach(watch);
        const next = new CountWatch(id, identity, host.connectionEpoch, rpc);
        next.counts = watch?.counts;
        next.serverAt = watch?.serverAt ?? 0;
        this.start(next, resuming);
        if (resuming) this.notify(next);
        changed = true;
      }
    }
    this.watches.forEach(watch => {
      if (!keep.has(watch.hostId)) {
        this.detach(watch);
        changed = true;
      }
    });
    if (changed) this.publishMaps();
  }

  // Compatibility for a route that only consumes one selected Bot.
  sync(hostId: string, botId: string, epoch: number, rpc?: RuntimeRpc): void {
    const current = this.watches.get(hostId);
    if (current && current.epoch === epoch && current.rpc === rpc) {
      if (this.botId !== botId) {
        this.botId = botId;
        this.publishSelected(current);
      }
      return;
    }
    this.stop();
    this.botId = botId;
    this.publish?.();
    if (rpc) this.start(new CountWatch(hostId, '', epoch, rpc));
  }

  private publishSelected(watch: CountWatch): void {
    if (!this.botId) return;
    this.publish?.(watch.counts ? { hostId: watch.hostId, botId: this.botId,
      count: watch.counts[this.botId] ?? 0, updatedAt: Date.now() } : undefined);
  }

  private publishMaps(): void {
    if (!this.publishHosts) return;
    const counts: SharedNeedsYou = {};
    const stale: string[] = [];
    this.watches.forEach(watch => {
      if (watch.counts) counts[watch.hostId] = watch.counts;
      if (watch.stale) stale.push(watch.hostId);
    });
    this.publishHosts(counts, stale);
  }

  private start(watch: CountWatch, force: boolean = false): void {
    this.watches.set(watch.hostId, watch);
    this.read(watch, force);
    if (this.current(watch)) this.subscribe(watch);
  }

  private current(watch: CountWatch): boolean {
    return this.watches.get(watch.hostId) === watch;
  }

  private subscribe(watch: CountWatch): void {
    const version = ++watch.streamVersion;
    try {
      const stream = watch.rpc.subscribeClientEvents((event?: RuntimeClientEvent, error?: Error) => {
        if (!this.current(watch) || watch.streamVersion !== version) return;
        if (error || event?.type === 'end') {
          this.disconnected(watch);
        } else if (event?.type === 'ready') {
          watch.ready = true;
          watch.backoff = 1000;
          this.refresh(watch.hostId);
          this.notify(watch);
        } else if (event?.type === 'botsChanged' || event?.type === 'agentListChanged') {
          this.notify(watch, event);
        }
      });
      if (this.current(watch) && watch.streamVersion === version) watch.stream = stream;
      else stream.unsubscribe().catch(() => {});
    } catch {
      this.disconnected(watch);
    }
  }

  private disconnected(watch: CountWatch): void {
    watch.streamVersion++;
    watch.stream?.unsubscribe().catch(() => {});
    watch.stream = undefined;
    const wasReady = watch.ready;
    watch.ready = false;
    if (wasReady) {
      watch.stale = true;
      this.publishMaps();
      this.refresh(watch.hostId);
    }
    if (!this.current(watch)) return;
    watch.reconnect = setTimeout(() => {
      if (this.current(watch)) this.subscribe(watch);
    }, watch.backoff);
    watch.backoff = Math.min(watch.backoff * 2, FALLBACK_MS);
  }

  private notify(watch: CountWatch, event?: RuntimeClientEvent): void {
    const agents = event?.type === 'agentListChanged';
    const chatBotIds = event ? changedBotIds(event,
      ['bot', 'chats', 'status', 'workers', 'automations', 'threads', 'lookAround']) : undefined;
    const itemBotIds: string[] | undefined = agents ? [] : event ? changedBotIds(event, ['items', 'workers', 'bot']) : undefined;
    const catalog = !!event && !agents && affected(changedBotIds(event, ['bot', 'settings']));
    if (catalog) {
      watch.rpc.markCatalogStale?.('bots');
    }
    if (chatBotIds === undefined) {
      watch.rpc.markCatalogStale?.('botConversations');
    } else if (chatBotIds.length > 0) {
      for (const botId of chatBotIds) {
        watch.rpc.markCatalogStale?.('botConversations', 'tree:' + botId);
        watch.rpc.markCatalogStale?.('botConversations', 'chats:' + botId);
      }
    }
    if (agents) {
      watch.rpc.markCatalogStale?.('workspaces');
    }
    if (event && !agents && (!event.needsYou || !this.accept(watch, event.needsYou)) &&
      affected(changedBotIds(event, ['items', 'bot']))) {
      this.defer(watch);
    }
    if (agents || catalog || affected(itemBotIds) || affected(chatBotIds)) {
      this.invalidate?.({ hostId: watch.hostId, epoch: watch.epoch, version: ++this.version,
        itemBotIds, chatBotIds, catalog, agentListChanged: agents });
    }
  }

  private defer(watch: CountWatch): void {
    if (watch.reading) {
      watch.queued = true;
      return;
    }
    if (watch.deferred) {
      return;
    }
    watch.deferred = true;
    const elapsed = watch.lastEventReadAt > 0 ? Date.now() - watch.lastEventReadAt : EVENT_COALESCE_MS;
    if (elapsed >= EVENT_COALESCE_MS) {
      Promise.resolve().then(() => {
        if (this.current(watch) && watch.deferred) {
          watch.lastEventReadAt = Date.now();
          this.refresh(watch.hostId);
        }
      });
    } else {
      const wait = Math.max(10, EVENT_COALESCE_MS - elapsed);
      watch.deferTimer = setTimeout(() => {
        watch.deferTimer = -1;
        if (this.current(watch) && watch.deferred) {
          watch.lastEventReadAt = Date.now();
          this.refresh(watch.hostId);
        }
      }, wait);
    }
  }

  private detach(watch: CountWatch): void {
    this.watches.delete(watch.hostId);
    watch.rpc.invalidateCatalog?.('bots', watch.hostId + '|' + watch.identity);
    watch.streamVersion++;
    clearTimeout(watch.timer);
    clearTimeout(watch.deferTimer);
    clearTimeout(watch.reconnect);
    watch.stream?.unsubscribe().catch(() => {});
  }

  private pause(watch: CountWatch): void {
    this.detach(watch);
    const saved = new CountWatch(watch.hostId, watch.identity, watch.epoch, watch.rpc);
    saved.paused = true;
    saved.counts = watch.counts;
    saved.serverAt = watch.serverAt;
    this.watches.set(saved.hostId, saved);
  }

  stop(): void {
    this.watches.forEach(watch => this.detach(watch));
    this.botId = '';
    this.publishMaps();
  }

  refresh(hostId?: string): void {
    this.watches.forEach(watch => {
      if ((hostId && watch.hostId !== hostId) || watch.paused) return;
      watch.deferred = false;
      if (watch.deferTimer !== -1) {
        clearTimeout(watch.deferTimer);
        watch.deferTimer = -1;
      }
      if (watch.reading) watch.queued = true;
      else this.read(watch, true);
    });
  }

  private async read(watch: CountWatch, force: boolean = false): Promise<void> {
    watch.reading = true;
    const revision = watch.revision;
    try {
      const listing = await watch.rpc.listBots(force, watch.hostId + '|' + watch.identity);
      if (this.current(watch) && watch.revision === revision && listing.needsYou) {
        this.accept(watch, { counts: listing.needsYou, at: listing.needsYouAt, staleInMs: listing.needsYouStaleInMs });
      }
    } catch {
      // A failed read says nothing about the last confirmed count.
    } finally {
      watch.reading = false;
      if (this.current(watch)) {
        if (watch.revision === revision) {
          watch.stale = true;
          watch.consecutiveFailures++;
          const retryWait = nextFallbackDelay(watch.consecutiveFailures, RETRY_MS, FALLBACK_MS);
          this.publishMaps();
          if (!watch.dueAt || watch.dueAt > Date.now() + retryWait) this.schedule(watch, retryWait);
        }
        if (watch.queued) {
          watch.queued = false;
          const elapsed = watch.lastEventReadAt > 0 ? Date.now() - watch.lastEventReadAt : EVENT_COALESCE_MS;
          if (elapsed < EVENT_COALESCE_MS) {
            this.defer(watch);
          } else {
            watch.lastEventReadAt = Date.now();
            this.read(watch, true);
          }
        }
      }
    }
  }

  private accept(watch: CountWatch, snapshot: BotNeedsYou): boolean {
    const counts = snapshot.counts;
    if (!counts || typeof counts !== 'object' || Array.isArray(counts) ||
      Object.keys(counts).some(id => !Number.isSafeInteger(counts[id]) || counts[id] < 0)) return false;
    if (snapshot.at !== undefined) {
      if (!Number.isFinite(snapshot.at)) return false;
      if (snapshot.at < watch.serverAt) return true;
      watch.serverAt = snapshot.at;
    }
    watch.revision++;
    watch.stale = false;
    watch.consecutiveFailures = 0;
    watch.counts = counts;
    const stale = snapshot.staleInMs;
    this.schedule(watch, stale !== undefined && Number.isFinite(stale) ? Math.max(100, stale) : undefined);
    this.publishSelected(watch);
    this.publishMaps();
    return true;
  }

  private schedule(watch: CountWatch, delay?: number): void {
    clearTimeout(watch.timer);
    watch.dueAt = 0;
    if (delay === undefined && watch.ready) return;
    const wait = Math.min(delay ?? FALLBACK_MS, watch.ready ? 2147483647 : FALLBACK_MS);
    watch.dueAt = Date.now() + wait;
    watch.timer = setTimeout(() => {
      if (!this.current(watch)) return;
      watch.dueAt = 0;
      this.refresh(watch.hostId);
      if (!watch.ready || delay !== undefined) this.notify(watch);
    }, wait);
  }
}

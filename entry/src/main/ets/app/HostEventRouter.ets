import type { BotSyncChange } from './BotItemCounts';
import type { SharedCatalog } from './SharedCatalog';

export const EVENT_COALESCE_MS = 120;
export const HOME_BOT_AUTO_REFRESH_MS = 3000;
export const FALLBACK_RETRY_BASE_MS = 15000;
export const FALLBACK_RETRY_MAX_MS = 60000;

export type HostInvalidationReason = 'pairing' | 'removed' | 'epoch' | 'gap' | 'changed' | 'deleted' | 'clear';
export type HostInvalidationListener = (hostId: string | undefined, reason: HostInvalidationReason) => void;

export interface RoutedHostChange {
  hostId: string;
  epoch: number;
  version: number;
  itemBotIds?: string[];
  chatBotIds?: string[];
  agentListChanged: boolean;
  catalog: boolean;
  streamGap: boolean;
}

class PendingHostSlot {
  readonly hostId: string;
  epoch: number;
  version: number = 0;
  // undefined means whole host is affected; [] means none.
  itemBotIds?: string[] = [];
  chatBotIds?: string[] = [];
  agentListChanged: boolean = false;
  catalog: boolean = false;
  streamGap: boolean = false;
  hasPending: boolean = false;
  inFlight: boolean = false;
  followUpNeeded: boolean = false;
  timer: number = -1;
  lastHomeAutoRefreshAt: number = 0;

  constructor(hostId: string, epoch: number) {
    this.hostId = hostId;
    this.epoch = epoch;
  }

  merge(change: BotSyncChange, streamGap: boolean): void {
    if (this.epoch !== change.epoch) {
      this.reset(change.epoch);
    }
    this.version = Math.max(this.version, change.version);
    this.agentListChanged = this.agentListChanged || change.agentListChanged;
    this.catalog = this.catalog || change.catalog;
    this.streamGap = this.streamGap || streamGap;
    this.itemBotIds = mergeBotIdScope(this.itemBotIds, change.itemBotIds);
    this.chatBotIds = mergeBotIdScope(this.chatBotIds, change.chatBotIds);
    this.hasPending = true;
  }

  take(): RoutedHostChange {
    const out: RoutedHostChange = {
      hostId: this.hostId,
      epoch: this.epoch,
      version: this.version,
      itemBotIds: this.itemBotIds ? this.itemBotIds.slice() : undefined,
      chatBotIds: this.chatBotIds ? this.chatBotIds.slice() : undefined,
      agentListChanged: this.agentListChanged,
      catalog: this.catalog,
      streamGap: this.streamGap
    };
    this.itemBotIds = [];
    this.chatBotIds = [];
    this.agentListChanged = false;
    this.catalog = false;
    this.streamGap = false;
    this.hasPending = false;
    return out;
  }

  reset(epoch: number): void {
    this.epoch = epoch;
    this.itemBotIds = [];
    this.chatBotIds = [];
    this.agentListChanged = false;
    this.catalog = false;
    this.streamGap = false;
    this.hasPending = false;
    this.inFlight = false;
    this.followUpNeeded = false;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}

export function mergeBotIdScope(left?: string[], right?: string[]): string[] | undefined {
  if (left === undefined || right === undefined) {
    return undefined;
  }
  if (!left.length) return right.slice();
  if (!right.length) return left.slice();
  const merged = new Set<string>(left);
  right.forEach(id => merged.add(id));
  return Array.from(merged);
}

export function nextFallbackDelay(consecutiveFailures: number, baseMs: number = FALLBACK_RETRY_BASE_MS,
  maxMs: number = FALLBACK_RETRY_MAX_MS): number {
  if (consecutiveFailures <= 1) {
    return baseMs;
  }
  const factor = Math.pow(2, Math.min(6, consecutiveFailures - 1));
  return Math.min(maxMs, Math.round(baseMs * factor));
}

export class HostEventRouter {
  private readonly slots = new Map<string, PendingHostSlot>();
  private readonly invalidations = new Set<HostInvalidationListener>();
  private readonly catalog?: SharedCatalog;
  private readonly dispatch: (change: RoutedHostChange) => void;
  private readonly coalesceMs: number;
  private readonly homeAutoRefreshMs: number;
  private readonly now: () => number;
  private visible: boolean = true;

  constructor(dispatch: (change: RoutedHostChange) => void, catalog?: SharedCatalog,
    coalesceMs: number = EVENT_COALESCE_MS, homeAutoRefreshMs: number = HOME_BOT_AUTO_REFRESH_MS,
    now: () => number = () => Date.now()) {
    this.dispatch = dispatch;
    this.catalog = catalog;
    this.coalesceMs = Math.max(0, coalesceMs);
    this.homeAutoRefreshMs = Math.max(0, homeAutoRefreshMs);
    this.now = now;
  }

  observeInvalidation(listener: HostInvalidationListener): () => void {
    this.invalidations.add(listener);
    return () => {
      this.invalidations.delete(listener);
    };
  }

  // Pairing replacements, local deletes and explicit clears can precede (or
  // never produce) a stream event. undefined denotes an application-wide clear.
  invalidate(hostId: string | undefined, reason: HostInvalidationReason): void {
    this.invalidations.forEach(listener => {
      try {
        listener(hostId, reason);
      } catch {
        // An optional preview consumer must never interrupt reconciliation.
      }
    });
  }

  setVisible(visible: boolean): void {
    if (this.visible === visible) {
      return;
    }
    this.visible = visible;
    if (!visible) {
      this.slots.forEach(slot => {
        if (slot.timer !== -1) {
          clearTimeout(slot.timer);
          slot.timer = -1;
        }
      });
      return;
    }
    // Flush any changes that arrived while hidden as a single coalesced reconciliation per host.
    this.slots.forEach(slot => {
      if (slot.hasPending && !slot.inFlight) {
        this.flushSlot(slot);
      }
    });
  }

  onChange(change: BotSyncChange, streamGap: boolean = false): void {
    this.markCatalogForChange(change, streamGap);
    this.invalidate(change.hostId, streamGap ? 'gap' : 'changed');
    let slot = this.slots.get(change.hostId);
    if (!slot) {
      slot = new PendingHostSlot(change.hostId, change.epoch);
      this.slots.set(change.hostId, slot);
    } else if (slot.epoch !== change.epoch) {
      this.invalidate(change.hostId, 'epoch');
    }
    slot.merge(change, streamGap);
    if (!this.visible) {
      // Hidden page or background: mark stale only, never start eager network reads.
      return;
    }
    if (slot.inFlight) {
      // At most one follow-up reconciliation read will run after the current request settles.
      slot.followUpNeeded = true;
      return;
    }
    if (this.coalesceMs === 0) {
      this.flushSlot(slot);
      return;
    }
    if (slot.timer === -1) {
      const target = slot;
      slot.timer = setTimeout(() => {
        target.timer = -1;
        if (this.slots.get(target.hostId) === target && this.visible && target.hasPending && !target.inFlight) {
          this.flushSlot(target);
        }
      }, this.coalesceMs);
    }
  }

  onStreamGap(hostId: string, epoch: number, version: number): void {
    this.onChange({
      hostId,
      epoch,
      version,
      itemBotIds: undefined,
      chatBotIds: undefined,
      agentListChanged: true,
      catalog: true
    }, true);
  }

  beginRefresh(hostId: string, epoch: number): void {
    let slot = this.slots.get(hostId);
    if (!slot) {
      slot = new PendingHostSlot(hostId, epoch);
      this.slots.set(hostId, slot);
    } else if (slot.epoch !== epoch) {
      this.invalidate(hostId, 'epoch');
      slot.reset(epoch);
    }
    slot.inFlight = true;
  }

  endRefresh(hostId: string, epoch: number): void {
    const slot = this.slots.get(hostId);
    if (!slot || slot.epoch !== epoch) {
      return;
    }
    slot.inFlight = false;
    if (slot.followUpNeeded && slot.hasPending && this.visible) {
      slot.followUpNeeded = false;
      this.flushSlot(slot);
    } else {
      slot.followUpNeeded = false;
    }
  }

  canAutoRefreshHomeBots(hostId: string, manual: boolean = false): boolean {
    if (manual) {
      return true;
    }
    const now = this.now();
    const slot = this.slots.get(hostId);
    if (!slot) {
      return true;
    }
    if (slot.lastHomeAutoRefreshAt > 0 && (now - slot.lastHomeAutoRefreshAt) < this.homeAutoRefreshMs) {
      return false;
    }
    slot.lastHomeAutoRefreshAt = now;
    return true;
  }

  recordHomeAutoRefresh(hostId: string, epoch: number): void {
    let slot = this.slots.get(hostId);
    if (!slot) {
      slot = new PendingHostSlot(hostId, epoch);
      this.slots.set(hostId, slot);
    } else if (slot.epoch !== epoch) {
      this.invalidate(hostId, 'epoch');
    }
    slot.lastHomeAutoRefreshAt = this.now();
  }

  dropHost(hostId: string): void {
    this.invalidate(hostId, 'removed');
    const slot = this.slots.get(hostId);
    if (!slot) return;
    if (slot.timer !== -1) {
      clearTimeout(slot.timer);
      slot.timer = -1;
    }
    this.slots.delete(hostId);
  }

  stop(): void {
    this.invalidate(undefined, 'clear');
    this.invalidations.clear();
    this.slots.forEach(slot => {
      if (slot.timer !== -1) {
        clearTimeout(slot.timer);
        slot.timer = -1;
      }
    });
    this.slots.clear();
  }

  private flushSlot(slot: PendingHostSlot): void {
    if (slot.timer !== -1) {
      clearTimeout(slot.timer);
      slot.timer = -1;
    }
    if (!slot.hasPending) {
      return;
    }
    const next = slot.take();
    this.dispatch(next);
  }

  private markCatalogForChange(change: BotSyncChange, streamGap: boolean): void {
    if (!this.catalog) {
      return;
    }
    if (streamGap || change.catalog) {
      this.catalog.markStale(change.hostId, 'bots');
    }
    if (streamGap || change.chatBotIds === undefined) {
      this.catalog.markStale(change.hostId, 'botConversations');
    } else if (change.chatBotIds.length > 0) {
      for (const botId of change.chatBotIds) {
        this.catalog.markStale(change.hostId, 'botConversations', 'tree:' + botId);
        this.catalog.markStale(change.hostId, 'botConversations', 'chats:' + botId);
      }
    }
    if (streamGap || change.agentListChanged) {
      this.catalog.markStale(change.hostId, 'workspaces');
    }
  }
}

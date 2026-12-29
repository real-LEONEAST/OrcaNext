import { BotItemEvents, isBotItemUnread, itemEventNumber } from '../rpc/BotRpc';
import { CACHE_AGE_MS } from './CachePolicy';
import { snapshotKind, snapshots } from './EncryptedSnapshotCache';

export const BOT_ITEM_READ_LIMIT = 500;
export const BOT_ITEM_READ_AGE_MS = CACHE_AGE_MS;

export interface BotItemReadEntry {
  botId: string;
  uid: string;
  eventNum: number;
  updatedAt: number;
}

interface ScopedItemRead {
  identity: string;
  hostId: string;
  botId: string;
  uid: string;
  eventNum: number;
  updatedAt: number;
}

function readKey(identity: string, hostId: string, botId: string, uid: string): string {
  return JSON.stringify([identity, hostId, botId, uid]);
}

function hostIdentityKey(hostId: string, identity: string): string {
  return JSON.stringify([hostId, identity]);
}

export function itemOthersEventNumber(item: BotItemEvents): number {
  const event = item.othersLastEventId === undefined ? item.lastEventId : item.othersLastEventId;
  return itemEventNumber(event ?? '');
}

// Bounded local per-item read receipts keyed by (pairingIdentity, hostId, botId, itemUid).
// Cross-device boundary: there is no per-item read RPC on the host; viewing one item records
// its latest others-event position locally without advancing the shared Bot seenEventId cursor.
export class BotItemReadStore {
  private readonly records = new Map<string, ScopedItemRead>();
  private readonly hydrated = new Set<string>();
  private readonly now: () => number;
  private readonly limit: number;
  private readonly maxAgeMs: number;
  private readonly persistEnabled: boolean;

  constructor(now: () => number = () => Date.now(), limit: number = BOT_ITEM_READ_LIMIT,
    maxAgeMs: number = BOT_ITEM_READ_AGE_MS, persistEnabled: boolean = true) {
    this.now = now;
    this.limit = Math.max(1, limit);
    this.maxAgeMs = Math.max(1000, maxAgeMs);
    this.persistEnabled = persistEnabled;
  }

  async hydrate(hostId: string, identity: string): Promise<boolean> {
    if (!hostId || !identity || !this.persistEnabled) {
      return false;
    }
    const scopeKey = hostIdentityKey(hostId, identity);
    if (this.hydrated.has(scopeKey)) {
      return false;
    }
    this.hydrated.add(scopeKey);
    try {
      const page = await snapshots.read(hostId, snapshotKind('itemReads', identity));
      const entries = page?.payload.itemReads;
      if (!Array.isArray(entries) || !entries.length) {
        return false;
      }
      const now = this.now();
      let changed = false;
      for (const entry of entries) {
        if (!entry || typeof entry.botId !== 'string' || !entry.botId ||
          typeof entry.uid !== 'string' || !entry.uid ||
          !Number.isSafeInteger(entry.eventNum) || entry.eventNum <= 0 ||
          !Number.isFinite(entry.updatedAt) || (now - entry.updatedAt) > this.maxAgeMs) {
          continue;
        }
        const key = readKey(identity, hostId, entry.botId, entry.uid);
        const prior = this.records.get(key);
        if (!prior || entry.eventNum > prior.eventNum) {
          this.records.set(key, {
            identity, hostId, botId: entry.botId, uid: entry.uid,
            eventNum: entry.eventNum, updatedAt: entry.updatedAt
          });
          changed = true;
        }
      }
      this.prune(now);
      return changed;
    } catch {
      return false;
    }
  }

  recordViewed(identity: string, hostId: string, botId: string, uid: string,
    othersLastEventId?: string, lastEventId?: string): boolean {
    if (!identity || !hostId || !botId || !uid) {
      return false;
    }
    const eventNum = itemOthersEventNumber({ othersLastEventId, lastEventId });
    if (eventNum <= 0) {
      return false;
    }
    const now = this.now();
    this.prune(now);
    const key = readKey(identity, hostId, botId, uid);
    const prior = this.records.get(key);
    if (prior && prior.eventNum >= eventNum) {
      prior.updatedAt = now;
      return false;
    }
    this.records.set(key, { identity, hostId, botId, uid, eventNum, updatedAt: now });
    this.prune(now);
    this.persistHostIdentity(hostId, identity);
    return true;
  }

  seenEventNumber(identity: string, hostId: string, botId: string, uid: string): number {
    if (!identity || !hostId || !botId || !uid) {
      return 0;
    }
    const now = this.now();
    const key = readKey(identity, hostId, botId, uid);
    const entry = this.records.get(key);
    if (!entry) {
      return 0;
    }
    if ((now - entry.updatedAt) > this.maxAgeMs) {
      this.records.delete(key);
      return 0;
    }
    return entry.eventNum;
  }

  isUnread(identity: string, hostId: string, botId: string, uid: string,
    item: BotItemEvents, serverSeenEventId: string | number): boolean {
    const serverSeen = typeof serverSeenEventId === 'number' ? serverSeenEventId : itemEventNumber(serverSeenEventId);
    const localSeen = this.seenEventNumber(identity, hostId, botId, uid);
    const effective = Math.max(serverSeen, localSeen);
    return isBotItemUnread(item, effective);
  }

  forgetHost(hostId: string): void {
    const remove: string[] = [];
    this.records.forEach((entry, key) => {
      if (entry.hostId === hostId) remove.push(key);
    });
    remove.forEach(key => this.records.delete(key));
    const dropHydrated: string[] = [];
    this.hydrated.forEach(scopeKey => {
      if (scopeKey.startsWith('[' + JSON.stringify(hostId) + ',')) dropHydrated.push(scopeKey);
    });
    dropHydrated.forEach(scopeKey => this.hydrated.delete(scopeKey));
  }

  forgetIdentity(hostId: string, identity: string): void {
    const remove: string[] = [];
    this.records.forEach((entry, key) => {
      if (entry.hostId === hostId && entry.identity === identity) remove.push(key);
    });
    remove.forEach(key => this.records.delete(key));
    this.hydrated.delete(hostIdentityKey(hostId, identity));
  }

  clear(): void {
    this.records.clear();
    this.hydrated.clear();
  }

  size(): number {
    this.prune(this.now());
    return this.records.size;
  }

  private prune(now: number): void {
    const expired: string[] = [];
    this.records.forEach((entry, key) => {
      if ((now - entry.updatedAt) > this.maxAgeMs) expired.push(key);
    });
    expired.forEach(key => this.records.delete(key));
    if (this.records.size <= this.limit) {
      return;
    }
    const ordered = Array.from(this.records.entries())
      .sort((left, right) => left[1].updatedAt - right[1].updatedAt);
    const excess = this.records.size - this.limit;
    for (let i = 0; i < excess; i++) {
      this.records.delete(ordered[i][0]);
    }
  }

  private persistHostIdentity(hostId: string, identity: string): void {
    if (!this.persistEnabled) {
      return;
    }
    const entries: BotItemReadEntry[] = [];
    this.records.forEach(entry => {
      if (entry.hostId === hostId && entry.identity === identity) {
        entries.push({ botId: entry.botId, uid: entry.uid, eventNum: entry.eventNum, updatedAt: entry.updatedAt });
      }
    });
    snapshots.write(hostId, snapshotKind('itemReads', identity), { itemReads: entries }).catch(() => {});
  }
}

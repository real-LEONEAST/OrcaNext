import { BotItemEvents, isBotItemUnread, itemEventNumber, itemOthersEventNumber } from '../rpc/BotRpc';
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

export { itemOthersEventNumber };

export type BotItemReadState = 'unknown' | 'read' | 'unread';

// Bounded local per-item read receipts keyed by (pairingIdentity, hostId, botId, itemUid).
// Cross-device boundary: there is no per-item read RPC on the host; viewing one item records
// its latest others-event position locally without advancing the shared Bot seenEventId cursor.
export class BotItemReadStore {
  private readonly records = new Map<string, ScopedItemRead>();
  private readonly hydrated = new Set<string>();
  private readonly restoring = new Map<string, Promise<boolean>>();
  private readonly dirty = new Set<string>();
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

  hydrate(hostId: string, identity: string): Promise<boolean> {
    if (!hostId || !identity || !this.persistEnabled) {
      return Promise.resolve(false);
    }
    const scopeKey = hostIdentityKey(hostId, identity);
    if (this.hydrated.has(scopeKey)) return Promise.resolve(false);
    const pending = this.restoring.get(scopeKey);
    if (pending) return pending;
    const restoring = snapshots.read(hostId, snapshotKind('itemReads', identity)).catch(() => undefined);
    const read: Promise<boolean> = restoring.then(page => {
      if (this.restoring.get(scopeKey) !== read) return false;
      const stored = page?.payload.itemReads;
      const entries: BotItemReadEntry[] = Array.isArray(stored) ? stored : [];
      const now = this.now();
      for (const entry of entries) {
        if (!entry || typeof entry.botId !== 'string' || !entry.botId ||
          typeof entry.uid !== 'string' || !entry.uid ||
          !Number.isSafeInteger(entry.eventNum) || entry.eventNum <= 0 ||
          !Number.isFinite(entry.updatedAt) || entry.updatedAt > now || (now - entry.updatedAt) > this.maxAgeMs) {
          continue;
        }
        const key = readKey(identity, hostId, entry.botId, entry.uid);
        const prior = this.records.get(key);
        if (!prior || entry.eventNum > prior.eventNum) {
          this.records.set(key, {
            identity, hostId, botId: entry.botId, uid: entry.uid,
            eventNum: entry.eventNum, updatedAt: entry.updatedAt
          });
        }
      }
      this.prune(now);
      this.restoring.delete(scopeKey);
      this.hydrated.add(scopeKey);
      if (this.dirty.delete(scopeKey)) this.persistHostIdentity(hostId, identity);
      // Even an empty restore changes unknown to known. Notify every waiting page.
      return true;
    });
    this.restoring.set(scopeKey, read);
    return read;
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
    return this.readState(identity, hostId, botId, uid, item, serverSeenEventId) === 'unread';
  }

  readState(identity: string, hostId: string, botId: string, uid: string,
    item: BotItemEvents, serverSeenEventId: string | number): BotItemReadState {
    if (!identity || !hostId || !botId || !uid || (!item.lastEventId && !item.othersLastEventId)) return 'unknown';
    const serverSeen = typeof serverSeenEventId === 'number' ? serverSeenEventId : itemEventNumber(serverSeenEventId);
    const localSeen = this.seenEventNumber(identity, hostId, botId, uid);
    const effective = Math.max(serverSeen, localSeen);
    if (!isBotItemUnread(item, effective)) return 'read';
    return this.persistEnabled && snapshots.isEnabled() && !this.hydrated.has(hostIdentityKey(hostId, identity)) ?
      'unknown' : 'unread';
  }

  forgetHost(hostId: string): void {
    const remove: string[] = [];
    this.records.forEach((entry, key) => {
      if (entry.hostId === hostId) remove.push(key);
    });
    remove.forEach(key => this.records.delete(key));
    const prefix = '[' + JSON.stringify(hostId) + ',';
    this.hydrated.forEach(key => { if (key.startsWith(prefix)) this.hydrated.delete(key); });
    this.restoring.forEach((_read, key) => {
      if (key.startsWith(prefix)) {
        this.restoring.delete(key);
        this.dirty.delete(key);
      }
    });
  }

  forgetIdentity(hostId: string, identity: string): void {
    const remove: string[] = [];
    this.records.forEach((entry, key) => {
      if (entry.hostId === hostId && entry.identity === identity) remove.push(key);
    });
    remove.forEach(key => this.records.delete(key));
    const scope = hostIdentityKey(hostId, identity);
    this.hydrated.delete(scope);
    this.restoring.delete(scope);
    this.dirty.delete(scope);
  }

  clear(): void {
    this.records.clear();
    // A user clear authoritatively empties known scopes, including mounted pages.
    this.restoring.forEach((_read, key) => { this.hydrated.add(key); });
    this.restoring.clear();
    this.dirty.clear();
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
    if (!this.persistEnabled || !snapshots.isEnabled()) {
      return;
    }
    const scope = hostIdentityKey(hostId, identity);
    if (!this.hydrated.has(scope)) {
      // Merge views made during a cold read before replacing the whole host record.
      this.dirty.add(scope);
      this.hydrate(hostId, identity);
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

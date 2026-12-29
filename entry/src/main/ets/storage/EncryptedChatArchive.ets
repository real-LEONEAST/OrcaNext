import { CachedChatTail, ChatArchive, ChatTailCache } from './ChatTailCache';
import { CACHE_AGE_MS, CHAT_DISK_SESSION_BYTES } from './CachePolicy';
import type { HostStore } from './HostStores';
import { chatName, digest, pairingScope, SealedDirectory, Snapshot, snapshotKind, snapshots } from './EncryptedSnapshotCache';

export { chatName };

interface RecordV2 {
  version: number;
  tail: CachedChatTail;
}

export function legacyName(host: string, scope: string): string {
  return digest(host) + '-' + digest(snapshotKind('tails', scope));
}

function validated(page: CachedChatTail, host: string, scope: string, session: string): CachedChatTail | undefined {
  if (page?.hostId !== host || page.pairing !== scope || page.sessionId !== session ||
    !Number.isSafeInteger(page.savedAt) || !Array.isArray(page.items)) return undefined;
  const projection = new ChatTailCache();
  projection.restore([page]);
  return projection.pages()[0];
}

export class EncryptedChatArchive implements ChatArchive {
  private readonly files: SealedDirectory;
  private readonly hosts: HostStore;
  private legacyRevision = 0;

  constructor(files: SealedDirectory, hosts: HostStore) {
    this.files = files;
    this.hosts = hosts;
    hosts.list().forEach(entry => {
      const host = entry.profile.hostId;
      const scope = pairingScope(entry.profile);
      const legacy = legacyName(host, scope);
      files.registerLegacy(legacy, digest(host) + '-c2-' + digest(scope) + '-', async (name: string) => {
        const old = await this.legacy(legacy);
        const match = old?.payload.tails?.find(row => row?.hostId === host && row.pairing === scope &&
          typeof row.sessionId === 'string' && chatName(host, scope, row.sessionId) === name);
        if (match) await this.retire(legacy, host, scope, match.sessionId, () => true, old);
      });
    });
  }

  identity(host: string): string {
    const matches = this.hosts.list().filter(row => row.profile.hostId === host);
    return matches.length === 1 ? pairingScope(matches[0].profile) : '';
  }

  homeTarget(host: string, scope: string, bot: string): string | undefined {
    return this.files === snapshots.files ? snapshots.homeTarget(host, scope, bot) : undefined;
  }

  async home(host: string, scope: string, bot: string): Promise<string> {
    if (this.files !== snapshots.files || this.identity(host) !== scope) return '';
    const mapping = await snapshots.read(host, snapshotKind('home', scope, bot));
    return this.files === snapshots.files && this.identity(host) === scope ? mapping?.payload.home ?? '' : '';
  }

  async peekHomeMapping(host: string, scope: string, bot: string): Promise<string | undefined> {
    const generation = this.files.peekGeneration();
    if (generation < 0 || !bot || !scope || this.files !== snapshots.files || this.identity(host) !== scope) {
      return undefined;
    }
    const mapping = await snapshots.peekSnapshot(host, 'home', scope, bot);
    const session = mapping?.payload.home;
    if (!mapping || !session || generation !== this.files.peekGeneration()) return undefined;
    const age = Date.now() - mapping.savedAt;
    return age >= 0 && age < CACHE_AGE_MS && this.identity(host) === scope ? session : undefined;
  }

  private async legacy(name: string): Promise<Snapshot | undefined> {
    const raw = await this.files.read(name, 1024 * 1024);
    if (raw === undefined) return undefined;
    const record = JSON.parse(raw) as Snapshot;
    const age = Date.now() - record.savedAt;
    if (record.version !== 1 || !Number.isSafeInteger(record.savedAt) || !Array.isArray(record.payload?.tails)) {
      throw new Error('Invalid legacy chat record');
    }
    if (age < 0) throw new Error('Invalid legacy time');
    if (age >= CACHE_AGE_MS) await this.files.remove(name);
    return age >= 0 && age < CACHE_AGE_MS ? record : undefined;
  }

  // Never rebuild a legacy collection from the set of open pages. Preserve even
  // unknown siblings byte-for-field until each has its own committed replacement.
  private async retire(name: string, host: string, scope: string, session: string,
    current: () => boolean, source?: Snapshot): Promise<void> {
    if (!current()) return;
    const old = source ?? await this.legacy(name);
    if (!old || !current()) return;
    const pages = old.payload.tails!;
    const kept = pages.filter(p => p?.hostId !== host || p?.pairing !== scope || p?.sessionId !== session);
    if (kept.length === pages.length) return;
    this.legacyRevision++;
    if (!kept.length) {
      await this.files.remove(name);
    } else {
      old.payload.tails = kept;
      if (!await this.files.replace(name, JSON.stringify(old), 1024 * 1024, current)) {
        throw new Error('Legacy retirement pending');
      }
    }
  }

  private marker(name: string): string {
    return name.replace('-c2-', '-x2-');
  }

  private async purge(host: string, scope: string, session: string): Promise<void> {
    const name = chatName(host, scope, session);
    const old = legacyName(host, scope);
    const marker = this.marker(name);
    // Serialize the barrier, both destructive steps and its release. Recovery
    // after any interrupted step is idempotent and never returns either copy.
    await this.files.retireFiles(marker, [old, name], async () => {
      await this.files.remove(name);
      await this.retire(old, host, scope, session, () => true);
    });
  }

  async peekTail(host: string, scope: string, session: string): Promise<CachedChatTail | undefined> {
    const generation = this.files.peekGeneration();
    if (generation < 0 || !host || !session || !scope || this.identity(host) !== scope) return undefined;
    try {
      const text = await this.files.peek(chatName(host, scope, session), CHAT_DISK_SESSION_BYTES);
      if (!text || generation !== this.files.peekGeneration() || this.identity(host) !== scope) return undefined;
      const record = JSON.parse(text) as RecordV2;
      return record.version === 2 ? validated(record.tail, host, scope, session) : undefined;
    } catch {
      return undefined;
    }
  }

  async load(host: string, scope: string, session: string, current: () => boolean): Promise<CachedChatTail | undefined> {
    let result: CachedChatTail | undefined;
    await this.files.run(async () => {
      if (!current()) return;
      const name = chatName(host, scope, session);
      const legacy = legacyName(host, scope);
      if (await this.files.blocked(this.marker(name))) {
        await this.purge(host, scope, session);
        return;
      }
      const text = await this.files.read(name, CHAT_DISK_SESSION_BYTES);
      if (!current()) return;
      if (text !== undefined) {
        const record = JSON.parse(text) as RecordV2;
        if (record.version !== 2) return;
        result = validated(record.tail, host, scope, session);
        if (result) {
          this.files.touch(name);
          await this.retire(legacy, host, scope, session, current);
        } else if (Date.now() - (record.tail?.savedAt ?? Date.now()) >= CACHE_AGE_MS) {
          await this.retire(legacy, host, scope, session, current);
          if (current()) await this.files.remove(name);
        }
        return;
      }
      const old = await this.legacy(legacy);
      if (!old || !current()) return;
      for (const page of old.payload.tails!) {
        const match = validated(page, host, scope, session);
        if (match && (!result || match.savedAt! > result.savedAt!)) result = match;
      }
      if (!result || !current()) return;
      const revision = this.legacyRevision;
      const record: RecordV2 = { version: 2, tail: result };
      if (await this.files.replace(name, JSON.stringify(record), CHAT_DISK_SESSION_BYTES, current, legacy)) {
        // Reserving space may have retired another sibling in this same aggregate.
        await this.retire(legacy, host, scope, session, current, revision === this.legacyRevision ? old : undefined);
      }
    }).catch(() => {});
    return current() ? result : undefined;
  }

  async save(page: CachedChatTail, current: () => boolean): Promise<boolean> {
    const scope = page.pairing!;
    const name = chatName(page.hostId, scope, page.sessionId);
    const legacy = legacyName(page.hostId, scope);
    let committed = false;
    await this.files.run(async () => {
      if (!current()) return;
      if (await this.files.blocked(this.marker(name))) await this.purge(page.hostId, scope, page.sessionId);
      const record: RecordV2 = { version: 2, tail: page };
      committed = await this.files.replace(name, JSON.stringify(record), CHAT_DISK_SESSION_BYTES, current, legacy);
      if (committed) await this.retire(legacy, page.hostId, scope, page.sessionId, current);
    }).catch(() => {});
    return committed;
  }

  touch(host: string, scope: string, session: string): void {
    this.files.run(async () => this.files.touch(chatName(host, scope, session))).catch(() => {});
  }

  remove(host: string, scope: string, session: string): Promise<void> {
    return this.files.runBarrier(() => this.purge(host, scope, session));
  }

  retryRemoval(host: string, scope: string, session: string): Promise<void> {
    return this.files.retryRemoval(this.marker(chatName(host, scope, session)));
  }

  retryRemovals(): Promise<void> {
    return this.files.retryRemovals();
  }

  forget(host: string): Promise<void> {
    return this.files.clearQueued(digest(host) + '-');
  }
}

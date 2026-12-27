import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { concatBytes, readUtf8, utf8 } from '../protocol/Bytes';
import type { NotificationCursor } from '../rpc/AgentActivity';
import { CredentialStore, HostStore, LocalStorageError, StorageSource, StoredHost, endpointVersion, storageError } from './HostStores';
import { HostPathMemory, HostPathRecord } from '../transport/HostPathMemory';
import { pairingAddress, validRelayRoute } from '../protocol/PairingOffer';
import { CachedChatTail, ChatTailCache } from './ChatTailCache';
import { pairingScope, snapshotKind, snapshots } from './EncryptedSnapshotCache';

interface Catalog {
  hosts: StoredHost[];
  paths?: HostPathRecord[];
  v2Keys: string[];
  notificationCursors?: SavedNotificationCursor[];
}

interface SavedNotificationCursor extends NotificationCursor {
  hostId: string;
}

const CATALOG_KEY = 'catalog';

function nonempty(value: string): boolean {
  return typeof value === 'string' && value.length > 0;
}

function validHost(host: StoredHost): boolean {
  const profile = host?.profile;
  return !!profile && nonempty(profile.hostId) && nonempty(profile.name) && !!pairingAddress(profile.endpoint) &&
    nonempty(profile.publicKeyB64) && (profile.e2eeVersion === 1 || profile.e2eeVersion === 2) &&
    (profile.relay === undefined || validRelayRoute(profile.relay)) &&
    (profile.transportPreference === undefined || ['lan', 'auto', 'relay'].includes(profile.transportPreference)) &&
    nonempty(host.credentialSlot) && (host.pairingAttemptId === undefined || nonempty(host.pairingAttemptId)) &&
    (host.manualDisconnect === undefined || typeof host.manualDisconnect === 'boolean') &&
    (host.retiredCredentialSlots === undefined ||
      (Array.isArray(host.retiredCredentialSlots) && host.retiredCredentialSlots.every(nonempty)));
}

function parseCatalog(raw: string): Catalog {
  try {
    const catalog = JSON.parse(raw) as Catalog;
    const cursors = catalog?.notificationCursors;
    if (Array.isArray(catalog?.hosts) && catalog.hosts.every(validHost) &&
      new Set(catalog.hosts.map(item => item.profile.hostId)).size === catalog.hosts.length &&
      new Set(catalog.hosts.map(item => item.profile.publicKeyB64)).size === catalog.hosts.length &&
      Array.isArray(catalog.v2Keys) && catalog.v2Keys.every(nonempty) &&
      (cursors === undefined || (Array.isArray(cursors) && cursors.every(item =>
        nonempty(item?.hostId) && nonempty(item.epoch) && Number.isSafeInteger(item.sequence))))) {
      return catalog;
    }
  } catch {
    // Never substitute an empty catalog for an unreadable one.
  }
  throw new LocalStorageError('Invalid host catalog', 'catalog', 'read', 'corrupt');
}

export async function saveSnapshotPreference(context: common.UIAbilityContext, enabled: boolean): Promise<void> {
  try {
    const prefs = await preferences.getPreferences(context, 'orca-chat-tail');
    await prefs.put('snapshots-enabled', enabled);
    await prefs.flush();
  } catch {
    throw new Error('Unable to save the preview preference');
  }
}

async function snapshotPreference(context: common.UIAbilityContext): Promise<boolean> {
  try {
    const prefs = await preferences.getPreferences(context, 'orca-chat-tail');
    if ((await prefs.get('preview-v1', '')) !== '') {
      // Legacy plaintext previews may predate pairing fingerprints. Never import them.
      await prefs.put('preview-v1', '');
      await prefs.flush();
    }
    return await prefs.get('snapshots-enabled', true) === true;
  } catch {
    throw new Error('Unable to read the preview preference');
  }
}

export async function openChatTailCache(context: common.UIAbilityContext, hosts: HostStore): Promise<ChatTailCache> {
  snapshots.bind(context.cacheDir);
  const enabled = await snapshotPreference(context);
  await snapshots.setEnabled(enabled);
  const pages: CachedChatTail[] = [];
  const persisted = new Set<string>();
  for (const host of hosts.list()) {
    const id = host.profile.hostId;
    const identity = pairingScope(host.profile);
    const saved = await snapshots.read(id, snapshotKind('tails', identity));
    if (saved?.payload.tails?.length) {
      persisted.add(id);
      pages.push(...saved.payload.tails.filter(page => page.hostId === id && page.pairing === identity));
    }
  }
  const cache = new ChatTailCache('', async (serialized: string) => {
    const current = JSON.parse(serialized) as CachedChatTail[];
    for (const host of hosts.list()) {
      const id = host.profile.hostId;
      const identity = pairingScope(host.profile);
      const tails = current.filter(page => page.hostId === id && page.pairing === identity);
      if (!tails.length && !persisted.has(id)) continue;
      await snapshots.write(id, snapshotKind('tails', identity), { tails });
      if (tails.length) persisted.add(id);
      else persisted.delete(id);
    }
  });
  cache.setEnabled(enabled);
  cache.restore(pages);
  return cache;
}

export class PreferencesHostStore implements HostStore {
  private pending: Promise<void> = Promise.resolve();
  readonly pathMemory: HostPathMemory;

  private readonly prefs: preferences.Preferences;
  private readonly catalog: Catalog;

  private constructor(prefs: preferences.Preferences, catalog: Catalog) {
    this.prefs = prefs;
    this.catalog = catalog;
    const saved = Array.isArray(catalog.paths) ? catalog.paths.filter(item => catalog.hosts.some(host =>
      host.profile.hostId === item?.hostId && endpointVersion(host) === item.endpointVersion)) : [];
    this.pathMemory = new HostPathMemory(saved, () => {
      // Hints are expendable. Serialize with catalog writes, but never block activation on their flush.
      this.enqueue(() => this.persist()).catch(() => {});
    });
    this.catalog.paths = this.pathMemory.snapshot();
  }

  static async open(context: common.UIAbilityContext): Promise<PreferencesHostStore> {
    try {
      const prefs = await preferences.getPreferences(context, 'orca-hosts');
      if (!await prefs.has(CATALOG_KEY)) {
        return new PreferencesHostStore(prefs, { hosts: [], v2Keys: [] });
      }
      const raw = await prefs.get(CATALOG_KEY, '');
      return new PreferencesHostStore(prefs, parseCatalog(typeof raw === 'string' ? raw : ''));
    } catch (error) {
      throw storageError(error as Error, 'Could not read the host catalog', 'catalog', 'read');
    }
  }

  list(): StoredHost[] {
    return this.catalog.hosts.slice();
  }

  version(publicKeyB64: string): number {
    return this.catalog.v2Keys.includes(publicKeyB64) ||
      this.catalog.hosts.some(host => host.profile.publicKeyB64 === publicKeyB64 && host.profile.e2eeVersion === 2)
      ? 2 : 1;
  }

  notificationCursor(hostId: string): NotificationCursor | undefined {
    return this.catalog.notificationCursors?.find(entry => entry.hostId === hostId);
  }

  saveNotificationCursor(hostId: string, cursor: NotificationCursor): Promise<void> {
    return this.enqueue(async () => {
      if (!this.catalog.hosts.some(host => host.profile.hostId === hostId)) {
        return;
      }
      const entry: SavedNotificationCursor = { hostId, epoch: cursor.epoch, sequence: cursor.sequence };
      this.catalog.notificationCursors = [
        ...(this.catalog.notificationCursors ?? []).filter(item => item.hostId !== hostId), entry
      ];
      await this.persist();
    });
  }

  latchV2(publicKeyB64: string): Promise<void> {
    return this.enqueue(async () => {
      // Keep an in-memory latch even if flush reports failure. Every v2 authentication retries the flush.
      if (!this.catalog.v2Keys.includes(publicKeyB64)) {
        this.catalog.v2Keys.push(publicKeyB64);
      }
      this.catalog.hosts.forEach(host => {
        if (host.profile.publicKeyB64 === publicKeyB64) {
          host.profile.e2eeVersion = 2;
        }
      });
      await this.persist();
    });
  }

  put(host: StoredHost): Promise<void> {
    return this.enqueue(async () => {
      const hosts = this.catalog.hosts.slice();
      const index = hosts.findIndex(existing => existing.profile.hostId === host.profile.hostId);
      const changed = index >= 0 && endpointVersion(hosts[index]) !== endpointVersion(host);
      if (index < 0) {
        hosts.push(host);
      } else {
        hosts[index] = host;
      }
      try {
        const paths = this.pathMemory.snapshot().filter(item => !changed || item.hostId !== host.profile.hostId);
        const next: Catalog = { hosts, paths, v2Keys: this.catalog.v2Keys,
          notificationCursors: this.catalog.notificationCursors };
        await this.prefs.put(CATALOG_KEY, JSON.stringify(next));
        await this.prefs.flush();
        this.catalog.hosts = hosts;
        this.catalog.paths = paths;
        if (changed) this.pathMemory.clear(host.profile.hostId);
      } catch (error) {
        // Preferences.put mutates its cache before flush. Restore it before the next write.
        await this.prefs.put(CATALOG_KEY, JSON.stringify(this.catalog));
        throw error as Error;
      }
    });
  }

  remove(hostId: string): Promise<void> {
    return this.enqueue(async () => {
      const hosts = this.catalog.hosts;
      const index = hosts.findIndex(host => host.profile.hostId === hostId);
      if (index < 0) {
        return;
      }
      const previous = hosts[index];
      const cursors = this.catalog.notificationCursors;
      // Retain the v2 latch even for removed profiles so re-pairing cannot downgrade the same key.
      hosts.splice(index, 1);
      this.pathMemory.clear(hostId);
      this.catalog.notificationCursors = cursors?.filter(entry => entry.hostId !== hostId);
      try {
        await this.persist();
      } catch (error) {
        hosts.splice(index, 0, previous);
        this.catalog.notificationCursors = cursors;
        await this.prefs.put(CATALOG_KEY, JSON.stringify(this.catalog));
        throw error as Error;
      }
    });
  }

  private enqueue(write: () => Promise<void>): Promise<void> {
    const result = this.pending.then(write).catch((error: Error) => {
      throw storageError(error, 'Could not save the paired host', 'catalog', 'write');
    });
    this.pending = result.catch(() => {});
    return result;
  }

  private async persist(): Promise<void> {
    this.catalog.paths = this.pathMemory.snapshot();
    await this.prefs.put(CATALOG_KEY, JSON.stringify(this.catalog));
    await this.prefs.flush();
  }
}

const ASSET_BYTES = 1024;
const MAX_PARTS = 192;

export class AssetCredentialStore implements CredentialStore {
  async getRelay(slot: string): Promise<string | undefined> {
    return this.readRecord(slot + '/relay', 'relay');
  }

  async putRelay(slot: string, record: string): Promise<void> {
    await this.putRecord(slot + '/relay', record, 'relay');
  }

  removeRelay(slot: string): Promise<void> {
    return this.erase(slot + '/relay', 0, 'relay');
  }

  getPairing(id: string): Promise<string | undefined> {
    return this.readRecord('pairing/' + id, 'pairing');
  }

  putPairing(id: string, record: string): Promise<void> {
    return this.putRecord('pairing/' + id, record, 'pairing');
  }

  private async readRecord(slot: string, source: StorageSource): Promise<string | undefined> {
    const bytes = await this.read(slot, 0, source);
    if (!bytes) {
      return undefined;
    }
    try {
      return readUtf8(bytes);
    } catch {
      throw new LocalStorageError('Invalid credential record', source, 'read', 'corrupt');
    } finally {
      bytes.fill(0);
    }
  }

  private putRecord(slot: string, record: string, source: StorageSource): Promise<void> {
    const bytes = utf8(record);
    if (bytes.length === 0 || bytes.length > ASSET_BYTES) {
      bytes.fill(0);
      throw new LocalStorageError('Credential record exceeds storage limits', source, 'write', 'service');
    }
    return this.add(slot, 0, bytes, true, source);
  }

  private alias(slot: string, part: number): asset.AssetMap {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, utf8('orca-device/' + slot + '/' + part.toString()));
    return query;
  }

  // Staged pairing attempts can legitimately have no committed manifest yet.
  async get(slot: string, required: boolean = false): Promise<string | undefined> {
    const manifest = await this.read(slot, 0);
    if (!manifest) {
      if (required) {
        throw new LocalStorageError('Saved pairing credential is unavailable', 'credential', 'read', 'missing',
          asset.ErrorCode.NOT_FOUND);
      }
      return undefined;
    }
    const count = this.count(manifest);
    if (count < 0) {
      if (required) {
        throw new LocalStorageError('Uncommitted credential', 'credential', 'read', 'uncommitted');
      }
      return undefined;
    }
    const parts: Uint8Array[] = [];
    try {
      for (let part = 1; part <= count; part++) {
        const chunk = await this.read(slot, part);
        if (!chunk) {
          throw new LocalStorageError('Missing credential asset', 'credential', 'read', 'fragment',
            asset.ErrorCode.NOT_FOUND);
        }
        parts.push(chunk);
        if (part < count && chunk.length !== ASSET_BYTES) {
          throw new LocalStorageError('Invalid credential asset', 'credential', 'read', 'corrupt');
        }
      }
      const bytes = concatBytes(parts);
      try {
        const token = readUtf8(bytes);
        if (token.length > 0) return token;
      } catch {
        // Invalid UTF-8 is not a usable token.
      } finally {
        bytes.fill(0);
      }
      throw new LocalStorageError('Invalid credential asset', 'credential', 'read', 'corrupt');
    } finally {
      parts.forEach(part => part.fill(0));
    }
  }

  async put(slot: string, token: string): Promise<void> {
    const bytes = utf8(token);
    const count = Math.ceil(bytes.length / ASSET_BYTES);
    if (count === 0 || count > MAX_PARTS) {
      bytes.fill(0);
      throw new LocalStorageError('Credential exceeds storage limits', 'credential', 'write', 'service');
    }
    try {
      const manifest = await this.read(slot, 0);
      const existing = manifest ? this.count(manifest) : 0;
      if (existing > 0) {
        throw new LocalStorageError('Credential slot is already in use', 'credential', 'write', 'conflict');
      }
      // A negative count lets the next attempt overwrite or remove partial chunks after a process exit.
      const staged = Math.max(-existing, count);
      await this.add(slot, 0, utf8((-staged).toString()), existing < 0);
      for (let part = 1; part <= count; part++) {
        await this.add(slot, part, bytes.slice((part - 1) * ASSET_BYTES, part * ASSET_BYTES), true);
      }
      for (let part = count + 1; part <= staged; part++) {
        await this.erase(slot, part);
      }
      await this.add(slot, 0, utf8(count.toString()), true);
    } finally {
      bytes.fill(0);
    }
  }

  async remove(slot: string): Promise<void> {
    const manifest = await this.read(slot, 0);
    if (!manifest) {
      return;
    }
    const count = Math.abs(this.count(manifest));
    for (let part = 1; part <= count; part++) {
      await this.erase(slot, part);
    }
    await this.erase(slot, 0);
  }

  private count(manifest: Uint8Array): number {
    try {
      const text = readUtf8(manifest);
      const count = Number(text);
      if (Number.isInteger(count) && count !== 0 && Math.abs(count) <= MAX_PARTS && count.toString() === text) {
        return count;
      }
    } catch {
      // Reject non-text data just like a malformed count.
    } finally {
      manifest.fill(0);
    }
    throw new LocalStorageError('Invalid credential asset manifest', 'credential', 'read', 'corrupt');
  }

  private async add(slot: string, part: number, secret: Uint8Array, overwrite: boolean,
    source: StorageSource = 'credential'): Promise<void> {
    const attributes = this.alias(slot, part);
    attributes.set(asset.Tag.SECRET, secret);
    if (overwrite) {
      attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    }
    try {
      await asset.add(attributes);
    } catch (error) {
      throw storageError(error as Error, 'Secure storage interrupted credential write', source, 'write');
    } finally {
      secret.fill(0);
    }
  }

  private async read(slot: string, part: number, source: StorageSource = 'credential'): Promise<Uint8Array | undefined> {
    const query = this.alias(slot, part);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const rows = await asset.query(query);
      const secret = rows.length === 1 ? rows[0]?.get(asset.Tag.SECRET) : undefined;
      if (!(secret instanceof Uint8Array) || !secret.length || secret.length > ASSET_BYTES) {
        throw new LocalStorageError('Invalid credential asset', source, 'read', 'corrupt');
      }
      return secret;
    } catch (error) {
      if ((error as BusinessError)?.code === asset.ErrorCode.NOT_FOUND) {
        return undefined;
      }
      throw storageError(error as Error, 'Could not read credential asset', source, 'read');
    }
  }

  private async erase(slot: string, part: number, source: StorageSource = 'credential'): Promise<void> {
    try {
      await asset.remove(this.alias(slot, part));
    } catch (error) {
      if ((error as BusinessError)?.code !== asset.ErrorCode.NOT_FOUND) {
        throw storageError(error as Error, 'Could not remove credential asset', source, 'remove');
      }
    }
  }
}

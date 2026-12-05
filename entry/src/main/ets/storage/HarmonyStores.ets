import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { concatBytes, readUtf8, utf8 } from '../protocol/Bytes';
import type { NotificationCursor } from '../rpc/AgentActivity';
import { CredentialStore, HostStore, StoredHost } from './HostStores';
import { ChatTailCache } from './ChatTailCache';

interface Catalog {
  hosts: StoredHost[];
  v2Keys: string[];
  notificationCursors?: SavedNotificationCursor[];
}

interface SavedNotificationCursor extends NotificationCursor {
  hostId: string;
}

const CATALOG_KEY = 'catalog';

export async function openChatTailCache(context: common.UIAbilityContext): Promise<ChatTailCache> {
  const prefs = await preferences.getPreferences(context, 'orca-chat-tail');
  const key = 'preview-v1';
  const raw = await prefs.get(key, '');
  return new ChatTailCache(typeof raw === 'string' ? raw : '', async (serialized: string) => {
    await prefs.put(key, serialized);
    await prefs.flush();
  });
}

export class PreferencesHostStore implements HostStore {
  private pending: Promise<void> = Promise.resolve();

  private readonly prefs: preferences.Preferences;
  private readonly catalog: Catalog;

  private constructor(prefs: preferences.Preferences, catalog: Catalog) {
    this.prefs = prefs;
    this.catalog = catalog;
  }

  static async open(context: common.UIAbilityContext): Promise<PreferencesHostStore> {
    const prefs = await preferences.getPreferences(context, 'orca-hosts');
    const raw = await prefs.get(CATALOG_KEY, '');
    const catalog: Catalog = typeof raw === 'string' && raw.length > 0
      ? JSON.parse(raw) as Catalog : { hosts: [], v2Keys: [] };
    return new PreferencesHostStore(prefs, catalog);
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
      const hosts = this.catalog.hosts;
      const index = hosts.findIndex(existing => existing.profile.hostId === host.profile.hostId);
      const previous = hosts[index];
      if (index < 0) {
        hosts.push(host);
      } else {
        hosts[index] = host;
      }
      try {
        await this.persist();
      } catch (error) {
        if (index < 0) {
          hosts.pop();
        } else {
          hosts[index] = previous;
        }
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
    const result = this.pending.then(write);
    this.pending = result.catch(() => {});
    return result;
  }

  private async persist(): Promise<void> {
    await this.prefs.put(CATALOG_KEY, JSON.stringify(this.catalog));
    await this.prefs.flush();
  }
}

const ASSET_BYTES = 1024;
const MAX_PARTS = 192;

export class AssetCredentialStore implements CredentialStore {
  async getRelay(slot: string): Promise<string | undefined> {
    const bytes = await this.read(slot + '/relay', 0);
    if (!bytes) {
      return undefined;
    }
    try {
      return readUtf8(bytes);
    } finally {
      bytes.fill(0);
    }
  }

  async putRelay(slot: string, record: string): Promise<void> {
    const bytes = utf8(record);
    try {
      if (bytes.length === 0 || bytes.length > ASSET_BYTES) {
        throw new Error('Relay record exceeds storage limits');
      }
      // A single atomic Asset overwrite retains the previous recovery state if the write fails.
      const attributes = this.alias(slot + '/relay', 0);
      attributes.set(asset.Tag.SECRET, bytes);
      attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      await asset.add(attributes);
    } finally {
      bytes.fill(0);
    }
  }

  removeRelay(slot: string): Promise<void> {
    return this.erase(slot + '/relay', 0);
  }

  private alias(slot: string, part: number): asset.AssetMap {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, utf8('orca-device/' + slot + '/' + part.toString()));
    return query;
  }

  async get(slot: string): Promise<string | undefined> {
    const manifest = await this.read(slot, 0);
    if (!manifest) {
      return undefined;
    }
    const count = this.count(manifest);
    const parts: Uint8Array[] = [];
    for (let part = 1; part <= count; part++) {
      const chunk = await this.read(slot, part);
      if (!chunk) {
        throw new Error('Missing credential asset');
      }
      parts.push(chunk);
    }
    const bytes = concatBytes(parts);
    try {
      return readUtf8(bytes);
    } finally {
      bytes.fill(0);
      parts.forEach(part => part.fill(0));
    }
  }

  async put(slot: string, token: string): Promise<void> {
    const bytes = utf8(token);
    const count = Math.ceil(bytes.length / ASSET_BYTES);
    if (count === 0 || count > MAX_PARTS) {
      bytes.fill(0);
      throw new Error('Credential exceeds storage limits');
    }
    let stored = 0;
    try {
      for (let part = 1; part <= count; part++) {
        await this.add(slot, part, bytes.slice((part - 1) * ASSET_BYTES, part * ASSET_BYTES));
        stored++;
      }
      await this.add(slot, 0, utf8(count.toString()));
    } catch (error) {
      for (let part = 1; part <= stored; part++) {
        await this.erase(slot, part).catch(() => {});
      }
      throw error as Error;
    } finally {
      bytes.fill(0);
    }
  }

  async remove(slot: string): Promise<void> {
    const manifest = await this.read(slot, 0);
    if (!manifest) {
      return;
    }
    const count = this.count(manifest);
    for (let part = 1; part <= count; part++) {
      await this.erase(slot, part);
    }
    await this.erase(slot, 0);
  }

  private count(manifest: Uint8Array): number {
    const count = Number(readUtf8(manifest));
    if (!Number.isInteger(count) || count < 1 || count > MAX_PARTS) {
      throw new Error('Invalid credential asset manifest');
    }
    return count;
  }

  private async add(slot: string, part: number, secret: Uint8Array): Promise<void> {
    const attributes = this.alias(slot, part);
    attributes.set(asset.Tag.SECRET, secret);
    try {
      await asset.add(attributes);
    } finally {
      secret.fill(0);
    }
  }

  private async read(slot: string, part: number): Promise<Uint8Array | undefined> {
    const query = this.alias(slot, part);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const rows = await asset.query(query);
      const secret = rows[0]?.get(asset.Tag.SECRET);
      return secret instanceof Uint8Array ? secret : undefined;
    } catch (error) {
      if ((error as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
        return undefined;
      }
      throw error as Error;
    }
  }

  private async erase(slot: string, part: number): Promise<void> {
    try {
      await asset.remove(this.alias(slot, part));
    } catch (error) {
      if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
        throw error as Error;
      }
    }
  }
}

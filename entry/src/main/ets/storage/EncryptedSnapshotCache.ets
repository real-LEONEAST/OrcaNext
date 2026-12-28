import { fileIo as fs } from '@kit.CoreFileKit';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import type { BusinessError } from '@kit.BasicServicesKit';
import { SuppressWarnings, SuppressWarningsType } from '@kit.BasicServicesKit';
import { sha256 } from '../crypto/vendor/noble/sha2';
import { SystemRandom } from '../crypto/Random';
import { concatBytes, readUtf8, toHex, utf8 } from '../protocol/Bytes';
import type { BotGroup, GroupMember } from '../rpc/BotGroupsRpc';
import type { BotItem } from '../rpc/BotRpc';
import type { BotConversation, BotSidebarFolder, DesktopBot, DesktopBotList, Repo, Worktree } from '../rpc/RuntimeRpc';
import type { TaskRow } from '../ui/models/TaskSources';
import type { HostProfile } from './HostStores';
import { CachedChatTail, ChatTailCache } from './ChatTailCache';

import { CACHE_AGE_MS, CACHE_TOTAL_BYTES } from './CachePolicy';

const VERSION = 1;
const MAX_AGE = CACHE_AGE_MS;
const ENTRY_BYTES = 1024 * 1024;
const TOTAL_BYTES = CACHE_TOTAL_BYTES;
const IV_BYTES = 12;
const TAG_BYTES = 16;

function digest(value: string): string {
  return toHex(sha256(utf8(value)));
}

export function pairingScope(profile?: HostProfile): string {
  return profile?.hostId && profile.publicKeyB64 ? digest(JSON.stringify([profile.hostId,
    profile.publicKeyB64, profile.pairedDeviceId, profile.hostDescriptor?.installationId])) : '';
}

export type SnapshotType = 'bots' | 'groups' | 'repos' | 'worktrees' | 'activity' | 'tasks' | 'items' | 'chats' | 'home' | 'tails';

export function snapshotKind(type: SnapshotType, identity: string, query: string = ''): string {
  return identity ? type + ':' + digest(JSON.stringify([identity, query])) : '';
}

export interface SessionSummary {
  sessionId?: string;
  title: string;
  tree: Worktree;
  time: number;
  active: boolean;
}

export interface SnapshotPayload {
  tails?: CachedChatTail[];
  listing?: DesktopBotList;
  groups?: BotGroup[];
  repos?: Repo[];
  worktrees?: Worktree[];
  truncated?: boolean;
  activity?: SessionSummary[];
  tasks?: TaskRow[];
  items?: BotItem[];
  chats?: BotConversation[];
  home?: string;
}

export interface Snapshot {
  version: number;
  savedAt: number;
  payload: SnapshotPayload;
}

// Never serialize RPC objects. Even allowed fields can contain unexpected nested objects.
function label(value?: string | null): string {
  if (typeof value !== 'string' || /orca:\/\/pair|data:|-----BEGIN|Bearer\s|Basic\s|(?:password|token|secret|authorization|api.?key|credential)["']?\s*[:=]|(?:gh[pousr]_|github_pat_|sk-|AKIA|xox[baprs]-)\w{8,}|[a-z0-9+/_=-]{48,}|:\/\/[^\s/]*@/i.test(value)) {
    return '';
  }
  return value.slice(0, 512);
}

function numberValue(value?: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : 0;
}

function treeSummary(tree: Worktree): Worktree {
  return { id: label(tree.id), repoId: label(tree.repoId), displayName: label(tree.displayName),
    branch: label(tree.branch), path: '', isMainWorktree: tree.isMainWorktree === true,
    isPinned: tree.isPinned === true, isArchived: tree.isArchived === true,
    lastActivityAt: numberValue(tree.lastActivityAt), workspaceStatus: label(tree.workspaceStatus) };
}

function taskSummary(row: TaskRow): TaskRow {
  const task = row.task;
  const source = row.source;
  return {
    id: digest(typeof row.id === 'string' ? row.id : ''), stream: row.stream === 'review' || row.stream === 'assigned' ||
      row.stream === 'mine' ? row.stream : 'list',
    source: { hostId: '', executionHostId: '', repoId: label(source.repoId), key: digest(typeof source.key === 'string' ? source.key : ''),
      selector: '', label: label(source.label), available: false },
    task: { id: '', number: numberValue(task.number), title: label(task.title), type: task.type === 'pr' ? 'pr' : 'issue',
      createdAt: numberValue(task.createdAt), updatedAt: numberValue(task.updatedAt), state: label(task.state),
      url: '', author: label(task.author), labels: [], branchName: '', headSha: '', repo: '' }
  };
}

function project(kind: string, data: SnapshotPayload): SnapshotPayload | undefined {
  switch (kind.split(':')[0]) {
    case 'tails':
      // Reapply the chat projection, including per-session byte and age limits.
      return { tails: new ChatTailCache(JSON.stringify(data.tails ?? [])).pages() };
    case 'bots':
      if (!data.listing) return undefined;
      return { listing: { botsEnabled: data.listing.botsEnabled !== false,
        bots: data.listing.bots.map((bot): DesktopBot => ({ id: label(bot.id), name: label(bot.name),
          folderWorkspaceId: label(bot.folderWorkspaceId), paused: bot.paused === true })),
        botSidebarFolders: { folders: (data.listing.botSidebarFolders?.folders ?? []).map((folder): BotSidebarFolder =>
          ({ id: label(folder.id), name: label(folder.name), folded: folder.folded === true,
            keys: folder.keys.map(key => label(key)) })) } } };
    case 'groups':
      return { groups: data.groups?.map((group): BotGroup => ({ id: label(group.id), name: label(group.name), revision: 0,
        members: group.members.map((member): GroupMember => ({ botId: label(member.botId), sessionId: '' })) })) };
    case 'repos':
      return { repos: data.repos?.map((repo): Repo => ({ id: label(repo.id), displayName: label(repo.displayName),
        kind: label(repo.kind), hiddenAt: numberValue(repo.hiddenAt), path: '' })) };
    case 'worktrees':
      return { worktrees: data.worktrees?.map(treeSummary), truncated: data.truncated === true };
    case 'activity':
      return { activity: data.activity?.map((row): SessionSummary => ({ tree: treeSummary(row.tree), time: numberValue(row.time),
        sessionId: row.sessionId && row.sessionId.length <= 256 && row.sessionId === label(row.sessionId) &&
          row.tree.id === label(row.tree.id) ? row.sessionId : undefined,
        title: label(row.title), active: row.active === true })) };
    case 'tasks':
      return { tasks: data.tasks?.map(taskSummary) };
    case 'items':
      return { items: data.items?.map((item): BotItem => ({ uid: label(item.uid), number: numberValue(item.number),
        owner: { botId: label(item.owner.botId) }, title: label(item.title), description: null, doneMeans: null,
        status: label(item.status), chat: { id: '', title: null }, question: null, lastEventId: '',
        othersLastEventId: '', lastActivityAt: numberValue(item.lastActivityAt) })) };
    case 'chats':
      return { chats: data.chats?.map((chat): BotConversation => ({ id: label(chat.id), title: label(chat.title),
        home: chat.home === true, closed: chat.closed === true, agent: '', liveSessionId: label(chat.liveSessionId),
        lastActiveAt: numberValue(chat.lastActiveAt) })) };
    case 'home':
      return { home: label(data.home) };
    default:
      return undefined;
  }
}

function randomBytes(size: number): Uint8Array {
  if (canIUse('SystemCapability.Security.CryptoFramework.Rand')) {
    return new SystemRandom().bytes(size);
  }
  throw new Error('Snapshot randomness unsupported');
}

// SDK 26 lists two versioned @syscap tags on these APIs. Its checker does not
// match the API 12+ names below, even inside canIUse. Keep the guards and
// memory-only fallback, and scope the annotation to the two platform calls.
@SuppressWarnings({ rules: [SuppressWarningsType.SYSCAP] })
async function snapshotKey(): Promise<cryptoFramework.SymKey> {
  const alias = utf8('orca-snapshot-aes-v1');
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, alias);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  let secret: Uint8Array | undefined;
  try {
    try {
      const rows = await asset.query(query);
      const stored = rows.length === 1 ? rows[0].get(asset.Tag.SECRET) : undefined;
      if (!(stored instanceof Uint8Array) || stored.length !== 32) throw new Error('Invalid cache key');
      secret = stored;
    } catch (error) {
      if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error;
      secret = randomBytes(32);
      const attributes: asset.AssetMap = new Map();
      attributes.set(asset.Tag.ALIAS, alias);
      attributes.set(asset.Tag.SECRET, secret);
      await asset.add(attributes);
    }
    if (canIUse('SystemCapability.Security.CryptoFramework.Key.SymKey')) {
      return await cryptoFramework.createSymKeyGenerator('AES256').convertKey({ data: secret });
    }
    throw new Error('Snapshot key unsupported');
  } catch {
    throw new Error('Snapshot key unavailable');
  } finally {
    secret?.fill(0);
  }
}

@SuppressWarnings({ rules: [SuppressWarningsType.SYSCAP] })
async function crypt(name: string, input: Uint8Array, encrypt: boolean): Promise<Uint8Array> {
  const nonce = encrypt ? randomBytes(IV_BYTES) : input.slice(0, IV_BYTES);
  const params: cryptoFramework.GcmParamsSpec = { algName: 'GcmParamsSpec', iv: { data: nonce },
    aad: { data: utf8(name) }, authTag: { data: encrypt ? new Uint8Array(TAG_BYTES) : input.slice(-TAG_BYTES) } };
  if (canIUse('SystemCapability.Security.CryptoFramework.Cipher')) {
    const key = await snapshotKey();
    try {
      const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      await cipher.init(encrypt ? cryptoFramework.CryptoMode.ENCRYPT_MODE : cryptoFramework.CryptoMode.DECRYPT_MODE,
        key, params);
      const output = await cipher.doFinal({ data: encrypt ? input : input.slice(IV_BYTES, -TAG_BYTES) });
      if (encrypt && output.data.length !== input.length + TAG_BYTES) throw new Error('Missing cache tag');
      return encrypt ? concatBytes([nonce, output.data]) : output.data;
    } catch {
      throw new Error('Snapshot encryption or authentication failed');
    } finally {
      if (canIUse('SystemCapability.Security.CryptoFramework.Key.SymKey')) key.clearMem();
    }
  }
  throw new Error('Snapshot cipher unsupported');
}

interface DiskEntry {
  name: string;
  used: number;
  size: number;
}

interface MemoryEntry {
  text: string;
  content: string;
  size: number;
  savedAt: number;
}

function validTime(time: number): boolean {
  const age = Date.now() - time;
  return Number.isSafeInteger(time) && age >= 0 && age < MAX_AGE;
}

// One serial disk lane for atomic replacement, eviction and privacy barriers.
// Memory is updated synchronously, so a slow decrypt cannot win a race with an online result.
export class EncryptedSnapshotCache {
  private directory = '';
  private enabled = true;
  private readonly memory = new Map<string, MemoryEntry>();
  private readonly reading = new Map<string, Set<number>>();
  private serial = 0;
  private pending: Promise<void> = Promise.resolve();

  bind(cacheDir: string): void {
    if (cacheDir) this.directory = cacheDir + '/orca-snapshots-v1';
  }

  private queue(action: () => Promise<void>): Promise<void> {
    const result = this.pending.then(action);
    this.pending = result.catch(() => {});
    return result;
  }

  private keep(name: string, entry: MemoryEntry): void {
    this.memory.delete(name);
    this.memory.set(name, entry);
    let total = 0;
    const keys = Array.from(this.memory.keys()).reverse();
    for (const key of keys) {
      const value = this.memory.get(key)!;
      if (!validTime(value.savedAt) || total + value.size > TOTAL_BYTES) {
        this.memory.delete(key);
      } else {
        total += value.size;
      }
    }
  }

  async read(hostId: string, kind: string): Promise<Snapshot | undefined> {
    if (!this.enabled || !hostId || !kind) return undefined;
    const name = digest(hostId) + '-' + digest(kind);
    const cached = this.memory.get(name);
    if (cached && validTime(cached.savedAt)) {
      this.keep(name, cached);
      this.touch(name);
      return JSON.parse(cached.text) as Snapshot;
    }
    if (!this.directory) return undefined;
    const ticket = ++this.serial;
    const readers = this.reading.get(name) ?? new Set<number>();
    readers.add(ticket);
    this.reading.set(name, readers);
    let result: Snapshot | undefined;
    try {
      await this.queue(async () => {
        if (this.reading.get(name) !== readers) return;
        const path = this.directory + '/' + name;
        const size = (await fs.stat(path)).size;
        if (size <= IV_BYTES + TAG_BYTES || size > ENTRY_BYTES) return;
        const file = await fs.open(path, fs.OpenMode.READ_ONLY);
        const bytes = new ArrayBuffer(size);
        try {
          if (await fs.read(file.fd, bytes) !== size) return;
        } finally {
          await fs.close(file);
        }
        const text = readUtf8(await crypt(name, new Uint8Array(bytes), false));
        const page = JSON.parse(text) as Snapshot;
        if (page.version !== VERSION || !validTime(page.savedAt) || !page.payload) {
          await fs.unlink(path);
          return;
        }
        if (this.reading.get(name) === readers) {
          result = page;
          this.keep(name, { text, content: digest(JSON.stringify(page.payload)), size, savedAt: page.savedAt });
          fs.utimes(path, Date.now());
        }
      });
    } catch {
      // A miss, evicted file, unavailable key or failed authentication is never a plaintext read.
    }
    if (this.reading.get(name) !== readers) return undefined;
    readers.delete(ticket);
    if (!readers.size) this.reading.delete(name);
    return result;
  }

  private touch(name: string): void {
    if (!this.directory) return;
    this.queue(async () => {
      fs.utimes(this.directory + '/' + name, Date.now());
    }).catch(() => {});
  }

  async write(hostId: string, kind: string, payload: SnapshotPayload): Promise<void> {
    if (!this.enabled || !hostId || !kind) return;
    const name = digest(hostId) + '-' + digest(kind);
    this.reading.delete(name);
    try {
      const safe = project(kind, payload);
      if (!safe) return;
      const page: Snapshot = { version: VERSION, savedAt: Date.now(), payload: safe };
      const text = JSON.stringify(page);
      const size = utf8(text).length + IV_BYTES + TAG_BYTES;
      if (size > ENTRY_BYTES) {
        await this.erase(name);
        return;
      }
      const content = digest(JSON.stringify(safe));
      const previous = this.memory.get(name);
      if (previous && validTime(previous.savedAt) && page.savedAt - previous.savedAt < 3600000 &&
        previous.content === content) {
        this.keep(name, previous);
        return;
      }
      const entry: MemoryEntry = { text, content, size, savedAt: page.savedAt };
      this.keep(name, entry);
      if (!this.directory) return;
      await this.queue(async () => {
        if (this.memory.get(name) !== entry) return;
        const sealed = await crypt(name, utf8(entry.text), true);
        const path = this.directory + '/' + name;
        const temp = path + '.tmp';
        await fs.mkdir(this.directory, true).catch(() => {});
        await this.prune(name, sealed.length);
        try {
          const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
          try {
            if (await fs.write(file.fd, sealed.buffer as ArrayBuffer) !== sealed.length) return;
            await fs.fsync(file.fd);
          } finally {
            await fs.close(file);
          }
          if (this.memory.get(name) === entry) await fs.rename(temp, path);
        } finally {
          await fs.unlink(temp).catch(() => {});
        }
      });
    } catch {
      // Memory only. Never retry with Preferences or a plaintext file.
    }
  }

  private async prune(replacing: string, total: number): Promise<void> {
    try {
      const entries: DiskEntry[] = [];
      for (const name of await fs.listFile(this.directory)) {
        if (name === replacing) continue;
        const path = this.directory + '/' + name;
        const stat = await fs.stat(path);
        if (name.endsWith('.tmp') || stat.size > ENTRY_BYTES || Date.now() - stat.mtime * 1000 >= MAX_AGE) {
          await fs.unlink(path);
          continue;
        }
        entries.push({ name, used: stat.mtime, size: stat.size });
        total += stat.size;
      }
      for (const entry of entries.sort((a, b) => a.used - b.used)) {
        if (total <= TOTAL_BYTES) break;
        await fs.unlink(this.directory + '/' + entry.name);
        total -= entry.size;
      }
    } catch {
      // Never write if the size limit cannot be checked or enforced.
      throw new Error('Could not prune snapshots');
    }
  }

  private erase(prefix: string): Promise<void> {
    this.memory.forEach((_entry, key) => {
      if (key.startsWith(prefix)) this.memory.delete(key);
    });
    this.reading.forEach((_ticket, key) => {
      if (key.startsWith(prefix)) this.reading.delete(key);
    });
    if (!this.directory) return Promise.resolve();
    return this.queue(async () => {
      try {
        for (const name of await fs.listFile(this.directory)) {
          if (name.startsWith(prefix)) await fs.unlink(this.directory + '/' + name);
        }
      } catch (error) {
        if ((error as BusinessError).code !== 13900002) throw error as Error;
      }
    });
  }

  removeHost(hostId: string): Promise<void> {
    return this.erase(digest(hostId) + '-');
  }

  clearAll(): Promise<void> {
    return this.erase('');
  }

  setEnabled(enabled: boolean): Promise<void> {
    this.enabled = enabled;
    return enabled ? Promise.resolve() : this.clearAll();
  }

  isEnabled(): boolean {
    return this.enabled;
  }
}

export const snapshots = new EncryptedSnapshotCache();

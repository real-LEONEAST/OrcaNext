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
import { safeAvatarColor, safeAvatarOutfit, safeBotAvatar } from '../ui/models/BotAvatar';
import type { BotItemReadEntry } from './BotItemReadStore';
import type { HostProfile } from './HostStores';
import { CachedChatTail, ChatTailCache } from './ChatTailCache';

import { AVATAR_DISK_LIMIT, CACHE_AGE_MS, CACHE_TOTAL_BYTES, CHAT_DISK_SESSION_LIMIT, CHAT_DISK_TOTAL_BYTES,
  DRAFT_AGE_MS, DRAFT_TOTAL_BYTES } from './CachePolicy';

const VERSION = 1;
const MAX_AGE = CACHE_AGE_MS;
const ENTRY_BYTES = 1024 * 1024;
const TOTAL_BYTES = CACHE_TOTAL_BYTES;
const IV_BYTES = 12;
const TAG_BYTES = 16;

export function digest(value: string): string {
  return toHex(sha256(utf8(value)));
}

export function pairingScope(profile?: HostProfile): string {
  if (!profile?.hostId || !profile.publicKeyB64) return '';
  const original = digest(JSON.stringify([profile.hostId, profile.publicKeyB64, profile.pairedDeviceId,
    profile.hostDescriptor?.installationId]));
  return profile.cacheIncarnation ? digest(JSON.stringify([original, profile.cacheIncarnation])) : original;
}

export type SnapshotType = 'bots' | 'groups' | 'repos' | 'worktrees' | 'activity' | 'tasks' | 'items' | 'chats' | 'home' | 'tails' | 'itemReads';

export function snapshotKind(type: SnapshotType, identity: string, query: string = ''): string {
  return identity ? type + ':' + digest(JSON.stringify([identity, query])) : '';
}

export function chatName(host: string, scope: string, session: string): string {
  return digest(host) + '-c2-' + digest(scope) + '-' + digest(session);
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
  itemReads?: BotItemReadEntry[];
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
          avatar: safeBotAvatar(bot.avatar), avatarColor: safeAvatarColor(bot.avatarColor),
          avatarOutfit: safeAvatarOutfit(bot.avatarOutfit),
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
    case 'itemReads':
      return {
        itemReads: (data.itemReads ?? []).slice(0, 500)
          .filter(entry => !!entry && typeof entry.botId === 'string' && typeof entry.uid === 'string' &&
            Number.isSafeInteger(entry.eventNum) && entry.eventNum > 0)
          .map((entry): BotItemReadEntry => ({
            botId: label(entry.botId),
            uid: label(entry.uid),
            eventNum: numberValue(entry.eventNum),
            updatedAt: numberValue(entry.updatedAt)
          }))
      };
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
async function snapshotKey(create: boolean): Promise<cryptoFramework.SymKey> {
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
      if (!create || (error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw error as Error;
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
async function crypt(name: string, input: Uint8Array, encrypt: boolean, createKey: boolean = true): Promise<Uint8Array> {
  const nonce = encrypt ? randomBytes(IV_BYTES) : input.slice(0, IV_BYTES);
  const params: cryptoFramework.GcmParamsSpec = { algName: 'GcmParamsSpec', iv: { data: nonce },
    aad: { data: utf8(name) }, authTag: { data: encrypt ? new Uint8Array(TAG_BYTES) : input.slice(-TAG_BYTES) } };
  if (canIUse('SystemCapability.Security.CryptoFramework.Cipher')) {
    const key = await snapshotKey(createKey);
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

// Rebuilt once per private directory from opaque names and file sizes, never by
// decrypting all sessions. Peeks share the lane but never initialize this index.
export class SealedDirectory {
  private readonly index = new Map<string, DiskEntry>();
  private readonly legacy = new Set<string>();
  private readonly evictionChecks = new Map<string, (name: string) => Promise<void>>();
  private readonly legacyByPrefix = new Map<string, string>();
  private indexed = false;
  private pending: Promise<void> = Promise.resolve();
  private peekEnabled = true;
  private generation = 0;
  private barriers = 0;
  private readonly failedClears = new Set<string>();
  private readonly directory: string;
  private readonly drafts: boolean;

  constructor(directory: string, drafts: boolean = false) {
    this.directory = directory;
    this.drafts = drafts;
  }

  run(action: () => Promise<void>): Promise<void> {
    const result = this.pending.then(action);
    this.pending = result.catch(() => {});
    return result;
  }

  setPeekEnabled(enabled: boolean): void {
    this.peekEnabled = enabled;
    if (!enabled) this.generation++;
  }

  peekGeneration(): number {
    return this.directory && this.peekEnabled && !this.drafts && !this.barriers && !this.failedClears.size ?
      this.generation : -1;
  }

  // Fence readers at enqueue time, even when a slow decrypt owns the lane.
  runBarrier(action: () => Promise<void>): Promise<void> {
    this.generation++;
    this.barriers++;
    return this.run(action).finally(() => { this.barriers--; });
  }

  clearQueued(prefix: string): Promise<void> {
    return this.runBarrier(async () => {
      this.failedClears.add(prefix);
      await this.clear(prefix);
      this.failedClears.forEach(key => { if (key.startsWith(prefix)) this.failedClears.delete(key); });
    });
  }

  async hasMarker(marker: string): Promise<boolean> {
    if (this.removals.has(marker)) return true;
    try {
      await fs.stat(this.path(marker));
      return true;
    } catch (error) {
      // Only ENOENT proves absence. A permission or I/O failure is a miss.
      return (error as BusinessError).code !== 13900002;
    }
  }

  async peek(name: string, limit: number): Promise<string | undefined> {
    const generation = this.peekGeneration();
    if (generation < 0 || this.legacy.has(name)) return undefined;
    let result: string | undefined;
    await this.run(async () => {
      if (generation !== this.peekGeneration()) return;
      if (name.includes('-c2-') && await this.hasMarker(name.replace('-c2-', '-x2-'))) return;
      try {
        const stat = await fs.stat(this.path(name));
        if (generation !== this.peekGeneration()) return;
        result = await this.readSealed(name, stat.size, limit, false);
      } catch {
        // Missing, locked, corrupt or unauthenticated. Leave repair to normal reads.
      }
    });
    return generation === this.peekGeneration() ? result : undefined;
  }

  registerLegacy(name: string, prefix: string, beforeDrop: (name: string) => Promise<void>): void {
    this.legacy.add(name);
    this.legacyByPrefix.set(prefix, name);
    this.evictionChecks.set(prefix, beforeDrop);
  }

  // A committed v2 record can be the only proof that its v1 copy is obsolete.
  // Resolve any collision on the same disk lane before dropping that proof.
  private async evict(name: string): Promise<boolean> {
    if (name.includes('-c2-')) {
      const prefix = name.slice(0, name.lastIndexOf('-') + 1);
      const legacy = this.legacyByPrefix.get(prefix);
      if (legacy && this.index.has(legacy)) {
        try {
          await this.evictionChecks.get(prefix)!(name);
        } catch {
          // Protect this particular record and try another victim.
          return false;
        }
      }
    }
    await this.remove(name);
    return true;
  }

  async exists(name: string): Promise<boolean> {
    await this.scan();
    return this.index.has(name);
  }

  // All operations below run in this directory's serialized disk queue. Remember
  // the intent even when the medium cannot create any file. Never hold content.
  private readonly removals = new Map<string, () => Promise<void>>();

  async blocked(marker: string): Promise<boolean> {
    return this.removals.has(marker) || await this.exists(marker);
  }

  retryRemoval(marker: string): Promise<void> {
    return this.runBarrier(async () => {
      const retry = this.removals.get(marker);
      if (retry) await retry();
    });
  }

  async draftBarriers(): Promise<string[]> {
    if (!this.drafts) return [];
    await this.scan();
    return Array.from(this.index.keys()).filter(name => /^[0-9a-f]{64}-x2-[0-9a-f]{64}-[0-9a-f]{64}$/.test(name));
  }

  retryRemovals(): Promise<void> {
    if (!this.removals.size) return Promise.resolve();
    return this.runBarrier(async () => {
      for (const retry of Array.from(this.removals.values())) {
        await retry().catch(() => {});
      }
    });
  }

  async retireFiles(marker: string, names: string[], removeCopies: () => Promise<void>): Promise<void> {
    const attempt = async (): Promise<void> => {
      await this.scan();
      let staged = false;
      if (names.some(name => this.index.has(name))) {
        staged = await this.invalidate(marker);
        await removeCopies();
      }
      await this.remove(marker);
      this.removals.delete(marker);
      if (staged) throw new Error('Deletion recovered after a storage failure');
    };
    this.removals.set(marker, attempt);
    await attempt();
  }

  // A zero-byte marker contains no plaintext. Re-sync even an existing marker:
  // its directory entry may have survived a previous failed fsync.
  private async invalidate(name: string): Promise<boolean> {
    if (!name.includes('-x2-')) throw new Error('Invalid retirement marker');
    const path = this.path(name);
    const flags = fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY;
    let file: fs.File;
    try {
      file = await fs.open(path, flags);
    } catch {
      // If direct creation failed, try publishing a synced empty file atomically.
      const temp = path + '.tmp';
      try {
        const staged = await fs.open(temp, flags | fs.OpenMode.TRUNC);
        try {
          await fs.fsync(staged.fd);
        } finally {
          await fs.close(staged);
        }
        await fs.rename(temp, path);
        this.index.set(name, { name, used: Date.now(), size: 0 });
        return true;
      } finally {
        await fs.unlink(temp).catch(() => {});
      }
    }
    try {
      this.index.set(name, { name, used: Date.now(), size: 0 });
      await fs.fsync(file.fd);
    } finally {
      await fs.close(file);
    }
    return false;
  }

  private chat(name: string): boolean {
    return name.includes('-c2-') || name.includes('-p2-') || this.legacy.has(name);
  }

  private path(name: string): string {
    if (!this.directory || !/^[a-z0-9-]+$/.test(name)) throw new Error('Storage unavailable');
    return this.directory + '/' + name;
  }

  private async scan(): Promise<void> {
    if (this.indexed) return;
    if (!this.directory) throw new Error('Storage unavailable');
    await fs.mkdir(this.directory, true).catch(() => {});
    this.index.clear();
    for (const name of await fs.listFile(this.directory)) {
      if (/^[a-z0-9-]+\.tmp$/.test(name)) {
        // A temp without a rename never committed. The old file is still authoritative.
        await fs.unlink(this.directory + '/' + name);
        continue;
      }
      if (!/^[a-z0-9-]+$/.test(name)) continue;
      const stat = await fs.stat(this.path(name));
      this.index.set(name, { name, used: stat.mtime * 1000, size: stat.size });
    }
    this.indexed = true;
  }

  async remove(name: string): Promise<void> {
    await this.scan();
    if (!this.index.has(name)) return;
    try {
      await fs.unlink(this.path(name));
    } catch (error) {
      if ((error as BusinessError).code !== 13900002) throw error as Error;
    }
    this.index.delete(name);
  }

  async clear(prefix: string): Promise<void> {
    if (!this.directory) return;
    this.indexed = false;
    await this.scan();
    // A failed clear (including preview disable) must leave all barriers in
    // place until every matching data file has actually been removed.
    // A newer tail also shadows its legacy row after interrupted migration.
    // Remove every possible v1 aggregate before dropping those newer records,
    // even during startup before the host list has registered legacy names.
    const tails: string[] = [];
    const barriers: string[] = [];
    for (const name of Array.from(this.index.keys())) {
      if (!name.startsWith(prefix)) continue;
      if (name.includes('-x2-')) barriers.push(name);
      else if (name.includes('-c2-')) tails.push(name);
      else await this.remove(name);
    }
    for (const tail of tails) await this.remove(tail);
    for (const marker of barriers) await this.remove(marker);
    for (const marker of Array.from(this.removals.keys())) {
      if (marker.startsWith(prefix)) this.removals.delete(marker);
    }
  }

  touch(name: string): void {
    const entry = this.index.get(name);
    if (!entry || this.drafts) return;
    entry.used = Date.now();
    fs.utimes(this.path(name), entry.used);
  }

  async read(name: string, limit: number): Promise<string | undefined> {
    await this.scan();
    const entry = this.index.get(name);
    if (!entry) return undefined;
    return this.readSealed(name, entry.size, limit, true);
  }

  private async readSealed(name: string, size: number, limit: number, createKey: boolean): Promise<string> {
    if (!Number.isSafeInteger(size) || size <= IV_BYTES + TAG_BYTES || size > limit) throw new Error('Invalid record');
    const file = await fs.open(this.path(name), fs.OpenMode.READ_ONLY);
    const bytes = new ArrayBuffer(size);
    try {
      if (await fs.read(file.fd, bytes) !== size) throw new Error('Short read');
    } finally {
      await fs.close(file);
    }
    return readUtf8(await crypt(name, new Uint8Array(bytes), false, createKey));
  }

  private async reserve(name: string, size: number, protect: string): Promise<void> {
    let total = size;
    let chats = this.chat(name) ? size : 0;
    let count = name.includes('-c2-') ? 1 : 0;
    let avatars = name.includes('-a1-') ? 1 : 0;
    const victims: DiskEntry[] = [];
    for (const entry of Array.from(this.index.values())) {
      if (entry.name === name) continue;
      // Never discard a deletion barrier before the corresponding copies are gone.
      if (entry.name.includes('-x2-')) {
        total += entry.size;
        chats += entry.size;
        continue;
      }
      if (entry.name !== protect && Date.now() - entry.used >= (this.drafts ? DRAFT_AGE_MS : CACHE_AGE_MS)) {
        if (await this.evict(entry.name)) continue;
      }
      total += entry.size;
      if (this.chat(entry.name)) chats += entry.size;
      if (entry.name.includes('-c2-')) count++;
      if (entry.name.includes('-a1-')) avatars++;
      if (entry.name !== protect) victims.push(entry);
    }
    if (this.drafts) {
      if (total > DRAFT_TOTAL_BYTES) throw new Error('Draft capacity');
      return;
    }
    victims.sort((a, b) => a.used - b.used);
    for (const entry of victims) {
      if (avatars <= AVATAR_DISK_LIMIT) break;
      if (!entry.name.includes('-a1-')) continue;
      await this.remove(entry.name);
      total -= entry.size;
      avatars--;
    }
    for (const entry of victims) {
      if (chats <= CHAT_DISK_TOTAL_BYTES && count <= CHAT_DISK_SESSION_LIMIT) break;
      if (!this.chat(entry.name) || this.legacy.has(entry.name)) continue;
      if (!await this.evict(entry.name)) continue;
      total -= entry.size;
      chats -= entry.size;
      if (entry.name.includes('-c2-')) count--;
    }
    for (const entry of victims) {
      if (total <= TOTAL_BYTES) break;
      if (!this.index.has(entry.name) || this.legacy.has(entry.name)) continue;
      if (!await this.evict(entry.name)) continue;
      total -= entry.size;
    }
    if (total > TOTAL_BYTES || chats > CHAT_DISK_TOTAL_BYTES || count > CHAT_DISK_SESSION_LIMIT) {
      throw new Error('Cache capacity');
    }
  }

  async replace(name: string, text: string, limit: number, current: () => boolean,
    protect: string = ''): Promise<boolean> {
    if (!current()) return false;
    const bytes = utf8(text);
    if (bytes.length + IV_BYTES + TAG_BYTES > limit) return false;
    const sealed = await crypt(name, bytes, true);
    await this.scan();
    if (!current()) return false;
    const path = this.path(name);
    const temp = path + '.tmp';
    try {
      const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if (await fs.write(file.fd, sealed.buffer as ArrayBuffer) !== sealed.length) return false;
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      if (!current()) return false;
      // Eviction may shrink a legacy aggregate. Shrinking cannot raise either
      // budget, and must not start another round of eviction recursively.
      if (!this.legacy.has(name) || !this.index.has(name)) {
        await this.reserve(name, sealed.length, protect);
      } else if (sealed.length > this.index.get(name)!.size) {
        return false;
      }
      if (!current()) return false;
      await fs.rename(temp, path);
      this.index.set(name, { name, size: sealed.length, used: Date.now() });
      return true;
    } finally {
      await fs.unlink(temp).catch(() => {});
    }
  }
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

function matchesType(type: SnapshotType, payload: SnapshotPayload): boolean {
  if (!payload || typeof payload !== 'object') return false;
  switch (type) {
    case 'bots': return Array.isArray(payload.listing?.bots);
    case 'groups': return Array.isArray(payload.groups);
    case 'repos': return Array.isArray(payload.repos);
    case 'worktrees': return Array.isArray(payload.worktrees);
    case 'activity': return Array.isArray(payload.activity);
    case 'tasks': return Array.isArray(payload.tasks);
    case 'items': return Array.isArray(payload.items);
    case 'chats': return Array.isArray(payload.chats);
    case 'home': return typeof payload.home === 'string' && payload.home.length <= 256;
    case 'itemReads': return Array.isArray(payload.itemReads);
    default: return false;
  }
}

// One serial disk lane for atomic replacement, eviction and privacy barriers.
// Memory is updated synchronously, so a slow decrypt cannot win a race with an online result.
export class EncryptedSnapshotCache {
  private directory = '';
  private enabled = true;
  private readonly memory = new Map<string, MemoryEntry>();
  private readonly reading = new Map<string, Set<number>>();
  private readonly clearListeners = new Set<(hostId?: string) => void>();
  private serial = 0;
  files = new SealedDirectory('');

  bind(cacheDir: string): void {
    const directory = cacheDir ? cacheDir + '/orca-snapshots-v1' : '';
    if (directory === this.directory) return;
    this.directory = directory;
    this.memory.clear();
    this.reading.clear();
    this.files.setPeekEnabled(false);
    this.files = new SealedDirectory(directory);
    this.files.setPeekEnabled(this.enabled);
    this.notifyClear();
  }

  private notifyClear(hostId?: string): void {
    this.clearListeners.forEach(listener => {
      try {
        listener(hostId);
      } catch {
        // A disappearing view cannot interrupt privacy cleanup.
      }
    });
  }

  // Sidecars must drop memory and fence deferred work before the disk barrier.
  observeClear(listener: (hostId?: string) => void): () => void {
    this.clearListeners.add(listener);
    return () => { this.clearListeners.delete(listener); };
  }

  private queue(action: () => Promise<void>): Promise<void> {
    return this.files.run(action);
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

  // Empty is an authoritative removal. Undefined means the mapping has not
  // been loaded, and a home shortcut must resolve it before using a warm tail.
  homeTarget(host: string, scope: string, bot: string): string | undefined {
    if (!this.enabled || !host || !scope || !bot) return '';
    const entry = this.memory.get(digest(host) + '-' + digest(snapshotKind('home', scope, bot)));
    if (!entry) return undefined;
    return validTime(entry.savedAt) ? (JSON.parse(entry.text) as Snapshot).payload.home ?? '' : '';
  }

  // The authenticated filename binds the host, type, pairing fingerprint and query.
  // Never expose the legacy aggregate, even when its outer snapshot is valid.
  async peekSnapshot(hostId: string, type: SnapshotType, scope: string, query: string = ''): Promise<Snapshot | undefined> {
    if (!this.enabled || !hostId || !/^[0-9a-f]{64}$/.test(scope) || type === 'tails') return undefined;
    const files = this.files;
    const generation = files.peekGeneration();
    if (generation < 0) return undefined;
    const name = digest(hostId) + '-' + digest(snapshotKind(type, scope, query));
    try {
      const text = await files.peek(name, ENTRY_BYTES);
      if (!text || files !== this.files || generation !== files.peekGeneration()) return undefined;
      const page = JSON.parse(text) as Snapshot;
      if (page.version !== VERSION || !validTime(page.savedAt) || !matchesType(type, page.payload)) return undefined;
      if (type === 'home' && page.payload.home) {
        const marker = chatName(hostId, scope, page.payload.home).replace('-c2-', '-x2-');
        let blocked = true;
        await files.run(async () => {
          if (generation === files.peekGeneration()) blocked = await files.hasMarker(marker);
        });
        if (blocked || generation !== files.peekGeneration() || !validTime(page.savedAt)) return undefined;
      }
      const cached = this.memory.get(name);
      return cached && cached.text !== text ? undefined : page;
    } catch {
      return undefined;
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
        const text = await this.files.read(name, ENTRY_BYTES);
        if (text === undefined) return;
        const size = utf8(text).length + IV_BYTES + TAG_BYTES;
        const page = JSON.parse(text) as Snapshot;
        if (page.version !== VERSION || !validTime(page.savedAt) || !page.payload) {
          await this.files.remove(name);
          return;
        }
        if (this.reading.get(name) === readers) {
          result = page;
          this.keep(name, { text, content: digest(JSON.stringify(page.payload)), size, savedAt: page.savedAt });
          this.files.touch(name);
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
      this.files.touch(name);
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
        await this.files.replace(name, entry.text, ENTRY_BYTES, () => this.memory.get(name) === entry);
      });
    } catch {
      // Memory only. Never retry with Preferences or a plaintext file.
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
    return this.files.clearQueued(prefix);
  }

  invalidate(hostId: string, kind: string): Promise<void> {
    return this.erase(digest(hostId) + '-' + digest(kind));
  }

  removeHost(hostId: string): Promise<void> {
    this.notifyClear(hostId);
    return this.erase(digest(hostId) + '-');
  }

  clearAll(): Promise<void> {
    this.notifyClear();
    return this.erase('');
  }

  setEnabled(enabled: boolean): Promise<void> {
    this.enabled = enabled;
    this.files.setPeekEnabled(enabled);
    return enabled ? Promise.resolve() : this.clearAll();
  }

  isEnabled(): boolean {
    return this.enabled;
  }
}

export const snapshots = new EncryptedSnapshotCache();

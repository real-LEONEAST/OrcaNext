import { pairingScope, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import type { Snapshot } from '../storage/EncryptedSnapshotCache';
import type { AvatarTarget } from '../storage/BotAvatarCache';
import type { SharedNeedsYou } from './BotItemCounts';
import { bindBotDirectory, botCapabilities } from './BotConversations';
import { PreviewCounters, PreviewStats } from './SharedCatalog';
import { agentNeedsYou, AgentActivityRow } from '../rpc/AgentActivity';
import { BotGroup } from '../rpc/BotGroupsRpc';
import { BOTS_MOBILE, BotLiveState, collectBotLiveEvidence, summarizeBotLive } from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotSidebarFolder, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { botCreateTarget, BotCreateTarget } from '../ui/models/BotCreateTargets';
import { botAvatarAppearance } from '../ui/models/BotAvatar';
import { ConnectionState } from '../session/HostSession';
import { HostSnapshot, OrcaClientService } from './OrcaClientService';

// Creation receipts also implement HomeBotRow before the first catalog publish.
interface SyncState {
  stale?: boolean;
  syncing?: boolean;
  lastSyncedAt?: number;
}

export interface HomeBotRow extends SyncState {
  pairing?: string;
  key: string;
  hostId: string;
  hostName: string;
  bot: DesktopBot;
  needsYou: boolean;
  needsYouCount: number;
  workingCount: number;
  workerCount?: number;
  workerPaneKeys?: string[];
  idlePaneTimes?: Record<string, number>;
  unread?: boolean;
  liveState?: BotLiveState;
  preview?: string;
  lastActiveAt?: number;
}

export interface HomeBotHost extends SyncState {
  groupsStale?: boolean;
  hostId: string;
  hostName: string;
  folders: BotSidebarFolder[];
  groups: BotGroup[];
  creation?: BotCreateTarget;
}

// Optional eager live-summary bounds. Omitting options keeps the legacy
// bounded default; passing options restricts reads to the visible or selected Bot.
export interface HomeBotsSyncOptions {
  visibleByHost?: Map<string, string[]>;
  selectedHostId?: string;
  visibleBotIds?: string[];
  selectedBotId?: string;
  eagerChatTreeLimit?: number;
}

export interface HomeBotsWarmHost {
  hostId: string;
  identity: string;
  epoch?: number;
  name?: string;
  online?: boolean;
  current?: () => boolean;
}

export interface HomeBotsWarmOptions extends HomeBotsSyncOptions {
  hosts?: HomeBotsWarmHost[];
  current?: () => boolean;
  includeGroups?: boolean;
  maxAgeMs?: number;
  maxAvatarTargets?: number;
}

export interface HomeBotsWarmResult {
  rows: HomeBotRow[];
  hosts: HomeBotHost[];
  avatarTargets: AvatarTarget[];
  listings: number;
  groups: number;
  discarded: number;
}

export type ReadOnlySnapshotPeek = (hostId: string, kind: string) => Promise<Snapshot | undefined>;

interface WarmHomePreview {
  hostId: string;
  identity: string;
  epoch: number;
  savedAt: number;
  name: string;
  online: boolean;
  listing?: DesktopBotList;
  groups?: BotGroup[];
  options?: HomeBotsSyncOptions;
}

interface BotLiveCache {
  workingCount: number;
  workerCount: number;
  workerPaneKeys: string[];
  idlePaneTimes: Record<string, number>;
  unread: boolean;
  liveState: BotLiveState;
  preview: string;
  lastActiveAt: number;
}

function sameStringList(left: string[], right: string[]): boolean {
  if (left.length !== right.length) {
    return false;
  }
  for (let i = 0; i < left.length; i++) {
    if (left[i] !== right[i]) {
      return false;
    }
  }
  return true;
}

function sameNumberMap(left: Record<string, number>, right: Record<string, number>): boolean {
  const keys = Object.keys(left);
  if (keys.length !== Object.keys(right).length) {
    return false;
  }
  for (const key of keys) {
    if (left[key] !== right[key]) {
      return false;
    }
  }
  return true;
}

class BotCatalog {
  readonly epoch: number;
  readonly identity: string;
  readonly online: boolean;
  stale = true;
  groupsStale = true;
  lastSyncedAt?: number;
  name: string;
  listing?: DesktopBotList;
  request?: Promise<DesktopBotList>;
  generation = 0;
  listingPending = false;
  discovering = false;
  statusPending = false;
  capabilities?: string[];
  groups?: BotGroup[];
  groupGeneration = 0;
  groupsPending = false;
  readonly liveQueue = new Set<string>();
  loadingLive = false;
  readonly live = new Map<string, BotLiveCache>();
  syncOptions?: HomeBotsSyncOptions;
  restrictedLive = false;

  constructor(host: HostSnapshot, prior?: BotCatalog) {
    this.identity = pairingScope(host.profile);
    this.online = host.state === ConnectionState.Connected;
    this.listing = prior?.listing;
    this.groups = prior?.groups;
    this.lastSyncedAt = prior?.lastSyncedAt;
    this.epoch = host.connectionEpoch;
    this.name = host.profile.name;
    this.syncOptions = prior?.syncOptions;
    this.restrictedLive = prior?.restrictedLive ?? false;
  }
}

function scopedKey(hostId: string, id: string): string {
  return JSON.stringify([hostId, id]);
}

export function rankHomeBots(bots: HomeBotRow[], agents: AgentActivityRow[]): HomeBotRow[] {
  const activity = new Map<string, number>();
  const needsYou = new Set<string>();
  agents.forEach(agent => {
    const key = scopedKey(agent.hostId, agent.worktreeId);
    activity.set(key, Math.max(activity.get(key) ?? 0, agent.time));
    if (agentNeedsYou(agent.status)) {
      needsYou.add(key);
    }
  });
  const homeKey = (row: HomeBotRow): string =>
    scopedKey(row.hostId, 'folder:' + row.bot.folderWorkspaceId);
  return bots.slice().sort((left, right) => {
    const a = homeKey(left);
    const b = homeKey(right);
    return Number(right.needsYou || needsYou.has(b)) - Number(left.needsYou || needsYou.has(a)) ||
      (activity.get(b) ?? 0) - (activity.get(a) ?? 0) ||
      left.bot.name.localeCompare(right.bot.name) || left.key.localeCompare(right.key);
  });
}

export function previewBots(bots: HomeBotRow[], agents: AgentActivityRow[]): HomeBotRow[] {
  return rankHomeBots(bots, agents).slice(0, 3);
}

const LIVE_SUMMARY_LIMIT = 8;
const LIVE_SUMMARY_CONCURRENCY = 2;
const WARMUP_AVATAR_LIMIT = 4;
const DEFAULT_EAGER_CHAT_TREE_LIMIT = 4;
const DEFAULT_WARM_MAX_AGE_MS = 14 * 24 * 60 * 60 * 1000;

function hasVisibilityOptions(options: HomeBotsSyncOptions): boolean {
  return options.visibleByHost !== undefined || options.visibleBotIds !== undefined || options.selectedBotId !== undefined ||
    options.eagerChatTreeLimit !== undefined;
}

export function hostSyncOptions(options: HomeBotsSyncOptions, hostId: string): HomeBotsSyncOptions {
  const copy: HomeBotsSyncOptions = {};
  if (options.visibleByHost) {
    copy.visibleBotIds = options.visibleByHost.get(hostId)?.slice() ?? [];
  } else if (options.visibleBotIds !== undefined) {
    copy.visibleBotIds = options.visibleBotIds.slice();
  }
  if (options.selectedBotId !== undefined && (!options.selectedHostId || options.selectedHostId === hostId)) {
    copy.selectedBotId = options.selectedBotId;
  }
  if (options.eagerChatTreeLimit !== undefined) {
    copy.eagerChatTreeLimit = options.eagerChatTreeLimit;
  }
  return copy;
}

function validListingBots(bots: DesktopBot[]): DesktopBot[] {
  const valid: DesktopBot[] = [];
  const seen = new Set<string>();
  bots.forEach(bot => {
    if (typeof bot?.id === 'string' && bot.id && typeof bot.name === 'string' && bot.name.trim() &&
      !seen.has(bot.id)) {
      seen.add(bot.id);
      valid.push(bot);
    }
  });
  return valid;
}

function eagerLimit(value?: number, fallback: number = DEFAULT_EAGER_CHAT_TREE_LIMIT): number {
  if (value === undefined || !Number.isFinite(value)) return fallback;
  return Math.max(0, Math.min(LIVE_SUMMARY_LIMIT, Math.floor(value)));
}

export function selectEagerLiveBotIds(bots: DesktopBot[], requestedBotIds?: string[],
  options?: HomeBotsSyncOptions): string[] {
  const valid = validListingBots(bots);
  if (requestedBotIds !== undefined) {
    const wanted = new Set<string>();
    requestedBotIds.forEach(id => {
      if (typeof id === 'string' && id) wanted.add(id);
    });
    const requested: string[] = [];
    const added = new Set<string>();
    valid.forEach(bot => {
      if (wanted.has(bot.id) && !added.has(bot.id)) {
        added.add(bot.id);
        requested.push(bot.id);
      }
    });
    return requested.slice(0, LIVE_SUMMARY_LIMIT);
  }
  if (!options) {
    return valid.slice(0, LIVE_SUMMARY_LIMIT).map(bot => bot.id);
  }
  const limit = eagerLimit(options.eagerChatTreeLimit);
  if (limit <= 0) return [];
  const selected = typeof options.selectedBotId === 'string' ? options.selectedBotId.trim() : '';
  const visible = new Set<string>();
  (options.visibleBotIds ?? []).forEach(id => {
    if (typeof id === 'string' && id.trim()) visible.add(id.trim());
  });
  const byId = new Map<string, DesktopBot>();
  valid.forEach(bot => byId.set(bot.id, bot));
  const ordered: string[] = [];
  const added = new Set<string>();
  if (selected && byId.has(selected)) {
    ordered.push(selected);
    added.add(selected);
  }
  valid.forEach(bot => {
    if (added.has(bot.id)) return;
    if (bot.id === selected || visible.has(bot.id)) {
      ordered.push(bot.id);
      added.add(bot.id);
    }
  });
  return ordered.slice(0, limit);
}

function orderedBots(bots: DesktopBot[], options?: HomeBotsSyncOptions): DesktopBot[] {
  const valid = validListingBots(bots);
  if (!options) return valid;
  const selected = typeof options.selectedBotId === 'string' ? options.selectedBotId.trim() : '';
  const visible = new Set<string>();
  (options.visibleBotIds ?? []).forEach(id => {
    if (typeof id === 'string' && id.trim()) visible.add(id.trim());
  });
  const byId = new Map<string, DesktopBot>();
  valid.forEach(bot => byId.set(bot.id, bot));
  const ordered: DesktopBot[] = [];
  const added = new Set<string>();
  const chosen = selected ? byId.get(selected) : undefined;
  if (chosen) {
    ordered.push(chosen);
    added.add(selected);
  }
  valid.forEach(bot => {
    if (added.has(bot.id)) return;
    if (bot.id === selected || visible.has(bot.id)) {
      ordered.push(bot);
      added.add(bot.id);
    }
  });
  return ordered;
}

function validWarmTime(savedAt?: number, maxAgeMs: number = DEFAULT_WARM_MAX_AGE_MS): boolean {
  if (typeof savedAt !== 'number' || !Number.isFinite(savedAt) || savedAt <= 0) return false;
  const age = Date.now() - savedAt;
  return age >= 0 && age < maxAgeMs;
}

function previewRowsFor(hostId: string, hostName: string, identity: string, listing?: DesktopBotList,
  savedAt: number = 0): HomeBotRow[] {
  if (!listing || listing.botsEnabled === false || !Array.isArray(listing.bots)) return [];
  const rows: HomeBotRow[] = [];
  validListingBots(listing.bots).forEach(bot => {
    rows.push({
      key: scopedKey(hostId, bot.id), hostId, pairing: identity, hostName, bot, stale: true,
      syncing: false, lastSyncedAt: savedAt || undefined, needsYou: false, needsYouCount: 0,
      workingCount: 0, unread: false
    });
  });
  return rows;
}

export class HomeBots {
  private readonly previews = new PreviewCounters();
  private readonly warmPreviews = new Map<string, WarmHomePreview>();

  cacheStats(): PreviewStats {
    return this.previews.stats();
  }

  private readonly catalogs = new Map<string, BotCatalog>();
  private readonly client: OrcaClientService;
  private readonly publish: (rows: HomeBotRow[], hosts: HomeBotHost[], settled: boolean) => void;
  private syncing = false;
  private sharedNeedsYou?: SharedNeedsYou;

  setSyncOptions(options?: HomeBotsSyncOptions): void {
    this.catalogs.forEach((catalog, id) => {
      catalog.syncOptions = options ? hostSyncOptions(options, id) : undefined;
      catalog.restrictedLive = options !== undefined;
    });
  }

  setSharedNeedsYou(counts?: SharedNeedsYou): void {
    this.sharedNeedsYou = counts;
    this.update();
  }

  refreshLive(hostId: string, botIds?: string[]): void {
    const catalog = this.catalogs.get(hostId);
    if (!catalog?.online || catalog.stale || !catalog.capabilities?.includes(BOTS_MOBILE)) return;
    const generation = catalog.generation;
    const current = (): boolean => this.catalogs.get(hostId) === catalog && catalog.generation === generation;
    this.loadLiveSummaries(hostId, catalog, current, botIds, true);
  }

  constructor(client: OrcaClientService, publish: (rows: HomeBotRow[], hosts: HomeBotHost[], settled: boolean) => void) {
    this.client = client;
    this.publish = publish;
  }

  sync(hosts: HostSnapshot[], refresh: boolean = false, includeLive: boolean = false,
    includeGroups: boolean = false, discover: boolean = includeLive, refreshHostId?: string,
    options?: HomeBotsSyncOptions): void {
    this.catalogs.forEach((catalog, id) => {
      const host = hosts.find(value => value.profile.hostId === id);
      if (!host || host.fault?.action === 'pair' || pairingScope(host.profile) !== catalog.identity) {
        this.catalogs.delete(id);
      }
    });
    // rpcFor can fail synchronously. Publish only after all hosts have registered their reads.
    this.syncing = true;
    for (const host of hosts) {
      if (host.state === ConnectionState.Failed || host.fault?.action === 'pair' ||
        (host.state !== ConnectionState.Connected && !pairingScope(host.profile))) {
        this.catalogs.delete(host.profile.hostId);
        continue;
      }
      const id = host.profile.hostId;
      const prior = this.catalogs.get(id);
      const same = prior && prior.epoch === host.connectionEpoch &&
        prior.online === (host.state === ConnectionState.Connected);
      const catalog = same && prior ? prior : new BotCatalog(host, prior);
      if (options !== undefined) {
        catalog.syncOptions = hostSyncOptions(options, id);
        catalog.restrictedLive = true;
      }
      this.catalogs.set(id, catalog);
      catalog.name = host.profile.name;
      if (!same && catalog.identity) this.preview(id, catalog, includeGroups);
      if (!catalog.online) continue;
      const force = refresh && (!refreshHostId || id === refreshHostId);
      if (force || !catalog.request || (discover && !catalog.discovering)) {
        catalog.liveQueue.clear();
        catalog.loadingLive = false;
        catalog.listingPending = true;
        catalog.discovering = discover;
        catalog.statusPending = discover;
        catalog.capabilities = undefined;
        catalog.request = this.load(id, catalog, ++catalog.generation, includeLive, force);
        // Only the selected host's conversation pane also awaits this request.
        catalog.request.catch(() => {});
      }
      if (includeGroups && (force || !catalog.groupGeneration)) {
        catalog.groupsPending = true;
        this.loadGroups(id, catalog, ++catalog.groupGeneration);
      }
    }
    this.syncing = false;
    this.update();
  }

  private preview(id: string, catalog: BotCatalog, includeGroups: boolean): void {
    if (catalog.listing) {
      this.previews.warmHits++;
    } else {
      snapshots.read(id, snapshotKind('bots', catalog.identity)).then(page => {
        if (this.catalogs.get(id) !== catalog || catalog.listing) {
          this.previews.discarded++;
        } else if (page?.payload.listing) {
          this.previews.snapshotHits++;
          catalog.listing = page.payload.listing;
          catalog.lastSyncedAt = page.savedAt;
          this.update();
        } else {
          this.previews.misses++;
        }
      });
    }
    if (includeGroups && !catalog.groups) {
      snapshots.read(id, snapshotKind('groups', catalog.identity)).then(page => {
        if (this.catalogs.get(id) === catalog && !catalog.groups && page?.payload.groups) {
          catalog.groups = page.payload.groups;
          this.update();
        }
      });
    }
  }

  stop(): void {
    this.catalogs.clear();
    this.warmPreviews.clear();
    this.sharedNeedsYou = undefined;
  }

  listingFor(hostId: string): Promise<DesktopBotList> | undefined {
    return this.catalogs.get(hostId)?.request;
  }

  private async loadGroups(id: string, catalog: BotCatalog, generation: number): Promise<void> {
    let groups: BotGroup[] | undefined;
    try {
      const listed = await this.client.rpcFor(id).groups.list();
      if (Array.isArray(listed)) {
        const valid = listed.filter(group => typeof group?.id === 'string' && !!group.id &&
          typeof group.name === 'string' && !!group.name.trim() && Array.isArray(group.members));
        if (valid.length || !listed.length) groups = valid;
      }
    } catch {
      // Older desktops can still serve bots.list. Never block that list on group support.
    }
    if (this.catalogs.get(id) === catalog && generation === catalog.groupGeneration) {
      catalog.groupsStale = !groups;
      if (groups) {
        catalog.groups = groups;
        snapshots.write(id, snapshotKind('groups', catalog.identity), { groups });
      }
      catalog.groupsPending = false;
      this.update();
    }
  }

  private async load(id: string, catalog: BotCatalog, generation: number, includeLive: boolean,
    force: boolean = false): Promise<DesktopBotList> {
    const current = (): boolean => this.catalogs.get(id) === catalog && generation === catalog.generation;
    try {
      const rpc = this.client.rpcFor(id);
      // The background session inventory needs only bots.list. Interactive directories
      // also discover permissions, even when there are no conversations to summarize.
      const statusRead = catalog.discovering ? botCapabilities(rpc) : undefined;
      const client = this.client;
      const identity = catalog.identity;
      const epoch = catalog.epoch;
      bindBotDirectory(rpc, id, identity, epoch, () => {
        const snapshot = client.getHostSnapshot(id);
        return snapshot?.state === ConnectionState.Connected && snapshot.connectionEpoch === epoch &&
          snapshot.fault?.action !== 'pair' && pairingScope(snapshot.profile) === identity && client.rpcFor(id) === rpc;
      });
      const listing = await rpc.listBots(force, id + '|' + catalog.identity);
      if (!Array.isArray(listing?.bots) || (listing.bots.length && !listing.bots.some(bot =>
        typeof bot?.id === 'string' && bot.id && typeof bot.name === 'string' && bot.name.trim()))) {
        throw new RpcError('protocol', 'Invalid Bot listing');
      }
      if (!current()) {
        throw new RpcError('disconnected', 'Bot catalog read was superseded');
      }
      catalog.stale = false;
      catalog.lastSyncedAt = Date.now();
      snapshots.write(id, snapshotKind('bots', catalog.identity), { listing });
      catalog.listing = listing;
      catalog.listingPending = false;
      const listedBots: DesktopBot[] = Array.isArray(listing.bots) ? listing.bots : [];
      const canVerifyLive = includeLive && !!statusRead && listing.botsEnabled !== false &&
        listedBots.length > 0;
      if (canVerifyLive) {
        const scope = new Set<string>();
        listedBots.slice(0, 8).forEach(bot => {
          if (typeof bot?.id === 'string' && bot.id) {
            scope.add(bot.id);
          }
        });
        Array.from(catalog.live.keys()).forEach(botId => {
          if (!scope.has(botId)) {
            catalog.live.delete(botId);
          }
        });
      } else {
        catalog.live.clear();
      }
      this.update();
      if (statusRead) {
        const capabilities = await statusRead;
        if (!current()) {
          throw new RpcError('disconnected', 'Bot catalog read was superseded');
        }
        catalog.statusPending = false;
        catalog.capabilities = capabilities;
        const supportsLive = canVerifyLive && catalog.capabilities?.includes(BOTS_MOBILE) === true;
        if (!supportsLive) {
          catalog.live.clear();
        }
        this.update();
        if (supportsLive) {
          this.loadLiveSummaries(id, catalog, current, undefined, force);
        }
        return { bots: listing.bots, botsEnabled: listing.botsEnabled, needsYou: listing.needsYou,
          needsYouAt: listing.needsYouAt, needsYouStaleInMs: listing.needsYouStaleInMs,
          botSidebarFolders: listing.botSidebarFolders, capabilities };
      }
      return listing;
    } catch (error) {
      if (current()) {
        catalog.stale = true;
        catalog.live.clear();
        catalog.statusPending = false;
        catalog.listingPending = false;
        this.update();
      }
      throw error as Error;
    }
  }

  private async loadLiveSummaries(id: string, catalog: BotCatalog, current: () => boolean,
    botIds?: string[], forceLive: boolean = false): Promise<void> {
    const bots = catalog.listing?.bots ?? [];
    const eager = selectEagerLiveBotIds(bots, botIds,
      catalog.restrictedLive ? catalog.syncOptions : undefined);
    eager.forEach(botId => catalog.liveQueue.add(botId));
    if (catalog.loadingLive) return;
    catalog.loadingLive = true;
    let changed = false;
    const runWorker = async (): Promise<void> => {
      while (current() && catalog.liveQueue.size) {
        const botId = Array.from(catalog.liveQueue)[0];
        catalog.liveQueue.delete(botId);
        try {
          const tree = await this.client.rpcFor(id).readBotChatTree(botId, forceLive);
          if (!current()) {
            return;
          }
          const summary = summarizeBotLive(tree.chats ?? [], 0);
          const evidence = collectBotLiveEvidence(tree.chats ?? []);
          const next: BotLiveCache = {
            workingCount: summary.workingCount,
            workerCount: summary.workerCount,
            workerPaneKeys: evidence.workerPaneKeys,
            idlePaneTimes: evidence.idlePaneTimes,
            unread: summary.unread,
            liveState: summary.state,
            preview: summary.preview,
            lastActiveAt: summary.lastActiveAt
          };
          const prior = catalog.live.get(botId);
          if (!prior || prior.workingCount !== next.workingCount || prior.workerCount !== next.workerCount ||
            !sameStringList(prior.workerPaneKeys, next.workerPaneKeys) ||
            !sameNumberMap(prior.idlePaneTimes, next.idlePaneTimes) ||
            prior.unread !== next.unread || prior.liveState !== next.liveState ||
            prior.preview !== next.preview || prior.lastActiveAt !== next.lastActiveAt) {
            catalog.live.set(botId, next);
            changed = true;
          }
        } catch {
          // Older or busy hosts keep the basic list row; a failed refresh invalidates its old live summary.
          if (current()) {
            if (catalog.live.delete(botId)) {
              changed = true;
              this.update();
            }
          }
        }
      }
    };
    const workerCount = Math.min(LIVE_SUMMARY_CONCURRENCY, Math.max(1, catalog.liveQueue.size));
    const workers: Promise<void>[] = [];
    for (let i = 0; i < workerCount; i++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);
    if (current()) catalog.loadingLive = false;
    if (changed && current()) {
      this.update();
    }
  }

  // Read-only warmup: never publishes UI, writes snapshots, marks chats seen or
  // adjusts unread/needs-you state. Callers decode at most one avatar at a time.
  buildWarmupAvatarTargets(maxCount: number = WARMUP_AVATAR_LIMIT): AvatarTarget[] {
    const limit = Math.max(0, Math.min(WARMUP_AVATAR_LIMIT,
      Number.isFinite(maxCount) ? Math.floor(maxCount) : WARMUP_AVATAR_LIMIT));
    if (limit <= 0) return [];
    const targets: AvatarTarget[] = [];
    const seen = new Set<string>();
    const add = (hostId: string, identity: string, bot: DesktopBot): void => {
      if (targets.length >= limit || !hostId || !identity || typeof bot?.id !== 'string' || !bot.id) return;
      const upload = botAvatarAppearance(bot, hostId).upload;
      if (!upload) return;
      const key = JSON.stringify([hostId, identity, bot.id, upload]);
      if (seen.has(key)) return;
      seen.add(key);
      targets.push({ hostId, identity, botId: bot.id, upload });
    };
    this.catalogs.forEach((catalog, hostId) => {
      if (targets.length >= limit || !catalog.identity || !catalog.listing) return;
      orderedBots(catalog.listing.bots, catalog.restrictedLive ? catalog.syncOptions : undefined)
        .forEach(bot => add(hostId, catalog.identity, bot));
    });
    this.warmPreviews.forEach(preview => {
      if (targets.length >= limit || !preview.listing) return;
      orderedBots(preview.listing.bots, preview.options)
        .forEach(bot => add(preview.hostId, preview.identity, bot));
    });
    return targets;
  }

  async warmFromReadOnlyCache(peekFn: ReadOnlySnapshotPeek,
    options: HomeBotsWarmOptions = {}): Promise<HomeBotsWarmResult> {
    const result: HomeBotsWarmResult = {
      rows: [], hosts: [], avatarTargets: [], listings: 0, groups: 0, discarded: 0
    };
    if (typeof peekFn !== 'function') return result;
    const maxAgeMs = typeof options.maxAgeMs === 'number' && Number.isFinite(options.maxAgeMs) &&
      options.maxAgeMs >= 0 ? options.maxAgeMs : DEFAULT_WARM_MAX_AGE_MS;
    const hosts: HomeBotsWarmHost[] = [];
    if (options.hosts !== undefined) {
      options.hosts.forEach(host => hosts.push(host));
    } else {
      this.catalogs.forEach((catalog, hostId) => {
        hosts.push({ hostId, identity: catalog.identity, epoch: catalog.epoch, name: catalog.name,
          online: catalog.online });
      });
    }
    const stored: string[] = [];
    for (const host of hosts) {
      if (!host || typeof host.hostId !== 'string' || !host.hostId || typeof host.identity !== 'string' ||
        !host.identity) {
        continue;
      }
      const alive = (): boolean => {
        if (typeof options.current === 'function' && !options.current()) return false;
        if (typeof host.current === 'function' && !host.current()) return false;
        const current = this.catalogs.get(host.hostId);
        if (current && (current.identity !== host.identity ||
          (host.epoch !== undefined && current.epoch !== host.epoch))) return false;
        return true;
      };
      if (!alive()) {
        result.discarded++;
        continue;
      }
      let page: Snapshot | undefined;
      try {
        page = await peekFn(host.hostId, snapshotKind('bots', host.identity));
      } catch {
        result.discarded++;
        continue;
      }
      if (!alive()) {
        result.discarded++;
        continue;
      }
      const listing = page?.payload?.listing;
      if (!listing || !Array.isArray(listing.bots) ||
        !validWarmTime(page?.savedAt, maxAgeMs)) {
        result.discarded++;
        continue;
      }
      const savedAt = typeof page?.savedAt === 'number' ? page.savedAt : 0;
      const bots = validListingBots(listing.bots);
      if (listing.bots.length && !bots.length) {
        result.discarded++;
        continue;
      }
      let groups: BotGroup[] | undefined;
      if (options.includeGroups === true) {
        try {
          const groupPage = await peekFn(host.hostId, snapshotKind('groups', host.identity));
          if (!alive()) {
            result.discarded++;
            continue;
          }
          if (groupPage?.payload?.groups && Array.isArray(groupPage.payload.groups) &&
            validWarmTime(groupPage.savedAt, maxAgeMs)) {
            groups = groupPage.payload.groups;
          }
        } catch {
          groups = undefined;
        }
      }
      const key = JSON.stringify([host.hostId, host.identity]);
      const existing = this.warmPreviews.get(key);
      if (existing && existing.savedAt > savedAt) {
        result.discarded++;
        continue;
      }
      const catalog = this.catalogs.get(host.hostId);
      const hostName = host.name ?? catalog?.name ?? host.hostId;
      const epoch = host.epoch ?? catalog?.epoch ?? 0;
      const online = host.online ?? catalog?.online ?? false;
      const preview: WarmHomePreview = {
        hostId: host.hostId, identity: host.identity, epoch, savedAt, name: hostName, online,
        listing, groups, options: hasVisibilityOptions(options) ? hostSyncOptions(options, host.hostId) : undefined
      };
      this.warmPreviews.set(key, preview);
      stored.push(key);
      result.listings++;
      if (groups) result.groups++;
      previewRowsFor(host.hostId, hostName, host.identity, listing, savedAt)
        .forEach(row => result.rows.push(row));
      const hostRow: HomeBotHost = {
        hostId: host.hostId, hostName, folders: listing.botSidebarFolders?.folders ?? [],
        groups: groups ?? [], stale: true, syncing: false, lastSyncedAt: savedAt,
        groupsStale: !groups
      };
      result.hosts.push(hostRow);
    }
    if (typeof options.current === 'function' && !options.current()) {
      stored.forEach(key => this.warmPreviews.delete(key));
      result.rows = [];
      result.hosts = [];
      result.avatarTargets = [];
      result.discarded += result.listings;
      result.listings = 0;
      result.groups = 0;
      return result;
    }
    const maxTargets = options.maxAvatarTargets !== undefined ? options.maxAvatarTargets : WARMUP_AVATAR_LIMIT;
    result.avatarTargets = this.buildWarmupAvatarTargets(maxTargets);
    return result;
  }

  private update(): void {
    if (this.syncing) {
      return;
    }
    const rows = new Map<string, HomeBotRow>();
    const hosts: HomeBotHost[] = [];
    let settled = true;
    this.catalogs.forEach((catalog, hostId) => {
      const listing = catalog.listing;
      if (catalog.listingPending || (catalog.groupsPending && listing?.botsEnabled !== false)) {
        settled = false;
      }
      const syncing = catalog.listingPending || catalog.groupsPending;
      const stale = catalog.stale;
      const lastSyncedAt = catalog.lastSyncedAt;
      const creation = catalog.discovering ? botCreateTarget(hostId, catalog.name, catalog.epoch, stale ? undefined : listing,
        catalog.capabilities, catalog.listingPending || catalog.statusPending) : undefined;
      if (listing?.botsEnabled === false) {
        if (creation) hosts.push({ hostId, hostName: catalog.name, folders: [], groups: [], creation, stale, syncing, lastSyncedAt });
        return;
      }
      hosts.push({ hostId, hostName: catalog.name, folders: listing?.botSidebarFolders?.folders ?? [],
        groups: catalog.groups ?? [], creation, stale, syncing, lastSyncedAt, groupsStale: catalog.groupsStale });
      if (!listing || !Array.isArray(listing.bots)) {
        return;
      }
      for (const bot of listing.bots) {
        if (typeof bot?.id === 'string' && bot.id && typeof bot.name === 'string' && bot.name.trim()) {
          const key = scopedKey(hostId, bot.id);
          const counts = this.sharedNeedsYou === undefined ? listing.needsYou : this.sharedNeedsYou[hostId];
          // A failed catalog refresh cannot invalidate a separately confirmed
          // host count. Offline previews still never contribute to badges.
          const count = !catalog.online || (stale && !this.sharedNeedsYou) ? 0 : counts?.[bot.id] ?? 0;
          const needsYouCount = Number.isFinite(count) ? Math.max(0, count) : 0;
          const live = !catalog.online || stale ? undefined : catalog.live.get(bot.id);
          rows.set(key, {
            key, hostId, pairing: catalog.identity, hostName: catalog.name, bot, stale, syncing, lastSyncedAt,
            needsYou: needsYouCount > 0 || live?.liveState === 'needs-you',
            needsYouCount,
            workingCount: live?.workingCount ?? 0,
            workerCount: live?.workerCount ?? 0,
            workerPaneKeys: live?.workerPaneKeys,
            idlePaneTimes: live?.idlePaneTimes,
            unread: live?.unread ?? false,
            liveState: live?.liveState,
            preview: live?.preview,
            lastActiveAt: live?.lastActiveAt
          });
        }
      }
    });
    this.publish(Array.from(rows.values()), hosts, settled);
  }
}

import { agentNeedsYou, AgentActivityRow } from '../rpc/AgentActivity';
import { BotGroup } from '../rpc/BotGroupsRpc';
import { BOTS_MOBILE, BotLiveState, summarizeBotLive } from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotSidebarFolder, DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { botCreateTarget, BotCreateTarget } from '../ui/models/BotCreateTargets';
import { ConnectionState } from '../session/HostSession';
import { HostSnapshot, OrcaClientService } from './OrcaClientService';

export interface HomeBotRow {
  key: string;
  hostId: string;
  hostName: string;
  bot: DesktopBot;
  needsYou: boolean;
  needsYouCount: number;
  workingCount: number;
  liveState?: BotLiveState;
  preview?: string;
  lastActiveAt?: number;
}

export interface HomeBotHost {
  hostId: string;
  hostName: string;
  folders: BotSidebarFolder[];
  groups: BotGroup[];
  creation?: BotCreateTarget;
}

interface BotLiveCache {
  workingCount: number;
  liveState: BotLiveState;
  preview: string;
  lastActiveAt: number;
}

class BotCatalog {
  readonly epoch: number;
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
  readonly live = new Map<string, BotLiveCache>();

  constructor(host: HostSnapshot) {
    this.epoch = host.connectionEpoch;
    this.name = host.profile.name;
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

export class HomeBots {
  private readonly catalogs = new Map<string, BotCatalog>();
  private readonly client: OrcaClientService;
  private readonly publish: (rows: HomeBotRow[], hosts: HomeBotHost[], settled: boolean) => void;
  private syncing = false;

  constructor(client: OrcaClientService, publish: (rows: HomeBotRow[], hosts: HomeBotHost[], settled: boolean) => void) {
    this.client = client;
    this.publish = publish;
  }

  sync(hosts: HostSnapshot[], refresh: boolean = false, includeLive: boolean = false,
    includeGroups: boolean = false, discover: boolean = includeLive): void {
    const online = hosts.filter(host => host.state === ConnectionState.Connected);
    const epochs = new Map(online.map(host => [host.profile.hostId, host.connectionEpoch]));
    this.catalogs.forEach((catalog, id) => {
      if (epochs.get(id) !== catalog.epoch) {
        this.catalogs.delete(id);
      }
    });
    // rpcFor can fail synchronously. Publish only after all hosts have registered their reads.
    this.syncing = true;
    for (const host of online) {
      const id = host.profile.hostId;
      const catalog = this.catalogs.get(id) ?? new BotCatalog(host);
      this.catalogs.set(id, catalog);
      catalog.name = host.profile.name;
      if (refresh || !catalog.request || (discover && !catalog.discovering)) {
        catalog.listingPending = true;
        catalog.discovering = discover;
        catalog.statusPending = discover;
        catalog.capabilities = undefined;
        catalog.request = this.load(id, catalog, ++catalog.generation, includeLive);
        // Only the selected host's conversation pane also awaits this request.
        catalog.request.catch(() => {});
      }
      if (includeGroups && (refresh || !catalog.groupGeneration)) {
        catalog.groupsPending = true;
        this.loadGroups(id, catalog, ++catalog.groupGeneration);
      }
    }
    this.syncing = false;
    this.update();
  }

  stop(): void {
    this.catalogs.clear();
  }

  listingFor(hostId: string): Promise<DesktopBotList> | undefined {
    return this.catalogs.get(hostId)?.request;
  }

  private async loadGroups(id: string, catalog: BotCatalog, generation: number): Promise<void> {
    let groups: BotGroup[] = [];
    try {
      const listed = await this.client.rpcFor(id).groups.list();
      if (Array.isArray(listed)) {
        groups = listed.filter(group => typeof group?.id === 'string' && !!group.id &&
          typeof group.name === 'string' && !!group.name.trim() && Array.isArray(group.members));
      }
    } catch {
      // Older desktops can still serve bots.list. Never block that list on group support.
    }
    if (this.catalogs.get(id) === catalog && generation === catalog.groupGeneration) {
      catalog.groups = groups;
      catalog.groupsPending = false;
      this.update();
    }
  }

  private async readCapabilities(id: string): Promise<string[] | undefined> {
    try {
      const status = await this.client.rpcFor(id).status();
      return status?.capabilities ?? [];
    } catch {
      return undefined;
    }
  }

  private async load(id: string, catalog: BotCatalog, generation: number, includeLive: boolean): Promise<DesktopBotList> {
    const current = (): boolean => this.catalogs.get(id) === catalog && generation === catalog.generation;
    try {
      const rpc = this.client.rpcFor(id);
      // The background session inventory needs only bots.list. Interactive directories
      // also discover permissions, even when there are no conversations to summarize.
      const statusRead = catalog.discovering ? this.readCapabilities(id) : undefined;
      const listing = await rpc.listBots();
      if (!current()) {
        throw new RpcError('disconnected', 'Bot catalog read was superseded');
      }
      catalog.listing = listing;
      catalog.listingPending = false;
      catalog.live.clear();
      this.update();
      if (statusRead) {
        const capabilities = await statusRead;
        if (!current()) {
          throw new RpcError('disconnected', 'Bot catalog read was superseded');
        }
        catalog.statusPending = false;
        catalog.capabilities = capabilities;
        this.update();
        if (includeLive && listing.botsEnabled !== false && Array.isArray(listing.bots) &&
          listing.bots.length && catalog.capabilities?.includes(BOTS_MOBILE)) {
          this.loadLiveSummaries(id, catalog, current);
        }
        return { bots: listing.bots, botsEnabled: listing.botsEnabled, needsYou: listing.needsYou,
          needsYouAt: listing.needsYouAt, needsYouStaleInMs: listing.needsYouStaleInMs,
          botSidebarFolders: listing.botSidebarFolders, capabilities };
      }
      return listing;
    } catch (error) {
      if (current()) {
        catalog.listing = undefined;
        catalog.statusPending = false;
        catalog.listingPending = false;
        this.update();
      }
      throw error as Error;
    }
  }

  private async loadLiveSummaries(id: string, catalog: BotCatalog, current: () => boolean): Promise<void> {
    const rpc = this.client.rpcFor(id);
    const bots = (catalog.listing?.bots ?? []).slice(0, 8);
    let changed = false;
    for (const bot of bots) {
      if (!current()) {
        return;
      }
      try {
        const tree = await rpc.readBotChatTree(bot.id);
        if (!current()) {
          return;
        }
        const summary = summarizeBotLive(tree.chats ?? [], catalog.listing?.needsYou?.[bot.id] ?? 0);
        catalog.live.set(bot.id, {
          workingCount: summary.workingCount,
          liveState: summary.state,
          preview: summary.preview,
          lastActiveAt: summary.lastActiveAt
        });
        changed = true;
      } catch {
        // Older or busy hosts keep the basic list row.
      }
    }
    if (changed && current()) {
      this.update();
    }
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
      const creation = catalog.discovering ? botCreateTarget(hostId, catalog.name, catalog.epoch, listing,
        catalog.capabilities, catalog.listingPending || catalog.statusPending) : undefined;
      if (listing?.botsEnabled === false) {
        if (creation) hosts.push({ hostId, hostName: catalog.name, folders: [], groups: [], creation });
        return;
      }
      hosts.push({ hostId, hostName: catalog.name, folders: listing?.botSidebarFolders?.folders ?? [],
        groups: catalog.groups ?? [], creation });
      if (!listing || !Array.isArray(listing.bots)) {
        return;
      }
      for (const bot of listing.bots) {
        if (typeof bot?.id === 'string' && bot.id && typeof bot.name === 'string' && bot.name.trim()) {
          const key = scopedKey(hostId, bot.id);
          const count = listing.needsYou?.[bot.id] ?? 0;
          const needsYouCount = Number.isFinite(count) ? Math.max(0, count) : 0;
          const live = catalog.live.get(bot.id);
          rows.set(key, {
            key, hostId, hostName: catalog.name, bot,
            needsYou: needsYouCount > 0 || live?.liveState === 'needs-you',
            needsYouCount,
            workingCount: live?.workingCount ?? 0,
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

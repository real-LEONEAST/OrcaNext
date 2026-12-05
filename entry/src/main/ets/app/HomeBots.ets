import { agentNeedsYou, AgentActivityRow } from '../rpc/AgentActivity';
import { DesktopBot, DesktopBotList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostSnapshot, OrcaClientService } from './OrcaClientService';

export interface HomeBotRow {
  key: string;
  hostId: string;
  hostName: string;
  bot: DesktopBot;
  needsYou: boolean;
}

class BotCatalog {
  readonly epoch: number;
  name: string;
  listing?: DesktopBotList;
  loading = false;

  constructor(host: HostSnapshot) {
    this.epoch = host.connectionEpoch;
    this.name = host.profile.name;
  }
}

function scopedKey(hostId: string, id: string): string {
  return JSON.stringify([hostId, id]);
}

export function previewBots(bots: HomeBotRow[], agents: AgentActivityRow[]): HomeBotRow[] {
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
  }).slice(0, 3);
}

export class HomeBots {
  private readonly catalogs = new Map<string, BotCatalog>();
  private readonly client: OrcaClientService;
  private readonly publish: (rows: HomeBotRow[]) => void;

  constructor(client: OrcaClientService, publish: (rows: HomeBotRow[]) => void) {
    this.client = client;
    this.publish = publish;
  }

  sync(hosts: HostSnapshot[], refresh: boolean = false): void {
    const online = hosts.filter(host => host.state === ConnectionState.Connected);
    const epochs = new Map(online.map(host => [host.profile.hostId, host.connectionEpoch]));
    this.catalogs.forEach((catalog, id) => {
      if (epochs.get(id) !== catalog.epoch) {
        this.catalogs.delete(id);
      }
    });
    for (const host of online) {
      const id = host.profile.hostId;
      const catalog = this.catalogs.get(id);
      if (!catalog) {
        const next = new BotCatalog(host);
        this.catalogs.set(id, next);
        this.load(id, next);
      } else {
        catalog.name = host.profile.name;
        if (refresh) {
          this.load(id, catalog);
        }
      }
    }
    this.update();
  }

  stop(): void {
    this.catalogs.clear();
  }

  private async load(id: string, catalog: BotCatalog): Promise<void> {
    if (catalog.loading) {
      return;
    }
    catalog.loading = true;
    try {
      catalog.listing = await this.client.rpcFor(id).listBots();
    } catch {
      catalog.listing = undefined;
    } finally {
      catalog.loading = false;
      if (this.catalogs.get(id) === catalog) {
        this.update();
      }
    }
  }

  private update(): void {
    const rows = new Map<string, HomeBotRow>();
    this.catalogs.forEach((catalog, hostId) => {
      const listing = catalog.listing;
      if (!listing || !Array.isArray(listing.bots) || listing.botsEnabled === false) {
        return;
      }
      for (const bot of listing.bots) {
        if (typeof bot?.id === 'string' && bot.id && typeof bot.name === 'string' && bot.name.trim()) {
          const key = scopedKey(hostId, bot.id);
          rows.set(key, { key, hostId, hostName: catalog.name, bot, needsYou: (listing.needsYou?.[bot.id] ?? 0) > 0 });
        }
      }
    });
    this.publish(Array.from(rows.values()));
  }
}

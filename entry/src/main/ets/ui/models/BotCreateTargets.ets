import { RpcError } from '../../rpc/RpcConnection';
import type { HomeBotHost } from '../../app/HomeBots';
import { BOT_CREATE_CAP, BOT_GROUPS_CAP, BOTS_MOBILE } from '../../rpc/BotRpc';
import type { DesktopBotList } from '../../rpc/RuntimeRpc';

export type BotCreateKind = 'bot' | 'group';
export type BotCreateReason = 'loading' | 'unreadable' | 'disabled' | 'unsupported' | 'members' | 'ready';

export interface BotCreateTarget {
  hostId: string;
  hostName: string;
  epoch: number;
  mobile: boolean;
  bot: BotCreateReason;
  group: BotCreateReason;
}

export function botCreateTarget(hostId: string, hostName: string, epoch: number, listing?: DesktopBotList,
  capabilities?: string[], pending: boolean = false): BotCreateTarget {
  const mobile = Array.isArray(capabilities) && capabilities.includes(BOTS_MOBILE);
  const reason: BotCreateReason = pending ? 'loading' : listing?.botsEnabled === false ? 'disabled' :
    !hostId.trim() || listing?.botsEnabled !== true || !Array.isArray(listing.bots) ||
      !Array.isArray(capabilities) ? 'unreadable' :
      !mobile ? 'unsupported' : 'ready';
  // Count distinct, addressable local Bots before applying search, folders or display filters.
  const ids = new Set<string>();
  if (reason === 'ready') {
    for (const bot of listing!.bots) {
      if (typeof bot?.id === 'string' && bot.id.trim() && typeof bot.name === 'string' && bot.name.trim()) {
        ids.add(bot.id);
      }
    }
  }
  return {
    hostId, hostName, epoch, mobile: reason === 'ready',
    bot: reason !== 'ready' ? reason : capabilities!.includes(BOT_CREATE_CAP) ? 'ready' : 'unsupported',
    group: reason !== 'ready' ? reason : !capabilities!.includes(BOT_GROUPS_CAP) ? 'unsupported' :
      ids.size < 2 ? 'members' : ids.size !== listing!.bots.length ? 'unreadable' : 'ready'
  };
}

export function createTargets(hosts: HomeBotHost[], kind: BotCreateKind): BotCreateTarget[] {
  const targets: BotCreateTarget[] = [];
  for (const host of hosts) {
    const target = host.creation;
    if (target && target.hostId === host.hostId && (kind === 'bot' ? target.bot : target.group) === 'ready') {
      targets.push(target);
    }
  }
  return targets;
}

export type BotEntry = 'first' | 'both' | 'bot' | 'group' | 'none';

export function botEntry(hosts: HomeBotHost[], hasRows: boolean): BotEntry {
  const bot = createTargets(hosts, 'bot').length > 0;
  const group = createTargets(hosts, 'group').length > 0;
  if (!hasRows && bot) return 'first';
  return bot && group ? 'both' : bot ? 'bot' : group ? 'group' : 'none';
}

export interface BotSeed {
  purpose: string;
}

export interface BotCreateInput {
  name: string;
  agent: string;
  avatar?: string;
  seed?: BotSeed;
}

export const BOT_AVATARS: string[] = ['🤖', '🐳', '🐙', '🦊', '🌿', '🚀'];

// Same local presets as BotAvatar. Only an identifier, never image data, travels with bots.create.
export const BOT_MASCOTS: string[] = [
  'A1', 'B1', 'D1', 'E1', 'F1', 'G1', 'H1', 'H2', 'I1', 'J1',
  'K2', 'L2', 'M1', 'N1', 'O1', 'P3', 'Q1', 'R3', 'S2', 'T1'
].map(id => 'mascot:' + id);

export function randomBotAvatar(previous: string = ''): string {
  const choices = BOT_MASCOTS.filter(id => id !== previous);
  return choices[Math.floor(Math.random() * choices.length)] ?? BOT_AVATARS[0];
}

export function createUnconfirmed(error: Error): boolean {
  // A server fault is an answer. A missing or malformed receipt cannot safely be retried.
  return error instanceof RpcError && !error.remote &&
    ['timeout', 'disconnected', 'protocol'].includes(error.code);
}

export function validBotName(raw: string): boolean {
  const name = raw.trim();
  return name.length > 0 && name.length <= 64 && !/[\x00-\x1f\x7f-\x9f]/.test(raw);
}

export function botCreateInput(raw: string, agent: string, agents: string[], avatar: string,
  description: string): BotCreateInput | undefined {
  const purpose = description.trim();
  if (!validBotName(raw) || !agent.trim() || !agents.includes(agent) || purpose.length > 1000 ||
    (avatar && !BOT_AVATARS.includes(avatar) && !BOT_MASCOTS.includes(avatar))) {
    return undefined;
  }
  const params: BotCreateInput = { name: raw.trim(), agent };
  if (avatar) params.avatar = avatar;
  if (purpose) params.seed = { purpose };
  return params;
}

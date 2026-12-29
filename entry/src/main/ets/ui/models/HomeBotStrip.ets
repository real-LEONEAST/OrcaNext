import type { HomeBotHost, HomeBotRow } from '../../app/HomeBots';
import { AgentActivityRow, agentNeedsYou, agentRunning, chatPaneKey } from '../../rpc/AgentActivity';
import type { BotGroup, GroupMember } from '../../rpc/BotGroupsRpc';
import type { BotConversation, DesktopBot } from '../../rpc/RuntimeRpc';
import { botFolderWorktreeTarget } from '../../rpc/BotRpc';
import { homePinKey, HomePinState } from '../../storage/HomeBotPins';

export type StripStatus = 'needs-you' | 'working' | 'monitoring' | 'paused' | 'offline' | 'unread' | 'idle';

export interface StripFace {
  x: number;
  y: number;
  size: number;
  outline: number;
  bot?: DesktopBot;
  extra: number;
}

export interface StripItem {
  key: string;
  hostId: string;
  id: string;
  name: string;
  source: string;
  row?: HomeBotRow;
  faces: StripFace[];
  status: StripStatus;
  hasUnread?: boolean;
  workerCount?: number;
  unreadPanes?: number;
  time: number;
}

export function groupFaces(members: DesktopBot[]): StripFace[] {
  const scale = 54 / 28;
  const face = (index: number, x: number, y: number, size: number, front: boolean): StripFace => {
    const extra = index === 2 && members.length > 3 ? members.length - 2 : 0;
    return { x: x * scale, y: y * scale, size: size * scale, outline: front ? 1.5 * scale : 0,
      bot: extra ? undefined : members[index], extra };
  };
  switch (members.length) {
    case 0: return [];
    case 1: return [face(0, 2, 2, 24, false)];
    case 2: return [face(1, 10, 0, 18, false), face(0, 0, 10, 18, true)];
    default: return [face(1, 12, 0, 16, false), face(0, 0, 0, 16, true), face(2, 6, 12, 16, true)];
  }
}

class Activity {
  needsYou = false;
  ownWorking = false;
  monitoring = false;
  latestMainSettledAt = 0;
  workerRunningCount = 0;
  readonly unread = new Set<string>();
  time = 0;

  add(agent: AgentActivityRow, row?: HomeBotRow): void {
    this.needsYou = this.needsYou || agentNeedsYou(agent.status);
    const hasParent = typeof agent.parentPaneKey === 'string' && agent.parentPaneKey.trim().length > 0;
    const knownWorker = !!row?.workerPaneKeys?.length && !!agent.paneKey &&
      row.workerPaneKeys.includes(agent.paneKey);
    const isChildWorker = hasParent || knownWorker;
    const agentAt = Math.max(
      Number.isFinite(agent.time) && agent.time > 0 ? agent.time : 0,
      typeof agent.stateStartedAt === 'number' && Number.isFinite(agent.stateStartedAt) && agent.stateStartedAt > 0 ?
        agent.stateStartedAt : 0
    );
    if (isChildWorker) {
      if (agentRunning(agent.status)) {
        this.workerRunningCount += 1;
      }
    } else if (agent.status === 'working') {
      const idleAt = agent.paneKey ? row?.idlePaneTimes?.[agent.paneKey] : undefined;
      const supersededByIdle = typeof idleAt === 'number' && Number.isFinite(idleAt) && idleAt > 0 && agentAt <= idleAt;
      if (!supersededByIdle) {
        this.ownWorking = true;
      }
    } else if (agent.status === 'monitoring') {
      this.monitoring = true;
      if (agentAt > this.latestMainSettledAt) {
        this.latestMainSettledAt = agentAt;
      }
    } else if (agent.status === 'done' || agent.status === 'idle') {
      if (agentAt > this.latestMainSettledAt) {
        this.latestMainSettledAt = agentAt;
      }
    }
    const agentUnread = row?.liveState !== undefined ? (agent.paneUnread !== false && agent.unread) : agent.unread;
    if (!isChildWorker && agentUnread && agent.paneKey) {
      this.unread.add(agent.paneKey);
    }
    if (Number.isFinite(agent.time)) {
      this.time = Math.max(this.time, agent.time);
    }
  }

  hasUnread(offline: boolean, row?: HomeBotRow): boolean {
    if (!row || offline || row.bot.paused) {
      return false;
    }
    return this.unread.size > 0 || row.unread === true;
  }

  private replying(row?: HomeBotRow): boolean {
    if (this.ownWorking) {
      return true;
    }
    if (row && (row.liveState === 'replying' || (row.workingCount ?? 0) > 0)) {
      // Stale replying from an older chatTree snapshot must not mask a fresher settled or monitoring verdict.
      const staleReplying = this.latestMainSettledAt > 0 &&
        typeof row.lastActiveAt === 'number' && Number.isFinite(row.lastActiveAt) && row.lastActiveAt > 0 &&
        this.latestMainSettledAt > row.lastActiveAt;
      if (!staleReplying) {
        return true;
      }
    }
    return false;
  }

  status(offline: boolean, row?: HomeBotRow): StripStatus {
    if (this.needsYou || row?.needsYou || (row?.needsYouCount ?? 0) > 0 || row?.liveState === 'needs-you') {
      return 'needs-you';
    }
    if (this.replying(row)) {
      return 'working';
    }
    if (row?.bot.paused) {
      return 'paused';
    }
    if (offline) {
      return 'offline';
    }
    // A group pane's unread flag belongs to the member session, not the room.
    if (this.hasUnread(offline, row)) {
      return 'unread';
    }
    return this.monitoring ? 'monitoring' : 'idle';
  }
}

// The avatar summarizes the entire folder. Never infer that its home chat owns the dot.
export function otherUnreadChats(hostId: string, bot: DesktopBot, current: BotConversation,
  chats: BotConversation[], agents: AgentActivityRow[]): boolean {
  const folder = botFolderWorktreeTarget(bot.folderWorkspaceId).slice(3);
  const live = current.liveSessionId;
  if (!folder || !live) {
    return false;
  }
  const own = chats.find(chat => chat.liveSessionId === live);
  if (chats.some(chat => chat.liveSessionId !== live && chat.id !== current.id && chat.activityUnread === true)) {
    return true;
  }
  const pane = chatPaneKey(live);
  const original = own ? chatPaneKey(own.id) : pane;
  return agents.some(row => row.hostId === hostId && row.worktreeId === folder && row.paneUnread === true &&
    row.paneKey !== pane && row.paneKey !== original);
}

function scoped(hostId: string, id: string): string {
  return JSON.stringify([hostId, id]);
}

function groupItem(host: HomeBotHost, group: BotGroup, items: Map<string, StripItem>,
  panes: Map<string, AgentActivityRow>, offline: boolean): StripItem {
  const members: DesktopBot[] = [];
  for (const member of group.members) {
    const bot = items.get(homePinKey(host.hostId, 'bot', member?.botId))?.row?.bot;
    if (bot) {
      members.push(bot);
    }
  }
  if (Array.isArray(group.remoteMembers)) {
    for (const remote of group.remoteMembers) {
      if (remote?.botId && typeof remote.name === 'string' && remote.name.trim()) {
        members.push({ id: remote.botId, name: remote.name.trim() });
      }
    }
  }

  // Only sessions belonging to this room or one of its threads contribute.
  const activity = new Activity();
  const addSession = (member: GroupMember): void => {
    if (typeof member?.sessionId === 'string' && member.sessionId.trim()) {
      const agent = panes.get(scoped(host.hostId, chatPaneKey(member.sessionId)));
      if (agent) {
        activity.add(agent);
      }
    }
  };
  if (panes.size) {
    group.members.forEach(addSession);
    if (Array.isArray(group.threads)) {
      for (const thread of group.threads) {
        if (Array.isArray(thread?.members)) {
          thread.members.forEach(addSession);
        }
      }
    }
  }
  return { key: homePinKey(host.hostId, 'group', group.id), hostId: host.hostId, id: group.id,
    name: group.name, source: host.hostName, faces: groupFaces(members),
    status: activity.status(offline), time: activity.time };
}

function disambiguate(items: StripItem[]): void {
  const firstHost = new Map<string, string>();
  const duplicates = new Set<string>();
  for (const item of items) {
    const name = item.name.trim().toLowerCase();
    if (firstHost.has(name) && firstHost.get(name) !== item.hostId) {
      duplicates.add(name);
    } else {
      firstHost.set(name, item.hostId);
    }
  }
  for (const item of items) {
    item.source = duplicates.has(item.name.trim().toLowerCase()) ? item.source.trim() : '';
  }
}

export function homeBotStrip(rows: HomeBotRow[], hosts: HomeBotHost[], agents: AgentActivityRow[],
  pins: HomePinState, offlineHosts: Set<string> = new Set<string>()): StripItem[] {
  const folderAgents = new Map<string, AgentActivityRow[]>();
  const panes = new Map<string, AgentActivityRow>();
  for (const agent of agents) {
    if (typeof agent.worktreeId === 'string' && agent.worktreeId.startsWith('folder:')) {
      const key = scoped(agent.hostId, agent.worktreeId);
      const list = folderAgents.get(key) ?? [];
      list.push(agent);
      folderAgents.set(key, list);
    }
    if (agent.paneKey) {
      panes.set(scoped(agent.hostId, agent.paneKey), agent);
    }
  }
  const items = new Map<string, StripItem>();
  for (const row of rows) {
    const key = homePinKey(row.hostId, 'bot', row.bot.id);
    const folder = botFolderWorktreeTarget(row.bot.folderWorkspaceId).slice(3);
    const activity = new Activity();
    if (folder) {
      const list = folderAgents.get(scoped(row.hostId, folder)) ?? [];
      for (const agent of list) {
        activity.add(agent, row);
      }
    }
    const offline = offlineHosts.has(row.hostId);
    const workers = Math.max(row.workerCount ?? 0, activity.workerRunningCount);
    items.set(key, { key, hostId: row.hostId, id: row.bot.id, name: row.bot.name, source: row.hostName, row,
      faces: [], status: activity.status(offline, row), hasUnread: activity.hasUnread(offline, row),
      workerCount: workers, unreadPanes: activity.unread.size,
      time: Math.max(activity.time, row.lastActiveAt ?? 0) });
  }
  for (const host of hosts) {
    for (const group of host.groups) {
      const item = groupItem(host, group, items, panes, offlineHosts.has(host.hostId));
      items.set(item.key, item);
    }
  }

  const ordered = Array.from(items.values());
  disambiguate(ordered);
  const positions = new Map<string, number>();
  for (const key of pins.keys) {
    if (items.has(key) && !positions.has(key)) {
      positions.set(key, positions.size);
    }
  }
  const rank = (item: StripItem): number =>
    item.status === 'needs-you' ? -1 : positions.get(item.key) ?? positions.size;
  return ordered.sort((a, b) => {
    const priority = rank(a) - rank(b) || b.time - a.time;
    if (priority) {
      return priority;
    }
    // Untimed groups follow untimed Bots in the original directory order.
    if (!a.time && (!a.row || !b.row)) {
      return Number(!!b.row) - Number(!!a.row);
    }
    return a.name.localeCompare(b.name) || a.key.localeCompare(b.key);
  });
}

// Each cell owns its half-gutters. No trailing gap or partial fifth slot.
export function stripCellWidth(width: number, count: number, loaded: boolean): number {
  const columns = loaded ? Math.max(1, Math.min(4, count)) : 4;
  return Number.isFinite(width) && width > 0 ? width / columns : 0;
}

export function stripFadeStops(width: number, count: number, offset: number): number[] {
  const extent = (count - 4) * stripCellWidth(width, count, true);
  const fade = width > 0 ? Math.min(18 / width, 0.06) : 0;
  return [extent > 0 && offset > 0.5 ? fade : 0, extent - offset > 0.5 ? 1 - fade : 1];
}

export function stripPlaceholders(loaded: boolean, count: number): number {
  return loaded ? 0 : Math.max(0, 4 - count);
}

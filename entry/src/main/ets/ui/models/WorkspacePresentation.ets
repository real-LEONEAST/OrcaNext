import { AgentActivityRow, agentMonitoring, agentNeedsYou, agentRunning, agentWorking } from '../../rpc/AgentActivity';
import { HarnessKind, resolveHarnessKind } from '../../rpc/AgentHarness';
import { formatRelativeTime } from '../../rpc/BotRpc';
import type { Worktree } from '../../rpc/RuntimeRpc';
import type { SemanticStatus } from '../primitives/PrimitiveModels';

export function workspaceAgentsByTree(hostId: string, rows: AgentActivityRow[]): Map<string, AgentActivityRow[]> {
  const byTree = new Map<string, AgentActivityRow[]>();
  for (const row of rows) {
    if (row.hostId === hostId) {
      const agents = byTree.get(row.worktreeId) ?? [];
      agents.push(row);
      byTree.set(row.worktreeId, agents);
    }
  }
  return byTree;
}

export interface WorkspaceActivity {
  status: SemanticStatus;
  monitoring?: boolean;
  sleeping: boolean;
  unread: boolean;
  time: string;
  harnesses: HarnessKind[];
}

// Only use explicit sidebar facts when present on a raw listing. workspaceStatus is a user-defined column.
interface ActivityTree extends Worktree {
  hasHostSidebarActivity?: boolean;
  status?: string;
}

// The catalog can replay an old unread bit after the last pane was read.
// Cached previews alone cannot establish that all conversations were read.
export function workspaceUnread(agents: AgentActivityRow[], tree?: Worktree, manual: boolean = false): boolean {
  if (agents.some(agent => agent.unread)) return true;
  return tree?.isUnread === true && (manual || !agents.some(agent => !agent.previewPairing));
}

export function workspaceActivity(agents: AgentActivityRow[], now: number, tree?: Worktree,
  manual: boolean = false): WorkspaceActivity {
  let latest = tree?.lastActivityAt ?? 0;
  if (!Number.isFinite(latest)) {
    latest = 0;
  }
  const unread = workspaceUnread(agents, tree, manual);
  let needsYou = false;
  let running = false;
  let working = false;
  let monitoring = false;
  let sleeping = agents.length > 0;
  let hasCustomHarness = false;
  const harnesses: HarnessKind[] = [];
  for (const agent of agents) {
    if (Number.isFinite(agent.time)) {
      latest = Math.max(latest, agent.time);
    }
    needsYou = needsYou || agentNeedsYou(agent.status);
    running = running || agentRunning(agent.status);
    working = working || agentWorking(agent.status);
    monitoring = monitoring || agentMonitoring(agent.status);
    sleeping = sleeping && (agent.status === 'sleeping' || agent.status === 'asleep');
    if (harnesses.length < 3) {
      const kind = resolveHarnessKind(agent.agentType ?? '', agent.model);
      if (kind === 'generic') {
        hasCustomHarness = hasCustomHarness || (typeof agent.agentType === 'string' && !!agent.agentType.trim());
      } else if (!harnesses.includes(kind)) {
        harnesses.push(kind);
      }
    }
  }
  // One terminal mark for custom agents, without displacing known icons.
  if (hasCustomHarness && harnesses.length < 3) {
    harnesses.push('generic');
  }
  const status: SemanticStatus = needsYou ? 'question' : running ? 'working' : unread ? 'done' : 'idle';
  const facts = tree as ActivityTree | undefined;
  const inactive = facts?.hasHostSidebarActivity === false || (facts?.hasHostSidebarActivity === undefined &&
    (facts?.status === 'inactive' || sleeping));
  const summary: WorkspaceActivity = { status, sleeping: status === 'idle' && inactive, unread, time: formatRelativeTime(latest, now), harnesses };
  if (!needsYou && !working && monitoring) {
    summary.monitoring = true;
  }
  return summary;
}

export function sameWorkspaceActivity(left?: WorkspaceActivity, right?: WorkspaceActivity): boolean {
  return left === right || (!!left && !!right && left.status === right.status && !!left.monitoring === !!right.monitoring &&
    left.sleeping === right.sleeping && left.unread === right.unread && left.time === right.time &&
    left.harnesses.length === right.harnesses.length &&
    left.harnesses.every((kind, index) => kind === right.harnesses[index]));
}

// Search reveals matches without changing the normal outline, even when toggled during a search.
export class WorkspaceExpansion {
  private hostId = '';
  private query = '';
  private readonly toggled = new Set<string>();
  private readonly duringSearch = new Set<string>();

  begin(hostId: string, query: string): void {
    if (this.hostId !== hostId || this.query !== query) {
      this.duringSearch.clear();
    }
    this.hostId = hostId;
    this.query = query;
  }

  groupOpen(group: string): boolean {
    const key = JSON.stringify([this.hostId, 'group', group]);
    return !(this.query ? this.duringSearch : this.toggled).has(key);
  }

  treeOpen(id: string, childMatch: boolean): boolean {
    const key = JSON.stringify([this.hostId, 'tree', id]);
    const open = this.toggled.has(key) || (!!this.query && childMatch);
    return open !== this.duringSearch.has(key);
  }

  toggle(kind: 'group' | 'tree', id: string): void {
    const key = JSON.stringify([this.hostId, kind, id]);
    const target = this.query ? this.duringSearch : this.toggled;
    if (!target.delete(key)) {
      target.add(key);
    }
  }
}

export function projectBadgeColor(value?: string): string {
  const hex = value?.trim().replace(/^#/, '') ?? '';
  if (/^[0-9a-f]{3}$/i.test(hex)) {
    return '#' + hex.split('').map(char => char + char).join('');
  }
  return /^[0-9a-f]{6}$/i.test(hex) ? '#' + hex : '#737373';
}

export function projectGlyphColor(value: string | undefined, dark: boolean): string {
  const hex = projectBadgeColor(value);
  const channels = [1, 3, 5].map(offset => Number.parseInt(hex.slice(offset, offset + 2), 16));
  const linear = channels.map(channel => {
    const c = channel / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  });
  const luminance = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
  if (dark ? luminance >= 0.18 : luminance <= 0.24) {
    return hex;
  }
  return '#' + channels.map(channel =>
    Math.round((channel + (dark ? 255 : 0)) / 2).toString(16).padStart(2, '0')).join('');
}

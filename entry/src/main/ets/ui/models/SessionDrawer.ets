import type { Repo, RepoList, SessionTab, Worktree, WorktreeList } from '../../rpc/RuntimeRpc';
import type { SharedCatalog } from '../../app/SharedCatalog';
import { AgentActivityRow, agentNeedsYou, agentRunning } from '../../rpc/AgentActivity';
import { distinctWorktreeBranch } from './RecentWorktrees';

export function drawerTitle(tree: Worktree, fallback: string): string {
  return tree.displayName?.trim() || tree.name?.trim() || fallback;
}

export function drawerSubtitle(tree: Worktree, repo?: Repo): string {
  const branch = distinctWorktreeBranch(tree);
  if (branch && branch !== 'HEAD') return branch;
  const project = repo?.displayName?.trim() ?? '';
  return project === drawerTitle(tree, '') ? '' : project;
}

export function drawerFiles(tree: Worktree): boolean {
  const id = tree.id?.trim();
  return !!id && id === tree.id && !tree.isArchived && !tree.removing &&
    localHost(tree.hostId) && localHost(tree.executionHostId) &&
    !/^(?:id:|runtime:|global-floating-terminal$)/.test(id) &&
    (id.startsWith('folder:') ? !!id.slice(7).trim() : !!tree.repoId?.trim());
}

export function drawerGit(tree: Worktree, repo?: Repo): boolean {
  return drawerFiles(tree) && !tree.id.startsWith('folder:') && (!repo?.kind || repo.kind === 'git');
}

export interface DrawerWorkspace {
  tree: Worktree;
  pending?: AgentActivityRow;
  time: number;
}

function validTime(time?: number): number {
  return typeof time === 'number' && Number.isFinite(time) && time > 0 ? time : 0;
}

function localHost(host?: string | null): boolean {
  return !host || host === 'local';
}

// Use only the current pairing's fresh in-memory inventory. Confirmed activity can fill a missing
// or truncated directory, never resurrect an archived, ambiguous or explicitly absent tree.
export function drawerWorkspaces(catalog: SharedCatalog, host: string, identity: string, epoch: number,
  current: string, rows: AgentActivityRow[], visible: (tree: Worktree) => boolean): DrawerWorkspace[] {
  if (!host || !identity || !current || !epoch || !catalog.isCategoryEnabled('workspaces')) return [];
  const listing = catalog.peek<WorktreeList>('workspaces', identity, host, epoch, JSON.stringify(['worktrees', '', null]));
  const repos = catalog.peek<RepoList>('workspaces', identity, host, epoch, 'repos');
  const excluded = new Set<string>();
  for (const repo of repos?.repos ?? []) {
    if (typeof repo.hiddenAt === 'number' || (repo.hostId !== host && !localHost(repo.hostId)) ||
      !localHost(repo.executionHostId) || repo.connectionId) {
      excluded.add(repo.id);
    }
  }
  const trees = new Map<string, Worktree>();
  const duplicate = new Set<string>();
  for (const tree of listing?.worktrees ?? []) {
    if (trees.has(tree.id)) duplicate.add(tree.id);
    trees.set(tree.id, tree);
  }
  const activity = new Map<string, number>();
  const pending = new Map<string, AgentActivityRow>();
  for (const row of rows) {
    const id = row.worktreeId;
    if (row.hostId !== host || row.previewPairing || row.tree.id !== id || !row.paneKey || !drawerFiles(row.tree)) continue;
    if ((!listing || listing.truncated) && !trees.has(id)) trees.set(id, row.tree);
    if (trees.get(id)?.repoId !== row.tree.repoId) continue;
    activity.set(id, Math.max(activity.get(id) ?? 0, validTime(row.time)));
    const prior = pending.get(id);
    if (agentNeedsYou(row.status) && (!prior || row.time > prior.time)) pending.set(id, row);
  }
  const choices: DrawerWorkspace[] = [];
  trees.forEach((tree, id) => {
    if (id === current || duplicate.has(id) || excluded.has(tree.repoId) ||
      !drawerFiles(tree) || !drawerTitle(tree, '') || !visible(tree)) return;
    const time = Math.max(validTime(tree.lastActivityAt) || validTime(tree.lastOutputAt), activity.get(id) ?? 0);
    choices.push({ tree, pending: pending.get(id), time });
  });
  return choices.sort((a, b) => Number(!!b.pending) - Number(!!a.pending) || b.time - a.time).slice(0, 3);
}

export function drawerTabState(tab: SessionTab): string {
  if (tab.type !== 'agent-session' && tab.type !== 'terminal') return '';
  const status = tab.type === 'terminal' ? tab.agentStatus : tab.chatStatus ?? tab.agentStatus;
  if (status?.restoredUnconfirmed) return '';
  if (status?.interrupted) return 'interrupted';
  const state = status?.state ?? tab.status ?? '';
  if (state === 'working' && status?.workingMode === 'monitoring') return 'monitoring';
  return state === 'needs-you' ? 'permission' : state;
}

export function drawerReadKey(tab: SessionTab): string {
  return JSON.stringify([tab.id, tab.type, tab.sessionId, tab.terminal, tab.parentTabId, tab.leafId, tab.incarnationId]);
}

export interface DrawerTabRow {
  tab: SessionTab;
  mode: string;
  state: string;
  unread: boolean;
  group: number;
  headingCount: number;
}

interface DrawerEntry {
  group: number;
  rows: DrawerTabRow[];
}

// One logical tab per terminal parent / browser page. Keep all selectable leaves and their own
// badges together, using the most urgent leaf for placement. A chat's TUI is an alternate view.
export function drawerTabRows(tabs: SessionTab[], reads: Map<string, number>,
  previous: DrawerTabRow[] = []): DrawerTabRow[] {
  const remaining = new Map<string, SessionTab>();
  for (const tab of tabs) {
    if (tab.id && !tab.closed) remaining.set(tab.id, tab);
  }
  const ordered: SessionTab[] = [];
  for (const row of previous) {
    const retained = remaining.get(row.tab.id);
    if (retained) {
      ordered.push(retained);
      remaining.delete(retained.id);
    }
  }
  remaining.forEach(tab => ordered.push(tab));
  const entries = new Map<string, DrawerEntry>();
  for (const tab of ordered) {
    const state = drawerTabState(tab);
    const group = agentNeedsYou(state) ? 0 : agentRunning(state) ? 1 : 2;
    const id = tab.type === 'browser' && tab.browserPageId ? 'web:' + tab.browserPageId :
      'tab:' + (tab.type === 'terminal' ? tab.parentTabId ?? tab.id : tab.id);
    const existing = entries.get(id);
    if (existing && tab.type !== 'terminal') continue;
    const entry: DrawerEntry = existing ?? { group, rows: [] };
    entry.group = Math.min(entry.group, group);
    const mode = tab.type === 'browser' ? 'browser' : tab.sessionId ? 'chat' :
      tab.type === 'terminal' || tab.terminal ? 'terminal' : 'unsupported';
    const time = validTime(tab.unreadAt);
    const unread = tab.unread === true && (tab.type === 'agent-session' || tab.type === 'terminal') &&
      (!time || time > (reads.get(drawerReadKey(tab)) ?? 0));
    entry.rows.push({ tab, mode, state, unread, group, headingCount: 0 });
    entries.set(id, entry);
  }
  const groups: DrawerEntry[][] = [[], [], []];
  entries.forEach(entry => groups[entry.group].push(entry));
  const result: DrawerTabRow[] = [];
  const showGroups = groups.filter(group => group.length > 0).length > 1;
  for (const group of groups) {
    if (showGroups && group.length) group[0].rows[0].headingCount = group.length;
    for (const entry of group) {
      for (const row of entry.rows) {
        row.group = entry.group;
        result.push(row);
      }
    }
  }
  return result;
}

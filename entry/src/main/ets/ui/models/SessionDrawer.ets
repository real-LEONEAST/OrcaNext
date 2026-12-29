import type { Repo, RepoList, Worktree, WorktreeList } from '../../rpc/RuntimeRpc';
import type { SharedCatalog } from '../../app/SharedCatalog';
import { AgentActivityRow, agentNeedsYou } from '../../rpc/AgentActivity';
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
  return !!id && !tree.isArchived && !/^(?:id:|runtime:|global-floating-terminal$)/.test(id) &&
    (id.startsWith('folder:') ? id.length > 7 : !!tree.repoId?.trim());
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
    if (repo.hiddenAt || !localHost(repo.hostId) || !localHost(repo.executionHostId) || repo.connectionId) {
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
    if (row.hostId !== host || row.previewPairing || row.tree.id !== id || !row.paneKey || row.tree.isArchived) continue;
    if ((!listing || listing.truncated) && !trees.has(id)) trees.set(id, row.tree);
    if (trees.get(id)?.repoId !== row.tree.repoId) continue;
    activity.set(id, Math.max(activity.get(id) ?? 0, validTime(row.time)));
    const prior = pending.get(id);
    if (agentNeedsYou(row.status) && (!prior || row.time > prior.time)) pending.set(id, row);
  }
  const choices: DrawerWorkspace[] = [];
  trees.forEach((tree, id) => {
    if (!id || id !== id.trim() || id === current || duplicate.has(id) || excluded.has(tree.repoId) ||
      tree.removing || !localHost(tree.hostId) || !localHost(tree.executionHostId) ||
      !drawerFiles(tree) || !drawerTitle(tree, '') || !visible(tree)) return;
    const time = Math.max(validTime(tree.lastActivityAt) || validTime(tree.lastOutputAt), activity.get(id) ?? 0);
    choices.push({ tree, pending: pending.get(id), time });
  });
  return choices.sort((a, b) => Number(!!b.pending) - Number(!!a.pending) || b.time - a.time).slice(0, 3);
}

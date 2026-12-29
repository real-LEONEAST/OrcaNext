import type { Repo, Worktree } from '../../rpc/RuntimeRpc';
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

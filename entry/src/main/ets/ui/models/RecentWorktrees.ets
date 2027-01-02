import { Repo, Worktree } from '../../rpc/RuntimeRpc';

export interface FeedCatalog {
  hostId: string;
  online: boolean;
  hostName?: string;
  repos?: Repo[];
  worktrees: Worktree[];
}

export interface RecentWorktree {
  key: string;
  hostId: string;
  worktree: Worktree;
  repoName: string;
  title: string;
  subtitle: string;
  hostSuffix: string;
}

export function worktreeTitle(tree: Worktree): string {
  return tree.displayName?.trim() || tree.name?.trim() || '工作区';
}

export function distinctWorktreeBranch(tree: Worktree): string {
  const branch = tree.branch?.trim().replace(/^refs\/heads\//, '') ?? '';
  return branch === worktreeTitle(tree).replace(/^refs\/heads\//, '') ? '' : branch;
}

export function recentWorktrees(catalogs: FeedCatalog[]): RecentWorktree[] {
  const unique = new Map<string, RecentWorktree>();
  for (const catalog of catalogs) {
    if (!catalog.online) {
      continue;
    }
    const repoNames = new Map(catalog.repos?.map((repo: Repo): [string, string] => [repo.id, repo.displayName]));
    const hostName = catalogs.length > 1 ? catalog.hostName?.trim() : '';
    for (const tree of catalog.worktrees) {
      if (!tree.isArchived) {
        const key = JSON.stringify([catalog.hostId, tree.id]);
        const existing = unique.get(key);
        if (!existing || activity(tree) > activity(existing.worktree)) {
          const repoName = repoNames.get(tree.repoId)?.trim() || repoNameFromPath(tree) || '未知仓库';
          const title = worktreeTitle(tree);
          const branch = distinctWorktreeBranch(tree);
          const subtitle = branch ? `${repoName} · ${branch}` : repoName;
          unique.set(key, { key, hostId: catalog.hostId, worktree: tree, repoName, title, subtitle,
            hostSuffix: hostName ? ` · ${hostName}` : '' });
        }
      }
    }
  }
  return Array.from(unique.values()).sort((left, right) =>
    activity(right.worktree) - activity(left.worktree) ||
    Number(!!right.worktree.isUnread) - Number(!!left.worktree.isUnread)).slice(0, 5);
}

export function repoNameFromPath(tree: Worktree): string {
  const parts = (tree.path ?? '').split(/[\\/]+/).filter(part => part && !/^[a-z]:$/i.test(part));
  // The primary checkout's path is the repository itself.
  return parts[parts.length - (tree.isMainWorktree ? 1 : 2)] ?? '';
}

function activity(tree: Worktree): number {
  const time = tree.lastActivityAt ?? tree.createdAt ?? 0;
  return Number.isFinite(time) ? time : 0;
}

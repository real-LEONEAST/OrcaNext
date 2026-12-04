import { Worktree } from '../../rpc/RuntimeRpc';

export interface FeedCatalog {
  hostId: string;
  online: boolean;
  worktrees: Worktree[];
}

export interface RecentWorktree {
  key: string;
  hostId: string;
  worktree: Worktree;
}

export function recentWorktrees(catalogs: FeedCatalog[]): RecentWorktree[] {
  const unique = new Map<string, RecentWorktree>();
  for (const catalog of catalogs) {
    if (!catalog.online) {
      continue;
    }
    for (const tree of catalog.worktrees) {
      if (!tree.isArchived) {
        const key = JSON.stringify([catalog.hostId, tree.id]);
        const existing = unique.get(key);
        if (!existing || activity(tree) > activity(existing.worktree)) {
          unique.set(key, { key, hostId: catalog.hostId, worktree: tree });
        }
      }
    }
  }
  return Array.from(unique.values()).sort((left, right) =>
    activity(right.worktree) - activity(left.worktree) ||
    Number(!!right.worktree.isUnread) - Number(!!left.worktree.isUnread)).slice(0, 5);
}

function activity(tree: Worktree): number {
  const time = tree.lastActivityAt ?? tree.createdAt ?? 0;
  return Number.isFinite(time) ? time : 0;
}

import type { Repo, Worktree } from './RuntimeRpc';

export interface SidebarOptions {
  hideSleepingWorkspaces?: boolean;
  alwaysShowDefaultBranchWorkspace?: boolean;
  hideWorkspacesFromOtherDevices?: boolean;
  hideDefaultBranchWorkspace?: boolean;
  hideAutomationGeneratedWorkspaces?: boolean;
  hideCliCreatedWorkspaces?: boolean;
  hideDetachedHeadWorkspaces?: boolean;
  filterRepoIds?: string[];
  visibleWorkspaceHostIds?: string[] | null;
}

export interface SidebarFacts {
  worktreeId: string;
  hostId?: string;
  workspaceKind?: string;
  hasHostSidebarActivity?: boolean;
  status?: string;
  liveTerminalCount?: number;
  unread?: boolean;
  desktopOtherClient?: boolean;
  defaultBranch?: boolean;
  automationCreated?: boolean;
  cliCreated?: boolean;
  detachedHead?: boolean;
  isMainWorktree?: boolean;
  isArchived?: boolean;
  removing?: boolean;
}

export function sidebarVisible(tree: Worktree, facts: SidebarFacts | undefined, view: SidebarOptions): boolean {
  if (facts?.removing || facts?.isArchived || (view.hideWorkspacesFromOtherDevices && facts?.desktopOtherClient)) {
    return false;
  }
  const host = facts?.hostId ?? 'local';
  if (Array.isArray(view.visibleWorkspaceHostIds) && !view.visibleWorkspaceHostIds.includes(host)) {
    return false;
  }
  if (facts?.workspaceKind === 'folder-workspace') {
    return true;
  }
  const branch = (tree.branch ?? '').replace(/^refs\/heads\//, '');
  const main = facts?.isMainWorktree ?? tree.isMainWorktree ?? (branch === 'main' || branch === 'master');
  if ((view.hideDefaultBranchWorkspace && (facts?.defaultBranch ?? (main && branch.trim() !== ''))) ||
    (view.hideAutomationGeneratedWorkspaces && facts?.automationCreated) ||
    (view.hideCliCreatedWorkspaces && facts?.cliCreated) ||
    (view.hideDetachedHeadWorkspaces && facts?.detachedHead) ||
    (Array.isArray(view.filterRepoIds) && view.filterRepoIds.length > 0 && !view.filterRepoIds.includes(tree.repoId))) {
    return false;
  }
  // Missing rows in a truncated or unsupported worktree.ps are not evidence of sleep.
  if (!facts || !view.hideSleepingWorkspaces || (main && view.alwaysShowDefaultBranchWorkspace !== false)) {
    return true;
  }
  return facts.hasHostSidebarActivity ?? (!!facts.unread ||
    (facts.status ? facts.status !== 'inactive' : (facts.liveTerminalCount ?? 1) > 0));
}

export class WorkspaceVisibility {
  private epoch = -1;
  private options: SidebarOptions = {};
  private selectedProjects: string[] = [];
  private hiddenProjects = new Set<string>();
  private facts = new Map<string, SidebarFacts>();

  private enter(epoch: number): void {
    if (epoch !== this.epoch) {
      this.epoch = epoch;
      this.options = {};
      this.selectedProjects = [];
      this.hiddenProjects.clear();
      this.facts.clear();
    }
  }

  setOptions(epoch: number, options: SidebarOptions): void {
    this.enter(epoch);
    this.selectedProjects = Array.isArray(options.filterRepoIds) ? options.filterRepoIds : [];
    this.options = {
      hideSleepingWorkspaces: options.hideSleepingWorkspaces,
      alwaysShowDefaultBranchWorkspace: options.alwaysShowDefaultBranchWorkspace,
      hideWorkspacesFromOtherDevices: options.hideWorkspacesFromOtherDevices,
      hideDefaultBranchWorkspace: options.hideDefaultBranchWorkspace,
      hideAutomationGeneratedWorkspaces: options.hideAutomationGeneratedWorkspaces,
      hideCliCreatedWorkspaces: options.hideCliCreatedWorkspaces,
      hideDetachedHeadWorkspaces: options.hideDetachedHeadWorkspaces,
      visibleWorkspaceHostIds: options.visibleWorkspaceHostIds,
      filterRepoIds: this.selectedProjects.filter(id => !this.hiddenProjects.has(id))
    };
  }

  setProjects(epoch: number, repos: Repo[]): void {
    this.enter(epoch);
    this.hiddenProjects = new Set(repos.filter(repo => typeof repo.hiddenAt === 'number').map(repo => repo.id));
    for (const repo of repos) {
      if (typeof repo.hiddenAt !== 'number') {
        this.hiddenProjects.delete(repo.id);
      }
    }
    this.options.filterRepoIds = this.selectedProjects.filter(id => !this.hiddenProjects.has(id));
  }

  setSnapshot(epoch: number, rows: SidebarFacts[]): void {
    this.enter(epoch);
    this.facts.clear();
    for (const row of rows) {
      if (row.worktreeId && (!row.hostId || row.hostId === 'local')) {
        this.facts.set(row.worktreeId, row);
      }
    }
  }

  visible(epoch: number, tree: Worktree): boolean {
    return epoch !== this.epoch || sidebarVisible(tree, this.facts.get(tree.id), this.options);
  }
}

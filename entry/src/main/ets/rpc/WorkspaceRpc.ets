import { FileOperations } from './FileOperations';
import { HostSession } from '../session/HostSession';
import type { Worktree, WorktreeCreateResult } from './RuntimeRpc';
import { RpcError } from './RpcConnection';

interface WorkspaceTarget { worktree: string }
interface FileTarget extends WorkspaceTarget { relativePath: string }
export interface DirectoryEntry { name: string; isDirectory: boolean; isSymlink?: boolean }
interface DirectoryParams extends FileTarget { limit: number; after?: DirectoryEntry }
export interface DirectoryPage { entries: DirectoryEntry[]; hasMore: boolean }
interface FileSearchParams extends WorkspaceTarget { query: string; limit: number }
interface FilePath { relativePath: string }
interface FileList { files: FilePath[] }
interface PathsExistParams extends WorkspaceTarget { relativePaths: string[] }
interface PathCheck { exists?: boolean }
export interface FilePreview {
  content?: string;
  truncated?: boolean;
  isBinary?: boolean;
  isImage?: boolean;
  mimeType?: string;
}

export interface GitChange { path: string; status: string; area?: string; oldPath?: string; conflictStatus?: string }
export interface GitStatus { entries: GitChange[]; branch?: string; head?: string; readError?: string }
interface GitDiffParams extends WorkspaceTarget {
  filePath: string;
  staged: boolean;
  compareAgainstHead?: boolean;
  oldPath?: string;
}
export interface GitDiff { kind: string; originalContent?: string; modifiedContent?: string; tooLarge?: boolean }
interface GitHistoryParams extends WorkspaceTarget { limit: number; skip: number }
export interface GitCommit { id: string; displayId?: string; subject?: string; author?: string; parentIds: string[] }
export interface GitHistory { items: GitCommit[]; hasMore?: boolean; skip?: number }
interface GitCommitParams extends WorkspaceTarget { commitOid: string; parentOid?: string }
interface GitCommitIndexParams extends WorkspaceTarget { commitId: string }
interface GitCommitChanges { entries: GitChange[] }
interface GitCommitDiffParams extends GitCommitParams { filePath: string; oldPath?: string }

export interface GitHubRepository { owner: string; repo: string; host?: string }
interface GitHubRepoParams { repo: string }
interface GitHubBranchParams extends GitHubRepoParams {
  branch: string;
  currentHeadOid?: string;
  linkedPRNumber?: number;
  reason: string;
  userRefresh?: boolean;
}
export interface PullRequest {
  number: number;
  title: string;
  state: string;
  headSha?: string;
  prRepo?: GitHubRepository;
  status?: string;
  reviewDecision?: string;
}
interface PullRequestReply extends PullRequest { kind?: string; pr?: PullRequest }
interface CheckParams extends GitHubRepoParams {
  prNumber: number;
  headSha: string;
  prRepo?: GitHubRepository;
  noCache?: boolean;
  userRefresh?: boolean;
  reason: string;
}
interface CheckDetailsParams extends GitHubRepoParams {
  prRepo?: GitHubRepository;
  checkRunId?: number;
  workflowRunId?: number;
  checkName: string;
}
export interface PrCheck {
  name: string;
  status: string;
  conclusion?: string | null;
  observedHeadSha?: string;
  checkRunId?: number | null;
  workflowRunId?: number | null;
}
export interface CheckStep { name: string; status?: string; conclusion?: string }
export interface CheckJob extends CheckStep { steps?: CheckStep[] }
export interface CheckAnnotation { path?: string; startLine?: number; message?: string }
export interface PrCheckDetails extends PrCheck {
  title?: string;
  summary?: string;
  text?: string;
  jobs?: CheckJob[];
  annotations?: CheckAnnotation[];
}

export interface WorktreeEdit {
  worktree: string;
  displayName?: string;
  isPinned?: boolean;
  isUnread?: boolean;
  acknowledgeAttention?: boolean;
  workspaceStatus?: string;
}

export interface WorkspaceStatusChoice { id: string; label: string }
interface WorkspaceView { workspaceStatuses?: WorkspaceStatusChoice[] }
interface WorkspaceViewReply { ui?: WorkspaceView }

export function workspacePath(raw: string): string {
  const value = raw.replace(/\\/g, '/');
  if (!value || value.length > 4096 || /[\u0000-\u001f\u007f:]/.test(value) ||
    value.split('/').some(part => !part || part === '.' || part === '..')) {
    return '';
  }
  return value;
}

export function workspaceReference(path: string): string {
  if (!/[\s@"']/.test(path)) {
    return '@' + path;
  }
  if (!path.includes('"')) {
    return '@"' + path + '"';
  }
  if (!path.includes("'")) {
    return "@'" + path + "'";
  }
  return '@"' + path.replace(/"/g, '\\"') + '"';
}

function requirePath(path: string): string {
  const allowed = workspacePath(path);
  if (!allowed) {
    throw new RpcError('invalid_argument', 'A path within this workspace is required');
  }
  return allowed;
}

export class WorkspaceRpc {
  private readonly session: HostSession;

  constructor(session: HostSession) {
    this.session = session;
  }

  files(worktree: string, epoch: number, caps: string[], active: () => boolean): FileOperations {
    return new FileOperations(this.session, worktree, epoch, caps, active);
  }

  async readDir(worktree: string, path: string, after?: DirectoryEntry): Promise<DirectoryPage> {
    const cursor: DirectoryEntry | undefined = after ? { name: after.name, isDirectory: after.isDirectory } : undefined;
    const params: DirectoryParams = { worktree, relativePath: path ? requirePath(path) : '', limit: 80, after: cursor };
    const result = await this.session.call('files.readDir', params);
    if (Array.isArray(result)) {
      return { entries: result as DirectoryEntry[], hasMore: false };
    }
    return result as DirectoryPage;
  }

  async searchFiles(worktree: string, query: string): Promise<string[]> {
    const params: FileSearchParams = { worktree, query: query.slice(0, 128), limit: 20 };
    let result: FileList;
    let legacy = false;
    try {
      result = await this.session.call('files.searchPaths', params) as FileList;
    } catch (error) {
      if (!(error instanceof RpcError) || (error.code !== 'method_not_found' && error.code !== 'unknown_method')) {
        throw error as Error;
      }
      const scope: WorkspaceTarget = { worktree };
      result = await this.session.call('files.list', scope) as FileList;
      legacy = true;
    }
    return result.files.map(file => workspacePath(file.relativePath ?? '')).filter(path => path &&
      (!legacy || path.toLowerCase().includes(query.toLowerCase()))).slice(0, 20);
  }

  async fileExists(worktree: string, path: string): Promise<boolean> {
    const params: PathsExistParams = { worktree, relativePaths: [requirePath(path)] };
    const result = await this.session.call('files.pathsExist', params) as PathCheck[];
    return result.length === 1 && result[0].exists === true;
  }

  async readFile(worktree: string, path: string): Promise<FilePreview> {
    const params: FileTarget = { worktree, relativePath: requirePath(path) };
    try {
      return await this.session.call('files.readPreview', params) as FilePreview;
    } catch (error) {
      if (!(error instanceof RpcError) || (error.code !== 'method_not_found' && error.code !== 'unknown_method')) {
        throw error as Error;
      }
      return await this.session.call('files.read', params) as FilePreview;
    }
  }

  async gitStatus(worktree: string): Promise<GitStatus> {
    const params: WorkspaceTarget = { worktree };
    return await this.session.call('git.status', params) as GitStatus;
  }

  async gitDiff(worktree: string, path: string, staged: boolean, oldPath?: string,
    compareAgainstHead?: boolean): Promise<GitDiff> {
    const params: GitDiffParams = { worktree, filePath: requirePath(path), staged,
      oldPath: oldPath ? requirePath(oldPath) : undefined, compareAgainstHead };
    return await this.session.call('git.diff', params) as GitDiff;
  }

  async gitHistory(worktree: string, skip: number): Promise<GitHistory> {
    const params: GitHistoryParams = { worktree, limit: 30, skip };
    return await this.session.call('git.history', params) as GitHistory;
  }

  async commitChanges(worktree: string, commit: GitCommit): Promise<GitCommitChanges> {
    const params: GitCommitIndexParams = { worktree, commitId: commit.id };
    return await this.session.call('git.commitCompare', params) as GitCommitChanges;
  }

  async commitDiff(worktree: string, commit: GitCommit, change: GitChange): Promise<GitDiff> {
    const params: GitCommitDiffParams = { worktree, commitOid: commit.id, parentOid: commit.parentIds[0],
      filePath: requirePath(change.path), oldPath: change.oldPath ? requirePath(change.oldPath) : undefined };
    return await this.session.call('git.commitDiff', params) as GitDiff;
  }

  async githubRepo(repo: string): Promise<GitHubRepository | null> {
    const params: GitHubRepoParams = { repo };
    return await this.session.call('github.repoSlug', params) as GitHubRepository | null;
  }

  async pullRequest(repo: string, branch: string, head?: string, linkedPR?: number,
    refresh: boolean = false): Promise<PullRequest | undefined> {
    const params: GitHubBranchParams = { repo, branch, currentHeadOid: head, linkedPRNumber: linkedPR,
      reason: refresh ? 'manual' : 'visible', userRefresh: refresh ? true : undefined };
    const result = await this.session.call('github.prForBranch', params) as PullRequestReply | null;
    if (!result || result.kind === 'no-pr') {
      return undefined;
    }
    const pr = result.kind === 'found' ? result.pr : result;
    if (!pr || !Number.isInteger(pr.number) || pr.number < 1) {
      throw new RpcError('pr_unavailable', 'The host could not read this branch’s pull request');
    }
    return pr;
  }

  async pullRequestChecks(repo: string, pr: PullRequest, refresh: boolean): Promise<PrCheck[]> {
    if (!pr.headSha) {
      throw new RpcError('pr_head_unavailable', 'The host did not provide the pull request revision');
    }
    const params: CheckParams = { repo, prNumber: pr.number, prRepo: pr.prRepo,
      headSha: pr.headSha, reason: refresh ? 'manual' : 'visible', noCache: refresh ? true : undefined,
      userRefresh: refresh ? true : undefined };
    const checks = await this.session.call('github.prChecks', params) as PrCheck[];
    if (!Array.isArray(checks)) {
      throw new RpcError('protocol', 'Invalid check list');
    }
    return checks;
  }

  async pullRequestCheck(repo: string, pr: PullRequest, check: PrCheck): Promise<PrCheckDetails> {
    const params: CheckDetailsParams = { repo, prRepo: pr.prRepo, checkRunId: check.checkRunId ?? undefined,
      workflowRunId: check.workflowRunId ?? undefined, checkName: check.name };
    return await this.session.call('github.prCheckDetails', params) as PrCheckDetails;
  }

  async updateWorktree(params: WorktreeEdit): Promise<Worktree> {
    const result = await this.session.call('worktree.set', params) as WorktreeCreateResult;
    return result.worktree;
  }

  async worktreeStatuses(): Promise<WorkspaceStatusChoice[]> {
    const reply = await this.session.call('ui.get') as WorkspaceViewReply;
    return (reply.ui?.workspaceStatuses ?? []).filter(row => !!row.id && !!row.label);
  }

  async sleepWorktree(worktree: string): Promise<void> {
    const params: WorkspaceTarget = { worktree };
    await this.session.call('worktree.sleep', params, 45000);
  }
}

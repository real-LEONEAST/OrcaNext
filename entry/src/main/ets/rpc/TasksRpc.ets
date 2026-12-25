import type { HostSession } from '../session/HostSession';
import {
  errorCodeOf,
  errorMessageOf,
  isDegradeCode,
  isUnauthorizedCode,
  parseTaskChecksReply,
  parseWorkItemsReply,
  TaskChecksPage,
  TaskItem,
  TaskListPage
} from '../ui/models/Batch3Routes';

interface WorkItemsParams {
  repo: string;
  limit: number;
  query?: string;
  page?: number;
  noCache?: boolean;
}

interface PrChecksParams {
  repo: string;
  prNumber: number;
  headSha: string;
  prRepo?: Object;
  reason: string;
  noCache?: boolean;
}

interface RepoIdentityParams {
  owner: string;
  repo: string;
  host?: string;
}

export class TasksRpc {
  private readonly session: HostSession;

  constructor(session: HostSession) {
    this.session = session;
  }

  async listWorkItems(repo: string, limit: number = 30, query?: string, page?: number,
    refresh: boolean = false): Promise<TaskListPage> {
    const repoSelector = repo.trim();
    if (!repoSelector || repoSelector.length > 4096) {
      return { status: 'unavailable', items: [], message: '请先选择一个代码仓库' };
    }
    const safeLimit = Number.isFinite(limit) ? Math.max(1, Math.min(100, Math.floor(limit))) : 30;
    const trimmedQuery = query && query.trim() ? query.trim().slice(0, 256) : undefined;
    const params: WorkItemsParams = {
      repo: repoSelector,
      limit: safeLimit,
      query: trimmedQuery,
      page: typeof page === 'number' && page > 0 ? Math.floor(page) : undefined,
      noCache: refresh ? true : undefined
    };
    try {
      const reply = await this.session.call('github.listWorkItems', params, 30000, false);
      return parseWorkItemsReply(reply, repoSelector);
    } catch (error) {
      return this.degradeList(error as Error);
    }
  }

  async prChecks(repo: string, item: TaskItem, refresh: boolean = false): Promise<TaskChecksPage> {
    const repoSelector = repo.trim() || item.repo.trim();
    if (!repoSelector || item.type !== 'pr' || !Number.isInteger(item.number) || item.number < 1) {
      return { status: 'unavailable', checks: [], message: '仅支持读取 PR 的检查状态' };
    }
    if (!item.headSha) {
      return { status: 'unavailable', checks: [], message: '缺少 PR 版本信息，无法读取检查状态' };
    }
    let prRepo: RepoIdentityParams | undefined = undefined;
    if (item.prRepo) {
      prRepo = { owner: item.prRepo.owner, repo: item.prRepo.repo,
        host: item.prRepo.host ? item.prRepo.host : undefined };
    }
    const params: PrChecksParams = {
      repo: repoSelector,
      prNumber: item.number,
      headSha: item.headSha,
      prRepo,
      reason: refresh ? 'manual' : 'visible',
      noCache: refresh ? true : undefined
    };
    try {
      const reply = await this.session.call('github.prChecks', params, 30000, false);
      return parseTaskChecksReply(reply);
    } catch (error) {
      const failure = error as Error;
      const code = errorCodeOf(failure);
      if (isDegradeCode(code)) {
        return { status: 'unavailable', checks: [], message: '当前主机版本不支持检查状态' };
      }
      if (isUnauthorizedCode(code)) {
        return { status: 'error', checks: [], message: '主机未授权访问 GitHub' };
      }
      return { status: 'error', checks: [], message: errorMessageOf(failure, '暂时无法读取检查状态') };
    }
  }

  private degradeList(failure: Error): TaskListPage {
    const code = errorCodeOf(failure);
    if (isDegradeCode(code)) {
      return { status: 'unavailable', items: [], message: '当前主机版本不支持任务列表' };
    }
    if (isUnauthorizedCode(code)) {
      return { status: 'unauthorized', items: [], message: '主机未授权访问 GitHub' };
    }
    return { status: 'error', items: [], message: errorMessageOf(failure, '暂时无法读取任务列表') };
  }
}

import type { HostSession } from '../session/HostSession';
import {
  errorCodeOf,
  isDegradeCode,
  isUnauthorizedCode,
  parseTaskChecksReply,
  parseWorkItemsReply,
  rejectsTaskQuery,
  TASK_QUERY_LIMIT,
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
    const trimmedQuery = query?.trim() || undefined;
    if (trimmedQuery && trimmedQuery.length > TASK_QUERY_LIMIT) {
      return { status: 'error', items: [], message: '搜索条件过长，请缩短后再试' };
    }
    const params: WorkItemsParams = {
      repo: repoSelector,
      limit: safeLimit,
      query: trimmedQuery,
      page: typeof page === 'number' && Number.isSafeInteger(page) && page > 0 ? page : undefined,
      noCache: refresh ? true : undefined
    };
    try {
      const reply = await this.session.call('github.listWorkItems', params, 30000, false);
      return parseWorkItemsReply(reply, repoSelector);
    } catch (error) {
      return this.degradeList(error as Error, !!trimmedQuery);
    }
  }

  async prChecks(repo: string, item: TaskItem, refresh: boolean = false): Promise<TaskChecksPage> {
    const repoSelector = item.repo.trim() || repo.trim();
    if (!repoSelector || repoSelector.length > 4096 || item.type !== 'pr' ||
      !Number.isSafeInteger(item.number) || item.number < 1) {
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
      return { status: 'error', checks: [], message: '暂时无法读取检查状态' };
    }
  }

  private degradeList(failure: Error, queried: boolean): TaskListPage {
    const code = errorCodeOf(failure).toLowerCase();
    if (isUnauthorizedCode(code)) {
      return { status: 'unauthorized', items: [], message: '主机未授权访问 GitHub' };
    }
    // Only a specific parameter rejection permits an unfiltered read. Never
    // turn network, authorization or method failures into a broader request.
    const parameterError = /^(invalid_params|invalid_arguments?|bad_request|unsupported|not_supported)$/.test(code);
    if (queried && (code === 'query_unsupported' || code === 'unsupported_query' ||
      (parameterError && rejectsTaskQuery(failure.message)))) {
      return { status: 'error', items: [], message: '', queryUnsupported: true };
    }
    if (isDegradeCode(code)) {
      return { status: 'unavailable', items: [], message: '当前主机版本不支持任务列表' };
    }
    return { status: 'error', items: [], message: '暂时无法读取任务列表' };
  }
}

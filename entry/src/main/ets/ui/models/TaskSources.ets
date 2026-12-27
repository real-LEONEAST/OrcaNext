import type { Repo } from '../../rpc/RuntimeRpc';
import type { TasksRpc } from '../../rpc/TasksRpc';
import { TaskItem, TaskListPage, TaskOrigin, taskUiKey } from './Batch3Routes';

export interface TaskSource extends TaskOrigin {
  key: string;
  selector: string;
  label: string;
  available: boolean;
}

function clean(value?: string | null): string {
  return typeof value === 'string' && !/[\u0000-\u001f\u007f]/.test(value) ? value.trim() : '';
}

function pathKey(path: string): string {
  if (!/^(?:[a-z]:[\\/]|\/|\\\\)/i.test(path) || path.length > 4096 || path.includes('://')) {
    return '';
  }
  return (/^(?:[a-z]:|\\\\)/i.test(path) ? path.replace(/\\/g, '/').toLowerCase() : path).replace(/\/+$/, '');
}

// Desktop-owned SSH checkouts can be addressed by id. A runtime needs a
// separately scoped RPC client, which is not part of the local repo catalog.
function executionHost(repo: Repo): string {
  const explicit = clean(repo.executionHostId);
  const connection = clean(repo.connectionId);
  if ((repo.executionHostId && !explicit) || (repo.connectionId && !connection)) {
    return 'unknown';
  }
  try {
    if (explicit.startsWith('ssh:')) {
      if (explicit.includes('|')) {
        return 'unknown';
      }
      const target = decodeURIComponent(explicit.slice(4));
      return target && (!connection || connection === target) ? 'ssh:' + encodeURIComponent(target) : 'unknown';
    }
    return explicit || (connection ? 'ssh:' + encodeURIComponent(connection) : 'local');
  } catch {
    return 'unknown';
  }
}

function repoName(repo: Repo): string {
  const name = clean(repo.displayName);
  return /[\\/@:?]|(?:token|password|secret)\s*=|^(?:gh[pousr]_|github_pat_)/i.test(name) ? '' : name.slice(0, 80);
}

export function taskSources(hostId: string, repos: Repo[], fixed: string = ''): TaskSource[] {
  const sources = new Map<string, TaskSource>();
  const paths = new Map<string, Set<string>>();
  const selectors = new Map<string, TaskSource>();
  const wanted = fixed.trim();
  const fixedPath = pathKey(wanted);
  let fixedKey = '';
  for (const repo of repos) {
    if (!repo || typeof repo !== 'object') {
      continue;
    }
    const id = clean(repo.id);
    const path = clean(repo.path);
    const legacy = pathKey(path);
    const owner = repo.hostId && repo.hostId !== 'local' ? clean(repo.hostId) : hostId;
    const execution = executionHost(repo);
    const label = repoName(repo);
    if (legacy) {
      // Check ambiguity against the whole catalog, including hidden entries.
      const matches = paths.get(legacy) ?? new Set<string>();
      matches.add(JSON.stringify([owner, execution, id, label, repo.kind, !!repo.hiddenAt]));
      paths.set(legacy, matches);
    }
    if (repo.hiddenAt || (repo.kind && repo.kind !== 'git') || (!id && !legacy) || id.length > 4093) {
      continue;
    }
    const selector = id ? 'id:' + id : path;
    const repoId = id || 'path:' + legacy;
    const key = JSON.stringify([owner, execution, repoId]);
    if (fixedPath && fixedPath === legacy && owner === hostId && execution === 'local') {
      fixedKey = key;
    }
    if (sources.has(key)) {
      continue;
    }
    const source: TaskSource = {
      hostId, executionHostId: execution, repoId, key, selector, label,
      available: owner === hostId && (execution === 'local' || (!!id && execution.startsWith('ssh:')))
    };
    if (source.available) {
      const previous = selectors.get(selector);
      if (previous) {
        // One selector cannot disambiguate two desktop-owned execution hosts.
        previous.available = false;
        source.available = false;
      }
      selectors.set(selector, source);
    }
    sources.set(key, source);
  }
  const rows = Array.from(sources.values());
  const names = new Map<string, number>();
  for (const source of rows) {
    if (!source.selector.startsWith('id:') && paths.get(pathKey(source.selector))?.size !== 1) {
      source.available = false;
    }
    names.set(source.label, (names.get(source.label) ?? 0) + 1);
  }
  // Never expose a path, connection string or raw id to distinguish names.
  const ordered = rows.slice().sort((a, b) => a.key < b.key ? -1 : 1);
  ordered.forEach((source: TaskSource, index: number) => {
    if (!source.label || names.get(source.label)! > 1) {
      source.label = '#' + (index + 1) + (source.label ? ' · ' + source.label : '');
    }
  });
  if (!wanted) {
    return rows;
  }
  if (wanted.startsWith('id:')) {
    return rows.filter(source => source.selector === wanted);
  }
  if (!fixedKey || paths.get(fixedPath)?.size !== 1) {
    return [];
  }
  return rows.filter(source => source.key === fixedKey);
}

export interface TaskSelection {
  key: string;
  sources: TaskSource[];
  reset: boolean;
}

export function selectTasks(catalog: TaskSource[], key: string): TaskSelection {
  const available = catalog.filter(source => source.available);
  const selected = available.find(source => source.key === key);
  return { key: selected?.key ?? '', sources: selected ? [selected] : available, reset: !!key && !selected };
}

export interface TaskRow {
  id: string;
  source: TaskSource;
  task: TaskItem;
}

export function sortTasks(rows: TaskRow[]): TaskRow[] {
  const byDate = rows.some(row => row.source.key !== rows[0].source.key) &&
    rows.every(row => row.task.createdAt > 0);
  return rows.sort((a, b) => (byDate ? b.task.createdAt - a.task.createdAt : 0) ||
    b.task.number - a.task.number || (a.id === b.id ? 0 : a.id < b.id ? -1 : 1));
}

const CONCURRENCY = 4;

class TaskSlots {
  active: number = 0;
  waiting: (() => void)[] = [];
}

const byHost = new Map<string, TaskSlots>();

// Keep a slot occupied until the actual RPC settles, even after a page change.
// Transfer it directly to the next waiter so a new refresh cannot jump the queue.
export async function withTaskSlot<T>(hostId: string, current: () => boolean, read: () => Promise<T>): Promise<T | undefined> {
  if (!current()) {
    return undefined;
  }
  const slots = byHost.get(hostId) ?? new TaskSlots();
  byHost.set(hostId, slots);
  if (slots.active < CONCURRENCY) {
    slots.active++;
  } else {
    await new Promise<void>(resolve => slots.waiting.push(resolve));
  }
  try {
    return current() ? await read() : undefined;
  } finally {
    const next = slots.waiting.shift();
    if (next) {
      next();
    } else if (--slots.active === 0) {
      byHost.delete(hostId);
    }
  }
}

export function taskLimit(count: number): number {
  return Math.max(1, Math.min(36, Math.floor(100 / count)));
}

export interface TaskFailure {
  source: TaskSource;
  status: 'incomplete' | 'unauthorized' | 'unavailable' | 'error';
  page: number;
}

export class TaskSnapshot {
  rows: TaskRow[] = [];
  failures: TaskFailure[] = [];
  total: number = 0;
  completed: number = 0;
  successful: number = 0;
  hasMore: boolean = false;
  firstPage: boolean = true;
}

class TaskCursor {
  source: TaskSource;
  page: number = 1;
  more: boolean = false;
  success: boolean = false;
  failure?: TaskFailure;

  constructor(source: TaskSource) {
    this.source = source;
  }
}

export type TaskRequest = 'initial' | 'refresh' | 'retry' | 'more';

// One instance per selection/generation. A retry revisits just the failed
// source and page, without discarding other sources or a successful half.
export class TaskSources {
  private readonly cursors: TaskCursor[];
  private readonly rows = new Map<string, TaskRow>();
  private readonly limit: number;
  private readonly rpc: TasksRpc;
  private firstPage: boolean = true;

  constructor(sources: TaskSource[], rpc: TasksRpc) {
    this.cursors = sources.filter(source => source.available).map(source => new TaskCursor(source));
    this.limit = taskLimit(this.cursors.length);
    this.rpc = rpc;
  }

  private accept(cursor: TaskCursor, result: TaskListPage): void {
    const source = cursor.source;
    cursor.more = false;
    if (result.status === 'ok') {
      cursor.success = true;
      this.firstPage = this.firstPage && cursor.page === 1;
      for (const task of result.items) {
        const id = taskUiKey(source, task);
        const previous = this.rows.get(id);
        if (!previous || task.updatedAt > previous.task.updatedAt) {
          this.rows.set(id, { id, source, task });
        }
      }
      if (!result.incomplete) {
        cursor.failure = undefined;
        cursor.more = result.items.length >= this.limit && cursor.page * this.limit < 1000;
        cursor.page++;
        return;
      }
    }
    cursor.failure = { source, status: result.status === 'ok' ? 'incomplete' : result.status, page: cursor.page };
  }

  private snapshot(completed: number, total: number): TaskSnapshot {
    const snapshot = new TaskSnapshot();
    snapshot.completed = completed;
    snapshot.total = total;
    snapshot.firstPage = this.firstPage;
    snapshot.rows = sortTasks(Array.from(this.rows.values()));
    for (const cursor of this.cursors) {
      if (cursor.failure) {
        snapshot.failures.push(cursor.failure);
      }
      if (cursor.success) {
        snapshot.successful++;
      }
      snapshot.hasMore = snapshot.hasMore || cursor.more;
    }
    return snapshot;
  }

  async load(request: TaskRequest, current: () => boolean, publish: (value: TaskSnapshot) => void,
    retryKey: string = ''): Promise<void> {
    const queue = this.cursors.filter(cursor => request === 'retry' ?
      !!cursor.failure && cursor.source.key === retryKey : request === 'more' ? cursor.more : cursor.page === 1);
    let next = 0;
    let completed = 0;
    if (current() && queue.length) {
      publish(this.snapshot(0, queue.length));
    }
    const worker = async (): Promise<void> => {
      while (current() && next < queue.length) {
        const cursor = queue[next++];
        const source = cursor.source;
        let result: TaskListPage | undefined;
        try {
          result = await withTaskSlot(source.hostId, current, () =>
            this.rpc.listWorkItems(source.selector, this.limit, '', cursor.page, request === 'refresh' || request === 'retry'));
        } catch {
          result = { status: 'error', items: [], message: '' };
        }
        if (!current() || !result) {
          return;
        }
        this.accept(cursor, result);
        completed++;
        if (completed === 1 || completed % CONCURRENCY === 0 || completed === queue.length) {
          publish(this.snapshot(completed, queue.length));
        }
      }
    };
    const workers: Promise<void>[] = [];
    for (let i = 0; i < Math.min(CONCURRENCY, queue.length); i++) {
      workers.push(worker());
    }
    await Promise.all(workers);
  }
}

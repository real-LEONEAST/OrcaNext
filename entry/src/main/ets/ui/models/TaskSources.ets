import type { Repo } from '../../rpc/RuntimeRpc';
import type { TasksRpc } from '../../rpc/TasksRpc';
import { TaskItem, TaskListPage, TaskOrigin, taskUiKey } from './Batch3Routes';
import { TaskQuery, TaskStream } from './TaskFilters';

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
  keys: string[];
  sources: TaskSource[];
  reset: boolean;
  lost: number;
}

export function selectTasks(catalog: TaskSource[], key: string | string[]): TaskSelection {
  const available = catalog.filter(source => source.available);
  const wanted = new Set<string>(typeof key === 'string' ? (key ? [key] : []) : key);
  const selected = available.filter(source => wanted.has(source.key));
  const keys = selected.length === available.length ? [] : selected.map(source => source.key).sort();
  return {
    key: keys.length === 1 ? keys[0] : '', keys, sources: keys.length ? selected : available,
    reset: wanted.size > 0 && !selected.length, lost: wanted.size - selected.length
  };
}

export interface TaskRow {
  id: string;
  source: TaskSource;
  task: TaskItem;
  stream: TaskStream;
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
  key: string;
  stream: TaskStream;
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
  loadedOnly: boolean = false;
  personalUnsupported: boolean = false;
  newestBoundary: number = 0;
}

class TaskCursor {
  readonly source: TaskSource;
  readonly plan: TaskQuery;
  readonly key: string;
  readonly items = new Map<string, TaskItem>();
  page: number = 1;
  more: boolean = false;
  success: boolean = false;
  loadedOnly: boolean = false;
  boundary: number = 0;
  failure?: TaskFailure;
  private added: boolean = false;

  constructor(source: TaskSource, plan: TaskQuery) {
    this.source = source;
    this.plan = plan;
    this.key = plan.stream === 'list' ? source.key : JSON.stringify([source.key, plan.stream]);
  }

  restartUnfiltered(): void {
    this.loadedOnly = true;
    this.items.clear();
    this.page = 1;
    this.more = false;
    this.success = false;
    this.failure = undefined;
    this.added = false;
  }

  accept(result: TaskListPage, limit: number): void {
    this.more = false;
    if (result.status === 'ok') {
      this.success = true;
      const remaining = 1000 - (this.page - 1) * limit;
      const items = result.items.slice(0, Math.min(limit, remaining));
      for (const item of items) {
        const id = taskUiKey(this.source, item);
        const previous = this.items.get(id);
        if (!previous || item.updatedAt > previous.updatedAt) {
          this.items.set(id, item);
        }
        this.added = this.added || !previous;
      }
      // Count raw keys per stream, even when hidden by local filtering or
      // deduplicated into another group. A partial page may add them on retry.
      if (!result.incomplete) {
        this.failure = undefined;
        this.more = this.added && items.length === limit && remaining > limit;
        this.boundary = this.more ? Math.min(...items.map(item => item.createdAt)) : 0;
        this.added = false;
        this.page++;
        return;
      }
    }
    this.failure = {
      source: this.source, key: this.key, stream: this.plan.stream,
      status: result.status === 'ok' ? 'incomplete' : result.status, page: this.page
    };
  }
}

export type TaskRequest = 'initial' | 'refresh' | 'retry' | 'more';

// One generation owns independent cursors for each repository and stream.
// The no-filter constructor still issues the original empty query.
export class TaskSources {
  private readonly cursors: TaskCursor[] = [];
  private readonly unsupported = new Set<string>();
  private readonly limit: number;
  private readonly rpc: TasksRpc;
  private readonly multiRepo: boolean;

  constructor(sources: TaskSource[], rpc: TasksRpc, plans: TaskQuery[] = [new TaskQuery()]) {
    const available = sources.filter(source => source.available);
    for (const source of available) {
      for (const plan of plans) {
        this.cursors.push(new TaskCursor(source, plan));
      }
    }
    this.limit = taskLimit(available.length);
    this.multiRepo = available.length > 1;
    this.rpc = rpc;
  }

  private snapshot(pending: Map<string, number>, initial: boolean): TaskSnapshot {
    const snapshot = new TaskSnapshot();
    snapshot.total = pending.size;
    pending.forEach((count: number) => {
      if (!count) {
        snapshot.completed++;
      }
    });
    snapshot.personalUnsupported = this.unsupported.size > 0;
    const rows = new Map<string, TaskRow>();
    for (const cursor of this.cursors) {
      const source = cursor.source;
      // Wait for sibling replies before publishing personal data: an ignored
      // query may only become obvious when the Issue stream returns PRs.
      if (this.unsupported.has(source.key) ||
        (initial && cursor.plan.stream !== 'list' && pending.get(source.key))) {
        continue;
      }
      if (cursor.failure) {
        snapshot.failures.push(cursor.failure);
      }
      if (cursor.success) {
        snapshot.successful++;
      }
      snapshot.loadedOnly = snapshot.loadedOnly || cursor.loadedOnly;
      snapshot.firstPage = snapshot.firstPage && cursor.page <= 2;
      snapshot.hasMore = snapshot.hasMore || cursor.more;
      if (this.multiRepo && cursor.more) {
        snapshot.newestBoundary = Math.max(snapshot.newestBoundary, cursor.boundary);
      }
      // Cursor order fixes group priority. Content freshness is independent
      // of both that priority and the order in which requests completed.
      cursor.items.forEach((task: TaskItem, id: string) => {
        if (cursor.loadedOnly && !cursor.plan.matchesLoaded(task, source.label)) {
          return;
        }
        const existing = rows.get(id);
        if (!existing || task.updatedAt > existing.task.updatedAt) {
          rows.set(id, { id, task, source, stream: existing?.stream ?? cursor.plan.stream });
        }
      });
    }
    snapshot.rows = sortTasks(Array.from(rows.values()));
    if (snapshot.loadedOnly || snapshot.rows.some(row => !row.task.createdAt)) {
      snapshot.newestBoundary = 0;
    }
    return snapshot;
  }

  private async read(cursor: TaskCursor, current: () => boolean, refresh: boolean): Promise<void> {
    const source = cursor.source;
    const active = (): boolean => current() && !this.unsupported.has(source.key);
    const fetchPage = async (): Promise<TaskListPage | undefined> => {
      try {
        return await withTaskSlot(source.hostId, active, () => this.rpc.listWorkItems(source.selector,
          this.limit, cursor.loadedOnly ? '' : cursor.plan.query, cursor.page, refresh));
      } catch {
        return { status: 'error', items: [], message: '' };
      }
    };
    let result = await fetchPage();
    if (!result || !active()) {
      return;
    }
    if (!cursor.loadedOnly && cursor.plan.query && (result.queryUnsupported ||
      (result.status === 'ok' && result.items.some(item => !cursor.plan.accepts(item))))) {
      if (cursor.plan.stream !== 'list') {
        this.unsupported.add(source.key);
        return;
      }
      cursor.restartUnfiltered();
      result = await fetchPage();
    }
    if (result && active()) {
      cursor.accept(result, this.limit);
    }
  }

  async load(request: TaskRequest, current: () => boolean, publish: (value: TaskSnapshot) => void,
    retryKey: string = ''): Promise<void> {
    const queue = this.cursors.filter(cursor => !this.unsupported.has(cursor.source.key) &&
      (request === 'retry' ? !!cursor.failure && cursor.key === retryKey :
        request === 'more' ? cursor.more : cursor.page === 1));
    const pending = new Map<string, number>();
    for (const cursor of queue) {
      pending.set(cursor.source.key, (pending.get(cursor.source.key) ?? 0) + 1);
    }
    let next = 0;
    let completed = 0;
    const initial = request === 'initial' || request === 'refresh';
    if (current() && queue.length) {
      publish(this.snapshot(pending, initial));
    }
    const worker = async (): Promise<void> => {
      while (current() && next < queue.length) {
        const cursor = queue[next++];
        await this.read(cursor, current, request === 'refresh' || request === 'retry');
        if (!current()) {
          return;
        }
        const key = cursor.source.key;
        pending.set(key, pending.get(key)! - 1);
        completed++;
        if (completed === 1 || completed % CONCURRENCY === 0 || completed === queue.length) {
          publish(this.snapshot(pending, initial));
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

import { TASK_QUERY_LIMIT, TaskItem } from './Batch3Routes';
import type { TaskRow } from './TaskSources';

export type TaskTab = 'forYou' | 'issue' | 'pr';
export type TaskStatus = 'open' | 'closed' | 'merged';
export type TaskSort = 'newest' | 'repository';
export type TaskStream = 'review' | 'mine' | 'assigned' | 'list';

export class TaskFilters {
  tab: TaskTab = 'forYou';
  allTypes: boolean = false;
  status: TaskStatus = 'open';
  sort: TaskSort = 'newest';
  keys: string[] = [];

  constructor(from?: TaskFilters) {
    if (from) {
      this.tab = from.tab;
      this.allTypes = from.allTypes;
      this.status = from.status;
      this.sort = from.sort;
      this.keys = from.keys.slice();
    }
  }
}

export function personalTasks(filters: TaskFilters): boolean {
  return !filters.allTypes && filters.tab === 'forYou';
}

export function taskBadge(filters: TaskFilters): number {
  return (filters.keys.length ? 1 : 0) + (filters.allTypes ? 1 : 0) +
    (filters.status !== 'open' ? 1 : 0) + (filters.sort !== 'newest' ? 1 : 0);
}

interface SearchTerm {
  raw: string;
  field: string;
  value: string;
}

// Preserve the original spelling for the host, including escapes and quoted
// phrases. An apostrophe inside a word (don't) must not swallow the next term.
function searchTerms(text: string): SearchTerm[] {
  const terms: SearchTerm[] = [];
  let quote = '';
  let start = 0;
  let value = '';
  for (let i = 0; i <= text.length; i++) {
    const c = text[i];
    if (i === text.length || (!quote && /\s/.test(c))) {
      if (i > start) {
        const raw = text.slice(start, i);
        const prefix = /^-?[a-z][a-z0-9-]*:(?!\/\/)/i.exec(raw);
        const field = prefix && value.length > prefix[0].length ? prefix[0].slice(0, -1).toLowerCase() : '';
        terms.push({ raw, field, value: (field ? value.slice(field.length + 1) : value).toLowerCase() });
      }
      start = i + 1;
      value = '';
    } else if (quote && c === '\\' && (text[i + 1] === quote || text[i + 1] === '\\')) {
      value += text[++i];
    } else if (quote === c) {
      quote = '';
    } else if (!quote && (c === '"' || (c === "'" && (i === start || text[i - 1] === ':')))) {
      quote = c;
    } else {
      value += c;
    }
  }
  return terms;
}

function typeOfTerm(term: SearchTerm): string {
  if (term.field !== 'is' && term.field !== 'type') {
    return '';
  }
  return term.value === 'pull-request' ? 'pr' :
    term.value === 'pr' || term.value === 'issue' ? term.value : '';
}

function stateOfTerm(term: SearchTerm): string {
  return (term.field === 'is' || term.field === 'state') &&
    /^(open|closed|merged|draft|all)$/.test(term.value) ? term.value : '';
}

function impliesPr(term: SearchTerm): boolean {
  return term.field === 'reviewed-by' || term.field === 'review-requested' ||
    stateOfTerm(term) === 'merged' || stateOfTerm(term) === 'draft';
}

export function withoutTaskPreset(text: string): string {
  return searchTerms(text).filter(term => !typeOfTerm(term) && !stateOfTerm(term)).map(term => term.raw).join(' ');
}

export class TaskQuery {
  stream: TaskStream;
  query: string;
  private scope: string = '';
  private state: string = '';
  private terms: SearchTerm[];

  constructor(query: string = '', stream: TaskStream = 'list') {
    this.query = query;
    this.stream = stream;
    this.terms = searchTerms(query);
    for (const term of this.terms) {
      this.scope = typeOfTerm(term) || this.scope;
      this.state = stateOfTerm(term) || this.state;
    }
  }

  accepts(item: TaskItem): boolean {
    if (this.scope && item.type !== this.scope) {
      return false;
    }
    if (this.state === 'open' && item.type === 'pr' && item.state === 'draft') {
      return true;
    }
    return !this.state || this.state === 'all' || item.state === this.state;
  }

  // Old hosts supply no viewer identity. Unknown predicates, including @me,
  // must never grant membership based on a guess about a display name.
  matchesLoaded(item: TaskItem, label: string): boolean {
    if (!this.accepts(item)) {
      return false;
    }
    const haystack = [item.title, label, '#' + item.number, item.author, ...item.labels].join(' ').toLowerCase();
    return this.terms.every(term => {
      if (typeOfTerm(term) || stateOfTerm(term)) {
        return true;
      }
      if (term.field === 'label') {
        return item.labels.some(name => name.toLowerCase() === term.value);
      }
      if (term.field === 'author') {
        return term.value !== '@me' && item.author.toLowerCase() === term.value;
      }
      return !term.field && haystack.includes(term.value);
    });
  }
}

export function taskQueries(filters: TaskFilters, text: string): TaskQuery[] {
  if (personalTasks(filters)) {
    return [
      new TaskQuery('review-requested:@me is:pr is:open', 'review'),
      new TaskQuery('author:@me is:pr is:open', 'mine'),
      new TaskQuery('assignee:@me is:issue is:open', 'assigned')
    ];
  }
  const input = text.trim();
  const terms = searchTerms(input);
  if (!terms.some(term => !!term.field)) {
    const preset = filters.allTypes ? '' : 'is:' + filters.tab + ' is:' + filters.status;
    return [new TaskQuery((preset + ' ' + input).trim())];
  }
  const types = terms.map(typeOfTerm);
  if (types.includes('pr') && types.includes('issue')) {
    const body = terms.filter(term => !typeOfTerm(term)).map(term => term.raw).join(' ');
    return [new TaskQuery(filters.allTypes ? body : ('is:' + filters.tab + ' ' + body).trim())];
  }
  if (types.includes('pr') || types.includes('issue')) {
    return [new TaskQuery(input)];
  }
  const scope = terms.some(impliesPr) ? 'pr' : filters.allTypes ? '' : filters.tab;
  return [new TaskQuery(scope ? 'is:' + scope + ' ' + input : input)];
}

export function taskQueryTooLong(filters: TaskFilters, text: string): boolean {
  return text.trim().length > TASK_QUERY_LIMIT || taskQueries(filters, text).some(q => q.query.length > TASK_QUERY_LIMIT);
}

export function taskLoadKey(filters: TaskFilters, text: string): string {
  return JSON.stringify([filters.keys.slice().sort(), filters.tab, filters.allTypes, filters.status,
    taskQueries(filters, text).map(q => q.query)]);
}

function blocked(task: TaskItem): boolean {
  return task.mergeable === 'CONFLICTING' || task.reviewDecision === 'CHANGES_REQUESTED' ||
    task.checksSummary?.state === 'failure' || (task.checksSummary?.failed ?? 0) > 0;
}

function personalOrder(a: TaskRow, b: TaskRow): number {
  const priority = a.stream === 'mine' ? Number(blocked(b.task)) - Number(blocked(a.task)) : 0;
  return priority || (b.task.createdAt || b.task.updatedAt) - (a.task.createdAt || a.task.updatedAt) ||
    b.task.number - a.task.number || a.id.localeCompare(b.id);
}

export interface TaskGroup {
  key: string;
  stream: TaskStream;
  label: string;
  rows: TaskRow[];
}

export function taskGroups(rows: TaskRow[], filters: TaskFilters, text: string, boundary: number = 0): TaskGroup[] {
  if (personalTasks(filters)) {
    const words = text.toLowerCase().trim().split(/\s+/);
    const streams: TaskStream[] = ['review', 'mine', 'assigned'];
    return streams.map((stream: TaskStream): TaskGroup => {
      const matches = rows.filter(row => {
        if (row.stream !== stream) {
          return false;
        }
        const searchable = (row.task.title + ' ' + row.source.label + ' #' + row.task.number).toLowerCase();
        return words.every(word => searchable.includes(word));
      });
      return { key: stream, stream, label: '', rows: matches.sort(personalOrder) };
    }).filter(group => group.rows.length > 0);
  }
  if (filters.sort === 'newest') {
    const visible = boundary ? rows.filter(row => row.task.createdAt >= boundary) : rows;
    return visible.length ? [{ key: 'list', stream: 'list', label: '', rows: visible }] : [];
  }
  const groups = new Map<string, TaskGroup>();
  for (const row of rows) {
    const source = row.source;
    let group = groups.get(source.key);
    if (!group) {
      group = { key: source.key, stream: 'list', label: source.label, rows: [] };
      groups.set(source.key, group);
    }
    group.rows.push(row);
  }
  const ordered = Array.from(groups.values());
  for (const group of ordered) {
    group.rows.sort((a, b) => b.task.number - a.task.number || a.id.localeCompare(b.id));
  }
  return ordered.sort((a, b) => a.label.localeCompare(b.label) || a.key.localeCompare(b.key));
}

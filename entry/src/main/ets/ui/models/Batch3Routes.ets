export type ArtifactAvailabilityStatus = 'available' | 'disabled' | 'unavailable' | 'error';

export interface ArtifactAvailabilityState {
  status: ArtifactAvailabilityStatus;
  message: string;
}

export type ArtifactListStatus = 'ok' | 'disabled' | 'unavailable' | 'error';

export interface ArtifactEntry {
  slug: string;
  title: string;
  originalFileName: string;
  sourceContentType: string;
  updatedAt: number;
  expiresAt: number;
  shareUrl: string;
  sourceKey: string;
  content: string;
}

export interface ArtifactListPage {
  status: ArtifactListStatus;
  artifacts: ArtifactEntry[];
  nextCursor: string;
  message: string;
}

export type ArtifactKind = 'markdown' | 'html' | 'text' | 'other';

interface ArtifactRaw {
  slug?: string;
  title?: string;
  originalFileName?: string;
  sourceContentType?: string;
  updatedAt?: number | string;
  expiresAt?: number | string;
  shareUrl?: string;
  sourceKey?: string;
  content?: string;
}

interface ArtifactListValueRaw {
  nextCursor?: string | null;
  artifacts?: ArtifactListEntryRaw[];
}

interface ArtifactListEntryRaw {
  shareUrl?: string;
  sourceKey?: string;
  content?: string;
  artifact?: ArtifactRaw;
}

interface ArtifactListReplyRaw {
  status?: string;
  value?: ArtifactListValueRaw;
  message?: string;
}

interface ArtifactAvailabilityRaw {
  available?: boolean;
  enabled?: boolean;
}

interface PublishedLinkRaw {
  shareUrl?: string;
  url?: string;
}

interface ErrorCodeRaw {
  code?: string;
  message?: string;
}

export function safeHttpUrl(raw?: string | null): string {
  if (typeof raw !== 'string') {
    return '';
  }
  const value = raw.trim();
  if (!value || value.length > 2048 || /[\u0000-\u001f\u007f\s]/.test(value)) {
    return '';
  }
  if (!/^https?:\/\/[A-Za-z0-9.-]+(?::\d+)?(?:[/?#]|$)/i.test(value)) {
    return '';
  }
  return value;
}

export function artifactTimeMs(raw?: number | string | null): number {
  if (typeof raw === 'number') {
    if (!Number.isFinite(raw) || raw <= 0) {
      return 0;
    }
    return raw < 100000000000 ? raw * 1000 : raw;
  }
  if (typeof raw === 'string' && raw.trim()) {
    const parsed = Date.parse(raw);
    return Number.isFinite(parsed) && parsed > 0 ? parsed : 0;
  }
  return 0;
}

export function artifactKind(contentType?: string | null, fileName?: string | null): ArtifactKind {
  const type = (contentType ?? '').toLowerCase();
  const name = (fileName ?? '').toLowerCase();
  if (type.includes('markdown') || /\.(?:md|markdown|mdx)$/.test(name)) {
    return 'markdown';
  }
  if (type.includes('html') || /\.(?:html?|xhtml)$/.test(name)) {
    return 'html';
  }
  if (type.startsWith('text/') || /\.(?:txt|log|json|csv|ya?ml|xml|ini|toml|ts|tsx|js|ets|css|sh|py|rs|go)$/.test(name)) {
    return 'text';
  }
  return 'other';
}

export function artifactOpenMode(kind: ArtifactKind): 'markdown' | 'link' {
  return kind === 'markdown' ? 'markdown' : 'link';
}

export function artifactKindLabel(kind: ArtifactKind): string {
  switch (kind) {
    case 'markdown': return 'Markdown';
    case 'html': return 'HTML';
    case 'text': return '文本';
    default: return '文件';
  }
}

export function parseArtifactAvailability(reply: Object | null | undefined): ArtifactAvailabilityState {
  if (reply === null || reply === undefined) {
    return { status: 'disabled', message: '当前主机未开启产物分享' };
  }
  if (typeof reply === 'boolean') {
    return reply ? { status: 'available', message: '' } :
      { status: 'disabled', message: '当前主机未开启产物分享' };
  }
  const raw = reply as ArtifactAvailabilityRaw;
  const available = raw.available === true || raw.enabled === true;
  return available ? { status: 'available', message: '' } :
    { status: 'disabled', message: '当前主机未开启产物分享' };
}

export function parseArtifactListReply(reply: Object | null | undefined): ArtifactListPage {
  if (reply === null || reply === undefined) {
    return { status: 'unavailable', artifacts: [], nextCursor: '', message: '当前主机版本不支持产物列表' };
  }
  const raw = reply as ArtifactListReplyRaw;
  const status = typeof raw.status === 'string' ? raw.status : 'ok';
  if (status === 'disabled') {
    return { status: 'disabled', artifacts: [], nextCursor: '', message: '当前主机未开启产物分享' };
  }
  if (status !== 'ok') {
    return {
      status: status === 'error' ? 'error' : 'unavailable',
      artifacts: [],
      nextCursor: '',
      message: typeof raw.message === 'string' && raw.message ? '暂时无法读取产物' : '暂时无法读取产物'
    };
  }
  const value = raw.value;
  const rows = value && Array.isArray(value.artifacts) ? value.artifacts : [];
  const artifacts: ArtifactEntry[] = [];
  for (let index = 0; index < rows.length; index++) {
    const entry = rows[index];
    if (!entry || !entry.artifact) {
      continue;
    }
    const artifact = entry.artifact;
    const slug = typeof artifact.slug === 'string' ? artifact.slug.trim() : '';
    if (!slug || slug.length > 512) {
      continue;
    }
    const title = typeof artifact.title === 'string' && artifact.title.trim() ? artifact.title.trim() : slug;
    artifacts.push({
      slug,
      title,
      originalFileName: typeof artifact.originalFileName === 'string' ? artifact.originalFileName : '',
      sourceContentType: typeof artifact.sourceContentType === 'string' ? artifact.sourceContentType : '',
      updatedAt: artifactTimeMs(artifact.updatedAt),
      expiresAt: artifactTimeMs(artifact.expiresAt),
      shareUrl: safeHttpUrl(entry.shareUrl ?? artifact.shareUrl),
      sourceKey: typeof entry.sourceKey === 'string' ? entry.sourceKey : '',
      content: typeof entry.content === 'string' ? entry.content : (typeof artifact.content === 'string' ? artifact.content : '')
    });
  }
  return {
    status: 'ok',
    artifacts,
    nextCursor: value && typeof value.nextCursor === 'string' ? value.nextCursor : '',
    message: ''
  };
}

export function parsePublishedLink(reply: Object | null | undefined): string {
  if (typeof reply === 'string') {
    return safeHttpUrl(reply);
  }
  if (reply === null || reply === undefined) {
    return '';
  }
  const raw = reply as PublishedLinkRaw;
  return safeHttpUrl(raw.shareUrl ?? raw.url);
}

export function filterArtifacts(rows: ArtifactEntry[], query: string): ArtifactEntry[] {
  const needle = query.trim().toLowerCase();
  if (!needle) {
    return rows;
  }
  return rows.filter((row: ArtifactEntry) =>
    row.title.toLowerCase().includes(needle) || row.originalFileName.toLowerCase().includes(needle) ||
    row.slug.toLowerCase().includes(needle) || row.sourceContentType.toLowerCase().includes(needle));
}

export function artifactSubtitle(row: ArtifactEntry): string {
  const kind = artifactKindLabel(artifactKind(row.sourceContentType, row.originalFileName));
  const name = row.originalFileName || row.title;
  return kind + ' · ' + name;
}

export type TaskItemType = 'pr' | 'issue';

export interface TaskRepoIdentity {
  owner: string;
  repo: string;
  host: string;
}

export interface TaskCheckSummary {
  state: string;
  total: number;
  passed: number;
  failed: number;
  pending: number;
  neutral: number;
}

export interface TaskItem {
  id: string;
  type: TaskItemType;
  number: number;
  title: string;
  state: string;
  url: string;
  createdAt: number;
  updatedAt: number;
  labels: string[];
  author: string;
  branchName: string;
  headSha: string;
  prRepo?: TaskRepoIdentity;
  checksSummary?: TaskCheckSummary;
  mergeable?: string;
  reviewDecision?: string;
  repo: string;
}

// Keep the wire id intact. A task number is only unique within its source and kind.
export interface TaskOrigin {
  hostId: string;
  executionHostId: string;
  repoId: string;
}

export function taskUiKey(source: TaskOrigin, item: TaskItem): string {
  return JSON.stringify([source.hostId, source.executionHostId, source.repoId, item.type, item.number]);
}

export interface TaskCheckRow {
  name: string;
  status: string;
  conclusion: string;
  url: string;
  checkRunId: number;
  workflowRunId: number;
}

export type TaskCheckState = 'pass' | 'pending' | 'fail' | 'draft' | 'none';

export type TaskListStatus = 'ok' | 'unauthorized' | 'unavailable' | 'error';

export interface TaskListPage {
  status: TaskListStatus;
  items: TaskItem[];
  message: string;
  incomplete?: boolean;
  queryUnsupported?: boolean;
}

export const TASK_QUERY_LIMIT = 256;

export type TaskChecksStatus = 'ok' | 'unavailable' | 'error';

export interface TaskChecksPage {
  status: TaskChecksStatus;
  checks: TaskCheckRow[];
  message: string;
}

interface WorkItemRaw {
  id?: string | number;
  type?: string;
  number?: number;
  title?: string;
  state?: string;
  url?: string;
  createdAt?: string | number;
  updatedAt?: string | number;
  labels?: string[];
  author?: string | null;
  branchName?: string;
  headSha?: string;
  prRepo?: TaskRepoRaw;
  checksSummary?: CheckSummaryRaw;
  mergeable?: string;
  reviewDecision?: string | null;
}

interface TaskRepoRaw {
  owner?: string;
  repo?: string;
  host?: string;
}

interface CheckSummaryRaw {
  state?: string;
  total?: number;
  passed?: number;
  failed?: number;
  pending?: number;
  neutral?: number;
}

interface WorkItemsErrorRaw {
  message?: string;
}

interface WorkItemsErrorsRaw {
  issues?: WorkItemsErrorRaw;
  prs?: WorkItemsErrorRaw;
}

interface WorkItemsReplyRaw {
  items?: WorkItemRaw[];
  errors?: WorkItemsErrorsRaw;
  message?: string;
  error?: string;
}

interface CheckRunRaw {
  name?: string;
  status?: string;
  conclusion?: string | null;
  url?: string | null;
  checkRunId?: number;
  workflowRunId?: number;
}

function safeCount(raw?: number): number {
  return typeof raw === 'number' && Number.isFinite(raw) && raw > 0 ? Math.floor(raw) : 0;
}

function parseRepoIdentity(raw?: TaskRepoRaw | null): TaskRepoIdentity | undefined {
  if (!raw || typeof raw !== 'object') {
    return undefined;
  }
  const owner = typeof raw.owner === 'string' ? raw.owner.trim() : '';
  const repo = typeof raw.repo === 'string' ? raw.repo.trim() : '';
  if (!owner || !repo) {
    return undefined;
  }
  return { owner, repo, host: typeof raw.host === 'string' ? raw.host.trim() : '' };
}

function parseCheckSummary(raw?: CheckSummaryRaw | null): TaskCheckSummary | undefined {
  if (!raw || typeof raw !== 'object' || typeof raw.state !== 'string') {
    return undefined;
  }
  return {
    state: raw.state,
    total: safeCount(raw.total),
    passed: safeCount(raw.passed),
    failed: safeCount(raw.failed),
    pending: safeCount(raw.pending),
    neutral: safeCount(raw.neutral)
  };
}

function parseWorkItem(raw: WorkItemRaw, repo: string): TaskItem | undefined {
  if (!raw || typeof raw !== 'object') {
    return undefined;
  }
  const number = raw.number;
  if (typeof number !== 'number' || !Number.isSafeInteger(number) || number <= 0) {
    return undefined;
  }
  const rawType = typeof raw.type === 'string' ? raw.type.toLowerCase() : '';
  const type: TaskItemType = rawType === 'pr' || rawType === 'pull_request' ? 'pr' : 'issue';
  const title = typeof raw.title === 'string' && raw.title.trim() ? raw.title.trim() : ('#' + number);
  const id = typeof raw.id === 'string' && raw.id ? raw.id : (typeof raw.id === 'number' ? raw.id.toString() : type + ':' + number);
  const labels = Array.isArray(raw.labels) ? raw.labels.filter((label: string) => typeof label === 'string' && label.length > 0).slice(0, 12) : [];
  return {
    id: id.length > 256 ? id.slice(0, 256) : id,
    type,
    number,
    title: title.length > 512 ? title.slice(0, 512) : title,
    state: typeof raw.state === 'string' ? raw.state.toLowerCase() : 'open',
    url: safeHttpUrl(raw.url),
    createdAt: artifactTimeMs(raw.createdAt),
    updatedAt: artifactTimeMs(raw.updatedAt),
    labels,
    author: typeof raw.author === 'string' ? raw.author : '',
    branchName: typeof raw.branchName === 'string' ? raw.branchName : '',
    headSha: typeof raw.headSha === 'string' ? raw.headSha : '',
    prRepo: parseRepoIdentity(raw.prRepo),
    checksSummary: parseCheckSummary(raw.checksSummary),
    mergeable: typeof raw.mergeable === 'string' ? raw.mergeable.toUpperCase() : undefined,
    reviewDecision: typeof raw.reviewDecision === 'string' ? raw.reviewDecision.toUpperCase() : undefined,
    repo
  };
}

export function rejectsTaskQuery(message?: string): boolean {
  if (typeof message !== 'string' || /unauthori[sz]ed|forbidden|permission denied|timed? ?out/i.test(message)) {
    return false;
  }
  return (/\bquery\b/i.test(message) && /unrecognized|unknown|unexpected|unsupported|not supported|not allowed|extra (?:field|key)/i.test(message)) ||
    (/(?:\b(review-requested|assignee|author)\b|@me\b)/i.test(message) && /unsupported|not supported/i.test(message));
}

export function parseWorkItemsReply(reply: Object | null | undefined, repo: string): TaskListPage {
  if (reply === null || reply === undefined) {
    return { status: 'unavailable', items: [], message: '当前主机版本不支持任务列表' };
  }
  if (typeof reply !== 'object') {
    return { status: 'error', items: [], message: '任务列表返回格式无效' };
  }
  const raw = reply as WorkItemsReplyRaw;
  const rows = raw.items;
  if ((!Array.isArray(rows) || !rows.length) && (rejectsTaskQuery(raw.error) ||
    rejectsTaskQuery(raw.errors?.issues?.message) || rejectsTaskQuery(raw.errors?.prs?.message))) {
    return { status: 'error', items: [], message: '', queryUnsupported: true };
  }
  if (!Array.isArray(rows)) {
    return { status: 'error', items: [], message: '任务列表返回格式无效' };
  }
  const items: TaskItem[] = [];
  for (let index = 0; index < rows.length; index++) {
    const item = parseWorkItem(rows[index], repo);
    if (item) {
      items.push(item);
    }
  }
  const incomplete = !!(raw.errors?.issues || raw.errors?.prs || raw.error) || items.length !== rows.length;
  if (!items.length && (raw.error || (raw.errors?.issues && raw.errors?.prs) || rows.length)) {
    return { status: 'error', items: [], message: '暂时无法读取任务列表' };
  }
  return { status: 'ok', items, incomplete, message: '' };
}

export function parseTaskChecksReply(reply: Object | null | undefined): TaskChecksPage {
  if (reply === null || reply === undefined) {
    return { status: 'unavailable', checks: [], message: '当前主机版本不支持检查状态' };
  }
  if (!Array.isArray(reply)) {
    return { status: 'error', checks: [], message: '检查状态返回格式无效' };
  }
  const raw = reply as CheckRunRaw[];
  const checks: TaskCheckRow[] = [];
  for (let index = 0; index < raw.length && index < 100; index++) {
    const row = raw[index];
    if (!row || typeof row !== 'object') {
      continue;
    }
    const name = typeof row.name === 'string' ? row.name.trim() : '';
    if (!name) {
      continue;
    }
    checks.push({
      name: name.length > 256 ? name.slice(0, 256) : name,
      status: typeof row.status === 'string' ? row.status.toLowerCase() : '',
      conclusion: typeof row.conclusion === 'string' ? row.conclusion.toLowerCase() : '',
      url: safeHttpUrl(row.url),
      checkRunId: safeCount(row.checkRunId),
      workflowRunId: safeCount(row.workflowRunId)
    });
  }
  return { status: 'ok', checks, message: '' };
}

export function checkRunState(status?: string, conclusion?: string | null): TaskCheckState {
  const state = (status ?? '').toLowerCase();
  const result = (conclusion ?? '').toLowerCase();
  if (result === 'success') {
    return 'pass';
  }
  if (result === 'failure' || result === 'cancelled' || result === 'timed_out' || result === 'action_required') {
    return 'fail';
  }
  if (state === 'queued' || state === 'in_progress' || state === 'pending' || result === 'pending') {
    return 'pending';
  }
  if (state === 'completed' && (result === 'neutral' || result === 'skipped' || !result)) {
    return 'none';
  }
  return 'none';
}

export function checkSummaryState(raw?: string | null): TaskCheckState {
  switch ((raw ?? '').toLowerCase()) {
    case 'success': return 'pass';
    case 'failure': return 'fail';
    case 'pending': return 'pending';
    default: return 'none';
  }
}

export function aggregateChecksState(checks: TaskCheckRow[]): TaskCheckState {
  if (!checks.length) {
    return 'none';
  }
  let pass = 0;
  let pending = 0;
  let fail = 0;
  for (let index = 0; index < checks.length; index++) {
    const state = checkRunState(checks[index].status, checks[index].conclusion);
    if (state === 'fail') {
      fail++;
    } else if (state === 'pending') {
      pending++;
    } else if (state === 'pass') {
      pass++;
    }
  }
  if (fail > 0) {
    return 'fail';
  }
  if (pending > 0) {
    return 'pending';
  }
  return pass > 0 ? 'pass' : 'none';
}

export function taskIndicatorState(item: TaskItem, checks: TaskCheckRow[]): TaskCheckState {
  if (item.type === 'issue') {
    if (item.state === 'closed') {
      return 'pass';
    }
    return 'pending';
  }
  if (item.state === 'draft') {
    return 'draft';
  }
  if (checks.length) {
    return aggregateChecksState(checks);
  }
  if (item.checksSummary) {
    return checkSummaryState(item.checksSummary.state);
  }
  if (item.state === 'merged') {
    return 'pass';
  }
  if (item.state === 'closed') {
    return 'fail';
  }
  return 'pending';
}

export function taskIndicatorLabel(state: TaskCheckState): string {
  switch (state) {
    case 'pass': return '通过';
    case 'pending': return '检查中';
    case 'fail': return '失败';
    case 'draft': return '草稿';
    default: return '无检查';
  }
}

export function taskStateLabel(state: string): string {
  switch (state.toLowerCase()) {
    case 'open': return '进行中';
    case 'closed': return '已关闭';
    case 'merged': return '已合并';
    case 'draft': return '草稿';
    default: return state || '未知';
  }
}

export function filterTasks(rows: TaskItem[], segment: string, query: string): TaskItem[] {
  const needle = query.trim().toLowerCase();
  return rows.filter((row: TaskItem) => {
    if (segment === 'pr' && row.type !== 'pr') {
      return false;
    }
    if (segment === 'issue' && row.type !== 'issue') {
      return false;
    }
    if (!needle) {
      return true;
    }
    if (row.title.toLowerCase().includes(needle) || row.author.toLowerCase().includes(needle) ||
      ('#' + row.number).includes(needle)) {
      return true;
    }
    return row.labels.some((label: string) => label.toLowerCase().includes(needle));
  });
}

export function taskAuthorLabel(item: TaskItem): string {
  return item.author ? '@' + item.author : '未知作者';
}

export function isDegradeCode(code?: string): boolean {
  if (!code) {
    return false;
  }
  const normalized = code.toLowerCase();
  return normalized === 'method_not_found' || normalized === 'unknown_method' ||
    normalized === 'method_not_supported' || normalized === 'capability_missing' ||
    normalized === 'unsupported' || normalized === 'not_supported';
}

export function isUnauthorizedCode(code?: string): boolean {
  if (!code) {
    return false;
  }
  const normalized = code.toLowerCase();
  return normalized === 'unauthorized' || normalized === 'unauthenticated' ||
    normalized === 'not_authenticated' || normalized === 'permission_denied' ||
    normalized === 'forbidden' || normalized === 'auth_required' || normalized === 'github_unauthorized';
}

export function errorCodeOf(error: Error | undefined): string {
  if (!error) {
    return '';
  }
  const raw = error as ErrorCodeRaw;
  return typeof raw.code === 'string' ? raw.code : '';
}

export function errorMessageOf(error: Error | undefined, fallback: string): string {
  if (!error || typeof error.message !== 'string' || !error.message.trim()) {
    return fallback;
  }
  const message = error.message.trim();
  if (message.length > 160 || /token|secret|authorization/i.test(message)) {
    return fallback;
  }
  return message;
}

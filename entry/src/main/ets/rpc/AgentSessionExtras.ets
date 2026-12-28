import { t } from '../ui/models/Localizer';
import type { ChatItem } from './RuntimeRpc';
import type { ChatSubmissionState } from './AgentControl';
import { inputSource } from './AgentMail';
import type { ChatModelChoice } from './ChatComposerOptions';

export const PHONE_REWIND = 'agent-session.rewind.phone.v1';
export const REWIND_FILES = 'agent-session.rewind-files.v1';
export const PHONE_RESTART_RESUME = 'agent-session.restart-resume.phone.v1';
export const PHONE_DELETE = 'agent-session.delete.phone.v1';
export const CHAT_MCP = 'agent-session.mcp.v1';
export const PHONE_THREAD_GOAL = 'agent-session.thread-goal.phone.v1';
export const SKIP_ASYNC_QUESTIONS = 'agent-session.skip-async-questions.v1';
export const CHAT_STATUS_FEED = 'agent-session.status-feed.v1';
export const MODEL_CATALOG = 'agent-session.coherent-model-catalog.v1';
export const MODEL_SAVED = 'agent-session.model-catalog.saved-only.v1';
export const MODEL_PROGRESS = 'agent-session.model-catalog.progress.v1';
export const MODEL_EFFORTS = 'agent-session.model-catalog.model-efforts.v1';

export interface RewindFields { itemId: string; expectedEpoch: string }
export interface RewindReceipt { itemId: string; epoch: string }
export interface RewindCheckpoint { canRestoreFiles: boolean; reason?: string }
export interface RewindSupport { supported: boolean; reason?: string; portable?: boolean }
export interface RestartOffer {
  sessionId: string;
  workspaceId: string;
  surface?: string;
  agent?: string;
  latestPrompt?: string;
}
export interface RestartOffers { sessions?: RestartOffer[]; failed?: RestartOffer[] }
export interface DeleteChatResult { outcome: string; reason?: string }
export interface ModelCatalogParams {
  agent: string;
  sessionId?: string;
  selectedModel?: string;
  worktree?: string;
  waitForListing?: boolean;
}
export interface ModelCatalogResult { origin: string; models?: ChatModelChoice[]; listingInProgress?: boolean }
export interface ThreadGoal { objective: string; status: string }
export interface ThreadGoalTransition { state: string; goal?: ThreadGoal }
export interface ThreadGoalReport { current: ThreadGoal | null; contextFloor?: JournalPosition }
export interface JournalPosition { epoch: string; sequence: number }
export interface GoalChange { kind: string; objective?: string; status?: string }
export interface GoalFields { change: GoalChange }
export interface GoalReceipt { change: string }
export interface McpOperation { action: string; server?: string; enabled?: boolean; callbackUrl?: string }
export interface McpServer {
  name: string; status: string; source?: string; toolCount?: number; error?: string;
  canSignIn?: boolean; canReconnect?: boolean; canToggle?: boolean;
}
export interface McpSignIn { server: string; url: string; finish: string }
export interface McpResult { status: string; servers?: McpServer[]; signIn?: McpSignIn; message?: string }
export interface AsyncChoice { label: string; description?: string }
export interface AsyncQuestion {
  itemId: string;
  text: string;
  singlePick?: boolean;
  header?: string;
  options?: AsyncChoice[];
}

interface AsyncToolQuestion { title: string; options?: string[] }
interface AsyncToolInput { questions?: AsyncToolQuestion[] }

// Older hosts can omit choices from status. Only the matching structured call can supply them.
function toolChoices(question: AsyncQuestion, item?: ChatItem): AsyncChoice[] | undefined {
  if (!item || item.itemId !== question.itemId || item.agentId || item.shortened || item.previewMail ||
    item.body.kind !== 'message' || item.body.role !== 'assistant' || !Array.isArray(item.body.blocks)) return undefined;
  const calls = item.body.blocks.filter(block => block?.type === 'tool-call' && block.name === 'request_user_input_async');
  if (calls.length !== 1) return undefined;
  try {
    const input = calls[0].input;
    const parsed = (typeof input === 'string' ? JSON.parse(input) : input) as AsyncToolInput | undefined;
    if (!parsed || !Array.isArray(parsed.questions) || parsed.questions.length !== 1) return undefined;
    const entry = parsed.questions[0];
    if (entry?.title !== question.text || !Array.isArray(entry.options)) return undefined;
    return entry.options.map((label: string): AsyncChoice => ({ label }));
  } catch {
    return undefined;
  }
}

export function currentAsyncQuestion(status: ChatStatus | undefined, sessionId: string, item?: ChatItem): AsyncQuestion | undefined {
  const raw = status?.awaitsQuestion;
  if (!raw || status?.sessionId !== sessionId || typeof raw.itemId !== 'string' || !raw.itemId.trim() ||
    typeof raw.text !== 'string' || !raw.text.trim() || raw.itemId === status.asyncQuestionsSkippedThrough) return undefined;
  const result: AsyncQuestion = { itemId: raw.itemId, text: raw.text };
  const options = raw.singlePick === true ? raw.options : raw.singlePick === undefined && !raw.options ?
    toolChoices(raw, item) : undefined;
  if (!Array.isArray(options) || !options.length || options.some(option =>
    typeof option?.label !== 'string' || !option.label.trim()) ||
    new Set(options.map(option => option.label.trim())).size !== options.length) return result;
  result.header = typeof raw.header === 'string' ? raw.header : undefined;
  result.singlePick = true;
  result.options = options.map((option: AsyncChoice): AsyncChoice => ({
    label: option.label, description: typeof option.description === 'string' ? option.description : undefined
  }));
  return result;
}

export function questionReply(question: AsyncQuestion, index: number): string {
  const choice = question.singlePick && question.options?.[index];
  return choice ? '> ' + question.text.replace(/[\r\n]+/g, ' ') + '\n\n' + choice.label : '';
}

export interface ChatStatus {
  sessionId: string;
  awaitsQuestion?: AsyncQuestion;
  awaitsBlockingQuestion?: AsyncQuestion;
  asyncQuestionsSkippedThrough?: string;
  rewindBlockedReason?: string;
}
export interface ChatStatusEvent { type: string; sessions?: ChatStatus[]; session?: ChatStatus; sessionIds?: string[] }

function personalInput(item: ChatItem, floor?: JournalPosition): boolean {
  const body = item.body;
  if (body.kind !== 'message' || body.role !== 'user' || inputSource(item) || item.previewMail ||
    item.agentId || item.shortened || item.queued || item.undelivered || body.queued || body.queuedMessageId ||
    body.notStarted || body.pending || body.undelivered || body.question !== undefined || body.resolution ||
    ['card-answer', 'bot-created', 'restart-continuation'].includes(body.origin ?? '') ||
    [body.dispatchState, body.state, body.status].some(value => value !== undefined &&
      !['accepted', 'sent', 'delivered', 'completed'].includes(value)) ||
    !Number.isSafeInteger(item.sequence) || (floor && item.sequence <= floor.sequence)) return false;
  // restoreRewindDraft can reconstruct stored image refs only. Never silently lose an image.
  return body.blocks === undefined || (Array.isArray(body.blocks) && body.blocks.every(block =>
    !!block && (block.type === 'text' || (block.type === 'image-ref' && typeof block.path === 'string' &&
      !!block.path.trim() && !/^data:/i.test(block.path)))));
}

// The host keys submissions by an encoded client ID, not the bare operation ID.
const ESCAPED_PART = /^[\s\S]{0,40}~orca-oversized~[1-9]\d*~[0-9a-f]{16}$/;

function submissionKey(id: string): string {
  try {
    return 'orca:' + (ESCAPED_PART.test(id) ? '%FF' : '') + encodeURIComponent(id);
  } catch {
    return '';
  }
}

function nativeProviderKey(key?: string | null): boolean {
  if (typeof key !== 'string') return false;
  const parts = key.split(':');
  if (!(parts[0] === 'claude' && parts.length === 3) &&
    !(parts[0] === 'codex' && parts.length === 4 && /^\d+$/.test(parts[3]) && Number.isSafeInteger(Number(parts[3])))) {
    return false;
  }
  try {
    return parts.every(part => part.startsWith('%FF') ? ESCAPED_PART.test(decodeURIComponent(part.slice(3))) :
      decodeURIComponent(part).trim().length > 0);
  } catch {
    return false;
  }
}

// Build the opener and submission indexes once per projection. Only confirmed journal items belong here.
export function rewindTargets(items: ChatItem[], floor?: JournalPosition, submissions: ChatSubmissionState[] = [],
  portable: boolean = false): Set<string> {
  const turns = new Map<string, string>();
  const openers = new Set<string>();
  const evidence = new Map<string, ChatSubmissionState>();
  for (const item of items) {
    const turn = item.body.kind === 'turn' ? item.body : item.body.turnLifecycle;
    if (turn?.userItemId && !item.agentId && turn.outcome !== 'rejected' && turn.outcome !== 'send-rejected') {
      turns.set(item.itemId, turn.userItemId);
      openers.add(turn.userItemId);
    }
  }
  for (const state of submissions) {
    if (state.clientMessageId) evidence.set(submissionKey(state.clientMessageId), state);
    if (state.userItemId) evidence.set(state.userItemId, state);
  }
  const ids = new Set<string>();
  for (const item of items) {
    const id = item.itemId;
    if (!id || !personalInput(item, floor)) continue;
    const scope = item.turnScope;
    if (scope?.kind === 'turn') {
      if (!scope.turnItemId || turns.get(scope.turnItemId) !== id) continue;
    } else if ((scope && scope.kind !== 'thread') || !openers.has(id)) continue;
    const submission = evidence.get(id);
    if (submission) {
      if (submission.dispatchState === 'rejected' || submission.dispatchState === 'unknown' ||
        submission.notAnswered || submission.answeredInTurn?.via === 'steer' ||
        (submission.handoverRecorded && submission.handedOverAt === undefined) ||
        (submission.dispatchState === 'pending' && !Number.isFinite(submission.handedOverAt)) ||
        (!portable && (submission.dispatchState !== 'accepted' || !nativeProviderKey(submission.providerItemId)))) continue;
    }
    ids.add(id);
  }
  return ids;
}

export function rewindTarget(item: ChatItem, items: ChatItem[], floor?: JournalPosition): boolean {
  return items.includes(item) && rewindTargets(items, floor).has(item.itemId);
}

export function rewindFloor(items: ChatItem[], epoch: string, reported?: JournalPosition): JournalPosition {
  let sequence = reported?.epoch === epoch ? reported.sequence : 0;
  for (const item of items) {
    if (item.body.kind === 'status' && (item.body.contextClear || item.body.presentation === 'forked-from')) {
      sequence = Math.max(sequence, item.sequence);
    }
  }
  return { epoch, sequence };
}

export function currentThreadGoal(items: ChatItem[], epoch: string, report?: ThreadGoalReport): ThreadGoal | null {
  if (!report) {
    return null;
  }
  const floor = report.contextFloor?.epoch === epoch ? report.contextFloor.sequence : 0;
  for (let index = items.length - 1; index >= 0 && items[index].sequence > floor; index--) {
    const item = items[index];
    if (item.body.kind === 'status' && !item.agentId) {
      if (item.body.contextClear) {
        return null;
      }
      if (item.body.threadGoal) {
        return item.body.threadGoal.state === 'set' ? item.body.threadGoal.goal ?? null : null;
      }
    }
  }
  return report.current;
}

export function chatDeleteRefusal(reason?: string): string {
  switch (reason) {
    case 'workers': return t('agent22_delete_workers', "An orchestration is still waiting for this chat.");
    case 'group': return t('agent22_delete_group', "A group still uses this chat.");
    case 'home': return t('agent22_delete_home', "The managed agent’s home chat cannot be deleted.");
    default: return t('agent22_delete_refused', "The host refused to delete the chat.");
  }
}

export function mergeCatalogModels(session: ChatModelChoice[], catalog?: ModelCatalogResult): ChatModelChoice[] {
  if (!catalog || !['probe', 'live-session'].includes(catalog.origin) || !Array.isArray(catalog.models)) {
    return session;
  }
  const models = new Map<string, ChatModelChoice>();
  for (const row of catalog.models) {
    if (row && typeof row.id === 'string' && row.id && typeof row.label === 'string') {
      models.set(row.id, row);
    }
  }
  session.forEach(row => {
    const listed = models.get(row.id);
    models.set(row.id, listed ? {
      id: row.id, label: listed.label || row.label,
      supportsAutoMode: row.supportsAutoMode ?? listed.supportsAutoMode,
      efforts: row.efforts?.length ? row.efforts : listed.efforts,
      chatEfforts: row.chatEfforts?.length ? row.chatEfforts : listed.chatEfforts
    } : row);
  });
  return Array.from(models.values());
}

import { chatPaneKey } from './AgentActivity';
import { t } from '../ui/models/Localizer';
import type { DesktopBot } from './RuntimeRpc';

export const BOTS_MOBILE = 'bots.mobile.v1';
export const BOT_CREATE_CAP = 'bots.create.v1';
export const BOT_GROUPS_CAP = 'bots.groups.v1';
export const BOTS_ITEMS = 'bots.items.v1';
export const BOTS_TIDY_UP_TIME = 'bots.tidy-up-time.v1';
export const ITEM_WAITING = 'bots.item-waiting.v1';
export const PERSISTENT_NEEDS_YOU = 'bots.persistent-needs-you.v1';
export const ITEM_COMMENT_ID = 'bots.item-comment-request-id.v1';
export const ITEM_QUESTION_ID = 'bots.item-comment-question-id.v1';
export const ITEM_PLAIN_COMMENT = 'bots.item-comment-plain.v1';
export const ITEM_COMMENT_SKIPPED = 'bots.item-comment-skipped.v1';
export const ITEM_CANCEL_NO_REASON = 'bots.item-cancel-no-reason.v1';

export type BotLiveState = 'needs-you' | 'replying' | 'idle';

export interface BotTurnDone {
  paneKey: string;
  at: number;
}

export interface BotRunWorker {
  key?: string;
  title?: string;
  state: string;
  startedAt?: number;
  settledAt?: number;
  idle?: boolean;
  waitsOnBackground?: boolean;
  worktreeId?: string;
  paneKey?: string;
  dispatchId?: string;
  note?: string;
}

export interface BotChatTreeRow {
  chatId: string;
  title: string;
  origin: string;
  originLabel?: string;
  foldableRunOf?: string;
  liveSessionId?: string;
  closed: boolean;
  run?: Object;
  live?: BotLiveState;
  lastActiveAt?: number;
  turnDone?: BotTurnDone;
  running?: BotRunWorker[];
  runningTotal?: number;
  finishedTotal?: number;
  failedTotal?: number;
  unread?: boolean;
  activityUnread?: boolean;
  unseen?: boolean;
  preview?: string;
}

export interface BotChatTree {
  chats: BotChatTreeRow[];
}

export interface BotSession {
  sessionId: string;
}

export type BotInfo = DesktopBot;

export interface BotRosterEntry {
  id: string;
  name: string;
  specialty?: string | null;
  avatar?: string | null;
}

export interface BotRoster { bots: BotRosterEntry[] }

export interface BotAgentChoice {
  id: string;
  available: boolean;
  unavailableReason?: string;
  label?: string;
  isSelf?: boolean;
}

export interface BotAgentChoicesResult {
  agents: string[];
  defaultAgent?: string;
  unavailable: string[];
  newChatAgents?: string[];
  failed?: boolean;
  // New bot and New chat have independent availability on the same host.
  unavailableReasons?: Record<string, string>;
  newChatUnavailable?: Record<string, string>;
}

// Built-in BOT_AGENTS. Display aliases and terminal-only programs are not wire IDs.
const botAgents: string[] = [
  'claude', 'codex', 'antigravity', 'grok', 'opencode', 'omp', 'pi', 'cursor', 'hermes',
  'copilot', 'opencode2', 'kimi', 'kiro', 'aug', 'goose', 'kilo', 'mimo-code', 'gemini',
  'droid', 'qwen-code', 'cline', 'devin', 'codebuddy', 'muse', 'dsh', 'qoder-cn'
];

export function isBotAgent(id: string): boolean {
  return botAgents.includes(id);
}

// v1.4.328 advertises user-defined ACP ids in the host's Bot catalog.
// Syntax alone never authorizes a launch.
export function customBotId(id: string): boolean {
  return typeof id === 'string' && /^[A-Za-z][A-Za-z0-9_-]{0,63}$/.test(id) &&
    !isBotAgent(id) && !['dsb', 'constructor', 'prototype', 'toString', 'valueOf', 'hasOwnProperty'].includes(id);
}

interface ChatAgentRow {
  agent: string;
  unavailable?: string;
}

interface AgentChoicesReply {
  agents?: string[];
  defaultAgent?: string;
  unavailable?: Record<string, string> | string[];
  newChatAgents?: Array<ChatAgentRow | string>;
  failed?: boolean;
}

export function decodeBotAgentChoices(value: Object | undefined, sideChat: boolean): BotAgentChoicesResult {
  const reply = value as AgentChoicesReply;
  const hasChats = Array.isArray(reply?.newChatAgents);
  const failed = reply?.failed === true || !Array.isArray(reply?.agents);
  // Keep an unknown self ID for the side-chat policy, but never offer it for manual creation.
  const agents = failed ? (sideChat ? [] : botAgents.slice()) : sideChat ?
    reply.agents!.filter(id => typeof id === 'string' && !!id.trim()) : botAgents.filter(id => reply.agents!.includes(id));
  const custom: string[] = [];
  if (hasChats && !failed) {
    for (const id of reply.agents!) {
      if (customBotId(id) && !custom.includes(id)) custom.push(id);
    }
    if (!sideChat) agents.push(...custom);
  }
  const result: BotAgentChoicesResult = { agents, unavailable: [] };
  if (reply?.failed === true || (failed && !(sideChat && hasChats))) {
    result.failed = true;
  }
  if (!failed) {
    const priority = botAgents.slice();
    priority.splice(priority.indexOf('antigravity'), 1);
    priority.splice(priority.indexOf('pi') + 1, 0, 'antigravity');
    result.defaultAgent = agents.find(id => id === reply?.defaultAgent) ?? priority.find(id => agents.includes(id));
  }
  const absent = reply?.unavailable;
  if (Array.isArray(absent)) {
    result.unavailable = absent.filter(id => isBotAgent(id) || custom.includes(id));
  } else if (absent && typeof absent === 'object') {
    result.unavailableReasons = {};
    for (const id of botAgents.concat(custom)) {
      if (typeof absent[id] === 'string') {
        result.unavailable.push(id);
        result.unavailableReasons[id] = absent[id];
      }
    }
  }
  if (hasChats) {
    const ids: string[] = [];
    const reasons: Record<string, string> = {};
    for (const row of reply.newChatAgents!) {
      const id = typeof row === 'string' ? row : row?.agent;
      if (typeof id !== 'string' || !id.trim() || ids.includes(id)) {
        continue;
      }
      ids.push(id);
      if (typeof row === 'string' && result.unavailable.includes(id)) {
        reasons[id] = result.unavailableReasons?.[id] ?? 'unavailable';
      } else if (typeof row !== 'string' && (isBotAgent(id) || custom.includes(id)) && typeof row.unavailable === 'string' && row.unavailable) {
        reasons[id] = row.unavailable;
      }
    }
    result.newChatAgents = ids;
    result.newChatUnavailable = reasons;
  }
  return result;
}

export interface BotCreateParams {
  name: string;
  agent: string;
  avatar?: string;
  // The manual form supplies identity text. Only the structured seed goes on the wire.
  seed?: string;
}

export interface BotCreateResult { bot: BotInfo }
export interface BotResetHomeResult { sessionId?: string; bot?: BotInfo }

export interface BotChatFlags {
  working?: boolean;
  replying?: boolean;
  runningWorkers?: number;
  needsYou?: boolean;
  unread?: boolean;
}

export interface BotConversation extends BotChatFlags {
  waitingWorkers?: BotRunWorker[];
  ownNeedsYou?: boolean;
  id: string;
  sessionId?: string;
  title: string | null;
  home: boolean;
  origin?: string;
  originLabel?: string;
  foldableRunOf?: string;
  lastActiveAt?: number;
  // The directory badge can combine activity and thread state. Keep the host evidence separate.
  activityUnread?: boolean;
  unseen?: boolean;
  turnDone?: BotTurnDone;
  closed?: boolean;
  liveSessionId?: string;
  agent: string;
  agentSource?: 'selected' | 'tab' | 'bot';
  worktreeId?: string;
}

export interface BotItemOwner {
  botId: string;
}

export interface BotItemChat {
  id: string;
  title: string | null;
}

export interface BotItemDecisionReply {
  label: string;
  detail?: string;
  recommended?: boolean;
}

export interface BotItemDecision {
  question: string;
  replies: BotItemDecisionReply[];
  multi?: boolean;
}

export interface BotItemImage {
  path: string;
  name: string;
  bytes?: number;
}

export interface BotItemQuestion {
  eventId: string;
  text: string;
  gist?: string;
  decisions?: BotItemDecision[];
  images?: BotItemImage[];
  partiallyAnswered?: boolean;
}

export interface BotItemWait {
  text: string;
  at?: number;
}

export interface BotItemEvents {
  lastEventId?: string;
  othersLastEventId?: string;
}

export interface BotItem extends BotItemEvents {
  uid: string;
  number: number;
  owner: BotItemOwner;
  title: string;
  description: string | null;
  doneMeans: string | null;
  status: string;
  chat: BotItemChat;
  question: BotItemQuestion | null;
  waitingAsk?: string;
  wait?: BotItemWait | null;
  lastEventId: string;
  othersLastEventId: string;
  snoozedUntil?: number | null;
  lastActivityAt?: number;
  createdAt?: number;
  updatedAt?: number;
  closedAt?: number;
}

interface ItemActor {
  kind: string;
  name?: string;
}

export interface BotAskOption {
  label: string;
  detail?: string;
}

export interface BotAskQuestion {
  prompt: string;
  options: BotAskOption[];
  recommended?: number;
  multi?: boolean;
}

export interface BotItemAsk {
  context?: string;
  questions: BotAskQuestion[];
}

export interface BotEventDecision {
  picks?: number[];
  other?: string;
}

interface ItemEventData {
  text?: string;
  images?: BotItemImage[];
  title?: string;
  from?: string;
  to?: string;
  reason?: string;
  note?: string;
  ask?: BotItemAsk;
  answers?: string;
  plain?: boolean;
  // Stored events may contain the skipped prompts. Writes take zero-based indices.
  skipped?: string[] | number[];
  decisions?: (BotEventDecision | null)[];
  cause?: string;
}

export interface BotItemEvent {
  id: string;
  kind: string;
  actor: ItemActor;
  at: number;
  data: ItemEventData;
}

export interface BotItemsList {
  items: BotItem[];
  seenEventId: string;
  nextClosedCursor?: string;
}

export interface BotUpdatePatch {
  name?: string;
  agent?: string;
  paused?: boolean;
  tidyUp?: BotTidyUpPatch;
}

export interface BotMemoryDelta {
  line: string;
  after: string | null;
}

interface MemoryChat { kind: 'chat'; sessionId: string; source: string | null }
interface MemoryKept { kind: 'kept'; sessionId: string }
interface MemoryOwner { kind: 'owner'; via?: 'cli' }
interface MemoryBot { kind: 'bot'; sessionId: string }
interface MemoryUndo { kind: 'undo'; of: string }
interface MemoryTidyUp { kind: 'tidy-up' }
export type BotMemoryAuthor = MemoryChat | MemoryKept | MemoryOwner | MemoryBot | MemoryUndo | MemoryTidyUp;

interface BotMemoryChange {
  added: BotMemoryDelta[];
  removed: BotMemoryDelta[];
}

export interface BotMemoryHistoryRow {
  id: string;
  at: number;
  by: BotMemoryAuthor;
  chat: string | null;
  change: BotMemoryChange;
  undoable: boolean;
}

export interface BotMemoryHistoryReply { rows: BotMemoryHistoryRow[] }
export interface BotMemoryUndoReply { undone: boolean }

export interface BotTidyUpPatch {
  on?: boolean;
  every?: 'night' | 'week';
  at?: string;
}

export interface BotTidyUpSetting {
  on: boolean;
  every: 'night' | 'week';
  at?: string;
  since?: number;
  atSince?: number;
}

export interface BotTidyUpFailure {
  code: string;
  params?: Record<string, string | number>;
}

export interface BotTidyUpFiled { topic: string; count: number }

export interface BotTidyUpLast {
  at: number;
  tookMs: number;
  rowId: string | null;
  chats: number;
  learned: string[];
  replaced: string[];
  filed: BotTidyUpFiled[];
  moved: number;
  merged: number;
  skipped?: string[];
  undone: boolean;
}

export interface BotTidyUpData {
  setting: BotTidyUpSetting;
  last: BotTidyUpLast | null;
  running: boolean;
  turnedOff: string | null;
  turnedOffFailure?: BotTidyUpFailure;
  error: string | null;
  failure?: BotTidyUpFailure;
}

export interface BotTidyUpReply {
  tidyUp: BotTidyUpData;
}

export interface BotTidyUpStartReply { started: true }
export interface BotTidyUpUndoReply extends BotTidyUpReply { undone: boolean }

export function botMethodUnavailable(code?: string): boolean {
  return code === 'method_not_found' || code === 'method_not_supported' || code === 'unknown_method' ||
    code === 'capability_missing' || code === 'unsupported';
}

export interface BotItemPage {
  item: BotItem;
  events: BotItemEvent[];
  earlierCursor?: string;
}

export interface BotItemComment {
  item: string;
  text: string;
  requestId?: string;
  questionId?: string;
  plain?: boolean;
  skipped?: number[];
}

export interface BotItemCommentReceipt {
  eventId: string | null;
}

export interface BotItemStatusWrite {
  items: string[];
  status: string;
  note?: string;
  reason?: string;
}

export interface BotItemSnoozeTarget {
  item: string;
  othersLastEventId: string;
}

export function itemEventNumber(id: string): number {
  const value = typeof id === 'string' && /^e[0-9]+$/.test(id) ? Number(id.slice(1)) : 0;
  return Number.isSafeInteger(value) ? value : 0;
}

export function itemOthersEventNumber(item: BotItemEvents): number {
  // Only legacy hosts omit the field. An explicit empty value means no event by others.
  const event = item.othersLastEventId === undefined ? item.lastEventId : item.othersLastEventId;
  return itemEventNumber(event ?? '');
}

export function isBotItemUnread(item: BotItemEvents, seenEventId: string | number): boolean {
  const seen = typeof seenEventId === 'number' ? seenEventId : itemEventNumber(seenEventId);
  return itemOthersEventNumber(item) > seen;
}

export interface BotItemGroups {
  needsYou: BotItem[];
  active: BotItem[];
  closed: BotItem[];
}

export function groupBotItems(items: BotItem[], unreadAfter?: number): BotItemGroups {
  const needsYou: BotItem[] = [];
  const active: BotItem[] = [];
  const closed: BotItem[] = [];
  for (const item of items) {
    if (unreadAfter !== undefined && !isBotItemUnread(item, unreadAfter)) continue;
    if (item.status === 'done' || item.status === 'canceled') {
      closed.push(item);
    } else if (item.status === 'needs_you' || !!item.waitingAsk || !!item.question?.text?.trim() ||
      item.question?.partiallyAnswered === true) {
      needsYou.push(item);
    } else {
      active.push(item);
    }
  }
  return { needsYou, active, closed };
}

export function botItemTimestamp(item: BotItem): number {
  const candidates: (number | undefined)[] = item.status === 'done' || item.status === 'canceled' ?
    [item.closedAt, item.lastActivityAt, item.updatedAt, item.createdAt] :
    [item.lastActivityAt, item.updatedAt, item.createdAt, item.closedAt];
  for (const value of candidates) {
    if (typeof value === 'number' && Number.isFinite(value) && value > 0) {
      return value;
    }
  }
  return 0;
}

export function formatRelativeTime(timestamp?: number | null, now: number = Date.now()): string {
  if (typeof timestamp !== 'number' || !Number.isFinite(timestamp) || timestamp <= 0) {
    return '';
  }
  const diff = Math.max(0, now - timestamp);
  if (diff < 60000) {
    return t('time_just_now', '刚刚');
  }
  if (diff < 3600000) {
    return Math.floor(diff / 60000).toString() + ' ' + t('time_minutes_unit', '分钟');
  }
  if (diff < 86400000) {
    return Math.floor(diff / 3600000).toString() + ' ' + t('time_hours_unit', '小时');
  }
  return Math.floor(diff / 86400000).toString() + ' ' + t('time_days_unit', '天');
}

export function stripMarkdownPreview(raw?: string | null): string {
  if (typeof raw !== 'string') {
    return '';
  }
  return raw
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`([^`]*)`/g, '$1')
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/^\s{0,3}#{1,6}\s+/gm, '')
    .replace(/^\s*>\s?/gm, '')
    .replace(/^\s*[-*+]\s+/gm, '')
    .replace(/(\*\*|__|\*|_|~~)/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

export function botFolderWorktreeTarget(folderWorkspaceId?: string | null): string {
  if (typeof folderWorkspaceId !== 'string') {
    return '';
  }
  const trimmed = folderWorkspaceId.trim();
  if (!trimmed) {
    return '';
  }
  if (trimmed.startsWith('id:folder:')) {
    return trimmed;
  }
  if (trimmed.startsWith('folder:')) {
    return 'id:' + trimmed;
  }
  return 'id:folder:' + trimmed;
}

export function decisionHeading(prompt: string): string {
  for (const line of prompt.split('\n')) {
    const code: string[] = [];
    const heading = line.trim().replace(/^(#{1,6}|>|[-*+]|\d+[.)])(?:\s+|$)/, '')
      .replace(/\x60([^\x60]*)\x60/g, (match: string, value: string) => {
        code.push(value);
        return '\u0000' + (code.length - 1).toString() + '\u0000';
      })
      .replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')
      .replace(/(\*\*|__)(.+?)\1/g, '$2')
      .replace(/(^|[^\w*])[*_]([^*_\s][^*_]*?)[*_](?=[^\w*]|$)/g, '$1$2')
      .replace(/\u0000(\d+)\u0000/g, (match: string, index: string) => code[Number(index)] ?? '').trim();
    if (heading) {
      return heading;
    }
  }
  return '';
}

export function formatDecisionAnswer(decision: BotItemDecision, selectedLabels: string[], multiple: boolean = false): string {
  const clean = selectedLabels.map(label => label.trim()).filter(label => label.length > 0);
  if (!clean.length) {
    return '';
  }
  const joined = clean.join(', ');
  if (!multiple) {
    return joined;
  }
  return decisionHeading(decision.question) + ' → ' + joined.replace(/\s+/g, ' ');
}

export function formatDecisionLines(decisions: BotItemDecision[], lines: string[]): string {
  if (decisions.length === 1) {
    return lines[0];
  }
  const heads = decisions.map(decision => decisionHeading(decision.question) + ' →');
  const result: string[] = [];
  for (let index = 0; index < lines.length; index++) {
    const head = heads[index];
    if (lines[index]) {
      // Keep an answer containing an arrow from looking like a longer question.
      const answer = lines[index].slice(head.length).trim();
      let separator = ' ';
      while (heads.some(other => other.length > head.length && (head + separator + answer).startsWith(other))) {
        separator += ' ';
      }
      result.push(head + separator + answer);
    } else if (heads.some((other, next) => next > index && other === head && !!lines[next])) {
      // Distinct multiline questions can share their first line. Reserve the earlier slot.
      result.push(head);
    }
  }
  return result.join('\n');
}

export interface BotLiveSummary {
  state: BotLiveState;
  needsYouCount: number;
  workingCount: number;
  workerCount: number;
  unread: boolean;
  preview: string;
  lastActiveAt: number;
}

export function countRunningWorkers(running?: BotRunWorker[], runningTotal?: number): number {
  const total = typeof runningTotal === 'number' && Number.isFinite(runningTotal) ?
    Math.max(0, Math.floor(runningTotal)) : 0;
  if (Array.isArray(running)) {
    let active = 0;
    for (const worker of running) {
      if (worker?.state === 'running') {
        active += 1;
      }
    }
    const overflow = Math.max(0, total - running.length);
    return active + overflow;
  }
  return total;
}

export interface BotLiveEvidence {
  workerPaneKeys: string[];
  idlePaneTimes: Record<string, number>;
}

function recordIdlePane(idlePaneTimes: Record<string, number>, paneKey: string, at: number): void {
  if (!paneKey || !Number.isFinite(at) || at <= 0) {
    return;
  }
  const previous = idlePaneTimes[paneKey] ?? 0;
  if (at > previous) {
    idlePaneTimes[paneKey] = at;
  }
}

export function collectBotLiveEvidence(chats: BotChatTreeRow[]): BotLiveEvidence {
  const workerPanes = new Set<string>();
  const idlePaneTimes: Record<string, number> = {};
  for (const chat of chats) {
    if (chat.closed || chat.run) {
      continue;
    }
    if (Array.isArray(chat.running)) {
      for (const worker of chat.running) {
        const key = typeof worker?.paneKey === 'string' ? worker.paneKey.trim() : '';
        if (key) {
          workerPanes.add(key);
        }
      }
    }
    if (chat.live === 'idle') {
      const lastAt = typeof chat.lastActiveAt === 'number' && Number.isFinite(chat.lastActiveAt) ? chat.lastActiveAt : 0;
      const doneAt = typeof chat.turnDone?.at === 'number' && Number.isFinite(chat.turnDone.at) ? chat.turnDone.at : 0;
      const at = Math.max(lastAt, doneAt);
      if (at > 0) {
        if (typeof chat.liveSessionId === 'string' && chat.liveSessionId.trim()) {
          recordIdlePane(idlePaneTimes, chatPaneKey(chat.liveSessionId.trim()), at);
        }
        if (typeof chat.chatId === 'string' && chat.chatId.trim()) {
          recordIdlePane(idlePaneTimes, chatPaneKey(chat.chatId.trim()), at);
        }
        if (typeof chat.turnDone?.paneKey === 'string' && chat.turnDone.paneKey.trim()) {
          recordIdlePane(idlePaneTimes, chat.turnDone.paneKey.trim(), at);
        }
      }
    }
  }
  return { workerPaneKeys: Array.from(workerPanes).sort(), idlePaneTimes };
}

export function summarizeBotLive(chats: BotChatTreeRow[], needsYouCount: number = 0): BotLiveSummary {
  let workingCount = 0;
  let workerCount = 0;
  let hasNeedsYou = needsYouCount > 0;
  let unread = false;
  let latestAt = 0;
  let latestPreview = '';
  for (const chat of chats) {
    const at = typeof chat.lastActiveAt === 'number' && Number.isFinite(chat.lastActiveAt) ? chat.lastActiveAt : 0;
    const text = stripMarkdownPreview(chat.preview);
    if (at > latestAt || (at === latestAt && !latestPreview && text)) {
      latestAt = at;
      if (text) {
        latestPreview = text;
      }
    } else if (!latestPreview && text) {
      latestPreview = text;
    }
    if (chat.closed || chat.run) {
      continue;
    }
    const waitingWorker = Array.isArray(chat.running) &&
      chat.running.some(worker => worker?.state === 'needs-you');
    if (chat.live === 'needs-you' || waitingWorker) {
      hasNeedsYou = true;
    }
    if (chat.live === 'replying') {
      workingCount += 1;
    }
    workerCount += countRunningWorkers(chat.running, chat.runningTotal);
    const chatUnread = chat.activityUnread !== undefined ? chat.activityUnread === true : chat.unread === true;
    if (chatUnread) {
      unread = true;
    }
  }
  const state: BotLiveState = hasNeedsYou ? 'needs-you' : workingCount > 0 ? 'replying' : 'idle';
  return { state, needsYouCount, workingCount, workerCount, unread, preview: latestPreview, lastActiveAt: latestAt };
}

export function botItemStatusLabel(status: string): string {
  switch (status) {
    case 'planned': return '待办';
    case 'working': return '进行中';
    case 'waiting': return '等待中';
    case 'needs_you': return '待你处理';
    case 'done': return '已完成';
    case 'canceled': return '已取消';
    default: return status;
  }
}

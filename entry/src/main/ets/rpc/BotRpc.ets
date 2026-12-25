import { t } from '../ui/models/Localizer';

export const BOTS_MOBILE = 'bots.mobile.v1';
export const BOTS_ITEMS = 'bots.items.v1';
export const ITEM_WAITING = 'bots.item-waiting.v1';
export const PERSISTENT_NEEDS_YOU = 'bots.persistent-needs-you.v1';
export const ITEM_COMMENT_ID = 'bots.item-comment-request-id.v1';
export const ITEM_QUESTION_ID = 'bots.item-comment-question-id.v1';
export const ITEM_PLAIN_COMMENT = 'bots.item-comment-plain.v1';
export const ITEM_CANCEL_NO_REASON = 'bots.item-cancel-no-reason.v1';

export type BotLiveState = 'needs-you' | 'replying' | 'idle';

export interface BotTurnDone {
  paneKey: string;
  at: number;
}

export interface BotRunWorker {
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
  unseen?: boolean;
  preview?: string;
}

export interface BotChatTree {
  chats: BotChatTreeRow[];
}

export interface BotSession {
  sessionId: string;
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

export interface BotItemQuestion {
  eventId: string;
  text: string;
  gist?: string;
  decisions?: BotItemDecision[];
  images?: Object[];
  partiallyAnswered?: boolean;
}

export interface BotItemWait {
  text: string;
  at?: number;
}

export interface BotItem {
  uid: string;
  number: number;
  owner: BotItemOwner;
  title: string;
  description: string | null;
  doneMeans: string | null;
  status: string;
  chat: BotItemChat;
  question: BotItemQuestion | null;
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

interface ItemEventData {
  text?: string;
  title?: string;
  from?: string;
  to?: string;
  reason?: string;
  note?: string;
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
}

export interface BotTidyUpSetting {
  on?: boolean;
  every?: string;
  at?: string;
}

export interface BotTidyUpLast {
  at?: number;
  tookMs?: number;
  undone?: boolean;
  error?: string;
  failure?: string;
}

export interface BotTidyUpData {
  setting?: BotTidyUpSetting;
  last?: BotTidyUpLast | null;
  running?: boolean;
  turnedOff?: boolean;
  turnedOffFailure?: string;
  error?: string | null;
  failure?: string;
}

export interface BotTidyUpReply {
  tidyUp?: BotTidyUpData;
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
  return /^e[0-9]+$/.test(id) ? Number(id.slice(1)) : 0;
}

export interface BotItemGroups {
  needsYou: BotItem[];
  active: BotItem[];
  closed: BotItem[];
}

export function groupBotItems(items: BotItem[]): BotItemGroups {
  const needsYou: BotItem[] = [];
  const active: BotItem[] = [];
  const closed: BotItem[] = [];
  for (const item of items) {
    if (item.status === 'done' || item.status === 'canceled') {
      closed.push(item);
    } else if (item.status === 'needs_you' || !!item.question?.text?.trim()) {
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

export function formatDecisionAnswer(decision: BotItemDecision, selectedLabels: string[]): string {
  const clean = selectedLabels.map(label => label.trim()).filter(label => label.length > 0);
  if (!clean.length) {
    return '';
  }
  const joined = clean.join('、');
  const title = decision.question.trim();
  return title ? title + ' → ' + joined : joined;
}

export interface BotLiveSummary {
  state: BotLiveState;
  needsYouCount: number;
  workingCount: number;
  preview: string;
  lastActiveAt: number;
}

export function summarizeBotLive(chats: BotChatTreeRow[], needsYouCount: number = 0): BotLiveSummary {
  let workingCount = 0;
  let hasNeedsYou = needsYouCount > 0;
  let latestAt = 0;
  let latestPreview = '';
  for (const chat of chats) {
    if (chat.live === 'needs-you') {
      hasNeedsYou = true;
    }
    const workers = typeof chat.runningTotal === 'number' && Number.isFinite(chat.runningTotal) ?
      Math.max(0, chat.runningTotal) : (Array.isArray(chat.running) ? chat.running.length : 0);
    if (workers > 0) {
      workingCount += workers;
    } else if (chat.live === 'replying') {
      workingCount += 1;
    }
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
  }
  const state: BotLiveState = hasNeedsYou ? 'needs-you' : workingCount > 0 ? 'replying' : 'idle';
  return { state, needsYouCount, workingCount, preview: latestPreview, lastActiveAt: latestAt };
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

export const BOTS_MOBILE = 'bots.mobile.v1';
export const BOTS_ITEMS = 'bots.items.v1';
export const ITEM_WAITING = 'bots.item-waiting.v1';
export const PERSISTENT_NEEDS_YOU = 'bots.persistent-needs-you.v1';
export const ITEM_COMMENT_ID = 'bots.item-comment-request-id.v1';
export const ITEM_QUESTION_ID = 'bots.item-comment-question-id.v1';
export const ITEM_PLAIN_COMMENT = 'bots.item-comment-plain.v1';
export const ITEM_CANCEL_NO_REASON = 'bots.item-cancel-no-reason.v1';

export interface BotChatTreeRow {
  chatId: string;
  title: string;
  origin: string;
  liveSessionId?: string;
  closed: boolean;
  run?: Object;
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

export interface BotItemQuestion {
  eventId: string;
  text: string;
}

export interface BotItemWait {
  text: string;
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

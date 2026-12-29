import { BotItem, itemEventNumber } from '../../rpc/BotRpc';

export type BotItemGroupKey = 'needsYou' | 'working' | 'waiting' | 'planned' | 'closed';

export const GROUP_OVERFLOW_LIMIT = 5;

export interface BotItemBuckets {
  needsYou: BotItem[];
  working: BotItem[];
  waiting: BotItem[];
  planned: BotItem[];
  closed: BotItem[];
}

export interface GroupOverflowSlice<T> {
  visible: T[];
  hiddenCount: number;
  totalCount: number;
}

export type ItemsSyncFeedback = 'none' | 'loading' | 'offline' | 'error';

export function mergeBotItems(existing: BotItem[], incoming: BotItem[], appendClosedOnly: boolean,
  botId: string): BotItem[] {
  const unique = new Map<string, BotItem>();
  for (const item of incoming) {
    if (!item || !item.uid || item.owner?.botId !== botId) {
      continue;
    }
    const prior = unique.get(item.uid);
    if (!prior || itemEventNumber(item.lastEventId) >= itemEventNumber(prior.lastEventId)) {
      unique.set(item.uid, item);
    }
  }
  const owned = Array.from(unique.values());
  if (!appendClosedOnly) {
    return owned;
  }
  const preserved = existing.filter(item => !unique.has(item.uid));
  return preserved.concat(owned);
}

export function classifyBotItemGroup(item: BotItem): BotItemGroupKey {
  if (item.status === 'done' || item.status === 'canceled') {
    return 'closed';
  }
  if (item.status === 'needs_you' || !!item.waitingAsk || !!item.question?.text?.trim() ||
    item.question?.partiallyAnswered === true) {
    return 'needsYou';
  }
  if (item.status === 'working') {
    return 'working';
  }
  if (item.status === 'waiting') {
    return 'waiting';
  }
  // Planned and any unknown future status degrade safely to planned instead of pretending to run.
  return 'planned';
}

export function partitionBotItems(items: BotItem[], filterMode: string,
  isUnread: (item: BotItem) => boolean): BotItemBuckets {
  const needsYou: BotItem[] = [];
  const working: BotItem[] = [];
  const waiting: BotItem[] = [];
  const planned: BotItem[] = [];
  const closed: BotItem[] = [];
  const seenUids = new Set<string>();

  for (const item of items) {
    if (!item?.uid || seenUids.has(item.uid)) {
      continue;
    }
    seenUids.add(item.uid);
    if (filterMode === 'unread' && !isUnread(item)) {
      continue;
    }
    const group = classifyBotItemGroup(item);
    if (filterMode === 'needs' && group !== 'needsYou') {
      continue;
    }
    if (filterMode === 'closed' && group !== 'closed') {
      continue;
    }
    switch (group) {
      case 'needsYou': needsYou.push(item); break;
      case 'working': working.push(item); break;
      case 'waiting': waiting.push(item); break;
      case 'planned': planned.push(item); break;
      case 'closed': closed.push(item); break;
    }
  }
  return { needsYou, working, waiting, planned, closed };
}

export function sliceGroupOverflow<T>(items: T[], expandedAll: boolean,
  limit: number = GROUP_OVERFLOW_LIMIT): GroupOverflowSlice<T> {
  const totalCount = items.length;
  // Show all when total is at most limit + 1 (e.g. 6 items show directly, never "再显示 1 项").
  if (expandedAll || totalCount <= limit + 1) {
    return { visible: items, hiddenCount: 0, totalCount };
  }
  return {
    visible: items.slice(0, limit),
    hiddenCount: totalCount - limit,
    totalCount
  };
}

export function shouldShowItemsSyncBanner(itemsCount: number, loading: boolean, online: boolean,
  problem: string): ItemsSyncFeedback {
  if (!online) {
    return 'offline';
  }
  if (problem) {
    return 'error';
  }
  // Never insert a "正在同步" banner above an already rendered valid cached list.
  if (itemsCount === 0 && loading) {
    return 'loading';
  }
  return 'none';
}

export function formatShowMoreLabel(hiddenCount: number): string {
  return `再显示 ${Math.max(1, Math.floor(hiddenCount))} 项`;
}

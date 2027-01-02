// Only reorderable IDs are stored. Feed, More and the independent Settings entry
// cannot be hidden. Compact navigation takes at most three enabled destinations.

export type LockedTabId = 'feed' | 'more';

export type ReorderableTabId =
  | 'bot'
  | 'agents'
  | 'workspace'
  | 'usage'
  | 'activity'
  | 'automation'
  | 'tasks'
  | 'artifacts';

export type BottomTabId = LockedTabId | ReorderableTabId;

export const TAB_ORDER_STORAGE_KEY = 'orcaTabOrder';
export const TAB_ORDER_PREF_KEY = 'tabOrder';
export const COMPACT_CUSTOM_SLOT_COUNT = 3;

export const DEFAULT_REORDERABLE_TABS: readonly ReorderableTabId[] = [
  'bot',
  'agents',
  'workspace',
  'activity',
  'usage',
  'automation',
  'tasks',
  'artifacts'
];

// Missing tabs in an existing saved order are appended in the legacy order so
// older short preferences keep their exact historical fill result.
const LEGACY_FALLBACK_TABS: readonly ReorderableTabId[] = [
  'bot',
  'agents',
  'usage',
  'activity',
  'automation',
  'tasks',
  'artifacts',
  'workspace'
];

export function isReorderableTabId(value: string): boolean {
  for (let i = 0; i < DEFAULT_REORDERABLE_TABS.length; i++) {
    if (DEFAULT_REORDERABLE_TABS[i] === value) {
      return true;
    }
  }
  return false;
}

export function normalizeTabOrder(input?: ReadonlyArray<string> | null): ReorderableTabId[] {
  const result: ReorderableTabId[] = [];
  if (input && input.length > 0) {
    for (let i = 0; i < input.length; i++) {
      const candidate = input[i];
      if (typeof candidate === 'string' && isReorderableTabId(candidate)) {
        const typed = candidate as ReorderableTabId;
        if (!result.includes(typed)) {
          result.push(typed);
        }
      }
    }
  }
  if (result.length === 0) {
    return DEFAULT_REORDERABLE_TABS.slice();
  }
  for (let i = 0; i < LEGACY_FALLBACK_TABS.length; i++) {
    const fallback = LEGACY_FALLBACK_TABS[i];
    if (!result.includes(fallback)) {
      result.push(fallback);
    }
  }
  return result;
}

interface SavedTabs {
  order: ReorderableTabId[];
  hidden: ReorderableTabId[];
}

export function normalizeHiddenTabs(input: readonly string[] = []): ReorderableTabId[] {
  const hidden = DEFAULT_REORDERABLE_TABS.filter(id => input.includes(id));
  // A corrupt preference must not remove every shortcut.
  return hidden.length === DEFAULT_REORDERABLE_TABS.length ? [] : hidden;
}

export function visibleTabs(order?: readonly string[] | null, hidden: readonly string[] = []): ReorderableTabId[] {
  const excluded = normalizeHiddenTabs(hidden);
  return normalizeTabOrder(order).filter(id => !excluded.includes(id));
}

export function resolveCompactBottomTabs(order?: readonly string[] | null, hidden: readonly string[] = []): BottomTabId[] {
  return ['feed', ...visibleTabs(order, hidden).slice(0, COMPACT_CUSTOM_SLOT_COUNT), 'more'];
}

export function resolveRailTabs(order?: readonly string[] | null, hidden: readonly string[] = []): BottomTabId[] {
  return ['feed', ...visibleTabs(order, hidden), 'more'];
}

export function resolveMoreSheetTabs(order?: readonly string[] | null, hidden: readonly string[] = [],
  rail: boolean = false): ReorderableTabId[] {
  const shown = rail ? resolveRailTabs(order, hidden) : resolveCompactBottomTabs(order, hidden);
  return normalizeTabOrder(order).filter(id => !shown.includes(id));
}

// Enabling an overflow row on a phone must actually bring it into the bar.
// Keep every other destination in relative order, including hidden ones.
export function toggleTabVisibility(order: readonly string[], hidden: readonly string[], id: ReorderableTabId,
  rail: boolean): SavedTabs {
  const next = normalizeTabOrder(order);
  const excluded = normalizeHiddenTabs(hidden);
  const shown = visibleTabs(next, excluded);
  if (excluded.includes(id)) {
    excluded.splice(excluded.indexOf(id), 1);
  } else if (rail || shown.indexOf(id) < COMPACT_CUSTOM_SLOT_COUNT) {
    if (shown.length > 1 && next.includes(id)) excluded.push(id);
    return { order: next, hidden: normalizeHiddenTabs(excluded) };
  }
  if (!rail && visibleTabs(next, excluded).indexOf(id) >= COMPACT_CUSTOM_SLOT_COUNT) {
    next.splice(next.indexOf(id), 1);
    next.splice(next.indexOf(shown[COMPACT_CUSTOM_SLOT_COUNT - 1]), 0, id);
  }
  return { order: next, hidden: excluded };
}

export function canMoveTabItem(order: ReadonlyArray<string>, id: ReorderableTabId, delta: -1 | 1): boolean {
  const normalized = normalizeTabOrder(order);
  const index = normalized.indexOf(id);
  if (index < 0) {
    return false;
  }
  const target = index + delta;
  return target >= 0 && target < normalized.length;
}

export function moveTabItem(order: ReadonlyArray<string>, id: ReorderableTabId, delta: -1 | 1): ReorderableTabId[] {
  const normalized = normalizeTabOrder(order);
  const index = normalized.indexOf(id);
  const target = index + delta;
  if (index < 0 || target < 0 || target >= normalized.length) {
    return normalized;
  }
  const next = normalized.slice();
  const swap = next[target];
  next[target] = next[index];
  next[index] = swap;
  return next;
}

// Indices refer to the supplied rows. Resolve their IDs before normalization so a stray
// feed/more row or duplicate can never cause us to move a different destination.
export function moveTabOrderItem(order: ReadonlyArray<string>, fromIndex: number, toIndex: number): ReorderableTabId[] {
  const next = normalizeTabOrder(order);
  if (!Number.isInteger(fromIndex) || !Number.isInteger(toIndex) ||
    fromIndex < 0 || toIndex < 0 || fromIndex >= order.length || toIndex >= order.length) {
    return next;
  }
  const from = next.indexOf(order[fromIndex] as ReorderableTabId);
  const to = next.indexOf(order[toIndex] as ReorderableTabId);
  if (from >= 0 && to >= 0 && from !== to) {
    const item = next.splice(from, 1)[0];
    next.splice(to, 0, item);
  }
  return next;
}

export function isDefaultTabOrder(order?: ReadonlyArray<string> | null): boolean {
  const normalized = normalizeTabOrder(order);
  for (let i = 0; i < DEFAULT_REORDERABLE_TABS.length; i++) {
    if (normalized[i] !== DEFAULT_REORDERABLE_TABS[i]) {
      return false;
    }
  }
  return true;
}

export function serializeTabOrder(order?: readonly string[] | null, hidden: readonly string[] = []): string {
  const saved: SavedTabs = { order: normalizeTabOrder(order), hidden: normalizeHiddenTabs(hidden) };
  return JSON.stringify(saved.hidden.length ? saved : saved.order);
}

export function parseHiddenTabs(raw?: string): ReorderableTabId[] {
  try {
    const saved = JSON.parse(raw ?? '') as SavedTabs;
    return Array.isArray(saved?.order) && Array.isArray(saved.hidden) ? normalizeHiddenTabs(saved.hidden) : [];
  } catch {
    return [];
  }
}

export function tabNeedsYou(id: string, bots: number, threads: number, overflow: readonly string[] = []): number {
  if (id === 'bot') return bots;
  if (id === 'agents') return threads;
  if (id === 'activity') return bots + threads;
  if (id !== 'more') return 0;
  // Activity already contains the same asks as Bots and Threads.
  return Math.max(overflow.includes('activity') ? bots + threads : 0,
    (overflow.includes('bot') ? bots : 0) + (overflow.includes('agents') ? threads : 0));
}

export function parseTabOrder(raw: Object | string | null | undefined): ReorderableTabId[] {
  if (Array.isArray(raw)) {
    return normalizeTabOrder(raw.map((entry: Object) => String(entry)));
  }
  if (typeof raw !== 'string') {
    return normalizeTabOrder();
  }
  const trimmed = raw.trim();
  if (!trimmed) {
    return normalizeTabOrder();
  }
  try {
    const parsed: Object = JSON.parse(trimmed);
    if (Array.isArray((parsed as SavedTabs)?.order)) {
      return normalizeTabOrder((parsed as SavedTabs).order);
    }
    if (Array.isArray(parsed)) {
      if (JSON.stringify(parsed) === '["bot","agents","activity","usage","automation","tasks","artifacts"]') {
        return normalizeTabOrder();
      }
      return normalizeTabOrder(parsed.map((entry: Object) => String(entry)));
    }
  } catch {
    if (trimmed.includes(',')) {
      return normalizeTabOrder(trimmed.split(',').map((part: string) => part.trim()));
    }
  }
  return normalizeTabOrder();
}

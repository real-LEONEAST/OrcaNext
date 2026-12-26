// Pure bottom navigation tab ordering model for compact 5-slot layout.
// Slot 1 is always locked to 'feed' (动态), slot 5 is always locked to 'more' (更多),
// and middle 3 slots come from the first 3 items of the 7 reorderable tabs.
// The remaining 4 items appear in the More sheet so every destination stays reachable without duplicates.

export type LockedTabId = 'feed' | 'more';

export type ReorderableTabId =
  | 'bot'
  | 'agents'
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
  'artifacts'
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

export function resolveCompactBottomTabs(order?: ReadonlyArray<string> | null): BottomTabId[] {
  const normalized = normalizeTabOrder(order);
  return [
    'feed',
    normalized[0],
    normalized[1],
    normalized[2],
    'more'
  ];
}

// Both layouts read the full preference. Resizing never truncates or writes it.
export function resolveRailTabs(order?: ReadonlyArray<string> | null): BottomTabId[] {
  return ['feed', ...normalizeTabOrder(order), 'more'];
}

export function resolveMoreSheetTabs(order?: ReadonlyArray<string> | null): ReorderableTabId[] {
  return normalizeTabOrder(order).slice(COMPACT_CUSTOM_SLOT_COUNT);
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

export function serializeTabOrder(order?: ReadonlyArray<string> | null): string {
  return JSON.stringify(normalizeTabOrder(order));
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
    if (Array.isArray(parsed)) {
      return normalizeTabOrder(parsed.map((entry: Object) => String(entry)));
    }
  } catch {
    if (trimmed.includes(',')) {
      return normalizeTabOrder(trimmed.split(',').map((part: string) => part.trim()));
    }
  }
  return normalizeTabOrder();
}

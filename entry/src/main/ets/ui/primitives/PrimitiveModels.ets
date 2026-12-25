import { RADIUS, SPACING, nestedRadius } from '../theme/Theme';

export type DividerInsetPreset = 'none' | 'text' | 'icon' | 'avatar';

export const DIVIDER_INSET_NONE = 0;
export const DIVIDER_INSET_TEXT = SPACING.lg;
export const DIVIDER_INSET_ICON = 48;
export const DIVIDER_INSET_AVATAR = 68;

export function resolveDividerInset(preset: DividerInsetPreset | number): number {
  if (typeof preset === 'number') {
    return Math.max(0, preset);
  }
  switch (preset) {
    case 'none': return DIVIDER_INSET_NONE;
    case 'icon': return DIVIDER_INSET_ICON;
    case 'avatar': return DIVIDER_INSET_AVATAR;
    default: return DIVIDER_INSET_TEXT;
  }
}

export const SEGMENT_TRACK_PADDING = 3;
export const SEGMENT_OUTER_RADIUS = RADIUS.control;
export const SEGMENT_INNER_RADIUS = nestedRadius(SEGMENT_OUTER_RADIUS, SEGMENT_TRACK_PADDING);

export interface SegmentThumbLayout {
  width: number;
  offsetX: number;
}

export function resolveSelectedSegmentIndex(values: string[], selected: string): number {
  if (values.length === 0) {
    return -1;
  }
  const index = values.indexOf(selected);
  return index >= 0 ? index : 0;
}

export function resolveSegmentThumbLayout(
  index: number,
  count: number,
  trackWidth: number,
  pad: number = SEGMENT_TRACK_PADDING
): SegmentThumbLayout {
  if (count <= 0 || trackWidth <= pad * 2) {
    return { width: 0, offsetX: 0 };
  }
  const innerWidth = trackWidth - pad * 2;
  const clampedIndex = Math.max(0, Math.min(count - 1, index));
  const width = innerWidth / count;
  return { width, offsetX: width * clampedIndex };
}

export type SemanticStatus = 'working' | 'done' | 'question' | 'failed' | 'idle';

export function ringStrokeWidth(size: number): number {
  if (size >= 16) {
    return 2;
  }
  if (size >= 12) {
    return 1.75;
  }
  return 1.5;
}

export function statusColorName(status: SemanticStatus): string {
  switch (status) {
    case 'working': return 'orca_status_working';
    case 'done': return 'orca_status_done';
    case 'question': return 'orca_status_question';
    case 'failed': return 'orca_status_failed';
    default: return 'orca_weak';
  }
}

export function formatUnreadCount(count: number): string {
  if (count <= 0) {
    return '';
  }
  return count > 99 ? '99+' : count.toString();
}

export type HarnessKind = 'codex' | 'claude' | 'antigravity' | 'generic';

export function resolveHarnessKind(raw: string): HarnessKind {
  const normalized = raw.trim().toLowerCase();
  if (!normalized) {
    return 'generic';
  }
  if (normalized === 'codex' || normalized === 'openai' || normalized === 'openai-codex' ||
    normalized.startsWith('codex-') || normalized.startsWith('openai-')) {
    return 'codex';
  }
  if (normalized === 'claude' || normalized === 'anthropic' || normalized.startsWith('claude-')) {
    return 'claude';
  }
  if (normalized === 'antigravity' || normalized === 'agy' || normalized === 'gemini' ||
    normalized.startsWith('antigravity-') || normalized.startsWith('gemini-')) {
    return 'antigravity';
  }
  return 'generic';
}

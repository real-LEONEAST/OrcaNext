import { UsageMeterTone, clampUsagePercent, usageMeterTone } from './Batch1Polish';

export type UsageDisplayMode = 'used' | 'remaining';

export const DEFAULT_USAGE_DISPLAY_MODE: UsageDisplayMode = 'used';
export const USAGE_DISPLAY_PREF_KEY = 'usageDisplayMode';
export const USAGE_DISPLAY_STORAGE_KEY = 'orcaUsageDisplayMode';

export interface UsageDisplayResult {
  mode: UsageDisplayMode;
  usedPercent: number;
  percent: number;
  fillFromEnd: boolean;
  tone: UsageMeterTone;
}

export function parseUsageDisplayMode(raw?: Object | string | null): UsageDisplayMode {
  if (typeof raw === 'string' && raw.trim() === 'remaining') {
    return 'remaining';
  }
  return DEFAULT_USAGE_DISPLAY_MODE;
}

export function serializeUsageDisplayMode(mode: UsageDisplayMode): string {
  return mode === 'remaining' ? 'remaining' : 'used';
}

export function resolveUsageDisplay(rawPercent: number, mode: UsageDisplayMode): UsageDisplayResult {
  const normalizedMode: UsageDisplayMode = mode === 'remaining' ? 'remaining' : 'used';
  const usedPercent = clampUsagePercent(rawPercent);
  const percent = normalizedMode === 'remaining' ? 100 - usedPercent : usedPercent;
  return {
    mode: normalizedMode,
    usedPercent,
    percent,
    fillFromEnd: normalizedMode === 'remaining',
    tone: usageMeterTone(rawPercent)
  };
}

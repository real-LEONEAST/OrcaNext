import { UsageProvider, usageMeters } from '../../rpc/ChatCommands';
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
    fillFromEnd: false,
    tone: usageMeterTone(rawPercent)
  };
}

export function usageProviderHasData(provider: UsageProvider): boolean {
  return provider.readings.some(row =>
    row.fetching ||
    row.rateLimits?.status === 'fetching' ||
    usageMeters(row.rateLimits).length > 0
  );
}

/**
 * Keep only providers that have actual quota meters or are actively fetching,
 * avoiding noise from unconfigured or unreadable providers. Falls back to the
 * original list when none of the providers have data yet so the screen stays informative.
 */
export function visibleUsageProviders(providers: UsageProvider[]): UsageProvider[] {
  const active = providers.filter(provider => usageProviderHasData(provider));
  return active.length > 0 ? active : providers;
}

export interface ResetCountdown {
  days: number;
  hours: number;
  minutes: number;
  soon: boolean;
}

export function resolveResetCountdown(resetsAt: number, now: number = Date.now()): ResetCountdown | undefined {
  if (typeof resetsAt !== 'number' || !Number.isFinite(resetsAt) || resetsAt <= 0) {
    return undefined;
  }
  const diff = resetsAt - now;
  if (diff < 60000) {
    return { days: 0, hours: 0, minutes: 0, soon: true };
  }
  const totalMinutes = Math.floor(diff / 60000);
  const days = Math.floor(totalMinutes / 1440);
  const hours = Math.floor((totalMinutes % 1440) / 60);
  const minutes = totalMinutes % 60;
  return { days, hours, minutes, soon: false };
}

export function formatResetCountdownText(resetsAt: number, dayUnit: string, hourUnit: string, minuteUnit: string,
  now: number = Date.now()): string | undefined {
  const countdown = resolveResetCountdown(resetsAt, now);
  if (!countdown) {
    return undefined;
  }
  if (countdown.soon) {
    return '';
  }
  if (countdown.days > 0) {
    return countdown.hours > 0
      ? `${countdown.days} ${dayUnit} ${countdown.hours} ${hourUnit}`
      : `${countdown.days} ${dayUnit}`;
  }
  if (countdown.hours > 0) {
    return countdown.minutes > 0
      ? `${countdown.hours} ${hourUnit} ${countdown.minutes} ${minuteUnit}`
      : `${countdown.hours} ${hourUnit}`;
  }
  return `${countdown.minutes} ${minuteUnit}`;
}

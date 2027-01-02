import type { ChatContextUsage } from '../../rpc/ChatComposerOptions';
import { resolveHarnessKind } from '../../rpc/AgentHarness';

export interface ComposerModelDisplay {
  name: string;
  effort: string;
}

export type ContextUsageTone = 'empty' | 'normal' | 'warning' | 'danger';

export interface ChatContextDetails {
  hasData: boolean;
  hasWindow: boolean;
  isEstimate: boolean;
  kind: string;
  usedTokens?: number;
  windowTokens?: number;
  remainingTokens?: number;
  percent: number;
  rawPercent?: number;
  tone: ContextUsageTone;
  inputTokens?: number;
  cacheCreationInputTokens?: number;
  cacheReadInputTokens?: number;
  capturedAt?: number;
  windowCapturedAt?: number;
  usedLabel: string;
  windowLabel: string;
  remainingLabel: string;
  summaryLabel: string;
}

const EMBEDDED_EFFORT_PATTERN = /\s*\((minimal|low|medium|high|xhigh|extra\s*high|max|none|off|auto)\)\s*$/i;
const GEMINI_PREFIX_PATTERN = /^gemini(?:[\s-]+)(.+)$/i;

export function formatComposerModelDisplay(
  label: string,
  modelId: string,
  harness: string,
  effortLabel: string,
  fallbackLabel: string
): ComposerModelDisplay {
  let name = (label || modelId || '').trim();
  let effort = (effortLabel || '').trim();

  const embedded = name.match(EMBEDDED_EFFORT_PATTERN);
  if (embedded) {
    if (!effort) {
      effort = embedded[1].trim();
    }
    name = name.slice(0, embedded.index).trim();
  }

  const kind = resolveHarnessKind(harness, modelId);
  if (kind === 'antigravity' || kind === 'gemini') {
    const stripped = name.match(GEMINI_PREFIX_PATTERN);
    if (stripped && stripped[1].trim().length > 0) {
      name = stripped[1].trim();
    }
  }

  if (!name) {
    name = fallbackLabel;
  }

  return { name, effort };
}

export function formatTokenCount(value: number): string {
  if (!Number.isFinite(value) || value < 0) {
    return '0';
  }
  if (value >= 1000000) {
    return (value / 1000000).toFixed(1).replace(/\.0$/, '') + 'M';
  }
  if (value >= 1000) {
    return (value / 1000).toFixed(1).replace(/\.0$/, '') + 'k';
  }
  return Math.round(value).toString();
}

export function formatExactTokens(value: number): string {
  if (!Number.isFinite(value) || value < 0) {
    return '0';
  }
  const digits = Math.round(value).toString();
  return digits.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

export function formatContextClock(timestamp: number): string {
  if (!Number.isFinite(timestamp) || timestamp <= 0) {
    return '';
  }
  const date = new Date(timestamp);
  if (Number.isNaN(date.getTime())) {
    return '';
  }
  const pad = (n: number): string => (n < 10 ? '0' + n.toString() : n.toString());
  return pad(date.getHours()) + ':' + pad(date.getMinutes()) + ':' + pad(date.getSeconds());
}

export function emptyContextDetails(): ChatContextDetails {
  return {
    hasData: false,
    hasWindow: false,
    isEstimate: false,
    kind: 'unknown',
    percent: 0,
    tone: 'empty',
    usedLabel: '',
    windowLabel: '',
    remainingLabel: '',
    summaryLabel: ''
  };
}

export function chatContextDetails(usage?: ChatContextUsage): ChatContextDetails {
  const used = usage?.used;
  const rawWindow = used?.windowTokens ?? usage?.window?.tokens;
  const hasWindow = rawWindow !== undefined && Number.isFinite(rawWindow) && rawWindow > 0;
  const windowTokens = hasWindow ? rawWindow : undefined;
  const windowCapturedAt = usage?.window?.capturedAt && Number.isFinite(usage.window.capturedAt)
    ? usage.window.capturedAt : undefined;

  if (!used || used.kind === 'unknown') {
    return {
      hasData: false,
      hasWindow,
      isEstimate: false,
      kind: used?.kind ?? 'unknown',
      windowTokens,
      percent: 0,
      tone: 'empty',
      windowCapturedAt,
      usedLabel: '',
      windowLabel: windowTokens !== undefined ? formatTokenCount(windowTokens) : '',
      remainingLabel: '',
      summaryLabel: ''
    };
  }

  const isEstimate = used.kind === 'estimate';
  const inputTokens = used.usage && Number.isFinite(used.usage.inputTokens) ? used.usage.inputTokens : undefined;
  const cacheCreationInputTokens = used.usage?.cacheCreationInputTokens !== undefined &&
    Number.isFinite(used.usage.cacheCreationInputTokens) ? used.usage.cacheCreationInputTokens : undefined;
  const cacheReadInputTokens = used.usage?.cacheReadInputTokens !== undefined &&
    Number.isFinite(used.usage.cacheReadInputTokens) ? used.usage.cacheReadInputTokens : undefined;

  const count = isEstimate && used.usage
    ? used.usage.inputTokens + (used.usage.cacheCreationInputTokens ?? 0) + (used.usage.cacheReadInputTokens ?? 0)
    : used.usedTokens;

  if (count === undefined || !Number.isFinite(count) || count < 0) {
    return {
      hasData: false,
      hasWindow,
      isEstimate,
      kind: used.kind,
      windowTokens,
      percent: 0,
      tone: 'empty',
      windowCapturedAt,
      usedLabel: '',
      windowLabel: windowTokens !== undefined ? formatTokenCount(windowTokens) : '',
      remainingLabel: '',
      summaryLabel: ''
    };
  }

  const rawPercent = windowTokens !== undefined
    ? Math.round(used.percentage !== undefined && Number.isFinite(used.percentage)
      ? used.percentage : (100 * count / windowTokens))
    : undefined;
  const percent = rawPercent !== undefined ? Math.max(0, Math.min(100, rawPercent)) : 0;
  const remainingTokens = windowTokens !== undefined ? Math.max(0, windowTokens - count) : undefined;
  const tone: ContextUsageTone = rawPercent === undefined
    ? 'empty'
    : (percent >= 90 ? 'danger' : (percent >= 75 ? 'warning' : 'normal'));
  const usedLabel = formatTokenCount(count);
  const windowLabel = windowTokens !== undefined ? formatTokenCount(windowTokens) : '';
  const remainingLabel = remainingTokens !== undefined ? formatTokenCount(remainingTokens) : '';
  const summaryLabel = windowLabel ? (usedLabel + ' / ' + windowLabel) : (usedLabel + ' tokens');

  return {
    hasData: true,
    hasWindow,
    isEstimate,
    kind: used.kind,
    usedTokens: count,
    windowTokens,
    remainingTokens,
    percent,
    rawPercent,
    tone,
    inputTokens,
    cacheCreationInputTokens,
    cacheReadInputTokens,
    capturedAt: Number.isFinite(used.capturedAt) && used.capturedAt > 0 ? used.capturedAt : undefined,
    windowCapturedAt,
    usedLabel,
    windowLabel,
    remainingLabel,
    summaryLabel
  };
}

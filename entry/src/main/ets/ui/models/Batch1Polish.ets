import { AgentActivityRow, agentNeedsYou, agentRunning } from '../../rpc/AgentActivity';
import { ConnectionState } from '../../session/HostSession';
import { SemanticStatus } from '../primitives/PrimitiveModels';
import { worktreeTitle } from './RecentWorktrees';

export type UsageMeterTone = 'ok' | 'warning' | 'danger';

export const USAGE_WARNING_THRESHOLD = 65;
export const USAGE_DANGER_THRESHOLD = 85;

export function clampUsagePercent(usedPercent: number): number {
  if (!Number.isFinite(usedPercent) || usedPercent <= 0) {
    return 0;
  }
  if (usedPercent >= 100) {
    return 100;
  }
  return Math.round(usedPercent);
}

export function usageMeterTone(usedPercent: number): UsageMeterTone {
  const value = Number.isFinite(usedPercent) ? usedPercent : 0;
  if (value >= USAGE_DANGER_THRESHOLD) {
    return 'danger';
  }
  if (value >= USAGE_WARNING_THRESHOLD) {
    return 'warning';
  }
  return 'ok';
}

export function usageMeterColorName(usedPercent: number): string {
  switch (usageMeterTone(usedPercent)) {
    case 'danger': return 'orca_status_failed';
    case 'warning': return 'orca_status_working';
    default: return 'orca_status_done';
  }
}

export type SettingsRowId =
  'appearance' |
  'surfaceEffects' |
  'language' |
  'notifications' |
  'appLock' |
  'diagnosticsLog' |
  'privacy' |
  'computers' |
  'usage' |
  'connectionDiagnostics' |
  'about';

export interface SettingsIconMap {
  appearance: string;
  surfaceEffects: string;
  language: string;
  notifications: string;
  appLock: string;
  diagnosticsLog: string;
  privacy: string;
  computers: string;
  usage: string;
  connectionDiagnostics: string;
  about: string;
}

export const SETTINGS_ICON_MAP: SettingsIconMap = {
  appearance: 'ui_sun_moon',
  surfaceEffects: 'ui_sparkles',
  language: 'ui_globe',
  notifications: 'ui_bell',
  appLock: 'ui_shield',
  diagnosticsLog: 'ui_wrench',
  privacy: 'ui_shield_alert',
  computers: 'ui_monitor',
  usage: 'nav_usage',
  connectionDiagnostics: 'ui_terminal',
  about: 'ui_info'
};

export function settingsIconName(rowId: SettingsRowId): string {
  switch (rowId) {
    case 'appearance': return SETTINGS_ICON_MAP.appearance;
    case 'surfaceEffects': return SETTINGS_ICON_MAP.surfaceEffects;
    case 'language': return SETTINGS_ICON_MAP.language;
    case 'notifications': return SETTINGS_ICON_MAP.notifications;
    case 'appLock': return SETTINGS_ICON_MAP.appLock;
    case 'diagnosticsLog': return SETTINGS_ICON_MAP.diagnosticsLog;
    case 'privacy': return SETTINGS_ICON_MAP.privacy;
    case 'computers': return SETTINGS_ICON_MAP.computers;
    case 'usage': return SETTINGS_ICON_MAP.usage;
    case 'connectionDiagnostics': return SETTINGS_ICON_MAP.connectionDiagnostics;
    case 'about': return SETTINGS_ICON_MAP.about;
  }
}

export function agentSemanticStatus(status: string): SemanticStatus {
  if (agentRunning(status)) {
    return 'working';
  }
  if (agentNeedsYou(status)) {
    return 'question';
  }
  if (status === 'done') {
    return 'done';
  }
  if (status === 'failed' || status === 'error' || status === 'interrupted') {
    return 'failed';
  }
  return 'idle';
}

export function automationRunSemanticStatus(status: string): SemanticStatus {
  switch (status) {
    case 'running':
    case 'queued':
      return 'working';
    case 'completed':
    case 'succeeded':
      return 'done';
    case 'failed':
      return 'failed';
    default:
      return 'idle';
  }
}

export function hostSemanticStatus(state: ConnectionState): SemanticStatus {
  switch (state) {
    case ConnectionState.Connected:
      return 'done';
    case ConnectionState.Connecting:
    case ConnectionState.Reconnecting:
      return 'working';
    case ConnectionState.Failed:
      return 'failed';
    default:
      return 'idle';
  }
}

export function hostSummarySubtitle(
  state: ConnectionState,
  activeCount: number,
  statusText: string,
  activeLabel: string = '个活跃'
): string {
  const parts: string[] = [];
  if (activeCount > 0) {
    parts.push(`${activeCount} ${activeLabel}`);
  }
  if (statusText.trim()) {
    parts.push(statusText.trim());
  } else if (state === ConnectionState.Connected) {
    parts.push('已连接');
  }
  return parts.join(' · ');
}

export function detailSubtitleText(hostName: string, status: string, fallbackStatus: string): string {
  const right = status.trim() || fallbackStatus.trim();
  const left = hostName.trim();
  if (left && right) {
    return `${left} · ${right}`;
  }
  return left || right;
}

export function filterAgentSessions(
  rows: AgentActivityRow[],
  hostId: string,
  query: string,
  sortMode: string
): AgentActivityRow[] {
  const term = query.trim().toLowerCase();
  const filtered = rows.filter((row: AgentActivityRow) => {
    if (hostId && row.hostId !== hostId) {
      return false;
    }
    if (!term) {
      return true;
    }
    const haystack = [
      row.title,
      row.hostName,
      worktreeTitle(row.tree),
      row.tree.branch ?? '',
      row.agentType ?? ''
    ].join(' ').toLowerCase();
    return haystack.includes(term);
  });
  return filtered.sort((left: AgentActivityRow, right: AgentActivityRow) => sortMode === 'name'
    ? left.title.localeCompare(right.title)
    : (right.time || 0) - (left.time || 0));
}

export function sessionFilterActiveCount(hostId: string, sortMode: string): number {
  let count = 0;
  if (hostId.trim()) {
    count++;
  }
  if (sortMode && sortMode !== 'recent') {
    count++;
  }
  return count;
}

export function homeCompactBottomPadding(bottomInset: number, wide: boolean,
  gestureBottom: number = 0, keyboardVisible: boolean = false): number {
  return (wide ? 16 : 74 + Math.max(0, bottomInset)) +
    effectiveGestureBottom(gestureBottom, keyboardVisible);
}

// The gesture indicator only reserves extra room while the keyboard is hidden. Any scrolling
// page extends its background under the indicator and appends this amount to its own tail.
export function effectiveGestureBottom(gestureBottom: number, keyboardVisible: boolean): number {
  if (keyboardVisible) {
    return 0;
  }
  return Number.isFinite(gestureBottom) && gestureBottom > 0 ? gestureBottom : 0;
}

export function withGestureBottom(baseBottom: number, gestureBottom: number, keyboardVisible: boolean): number {
  const base = Number.isFinite(baseBottom) && baseBottom > 0 ? baseBottom : 0;
  return base + effectiveGestureBottom(gestureBottom, keyboardVisible);
}

// Active recovery keeps the last error for diagnostics but must not paint it as a final failure.
export function shouldShowConnectionFault(state: ConnectionState, hasFault: boolean, needsPairing: boolean = false): boolean {
  if (!hasFault) {
    return false;
  }
  if (needsPairing) {
    return true;
  }
  return state !== ConnectionState.Connected && state !== ConnectionState.Connecting &&
    state !== ConnectionState.Reconnecting;
}

// Only keep the cached read-only hint when the content really cannot be refreshed or written.
export function shouldShowCachedReadOnly(hasContent: boolean, phase: string, online: boolean): boolean {
  if (!hasContent) {
    return false;
  }
  if (phase === 'loading' || phase === 'slow' || phase === 'ready') {
    return false;
  }
  return phase === 'failed' || !online;
}

export function shouldShowActivityEmpty(settled: boolean, visibleCount: number): boolean {
  return settled && visibleCount === 0;
}

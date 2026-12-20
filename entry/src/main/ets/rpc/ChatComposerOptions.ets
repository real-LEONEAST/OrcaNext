import { t } from '../ui/models/Localizer';
import type { JournalPosition, RewindSupport, ThreadGoalReport } from './AgentSessionExtras';
export interface ChatModelChoice {
  id: string;
  label: string;
  supportsAutoMode?: boolean;
  efforts?: ChatOptionChoice[];
  chatEfforts?: ChatOptionChoice[];
}

export interface ChatOptionChoice {
  value: string;
  label: string;
}

export interface ChatOptionValues {
  model?: string;
  permissionMode?: string;
  effort?: string;
  interactionMode?: string;
}

interface ChatContextWindow {
  tokens: number;
  capturedAt: number;
}

interface ChatContextTokenUsage {
  inputTokens: number;
  cacheCreationInputTokens?: number;
  cacheReadInputTokens?: number;
}

interface ChatContextUsed {
  kind: string;
  capturedAt: number;
  usedTokens?: number;
  windowTokens?: number;
  percentage?: number;
  usage?: ChatContextTokenUsage;
}

export interface ChatContextUsage {
  used?: ChatContextUsed;
  window?: ChatContextWindow;
}

export interface ChatOptions {
  models: ChatModelChoice[];
  rewind?: RewindSupport;
  threadGoal?: ThreadGoalReport;
  reportedThreadGoal?: ThreadGoalReport;
  current: ChatOptionValues;
  acceptsImages?: boolean;
  contextUsage?: ChatContextSnapshot;
  accountUsage?: boolean;
  conversationCommands?: string[];
  compactInstructions?: boolean;
  // Optional host-provided ghost text for the empty composer. Older hosts omit it.
  promptSuggestion?: string;
}

export interface ChatContextSnapshot {
  current: ChatContextUsage;
  contextFloor?: JournalPosition;
}

export interface ChatPermissionChoice {
  value: string;
  label: string;
}

export function chatPermissionLabel(mode: string): string {
  switch (mode) {
    case 'ask': return t('pres_permission_ask', '先询问');
    case 'accept-edits': return t('pres_permission_accept_edits', '允许文件编辑');
    case 'auto': return t('pres_permission_auto', '自动审批');
    case 'full-access': return t('pres_permission_full', '完全访问（不询问）');
    case 'own': return t('pres_permission_own', '使用代理自身设置');
    default: return t('pres_permission', '权限');
  }
}

export function chatPermissions(agent: string, model?: ChatModelChoice, supportsOwn: boolean = false):
  ChatPermissionChoice[] {
  let modes: string[];
  switch (agent) {
    case 'claude':
      modes = model?.supportsAutoMode === true ? ['ask', 'accept-edits', 'auto', 'full-access'] :
        ['ask', 'accept-edits', 'full-access'];
      break;
    case 'antigravity':
      modes = ['ask', 'accept-edits', 'full-access'];
      break;
    case 'codex':
    case 'kimi':
    case 'goose':
    case 'droid':
      modes = ['ask', 'auto', 'full-access'];
      break;
    case 'grok':
    case 'opencode':
    case 'opencode2':
    case 'omp':
    case 'copilot':
    case 'cursor':
    case 'kiro':
      modes = ['ask', 'full-access'];
      break;
    default:
      return [];
  }
  if (supportsOwn) {
    modes.push('own');
  }
  return modes.map((value: string): ChatPermissionChoice => ({ value, label: chatPermissionLabel(value) }));
}

export function mergeChatContext(previous: ChatContextUsage | undefined, next: ChatContextUsage): ChatContextUsage {
  const used = next.used && (!previous?.used || next.used.capturedAt >= previous.used.capturedAt)
    ? next.used : previous?.used;
  const window = next.window && (!previous?.window || next.window.capturedAt >= previous.window.capturedAt)
    ? next.window : previous?.window;
  return { used, window };
}

function tokenLabel(value: number): string {
  return value >= 1000 ? (value / 1000).toFixed(1).replace(/\.0$/, '') + 'k' : value.toString();
}

export function chatContextLabel(usage?: ChatContextUsage): string {
  const used = usage?.used;
  if (!used || used.kind === 'unknown') {
    return t('pres_context_none', '上下文暂无数据');
  }
  const count = used.kind === 'estimate' && used.usage
    ? used.usage.inputTokens + (used.usage.cacheCreationInputTokens ?? 0) + (used.usage.cacheReadInputTokens ?? 0)
    : used.usedTokens;
  const limit = used.windowTokens ?? usage?.window?.tokens;
  if (count === undefined || !Number.isFinite(count) || count < 0) {
    return t('pres_context_none', '上下文暂无数据');
  }
  const prefix = used.kind === 'estimate' ? t('pres_context_estimate', '上下文约 ') : t('pres_context', '上下文 ');
  if (limit === undefined || !Number.isFinite(limit) || limit <= 0) {
    return prefix + tokenLabel(count) + ' tokens';
  }
  const percent = used.percentage ?? Math.round(100 * count / limit);
  return prefix + percent.toString() + '% · ' + tokenLabel(count) + '/' + tokenLabel(limit);
}

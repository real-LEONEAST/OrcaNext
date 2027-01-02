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

export interface ModelSection {
  title: string;
  items: ChatModelChoice[];
}

function modelFamily(id: string, other: string): string {
  const slash = id.indexOf('/');
  if (slash > 0) return id.slice(0, slash);
  const lower = id.toLowerCase();
  if (/^(gpt|o[1-9]|codex)([-._:]|$)/.test(lower)) return 'OpenAI';
  if (lower.startsWith('claude')) return 'Claude';
  if (lower.startsWith('gemini')) return 'Gemini';
  if (lower.startsWith('deepseek')) return 'DeepSeek';
  if (lower.startsWith('qwen')) return 'Qwen';
  if (lower.startsWith('glm')) return 'GLM';
  if (lower.startsWith('kimi')) return 'Kimi';
  if (lower.startsWith('grok')) return 'Grok';
  return other;
}

export function modelSections(models: ChatModelChoice[], query: string, other: string): ModelSection[] {
  const sections = new Map<string, ModelSection>();
  const seen = new Set<string>();
  const needle = query.trim().toLowerCase();
  for (const model of models) {
    if (!model.id || seen.has(model.id)) continue;
    const title = modelFamily(model.id, other);
    if (needle && !(title + ' ' + model.id + ' ' + model.label).toLowerCase().includes(needle)) continue;
    seen.add(model.id);
    let section = sections.get(title);
    if (!section) {
      section = { title, items: [] };
      sections.set(title, section);
    }
    section.items.push(model);
  }
  return Array.from(sections.values());
}

export function modelEfforts(model?: ChatModelChoice): ChatOptionChoice[] {
  const seen = new Set<string>();
  return (model?.efforts ?? []).concat(model?.chatEfforts ?? []).filter(choice => {
    if (seen.has(choice.value)) return false;
    seen.add(choice.value);
    return true;
  });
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

import type { Repo, SessionTab, Worktree } from '../../rpc/RuntimeRpc';
import type { TranscriptMessage } from './ChatTranscript';
import { repoNameFromPath, worktreeTitle } from './RecentWorktrees';

const GENERIC_TITLE_EN =
  /^(?:(?:antigravity|codex|claude(?:\s*code)?|gemini|grok|opencode|pi|aider|amp|ante|aug|cursor|agent|assistant|chat|ai)(?:\s+(?:chat|session|conversation|tab))?|new\s+(?:chat|session|conversation|tab)|untitled(?:\s+(?:chat|session|conversation))?)$/i;

const GENERIC_TITLE_ZH =
  /^(?:新对话|新会话|新建对话|未命名对话|未命名会话|主对话|智能体|会话|对话)$/;

const ACTIVE_STATES = new Set<string>([
  'interrupted',
  'permission',
  'monitoring',
  'working',
  'waiting',
  'blocked',
  'error',
  'failed',
  'pending-handle'
]);

const FIRST_MESSAGE_MAX_CHARS = 36;

export function isGenericSessionTitle(title: string): boolean {
  const value = title.trim();
  if (!value) {
    return true;
  }
  return GENERIC_TITLE_EN.test(value) || GENERIC_TITLE_ZH.test(value);
}

export function isHighlightedTabState(stateKey: string): boolean {
  return ACTIVE_STATES.has(stateKey.trim());
}

export function firstUserMessageTitle(rows: TranscriptMessage[], atStart: boolean,
  maxChars: number = FIRST_MESSAGE_MAX_CHARS): string {
  if (!atStart || !Array.isArray(rows) || !rows.length) {
    return '';
  }
  const limit = Number.isFinite(maxChars) && maxChars > 0 ? Math.floor(maxChars) : FIRST_MESSAGE_MAX_CHARS;
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (!row || row.role !== 'user' || row.automation) {
      continue;
    }
    const parts: string[] = [];
    for (let j = 0; j < row.sections.length; j++) {
      const section = row.sections[j];
      if (!section || section.image ||
        section.kind === 'tool' || section.kind === 'diff' || section.kind === 'reasoning' ||
        section.kind === 'attachment' || section.kind === 'visual' || section.kind === 'permission') {
        continue;
      }
      const raw = section.detail || section.summary || section.title || '';
      const clean = raw.replace(/\s+/g, ' ').trim();
      if (clean) {
        parts.push(clean);
        break;
      }
    }
    if (parts.length) {
      const text = parts[0];
      return text.length > limit ? text.slice(0, limit).trimEnd() + '…' : text;
    }
  }
  return '';
}

export function sessionProjectName(tree?: Worktree, repo?: Repo): string {
  const repoDisplay = repo?.displayName?.trim() ?? '';
  if (repoDisplay) {
    return repoDisplay;
  }
  if (!tree || tree.id === 'global-floating-terminal') {
    return '';
  }
  if (tree.id.startsWith('folder:')) {
    return worktreeTitle(tree);
  }
  if (tree.isMainWorktree !== undefined) {
    const fromPath = repoNameFromPath(tree).trim();
    if (fromPath) {
      return fromPath;
    }
  }
  return worktreeTitle(tree);
}

export function sessionHeaderTitle(
  tab: SessionTab | undefined,
  worktree: Worktree,
  mode: string,
  terminalLabel: string,
  fallbackTypeLabel: string,
  activityTitle: string = '',
  firstMessageTitle: string = ''
): string {
  if (!tab) {
    return worktreeTitle(worktree);
  }
  const custom = tab.customTitle?.trim() ?? '';
  const raw = tab.title?.trim() ?? '';
  const isChat = !!tab.sessionId;
  let base = custom || raw || fallbackTypeLabel;
  if (!custom && isChat && isGenericSessionTitle(raw)) {
    const activity = activityTitle.trim();
    const firstMessage = firstMessageTitle.trim();
    if (activity && !isGenericSessionTitle(activity)) {
      base = activity;
    } else if (firstMessage) {
      base = firstMessage;
    }
  }
  if (mode === 'terminal' && isChat && terminalLabel) {
    return `${base} · ${terminalLabel}`;
  }
  return base;
}

export function sessionHeaderSubtitle(
  projectName: string,
  stateKey: string,
  stateLabel: string,
  connected: boolean
): string {
  if (!connected) {
    return '';
  }
  const project = projectName.trim();
  const label = stateLabel.trim();
  if (project) {
    if (isHighlightedTabState(stateKey) && label) {
      return `${project} · ${label}`;
    }
    return project;
  }
  return label;
}

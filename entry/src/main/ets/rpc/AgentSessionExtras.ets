import { t } from '../ui/models/Localizer';
import type { ChatItem } from './RuntimeRpc';
import type { ChatModelChoice } from './ChatComposerOptions';

export const PHONE_REWIND = 'agent-session.rewind.phone.v1';
export const REWIND_FILES = 'agent-session.rewind-files.v1';
export const PHONE_RESTART_RESUME = 'agent-session.restart-resume.phone.v1';
export const PHONE_DELETE = 'agent-session.delete.phone.v1';
export const CHAT_MCP = 'agent-session.mcp.v1';
export const PHONE_THREAD_GOAL = 'agent-session.thread-goal.phone.v1';
export const SKIP_ASYNC_QUESTIONS = 'agent-session.skip-async-questions.v1';
export const CHAT_STATUS_FEED = 'agent-session.status-feed.v1';
export const MODEL_CATALOG = 'agent-session.coherent-model-catalog.v1';
export const MODEL_SAVED = 'agent-session.model-catalog.saved-only.v1';
export const MODEL_PROGRESS = 'agent-session.model-catalog.progress.v1';
export const MODEL_EFFORTS = 'agent-session.model-catalog.model-efforts.v1';

export interface RewindFields { itemId: string; expectedEpoch: string }
export interface RewindReceipt { itemId: string; epoch: string }
export interface RewindCheckpoint { canRestoreFiles: boolean; reason?: string }
export interface RewindSupport { supported: boolean; reason?: string; portable?: boolean }
export interface RestartOffer {
  sessionId: string;
  workspaceId: string;
  surface?: string;
  agent?: string;
  latestPrompt?: string;
}
export interface RestartOffers { sessions?: RestartOffer[]; failed?: RestartOffer[] }
export interface DeleteChatResult { outcome: string; reason?: string }
export interface ModelCatalogParams {
  agent: string;
  sessionId?: string;
  selectedModel?: string;
  worktree?: string;
  waitForListing?: boolean;
}
export interface ModelCatalogResult { origin: string; models?: ChatModelChoice[]; listingInProgress?: boolean }
export interface ThreadGoal { objective: string; status: string }
export interface ThreadGoalTransition { state: string; goal?: ThreadGoal }
export interface ThreadGoalReport { current: ThreadGoal | null; contextFloor?: JournalPosition }
export interface JournalPosition { epoch: string; sequence: number }
export interface GoalChange { kind: string; objective?: string; status?: string }
export interface GoalFields { change: GoalChange }
export interface GoalReceipt { change: string }
export interface McpOperation { action: string; server?: string; enabled?: boolean; callbackUrl?: string }
export interface McpServer {
  name: string; status: string; source?: string; toolCount?: number; error?: string;
  canSignIn?: boolean; canReconnect?: boolean; canToggle?: boolean;
}
export interface McpSignIn { server: string; url: string; finish: string }
export interface McpResult { status: string; servers?: McpServer[]; signIn?: McpSignIn; message?: string }
export interface AsyncQuestion { itemId: string; text: string }
export interface ChatStatus {
  sessionId: string;
  awaitsQuestion?: AsyncQuestion;
  asyncQuestionsSkippedThrough?: string;
  rewindBlockedReason?: string;
}
export interface ChatStatusEvent { type: string; sessions?: ChatStatus[]; session?: ChatStatus; sessionIds?: string[] }

export function rewindTarget(item: ChatItem, items: ChatItem[], floor?: JournalPosition): boolean {
  if (item.body.kind !== 'message' || item.body.role !== 'user' ||
    ['automation-run', 'card-answer', 'bot-created'].includes(item.body.origin ?? '') ||
    (floor !== undefined && item.sequence <= floor.sequence) || item.turnScope?.kind === 'unknown') {
    return false;
  }
  if (item.turnScope?.kind !== 'turn') {
    return true;
  }
  const turn = items.find(row => row.itemId === item.turnScope?.turnItemId);
  return (turn?.body.turnLifecycle?.userItemId ?? turn?.body.userItemId) === item.itemId;
}

export function rewindFloor(items: ChatItem[], epoch: string, reported?: JournalPosition): JournalPosition {
  let sequence = reported?.epoch === epoch ? reported.sequence : 0;
  for (const item of items) {
    if (item.body.kind === 'status' && (item.body.contextClear || item.body.presentation === 'forked-from')) {
      sequence = Math.max(sequence, item.sequence);
    }
  }
  return { epoch, sequence };
}

export function currentThreadGoal(items: ChatItem[], epoch: string, report?: ThreadGoalReport): ThreadGoal | null {
  if (!report) {
    return null;
  }
  const floor = report.contextFloor?.epoch === epoch ? report.contextFloor.sequence : 0;
  for (let index = items.length - 1; index >= 0 && items[index].sequence > floor; index--) {
    const item = items[index];
    if (item.body.kind === 'status' && !item.agentId) {
      if (item.body.contextClear) {
        return null;
      }
      if (item.body.threadGoal) {
        return item.body.threadGoal.state === 'set' ? item.body.threadGoal.goal ?? null : null;
      }
    }
  }
  return report.current;
}

export function chatDeleteRefusal(reason?: string): string {
  switch (reason) {
    case 'workers': return t('agent22_delete_workers', "An orchestration is still waiting for this chat.");
    case 'group': return t('agent22_delete_group', "A group still uses this chat.");
    case 'home': return t('agent22_delete_home', "The managed agent’s home chat cannot be deleted.");
    default: return t('agent22_delete_refused', "The host refused to delete the chat.");
  }
}

export function mergeCatalogModels(session: ChatModelChoice[], catalog?: ModelCatalogResult): ChatModelChoice[] {
  if (!catalog || !['probe', 'live-session'].includes(catalog.origin) || !Array.isArray(catalog.models)) {
    return session;
  }
  const models = new Map<string, ChatModelChoice>();
  for (const row of catalog.models) {
    if (row && typeof row.id === 'string' && row.id && typeof row.label === 'string') {
      models.set(row.id, row);
    }
  }
  session.forEach(row => {
    const listed = models.get(row.id);
    models.set(row.id, listed ? {
      id: row.id, label: listed.label || row.label,
      supportsAutoMode: row.supportsAutoMode ?? listed.supportsAutoMode,
      efforts: row.efforts?.length ? row.efforts : listed.efforts,
      chatEfforts: row.chatEfforts?.length ? row.chatEfforts : listed.chatEfforts
    } : row);
  });
  return Array.from(models.values());
}

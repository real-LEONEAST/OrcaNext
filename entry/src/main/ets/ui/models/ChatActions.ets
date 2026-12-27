import { ChatSubmissionState, ChatWorkState, isPendingPrompt, LatestTurn } from '../../rpc/AgentControl';
import type { ChatItem, SessionTab } from '../../rpc/RuntimeRpc';
import { AgentActivityRow, agentRunning, chatPaneKey, sessionIdForPane } from '../../rpc/AgentActivity';

export function sessionTabForPane(tabs: SessionTab[], paneKey: string): SessionTab | undefined {
  const sessionId = sessionIdForPane(paneKey);
  if (sessionId) {
    const exact = tabs.filter(tab => tab.sessionId === sessionId);
    const matches = exact.length ? exact : tabs.filter(tab => tab.sessionId && tab.replacesSessionId === sessionId);
    return matches.length === 1 ? matches[0] : undefined;
  }
  const leaves = tabs.filter(tab => tab.parentTabId && tab.leafId && tab.parentTabId + ':' + tab.leafId === paneKey);
  return leaves.length === 1 ? leaves[0] : undefined;
}

export function viewedTabPane(tabs: SessionTab[], selected: SessionTab, mode: string): string {
  const key = mode === 'chat' && selected.sessionId ? chatPaneKey(selected.sessionId) :
    mode === 'terminal' && selected.terminal && selected.parentTabId && selected.leafId ?
      selected.parentTabId + ':' + selected.leafId : '';
  return key && sessionTabForPane(tabs, key)?.id === selected.id ? key : '';
}

export function latestChatTurn(items: ChatItem[], state: ChatWorkState): LatestTurn | null {
  if (state.latestTurn !== undefined) {
    return state.latestTurn;
  }
  for (let index = items.length - 1; index >= 0; index--) {
    const item = items[index];
    const body = item.body;
    if (body.contextClear) {
      break;
    }
    if (body.kind === 'turn' && body.turnId && body.state) {
      return { itemId: item.itemId, turn: { turnId: body.turnId, state: body.state, outcome: body.outcome } };
    }
    if (body.turnLifecycle?.turnId) {
      return { itemId: item.itemId, turn: body.turnLifecycle };
    }
  }
  return null;
}

export function legacyPendingPrompts(items: ChatItem[], state: ChatWorkState): ChatItem[] {
  const prompts: ChatItem[] = [];
  for (let index = items.length - 1; index >= 0; index--) {
    const item = items[index];
    if (item.body.contextClear) {
      break;
    }
    if (isPendingPrompt(item) && (state.actionablePromptIds?.includes(item.itemId) ?? true)) {
      prompts.unshift(item);
    }
  }
  return prompts;
}

export function interruptedTurnToContinue(items: ChatItem[], latest: LatestTurn | null,
  submissions: ChatSubmissionState[]): string {
  if (latest?.turn.state !== 'interrupted' || latest.turn.outcome ||
    submissions.some(submission => submission.dispatchState === 'pending')) {
    return '';
  }
  let foundStop = false;
  for (let index = items.length - 1; index >= 0; index--) {
    const item = items[index];
    if (item.itemId === latest.itemId) {
      break;
    }
    if (item.body.contextClear || (item.body.kind === 'message' && item.body.role === 'user')) {
      return '';
    }
    if (item.body.kind === 'status' && item.turnScope?.turnItemId === latest.itemId &&
      ['quit', 'update', 'crash', 'reboot'].includes(item.body.orcaStop?.cause ?? '')) {
      foundStop = true;
    }
  }
  return foundStop ? latest.itemId : '';
}

const QUOTE_LIMIT = 4000;

export function formatQuoteDraft(existing: string, text: string): string {
  const trimmed = text.trim();
  if (!trimmed) {
    return existing;
  }
  const clipped = trimmed.length > QUOTE_LIMIT ? trimmed.slice(0, QUOTE_LIMIT).trimEnd() + '…' : trimmed;
  const quoted = clipped.replace(/\r\n?/g, '\n').split('\n').map(line => '> ' + line).join('\n');
  const current = existing.trimEnd();
  return current ? current + '\n\n' + quoted + '\n\n' : quoted + '\n\n';
}

export interface StreamableRow {
  key: string;
  role: string;
}

export function streamingAssistantKey(rows: StreamableRow[], working: boolean): string {
  if (!working || !rows.length) {
    return '';
  }
  for (let index = rows.length - 1; index >= 0; index--) {
    const row = rows[index];
    if (row.role === 'user') {
      return '';
    }
    if (row.role === 'assistant') {
      return row.key;
    }
  }
  return '';
}

export function formatElapsedClock(elapsedMs: number): string {
  const totalSeconds = Math.max(0, Math.floor(elapsedMs / 1000));
  if (totalSeconds < 60) {
    return '';
  }
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  const seconds = totalSeconds % 60;
  if (hours > 0) {
    return hours.toString() + ':' + minutes.toString().padStart(2, '0') + ':' + seconds.toString().padStart(2, '0');
  }
  return minutes.toString() + ':' + seconds.toString().padStart(2, '0');
}

// Historical display only. A duration or start time is never a read receipt timestamp.
export function settledTurnSeconds(item: ChatItem): number | undefined {
  const body = item.body;
  const turn = body.kind === 'turn' ? body : body.kind === 'status' ? body.turnLifecycle : undefined;
  if (!turn || (turn.state !== 'completed' && turn.state !== 'interrupted') || turn.outcome === 'rejected') {
    return undefined;
  }
  const start = turn.startedAt;
  if (typeof start !== 'number' || !Number.isFinite(start) || start <= 0) {
    return undefined;
  }
  const end = turn.completedAt;
  const elapsed = typeof end === 'number' && Number.isFinite(end) && end >= start ? end - start : undefined;
  const requested = turn.requestedAt;
  if (elapsed !== undefined && typeof requested === 'number' && Number.isFinite(requested) && requested > 0) {
    return Math.floor(elapsed / 1000);
  }
  const duration = turn.durationMs;
  if (typeof duration === 'number' && Number.isFinite(duration) && duration >= 0) {
    return Math.floor(duration / 1000);
  }
  return elapsed === undefined ? undefined : Math.floor(elapsed / 1000);
}

export function activeTurnStartedAt(items: ChatItem[], latest: LatestTurn | null, fallbackAt: number = 0): number {
  if (!latest || latest.turn.state !== 'running') {
    return fallbackAt > 0 ? fallbackAt : 0;
  }
  const turnItem = items.find(item => item.itemId === latest.itemId);
  if (typeof turnItem?.observedAt === 'number' && Number.isFinite(turnItem.observedAt) && turnItem.observedAt > 0) {
    return turnItem.observedAt;
  }
  const openerId = turnItem?.body.userItemId ?? turnItem?.body.turnLifecycle?.userItemId;
  if (openerId) {
    const opener = items.find(item => item.itemId === openerId);
    if (typeof opener?.observedAt === 'number' && Number.isFinite(opener.observedAt) && opener.observedAt > 0) {
      return opener.observedAt;
    }
  }
  return fallbackAt > 0 ? fallbackAt : 0;
}

export function runningSubtasksForChat(rows: AgentActivityRow[], hostId: string, sessionId: string,
  worktreeId: string = '', botFolderWorkspaceId: string = ''): AgentActivityRow[] {
  if (!rows.length || !hostId) {
    return [];
  }
  const selfPane = sessionId ? chatPaneKey(sessionId) : '';
  const folderWorktree = botFolderWorkspaceId ? 'folder:' + botFolderWorkspaceId : '';
  return rows.filter(row => {
    if (row.hostId !== hostId || !agentRunning(row.status)) {
      return false;
    }
    if (selfPane && row.paneKey === selfPane) {
      return false;
    }
    if (selfPane && row.parentPaneKey === selfPane) {
      return true;
    }
    if (folderWorktree && row.worktreeId === folderWorktree) {
      return true;
    }
    if (worktreeId && row.worktreeId === worktreeId) {
      return true;
    }
    return false;
  }).slice(0, 2);
}

import { ChatSubmissionState, ChatWorkState, isPendingPrompt, LatestTurn } from '../../rpc/AgentControl';
import type { ChatItem, SessionTab } from '../../rpc/RuntimeRpc';
import { sessionIdForPane } from '../../rpc/AgentActivity';

export function sessionTabForPane(tabs: SessionTab[], paneKey: string): SessionTab | undefined {
  const sessionId = sessionIdForPane(paneKey);
  if (sessionId) {
    return tabs.find(tab => tab.sessionId === sessionId || tab.replacesSessionId === sessionId);
  }
  return tabs.find(tab => tab.parentTabId && tab.leafId && tab.parentTabId + ':' + tab.leafId === paneKey);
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

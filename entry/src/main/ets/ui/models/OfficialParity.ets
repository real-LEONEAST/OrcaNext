import type { ChatOptions } from '../../rpc/ChatComposerOptions';
import type { SessionTab } from '../../rpc/RuntimeRpc';
import type { WorktreeCreateParams } from '../../rpc/AgentControl';
import { RpcError } from '../../rpc/RpcConnection';
import { ChatDraft } from './DetailState';
import { visibleTabCount } from './DrawerTabs';
import { tabActionUnavailable } from './SessionManagement';

export const PROMPT_SUGGESTION = 'agent-session.prompt-suggestion.phone.v1';

export function publishedTabCount(tabs: SessionTab[], tabsReady: boolean): number {
  return tabsReady ? visibleTabCount(tabs) : 0;
}

export function completedSessionTabs(tabs: SessionTab[]): SessionTab[] {
  const done: SessionTab[] = [];
  for (const tab of tabs) {
    if (tab.type !== 'agent-session') {
      continue;
    }
    const status = tab.chatStatus ?? tab.agentStatus;
    if (status?.interrupted) {
      continue;
    }
    const state = status?.state ?? tab.status;
    if (state === 'done') {
      done.push(tab);
    }
  }
  return done;
}

export function closableCompletedTabs(tabs: SessionTab[], capabilities: string[] | undefined,
  unavailableWrites: string[]): SessionTab[] {
  if (unavailableWrites.includes('close')) {
    return [];
  }
  return completedSessionTabs(tabs).filter(tab => !tabActionUnavailable('close', tab, tabs, capabilities));
}

export function promptSuggestion(options: ChatOptions | undefined, capabilities: string[] | undefined): string {
  if (!capabilities || !capabilities.includes(PROMPT_SUGGESTION)) {
    return '';
  }
  const value = options?.promptSuggestion;
  return typeof value === 'string' ? value.trim() : '';
}

export function canShowPromptSuggestion(value: string, online: boolean, readOnly: boolean, text: string,
  attachmentCount: number, busy: boolean, pendingSend: boolean, pendingCommand: boolean, sending: boolean): boolean {
  return online && !readOnly && value.length > 0 && text.length === 0 && attachmentCount === 0 && !busy &&
    !pendingSend && !pendingCommand && !sending;
}

// Accepting a suggestion only writes the draft. It must never send or queue a message.
export function acceptPromptSuggestion(draft: ChatDraft, suggestion: string): boolean {
  const value = suggestion.trim();
  if (!value || draft.text.length > 0 || draft.busy || draft.sending || draft.pendingSend || draft.pendingCommand) {
    return false;
  }
  draft.replaceText(value, value.length);
  return true;
}

export interface WorktreeCreateAttempt {
  params: WorktreeCreateParams;
  replayOnly: boolean;
}

export function nextWorktreeAttempt(pending: WorktreeCreateParams | undefined,
  make: () => WorktreeCreateParams): WorktreeCreateAttempt {
  if (pending) {
    // A retry asks the host to replay the stored receipt instead of creating a second worktree.
    return { params: pending, replayOnly: true };
  }
  return { params: make(), replayOnly: false };
}

export function uncertainCreateError(error: Error): boolean {
  return !(error instanceof RpcError) ||
    ['timeout', 'disconnected', 'protocol', 'transport', 'send_failed'].includes(error.code);
}

export function createCapabilityMissing(error: Error): boolean {
  return error instanceof RpcError &&
    ['method_not_found', 'method_not_supported', 'unknown_method', 'permission_denied', 'invalid_params'].includes(error.code);
}

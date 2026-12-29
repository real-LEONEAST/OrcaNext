import type { PromptSuggestion } from '../../rpc/RuntimeRpc';
import type { SessionTab } from '../../rpc/RuntimeRpc';
import type { WorktreeCreateParams } from '../../rpc/AgentControl';
import { RpcError } from '../../rpc/RpcConnection';
import { ChatDraft } from './DetailState';
import { visibleTabCount } from './DrawerTabs';
import { tabActionUnavailable } from './SessionManagement';

export const PROMPT_SUGGESTION = 'agent-session.prompt-suggestions.v1';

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

export function promptSuggestion(value: PromptSuggestion | null | undefined, capabilities: string[] | undefined): string {
  if (!capabilities?.includes(PROMPT_SUGGESTION) || !value || typeof value.id !== 'string' ||
    !value.id.trim() || value.id.length > 512 || typeof value.text !== 'string') return '';
  const text = value.text.trim();
  if (!text || text.length > 1000 || text === 'NO_PREDICTION' || /^\{[\s\S]*\}$/.test(text)) return '';
  return text;
}

export interface PromptCandidate {
  text: string;
  token: string;
  edit: number;
}

export class PromptSuggestions {
  private readonly seen = new Set<string>();
  private sequence = 0;

  reset(): void {
    this.seen.clear();
    this.sequence++;
  }

  receive(value: PromptSuggestion | null, capabilities: string[] | undefined, edit: number,
    previous?: PromptCandidate): PromptCandidate | undefined {
    const text = promptSuggestion(value, capabilities);
    if (!value || !text) return undefined;
    if (this.seen.has(value.id)) return previous;
    this.seen.add(value.id);
    if (this.seen.size > 128) this.seen.delete(Array.from(this.seen)[0]);
    return { text, token: (++this.sequence).toString(), edit };
  }
}

export function acceptsSwipe(start: number, dx: number, dy: number, speed: number): boolean {
  return start >= 24 && dx > Math.abs(dy) && (dx >= 40 || (dx >= 16 && speed >= 450));
}

export function canShowPromptSuggestion(value: string, online: boolean, readOnly: boolean, text: string,
  attachmentCount: number, busy: boolean, pendingSend: boolean, pendingCommand: boolean, sending: boolean): boolean {
  return online && !readOnly && value.length > 0 && text.length === 0 && attachmentCount === 0 && !busy &&
    !pendingSend && !pendingCommand && !sending;
}

// Accepting a suggestion only writes the draft. It must never send or queue a message.
export function acceptPromptSuggestion(draft: ChatDraft, suggestion: string): boolean {
  const value = suggestion.trim();
  if (!value || draft.retired || draft.composing || draft.attachments.length || draft.text.length > 0 || draft.busy || draft.sending || draft.pendingSend || draft.pendingCommand) {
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

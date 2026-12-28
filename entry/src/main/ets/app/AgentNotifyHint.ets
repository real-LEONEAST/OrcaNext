import type { AgentNotice, AgentTarget } from '../rpc/AgentActivity';

export const STATUS_NOTIFICATION_ID = 7001;

export interface AgentNotifyTarget extends AgentTarget {
  key?: string;
}

export interface AgentAlert extends AgentNotice {
  agentState?: string;
}

// The desktop uses agent-task-complete for both prompts and finished turns.
// Unknown states and arbitrary notification text must never trigger a banner.
export function requiresOwnerAction(notice: AgentAlert): boolean {
  switch (notice.agentState) {
    case 'blocked':
    case 'waiting':
    case 'needs-input':
    case 'needs-you':
    case 'ask':
    case 'question':
    case 'decision':
    case 'permission':
    case 'permission-request':
    case 'approval':
    case 'approval-request':
    case 'waiting-on-owner':
      return true;
    default:
      return false;
  }
}

// Keep legacy and summary Wants target-only. An activity row's key is not an event key.
export function encodeAgentNotifyTarget(target: AgentTarget, eventKey?: string): string {
  const parts = [target.hostId, target.worktreeId, target.paneKey];
  if (eventKey) parts.push(eventKey);
  return JSON.stringify(parts);
}

export function decodeAgentNotifyTarget(raw?: string): AgentNotifyTarget | undefined {
  if (!raw) {
    return undefined;
  }
  try {
    const parts = JSON.parse(raw) as Object[];
    if (!Array.isArray(parts) || (parts.length !== 3 && parts.length !== 4) ||
      typeof parts[0] !== 'string' || typeof parts[1] !== 'string' || typeof parts[2] !== 'string') {
      return undefined;
    }
    const target: AgentNotifyTarget = { hostId: parts[0], worktreeId: parts[1], paneKey: parts[2] };
    if (parts.length === 4) {
      if (typeof parts[3] !== 'string' || !parts[3]) return undefined;
      target.key = parts[3];
    }
    return target;
  } catch {
    return undefined;
  }
}

export function agentNotifyId(target: AgentTarget): number {
  const value = encodeAgentNotifyTarget(target, (target as AgentNotifyTarget).key);
  let hash = 2166136261;
  for (let index = 0; index < value.length; index++) {
    hash ^= value.charCodeAt(index);
    hash = Math.imul(hash, 16777619);
  }
  const id = (hash >>> 0) % 2147483646 + 1;
  return id >= STATUS_NOTIFICATION_ID ? id + 1 : id;
}

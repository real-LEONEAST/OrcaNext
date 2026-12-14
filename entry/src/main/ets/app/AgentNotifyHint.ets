import type { AgentTarget } from '../rpc/AgentActivity';

export type AgentNotifyTarget = AgentTarget;

export function encodeAgentNotifyTarget(target: AgentTarget): string {
  return JSON.stringify([target.hostId, target.worktreeId, target.paneKey]);
}

export function decodeAgentNotifyTarget(raw?: string): AgentTarget | undefined {
  if (!raw) {
    return undefined;
  }
  try {
    const parts = JSON.parse(raw) as Object[];
    if (!Array.isArray(parts) || parts.length !== 3 ||
      typeof parts[0] !== 'string' || typeof parts[1] !== 'string' || typeof parts[2] !== 'string') {
      return undefined;
    }
    return { hostId: parts[0], worktreeId: parts[1], paneKey: parts[2] };
  } catch {
    return undefined;
  }
}

export function agentNotifyId(target: AgentTarget): number {
  const value = encodeAgentNotifyTarget(target);
  let hash = 2166136261;
  for (let index = 0; index < value.length; index++) {
    hash ^= value.charCodeAt(index);
    hash = Math.imul(hash, 16777619);
  }
  return (hash >>> 0) % 2147483647 + 1;
}

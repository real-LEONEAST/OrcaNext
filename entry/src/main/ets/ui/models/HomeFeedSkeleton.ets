import { AgentActivityRow, agentNeedsYou, agentRunning } from '../../rpc/AgentActivity';
import { ConnectionState } from '../../session/HostSession';

export const ACTIVITY_SKELETON_COUNT = 3;

export function hasPendingHostConnection(states: ConnectionState[]): boolean {
  return states.some(state =>
    state === ConnectionState.Connecting ||
    state === ConnectionState.Reconnecting ||
    state === ConnectionState.Connected
  );
}

export function showBotStripSkeleton(hostCount: number, catalogReady: boolean, stripItemCount: number,
  anyHostLoading: boolean): boolean {
  if (hostCount <= 0 || stripItemCount > 0 || catalogReady || !anyHostLoading) {
    return false;
  }
  return true;
}

export function showActivitySkeleton(hostCount: number, feedSettled: boolean, activeRowCount: number,
  agentRowCount: number, anyHostLoading: boolean): boolean {
  if (hostCount <= 0 || activeRowCount > 0 || agentRowCount > 0 || feedSettled || !anyHostLoading) {
    return false;
  }
  return true;
}

// Compute per-host active count from full untruncated feed summary/rows — NEVER from the 3-row Home preview slice.
export function resolveHostActiveCount(hostId: string, hostActiveCounts: Record<string, number>,
  agentRows: AgentActivityRow[]): number {
  const fromSummary = hostActiveCounts[hostId];
  if (typeof fromSummary === 'number' && Number.isFinite(fromSummary) && fromSummary >= 0) {
    return fromSummary;
  }
  let count = 0;
  for (const row of agentRows) {
    if (row.hostId === hostId && (agentNeedsYou(row.status) || agentRunning(row.status))) {
      count++;
    }
  }
  return count;
}

export function resolveTotalActiveCount(activeTotalCount: number, activeRows: AgentActivityRow[],
  agentRows: AgentActivityRow[]): number {
  if (Number.isFinite(activeTotalCount) && activeTotalCount > 0) {
    return Math.max(activeTotalCount, activeRows.length);
  }
  let count = 0;
  for (const row of agentRows) {
    if (agentNeedsYou(row.status) || agentRunning(row.status)) {
      count++;
    }
  }
  return Math.max(count, activeRows.length);
}

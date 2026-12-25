import { formatCount, formatDuration } from '../ui/models/Batch3aModels';
export const USAGE_ANALYTICS_CAPABILITY = 'usage.analytics.v1';
export interface UsageSummary { agentsStarted: number; agentTimeMs: number; pullRequestsCreated: number }
/** stats.summary currently returns these total* fields on desktop Orca. The shorter
 * aliases are retained for hosts from the pre-analytics prototype. */
export interface UsageSummaryReply {
  totalAgentsSpawned?: number;
  totalAgentTimeMs?: number;
  totalPRsCreated?: number;
  agentsStarted?: number;
  agentTimeMs?: number;
  agentTime?: number;
  pullRequestsCreated?: number;
  prsCreated?: number;
}
export interface UsageSummaryLabels { agentsStarted: string; agentTime: string; pullRequestsCreated: string }
interface EmptyRpcParams {}
interface UsageRpcError { code?: string }
export function parseUsageSummary(value: Object | null | undefined): UsageSummary {
  const row: UsageSummaryReply = value === null || value === undefined ? {} : value as UsageSummaryReply;
  const numberOrZero = (n: number | null | undefined): number => typeof n === 'number' && Number.isFinite(n) ? Math.max(0, n) : 0;
  return {
    agentsStarted: numberOrZero(row.totalAgentsSpawned ?? row.agentsStarted),
    agentTimeMs: numberOrZero(row.totalAgentTimeMs ?? row.agentTimeMs ?? row.agentTime),
    pullRequestsCreated: numberOrZero(row.totalPRsCreated ?? row.pullRequestsCreated ?? row.prsCreated)
  };
}
export function usageSummaryLabels(summary: UsageSummary): UsageSummaryLabels {
  return { agentsStarted: formatCount(summary.agentsStarted), agentTime: formatDuration(summary.agentTimeMs), pullRequestsCreated: formatCount(summary.pullRequestsCreated) };
}
export async function readUsageSummary(call: (method: string, params?: Object) => Promise<Object | undefined>, capabilities?: string[]): Promise<UsageSummary | undefined> {
  if (capabilities && !capabilities.includes(USAGE_ANALYTICS_CAPABILITY)) return undefined;
  const params: EmptyRpcParams = {};
  try { return parseUsageSummary(await call('stats.summary', params)); } catch (error) {
    const code = (error as UsageRpcError | undefined)?.code;
    if (code === 'method_not_found' || code === 'METHOD_NOT_FOUND' || code === 'method_not_supported' ||
      code === 'unknown_method' || code === 'capability_missing' || code === 'unsupported') return undefined;
    throw error as Error;
  }
}

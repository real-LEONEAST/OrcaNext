import { formatCount, formatDuration } from '../ui/models/Batch3aModels';
export const USAGE_ANALYTICS_CAPABILITY = 'usage.analytics.v1';
export interface UsageSummary { agentsStarted: number; agentTimeMs: number; pullRequestsCreated: number }
export interface UsageSummaryReply { agentsStarted?: number; agentTimeMs?: number; agentTime?: number; pullRequestsCreated?: number; prsCreated?: number }
export function parseUsageSummary(value: unknown): UsageSummary {
  const row = (value && typeof value === 'object' ? value : {}) as UsageSummaryReply;
  const numberOrZero = (n: unknown): number => typeof n === 'number' && Number.isFinite(n) ? Math.max(0, n) : 0;
  return { agentsStarted: numberOrZero(row.agentsStarted), agentTimeMs: numberOrZero(row.agentTimeMs ?? row.agentTime), pullRequestsCreated: numberOrZero(row.pullRequestsCreated ?? row.prsCreated) };
}
export function usageSummaryLabels(summary: UsageSummary): { agentsStarted: string; agentTime: string; pullRequestsCreated: string } {
  return { agentsStarted: formatCount(summary.agentsStarted), agentTime: formatDuration(summary.agentTimeMs), pullRequestsCreated: formatCount(summary.pullRequestsCreated) };
}
export async function readUsageSummary(call: (method: string, params?: Object) => Promise<Object | undefined>, capabilities?: string[]): Promise<UsageSummary | undefined> {
  if (capabilities && !capabilities.includes(USAGE_ANALYTICS_CAPABILITY)) return undefined;
  try { return parseUsageSummary(await call('stats.summary', {})); } catch (error) {
    const code = (error as { code?: string } | undefined)?.code;
    if (code === 'method_not_found' || code === 'capability_missing' || code === 'unsupported') return undefined;
    throw error;
  }
}

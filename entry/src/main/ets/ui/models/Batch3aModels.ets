/** Pure helpers for Batch 3a RPC parity. */
export type AgentViewMode = 'chat' | 'tui';
export const AGENT_VIEW_PREFERENCE_KEY = 'agent-default-view';
export interface ClosedItemsSummary { closed: number; added: number }
export interface ClosedItemRow { lastEventId?: string; seenEventId?: string; status?: string }
export interface BotUpdatePatchInput { name?: string; enabled?: boolean; model?: string; computerId?: string }
export interface UnreadValue { unread?: boolean }
export function parseAgentViewPreference(value: Object | null | undefined): AgentViewMode {
  return value === 'tui' ? 'tui' : 'chat';
}
export function formatDuration(milliseconds: number | null | undefined): string {
  const n = typeof milliseconds === 'number' && Number.isFinite(milliseconds) ? Math.max(0, milliseconds) : 0;
  const minutes = Math.floor(n / 60000);
  if (minutes < 60) return `${minutes}分钟`;
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);
  return days > 0 ? `${days}天${hours % 24}小时` : `${hours}小时${minutes % 60}分钟`;
}
export function formatCount(value: number | null | undefined): string {
  return typeof value === 'number' && Number.isFinite(value) ? Math.max(0, Math.floor(value)).toLocaleString('zh-CN') : '0';
}
export function closedItemsSummary(items: ClosedItemRow[], seenEventId?: string): ClosedItemsSummary {
  const closedRows = items.filter(item => item.status === 'closed' || item.status === 'done' || item.status === 'canceled');
  const closed = closedRows.length;
  const seen = itemEventNumber(seenEventId ?? '');
  const added = closedRows.filter(item => itemEventNumber(item.lastEventId ?? '') > seen).length;
  return { closed, added };
}

function itemEventNumber(id: string): number {
  return /^e[0-9]+$/.test(id) ? Number(id.slice(1)) : 0;
}
export interface BotUpdatePayload { botId: string; name?: string; enabled?: boolean; model?: string; computerId?: string }
export function buildBotUpdatePayload(botId: string, patch: BotUpdatePatchInput): BotUpdatePayload {
  const result: BotUpdatePayload = { botId };
  if (typeof patch.name === 'string') result.name = patch.name;
  if (typeof patch.enabled === 'boolean') result.enabled = patch.enabled;
  if (typeof patch.model === 'string') result.model = patch.model;
  if (typeof patch.computerId === 'string') result.computerId = patch.computerId;
  return result;
}
export function filterUnread<T extends UnreadValue>(items: T[], unreadOnly: boolean): T[] {
  return unreadOnly ? items.filter(item => item.unread === true) : items;
}

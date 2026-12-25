/** Pure helpers for Batch 3a RPC parity. */
export type AgentViewMode = 'chat' | 'tui';
export const AGENT_VIEW_PREFERENCE_KEY = 'agent-default-view';
export function parseAgentViewPreference(value: unknown): AgentViewMode {
  return value === 'tui' ? 'tui' : 'chat';
}
export function formatDuration(milliseconds: unknown): string {
  const n = typeof milliseconds === 'number' && Number.isFinite(milliseconds) ? Math.max(0, milliseconds) : 0;
  const minutes = Math.floor(n / 60000);
  if (minutes < 60) return `${minutes}分钟`;
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);
  return days > 0 ? `${days}天${hours % 24}小时` : `${hours}小时${minutes % 60}分钟`;
}
export function formatCount(value: unknown): string {
  return typeof value === 'number' && Number.isFinite(value) ? Math.max(0, Math.floor(value)).toLocaleString('zh-CN') : '0';
}
export function closedItemsSummary(items: Array<{ lastEventId?: string; seenEventId?: string; status?: string }>, seenEventId?: string): { closed: number; added: number } {
  const closed = items.filter(item => item.status === 'closed' || item.status === 'done').length;
  const seen = seenEventId ?? '';
  const added = items.filter(item => (item.status === 'closed' || item.status === 'done') && !!item.lastEventId && item.lastEventId !== seen).length;
  return { closed, added };
}
export interface BotUpdatePayload { botId: string; name?: string; enabled?: boolean; model?: string; computerId?: string }
export function buildBotUpdatePayload(botId: string, patch: Partial<Omit<BotUpdatePayload, 'botId'>>): BotUpdatePayload {
  const result: BotUpdatePayload = { botId };
  if (typeof patch.name === 'string') result.name = patch.name;
  if (typeof patch.enabled === 'boolean') result.enabled = patch.enabled;
  if (typeof patch.model === 'string') result.model = patch.model;
  if (typeof patch.computerId === 'string') result.computerId = patch.computerId;
  return result;
}
export function filterUnread<T extends { unread?: boolean }>(items: T[], unreadOnly: boolean): T[] {
  return unreadOnly ? items.filter(item => item.unread === true) : items;
}

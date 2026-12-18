import type { RestartOffer, RestartOffers } from '../../rpc/AgentSessionExtras';

export interface WorkspaceRestartOffers {
  sessions: RestartOffer[];
  failed: number;
}

function workspaceRows(rows: RestartOffer[], workspaceId: string): RestartOffer[] {
  const matched = new Map<string, RestartOffer>();
  rows.forEach(row => {
    if (typeof row?.sessionId === 'string' && row.sessionId && row.workspaceId === workspaceId &&
      row.surface !== 'terminal') {
      matched.set(row.sessionId, row);
    }
  });
  return Array.from(matched.values());
}

export function workspaceRestartOffers(reply: RestartOffers | undefined, workspaceId: string):
  WorkspaceRestartOffers | undefined {
  if (!reply || !Array.isArray(reply.sessions) || (reply.failed !== undefined && !Array.isArray(reply.failed))) {
    return undefined;
  }
  return { sessions: workspaceRows(reply.sessions, workspaceId), failed: workspaceRows(reply.failed ?? [], workspaceId).length };
}

export function offeredRestartIds(offers: RestartOffer[], selected: string[]): string[] {
  const available = new Set(offers.map(offer => offer.sessionId));
  return selected.length > 0 && selected.every(id => available.has(id)) ? Array.from(new Set(selected)) : [];
}

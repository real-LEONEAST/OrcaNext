import type { AgentActivityRow } from '../../rpc/AgentActivity';

// The authoritative host list owns archived and hidden-project state; older hosts simply omit hiddenAt.
export function workspaceVisible(status: string, archived?: boolean, unread?: boolean, hiddenAt?: number): boolean {
  if (typeof hiddenAt === 'number') {
    return false;
  }
  return status === 'archived' ? archived === true : !archived && (status !== 'unread' || unread === true);
}

export interface WorkspaceConversationRow {
  agent: AgentActivityRow;
  depth: number;
}

export function workspaceConversationRows(agents: AgentActivityRow[]): WorkspaceConversationRow[] {
  const shown = new Set<string>();
  const ids = new Set(agents.map(agent => agent.paneKey));
  const children = new Map<string, AgentActivityRow[]>();
  const roots: AgentActivityRow[] = [];
  for (const agent of agents) {
    const parent = agent.parentPaneKey;
    if (parent && parent !== agent.paneKey && ids.has(parent)) {
      const siblings = children.get(parent) ?? [];
      siblings.push(agent);
      children.set(parent, siblings);
    } else {
      roots.push(agent);
    }
  }
  const rows: WorkspaceConversationRow[] = [];
  const add = (start: AgentActivityRow): void => {
    const pending: WorkspaceConversationRow[] = [{ agent: start, depth: 0 }];
    while (pending.length) {
      const row = pending.pop()!;
      if (shown.has(row.agent.paneKey)) {
        continue;
      }
      shown.add(row.agent.paneKey);
      rows.push(row);
      const next = children.get(row.agent.paneKey) ?? [];
      for (let index = next.length - 1; index >= 0; index--) {
        pending.push({ agent: next[index], depth: Math.min(row.depth + 1, 4) });
      }
    }
  };
  roots.forEach(add);
  agents.forEach(add);
  return rows;
}

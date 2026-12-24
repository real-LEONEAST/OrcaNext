import { AgentActivityRow } from '../../rpc/AgentActivity';

export interface AgentSessionGroups {
  working: AgentActivityRow[];
  done: AgentActivityRow[];
}

export function agentClearedKey(row: AgentActivityRow): string {
  return row.hostId + ':' + row.key + ':' + (row.time || 0).toString();
}

export function partitionAgentSessions(rows: AgentActivityRow[], clearedKeys: string[]): AgentSessionGroups {
  const cleared = new Set<string>(clearedKeys);
  const working: AgentActivityRow[] = [];
  const done: AgentActivityRow[] = [];
  for (const row of rows) {
    if (row.status === 'done') {
      if (!cleared.has(agentClearedKey(row))) {
        done.push(row);
      }
    } else {
      working.push(row);
    }
  }
  return { working, done };
}

export function drawerWorkspaceRows(rows: AgentActivityRow[], currentHostId: string,
  currentWorktreeId: string, limit: number = 6): AgentActivityRow[] {
  const seen = new Set<string>();
  const result: AgentActivityRow[] = [];
  for (const row of rows) {
    if (!row.worktreeId || (row.hostId === currentHostId && row.worktreeId === currentWorktreeId)) {
      continue;
    }
    const key = row.hostId + ':' + row.worktreeId;
    if (seen.has(key)) {
      continue;
    }
    seen.add(key);
    result.push(row);
    if (result.length >= limit) {
      break;
    }
  }
  return result;
}

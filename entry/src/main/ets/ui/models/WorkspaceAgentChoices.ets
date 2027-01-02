import { AgentChoice, agentTitle } from '../../rpc/AgentControl';
import { BotAgentChoicesResult } from '../../rpc/BotRpc';
import { RpcError } from '../../rpc/RpcConnection';
import type { RuntimeRpc } from '../../rpc/RuntimeRpc';

const PROBE_CONCURRENCY = 4;
const UNSUPPORTED_CODES: string[] = ['method_not_found', 'unknown_method', 'method_not_supported'];

function isUnsupportedRpc(error: Object): boolean {
  return error instanceof RpcError && UNSUPPORTED_CODES.includes(error.code);
}

export interface WorkspaceAgentCandidates {
  ids: string[];
  authoritativeChat: boolean;
}

/**
 * Filter registered host agents down to the ones actually imported/available for new chat sessions.
 * Prefers `bots.agentChoices.newChatAgents` when the host provides it (matching official Orca mobile),
 * otherwise removes explicitly unavailable agents before probing `agentSession.createSupport`.
 */
export function filterWorkspaceAgentCandidates(
  catalogIds: string[],
  botChoices?: BotAgentChoicesResult
): WorkspaceAgentCandidates {
  const catalogSet = new Set<string>();
  const normalizedCatalog: string[] = [];
  for (const raw of catalogIds) {
    const id = typeof raw === 'string' ? raw.trim() : '';
    if (id && !catalogSet.has(id)) {
      catalogSet.add(id);
      normalizedCatalog.push(id);
    }
  }
  if (botChoices && !botChoices.failed && Array.isArray(botChoices.newChatAgents)) {
    const seen = new Set<string>();
    const ids: string[] = [];
    for (const raw of botChoices.newChatAgents) {
      const id = typeof raw === 'string' ? raw.trim() : '';
      if (!id || seen.has(id)) {
        continue;
      }
      seen.add(id);
      const reason = botChoices.newChatUnavailable?.[id];
      if (typeof reason === 'string' && reason.length > 0) {
        continue;
      }
      ids.push(id);
    }
    return { ids, authoritativeChat: true };
  }
  if (botChoices && !botChoices.failed && Array.isArray(botChoices.agents)) {
    const filtered = normalizedCatalog.filter((id: string): boolean => {
      if (!botChoices.unavailable.includes(id)) {
        return true;
      }
      return botChoices.unavailableReasons?.[id] === 'check-failed';
    });
    return { ids: filtered, authoritativeChat: false };
  }
  return { ids: normalizedCatalog, authoritativeChat: false };
}

export function sortAgentChoices(ids: string[]): AgentChoice[] {
  const sorted = ids.slice().sort((a: string, b: string): number => {
    const left = agentTitle(a).toLowerCase();
    const right = agentTitle(b).toLowerCase();
    return left < right ? -1 : left > right ? 1 : 0;
  });
  return sorted.map((agent: string): AgentChoice => ({ agent }));
}

export async function loadWorkspaceAgentChoices(
  rpc: RuntimeRpc,
  worktreeId: string,
  isCurrent: () => boolean = () => true
): Promise<AgentChoice[]> {
  const catalogPromise = rpc.agentCatalog();
  const botPromise = rpc.readBotAgentChoices();
  let catalogIds: string[];
  try {
    const catalog = await catalogPromise;
    if (!Array.isArray(catalog?.agents)) {
      throw new RpcError('protocol', 'Invalid agent catalog');
    }
    catalogIds = catalog.agents
      .filter((choice: AgentChoice): boolean => typeof choice.agent === 'string' && choice.agent.length > 0)
      .map((choice: AgentChoice): string => choice.agent);
  } catch (error) {
    if (isUnsupportedRpc(error as Object)) {
      catalogIds = ['codex', 'claude'];
    } else {
      throw error as Error;
    }
  }
  const botChoices = await botPromise;
  if (!isCurrent()) {
    return [];
  }
  const catalogSet = new Set<string>(catalogIds);
  const candidates = filterWorkspaceAgentCandidates(catalogIds, botChoices);
  if (!candidates.ids.length) {
    return [];
  }
  const worktree = worktreeId.startsWith('id:') ? worktreeId : 'id:' + worktreeId;
  const accepted: string[] = [];
  let cursor = 0;
  let supportUnsupported = false;
  const worker = async (): Promise<void> => {
    while (cursor < candidates.ids.length && !supportUnsupported && isCurrent()) {
      const id = candidates.ids[cursor++];
      try {
        const support = await rpc.readAgentCreateSupport(worktree, id);
        if (!isCurrent()) {
          return;
        }
        if (support?.supported === true) {
          accepted.push(id);
        }
      } catch (error) {
        if (!isCurrent()) {
          return;
        }
        if (isUnsupportedRpc(error as Object)) {
          supportUnsupported = true;
          return;
        }
        if (candidates.authoritativeChat && catalogSet.has(id)) {
          accepted.push(id);
        }
      }
    }
  };
  const workers: Promise<void>[] = [];
  const count = Math.min(PROBE_CONCURRENCY, candidates.ids.length);
  for (let i = 0; i < count; i++) {
    workers.push(worker());
  }
  await Promise.all(workers);
  if (!isCurrent()) {
    return [];
  }
  if (supportUnsupported) {
    return sortAgentChoices(candidates.authoritativeChat ?
      candidates.ids.filter((id: string): boolean => catalogSet.has(id)) : candidates.ids);
  }
  return sortAgentChoices(accepted);
}

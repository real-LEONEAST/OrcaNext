import assert from 'node:assert/strict';
import test from 'node:test';
import { agentTitle } from '../entry/src/main/ets/rpc/AgentControl.ets';
import { decodeBotAgentChoices } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import {
  filterWorkspaceAgentCandidates,
  loadWorkspaceAgentChoices,
  sortAgentChoices
} from '../entry/src/main/ets/ui/models/WorkspaceAgentChoices.ets';

test('agentTitle renders DeepSeek Harness for dsh', () => {
  assert.equal(agentTitle('dsh'), 'DeepSeek Harness');
  assert.equal(agentTitle('antigravity'), 'Antigravity');
  assert.equal(agentTitle('codex'), 'Codex');
});

test('filterWorkspaceAgentCandidates prefers authoritative newChatAgents and excludes unavailable ones', () => {
  const catalog = ['pi', 'muse', 'zcode', 'codex', 'claude', 'grok', 'opencode', 'opencode2', 'omp', 'antigravity', 'copilot', 'kimi', 'cursor'];
  const botChoices = decodeBotAgentChoices({
    agents: ['antigravity', 'claude', 'codex', 'dsh', 'pi'],
    unavailable: { pi: 'not-installed' },
    newChatAgents: [
      { agent: 'codex' },
      { agent: 'antigravity' },
      { agent: 'claude' },
      { agent: 'dsh' },
      { agent: 'pi', unavailable: 'not-installed' }
    ]
  }, false);
  const result = filterWorkspaceAgentCandidates(catalog, botChoices);
  assert.equal(result.authoritativeChat, true);
  assert.deepEqual(sortAgentChoices(result.ids).map(row => row.agent), ['antigravity', 'claude', 'codex', 'dsh']);
});

test('filterWorkspaceAgentCandidates honors empty authoritative newChatAgents', () => {
  const botChoices = decodeBotAgentChoices({ agents: ['codex', 'claude'], newChatAgents: [] }, false);
  const result = filterWorkspaceAgentCandidates(['codex', 'claude'], botChoices);
  assert.equal(result.authoritativeChat, true);
  assert.deepEqual(result.ids, []);
});

test('filterWorkspaceAgentCandidates excludes explicitly unavailable agents on older hosts', () => {
  const botChoices = decodeBotAgentChoices({
    agents: ['codex', 'claude', 'pi', 'grok'],
    unavailable: { pi: 'not-installed', grok: 'check-failed' }
  }, false);
  const result = filterWorkspaceAgentCandidates(['codex', 'claude', 'pi', 'grok', 'zcode'], botChoices);
  assert.equal(result.authoritativeChat, false);
  assert.deepEqual(result.ids, ['codex', 'claude', 'grok', 'zcode']);
});

test('loadWorkspaceAgentChoices probes only authoritative imported agents and sorts by title', async () => {
  const probed = [];
  const rpc = {
    agentCatalog: async () => ({
      agents: ['pi', 'muse', 'zcode', 'codex', 'claude', 'grok', 'antigravity'].map(agent => ({ agent }))
    }),
    readBotAgentChoices: async () => decodeBotAgentChoices({
      agents: ['antigravity', 'claude', 'codex', 'dsh'],
      newChatAgents: [
        { agent: 'codex' },
        { agent: 'dsh' },
        { agent: 'claude' },
        { agent: 'antigravity' },
        { agent: 'pi', unavailable: 'not-installed' },
        { agent: 'zcode', unavailable: 'not-installed' }
      ]
    }, false),
    readAgentCreateSupport: async (worktree, agent) => {
      assert.equal(worktree, 'id:w1');
      probed.push(agent);
      return { supported: agent !== 'zcode', reason: agent === 'zcode' ? 'chat-program' : undefined };
    }
  };
  const choices = await loadWorkspaceAgentChoices(rpc, 'w1');
  assert.deepEqual(choices.map(row => row.agent), ['antigravity', 'claude', 'codex', 'dsh']);
  assert.equal(probed.includes('pi'), false);
  assert.equal(probed.includes('muse'), false);
  assert.equal(probed.includes('grok'), false);
});

test('loadWorkspaceAgentChoices falls back to createSupport filtering when bots.agentChoices fails', async () => {
  const rpc = {
    agentCatalog: async () => ({ agents: [{ agent: 'pi' }, { agent: 'codex' }, { agent: 'claude' }] }),
    readBotAgentChoices: async () => ({ agents: [], unavailable: [], failed: true }),
    readAgentCreateSupport: async (_worktree, agent) => ({
      supported: agent === 'codex' || agent === 'claude',
      reason: agent === 'pi' ? 'chat-program' : undefined
    })
  };
  const choices = await loadWorkspaceAgentChoices(rpc, 'w2');
  assert.deepEqual(choices.map(row => row.agent), ['claude', 'codex']);
});

test('loadWorkspaceAgentChoices handles unsupported agentCatalog and createSupport gracefully', async () => {
  const rpc = {
    agentCatalog: async () => { throw new RpcError('method_not_found', 'missing'); },
    readBotAgentChoices: async () => ({ agents: [], unavailable: [], failed: true }),
    readAgentCreateSupport: async () => { throw new RpcError('method_not_supported', 'missing'); }
  };
  const choices = await loadWorkspaceAgentChoices(rpc, 'w3');
  assert.deepEqual(choices.map(row => row.agent), ['claude', 'codex']);
});

test('loadWorkspaceAgentChoices keeps authoritative catalog entries on transient createSupport errors', async () => {
  const rpc = {
    agentCatalog: async () => ({ agents: [{ agent: 'codex' }, { agent: 'claude' }] }),
    readBotAgentChoices: async () => decodeBotAgentChoices({
      agents: ['codex', 'claude', 'dsh'],
      newChatAgents: [{ agent: 'codex' }, { agent: 'dsh' }]
    }, false),
    readAgentCreateSupport: async () => { throw new RpcError('timeout', 'slow'); }
  };
  const choices = await loadWorkspaceAgentChoices(rpc, 'w4');
  assert.deepEqual(choices.map(row => row.agent), ['codex']);
});

test('loadWorkspaceAgentChoices stops when caller is no longer current', async () => {
  let current = true;
  const probed = [];
  const rpc = {
    agentCatalog: async () => ({ agents: [{ agent: 'codex' }, { agent: 'claude' }] }),
    readBotAgentChoices: async () => ({ agents: [], unavailable: [], failed: true }),
    readAgentCreateSupport: async (_w, agent) => {
      probed.push(agent);
      current = false;
      return { supported: true };
    }
  };
  const choices = await loadWorkspaceAgentChoices(rpc, 'w5', () => current);
  assert.deepEqual(choices, []);
});

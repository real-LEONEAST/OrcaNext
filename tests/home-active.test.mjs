import assert from 'node:assert/strict';
import { setImmediate as flush } from 'node:timers/promises';
import test from 'node:test';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { readOrOpenBotHome } from '../entry/src/main/ets/app/BotConversations.ets';
import { HomeBots, previewBots } from '../entry/src/main/ets/app/HomeBots.ets';
import {
  activeConversationRows, agentActivityRows, agentRunning, currentAgentRows
} from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

function host(hostId, name, connectionEpoch = 1, state = ConnectionState.Connected) {
  return { profile: { hostId, name }, connectionEpoch, state };
}

function workspace(worktreeId, agents, fields = {}) {
  return { worktreeId, repoId: 'repo', displayName: 'Project', path: '/project', agents, ...fields };
}

function worktreeRows(hostId, worktrees) {
  return agentActivityRows(hostId, hostId, { worktrees });
}

test('home Bot catalog isolates equal names and ids by computer, even if another read fails', async () => {
  const shared = { id: 'shared', name: 'Same Bot', folderWorkspaceId: 'home' };
  const a = host('one', 'Desktop One');
  const b = host('two', 'Desktop Two');
  const c = host('three', 'Desktop Three');
  const d = host('four', 'Desktop Four');
  const requests = [];
  let pendingA;
  const replies = new Map([
    ['one', () => ({ bots: [shared, { id: 'extra', name: 'Extra' }] })],
    ['two', () => ({ botsEnabled: true, bots: [shared, { id: 'help', name: 'Help' }], needsYou: { help: 2 } })],
    ['three', () => { throw new RpcError('method_not_found', 'Older desktop'); }],
    ['four', () => ({ botsEnabled: false, bots: [{ id: 'disabled', name: 'Disabled' }] })]
  ]);
  const selectedDesktop = 'one';
  const client = {
    activeHostId: selectedDesktop,
    rpcFor(hostId) {
      return new RuntimeRpc({
        async call(method, params) {
          requests.push([hostId, method, params]);
          if (method === 'bots.list') return replies.get(hostId)();
          if (method === 'status.get') return { capabilities: [BOTS_MOBILE] };
          if (method === 'bots.chat.open') return { sessionId: hostId + ':' + params.botId };
          assert.fail('unexpected ' + method);
        }
      }, {});
    }
  };
  let rows;
  const catalog = new HomeBots(client, next => rows = next);
  catalog.sync([a, b, c, d]);
  await flush();
  catalog.sync([a, b, c, d]);
  assert.deepEqual(requests, [a, b, c, d].map(({ profile }) => [profile.hostId, 'bots.list', undefined]));
  assert.deepEqual(rows.filter(row => row.bot.id === 'shared').map(row => [row.key, row.hostName]), [
    ['["one","shared"]', 'Desktop One'], ['["two","shared"]', 'Desktop Two']
  ]);
  assert.equal(rows.length, 4);

  const now = Date.now();
  const agents = [
    ...worktreeRows('one', [workspace('folder:home', [{ paneKey: 'pane', state: 'working', updatedAt: now + 10 }])]),
    ...worktreeRows('two', [workspace('folder:home', [{ paneKey: 'pane', state: 'waiting', updatedAt: now }])])
  ];
  assert.deepEqual(previewBots(rows, agents).map(row => [row.hostId, row.bot.id]), [
    ['two', 'shared'], ['two', 'help'], ['one', 'shared']
  ]);
  const tapped = previewBots(rows, agents)[0];
  assert.equal((await readOrOpenBotHome(client.rpcFor(tapped.hostId), tapped.bot, () => true)).liveSessionId,
    'two:shared');
  assert.deepEqual(requests.at(-1), ['two', 'bots.chat.open', { botId: 'shared' }]);
  assert.equal(client.activeHostId, selectedDesktop);

  replies.set('one', () => new Promise(resolve => pendingA = resolve));
  catalog.sync([a, b, c, d], true);
  catalog.sync([b, c, d]);
  pendingA({ bots: [shared] });
  await flush();
  assert.deepEqual(rows.map(row => row.hostId), ['two', 'two']);
  catalog.stop();
});

test('opening a legacy Bot reads only its existing home and falls back when no home is available', async () => {
  const bot = { id: 'legacy', name: 'Legacy', agent: 'codex', folderWorkspaceId: 'bot-folder' };
  const calls = [];
  const existing = { id: 'home-chat', title: 'Existing', home: true, liveSessionId: 'live-chat' };
  let chats = [{ id: 'other', title: 'Other', home: false }, { id: 'old', home: true, closed: true }, existing];
  let claimsMobile = false;
  const rpc = new RuntimeRpc({
    async call(method, params) {
      calls.push([method, params]);
      if (method === 'status.get') return claimsMobile ? { capabilities: [BOTS_MOBILE] } : {};
      if (method === 'bots.chats') return { chats };
      if (method === 'bots.chat.open') throw new RpcError('method_not_found', 'Older desktop');
      assert.fail('unexpected ' + method);
    }
  }, {});
  assert.deepEqual(await readOrOpenBotHome(rpc, bot, () => true), existing);
  assert.deepEqual(calls.map(call => call[0]), ['status.get', 'bots.chats']);
  assert.deepEqual(calls.at(-1)[1], { botId: 'legacy' });

  claimsMobile = true;
  chats = [chats[0]];
  assert.equal(await readOrOpenBotHome(rpc, bot, () => true), undefined);
  assert.deepEqual(calls.slice(-3).map(call => call[0]), ['status.get', 'bots.chat.open', 'bots.chats']);
  assert.equal(await readOrOpenBotHome(rpc, bot, () => false), undefined);
  assert.equal(calls.at(-1)[0], 'status.get');
});

test('home activity uses host verdicts, ranks pending actions first and limits the preview to three', () => {
  const now = Date.now();
  const agents = [
    ...worktreeRows('alpha', [
      workspace('shared', [
        { paneKey: 'same', state: 'working', updatedAt: now - 1 },
        { paneKey: 'answer', state: 'waiting', updatedAt: now - 300 },
        { paneKey: 'idle', state: 'idle', updatedAt: now },
        { paneKey: 'stopped', state: 'working', interrupted: true, updatedAt: now },
        { paneKey: 'hidden', state: 'working', activity: { listed: false }, updatedAt: now },
        { paneKey: 'done', state: 'working', activity: { listed: true, status: 'done', unread: true, sortAt: now } }
      ]),
      workspace('recent-worktree', []),
      workspace('archived', [{ paneKey: 'hidden', state: 'working', updatedAt: now }], { isArchived: true })
    ]),
    ...worktreeRows('beta', [
      workspace('shared', [
        { paneKey: 'same', state: 'working', workingMode: 'monitoring', updatedAt: now - 20 },
        { paneKey: 'approval', state: 'blocked', updatedAt: now - 100 },
        { paneKey: 'permission', state: 'permission', updatedAt: now - 200 }
      ]),
      workspace('remote', [{ paneKey: 'remote', state: 'working', updatedAt: now }], { hostId: 'other-computer' })
    ])
  ];

  assert.deepEqual(activeConversationRows(agents).map(row => [row.hostId, row.worktreeId, row.paneKey, row.status]), [
    ['beta', 'shared', 'approval', 'blocked'],
    ['beta', 'shared', 'permission', 'permission'],
    ['alpha', 'shared', 'answer', 'waiting']
  ]);
  const remaining = activeConversationRows(agents.filter(row => row.paneKey !== 'approval' && row.paneKey !== 'permission'));
  assert.deepEqual(remaining.map(row => [row.hostId, row.paneKey, row.status]), [
    ['alpha', 'answer', 'waiting'], ['alpha', 'same', 'working'], ['beta', 'same', 'monitoring']
  ]);
  assert.equal(new Set(remaining.map(row => row.key)).size, 3);
  assert.equal(agents.find(row => row.paneKey === 'done').unread, true);
  assert.deepEqual(remaining.map(row => agentRunning(row.status)), [false, true, true]);
});

test('legacy activity expires or becomes unconfirmed while fresh desktop verdicts keep monitoring', () => {
  const now = Date.now();
  const rows = worktreeRows('legacy', [workspace('worktree', [
    { paneKey: 'aged', state: 'working', updatedAt: now - 31 * 60_000 },
    { paneKey: 'restored', state: 'working', restoredUnconfirmed: true, updatedAt: now },
    { paneKey: 'modern', state: 'working', updatedAt: now - 31 * 60_000,
      activity: { listed: true, status: 'monitoring', sortAt: now } },
    { paneKey: 'old', state: 'working' }
  ])]);
  const current = currentAgentRows(rows, now, false);
  assert.deepEqual(activeConversationRows(current).map(row => row.paneKey), ['modern', 'old']);
  assert.deepEqual(current.filter(row => row.status === 'unverifiable').map(row => row.paneKey), ['restored', 'aged']);
  assert.deepEqual(activeConversationRows(currentAgentRows(rows, now, true)), []);
});

test('a disconnect drops the running preview and a late worktree snapshot cannot bring it back', async t => {
  const online = host('online', 'Desktop');
  let hosts = [online];
  let observe;
  let snapshot;
  let pendingReply;
  const reply = { snapshotId: 'current', worktrees: [workspace('worktree', [{ paneKey: 'chat', state: 'working' }])] };
  const rpc = {
    readAgentActivity(snapshotId) {
      if (snapshotId === null) return Promise.resolve(reply);
      return new Promise(resolve => pendingReply = resolve);
    },
    subscribeNotifications() {
      throw new RpcError('method_not_found', 'Older desktop');
    }
  };
  const feed = new AgentFeed({
    listHostSnapshots: () => hosts,
    rpcFor: () => rpc,
    observeHosts(listener) {
      observe = listener;
      observe();
      return () => {};
    }
  }, value => snapshot = value);
  feed.start();
  t.after(() => feed.stop());
  await flush();
  assert.equal(snapshot.activeRows[0].status, 'working');

  feed.refresh();
  hosts = [host('online', 'Desktop', 1, ConnectionState.Idle)];
  observe();
  assert.deepEqual(snapshot.activeRows, []);
  pendingReply(reply);
  await flush();
  assert.deepEqual(snapshot.activeRows, []);
});

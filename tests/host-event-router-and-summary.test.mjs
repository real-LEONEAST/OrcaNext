import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import {
  EVENT_COALESCE_MS,
  HOME_BOT_AUTO_REFRESH_MS,
  HostEventRouter,
  nextFallbackDelay
} from '../entry/src/main/ets/app/HostEventRouter.ets';
import { SharedCatalog } from '../entry/src/main/ets/app/SharedCatalog.ets';
import { AgentFeed, buildTaskStatusSummary } from '../entry/src/main/ets/app/AgentFeed.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

test('HostEventRouter coalesces burst events, gates hidden pages, enforces 3s home auto-refresh throttle and single follow-up', t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 10_000 });
  const catalog = new SharedCatalog(() => Date.now());
  catalog.seed('bots', 'id', 'h1', 1, 'default', { bots: [] });
  catalog.seed('botConversations', 'id', 'h1', 1, 'tree:b1', { chats: [] });
  catalog.seed('botConversations', 'id', 'h1', 1, 'tree:b2', { chats: [] });

  const emitted = [];
  const router = new HostEventRouter(change => emitted.push(change), catalog, EVENT_COALESCE_MS,
    HOME_BOT_AUTO_REFRESH_MS, () => Date.now());
  t.after(() => router.stop());

  // Burst of 5 rapid events collapses into 1 merged dispatch
  for (let i = 1; i <= 5; i++) {
    router.onChange({
      hostId: 'h1', epoch: 1, version: i,
      itemBotIds: i === 2 ? ['b1'] : [],
      chatBotIds: i % 2 === 0 ? ['b1'] : ['b2'],
      agentListChanged: i === 5,
      catalog: false
    });
  }
  assert.equal(emitted.length, 0);
  t.mock.timers.tick(EVENT_COALESCE_MS);
  assert.equal(emitted.length, 1);
  assert.deepEqual(emitted[0].chatBotIds.slice().sort(), ['b1', 'b2']);
  assert.deepEqual(emitted[0].itemBotIds, ['b1']);
  assert.equal(emitted[0].agentListChanged, true);
  assert.equal(emitted[0].catalog, false, 'status/chat events must not force full Bot catalog reload');
  // Bot catalog stays fresh while affected botConversations are marked stale
  assert.ok(catalog.peek('bots', 'id', 'h1', 1, 'default', undefined, false));
  assert.equal(catalog.peek('botConversations', 'id', 'h1', 1, 'tree:b1', undefined, false), undefined);

  // Hidden page marks stale ONLY and emits zero RPCs until visible again
  router.setVisible(false);
  router.onChange({ hostId: 'h1', epoch: 1, version: 6, itemBotIds: ['b2'], chatBotIds: ['b2'], agentListChanged: false, catalog: true });
  t.mock.timers.tick(1000);
  assert.equal(emitted.length, 1);
  assert.equal(catalog.peek('bots', 'id', 'h1', 1, 'default', undefined, false), undefined);
  router.setVisible(true);
  assert.equal(emitted.length, 2);
  assert.equal(emitted[1].catalog, true);

  // In-flight refresh coalesces multiple arriving changes into AT MOST ONE follow-up
  router.beginRefresh('h1', 1);
  router.onChange({ hostId: 'h1', epoch: 1, version: 7, itemBotIds: ['b1'], chatBotIds: ['b1'], agentListChanged: false, catalog: false });
  router.onChange({ hostId: 'h1', epoch: 1, version: 8, itemBotIds: ['b2'], chatBotIds: ['b2'], agentListChanged: false, catalog: false });
  t.mock.timers.tick(500);
  assert.equal(emitted.length, 2);
  router.endRefresh('h1', 1);
  assert.equal(emitted.length, 3);
  assert.deepEqual(emitted[2].chatBotIds.slice().sort(), ['b1', 'b2']);

  // 3s home auto-refresh throttle vs manual bypass
  assert.equal(router.canAutoRefreshHomeBots('h1', false), true);
  assert.equal(router.canAutoRefreshHomeBots('h1', false), false);
  assert.equal(router.canAutoRefreshHomeBots('h1', true), true, 'manual refresh bypasses 3s throttle');
  t.mock.timers.tick(HOME_BOT_AUTO_REFRESH_MS);
  assert.equal(router.canAutoRefreshHomeBots('h1', false), true);

  // Stream gap marks whole host stale & dispatches authoritative reconciliation
  router.onStreamGap('h1', 1, 9);
  t.mock.timers.tick(EVENT_COALESCE_MS);
  assert.equal(emitted.at(-1).streamGap, true);
  assert.equal(emitted.at(-1).catalog, true);

  // Exponential fallback backoff prevents tight retry loops
  assert.equal(nextFallbackDelay(1), 15000);
  assert.equal(nextFallbackDelay(2), 30000);
  assert.equal(nextFallbackDelay(3), 60000);
  assert.equal(nextFallbackDelay(4), 60000);
});

test('AgentFeed unified TaskStatusSummary computes untruncated per-host active counts, separates working/monitoring/unread, and marks offline unconfirmed', async () => {
  const hostA = { profile: { hostId: 'h-a', name: 'Host A', publicKeyB64: 'pk-a' }, state: ConnectionState.Connected, connectionEpoch: 1 };
  const hostB = { profile: { hostId: 'h-b', name: 'Host B', publicKeyB64: 'pk-b' }, state: ConnectionState.Connected, connectionEpoch: 1 };
  const makeAgent = (id, status, unread, time) => ({
    paneKey: 'pane-' + id, state: status, agentType: 'codex',
    activity: { listed: true, status, unread, title: 'Task ' + id, sortAt: time }
  });
  const rpcA = {
    readAgentActivity: async () => ({
      snapshotId: 'sa',
      worktrees: [
        { worktreeId: 'wa1', repoId: 'r1', displayName: 'Alpha', path: '/a/1', agents: [makeAgent('a1', 'waiting', true, 1000)] },
        { worktreeId: 'wa2', repoId: 'r1', displayName: 'Beta', path: '/a/2', agents: [makeAgent('a2', 'working', false, 950)] },
        { worktreeId: 'wa3', repoId: 'r1', displayName: 'Gamma', path: '/a/3', agents: [makeAgent('a3', 'working', false, 900)] },
        { worktreeId: 'wa4', repoId: 'r1', displayName: 'Delta', path: '/a/4', agents: [makeAgent('a4', 'monitoring', false, 850)] }
      ]
    }),
    subscribeNotifications: () => ({ unsubscribe: async () => {} }),
    missedNotifications: async () => ({ notifications: [] })
  };
  const rpcB = {
    readAgentActivity: async () => ({
      snapshotId: 'sb',
      worktrees: [
        { worktreeId: 'wb1', repoId: 'r2', displayName: 'Epsilon', path: '/b/1', agents: [makeAgent('b1', 'working', true, 800)] },
        { worktreeId: 'wb2', repoId: 'r2', displayName: 'Zeta', path: '/b/2', agents: [makeAgent('b2', 'working', false, 750), makeAgent('b3', 'done', true, 700)] }
      ]
    }),
    subscribeNotifications: () => ({ unsubscribe: async () => {} }),
    missedNotifications: async () => ({ notifications: [] })
  };
  const service = {
    listHostSnapshots: () => [hostA, hostB],
    observeHosts: fn => { fn(); return () => {}; },
    rpcFor: id => (id === 'h-a' ? rpcA : rpcB),
    notificationCursor: () => undefined,
    saveNotificationCursor: async () => {}
  };
  let latest;
  const feed = new AgentFeed(service, snap => { latest = snap; });
  feed.start(true);
  await flush();
  await flush();
  feed.stop();

  assert.equal(latest.activeRows.length, 3, 'home preview remains capped at 3 rows');
  assert.equal(latest.summary.onlineHostCount, 2);
  assert.equal(latest.summary.activeByHost['h-a'], 4, 'Host A full active count is NOT truncated');
  assert.equal(latest.summary.activeByHost['h-b'], 2, 'Host B full active count is NOT zeroed out by 3-row cap');
  assert.equal(latest.summary.workingCount, 4);
  assert.equal(latest.summary.monitoringCount, 1);
  assert.equal(latest.summary.runningCount, 5);
  assert.equal(latest.summary.needsYouCount, 1);
  assert.equal(latest.summary.unreadCount, 3);
  assert.equal(latest.summary.confirmedByCurrentConnection, true);
  assert.ok(latest.summary.lastSyncedAt > 0);

  // Offline preview never pretends to be confirmed live state
  const offlineSummary = buildTaskStatusSummary([
    { key: 'k', hostId: 'h-off', hostName: 'Offline', worktreeId: 'w1', paneKey: 'p1', previewPairing: 'pair-1',
      tree: { id: 'w1', repoId: 'r', displayName: 'Cached', path: '' }, title: 'Cached', status: 'unverifiable', unread: false, time: 100 }
  ], []);
  assert.equal(offlineSummary.onlineHostCount, 0);
  assert.equal(offlineSummary.confirmedByCurrentConnection, false);
  assert.equal(offlineSummary.confirmedProjects.length, 0);
});

test('HomeBots bounds live summary concurrency to 2 and preserves partial multi-host success', async () => {
  let inFlight = 0;
  let peakInFlight = 0;
  const bots = Array.from({ length: 6 }, (_, i) => ({ id: 'b' + i, name: 'Bot ' + i, folderWorkspaceId: 'f' + i }));
  const rpcA = {
    listBots: async () => ({ botsEnabled: true, bots, needsYou: {} }),
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async id => {
      inFlight++;
      peakInFlight = Math.max(peakInFlight, inFlight);
      await new Promise(resolve => setTimeout(resolve, 10));
      inFlight--;
      return { chats: [{ chatId: 'c-' + id, origin: 'home', closed: false, live: 'idle' }] };
    }
  };
  const rpcB = {
    listBots: async () => { throw new Error('host B unreachable'); },
    status: async () => { throw new Error('host B unreachable'); }
  };
  let latestRows = [];
  const catalog = new HomeBots(
    { rpcFor: id => (id === 'h-a' ? rpcA : rpcB), getHostSnapshot: () => undefined },
    rows => { latestRows = rows; }
  );
  const hosts = [
    { profile: { hostId: 'h-a', name: 'A' }, state: ConnectionState.Connected, connectionEpoch: 1 },
    { profile: { hostId: 'h-b', name: 'B' }, state: ConnectionState.Connected, connectionEpoch: 1 }
  ];
  catalog.sync(hosts, false, true);
  await new Promise(resolve => setTimeout(resolve, 80));
  catalog.stop();
  assert.ok(peakInFlight <= 2, `peak concurrency ${peakInFlight} should be bounded to <= 2`);
  assert.equal(latestRows.length, 6, 'healthy host A rows survive host B failure');
});

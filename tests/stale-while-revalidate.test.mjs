import assert from 'node:assert/strict';
import test from 'node:test';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { bindBotDirectory, previewBotDirectory, readBotDirectory } from '../entry/src/main/ets/app/BotConversations.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { snapshots, pairingScope, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { localLaunchPreview } from '../entry/src/main/ets/ui/models/LaunchPlace.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

const tick = () => new Promise(resolve => setImmediate(resolve));
const profile = { hostId: 'pc', publicKeyB64: 'key-A', pairedDeviceId: 'phone', name: 'My PC' };
const identity = pairingScope(profile);
const host = (connectionEpoch, state = ConnectionState.Connected) => ({ profile, connectionEpoch, state });
const bot = { id: 'bot', name: 'Bot', folderWorkspaceId: 'space' };
test.beforeEach(() => snapshots.clearAll());

test('Bot and group reads fail independently, and stale capabilities never authorize creation', async () => {
  const rpc = { async listBots() { return { bots: [bot], botsEnabled: true, needsYou: { bot: 3 } }; },
    groups: { async list() { return [{ id: 'group', name: 'Room', members: [] }]; } },
    status: async () => ({ capabilities: [] }) };
  let last;
  const directory = new HomeBots({ rpcFor: () => rpc }, (rows, hosts) => { last = { rows, hosts }; });
  directory.sync([host(1)], true, true, true);
  await directory.listingFor('pc');
  assert.equal(last.rows[0].needsYouCount, 3);
  const pending = Promise.withResolvers();
  rpc.listBots = () => pending.promise;
  rpc.groups.list = async () => { throw Error('busy'); };
  directory.sync([host(2)], true, true, true);
  const late = directory.listingFor('pc');
  assert.ok(last.rows[0].stale && last.rows[0].syncing);
  assert.equal(last.rows[0].needsYouCount, 0);
  directory.sync([host(2, ConnectionState.Reconnecting)], false, true, true);
  pending.resolve({ bots: [] });
  await assert.rejects(late);
  assert.equal(last.hosts[0].groups[0].name, 'Room');
  assert.equal(last.hosts[0].creation, undefined);
  rpc.listBots = async () => { throw Error('failed'); };
  directory.sync([host(3)], true, true, true);
  await assert.rejects(directory.listingFor('pc'));
  assert.equal(last.rows[0].bot.name, 'Bot');
  assert.ok(last.rows[0].lastSyncedAt && !last.rows[0].syncing && last.rows[0].stale);
  assert.equal(last.hosts[0].groupsStale, true);
  assert.notEqual(last.hosts[0].creation?.bot, 'ready');
  rpc.listBots = async () => ({ bots: [] });
  directory.sync([host(3)], true, true, true);
  await directory.listingFor('pc');
  assert.deepEqual(last.rows, []);
  assert.equal(last.hosts[0].groups.length, 1);
  directory.sync([{ ...host(4), profile: { ...profile, publicKeyB64: 'new' } }]);
  assert.deepEqual(last.hosts[0].groups, []);
  directory.stop();
});

test('activity remains visible past 30 seconds but cannot mark read until an authenticated replacement', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 10000000 });
  let hosts = [host(1)], observe, latest;
  const rpc = {
    readAgentActivity: async () => ({ worktrees: [{ worktreeId: 'space', repoId: 'repo',
      displayName: 'Project', agents: [{ paneKey: 'secret-pane', state: 'working',
        activity: { title: 'Testing', sortAt: 100, listed: true } }] }] }),
    subscribeNotifications() { throw Error('unavailable'); }
  };
  const service = { listHostSnapshots: () => hosts, rpcFor: () => rpc,
    observeHosts(cb) { observe = cb; cb(); return () => {}; } };
  const feed = new AgentFeed(service, snapshot => latest = snapshot);
  feed.start();
  t.after(() => feed.stop());
  await tick();
  const live = latest.rows[0];
  const pending = Promise.withResolvers();
  rpc.readAgentActivity = () => pending.promise;
  for (const state of [ConnectionState.Reconnecting, ConnectionState.Idle, ConnectionState.Connected]) {
    hosts = [host(2, state)];
    observe();
    t.mock.timers.tick(120000);
    feed.refresh();
    assert.equal(latest.rows[0].title, live.title);
    assert.equal(latest.rows[0].status, 'unverifiable');
    assert.equal(latest.rows[0].paneKey, '');
    assert.equal(feed.confirmedRows('pc', 2), undefined);
    await assert.rejects(feed.markRead(live, 100), { code: 'disconnected' });
  }
  pending.resolve({ worktrees: [] });
  await tick();
  assert.deepEqual(latest.rows, []);
  assert.deepEqual(feed.confirmedRows('pc', 2), []);
  hosts = [];
  observe();
  assert.deepEqual(latest.worktreeRows, []);
});

test('unchanged activity refresh reuses row and array references until a status expires or recovers', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 120000 });
  let hosts = [host(1)], observe, latest, mode = 'read';
  const rpc = {
    readAgentActivity: async () => {
      if (mode === 'unchanged') return { unchanged: true };
      if (mode === 'fail') throw Error('offline');
      return { snapshotId: 's1', worktrees: [{ worktreeId: 'space', repoId: 'repo', displayName: 'Project',
        agents: [{ paneKey: 'pane', state: 'working', updatedAt: 60000,
          activity: { title: 'Testing', sortAt: 100, listed: true } }] }] };
    },
    subscribeNotifications() { throw Error('unavailable'); }
  };
  const service = { listHostSnapshots: () => hosts, rpcFor: () => rpc,
    observeHosts(cb) { observe = cb; cb(); return () => {}; } };
  const publishes = [];
  const feed = new AgentFeed(service, snapshot => { latest = snapshot; publishes.push(snapshot); });
  feed.start();
  t.after(() => feed.stop());
  await tick();
  const first = latest;
  assert.equal(first.rows[0].status, 'working');
  assert.ok(first.rows[0].statusExpiresAt);
  const count = publishes.length;
  mode = 'unchanged';
  feed.refresh();
  await tick();
  assert.equal(publishes.length, count);
  assert.equal(latest.rows, first.rows);
  assert.equal(latest.activeRows, first.activeRows);
  assert.equal(latest.worktreeRows, first.worktreeRows);
  assert.equal(latest.rows[0], first.rows[0]);

  t.mock.timers.tick(31 * 60 * 1000);
  feed.refresh();
  await tick();
  assert.equal(latest.rows[0].status, 'unverifiable');
  assert.notEqual(latest.rows, first.rows);
  assert.notEqual(latest.rows[0], first.rows[0]);

  mode = 'fail';
  feed.refresh();
  await tick();
  assert.equal(latest.errors, 1);
  mode = 'unchanged';
  feed.refresh();
  await tick();
  assert.equal(latest.errors, 0);
  assert.equal(latest.rows[0].status, 'unverifiable');
});

test('cold activity is display-only and immediately hidden for failure, key change or removal', async () => {
  const tree = { id: 't', displayName: 'T', repoId: 'r' };
  await snapshots.write('pc', snapshotKind('activity', identity), { activity: [{ tree, title: 'Read', time: 5 }] });
  for (const next of [[], [host(3, ConnectionState.Failed)],
    [{ ...host(3, ConnectionState.Idle), profile: { ...profile, publicKeyB64: 'key-B' } }]]) {
    let hosts = [host(1, ConnectionState.Connecting)], observe, latest;
    const feed = new AgentFeed({ listHostSnapshots: () => hosts,
      observeHosts(cb) { observe = cb; cb(); return () => {}; } }, snapshot => latest = snapshot);
    feed.start();
    try {
      await tick();
      assert.equal(latest.rows[0].title, 'Read');
      hosts = next;
      observe();
      await tick();
      assert.deepEqual(latest.rows, []);
    } finally {
      feed.stop();
    }
  }
});

test('directory previews survive failure without fabricating successful online reads or crossing bot scopes', async () => {
  const rpc = { readBotChatTree: async () => ({ chats: [
    { chatId: 'chat', origin: 'home', title: 'Original', liveSessionId: 'session', live: 'needs-you' }
  ] }) };
  bindBotDirectory(rpc, 'pc', identity, 1);
  await readBotDirectory(rpc, bot, true);
  rpc.readBotChatTree = async () => { throw Error('offline'); };
  await assert.rejects(readBotDirectory(rpc, bot, true));
  const preview = await previewBotDirectory('pc', identity, 'bot', () => true);
  assert.ok(preview.stale);
  assert.equal(preview.chats[0].title, 'Original');
  assert.equal(preview.chats[0].needsYou, undefined);
  assert.equal(await previewBotDirectory('pc', identity, 'another', () => true), undefined);
  assert.equal(await previewBotDirectory('pc', identity, 'bot', () => false), undefined);
  assert.equal(await previewBotDirectory('other', identity, 'bot', () => true), undefined);
});

test('local route preview needs matching pairing, location, unlock and journal, never an online RPC', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 100000 });
  const chatTails = new ChatTailCache();
  const client = { chatTails, listHosts: () => [profile], getHostSnapshot: () => host(2, ConnectionState.Reconnecting) };
  const place = { kind: 'session', tab: 'feed', hostId: 'pc', sessionId: 'chat', leftAt: Date.now(), attempts: 0 };
  const items = [{ itemId: 'm1', revision: 1, sequence: 1,
    body: { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: 'Confirmed' }] } }];
  const location = { worktreeId: 'workspace', tabId: 'tab' };
  chatTails.write('pc', 'chat', 'journal', items, location);
  assert.equal(await localLaunchPreview(place, client, () => true), undefined);
  chatTails.write('pc', 'chat', 'journal', items, location, undefined, identity);
  t.mock.timers.tick(5000);
  assert.equal((await localLaunchPreview(place, client, () => true)).epoch, 'journal');
  assert.equal(await localLaunchPreview(place, client, () => false), undefined);
  assert.equal(chatTails.localPreview('pc', identity, 'chat', 'wrong'), undefined);
  chatTails.write('pc', 'chat', 'new-journal', items, undefined, undefined, identity);
  assert.equal(await localLaunchPreview(place, client, () => true), undefined);
  await chatTails.flush();
});

test('pausing activity keeps the same rows and notification stream with zero background polls', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setInterval'], now: 120000 });
  let reads = 0, streams = 0, closed = 0, latest;
  const rpc = {
    async readAgentActivity() {
      reads++;
      return { worktrees: [{ worktreeId: 'w', repoId: 'repo', displayName: 'Project',
        agents: [{ paneKey: 'pane', state: 'working', activity: { title: 'Live', sortAt: 100, listed: true } }] }] };
    },
    subscribeNotifications() { streams++; return { async unsubscribe() { closed++; } }; }
  };
  const service = { listHostSnapshots: () => [host(1)], rpcFor: () => rpc,
    observeHosts(cb) { cb(); return () => {}; } };
  const feed = new AgentFeed(service, value => latest = value);
  feed.start();
  feed.start();
  await tick();
  for (const duration of [10000, 600000, 600000]) {
    const before = reads;
    const rows = latest.rows;
    assert.equal(rows.length, 1);
    feed.pausePolling();
    feed.pausePolling();
    feed.refresh();
    t.mock.timers.tick(duration);
    await tick();
    assert.equal(latest.rows, rows);
    assert.deepEqual([reads, streams, closed], [before, 1, 0]);
    feed.resumePolling();
    feed.resumePolling();
    await tick();
    assert.equal(reads, before + 1);
    t.mock.timers.tick(12000);
    await tick();
    assert.equal(reads, before + 2);
  }
  feed.stop();
  assert.equal(closed, 1);
});

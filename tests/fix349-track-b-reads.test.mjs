import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { files, times, interceptRead } from './platform/sealed.mjs';
import { beginBotHome, resolveBotHome } from '../entry/src/main/ets/app/BotConversations.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { ViewedActivity, ViewedPane } from '../entry/src/main/ets/app/ViewedActivity.ets';
import { SharedCatalog } from '../entry/src/main/ets/app/SharedCatalog.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE, isBotItemUnread } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { BotItemReadStore } from '../entry/src/main/ets/storage/BotItemReadStore.ets';
import { openChatTailCache } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { pairingScope, snapshots, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';

const profile = { hostId: 'desktop', name: 'private', publicKeyB64: 'key', cacheIncarnation: 'old' };
const host = profile.hostId, identity = pairingScope(profile);
const bot = { id: 'bot', name: 'Example', folderWorkspaceId: 'space' };
const connected = ConnectionState.Connected;
const hosts = { list: () => [{ profile }] };
const ctx = { cacheDir: '/track-b' };
const scope = snapshotKind('itemReads', identity);
const sessionId = 'same-session';
const paneKey = chatPaneKey(sessionId);
test.beforeEach(async () => {
  await snapshots.files.run(async () => {});
  snapshots.bind('');
  files.clear();
  times.clear();
  interceptRead();
  snapshots.bind(ctx.cacheDir);
  await snapshots.setEnabled(true);
});

test('home route starts verification before cold mapping resolves, still fences late previews and never trusts a warm hit', async () => {
  const warm = await openChatTailCache(ctx, hosts);
  warm.write(host, sessionId, 'epoch', [{ itemId: 'i', sequence: 1, revision: 1,
    body: { kind: 'message', role: 'user', text: 'test' } }], undefined, bot.id, identity);
  await snapshots.write(host, snapshotKind('home', identity, bot.id), { home: sessionId });
  await warm.flush();
  for (const outcome of ['local-first', 'live-first', 'left']) {
    snapshots.bind('');
    const cache = await openChatTailCache(ctx, hosts);
    const disk = Promise.withResolvers(), network = Promise.withResolvers();
    interceptRead(() => disk.promise);
    let current = true, started = 0, route, live;
    const rpc = {
      readHostCapabilities: async () => ({ capabilities: [BOTS_MOBILE] }),
      openBotHome: async () => { started++; return network.promise; }
    };
    beginBotHome(cache, host, bot, identity, () => current, (chat, verifyHome, preview) => {
      route = { chat, verifyHome, preview };
      live = resolveBotHome(rpc, bot, () => current);
    });
    assert.ok(route.verifyHome && !route.chat.id && route.preview);
    await tick();
    assert.equal(started, 1);
    if (outcome === 'live-first') {
      network.resolve({ sessionId: 'another' });
      assert.equal((await live).chat.liveSessionId, 'another');
      current = false;
    } else if (outcome === 'left') current = false;
    disk.resolve();
    const late = await route.preview;
    assert.equal(late?.liveSessionId, outcome === 'local-first' ? sessionId : undefined);
    if (outcome !== 'live-first') {
      network.resolve({ sessionId });
      assert.equal((await live).kind, current ? 'ready' : 'superseded');
    }
    if (current) {
      let enters = 0;
      beginBotHome(cache, host, bot, identity, () => true, (chat, verify, preview) => {
        enters++;
        assert.equal(chat.liveSessionId, sessionId);
        assert.equal(verify, true);
        assert.equal(preview, undefined);
      });
      assert.equal(enters, 1);
    }
    beginBotHome(cache, host, bot, identity, () => false, () => assert.fail('abandoned route'));
  }
});

test('forced and ordinary reads share the same live directory, while mutations, identities and epochs stay separate', async () => {
  const reads = [];
  const catalog = new SharedCatalog();
  const session = { connectionEpoch: 1, state: connected, call(method) {
    const gate = Promise.withResolvers();
    reads.push({ method, gate });
    return gate.promise;
  } };
  const rpc = new RuntimeRpc(session, {});
  rpc.bindCatalog(catalog, host, identity);
  for (const read of [force => rpc.listBots(force), force => rpc.readBotChatTree(bot.id, force),
    force => rpc.listBotConversations(bot.id, force), force => rpc.readWorktreesCatalog(undefined, undefined, force)]) {
    const start = reads.length;
    const all = Promise.all([read(false), read(true), read(true)]);
    assert.equal(reads.length, start + 1);
    reads.at(-1).gate.resolve({ bots: [bot], chats: [], worktrees: [] });
    const results = await all;
    assert.notEqual(results[0], results[1]);
    const forced = Promise.all([read(true), read(false), read(true)]);
    assert.equal(reads.length, start + 2);
    reads.at(-1).gate.resolve({ bots: [bot], chats: [], worktrees: [] });
    await forced;
  }
  const prior = rpc.listBots(true);
  rpc.invalidateCatalog('bots');
  const next = rpc.listBots(true);
  reads.at(-1).gate.resolve({ bots: [{ ...bot, name: 'updated' }] });
  await next;
  reads.at(-2).gate.resolve({ bots: [bot] });
  await prior;
  assert.equal((await rpc.listBots()).bots[0].name, 'updated');
  const old = rpc.listBots(true);
  session.connectionEpoch++;
  const replacement = rpc.listBots(true);
  reads.at(-2).gate.resolve({ bots: [] });
  await assert.rejects(old, { code: 'disconnected' });
  reads.at(-1).gate.resolve({ bots: [bot] });
  await replacement;
  assert.ok(catalog.stats().coalesced >= 16);
});

test('direct forced workspace reads coalesce until an invalidation and late replies cannot reseed the catalog', async () => {
  const reads = [];
  const rpc = new RuntimeRpc({ state: connected, connectionEpoch: 1, call() {
    const gate = Promise.withResolvers();
    reads.push(gate);
    return gate.promise;
  } }, {});
  for (const [read, catalog, result] of [
    [() => rpc.readWorktrees(undefined, true), () => rpc.readWorktreesCatalog(), name => ({ worktrees: [{ id: name }] })],
    [() => rpc.readRepos(true), () => rpc.readReposCatalog(), name => ({ repos: [{ id: name }] })]
  ]) {
    const before = reads.length;
    const original = read();
    assert.equal(read(), original);
    assert.equal(reads.length, before + 1);
    rpc.markCatalogStale('workspaces');
    const replacement = read();
    assert.notEqual(replacement, original);
    reads.at(-1).resolve(result('new'));
    await replacement;
    reads.at(-2).resolve(result('old'));
    await assert.rejects(original, { code: 'disconnected' });
    const cached = await catalog();
    assert.equal((cached.repos ?? cached.worktrees)[0].id, 'new');
    assert.equal(reads.length, before + 2);
  }
});

test('HomeBots and home resolution use capabilities only, direct status still verifies fresh fields and old hosts verify live', async () => {
  let statuses = 0, lists = 0;
  const session = { connectionEpoch: 1, state: connected, async call(method) {
    if (method === 'status.get') return { runtimeId: String(++statuses), capabilities: [] };
    if (method === 'bots.list') return { bots: [bot] };
    if (method === 'bots.chats') return { chats: [{ id: 'c', liveSessionId: 'home-' + ++lists, home: true }] };
    assert.fail(method);
  } };
  const rpc = new RuntimeRpc(session, {});
  rpc.bindCatalog(new SharedCatalog(), host, identity);
  const snapshot = { profile, state: connected, connectionEpoch: 1 };
  const home = new HomeBots({ rpcFor: () => rpc, getHostSnapshot: () => snapshot }, () => {});
  home.sync([snapshot], true, true);
  await home.listingFor(host);
  await rpc.listBotConversations(bot.id);
  const result = await resolveBotHome(rpc, bot, () => true);
  assert.equal(result.chat.liveSessionId, 'home-2');
  assert.equal(statuses, 1);
  assert.equal((await rpc.status()).runtimeId, '2');
  assert.equal((await rpc.status()).runtimeId, '3');
  session.connectionEpoch++;
  assert.equal((await rpc.readHostCapabilities()).runtimeId, '4');
  home.stop();
});

test('unknown item read state waits for one scoped restore, empty differs from absent, early views merge with disk', async () => {
  const reads = new BotItemReadStore();
  const item = { lastEventId: 'e40', othersLastEventId: 'e12' };
  const args = [identity, host, bot.id, 'a'];
  assert.equal(isBotItemUnread({ ...item, othersLastEventId: '' }, 0), false);
  assert.equal(isBotItemUnread({ lastEventId: item.lastEventId }, 0), true);
  assert.equal(reads.recordViewed(...args, '', item.lastEventId), false);
  assert.equal(reads.readState(...args, item, 0), 'unknown');
  await snapshots.write(host, scope, { itemReads: ['a', 'b'].map(uid =>
    ({ botId: bot.id, uid, eventNum: 12, updatedAt: Date.now() })) });
  snapshots.bind('');
  snapshots.bind(ctx.cacheDir);
  const gate = Promise.withResolvers();
  interceptRead(() => gate.promise);
  const pending = reads.hydrate(host, identity);
  assert.equal(reads.hydrate(host, identity), pending);
  assert.equal(reads.isUnread(...args, item, 0), false);
  assert.equal(reads.readState(...args, item, 0), 'unknown');
  reads.recordViewed(identity, host, bot.id, 'b', 'e19');
  reads.recordViewed(identity, host, bot.id, 'c', undefined, 'e14');
  gate.resolve();
  assert.equal(await pending, true);
  assert.equal(reads.readState(...args, item, 0), 'read');
  assert.equal(reads.isUnread(...args, { ...item, othersLastEventId: 'e13' }, 0), true);
  assert.equal(reads.isUnread(...args, { ...item, othersLastEventId: 'e13' }, 'e15'), false);
  const restored = new BotItemReadStore();
  await restored.hydrate(host, identity);
  assert.deepEqual(['a', 'b', 'c'].map(uid => restored.seenEventNumber(identity, host, bot.id, uid)), [12, 19, 14]);
  assert.equal(restored.isUnread(...args, item, 0), false);
  for (const [otherHost, otherIdentity] of [['other', identity], [host, 'other-pair']]) {
    assert.equal(await restored.hydrate(otherHost, otherIdentity), true, 'miss must wake the page too');
    assert.equal(restored.isUnread(otherIdentity, otherHost, bot.id, 'a', item, 0), true);
  }
});

test('clear, forgetHost and forgetIdentity cannot resurrect a delayed local receipt or its queued write', async () => {
  for (const drop of ['clear', 'forgetHost', 'forgetIdentity']) {
    const reads = new BotItemReadStore();
    await snapshots.write(host, scope, { itemReads: [{ botId: bot.id, uid: 'a', eventNum: 12, updatedAt: Date.now() }] });
    const pending = reads.hydrate(host, identity);
    reads.recordViewed(identity, host, bot.id, 'b', 'e20');
    reads[drop](host, identity);
    assert.equal(await pending, false);
    assert.equal(reads.size(), 0);
    assert.deepEqual((await snapshots.read(host, scope)).payload.itemReads.map(row => row.uid), ['a']);
  }
});

function ps(time, unread = true) {
  return { snapshotId: 's' + time, worktrees: [{ worktreeId: 'w', agents: [
    { paneKey, state: 'done', activity: { sortAt: time, unread } },
    { paneKey: 'sibling', state: 'done', activity: { sortAt: 5, unread: true } }
  ] }] };
}

test('agent confirmations survive repeated stale ps and same-pair reconnect, never clear newer turns, siblings or replacement hosts', async t => {
  const gate = Promise.withResolvers();
  let current = ps(10), listener, last;
  const snapshot = { profile, state: connected, connectionEpoch: 1 };
  const rpc = { readAgentActivity: async () => current, markAgentRead: () => gate.promise,
    subscribeNotifications: () => ({ unsubscribe: async () => {} }) };
  const feed = new AgentFeed({ rpcFor: () => rpc, listHostSnapshots: () => [snapshot],
    observeHosts(cb) { listener = cb; cb(); return () => {}; } }, value => { last = value; });
  feed.start();
  t.after(() => feed.stop());
  assert.equal(feed.confirmedRows(host, 1), undefined);
  await tick();
  const row = last.rows[0];
  const marking = feed.markRead(row, 10);
  current = ps(20);
  feed.refreshHost(host);
  await tick();
  current = ps(10, false);
  gate.resolve();
  await marking;
  await tick();
  assert.equal(last.rows[0].time, 20);
  assert.equal(last.rows[0].unread, true);
  current = ps(20);
  await feed.markRead(last.rows[0], 20);
  await tick();
  assert.deepEqual(last.rows.map(r => r.unread), [false, true]);
  snapshot.state = ConnectionState.Reconnecting;
  listener();
  assert.equal(feed.confirmedRows(host, 1), undefined);
  assert.equal(last.rows[0].previewPairing, identity);
  await assert.rejects(feed.markRead(last.rows[0], 20));
  snapshot.state = connected;
  snapshot.connectionEpoch++;
  listener();
  await tick();
  assert.deepEqual(last.rows.map(r => r.unread), [false, true]);
  current = ps(21);
  feed.refreshHost(host);
  await tick();
  assert.equal(last.rows[0].unread, true);
  current = ps(20);
  snapshot.profile = { ...profile, cacheIncarnation: 'replaced' };
  snapshot.connectionEpoch++;
  listener();
  await tick();
  assert.equal(last.rows[0].unread, true);
  assert.equal(feed.cachedWorkspaceRows(host, 3, identity).length, 0);
  assert.equal(feed.cachedWorkspaceRows(host, 3, pairingScope(snapshot.profile)).length, 2);
  const counters = feed.cacheStats();
  assert.ok(counters.warmHits && counters.misses);
  assert.ok(Object.values(counters).every(n => typeof n === 'number'));
  assert.ok(!JSON.stringify(counters).includes(host));
});

test('a returning viewer reuses only acknowledged watermarks and ignores reordered failures or successes', async () => {
  const controller = new ViewedActivity();
  const writes = [], confirmations = [], failures = [];
  const actions = { read(row) { const gate = Promise.withResolvers(); writes.push({ row, gate }); return gate.promise; },
    failed: () => failures.push(true), seen: () => assert.fail('not a Bot') };
  const show = (time, version, view = new ViewedPane(host, 1, 'w', sessionId)) => {
    view.visible = true;
    view.tab = { sessionId, unread: true, unreadAt: time };
    view.tail({ sessionId, connectionEpoch: view.epoch, atTail: true, contentVersion: version });
    view.onReadConfirmed = through => confirmations.push(through);
    controller.sync(view, view.epoch, true, [], undefined, actions);
    return view;
  };
  const view = show(10, 1);
  show(20, 2, view);
  show(30, 3, view);
  writes[2].gate.resolve(true);
  await tick();
  writes[1].gate.resolve(false);
  writes[0].gate.resolve(true);
  await tick();
  assert.equal(view.confirmedThrough, 30);
  assert.deepEqual(confirmations, [30]);
  assert.deepEqual(failures, []);
  controller.leave();
  const again = show(30, 1);
  assert.equal(again.confirmedThrough, 30);
  assert.equal(writes.length, 3);
  show(40, 2, again);
  show(30, 1, new ViewedPane('other', 1, 'w', sessionId));
  show(30, 1, new ViewedPane(host, 2, 'w', sessionId));
  assert.deepEqual(writes.map(w => w.row.through), [10, 20, 30, 40, 30, 30]);
  for (const write of writes.slice(3)) write.gate.resolve(true);
  await tick();
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { BotItemCounts } from '../entry/src/main/ets/app/BotItemCounts.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { readBotTabsResult } from '../entry/src/main/ets/app/BotConversations.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import * as items from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { closedItemsSummary } from '../entry/src/main/ets/ui/models/Batch3aModels.ets';
import * as decisions from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';
import { BotAskSession, beginAskRead } from '../entry/src/main/ets/ui/models/BotAskSession.ets';
import { pairingScope, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';

const host = (hostId, key = 'first', connectionEpoch = 1) => ({
  profile: { hostId, name: hostId, publicKeyB64: key }, connectionEpoch, state: ConnectionState.Connected
});
const bot = { id: 'b', name: 'B', folderWorkspaceId: 'folder:f' };

function fixture(t) {
  const reads = [], streams = [], closed = [], snapshots = [], signals = [];
  const clients = new Map();
  const client = { rpcFor(id) {
    if (!clients.has(id)) clients.set(id, new RuntimeRpc({
      connectionEpoch: 1, state: ConnectionState.Connected,
      subscribe(method, params, unsubscribe, release, emit) {
        assert.equal(method, 'runtime.clientEvents.subscribe');
        streams.push({ id, emit });
        return { async unsubscribe() { closed.push(release()); } };
      },
      call(method) {
        const next = Promise.withResolvers();
        reads.push({ id, method, ...next });
        return next.promise;
      }
    }, {}));
    return clients.get(id);
  } };
  const observer = new BotItemCounts(undefined, (counts, stale) => snapshots.push({ counts, stale }),
    signal => signals.push(signal));
  t.after(() => {
    observer.stop();
    assert.ok(reads.every(read => read.method === 'bots.list'));
  });
  return { client, observer, streams, closed, reads, signals, latest: () => snapshots.at(-1),
    sync: (hosts, foreground) => observer.syncHosts(hosts, client, foreground) };
}

test('one stream per connected host including management, sparse maps, ready race and superseded lists', async t => {
  const { sync, client, streams, reads, latest, closed } = fixture(t);
  const hosts = [host('A'), host('B'), { ...host('C'), state: ConnectionState.Idle }];
  sync(hosts);
  sync(hosts);
  const received = [];
  const extra = client.rpcFor('A').subscribeClientEvents(event => received.push(event));
  assert.deepEqual(streams.map(s => s.id), ['A', 'B']);
  const { emit } = streams[0];
  emit({ type: 'ready', subscriptionId: 'a' });
  emit({ type: 'botsChanged', kinds: ['items'] });
  reads[0].resolve({ needsYou: { b: 1, c: 3 } });
  reads[1].resolve({ needsYou: { b: 2 } });
  await settle();
  assert.equal(reads.length, 3);
  assert.deepEqual(latest().counts, { A: { b: 1, c: 3 }, B: { b: 2 } });
  const change = { type: 'botsChanged', botIds: ['b'], kinds: ['items'], kindBots: { items: ['b'] },
    itemUids: { b: ['uid'] }, needsYou: { counts: {}, at: 7 } };
  emit(change);
  assert.deepEqual(received.at(-1), change);
  reads[2].resolve({ needsYou: { b: 99 }, needsYouAt: 99 });
  emit({ ...change, needsYou: { counts: { b: 42 }, at: 6 } });
  await settle();
  assert.deepEqual(latest().counts, { A: {}, B: { b: 2 } });
  await extra.unsubscribe();
  assert.deepEqual(closed, []);
  sync([host('B')]);
  assert.deepEqual(closed, [{ subscriptionId: 'a' }]);
  assert.deepEqual(latest().counts, { B: { b: 2 } });
});

test('kind-specific owners, agent scope and coalesced fallback are independent of the count', async t => {
  const { sync, streams, reads, signals } = fixture(t);
  sync([host('A')]);
  const { emit } = streams[0];
  reads[0].resolve({ needsYou: {} });
  await settle();
  emit({ type: 'agentListChanged' });
  emit({ type: 'agentListChanged', botIds: [] });
  emit({ type: 'agentListChanged', botIds: ['a'] });
  assert.deepEqual(signals.map(s => s.chatBotIds), [undefined, [], ['a']]);
  assert.ok(signals.every(s => s.agentListChanged && !s.itemBotIds.length));
  for (const kind of ['status', 'workers', 'automations', 'threads', 'lookAround', 'chats']) {
    emit({ type: 'botsChanged', kinds: [kind], botIds: ['b'] });
    assert.deepEqual(signals.at(-1).chatBotIds, ['b']);
    assert.deepEqual(signals.at(-1).itemBotIds, kind === 'workers' ? ['b'] : []);
  }
  const event = { type: 'botsChanged', kinds: ['items', 'chats'], botIds: ['a', 'b'],
    kindBots: { items: ['a'], chats: ['b'] }, needsYou: { counts: {} } };
  emit(event);
  emit(event);
  assert.deepEqual(signals.at(-1).chatBotIds, ['b']);
  assert.deepEqual(signals.at(-1).itemBotIds, ['a']);
  assert.ok(signals.at(-1).version > signals.at(-2).version);
  await settle();
  assert.equal(reads.length, 1);
  emit({ ...event, needsYou: { counts: { b: -1 } } });
  emit({ type: 'botsChanged', kinds: ['bot'], botIds: ['a'] });
  assert.equal(signals.at(-1).catalog, true);
  emit({ type: 'botsChanged' });
  await settle();
  assert.equal(reads.length, 2);
});

test('stale snapshot retries, stream reconnect, foreground resume and identity retirement', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 });
  const { sync, streams, reads, latest, observer } = fixture(t);
  sync([host('A')]);
  reads[0].resolve({ needsYou: { b: 5 } });
  await settle();
  observer.refresh('A');
  reads[1].reject(Error('offline'));
  await settle();
  assert.deepEqual(latest(), { counts: { A: { b: 5 } }, stale: ['A'] });
  t.mock.timers.tick(14999);
  assert.equal(reads.length, 2);
  t.mock.timers.tick(1);
  reads[2].resolve({ needsYou: { b: 6 } });
  await settle();
  streams[0].emit({ type: 'end' });
  t.mock.timers.tick(1000);
  assert.equal(streams.length, 2);
  streams[1].emit({ type: 'ready', subscriptionId: 'new' });
  sync([host('A')], false);
  reads[3].resolve({ needsYou: { b: 7 } });
  await settle();
  assert.equal(latest().counts.A.b, 6);
  sync([host('A')]);
  assert.equal(streams.length, 3);
  sync([host('A', 'replacement')]);
  assert.deepEqual(latest().counts, {});
  reads[4].resolve({ needsYou: { b: 8 } });
  reads[5].resolve({ needsYou: { b: 1 } });
  await settle();
  assert.equal(latest().counts.A.b, 1);
  sync([host('A', 'replacement', 2)]);
  assert.deepEqual(latest().counts, {});
  sync([]);
  assert.deepEqual(latest(), { counts: {}, stale: [] });
});

test('unsupported stream retries with backoff and falls back to one read per minute', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1 });
  const { sync, client, reads, latest } = fixture(t);
  const attempts = [];
  client.rpcFor('A').subscribeClientEvents = () => {
    attempts.push(Date.now());
    throw new Error('unsupported');
  };
  sync([host('A')]);
  reads[0].resolve({ needsYou: { b: 3 } });
  await settle();
  t.mock.timers.tick(1000);
  sync([host('A')]);
  t.mock.timers.tick(2000);
  assert.deepEqual(attempts, [1, 1001, 3001]);
  t.mock.timers.tick(56999);
  assert.equal(reads.length, 1);
  t.mock.timers.tick(1);
  assert.equal(reads.length, 2);
  reads[1].resolve({ needsYou: {} });
  await settle();
  assert.deepEqual(latest().counts, { A: {} });
  sync([], false);
  const last = attempts.length;
  t.mock.timers.tick(120000);
  assert.equal(attempts.length, last);
  assert.equal(reads.length, 2);
});

test('clearing a shared item count immediately reveals ongoing work, with no extra tree read', async () => {
  let rows;
  const calls = [];
  const rpc = {
    listBots: async () => ({ bots: [bot, { ...bot, id: 'c' }], needsYou: { b: 9 } }),
    status: async () => ({ capabilities: [items.BOTS_MOBILE] }),
    readBotChatTree: async id => {
      calls.push(id);
      return { chats: [{ live: id === 'b' ? 'replying' : 'needs-you' }] };
    }
  };
  const catalog = new HomeBots({ rpcFor: () => rpc }, result => { rows = result; });
  catalog.setSharedNeedsYou({ A: { b: 1 } });
  catalog.sync([host('A')], false, true);
  await settle();
  assert.equal(rows[0].needsYou, true);
  assert.equal(rows[0].liveState, 'replying');
  catalog.setSharedNeedsYou({ A: {} });
  assert.equal(rows[0].needsYouCount, 0);
  assert.equal(rows[0].needsYou, false);
  assert.equal(rows[0].workingCount, 1);
  assert.equal(rows[1].needsYou, true);
  assert.deepEqual(calls, ['b', 'c']);
  catalog.refreshLive('A', ['c']);
  await settle();
  assert.deepEqual(calls, ['b', 'c', 'c']);
  catalog.stop();
});

test('only others advance unread, even after closure, with a fallback for legacy hosts', () => {
  const own = { lastEventId: 'e12', othersLastEventId: 'e10', status: 'done' };
  const legacy = { lastEventId: 'e12', status: 'canceled' };
  const ask = { ...own, status: 'working', waitingAsk: 'e8' };
  assert.equal(items.isBotItemUnread(own, 'e10'), false);
  assert.equal(items.isBotItemUnread({ ...own, othersLastEventId: '' }, 10), false);
  assert.equal(items.isBotItemUnread({ ...own, othersLastEventId: 'e11' }, 10), true);
  assert.equal(items.isBotItemUnread(legacy, 10), true);
  assert.deepEqual(items.groupBotItems([own, legacy], 10).closed, [legacy]);
  assert.deepEqual(items.groupBotItems([ask]).needsYou, [ask]);
  assert.deepEqual(closedItemsSummary([own, legacy, ask], 'e10'), { closed: 2, added: 1 });
});

test('only confirmed empty tabs replace the previous frame with zero', async () => {
  const read = publicationEpoch => readBotTabsResult({ listTabs: async () =>
    ({ worktree: 'folder:f', tabs: [], publicationEpoch }) }, bot);
  for (const value of ['none', 'none:client-navigation']) assert.equal((await read(value)).kind, 'placeholder');
  const empty = await read('empty:client-navigation');
  assert.equal(empty.kind, 'ready');
  assert.deepEqual(empty.snapshot.tabs, []);
  assert.equal((await readBotTabsResult({ listTabs: async () => { throw new RpcError('unknown_method', 'old'); } },
    bot)).kind, 'unsupported');
  await assert.rejects(readBotTabsResult({ listTabs: async () => ({ worktree: 'folder:other', tabs: [] }) }, bot));
});

function component(name, methods, deps, state) {
  const source = readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
  const body = methods.map(method => {
    const pattern = new RegExp('^  (?:private )?(?:async |get )?' + method + '\\([^]*?^  }', 'm');
    return source.match(pattern)[0];
  }).join('\n');
  const { outputText } = ts.transpileModule('class Page {\n' + body + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  });
  return Object.assign(Function(...Object.keys(deps), outputText + ';return new Page()')(...Object.values(deps)), state);
}

test('visible detail coalesces invalidations behind list, paging and write, retaining unchanged drafts until closed', async () => {
  const session = new BotAskSession('A', bot.id);
  const current = host('A');
  const calls = [], gates = [];
  const question = { id: 'e10', kind: 'commented', actor: { kind: 'bot' },
    data: { ask: { questions: [{ prompt: 'Which?', options: [] }] } } };
  let item = { uid: 'uid', number: 1, owner: { botId: bot.id }, lastEventId: 'e10', chat: { id: 'chat' },
    status: 'needs_you', waitingAsk: 'e10', question: null };
  const rpc = {
    status: async () => ({ capabilities: [items.BOTS_ITEMS] }),
    readBotItem: async uid => {
      calls.push('show ' + uid);
      return { item, events: [question] };
    },
    readBotItems: async (id, cursor) => {
      calls.push(cursor ?? 'list');
      if (gates.length) await gates.shift().promise;
      return { items: [item], seenEventId: 'e10', nextClosedCursor: 'older' };
    },
    markBotItemsOpened: () => calls.push('opened'), markBotThreadSeen: () => calls.push('seen'),
    setRead: () => calls.push('setRead')
  };
  const page = component('BotItemsPage', ['requestRefresh', 'online', 'refresh', 'verifyCapabilities', 'currentRead', 'currentDetail', 'mediaAvailable', 'readItem',
    'fetchItem', 'publishItem', 'confirmVisibleItemRead', 'write', 'detailAsk'], {
    ...items, ...decisions, ConnectionState, pairingScope, snapshotKind, beginAskRead, projectItemActivity: () => ({}),
    snapshots: { write() {} }, friendlyError: e => e.message, localized: String, $r: String
  }, {
    service: { getHostSnapshot: () => current, rpcFor: () => rpc }, scope: snapshotKind('items', pairingScope(current.profile), bot.id),
    active: true, visible: true, token: 0, state: current.state, hostId: 'A', bot, epoch: 1, uid: 'uid',
    caps: [], capsEpoch: 0, seen: 0, items: [], selected: [], askSession: () => session, positionAfterLayout() {}
  });
  const initial = Promise.withResolvers();
  gates.push(initial);
  page.requestRefresh();
  await settle();
  assert.equal(page.problem, '');
  const state = page.detailAnswers;
  const ask = page.detailAsk();
  const draft = decisions.decisionDraft('A', ask, 0, state.drafts);
  state.update(ask, decisions.typeDecision(draft, ask.decisions[0], 'draft'));
  assert.equal(state.drafts.length, 1);
  const saved = state.drafts[0];
  page.requestRefresh();
  page.requestRefresh();
  initial.resolve();
  await settle();
  assert.deepEqual(calls, ['show uid', 'list', 'show uid', 'list']);
  assert.deepEqual(page.detailAnswers.drafts, [saved]);
  const paging = Promise.withResolvers();
  gates.push(paging);
  page.refresh(true);
  await settle();
  page.requestRefresh();
  page.requestRefresh();
  paging.resolve();
  await settle();
  assert.deepEqual(calls.splice(4), ['older', 'show uid', 'list']);
  const writing = Promise.withResolvers();
  const write = page.write(() => writing.promise);
  page.requestRefresh();
  page.requestRefresh();
  item = { ...item, lastEventId: 'e12', status: 'done' };
  writing.resolve();
  await write;
  await settle();
  assert.deepEqual(calls.splice(4), ['show uid', 'list']);
  assert.equal(page.detailAsk(), undefined);
  assert.equal(page.detailKind, 'closed');
  page.active = false;
  page.requestRefresh();
  assert.equal(calls.length, 4);
  page.active = true;
  page.requestRefresh();
  await settle();
  assert.deepEqual(calls.splice(4), ['show uid', 'list']);
});

test('chat changes refresh the expanded Bot only on its own host and epoch', () => {
  const calls = [];
  const page = component('BotConversationsPage', ['syncChats', 'refreshRead'], { ConnectionState,
    affectsBot: (change, hostId, entry) => change.hostId === hostId && change.botId === entry.id
  }, {
    active: true, visible: true, service: { getHostSnapshot: host }, catalog: { refreshLive() {} },
    hostId: 'A', bots: [bot], botId: bot.id, homeRows: ['A', 'B'].map(hostId => ({ bot, hostId })),
    acrossHosts: () => true, query: '', loadChats: force => calls.push(force)
  });
  for (const [hostId, epoch, chatBotIds] of [['A', 1, []], ['B', 1], ['A', 2], ['A', 1, ['other']],
    ['A', 1, ['b']], ['A', 1]]) {
    page.chatRefreshSignal = { hostId, epoch, chatBotIds };
    page.syncChats();
  }
  assert.deepEqual(calls, [true, true]);
});

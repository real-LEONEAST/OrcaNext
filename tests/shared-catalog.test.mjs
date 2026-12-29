import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import { SharedCatalog, CATALOG_IDLE_EVICT_MS, catalogFreshMs } from '../entry/src/main/ets/app/SharedCatalog.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

function makeSession(handlers = {}) {
  const calls = [];
  const subs = [];
  let epoch = 1;
  const session = {
    state: ConnectionState.Connected,
    get connectionEpoch() { return epoch; },
    set connectionEpoch(value) { epoch = value; },
    activeTransport: 'lan',
    terminalClient: () => ({ id: 'test' }),
    observeBinary: () => () => {},
    async call(method, params) {
      calls.push({ method, params, epoch });
      if (handlers[method]) return await handlers[method](params, epoch);
      return {};
    },
    subscribe(method, params, _unsub, _unsubParams, onEvent) {
      const entry = { method, params, onEvent, unsubscribed: false };
      calls.push({ method, params, epoch });
      subs.push(entry);
      return {
        async unsubscribe() {
          entry.unsubscribed = true;
        }
      };
    }
  };
  return { session, calls, subs, setEpoch: next => { epoch = next; } };
}

test('SharedCatalog enforces per-category TTLs, scope/identity/epoch isolation, defensive clones and 10-minute idle eviction', async () => {
  let clock = 1000;
  const catalog = new SharedCatalog(() => clock);
  assert.equal(catalogFreshMs('bots'), 30000);
  assert.equal(catalogFreshMs('botConversations'), 15000);
  assert.equal(catalogFreshMs('workspaces'), 30000);
  assert.equal(catalogFreshMs('activeTasks'), 0);
  assert.equal(catalogFreshMs('tabSnapshot'), 0);
  assert.equal(catalogFreshMs('hostCapabilities'), Number.POSITIVE_INFINITY);

  let fetches = 0;
  const read = (overrides = {}) => catalog.read(
    { category: 'bots', identity: 'pair-a', hostId: 'h1', epoch: 1, scope: 'default', ...overrides },
    async () => ({ items: ['b' + (++fetches)] }),
    value => ({ items: value.items.slice() })
  );

  // Fresh hit within 30s + defensive copy protection
  const first = await read();
  first.items.push('mutated');
  const second = await read();
  assert.equal(fetches, 1);
  assert.deepEqual(second.items, ['b1'], 'mutating consumer copy must not corrupt shared catalog');

  // Different scope, identity, or host never coalesce
  await read({ scope: 'remote-exec' });
  await read({ identity: 'pair-b' });
  await read({ hostId: 'h2' });
  assert.equal(fetches, 4);

  // TTL expiry triggers fresh fetch
  clock += 30000;
  const refreshed = await read();
  assert.equal(fetches, 5);
  assert.deepEqual(refreshed.items, ['b5']);

  // Epoch change rejects in-flight stale read
  const gate = Promise.withResolvers();
  let liveEpoch = 2;
  const staleRead = catalog.read(
    { category: 'bots', identity: 'pair-a', hostId: 'h1', epoch: 2, scope: 'default', currentEpoch: () => liveEpoch },
    () => gate.promise
  );
  liveEpoch = 3;
  gate.resolve({ items: ['stale'] });
  await assert.rejects(staleRead, { code: 'disconnected' });
  assert.equal(catalog.stats().rejectedEpoch, 1);

  // Idle eviction after 10 minutes only drops unobserved entries
  const unobserve = catalog.observe('bots', 'pair-a', 'h1', 3, 'default');
  catalog.seed('bots', 'pair-a', 'h1', 3, 'default', { items: ['observed'] });
  catalog.seed('bots', 'pair-b', 'h1', 1, 'default', { items: ['unobserved'] });
  clock += CATALOG_IDLE_EVICT_MS + 1;
  const evicted = catalog.sweepIdle(clock);
  assert.ok(evicted >= 1);
  assert.ok(catalog.peek('bots', 'pair-a', 'h1', 3, 'default', undefined, true));
  assert.equal(catalog.peek('bots', 'pair-b', 'h1', 1, 'default', undefined, true), undefined);
  unobserve();

  // Host purge clears everything for that host
  catalog.purgeHost('h1');
  assert.equal(catalog.peek('bots', 'pair-a', 'h1', 3, 'default', undefined, true), undefined);
});

test('SharedCatalog per-category fallback switch falls back cleanly without affecting other categories', async () => {
  const { session, calls } = makeSession({
    'bots.list': async () => ({ botsEnabled: true, bots: [{ id: 'b1', name: 'One', agent: 'codex' }] }),
    'status.get': async () => ({ runtimeId: 'rt-1', capabilities: ['bots.mobile.v1'] })
  });
  const catalog = new SharedCatalog();
  const rpc = new RuntimeRpc(session, { bytes: n => new Uint8Array(n) });
  rpc.bindCatalog(catalog, 'h1', 'id-1');

  // Both enabled: coalesced & cached
  await Promise.all([rpc.listBots(), rpc.listBots()]);
  await rpc.listBots();
  await Promise.all([rpc.readHostCapabilities(), rpc.readHostCapabilities()]);
  await rpc.readHostCapabilities();
  assert.equal(calls.filter(c => c.method === 'bots.list').length, 1);
  assert.equal(calls.filter(c => c.method === 'status.get').length, 1);

  // Disable ONLY 'bots': bots.list falls back to direct unshared RPC, hostCapabilities stays shared!
  catalog.setCategoryEnabled('bots', false);
  assert.equal(catalog.isCategoryEnabled('bots'), false);
  assert.equal(catalog.isCategoryEnabled('hostCapabilities'), true);
  await Promise.all([rpc.listBots(), rpc.listBots()]);
  await rpc.readHostCapabilities();
  assert.equal(calls.filter(c => c.method === 'bots.list').length, 3);
  assert.equal(calls.filter(c => c.method === 'status.get').length, 1);

  // Direct rpc.status() still performs a fresh check sequentially (preserving attachment runtime verification)
  // while joining concurrent in-flight status() calls in the same epoch.
  await Promise.all([rpc.status(), rpc.status()]);
  assert.equal(calls.filter(c => c.method === 'status.get').length, 2);

  // Re-enable 'bots': coalescing resumes cleanly
  catalog.setCategoryEnabled('bots', true);
  await Promise.all([rpc.listBots(), rpc.listBots()]);
  assert.equal(calls.filter(c => c.method === 'bots.list').length, 4);
});

test('RuntimeRpc coalesces concurrent listBots, preserves botDefaults side-effect, retries on error, and fences mutations', async () => {
  let failOnce = true;
  let botsVersion = 1;
  const slowRead = Promise.withResolvers();
  let holdSlow = false;
  const { session, calls } = makeSession({
    'bots.list': async () => {
      if (failOnce) {
        failOnce = false;
        throw new Error('transient');
      }
      if (holdSlow) {
        holdSlow = false;
        return await slowRead.promise;
      }
      return {
        botsEnabled: true,
        bots: [{ id: 'b1', name: 'Bot v' + botsVersion, agent: 'codex', folderWorkspaceId: 'f1' }]
      };
    },
    'bots.update': async () => {
      botsVersion = 2;
      return { bot: { id: 'b1', name: 'Bot v2', agent: 'claude', folderWorkspaceId: 'f1' } };
    },
    'bots.session.start': async () => ({ sessionId: 's-1' })
  });
  const rpc = new RuntimeRpc(session, { bytes: n => new Uint8Array(n) });

  // Failed in-flight read releases lock so next read retries
  await assert.rejects(Promise.all([rpc.listBots(), rpc.listBots()]), /transient/);
  assert.equal(calls.filter(c => c.method === 'bots.list').length, 1);

  // 5 concurrent reads coalesce into 1 RPC and populate botDefaults for startBotConversation
  const results = await Promise.all([rpc.listBots(), rpc.listBots(), rpc.listBots(), rpc.listBots(), rpc.listBots()]);
  assert.equal(calls.filter(c => c.method === 'bots.list').length, 2);
  assert.equal(results.every(r => r.bots[0].name === 'Bot v1'), true);
  const started = await rpc.startBotConversation('b1');
  assert.equal(started.agent, 'codex', 'listBots side-effect must still populate botDefaults');

  // Pre-mutation in-flight read cannot poison post-mutation read
  holdSlow = true;
  const preMutation = rpc.listBots(true);
  await flush();
  await rpc.updateBot('b1', { name: 'Bot v2' });
  slowRead.resolve({ botsEnabled: true, bots: [{ id: 'b1', name: 'Stale v1', agent: 'codex' }] });
  await assert.rejects(preMutation, { code: 'disconnected' });
  const afterMutation = await rpc.listBots();
  assert.equal(afterMutation.bots[0].name, 'Bot v2', 'post-mutation read must never receive stale pre-mutation listing');
});

test('RuntimeRpc.subscribeTabs multiplexes same-worktree observers with zero duplicate streams and replays latest snapshot', async () => {
  const { session, calls, subs } = makeSession({
    'session.tabs.list': async params => ({
      worktree: params.worktree, publicationEpoch: 'pub-1', snapshotVersion: 1,
      tabs: [{ id: 't1', type: 'agent-session', title: 'Chat', isActive: true }]
    })
  });
  const rpc = new RuntimeRpc(session, { bytes: n => new Uint8Array(n) });

  const eventsA = [];
  const eventsB = [];
  const subA = rpc.subscribeTabs('id:wt-1', event => eventsA.push(event));
  assert.equal(calls.filter(c => c.method === 'session.tabs.subscribe').length, 1);

  // Emit confirmed snapshot on the single underlying stream
  subs[0].onEvent({
    type: 'snapshot', worktree: 'id:wt-1', publicationEpoch: 'pub-1', snapshotVersion: 2,
    tabs: [{ id: 't1', type: 'agent-session', title: 'Chat', isActive: true }]
  });
  assert.equal(eventsA.length, 1);

  // Second observer joins same worktree: ZERO duplicate subscribe RPC, immediate snapshot replay!
  const subB = rpc.subscribeTabs('id:wt-1', event => eventsB.push(event));
  assert.equal(calls.filter(c => c.method === 'session.tabs.subscribe').length, 1);
  assert.equal(eventsB.length, 1);
  assert.equal(eventsB[0].snapshotVersion, 2);

  // listTabs uses the active stream's confirmed snapshot without extra RPC when !force
  const listed = await rpc.listTabs('id:wt-1');
  assert.equal(listed.snapshotVersion, 2);
  assert.equal(calls.filter(c => c.method === 'session.tabs.list').length, 0);

  // Unsubscribing first observer keeps stream alive for second observer
  await subA.unsubscribe();
  assert.equal(subs[0].unsubscribed, false);
  subs[0].onEvent({
    type: 'updated', worktree: 'id:wt-1', publicationEpoch: 'pub-1', snapshotVersion: 3,
    tabs: [{ id: 't1', type: 'agent-session', title: 'Chat', isActive: true }]
  });
  assert.equal(eventsA.length, 1);
  assert.equal(eventsB.length, 2);

  // Last observer unsubscribing closes underlying stream
  await subB.unsubscribe();
  assert.equal(subs[0].unsubscribed, true);

  // Fallback switch disables tab multiplexing
  rpc.setCatalogCategoryEnabled('tabSnapshot', false);
  const f1 = rpc.subscribeTabs('id:wt-1', () => {});
  const f2 = rpc.subscribeTabs('id:wt-1', () => {});
  assert.equal(calls.filter(c => c.method === 'session.tabs.subscribe').length, 3);
  await f1.unsubscribe();
  await f2.unsubscribe();
});

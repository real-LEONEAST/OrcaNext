import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import {
  PreloadCoordinator, MAX_PREFETCH_INFLIGHT, MAX_RELAY_INFLIGHT, MAX_LAN_INFLIGHT,
  MAX_PREFETCH_QUEUE, MAX_IDLE_BURST, WINDOW_MS, MAX_WINDOW_BYTES, FAILURE_COOLDOWN_MS,
  MAX_RAM_ENTRIES, MAX_RAM_BYTES
} from '../entry/src/main/ets/app/PreloadCoordinator.ets';
import { HostSession, ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RpcConnection } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { HostEventRouter } from '../entry/src/main/ets/app/HostEventRouter.ets';
import { SharedCatalog } from '../entry/src/main/ets/app/SharedCatalog.ets';

const identity = {
  pairingScope: 'secret-scope', hostId: 'secret-host', rpcInstanceId: 'rpc-1', connectionEpoch: 1,
  dataGen: 0, privacyGen: 0
};
const allowed = {
  foreground: true, visible: true, privacyAccepted: true, unlocked: true, snapshotsEnabled: true,
  hostPaired: true, hostStablyConnected: true, hostProbing: false, hostFastDialing: false,
  hostBackingOff: false, hostRateLimited: false
};
const key = (id, category = 'directories') => ({
  ...identity, category, resource: 'secret-resource', canonicalParams: JSON.stringify(['secret-filter', id])
});
const reply = (value = 'secret-preview', bytes = 64) => ({ projection: value, bytes });

function rig(options = {}) {
  const calls = [];
  const live = { ...identity, ...allowed, transport: 'lan' };
  // The fixture can exercise both limits in one service without opening sockets.
  const snapshot = k => ({ ...k, ...live, transport: k.resource === 'via-relay' ? 'relay' : live.transport });
  const c = new PreloadCoordinator(snapshot, { enabled: true, ...options });
  const request = (id, changes = {}) => ({
    key: key(id), upperBoundBytes: 128, freshMs: 5000,
    fetch: valid => {
      const deferred = Promise.withResolvers();
      calls.push({ id, valid, ...deferred });
      return deferred.promise;
    },
    ...changes
  });
  const batch = (start, count) => Array.from({ length: count }, (_, i) => request(start + i));
  return { c, calls, live, request, batch };
}

test('every gate fails closed, detaches queued and issued tickets, even for a brief transition', async () => {
  for (const flag of Object.keys(allowed)) {
    const { c, calls, live, request } = rig();
    const a = request(1);
    c.enqueueIdle([a, request(2)]);
    assert.equal(c.stats().queued, 1);
    live[flag] = !allowed[flag];
    c.refreshGate();
    assert.equal(c.stats().queued, 0, flag);
    assert.equal(c.enqueueIdle([request(3)]), 0, flag);
    assert.equal(c.stats().inFlight, 1);
    live[flag] = allowed[flag];
    assert.equal(calls[0].valid(), false, flag);
    calls[0].resolve(reply());
    await flush();
    assert.equal(c.peekFresh(a.key), undefined, flag);
    assert.equal(calls.length, 1, flag);
    assert.equal(c.stats().inFlight, 0);
  }
});

test('opt-in and independent category switches retire old tickets across disable/enable', async () => {
  for (const category of ['all', 'directories', 'avatars', 'chatTail']) {
    const { c, calls, request } = rig({ enabled: false });
    const group = category === 'all' ? 'directories' : category;
    const a = request(1, { key: key(1, group) });
    const b = request(2, { key: key(2, group) });
    const toggle = value => {
      if (category === 'all') c.enabled = value;
      else c.setCategoryEnabled(category, value);
    };
    assert.equal(c.enqueueIdle([a]), 0);
    c.enabled = true;
    c.enqueueIdle([a, b]);
    toggle(false);
    assert.equal(c.stats().queued, 0);
    assert.equal(c.enqueueIdle([a]), 0);
    toggle(true);
    c.enqueueIdle([a]);
    assert.equal(calls.length, 1, 'retired request still occupies its actual slot');
    calls[0].resolve(reply('old'));
    await flush();
    assert.equal(calls.length, 2);
    const ticket = c.notifyUserInteraction(a.key);
    calls[1].resolve(reply('new'));
    await ticket.ready;
    assert.equal(ticket.adopt(), 'new');
    toggle(false);
    toggle(true);
    assert.equal(ticket.adopt(), undefined);
    assert.equal(c.stats().ramEntries, 0);
  }
  const { c, request, calls } = rig({ directories: false });
  assert.equal(c.enqueueIdle([request(1), request(2, { key: key(2, 'avatars') })]), 1);
  assert.equal(calls[0].id, 2);
  calls[0].resolve(reply());
  await flush();
});

test('same key joins one Promise, a queued foreground hit takes priority and a miss never waits', async () => {
  const { c, request, calls } = rig();
  const a = request(1);
  c.enqueueIdle([a, request(1)]);
  const first = c.notifyUserInteraction(key(1));
  const second = c.notifyUserInteraction(key(1));
  assert.equal(first.ready, second.ready);
  assert.equal(calls.length, 1);
  c.enqueueIdle([request(2), request(3)]);
  const promoted = c.notifyUserInteraction(key(3));
  assert.deepEqual(calls.map(row => row.id), [1, 3]);
  assert.equal(c.stats().queued, 0);
  assert.equal(c.stats().inFlight, 1);
  c.enqueueIdle([request(4), request(5)]);
  assert.equal(c.notifyUserInteraction(key(6)), undefined);
  assert.equal(c.stats().queued, 0);
  c.enqueueIdle([request(7)]);
  calls[1].resolve(reply('{"turns":["ok"]}'));
  await promoted.ready;
  assert.equal(calls.length, 2, 'user read does not release the old low-priority slot');
  const own = JSON.parse(promoted.adopt());
  own.turns.push('edited');
  assert.deepEqual(JSON.parse(c.peekFresh(key(3))).turns, ['ok']);
  calls[0].resolve(reply());
  await first.ready;
  assert.equal(first.adopt(), second.adopt());
  assert.equal(calls[2].id, 7);
  calls[2].resolve(reply());
  await flush();
  assert.equal(c.stats().foregroundJoins, 3);
  assert.equal(c.stats().coalesced, 1);
  const stats = c.stats();
  assert.ok(Object.values(stats).every(Number.isFinite));
  assert.doesNotMatch(JSON.stringify(stats), /secret|rpc-1/);
  stats.queued = 100;
  assert.equal(c.stats().queued, 0);
});

test('Relay 1, LAN default 1 or opt-in 2 and global 2 are real occupied slots across cancellation', async () => {
  assert.deepEqual([MAX_RELAY_INFLIGHT, MAX_LAN_INFLIGHT, MAX_PREFETCH_INFLIGHT], [1, 1, 2]);
  for (const lanInflight of [1, 2]) {
    const { c, request, calls } = rig({ lanInflight });
    const relay = id => request(id, { key: { ...key(id), resource: 'via-relay' } });
    c.enqueueIdle([request(1), request(2), relay(3), relay(4)]);
    assert.equal(calls.length, 2);
    assert.deepEqual([c.stats().lan, c.stats().relay], [lanInflight, 2 - lanInflight]);
    c.freezeAndCancelQueued();
    c.enqueueIdle([relay(5), relay(6), request(7)]);
    assert.equal(calls.length, 2);
    calls[0].resolve(reply());
    await flush();
    assert.equal(calls[2].id, lanInflight === 1 ? 7 : 5);
    assert.equal(c.stats().inFlight, 2);
    assert.equal(c.stats().relay, 1);
    c.notifyUserInteraction();
    calls[1].reject(new Error('transport timeout'));
    calls[2].resolve(reply());
    await flush();
    assert.equal(c.stats().inFlight, 0);
    assert.equal(c.stats().failures, 0, 'canceled failure is silent');
  }
});

test('one round adds at most six, queue retains twelve with higher priorities first and stable ties', async () => {
  assert.deepEqual([MAX_PREFETCH_QUEUE, MAX_IDLE_BURST], [12, 6]);
  const { c, request, batch, calls } = rig();
  assert.equal(c.enqueueIdle(batch(0, 9)), 6);
  assert.equal(c.enqueueIdle(batch(10, 6)), 6);
  assert.equal(c.enqueueIdle(batch(20, 6)), 1);
  assert.equal(c.stats().queued, 12);
  assert.equal(c.enqueueIdle([request(22, { priority: 5 }), request(23, { priority: 5 })]), 2);
  assert.equal(c.stats().queued, 12);
  for (let i = 0; i < 13; i++) {
    calls[i].resolve(reply());
    await flush();
  }
  assert.deepEqual(calls.map(row => row.id), [0, 22, 23, 1, 2, 3, 4, 5, 10, 11, 12, 13, 14]);
  assert.equal(c.stats().queued, 0);
});

test('rolling 512 KiB stop, reserved bytes, unknown sizes, oversize replies and stale settlements', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10000 });
  assert.deepEqual([WINDOW_MS, MAX_WINDOW_BYTES], [2000, 512 * 1024]);
  const { c, request, calls } = rig({ lanInflight: 2 });
  for (const upperBoundBytes of [undefined, NaN, 0, -1, MAX_WINDOW_BYTES + 1]) {
    assert.equal(c.enqueueIdle([request(0, { upperBoundBytes })]), 0);
  }
  const full = id => request(id, { upperBoundBytes: MAX_WINDOW_BYTES });
  c.enqueueIdle([full(1), request(2)]);
  assert.equal(c.stats().reservedBytes, MAX_WINDOW_BYTES);
  t.mock.timers.tick(WINDOW_MS + 100);
  assert.equal(calls.length, 1);
  c.clear();
  c.enqueueIdle([full(3), request(4)]);
  assert.equal(calls.length, 1);
  calls[0].resolve(reply('old', MAX_WINDOW_BYTES + 1));
  await flush();
  assert.equal(c.stats().ramEntries, 0);
  assert.equal(c.stats().windowBytes, MAX_WINDOW_BYTES + 1);
  t.mock.timers.tick(WINDOW_MS - 1);
  assert.equal(calls.length, 1);
  t.mock.timers.tick(1);
  assert.equal(calls.length, 2);
  calls[1].resolve(reply('ok', MAX_WINDOW_BYTES));
  await flush();
  t.mock.timers.tick(WINDOW_MS);
  assert.equal(calls.length, 3);
  calls[2].resolve({ projection: 'ok' });
  await flush();
  assert.equal(c.stats().windowBytes, 128, 'missing measurement charges the reservation');
});

test('staggered completions age separately and no budget timer revives a frozen queue', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10000 });
  const { c, request, calls } = rig({ lanInflight: 2 });
  const half = MAX_WINDOW_BYTES / 2;
  const large = id => request(id, { upperBoundBytes: half });
  c.enqueueIdle([large(1), large(2), large(3), large(4)]);
  calls[0].resolve(reply('one', half));
  await flush();
  t.mock.timers.tick(900);
  calls[1].resolve(reply('two', half));
  await flush();
  t.mock.timers.tick(1100);
  assert.equal(calls.length, 3);
  assert.equal(c.stats().windowBytes, half);
  c.enabled = false;
  t.mock.timers.tick(900);
  calls[2].resolve(reply());
  await flush();
  assert.equal(calls.length, 3);
  assert.equal(c.stats().ramEntries, 0);
});

test('silent failure cooldown, longer server retry deadline, host limit and throwing snapshot', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10000 });
  const { c, request, calls, live } = rig();
  assert.equal(FAILURE_COOLDOWN_MS, 30000);
  c.enqueueIdle([request(1)]);
  calls[0].reject(new Error('secret failure'));
  await flush();
  assert.equal(c.stats().failures, 1);
  t.mock.timers.tick(FAILURE_COOLDOWN_MS - 1);
  assert.equal(c.enqueueIdle([request(1)]), 0);
  t.mock.timers.tick(1);
  assert.equal(c.enqueueIdle([request(1)]), 1);
  calls[1].resolve({ retryNotBeforeMs: Date.now() + 90000 });
  await flush();
  t.mock.timers.tick(89999);
  assert.equal(c.enqueueIdle([request(1)]), 0);
  t.mock.timers.tick(1);
  assert.equal(c.enqueueIdle([request(1, { fetch() { throw new Error('secret'); } })]), 1);
  assert.equal(c.stats().failures, 3);
  live.retryNotBeforeMs = Date.now() + 100;
  assert.equal(c.enqueueIdle([request(2)]), 0);
  t.mock.timers.tick(100);
  c.enqueueIdle([request(2)]);
  calls[2].resolve(reply());
  await flush();
  assert.equal(c.peekFresh(key(2)), 'secret-preview');
  c.enqueueIdle([request(3)]);
  calls[3].reject(Object.assign(new Error('retry later'), { retryNotBeforeMs: Date.now() + 60000 }));
  await flush();
  t.mock.timers.tick(59000);
  assert.equal(c.enqueueIdle([request(3)]), 0);
  const broken = new PreloadCoordinator(() => { throw new Error('unavailable'); }, { enabled: true });
  assert.equal(broken.enqueueIdle([request(3)]), 0);
  assert.equal(calls.length, 4);
});

test('blank identities never dial and every component of the composite key fences a late reply', async () => {
  for (const missing of ['pairingScope', 'hostId', 'rpcInstanceId']) {
    const { c, live, request } = rig();
    live[missing] = ' ';
    assert.equal(c.enqueueIdle([request(1, { key: { ...key(1), [missing]: ' ' } })]), 0);
  }
  const changes = { pairingScope: 'other', hostId: 'other', rpcInstanceId: 'rpc-2',
    connectionEpoch: 2, dataGen: 1, privacyGen: 1, resource: 'other', canonicalParams: '[]' };
  for (const [field, value] of Object.entries(changes)) {
    const { c, calls, request, live } = rig();
    c.enqueueIdle([request(1)]);
    const ticket = c.notifyUserInteraction(key(1));
    live[field] = value;
    calls[0].resolve(reply());
    await ticket.ready;
    assert.equal(c.stats().ramEntries, 0, field);
    delete live[field];
    assert.equal(ticket.adopt(), undefined, field);
    assert.equal(c.peekFresh(key(1)), undefined);
  }
});

test('gate and generation are checked before dispatch, before publish, and at foreground adoption', async () => {
  const { c, request, calls, live } = rig();
  c.enqueueIdle([request(1), request(2)]);
  live.connectionEpoch++;
  calls[0].resolve(reply());
  await flush();
  assert.equal(calls.length, 1);
  assert.equal(c.stats().queued, 0);
  live.connectionEpoch--;
  c.enqueueIdle([request(3)]);
  const ticket = c.notifyUserInteraction(key(3));
  calls[1].resolve(reply());
  await ticket.ready;
  assert.equal(c.stats().ramEntries, 1);
  live.privacyGen++;
  assert.equal(ticket.adopt(), undefined);
  live.privacyGen--;
  assert.equal(ticket.adopt(), undefined);
  c.enqueueIdle([request(3)]);
  calls[2].resolve(reply('replacement'));
  await flush();
  assert.equal(ticket.adopt(), undefined, 'old consumer cannot take a different publication');
  assert.equal(c.notifyUserInteraction(key(3)).adopt(), 'replacement');

  let returning = false;
  let checks = 0;
  const changing = new PreloadCoordinator(k => {
    if (returning && ++checks === 2) live.unlocked = false;
    return { ...k, ...live };
  }, { enabled: true });
  changing.enqueueIdle([request(4)]);
  returning = true;
  calls[3].resolve(reply());
  await flush();
  assert.equal(checks, 2);
  assert.equal(changing.stats().ramEntries, 0);
});

test('LRU limits count and bytes, TTL is from success, low memory clears queued and late data', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10000 });
  assert.deepEqual([MAX_RAM_ENTRIES, MAX_RAM_BYTES], [16, 2 * 1024 * 1024]);
  const { c, request, calls } = rig();
  const put = async (id, value) => {
    c.enqueueIdle([request(id)]);
    calls.at(-1).resolve(reply(value));
    await flush();
  };
  for (let n = 0; n < MAX_RAM_ENTRIES; n++) await put(n, String(n));
  assert.equal(c.peekFresh(key(0)), '0');
  await put(16, '16');
  assert.equal(c.stats().ramEntries, 16);
  assert.equal(c.stats().evictions, 1);
  assert.equal(c.peekFresh(key(1)), undefined);
  c.clear();
  assert.equal(c.stats().ramBytes, 0);
  const large = '字'.repeat(540000);
  await put(20, large);
  await put(21, large);
  assert.equal(c.stats().ramEntries, 1);
  assert.ok(c.stats().ramBytes <= MAX_RAM_BYTES);
  assert.equal(c.peekFresh(key(20)), undefined);
  await put(22, 'x'.repeat(MAX_RAM_BYTES / 2 + 1));
  assert.equal(c.peekFresh(key(22)), undefined);
  assert.ok(c.peekFresh(key(21)));
  t.mock.timers.tick(5000);
  assert.equal(c.peekFresh(key(21)), undefined);
  await put(23, 'kept');
  c.enqueueIdle([request(24), request(25)]);
  c.onLowMemory();
  assert.deepEqual([c.stats().ramBytes, c.stats().ramEntries, c.stats().queued], [0, 0, 0]);
  calls.at(-1).resolve(reply());
  await flush();
  assert.equal(c.stats().ramEntries, 0);
});

test('HostSession getters follow the existing foreground, network, fast dial, retry and disconnect states', t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10000 });
  const probes = [];
  const session = new HostSession({}, () => assert.fail('unexpected dial'), {}, {});
  session.current = ConnectionState.Connected;
  session.authenticatedEpoch = 3;
  session.connection = {
    isOpen: true, transportType: 'lan', cancelProbe() {}, close() {},
    probe(_params, _timeout, done) { probes.push(done); }
  };
  session.enableReconnect('test');
  assert.equal(session.isStablyConnected, true);
  assert.equal(session.isProbing, false);
  session.onBackground();
  assert.equal(session.isStablyConnected, false);
  session.onForeground();
  assert.equal(session.isProbing, true);
  assert.equal(session.isStablyConnected, false);
  probes.shift()();
  assert.equal(session.isProbing, false);
  assert.equal(session.isStablyConnected, true);
  session.onNetworkChanged(true);
  assert.equal(session.isProbing, true);
  probes.shift()();
  session.attempt = { fast: true, canceled: false };
  assert.equal(session.isFastDialing, true);
  assert.equal(session.isStablyConnected, false);
  session.attempt = undefined;
  session.retryNotBefore = Date.now() + 500;
  assert.equal(session.isRateLimited, true);
  assert.equal(session.isStablyConnected, false);
  t.mock.timers.tick(500);
  assert.equal(session.isRateLimited, false);
  session.armRetry(1000, false);
  assert.equal(session.isBackingOff, true);
  assert.equal(session.isStablyConnected, false);
  session.stopRetry();
  assert.equal(session.isBackingOff, false);
  assert.equal(session.isStablyConnected, true);
  session.onNetworkChanged(false);
  assert.equal(session.isStablyConnected, false);
  session.disconnect();
  assert.equal(session.isStablyConnected, false);
  for (const name of ['isStablyConnected', 'isProbing', 'isFastDialing', 'isBackingOff', 'isRateLimited']) {
    assert.equal(Object.getOwnPropertyDescriptor(HostSession.prototype, name).set, undefined);
  }
});

test('periodic probe is busy only after the timer fires, until RpcConnection finishes it', t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 10000 });
  const session = new HostSession({}, () => assert.fail('unexpected dial'), {}, {});
  const connection = Object.create(RpcConnection.prototype);
  const getter = Object.getOwnPropertyDescriptor(RpcConnection.prototype, 'isProbing');
  assert.equal(getter.set, undefined);
  const probeReads = t.mock.getter(RpcConnection.prototype, 'isProbing');
  connection.transport = { type: 'lan' };
  connection.phase = 'open';
  let finish;
  connection.start = (method, params, _stream, _timeout, done) => {
    assert.equal(method, 'status.get');
    assert.equal(params.probe, true);
    finish = done;
    return 'probe';
  };
  session.current = ConnectionState.Connected;
  session.authenticatedEpoch = 4;
  session.connection = connection;
  session.enableReconnect('test');
  t.mock.timers.tick(14999);
  assert.equal(connection.isProbing, false);
  assert.equal(session.isProbing, false);
  t.mock.timers.tick(1);
  assert.equal(connection.isProbing, true);
  const reads = probeReads.mock.callCount();
  assert.equal(session.isProbing, true);
  assert.equal(probeReads.mock.callCount(), reads + 1);
  assert.equal(session.isStablyConnected, false);
  finish();
  assert.equal(connection.isProbing, false);
  assert.equal(session.isProbing, false);
  assert.equal(session.isStablyConnected, true);
  session.onBackground();
});

test('HostEventRouter invalidates immediately while hidden, including hosts without slots, and unregisters', async () => {
  const { c, request, calls } = rig();
  const host = identity.hostId;
  const seen = [];
  const router = new HostEventRouter(() => assert.fail('unexpected hidden dispatch'));
  router.setVisible(false);
  router.observeInvalidation(() => { throw new Error('optional observer'); });
  const stop = router.observeInvalidation((id, reason) => {
    seen.push([id, reason]);
    c.invalidateHost(id);
  });
  c.enqueueIdle([request(1), request(2)]);
  router.dropHost('other-host');
  assert.equal(c.stats().queued, 1);
  router.dropHost(host);
  assert.equal(c.stats().queued, 0);
  calls[0].resolve(reply());
  await flush();
  assert.equal(c.stats().ramEntries, 0);
  router.invalidate(host, 'pairing');
  router.beginRefresh(host, 1);
  router.beginRefresh(host, 2);
  router.onStreamGap(host, 2, 3);
  router.onChange({ hostId: host, epoch: 3, version: 4, catalog: true, agentListChanged: true });
  router.invalidate(host, 'deleted');
  router.invalidate(undefined, 'clear');
  assert.deepEqual(seen.map(row => row[1]), ['removed', 'removed', 'pairing', 'epoch', 'gap', 'changed',
    'epoch', 'deleted', 'clear']);
  stop();
  router.dropHost(host);
  router.stop();
  assert.equal(seen.length, 9);
});

test('SharedCatalog guarded reads reject superseded network, shared and cache-hit values', async () => {
  let now = 1000;
  const catalog = new SharedCatalog(() => now);
  const q = { hostId: 'h', identity: 'pair', category: 'bots', scope: 'all', epoch: 1 };
  const deferred = Promise.withResolvers();
  const old = catalog.readFresh(q, () => deferred.promise);
  const joined = catalog.readFresh(q, () => assert.fail('unexpected duplicate'));
  const normal = catalog.read(q, () => assert.fail('unexpected duplicate'));
  const valid = catalog.guard(q);
  catalog.markStale('h', 'bots');
  assert.equal(valid(), false);
  deferred.resolve({ items: ['obsolete'] });
  await Promise.all([old, joined, normal].map(p => assert.rejects(p, { code: 'disconnected' })));
  assert.equal(catalog.peekFresh(q), undefined);
  await catalog.readFresh(q, async () => ({ items: ['fresh'] }));
  assert.equal(catalog.peekFresh({ ...q, currentIdentity: () => 'other' }), undefined);
  assert.equal(catalog.peekFresh({ ...q, currentEpoch: () => 2 }), undefined);
  assert.equal(catalog.peekFresh({ ...q, freshMs: 0 }), undefined);
  assert.equal(catalog.peekFresh({ ...q, force: true }), undefined);
  const hit = catalog.readFresh(q, () => assert.fail('expected fresh hit'));
  catalog.markStale('h');
  await assert.rejects(hit, { code: 'disconnected' });
  catalog.seed('bots', 'pair', 'h', 1, 'all', { items: ['current'] });
  const copy = catalog.peekFresh(q, value => structuredClone(value));
  copy.items.push('mutated');
  assert.deepEqual(catalog.peekFresh(q).items, ['current']);
  now += 30000;
  assert.equal(catalog.peekFresh(q), undefined);
  catalog.seed('tabSnapshot', 'pair', 'h', 1, 'all', {});
  assert.equal(catalog.peekFresh({ ...q, category: 'tabSnapshot', freshMs: 999 }), undefined);
});

test('a normal reader gets only the reconciled replacement, an exact preview ticket stays invalid', async () => {
  const catalog = new SharedCatalog();
  const q = { hostId: 'h', identity: 'pair', category: 'bots', scope: 'all', epoch: 1 };
  const deferred = Promise.withResolvers();
  const original = catalog.read(q, () => deferred.promise);
  const strict = catalog.readFresh(q, () => assert.fail('unexpected duplicate'));
  catalog.markStale('h');
  await catalog.read(q, async () => ({ name: 'replacement' }));
  deferred.resolve({ name: 'obsolete' });
  assert.deepEqual(await original, { name: 'replacement' });
  await assert.rejects(strict, { code: 'disconnected' });
});

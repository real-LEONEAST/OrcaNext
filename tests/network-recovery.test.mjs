import assert from 'node:assert/strict';
import { setImmediate as flush } from 'node:timers/promises';
import test from 'node:test';
import { DefaultNetworkMonitor } from '../entry/src/main/ets/transport/DefaultNetworkMonitor.ets';
import { RecoveryTrigger } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { connection } from './platform/websocket.mjs';

const wifi = { id: 17, bearers: [1] };
const cell = { id: 21, bearers: [0] };
const offline = { id: 0, bearers: [] };

function setup(t, initial = wifi) {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1000 });
  const source = {
    watches: 0, stops: 0, reads: 0, snapshot: initial,
    watch(signal, fail) {
      this.watches++;
      this.signal = signal;
      this.fail = fail;
      return () => { this.stops++; };
    },
    async read() {
      this.reads++;
      return await this.snapshot;
    },
    async next(value, lost) {
      this.snapshot = value;
      this.signal(lost);
      await flush();
    }
  };
  const monitor = new DefaultNetworkMonitor(source);
  const events = [];
  monitor.start((...event) => events.push(event));
  t.after(() => monitor.stop());
  const tick = ms => t.mock.timers.tick(ms);
  return { source, monitor, tick, events };
}

test('default snapshot is a baseline, bearer order and stale lost are ignored, first event starts timing', async t => {
  const { source, monitor, tick, events } = setup(t, { id: 17, bearers: [1, 4] });
  await flush();
  monitor.start(() => assert.fail('duplicate registration'));
  await source.next({ id: 17, bearers: [4, 1] });
  tick(500);
  assert.equal(source.watches, 1);
  assert.deepEqual(events, []);
  await source.next(cell);
  tick(100);
  await source.next(cell);
  await source.next(offline, wifi.id);
  tick(149);
  assert.deepEqual(events, []);
  tick(1);
  assert.deepEqual(events, [[true, RecoveryTrigger.WifiToCell, 1500]]);
  await source.next({ ...wifi, id: cell.id });
  tick(150);
  assert.equal(events[1][1], RecoveryTrigger.CellToWifi);
  await source.next({ ...wifi, id: 99 });
  tick(150);
  assert.equal(events[2][1], RecoveryTrigger.Network);
  monitor.stop();
  monitor.stop();
  source.signal();
  tick(1000);
  assert.equal(source.stops, 1);
  assert.equal(events.length, 3);
});

test('older queries and callbacks after disposal cannot pause or replace the current default', async t => {
  const { source, monitor, tick, events } = setup(t);
  await flush();
  const late = Promise.withResolvers();
  await source.next(late.promise);
  await source.next(cell);
  late.resolve(offline);
  await flush();
  tick(150);
  assert.equal(monitor.available, true);
  assert.equal(events.length, 1);
  const last = Promise.withResolvers();
  await source.next(last.promise);
  monitor.stop();
  last.resolve(offline);
  await flush();
  tick(500);
  assert.equal(events.length, 1);
});

test('no network pauses once, recovery coalesces and registration or query failure releases the pause', async t => {
  const { monitor, events, source, tick } = setup(t, offline);
  await flush();
  assert.equal(monitor.available, false);
  await source.next(offline);
  await source.next(wifi);
  await source.next(cell);
  tick(150);
  assert.deepEqual(events, [[false], [true, RecoveryTrigger.Available, 1000]]);
  await source.next(offline, cell.id);
  await source.next(Promise.reject(new Error('native details')));
  assert.equal(monitor.available, true);
  assert.deepEqual(events.slice(-2), [[false], [true, RecoveryTrigger.Available]]);
  assert.equal(source.stops, 1);
  const broken = new DefaultNetworkMonitor({ watch() { throw new Error('permission'); } });
  broken.start(() => assert.fail('unexpected dial'));
  assert.equal(broken.available, true);
});

test('platform registration and disposal are single-shot; only managed sessions see network changes', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 123 });
  const listeners = new Map();
  const observed = [];
  let registered = 0;
  let stopped = 0;
  let current = wifi;
  t.mock.method(connection, 'createNetConnection', () => ({
    register(done) { registered++; done(); },
    unregister(done) { stopped++; done(); },
    on(name, callback) { listeners.set(name, callback); }
  }));
  t.mock.method(connection, 'getDefaultNet', async () => ({ netId: current.id }));
  t.mock.method(connection, 'getNetCapabilities', async () => ({ bearerTypes: current.bearers }));
  const service = new OrcaClientService({ list: () => [] }, {}, {}, () => assert.fail('no new connections'));
  const stub = { onNetworkChanged(value, cause) { observed.push([value, cause]); }, disconnect() {}, settled() {} };
  service.connections.set('managed', { session: stub });
  service.connections.set('retired', { session: stub });
  service.disconnectHost('retired');
  service.operations.set('pairing', { incoming: { ...stub, onNetworkChanged: () => assert.fail('pairing') } });
  await service.connectSavedHosts();
  await service.connectSavedHosts();
  await flush();
  assert.equal(registered, 1);
  current = cell;
  listeners.get('netLost')({ netId: wifi.id });
  listeners.get('netAvailable')({ netId: cell.id });
  listeners.get('netCapabilitiesChange')();
  await flush();
  t.mock.timers.tick(150);
  assert.deepEqual(observed, [[true, RecoveryTrigger.WifiToCell]]);
  service.disconnectAll();
  service.disconnectAll();
  assert.equal(stopped, 1);
  listeners.get('netUnavailable')();
  assert.equal(observed.length, 1);
});

test('a pending background snapshot merges into the next foreground probe; an intervening background cancels it', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 500 });
  const pending = Promise.withResolvers();
  const source = {
    snapshot: wifi,
    async read() { return await this.snapshot; },
    watch(signal) { this.signal = signal; return () => {}; }
  };
  const monitor = new DefaultNetworkMonitor(source);
  const client = new OrcaClientService({}, {}, {}, () => assert.fail('dial'), undefined, undefined, monitor);
  t.after(() => client.disconnectAll());
  const seen = [];
  client.connections.set('saved', { session: {
    disconnect() {}, settled() {}, onBackground() {},
    onNetworkChanged(online, trigger) { seen.push([online, trigger]); },
    onForeground() { seen.push('probe'); }
  } });
  await flush();
  client.onBackground();
  source.snapshot = pending.promise;
  source.signal();
  client.onForeground();
  client.onBackground();
  client.onForeground();
  assert.deepEqual(seen, []);
  pending.resolve(cell);
  await flush();
  t.mock.timers.tick(150);
  assert.deepEqual(seen, [[true, RecoveryTrigger.WifiToCell], 'probe']);
});

test('a stuck network query falls back instead of indefinitely blocking saved sessions', async t => {
  const { monitor, source, tick } = setup(t, new Promise(() => {}));
  const ready = monitor.reading;
  assert.ok(ready);
  tick(1000);
  await ready;
  assert.equal(source.stops, 1);
  assert.equal(monitor.available, true);
});

test('active detail probes first and releases other hosts after the tail starts or a bounded fallback', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 });
  const source = { async read() { return wifi; }, watch() { return () => {}; } };
  const client = new OrcaClientService({}, {}, {}, () => assert.fail('dial'), undefined, undefined,
    new DefaultNetworkMonitor(source));
  t.after(() => client.disconnectAll());
  const calls = [];
  for (const id of ['other', 'active', 'manual']) client.connections.set(id, { session: {
    disconnect() {}, settled() {}, onBackground() {}, onNetworkChanged() {}, onForeground() { calls.push(id); }
  } });
  await flush();
  client.manual.add('manual');
  client.setForegroundTarget('active');
  client.onBackground();
  client.onForeground();
  client.onForeground();
  assert.deepEqual(calls, ['active']);
  client.chatRequested('other');
  assert.deepEqual(calls, ['active']);
  client.chatRequested('active');
  assert.deepEqual(calls, ['active', 'other']);
  client.onBackground();
  client.onForeground();
  client.onBackground();
  t.mock.timers.tick(1000);
  assert.deepEqual(calls, ['active', 'other', 'active']);
  client.onForeground();
  t.mock.timers.tick(750);
  assert.deepEqual(calls.slice(-2), ['active', 'other']);
  assert.equal(client.delayingRefresh, false);
});

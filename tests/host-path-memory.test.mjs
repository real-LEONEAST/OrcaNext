import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import { HostPathMemory } from '../entry/src/main/ets/transport/HostPathMemory.ets';
import { DefaultNetworkMonitor } from '../entry/src/main/ets/transport/DefaultNetworkMonitor.ets';
import { PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { endpointVersion } from '../entry/src/main/ets/storage/HostStores.ets';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { connection } from './platform/websocket.mjs';
import { preferences, resetPreferences } from './platform/storage.mjs';

const scope = { hostId: 'a', endpointVersion: 'v1', networkClass: 'wifi' };
const unknown = { first: 'direct', delayMs: 200 };
const direct = { first: 'direct', delayMs: 400 };
const relay = { first: 'relay', delayMs: 200 };

test('only scoped successes survive restart, with minute precision and a hard 24 hour expiry', () => {
  let now = 60000;
  const paths = new HostPathMemory([], undefined, () => now);
  assert.deepEqual(paths.order(scope), unknown);
  paths.remember(scope, 'direct', true);
  for (const different of [{ networkClass: 'cellular' }, { endpointVersion: 'v2' }, { hostId: 'b' }]) {
    assert.deepEqual(paths.order({ ...scope, ...different }), unknown);
  }
  now += 12345;
  paths.remember({ ...scope, networkClass: 'cellular' }, 'relay', true);
  const saved = paths.snapshot();
  assert.equal(saved.length, 2);
  assert.equal(saved[1].at, 60000);
  saved[0].ssid = 'sensitive';
  const reopened = new HostPathMemory([null, ...saved, { ...saved[0], at: now + 60000 }], undefined, () => now);
  assert.equal(reopened.snapshot().length, 2);
  assert.ok(!JSON.stringify(reopened.snapshot()).includes('sensitive'));
  now = 60000 + 86400000 - 1;
  assert.deepEqual(reopened.order(scope), direct);
  assert.deepEqual(reopened.order({ ...scope, networkClass: 'cellular' }), relay);
  now++;
  assert.deepEqual(reopened.order(scope), unknown);
  assert.deepEqual(reopened.snapshot(), []);
  now = 0;
  assert.deepEqual(new HostPathMemory(saved, undefined, () => now).snapshot(), []);
});

test('a failure influences only the next 60 seconds in memory, without suppressing either path', () => {
  let now = 300050;
  const paths = new HostPathMemory([], undefined, () => now);
  paths.remember(scope, 'direct', true);
  paths.remember(scope, 'direct', false);
  now += 59999;
  assert.deepEqual(paths.order(scope), relay);
  assert.deepEqual(new HostPathMemory(paths.snapshot(), undefined, () => now).order(scope), direct);
  now++;
  assert.deepEqual(paths.order(scope), direct);
  paths.remember(scope, 'relay', true);
  paths.remember(scope, 'relay', false);
  assert.deepEqual(paths.order(scope), unknown);
  paths.remember(scope, 'relay', true);
  assert.deepEqual(paths.order(scope), relay);
  paths.remember({ ...scope, hostId: 'b' }, 'direct', true);
  paths.clear('a');
  assert.equal(paths.snapshot().length, 1);
  paths.clear();
  assert.deepEqual(paths.snapshot(), []);
});

test('the monitor exposes only four bearer classes and changing Wi-Fi clears both kinds of hint', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  connection.NetBearType.BEARER_ETHERNET = 3;
  t.after(() => { delete connection.NetBearType.BEARER_ETHERNET; });
  const source = {
    next: { id: 28123, bearers: [1] },
    async read() { return this.next; },
    watch(signal) { this.signal = signal; return () => {}; }
  };
  const monitor = new DefaultNetworkMonitor(source);
  const paths = new HostPathMemory();
  const service = new OrcaClientService({ pathMemory: paths }, {}, {}, () => assert.fail(), undefined, undefined, monitor);
  t.after(() => service.disconnectAll());
  await flush();
  assert.equal(monitor.networkClass, 'wifi');
  paths.remember(scope, 'direct', true);
  paths.remember(scope, 'direct', false);
  for (const [type, label] of [[1, 'wifi'], [0, 'cellular'], [3, 'ethernet'],
    [99, 'unknown']]) {
    source.next = { id: source.next.id + 1, bearers: [type] };
    source.signal();
    await flush();
    t.mock.timers.tick(150);
    assert.equal(monitor.networkClass, label);
    assert.deepEqual(paths.order(scope), unknown);
  }
});

test('catalog round trip removes addresses, keys and network handles from hints and retires old endpoint versions', async () => {
  resetPreferences();
  const store = await PreferencesHostStore.open({});
  const host = { profile: { hostId: 'a', name: 'private name', e2eeVersion: 2, publicKeyB64: 'private key',
    endpoint: 'ws://192.0.2.11:6768' }, credentialSlot: 'secret slot' };
  await store.put(host);
  const version = endpointVersion(host);
  const current = { ...scope, endpointVersion: version };
  store.pathMemory.remember({ ...current, id: 28123, SSID: 'my-network' }, 'direct', true);
  await flush();
  const prefs = await preferences.getPreferences({}, 'orca-hosts');
  const rows = JSON.parse(await prefs.get('catalog')).paths;
  assert.equal(rows.length, 1);
  assert.deepEqual(Object.keys(rows[0]).sort(), ['at', 'endpointVersion', 'hostId', 'networkClass', 'path']);
  assert.doesNotMatch(JSON.stringify(rows), /private|secret|192\.0\.2|my-network|SSID|netId|ws:/);
  const reopened = await PreferencesHostStore.open({});
  assert.deepEqual(reopened.pathMemory.order(current), direct);
  for (const patch of [{ endpoint: 'ws://192.0.2.12:6768' }, { publicKeyB64: 'different' }]) {
    const changed = { ...host, profile: { ...host.profile, ...patch } };
    assert.notEqual(endpointVersion(changed), version);
    await reopened.put(changed);
    assert.deepEqual(reopened.pathMemory.snapshot(), []);
    await reopened.put(host);
    reopened.pathMemory.remember(current, 'relay', true);
  }
  await reopened.remove('a');
  assert.deepEqual((await PreferencesHostStore.open({})).pathMemory.snapshot(), []);
});

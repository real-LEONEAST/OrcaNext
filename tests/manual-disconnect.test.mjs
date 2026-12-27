import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { snapshots } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { endpointVersion } from '../entry/src/main/ets/storage/HostStores.ets';
import { preferences, resetPreferences } from './platform/storage.mjs';

const row = id => ({ profile: { hostId: id, name: 'host', e2eeVersion: 2, publicKeyB64: 'test-' + id,
  endpoint: 'ws://desktop.invalid:6768' }, credentialSlot: id });

async function fixture(t) {
  resetPreferences();
  const store = await PreferencesHostStore.open({});
  for (const id of ['a', 'b']) await store.put(row(id));
  const reads = [];
  const credentials = {
    async get(id) {
      const saved = (await PreferencesHostStore.open({})).list().find(item => item.profile.hostId === id);
      reads.push([id, saved.manualDisconnect]);
      return 'paired';
    },
    async remove() {}, async removeRelay() {}
  };
  const open = async () => {
    const client = new OrcaClientService(await PreferencesHostStore.open({}), credentials, {}, () => assert.fail('offline'),
      undefined, undefined, { available: false, start() {}, stop() {}, flush() {} });
    t.after(() => client.disconnectAll());
    return client;
  };
  return { open, reads, credentials };
}

test('legacy profiles reconnect by default. Pausing A survives destruction and only B reads credentials on restart', async t => {
  const { open, reads } = await fixture(t);
  const first = await open();
  await first.connectSavedHosts();
  assert.deepEqual(reads, [['a', undefined], ['b', undefined]]);
  first.onBackground();
  first.onForeground();
  first.disconnectHost('a');
  assert.equal(first.getHostSnapshot('a').state, 'idle');
  await first.disconnectAll();
  reads.length = 0;
  const next = await open();
  await next.connectSavedHosts();
  assert.deepEqual(reads, [['b', undefined]]);
  next.onBackground();
  next.onForeground();
  assert.equal(next.getHostSnapshot('a').state, 'idle');
  await next.reconnectHost('a');
  assert.deepEqual(reads.at(-1), ['a', false]);
  await next.disconnectAll();
  reads.length = 0;
  await (await open()).connectSavedHosts();
  assert.deepEqual(reads, [['a', false], ['b', undefined]]);
});

test('opening in background waits to read credentials and respects a pause issued before foreground', async t => {
  const { open, reads } = await fixture(t);
  const client = await open();
  client.onBackground();
  await client.connectSavedHosts();
  assert.deepEqual(reads, []);
  await client.disconnectHost('a');
  client.onForeground();
  await flush();
  assert.deepEqual(reads, [['b', undefined]]);
  assert.equal(client.getHostSnapshot('a').state, 'idle');
});

test('immediate reconnect waits for the pause to flush, while a newer disconnect wins over a suspended write', async t => {
  const { open, reads } = await fixture(t);
  const client = await open();
  const gate = Promise.withResolvers();
  const put = client.hosts.put.bind(client.hosts);
  t.mock.method(client.hosts, 'put', async saved => {
    await gate.promise;
    await put(saved);
  });
  const pause = client.disconnectHost('a');
  const opening = client.connect('a');
  await flush();
  assert.deepEqual(reads, []);
  const latest = client.disconnectHost('a');
  gate.resolve();
  await assert.rejects(opening, { code: 'disconnected' });
  await Promise.all([pause, latest]);
  await client.connectSavedHosts();
  assert.deepEqual(reads, [['b', undefined]]);
  await client.connect('a');
  assert.deepEqual(reads.at(-1), ['a', false]);
});

test('removal clears the pause and both path hints, emitting cleanup only after catalog removal', async t => {
  const { open } = await fixture(t);
  const client = await open();
  const events = [];
  client.onHostRemoved = id => events.push([id, client.getHostSnapshot(id)]);
  const paths = client.hosts.pathMemory;
  const scope = { hostId: 'a', endpointVersion: endpointVersion(row('a')), networkClass: 'wifi' };
  paths.remember(scope, 'direct', true);
  paths.remember(scope, 'direct', false);
  await snapshots.write('a', 'home', { home: 'one' });
  await snapshots.write('b', 'home', { home: 'two' });
  await client.disconnectHost('a');
  await client.removeHost('a');
  await client.removeHost('a');
  assert.deepEqual(events, [['a', undefined]]);
  assert.equal(await snapshots.read('a', 'home'), undefined);
  assert.equal((await snapshots.read('b', 'home')).payload.home, 'two');
  assert.deepEqual(paths.snapshot(), []);
  assert.equal(paths.order(scope).first, 'direct');
  await client.hosts.put(row('a'));
  assert.equal((await PreferencesHostStore.open({})).list().find(item => item.profile.hostId === 'a').manualDisconnect,
    undefined);
});

test('catalog rejects a non-boolean pause instead of silently reconnecting', async () => {
  resetPreferences();
  const prefs = await preferences.getPreferences({}, 'orca-hosts');
  await prefs.put('catalog', JSON.stringify({ hosts: [{ ...row('a'), manualDisconnect: 'true' }], v2Keys: [] }));
  await assert.rejects(PreferencesHostStore.open({}), { reason: 'corrupt' });
});

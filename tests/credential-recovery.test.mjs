import assert from 'node:assert/strict';
import test from 'node:test';
import nacl from 'tweetnacl';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { ConnectionDiagnostics, DiagnosticChannel, DiagnosticPreference, DiagnosticStatus, connectionFault,
  setDiagnosticsRecording } from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import { pairingAttemptId, readPairingAttempt, savePairingAttempt } from '../entry/src/main/ets/session/PairingRecovery.ets';
import { RelaySession } from '../entry/src/main/ets/session/RelaySession.ets';
import { LocalStorageError } from '../entry/src/main/ets/storage/HostStores.ets';
import { AssetCredentialStore, PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { LanWebSocketTransport } from '../entry/src/main/ets/transport/LanWebSocketTransport.ets';
import { RelayError, relayCloseError } from '../entry/src/main/ets/transport/relay/RelayProtocol.ets';
import { faultMessage, friendlyError } from '../entry/src/main/ets/ui/models/Presentation.ets';
import { desktopSession } from './desktop-wire.mjs';
import { asset, preferences, resetPreferences } from './platform/storage.mjs';
import { webSocket } from './platform/websocket.mjs';

const sensitive = 'orca://pair?code=secret 192.0.2.12 private-key token /slot/123 message-body';
const route = { v: 1, e2eeFraming: 2, relayHostId: '0123456789abcdef', assignmentEpoch: 1,
  directorUrl: 'https://director.invalid', cellUrl: 'https://cell.invalid' };
const code = offer => Buffer.from(JSON.stringify(offer)).toString('base64url');
const native = code => Object.assign(new Error(sensitive), { code });
const secretRow = value => [new Map([[asset.Tag.SECRET, typeof value === 'string' ? Buffer.from(value) : value]])];
const hostId = 'a'.repeat(32);

async function fixture(t) {
  resetPreferences();
  const keys = nacl.box.keyPair();
  const offer = { v: 2, publicKeyB64: Buffer.from(keys.publicKey).toString('base64'),
    endpoint: 'ws://desktop.invalid:6768', deviceToken: 'synthetic-invite' };
  const store = await PreferencesHostStore.open({});
  const credentials = new AssetCredentialStore();
  const slot = Buffer.from(keys.publicKey).toString('hex').slice(0, 32);
  const profile = { hostId, name: 'fixture', endpoint: offer.endpoint, publicKeyB64: offer.publicKeyB64, e2eeVersion: 2 };
  const saved = { profile, credentialSlot: slot, pairingAttemptId: pairingAttemptId(offer) };
  const state = { dials: 0, auth: [], calls: [], closed: 0 };
  const network = { available: true, start() {}, stop() {}, flush() {} };
  function transport() {
    state.dials++;
    let peer, channel;
    return {
      type: 'lan',
      async connect(listener) {
        if (state.offline) throw native(2300007);
        peer = listener;
      },
      async send(frame) {
        const reply = value => queueMicrotask(() => peer.onFrame(value));
        if (!channel) {
          channel = desktopSession(JSON.parse(frame), keys);
          return reply(JSON.stringify(channel.ready));
        }
        const request = JSON.parse(channel.open(frame));
        if (request.type === 'e2ee_auth') {
          state.auth.push(request.deviceToken);
          if (state.cutAuth) return queueMicrotask(() => peer.onClose(4001, sensitive));
          return reply(channel.seal(state.reject ? { type: 'e2ee_error', error: { code: 'device_revoked' } }
            : channel.authenticated));
        }
        state.calls.push(request.method);
        reply(channel.seal({ id: request.id, ok: true, result: { runtimeId: 'desktop', machineName: 'fixture' } }));
      },
      async close() { state.closed++; }
    };
  }
  const client = new OrcaClientService(store, credentials, new SystemRandom(), transport, undefined, undefined, network);
  t.after(() => { client.disconnectAll(); setDiagnosticsRecording(false); });
  return { offer, store, credentials, saved, slot, client, state, network };
}

test('empty catalog and absent optional records stay empty without dialing or forcing recovery', async t => {
  const { client, state, credentials, slot } = await fixture(t);
  await client.connectSavedHosts();
  assert.deepEqual(client.listHostSnapshots(), []);
  assert.equal(state.dials, 0);
  assert.equal(await credentials.get(slot), undefined);
  assert.equal(await readPairingAttempt(credentials, slot), undefined);
  assert.equal(await credentials.getRelay(slot), undefined);
  const relay = new RelaySession(route, credentials, slot, new SystemRandom(), async () => {});
  await assert.rejects(relay.candidates(), { kind: 'credential' });
  await credentials.putRelay(slot, JSON.stringify({ v: 1, current: { token: 'x'.repeat(43), version: 1, expiresAt: 1 } }));
  await assert.rejects(relay.candidates(), { kind: 'credential' });
});

test('bad catalog syntax, type and structure never become a writable empty catalog', async () => {
  resetPreferences();
  const prefs = await preferences.getPreferences({}, 'orca-hosts');
  for (const raw of ['{', '', 123, 'null', '{}', '{"hosts":[]}', '{"hosts":[{}],"v2Keys":[]}',
    '{"hosts":[],"v2Keys":[false]}', '{"hosts":[],"v2Keys":[],"notificationCursors":[null]}']) {
    await prefs.put('catalog', raw);
    await assert.rejects(OrcaClientService.open({}), { source: 'catalog', stage: 'read', reason: 'corrupt' });
    assert.match(friendlyError(OrcaClientService.openFailure, ''), /电脑列表.*恢复/);
    assert.equal(await prefs.get('catalog'), raw);
  }
});

for (const [codeNumber, reason, action, message] of [
  [24000001, 'service', 'retry', /稍后重试/], [24000002, 'missing', 'pair', /重新配对/],
  [24000003, 'conflict', 'retry', /稍后重试/], [24000004, 'locked', 'unlock', /解锁/],
  [24000005, 'locked', 'unlock', /解锁/], [24000006, 'memory', 'retry', /内存不足.*稍后重试/],
  [24000007, 'corrupt', 'pair', /损坏.*重新配对/],
  ...Array.from({ length: 12 }, (_, i) => [24000008 + i, 'service', 'retry', /稍后重试/])
]) {
  test('saved primary asset ' + codeNumber + ' keeps the profile, slot and v2 latch with action ' + action, async t => {
    const { client, saved, store, credentials, slot, state } = await fixture(t);
    await store.latchV2(saved.profile.publicKeyB64);
    await store.put(saved);
    await credentials.put(slot, 'saved-token');
    const query = t.mock.method(asset, 'query', async () => { throw native(codeNumber); });
    setDiagnosticsRecording(true);
    await client.connectSavedHosts();
    for (let i = 0; i < 5; i++) { client.onBackground(); client.onForeground(); }
    const { state: status, fault, lastError } = client.getHostSnapshot(hostId);
    assert.equal(status, 'failed');
    assert.ok(lastError instanceof LocalStorageError);
    assert.equal(lastError.code, codeNumber);
    assert.equal(lastError.message.includes(sensitive), false);
    assert.deepEqual([fault.source, fault.phase, fault.reason, fault.nativeCode, fault.action],
      ['credential', 'read', reason, codeNumber, action]);
    assert.match(faultMessage(fault, ''), message);
    assert.doesNotMatch(faultMessage(fault, ''), /签名|换签/);
    assert.equal(query.mock.callCount(), 1);
    assert.equal(state.dials, 0);
    const report = client.diagnosticsFor(hostId).report(DiagnosticStatus.Failed, DiagnosticPreference.Auto);
    assert.ok(report.includes(String(codeNumber)));
    assert.ok(!report.includes(slot) && !report.includes(sensitive));
    query.mock.restore();
    assert.equal(await credentials.get(slot), 'saved-token');
    const reopened = await PreferencesHostStore.open({});
    assert.equal(reopened.version(saved.profile.publicKeyB64), 2);
    assert.deepEqual(reopened.list(), [saved]);
    await client.reconnectHost(hostId);
    assert.equal(client.getHostSnapshot(hostId).fault, undefined);
    assert.deepEqual(state.auth, ['saved-token']);
  });
}

test('uncommitted, malformed, empty, truncated, missing and invalid UTF-8 assets cannot start a session', async t => {
  const { client, store, saved, state } = await fixture(t);
  await store.put(saved);
  for (const [manifest, chunk, reason] of [
    ['-2', undefined, 'uncommitted'], ['1', undefined, 'fragment'], ['2', 'short', 'corrupt'],
    ['1', Buffer.from([255]), 'corrupt'], ['1', '', 'corrupt'], ['1', 9, 'corrupt'],
    ['1e0', undefined, 'corrupt'], ['0', undefined, 'corrupt'], ['193', undefined, 'corrupt'],
    [null, undefined, 'corrupt'], [false, undefined, 'corrupt']
  ]) {
    const mock = t.mock.method(asset, 'query', async query => {
      if (Buffer.from(query.get(asset.Tag.ALIAS)).toString().endsWith('/0')) {
        return manifest === null ? [] : secretRow(manifest);
      }
      if (chunk === undefined) throw native(24000002);
      return secretRow(chunk);
    });
    await client.connectSavedHosts();
    const { fault } = client.getHostSnapshot(hostId);
    assert.equal(fault.reason, reason);
    assert.equal(fault.action, 'pair');
    mock.mock.restore();
  }
  assert.equal(state.dials, 0);
  assert.deepEqual(store.list(), [saved]);
});

test('pairing journal and Relay read/write failures keep controlled asset codes and never include native text', async t => {
  const { credentials, slot } = await fixture(t);
  const relay = new RelaySession(route, credentials, slot, new SystemRandom(), async () => {});
  t.mock.method(asset, 'query', async () => { throw native(24000004); });
  t.mock.method(asset, 'add', async () => { throw native(24000006); });
  for (const [source, read, write] of [
    ['pairing', () => readPairingAttempt(credentials, slot), () => savePairingAttempt(credentials, slot, { v: 1 })],
    ['relay', () => relay.candidates(), () => credentials.putRelay(slot, '{}')]
  ]) {
    await assert.rejects(read(), { source, stage: 'read', reason: 'locked', code: 24000004 });
    await assert.rejects(write(), { source, stage: 'write', reason: 'memory', code: 24000006 });
  }
});

test('same offer with missing credentials cannot claim success or replay the invite', async t => {
  const { client, store, saved, offer, state } = await fixture(t);
  await store.put(saved);
  await client.connectSavedHosts();
  await assert.rejects(client.pair(code(offer)), error => {
    assert.equal(error.kind, 'used');
    assert.match(friendlyError(error, ''), /旧配对码已失效.*新配对码/);
    return true;
  });
  assert.equal(client.isConnected(saved.profile), false);
  assert.equal(state.dials, 0);
  assert.deepEqual(store.list(), [saved]);
  const replacement = await client.pair(code({ ...offer, deviceToken: 'new-token' }), '', undefined, hostId);
  assert.equal(replacement.hostId, hostId);
  assert.equal(client.isConnected(replacement), true);
  assert.deepEqual(state.auth, ['new-token']);
});

test('switching away from a corrupt recovery journal neither blocks new input nor deletes any slot', async t => {
  const { client, store, credentials, slot, saved, offer } = await fixture(t);
  await store.put(saved);
  await credentials.put(slot, 'primary');
  const next = { ...offer, deviceToken: 'another-invite' };
  await credentials.putPairing(pairingAttemptId(next), '{');
  await assert.rejects(client.pair(code(next)), { source: 'pairing', reason: 'corrupt' });
  assert.ok(await client.cancelPairing(code(next), hostId));
  assert.equal(await credentials.getPairing(pairingAttemptId(next)), '{');
  assert.equal(await credentials.get(slot), 'primary');
});

test('offline duplicate only succeeds after saved-token authentication, online duplicate is idempotent', async t => {
  const { client, store, credentials, slot, saved, offer, state, network } = await fixture(t);
  await store.put(saved);
  await credentials.put(slot, 'replacement-ticket');
  network.available = false;
  await client.connectSavedHosts();
  assert.equal(client.getHostSnapshot(hostId).state, 'reconnecting');
  await assert.rejects(client.pair(code(offer)), { code: 'disconnected' });
  assert.equal(state.dials, 0);
  client.disconnectHost(hostId);
  network.available = true;
  state.offline = true;
  await assert.rejects(client.pair(code(offer)), { code: 'connect', nativeCode: 2300007 });
  assert.equal(client.getHostSnapshot(hostId).fault.action, 'retry');
  client.disconnectHost(hostId);
  state.offline = false;
  const host = await client.pair(code(offer));
  assert.equal(client.isConnected(host), true);
  assert.equal(client.isConnected({ ...host, publicKeyB64: 'not the same key' }), false);
  assert.deepEqual(await client.pair(code(offer)), host);
  assert.equal(state.dials, 2);
  assert.deepEqual(state.auth, ['replacement-ticket']);
});

test('a background primary keychain miss cannot publish over a successful foreground read', async t => {
  const { client, store, credentials, slot, saved, state } = await fixture(t);
  await store.put(saved);
  await credentials.put(slot, 'primary');
  const late = Promise.withResolvers();
  const get = credentials.get.bind(credentials);
  const reads = t.mock.method(credentials, 'get', get);
  reads.mock.mockImplementationOnce(() => late.promise);
  const first = client.connectSavedHosts();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(reads.mock.callCount(), 1);
  client.onBackground();
  client.onForeground();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(client.getHostSnapshot(hostId).state, 'connected');
  late.reject(native(24000002));
  await first;
  assert.equal(client.getHostSnapshot(hostId).state, 'connected');
  assert.equal(client.getHostSnapshot(hostId).fault, undefined);
  assert.deepEqual(state.auth, ['primary']);
  assert.equal(await get(slot), 'primary');
});

test('encrypted revocation and unconfirmed interruption have separate actions and diagnostic codes', async t => {
  const { client, store, credentials, slot, saved, state, offer } = await fixture(t);
  await store.put(saved);
  await credentials.put(slot, 'saved');
  state.cutAuth = true;
  setDiagnosticsRecording(true);
  await assert.rejects(client.pair(code(offer)), { kind: 'auth_unconfirmed' });
  const log = client.diagnosticsFor(hostId);
  assert.equal(log.entries.at(-1).code, 'A02');
  assert.equal(log.entries.at(-1).nativeCode, 4001);
  assert.equal(client.getHostSnapshot(hostId).fault.action, 'retry');
  state.cutAuth = false;
  state.reject = true;
  await assert.rejects(client.pair(code(offer)), { kind: 'used' });
  assert.equal(log.entries.at(-1).code, 'A01');
  assert.equal(client.getHostSnapshot(hostId).fault.action, 'pair');
  assert.deepEqual(state.auth, ['saved', 'saved']);
  assert.equal(await credentials.get(slot), 'saved');
});

test('targeted re-pair refuses a different key and preserves the live host through both writes and a failed publish', async t => {
  const { client, store, credentials, state, offer } = await fixture(t);
  const host = await client.pair(code(offer));
  const original = store.list()[0];
  const oldRpc = client.rpcFor(host.hostId);
  const states = [];
  client.observeHosts(() => states.push(client.getHostSnapshot(host.hostId)?.state));
  const replacement = code({ ...offer, deviceToken: 'new-invite' });
  const other = code({ ...offer, publicKeyB64: Buffer.alloc(32, 7).toString('base64') });
  await assert.rejects(client.pair(other, '', undefined, host.hostId), error => {
    assert.equal(error.kind, 'different_host');
    assert.match(friendlyError(error, ''), /另一台电脑/);
    return true;
  });
  assert.equal(state.dials, 1);
  const save = store.put.bind(store);
  let writes = 0;
  t.mock.method(store, 'put', async value => {
    if (value.retiredCredentialSlots?.length) {
      assert.equal(client.rpcFor(host.hostId), oldRpc);
      assert.ok(client.isConnected(host));
      assert.equal(await credentials.get(original.credentialSlot), offer.deviceToken);
      assert.equal(await credentials.get(value.credentialSlot), 'new-invite');
      if (++writes === 1) throw native(777777);
    }
    await save(value);
  });
  await assert.rejects(client.pair(replacement, '', undefined, host.hostId), { source: 'catalog', stage: 'write' });
  assert.equal(store.list()[0].credentialSlot, original.credentialSlot);
  assert.equal(client.rpcFor(host.hostId), oldRpc);
  assert.ok(client.isConnected(host));
  const next = await client.pair(replacement, '', undefined, host.hostId);
  assert.equal(next.hostId, host.hostId);
  assert.equal(writes, 2);
  assert.equal(store.list().length, 1);
  assert.notEqual(client.rpcFor(host.hostId), oldRpc);
  assert.ok(states.every(state => state === 'connected'));
  assert.equal(await credentials.get(original.credentialSlot), undefined);
  assert.ok(client.isConnected(next));
});

test('forced Relay cannot silently become LAN when a replacement code lacks a Relay route', async t => {
  const { client, store, saved, state, offer } = await fixture(t);
  saved.profile.relay = route;
  saved.profile.transportPreference = 'relay';
  await store.put(saved);
  await assert.rejects(client.pair(code({ ...offer, deviceToken: 'fresh' }), '', undefined, hostId), { kind: 'credential' });
  assert.equal(state.dials, 0);
  assert.deepEqual(store.list(), [saved]);
});

for (const preference of ['lan', 'auto', 'relay']) {
  test(preference + ' saved path preserves only an authenticated direct socket when Relay JSON is corrupt', async t => {
    const { client, store, credentials, slot, saved, state } = await fixture(t);
    saved.profile.relay = route;
    saved.profile.transportPreference = preference;
    await store.put(saved);
    await credentials.put(slot, 'primary-token');
    await credentials.putRelay(slot, '{');
    setDiagnosticsRecording(true);
    await client.connectSavedHosts();
    const snapshot = client.getHostSnapshot(hostId);
    const direct = preference !== 'relay';
    assert.equal(snapshot.state, direct ? 'connected' : 'failed');
    assert.equal(snapshot.activeTransport, direct ? 'lan' : undefined);
    assert.equal(snapshot.fault.warning, direct);
    assert.equal(snapshot.fault.source, 'relay');
    assert.equal(snapshot.fault.reason, 'corrupt');
    assert.equal(snapshot.fault.action, 'pair');
    assert.match(faultMessage(snapshot.fault, ''), direct ? /中转待修复/ : /中转凭证/);
    assert.deepEqual(state.auth, direct ? ['primary-token'] : []);
    assert.equal(state.dials, direct ? 1 : 0);
    assert.ok(!state.calls.some(name => name.startsWith('pairing.')));
    assert.equal(await credentials.getRelay(slot), '{');
    assert.equal(await credentials.get(slot), 'primary-token');
    assert.ok(client.diagnosticsFor(hostId).entries.some(event =>
      event.channel === DiagnosticChannel.Relay && event.code === 'R08'));
  });
}

test('isolated asset read failures keep a usable LAN, recover cleanly and never mask write or first pairing failures', async t => {
  const { client, store, credentials, slot, saved, state } = await fixture(t);
  saved.profile.relay = route;
  saved.profile.transportPreference = 'lan';
  await store.put(saved);
  await credentials.put(slot, 'primary');
  const relay = new RelaySession(route, credentials, slot, new SystemRandom(), async () => {});
  const opened = { isOpen: true, transportType: 'lan' };
  const read = t.mock.method(credentials, 'getRelay', async () => { throw native(24000006); });
  await assert.rejects(relay.prepare(opened, undefined, undefined, true, true), { code: 24000006, stage: 'read' });
  await assert.rejects(relay.prepare({ ...opened, isOpen: false }, undefined, undefined, false, true),
    { code: 24000006, stage: 'read' });
  await client.connect(hostId);
  const fault = client.getHostSnapshot(hostId).fault;
  assert.equal(fault.warning, true);
  assert.equal(fault.action, 'retry');
  assert.match(faultMessage(fault, ''), /中转待修复.*内存不足/);
  await client.rpcFor(hostId).status();
  assert.ok(state.calls.includes('status.get'));
  read.mock.restore();
  await credentials.putRelay(slot, JSON.stringify({ v: 1, current: {
    version: 1, token: 'a'.repeat(43), expiresAt: Date.now() + 20 * 86400000 } }));
  await client.reconnectHost(hostId);
  assert.equal(client.getHostSnapshot(hostId).fault, undefined);
  await credentials.removeRelay(slot);
  t.mock.method(credentials, 'putRelay', async () => { throw native(24000008); });
  await assert.rejects(client.reconnectHost(hostId), { source: 'relay', stage: 'write', code: 24000008 });
  assert.equal(client.getHostSnapshot(hostId).state, 'failed');
  assert.equal(client.getHostSnapshot(hostId).fault.warning, false);
});

test('LAN native error survives transport and RPC without exposing a raw network exception', async t => {
  const { store, credentials, saved, slot } = await fixture(t);
  await store.put(saved);
  await credentials.put(slot, 'primary');
  t.mock.method(webSocket, 'createWebSocket', () => ({
    on() {}, off() {}, async close() {}, async connect() { throw native(2300060); }
  }));
  const client = new OrcaClientService(store, credentials, new SystemRandom(), url => new LanWebSocketTransport(url));
  t.after(() => client.disconnectAll());
  setDiagnosticsRecording(true);
  await assert.rejects(client.connect(hostId), { code: 'connect', nativeCode: 2300060 });
  const fault = client.getHostSnapshot(hostId).fault;
  assert.match(faultMessage(fault, ''), /安全连接/);
  const report = client.diagnosticsFor(hostId).report(DiagnosticStatus.Reconnecting, DiagnosticPreference.Auto);
  assert.match(report, /2300060/);
  assert.doesNotMatch(report, /192\.0|desktop\.invalid|secret|token|message-body/);
});

test('opt-in fault history and export accept only controlled sources, stages, reasons and codes', () => {
  const log = new ConnectionDiagnostics();
  const report = () => log.report(sensitive, sensitive, sensitive);
  const error = new LocalStorageError(sensitive, sensitive, sensitive, sensitive, 87654321);
  setDiagnosticsRecording(false);
  log.recordFailure(DiagnosticChannel.Lan, error, 0);
  assert.equal(log.entries.length, 0);
  setDiagnosticsRecording(true);
  for (const failure of [error, new Error(sensitive), new RpcError(sensitive, sensitive, { secret: sensitive }, true),
    new RelayError(sensitive, 0, 9876543), relayCloseError(4444, sensitive, sensitive),
    new LocalStorageError(sensitive, 'credential', 'read', 'memory', 24000006),
    relayCloseError(4401, 'resume', sensitive), relayCloseError(4404, 'resume', sensitive),
    relayCloseError(4429, 'resume', sensitive)]) {
    log.recordFailure(DiagnosticChannel.Relay, failure, Date.now());
    assert.ok(!JSON.stringify(connectionFault(failure)).includes(sensitive));
  }
  const copy = log.entries;
  copy[0].reason = sensitive;
  copy[0].nativeCode = 87654321;
  assert.doesNotMatch(report() + JSON.stringify(log.entries),
    /orca:\/\/|192\.0|private-key|secret|slot|token|message-body|87654321|9876543|4444|stack|message/);
  assert.match(report(), /credential\/read.*memory.*24000006/);
  for (const [code, nativeCode] of [['R08', 4401], ['R05', 4404], ['R09', 4429]]) {
    assert.ok(log.entries.some(event => event.code === code && event.nativeCode === nativeCode));
  }
  setDiagnosticsRecording(false);
});

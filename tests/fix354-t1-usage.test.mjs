import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import ts from 'typescript';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { usageProviders } from '../entry/src/main/ets/rpc/ChatCommands.ets';
import { ConnectionState, HostSession } from '../entry/src/main/ets/session/HostSession.ets';
import { ConnectionDiagnostics, diagnosticsRecording, setDiagnosticsRecording } from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { hostConnectionDisplay } from '../entry/src/main/ets/ui/models/Presentation.ets';

// Run the component's actual lifecycle and read methods without instantiating ArkUI.
function component(file, name, names, deps = {}) {
  const source = readFileSync(new URL('../entry/src/main/ets/ui/' + file + '.ets', import.meta.url), 'utf8')
    .split('export struct ' + name + ' {')[1].split('\n}')[0];
  const methods = names.map(method => {
    const found = source.match(new RegExp('^  (?:private )?(?:async )?' + method + '\\([^]*?^  }', 'm'));
    assert.ok(found, method);
    return found[0];
  });
  const js = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const scope = { usageProviders, diagnosticsRecording, pairingScope, hostConnectionDisplay, ConnectionState,
    localized: key => key, $r: key => key, friendlyError: (_e, fallback) => fallback,
    visibleConnectionError: () => '', t: (_key, fallback) => fallback, ...deps };
  return Function(...Object.keys(scope), js + '\nreturn Page;')(...Object.values(scope));
}

const lifecycle = ['aboutToAppear', 'aboutToDisappear', 'syncActivity'];
const Sheet = component('AccountUsageSheet', 'AccountUsageSheet', [...lifecycle, 'bindTarget', 'stopStream',
  'targetChanged', 'currentRequest', 'loadSummary', 'loadUsage', 'load', 'externalRefresh']);
const Root = component('AccountUsageSheet', 'AccountUsagePage', [...lifecycle, 'syncHost']);
const snapshot = updatedAt => ({ rateLimits: { codex: { provider: 'codex', updatedAt } } });
const reading = sheet => sheet.providers[0]?.readings[0].rateLimits?.updatedAt;
const fallback = { refreshUsage: false, refreshStaleUsage: false };

function fixture(t, capabilities = ['usage.analytics.v1']) {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1234 });
  setDiagnosticsRecording(true);
  const log = new ConnectionDiagnostics();
  const streams = [], calls = [], removed = [];
  const host = { profile: { hostId: 'a', publicKeyB64: 'secret-key' }, state: ConnectionState.Connected };
  const session = {
    state: ConnectionState.Connected, connectionEpoch: 1, activeTransport: 'lan',
    subscribe(method, _input, unsubscribe, params, emit, timeout, extend) {
      assert.equal(method, 'accounts.subscribe');
      assert.equal(unsubscribe, 'accounts.unsubscribe');
      assert.equal(extend, false);
      streams.push({ emit, timeout });
      return { async unsubscribe() { removed.push(params('local-id')); } };
    },
    async call(method, params) {
      calls.push({ method, params });
      if (method === 'status.get') return { capabilities };
      if (method === 'stats.summary') return { totalAgentsSpawned: 3 };
      if (method === 'agentSession.accountUsage') return { status: 'ok', rateLimits: { provider: 'codex' } };
      assert.equal(method, 'accounts.list');
      return session.result ?? snapshot(1);
    }
  };
  const rpc = new RuntimeRpc(session, {});
  const service = { rpcFor: () => rpc, diagnosticsFor: () => log, getHostSnapshot: () => host };
  const sheet = Object.assign(new Sheet(), { service, hostId: 'a', sessionId: '', active: true, areaVisible: true,
    foreground: true, locked: false, visible: false, onLoadingChange() {}, providers: [], request: 0, streamRevision: 0,
    streamUpdates: 0, targetIdentity: '' });
  t.after(() => { sheet.aboutToDisappear(); setDiagnosticsRecording(false); });
  const lists = () => calls.filter(c => c.method === 'accounts.list').map(c => c.params);
  return { session, service, host, rpc, log, sheet, streams, calls, removed, lists, tick: ms => t.mock.timers.tick(ms) };
}

test('ready snapshot uses cached capabilities, never lists or refreshes stale usage, manual refresh stays explicit', async t => {
  const { sheet, rpc, streams, calls, log, lists, tick } = fixture(t);
  await rpc.readHostCapabilities();
  calls.length = 0;
  sheet.aboutToAppear();
  await flush();
  assert.equal(streams.length, 1);
  assert.equal(sheet.loading, true);
  assert.deepEqual(calls.map(c => c.method), ['stats.summary']);
  assert.equal(sheet.summary.agentsStarted, 3);
  streams[0].emit({ type: 'ready', subscriptionId: 'id', snapshot: snapshot(2) });
  await flush();
  tick(35001);
  assert.deepEqual(lists(), []);
  assert.equal(reading(sheet), 2);
  assert.equal(sheet.loading, false);
  assert.deepEqual(log.timeline.map(row => row.step), ['订阅用量', '用量首帧']);
  sheet.refreshToken = 1;
  sheet.externalRefresh();
  streams[0].emit({ type: 'snapshot', snapshot: snapshot(3) });
  await flush();
  assert.deepEqual(lists(), [{ refreshUsage: true, refreshStaleUsage: false }]);
  assert.equal(reading(sheet), 3);
});

test('a slow capability miss cannot hold the refresh spinner or start a summary after leaving', async t => {
  const { sheet, streams, rpc, calls } = fixture(t);
  const caps = Promise.withResolvers();
  rpc.readHostCapabilities = () => caps.promise;
  sheet.aboutToAppear();
  streams[0].emit({ type: 'ready', subscriptionId: 'id', snapshot: snapshot(5) });
  await flush();
  assert.equal(reading(sheet), 5);
  assert.equal(sheet.loading, false);
  sheet.aboutToDisappear();
  caps.resolve({ capabilities: ['usage.analytics.v1'] });
  await flush();
  assert.deepEqual(calls, []);
});

test('unknown method, error, end and synchronous refusal trigger one passive read per binding', async t => {
  const { session, sheet, streams, calls, lists, log, tick } = fixture(t, []);
  for (const code of ['method_not_found', 'failed', 'end', 'throw']) {
    if (code === 'throw') session.subscribe = () => { throw new Error('unsupported'); };
    sheet.aboutToAppear();
    const emit = streams.at(-1).emit;
    if (code === 'end') emit({ type: 'end' });
    else if (code !== 'throw') emit(undefined, new RpcError(code, 'private', {}, true));
    emit({ type: 'end' });
    await flush();
    tick(35001);
    assert.equal(sheet.loading, false);
    assert.equal(reading(sheet), 1);
    sheet.aboutToDisappear();
  }
  assert.deepEqual(lists(), Array(4).fill(fallback));
  assert.equal(calls.some(c => c.method === 'stats.summary'), false);
  assert.ok(log.timeline.some(row => row.step === '不支持订阅，回退读取'));
});

test('ready without a snapshot times out once, late stream data wins over the pending fallback', async t => {
  const { sheet, session, streams, log, lists, tick } = fixture(t);
  const slow = Promise.withResolvers();
  session.activeTransport = 'relay';
  session.result = slow.promise;
  sheet.aboutToAppear();
  streams[0].emit({ type: 'ready', subscriptionId: 'server' });
  tick(34999);
  await flush();
  assert.deepEqual(lists(), []);
  tick(1);
  await flush();
  assert.deepEqual(lists(), [fallback]);
  streams[0].emit({ type: 'snapshot', snapshot: snapshot(7) });
  slow.resolve(snapshot(2));
  await flush();
  assert.equal(reading(sheet), 7);
  assert.deepEqual(log.timeline.map(row => row.step), ['订阅用量', '首帧超时，回退读取', '用量首帧']);
});

test('passive list joins only an in-flight read on the same RPC epoch, never a manual refresh', async t => {
  const { rpc, session, lists } = fixture(t);
  const read = Promise.withResolvers();
  session.result = read.promise;
  const a = rpc.hostUsage(false), b = rpc.hostUsage(false), manual = rpc.hostUsage(true);
  session.connectionEpoch++;
  const c = rpc.hostUsage(false);
  assert.deepEqual(lists(), [fallback, { refreshUsage: true, refreshStaleUsage: false }, fallback]);
  read.resolve(snapshot(2));
  await Promise.all([a, b, manual, c]);
  await rpc.hostUsage(false);
  assert.equal(lists().length, 4);
});

test('hidden, inactive, locked and background instances release watchers and keep only same-pairing rows', async t => {
  const { sheet, streams, removed, host, tick, lists } = fixture(t);
  sheet.areaVisible = false;
  sheet.aboutToAppear();
  assert.equal(streams.length, 0);
  sheet.areaVisible = true;
  sheet.syncActivity();
  for (const field of ['active', 'areaVisible', 'foreground', 'locked']) {
    const id = streams.length.toString();
    const old = streams.at(-1);
    old.emit({ type: 'ready', subscriptionId: id, snapshot: snapshot(8) });
    sheet[field] = !sheet[field];
    sheet.syncActivity();
    sheet.syncActivity();
    assert.deepEqual(removed.at(-1), { subscriptionId: id });
    sheet[field] = !sheet[field];
    sheet.syncActivity();
    old.emit({ type: 'snapshot', snapshot: snapshot(9) });
    assert.equal(reading(sheet), 8);
  }
  assert.equal(streams.length, 5);
  const closing = streams.at(-1);
  sheet.aboutToDisappear();
  closing.emit({ type: 'ready', subscriptionId: 'late', snapshot: snapshot(10) });
  assert.deepEqual(removed.at(-1), { subscriptionId: 'late' });
  tick(40000);
  await flush();
  assert.deepEqual(lists(), []);
  host.profile.publicKeyB64 = 're-paired';
  sheet.aboutToAppear();
  assert.equal(sheet.providers.length, 0);
});

test('an early leave cannot re-register the retired watcher on a replacement connection', async () => {
  const session = new HostSession({}, () => assert.fail(), {}, {});
  Object.assign(session, { current: ConnectionState.Connected, authenticatedEpoch: 3,
    connection: { isOpen: true, transportType: 'lan', subscribe: () => 'pending' } });
  const watch = new RuntimeRpc(session, {}).subscribeUsage(() => assert.fail());
  await watch.unsubscribe();
  assert.equal(await watch.firstSnapshot, 'closed');
  session.clearStreamIds();
  assert.equal(session.streams.size, 0);
});

test('session usage never opens a host watcher or lists accounts', async t => {
  const { sheet, calls, streams, lists } = fixture(t);
  sheet.sessionId = 'conversation';
  sheet.aboutToAppear();
  await flush();
  assert.equal(sheet.reading.provider, 'codex');
  assert.equal(streams.length, 0);
  assert.deepEqual(lists(), []);
  assert.ok(calls.some(c => c.method === 'agentSession.accountUsage'));
});

test('entering from activity records an already-reconnecting host before any usage read', t => {
  const { service, host, log, streams, calls } = fixture(t);
  let stopped = 0;
  service.observeHosts = callback => { callback(); return () => stopped++; };
  host.state = ConnectionState.Reconnecting;
  const root = Object.assign(new Root(), { hostId: 'a', service, fromActivity: true, areaVisible: true,
    foreground: true, active: true, watching: false });
  root.aboutToAppear();
  assert.equal(root.state, ConnectionState.Reconnecting);
  assert.equal(log.timeline[0].step, '动态进入用量');
  assert.equal(log.timeline[0].phase, 'reconnecting');
  assert.deepEqual([calls.length, streams.length], [0, 0]);
  root.active = false;
  root.syncActivity();
  root.aboutToDisappear();
  assert.equal(stopped, 1);
});

const Automations = component('AutomationsPage', 'AutomationsPage', ['hostChanged', 'loadAllRuns', 'rpc']);
test('automation history never continues on a different host or overwrites a newer run or its spinner', async () => {
  for (const change of ['host', 'epoch', 'revision', 'rejected']) {
    const old = Promise.withResolvers(), next = Promise.withResolvers(), calls = [];
    const page = Object.assign(new Automations(), {
      hostId: 'a', epoch: 4, revision: 5, visible: true, online: true, allRuns: [], syncHost() {},
      filteredAutomations: () => [{ id: 'old' }, { id: 'must-not-run' }],
      service: { rpcFor: host => ({ automations: { runs(id) {
        calls.push([host, id]);
        return host === 'a' ? old.promise : next.promise;
      } } }) }
    });
    const pending = page.loadAllRuns();
    let newer;
    if (change === 'host') {
      page.hostId = 'b';
      page.hostChanged();
      page.epoch = 6;
      page.filteredAutomations = () => [{ id: 'new' }];
      newer = page.loadAllRuns();
    } else if (change === 'epoch') page.epoch++;
    else page.revision++;
    if (change === 'rejected') old.reject(new Error('retired'));
    else old.resolve({ runs: [{ id: 'stale' }] });
    await pending;
    assert.deepEqual(page.allRuns, []);
    assert.deepEqual(calls, change === 'host' ? [['a', 'old'], ['b', 'new']] : [['a', 'old']]);
    if (newer) {
      assert.equal(page.runsLoading, true);
      next.resolve({ runs: [{ id: 'current' }] });
      await newer;
      assert.deepEqual(page.allRuns, [{ id: 'current' }]);
      assert.equal(page.runsLoading, false);
    }
  }
});

test('manual refresh keeps newer hostUsage reply after stale stream push and surfaces errors', async t => {
  const { sheet, session, streams } = fixture(t);
  const delayed = Promise.withResolvers();
  sheet.aboutToAppear();
  streams[0].emit({ type: 'ready', subscriptionId: 'id', snapshot: snapshot(10) });
  await flush();
  assert.equal(reading(sheet), 10);

  session.result = delayed.promise;
  sheet.refreshToken = 1;
  sheet.externalRefresh();
  streams[0].emit({ type: 'snapshot', snapshot: snapshot(10) });
  delayed.resolve(snapshot(25));
  await flush();
  assert.equal(reading(sheet), 25);

  session.result = Promise.reject(new RpcError('timeout', 'late'));
  sheet.refreshToken = 2;
  sheet.externalRefresh();
  await flush();
  assert.equal(sheet.problem, 'app.string.aux_usage_read_failed');
  assert.equal(reading(sheet), 25);
});

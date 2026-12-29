import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import {
  ConnectionDiagnostics, DiagnosticChannel, DiagnosticCode, DiagnosticPreference, DiagnosticStage, DiagnosticStatus,
  DIAGNOSTIC_LIMIT, setDiagnosticsRecording
} from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import { ConnectionState, HostSession } from '../entry/src/main/ets/session/HostSession.ets';
import { RecoveryTrigger } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
import { RpcConnection, RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RelayError } from '../entry/src/main/ets/transport/relay/RelayProtocol.ets';
import { CONNECTION_BANNER_DELAY_MS, shouldDelayConnectionBanner } from '../entry/src/main/ets/ui/models/Presentation.ets';

const privateData = 'private-name ws://192.0.2.4:8080/private-path?token=private-token /private/body';
const report = log => log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto);

// Keep the real session, send queue, timers and transport callbacks. No network or device is used.
async function socket(t, type = 'lan', enabled = true) {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1000 });
  setDiagnosticsRecording(enabled);
  const log = new ConnectionDiagnostics();
  const dispatched = [], atClose = [];
  let listener;
  const transport = {
    type, relayHostId: type === 'relay' ? 'AbCdEf0123_-xyZ9' : undefined,
    async connect(callbacks) { listener = callbacks; },
    async send(frame) { dispatched.push(JSON.parse(frame)); },
    async close() { atClose.push(log.timeline.at(-1)); }
  };
  const session = new HostSession({ endpoint: privateData, deviceToken: privateData,
    publicKeyB64: Buffer.alloc(32, 3).toString('base64'), preference: type }, () => transport,
    { version: () => 2 }, { bytes: n => new Uint8Array(n).fill(6) }, log);
  t.mock.method(RpcConnection.prototype, 'open', async function () {
    await this.openTransport();
    this.phase = 'open';
    this.channel = { sealText: text => text, openText: text => text, destroy() {} };
  });
  const conn = await session.open({ check() {} }, transport, 2);
  Object.assign(session, { automatic: true, current: ConnectionState.Connected, connection: conn });
  t.after(() => { session.disconnect(); setDiagnosticsRecording(false); });
  const receive = message => listener.onFrame(JSON.stringify(message));
  return { session, conn, log, listener, dispatched, atClose, receive, tick: ms => t.mock.timers.tick(ms) };
}

test('queue delay and last valid inbound are bucketed before the 4s foreground close, keepalives do not count', async t => {
  const { session, conn, log, dispatched, atClose, receive, tick } = await socket(t);
  const read = conn.call('status.get');
  await flush();
  receive({ id: dispatched[0].id, ok: true, result: {} });
  await read;
  const wait = Promise.withResolvers();
  conn.outgoing = wait.promise;
  session.onForeground();
  tick(650);
  assert.equal(dispatched.length, 1);
  wait.resolve();
  await flush();
  assert.equal(dispatched.length, 2);
  assert.equal(log.timeline.at(-1).step, '探测发出');
  assert.equal(log.timeline.at(-1).queue, '500–999ms');
  tick(3349);
  receive({ _keepalive: true });
  receive({ id: 'expired', ok: true });
  assert.equal(conn.isOpen, true);
  tick(1);
  assert.equal(conn.isOpen, false);
  assert.equal(atClose[0].step, '探测超时');
  assert.equal(atClose[0].queue, '500–999ms');
  assert.equal(atClose[0].inbound, '4–8s');
  assert.equal(log.timeline.some(e => e.step === '传输关闭'), false);
  assert.doesNotMatch(report(log), /private|192\.0\.2/);
});

test('a queued probe can expire before dispatch without emitting a fake send', async t => {
  const { session, conn, dispatched, atClose, tick } = await socket(t);
  const wait = Promise.withResolvers();
  conn.outgoing = wait.promise;
  session.probe(conn, false);
  tick(7999);
  assert.equal(conn.isOpen, true);
  tick(1);
  wait.resolve();
  await flush();
  assert.deepEqual(dispatched, []);
  assert.equal(atClose[0].queue, '未发出');
  assert.equal(atClose[0].step, '探测超时');
});

test('an authenticated negative probe response is distinguished from timeout before close, without its code or body', async t => {
  const { session, dispatched, atClose, log, receive } = await socket(t);
  session.onForeground();
  await flush();
  receive({ id: dispatched[0].id, ok: false, error: { code: 'timeout', message: privateData, data: privateData } });
  assert.equal(atClose[0].step, '探测收到错误回复');
  assert.equal(atClose[0].inbound, '<50ms');
  assert.doesNotMatch(JSON.stringify(log.timeline) + report(log), /private|192\.0\.2|token|timeout/);
});

for (const code of [1009, 4429, 4444]) {
  test('Relay onError before onClose preserves only allowlisted transport codes ' + code, async t => {
    const { log, listener } = await socket(t, 'relay');
    listener.onError(new RelayError(code === 4429 ? 'rate_limit' : 'connect', 0, code));
    listener.onClose(code, privateData);
    const row = log.timeline.at(-1);
    assert.equal(row.step, code === 1009 ? '传输关闭，消息过大' : '传输关闭');
    assert.equal(row.channel, DiagnosticChannel.Relay);
    assert.equal(row.closeCode, code === 4444 ? undefined : code);
    assert.doesNotMatch(report(log), /private|4444|token/);
  });
}

for (const win of [true, false]) {
  test('the 500 ms speculative dial records ' + (win ? 'replacement' : 'cancellation') + ' without changing the probe policy', async t => {
    const { session, log, dispatched, receive, tick } = await socket(t, 'relay');
    session.target.relay = { async settled() {} };
    session.relayBasis = {};
    const gate = Promise.withResolvers();
    session.selectPath = async attempt => {
      attempt.route = DiagnosticChannel.Relay;
      attempt.connection = { isOpen: true, transportType: 'relay', cancelProbe() {}, close() {} };
      await gate.promise;
    };
    const steps = () => log.timeline.map(row => row.step).filter(step => step.startsWith('快拨'));
    session.onForeground();
    await flush();
    tick(499);
    assert.deepEqual(steps(), []);
    tick(1);
    assert.deepEqual(steps(), ['快拨开始']);
    assert.equal(session.state, ConnectionState.Connected);
    if (!win) receive({ id: dispatched[0].id, ok: true, result: {} });
    gate.resolve();
    await flush();
    assert.deepEqual(steps(), ['快拨开始', win ? '快拨胜出' : '快拨取消']);
    assert.equal(session.state, ConnectionState.Connected);
  });
}

test('opt-in is bounded, rejects arbitrary labels, clears history and live clocks immediately and never replays on re-enable', async t => {
  const { session, conn, log, receive, dispatched } = await socket(t, 'lan', false);
  session.onForeground();
  await flush();
  receive({ id: dispatched[0].id, ok: true });
  assert.deepEqual(log.timeline, []);
  assert.deepEqual(log.entries, []);
  setDiagnosticsRecording(true);
  log.fastDial(privateData, DiagnosticChannel.Lan);
  log.fastDial('快拨开始', privateData);
  log.usageEntered(privateData, true);
  assert.deepEqual(log.timeline, []);
  for (let i = 0; i <= DIAGNOSTIC_LIMIT; i++) log.usageEntered('connected', true);
  assert.equal(log.timeline.length, DIAGNOSTIC_LIMIT);
  log.timeline[0].step = privateData;
  log.record(DiagnosticChannel.Lan, DiagnosticStage.Ready, DiagnosticCode.Connected, 1);
  log.recovery.begin(RecoveryTrigger.Foreground);
  log.recovery.success('lan', false);
  assert.equal(log.recovery.summary().count, 1);
  const old = log.beginUsage();
  old.mark(privateData);
  log.inbound(conn);
  log.probeQueued(conn, true, false);
  assert.doesNotMatch(report(log), /private|192\.0\.2|token/);
  let last;
  const stop = log.observe(() => { last = log.entries; });
  setDiagnosticsRecording(false);
  assert.deepEqual(last, []);
  assert.doesNotMatch(report(log), /最近恢复|探测|用量|private/);
  assert.deepEqual(log.timeline, []);
  assert.deepEqual(log.entries, []);
  stop();
  setDiagnosticsRecording(true);
  log.probeDispatched(conn);
  log.probeFinished(conn, new RpcError(privateData, privateData));
  old.mark('用量首帧');
  assert.deepEqual(log.timeline, []);
  assert.doesNotMatch(report(log), /动态进入用量|探测|用量首帧|private/);
  log.probeQueued(conn, false, false);
  assert.equal(log.timeline.at(-1).inbound, '未知');
});

test('a failing timing observer cannot block dispatch, turn a good reply into a failure or swallow a close', async t => {
  const { session, conn, log, dispatched, receive, listener } = await socket(t);
  for (const method of ['probeQueued', 'probeDispatched', 'inbound', 'probeFinished', 'transportClosed']) {
    t.mock.method(log, method, () => { throw new Error(privateData); });
  }
  session.onForeground();
  await flush();
  receive({ id: dispatched[0].id, ok: true });
  assert.equal(conn.isOpen, true);
  assert.equal(conn.probeId, undefined);
  listener.onClose(1009, privateData);
  assert.equal(conn.isOpen, false);
});

test('only transient visual connection banners opt into a 700 ms delay', () => {
  assert.equal(CONNECTION_BANNER_DELAY_MS, 700);
  for (const phase of ['connecting', 'reconnecting']) assert.equal(shouldDelayConnectionBanner(phase), true);
  for (const phase of ['manual_disconnected', 'no_network', 'pair_required', 'unlock_required', 'failed',
    'offline', 'connected', 'unknown']) assert.equal(shouldDelayConnectionBanner(phase), false, phase);
});

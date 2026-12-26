import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { botAttachmentFile } from '../entry/src/main/ets/rpc/BotItemAttachments.ets';
import { ATTACHMENT_READ } from '../entry/src/main/ets/rpc/ChatMedia.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { AttachmentDelivery, attachmentRpc, attachmentStatus } from '../entry/src/main/ets/ui/models/AttachmentDelivery.ets';

const root = '/host/agent-session-attachments/01234567-89ab-cdef-0123-456789abcdef/';
const source = { hostId: 'original', runtimeId: 'runtime', connectionEpoch: 7, path: root + 'app.hap' };
const status = { runtimeId: source.runtimeId, capabilities: [ATTACHMENT_READ] };
const disconnected = { code: 'disconnected' };
const busy = { code: 'attachment_busy' };

function hosts() {
  const snapshot = hostId => ({ profile: { hostId }, state: ConnectionState.Connected, connectionEpoch: 7 });
  const host = snapshot(source.hostId);
  const selected = snapshot('selected');
  const rpc = { status: async () => status };
  const other = { status: async () => assert.fail('must not use selected computer') };
  return {
    host, original: rpc, current: rpc, calls: [],
    get rpc() { assert.fail('must not use selected computer'); },
    listHostSnapshots: () => [selected, host],
    getHostSnapshot(id) { return this.listHostSnapshots().find(value => value.profile.hostId === id); },
    rpcFor(id) { return id === 'selected' ? other : this.current; }
  };
}

test('each key field isolates transfers and the previous owner cannot release a new lock', () => {
  const service = hosts();
  const first = new AttachmentDelivery(service, source);
  const other = new AttachmentDelivery(service, { ...source });
  const attempt = first.begin();
  assert.throws(() => other.begin(), busy);
  for (const change of [{ path: root + 'different.hap' }, { runtimeId: 'new' }, { hostId: 'selected' },
    { connectionEpoch: 8 }]) {
    service.host.connectionEpoch = change.connectionEpoch ?? 7;
    const distinct = new AttachmentDelivery(service, { ...source, ...change });
    assert.ok(distinct.active(distinct.begin()));
    distinct.release();
  }
  service.host.connectionEpoch = 7;
  first.release();
  const next = other.begin();
  first.release(attempt);
  assert.throws(() => first.begin(), busy);
  assert.equal(first.active(attempt), false);
  assert.equal(other.active(next), true);
  other.release(next);
});

test('a removed, disconnected, replaced or mismatched host fails closed before a new request', () => {
  for (const change of [
    service => { service.host.state = ConnectionState.Idle; },
    service => { service.host.connectionEpoch++; },
    service => { service.host.profile.hostId = 'other'; },
    service => { service.getHostSnapshot = () => undefined; },
    service => { service.rpcFor = () => { throw new Error('removed'); }; },
    service => { service.current = { status: async () => status }; }
  ]) {
    const service = hosts();
    const card = new AttachmentDelivery(service, source);
    const attempt = card.begin();
    change(service);
    assert.equal(card.active(attempt), false);
    card.release(attempt);
    assert.throws(() => card.begin(), disconnected);
  }
});

test('host and RPC are checked again after an in-flight status read, including the same runtime on a new epoch', async () => {
  for (const change of [service => service.host.connectionEpoch++, service => { service.current = {}; },
    service => { service.host.state = ConnectionState.Idle; }]) {
    const service = hosts();
    const pending = attachmentStatus(service, source.hostId, 7, service.original, 'runtime');
    change(service);
    await assert.rejects(pending, disconnected);
  }
});

// Exercise the real non-rendering ArkUI methods. Invoke watched property changes explicitly in Node.
function view(name, dependencies) {
  const file = new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url);
  const body = readFileSync(file, 'utf8').split('export struct ' + name + ' {')[1].split('  build() {')[0];
  const code = ts.transpile('class View {' + body.replace(/@\w+(?:\('[^']+'\))?\s+/g, '') + '}',
    { target: ts.ScriptTarget.ES2022 });
  const injected = {
    AttachmentDelivery, attachmentRpc, attachmentStatus, botAttachmentFile, RpcError,
    i18n: { System: { getAppPreferredLanguage: () => 'zh-Hans' } }, webview: { WebviewController: class {} },
    t: (_, text) => text, attachmentProblem: error => error.code, attachmentPartial: () => 'partial',
    shareUnavailable: () => '另存为', localized: key => key, $r: key => key, ...dependencies
  };
  return new Function(...Object.keys(injected), code + '; return View;')(...Object.values(injected));
}

const Card = view('BotItemAttachments', {
  transferAttachment(service, transfer) {
    const pending = Promise.withResolvers();
    service.calls.push({ ...pending, transfer });
    return pending.promise;
  }
});
const Sheet = view('ChatMediaSheet');

function card(service) {
  const value = Object.assign(new Card(), {
    ...source, file: botAttachmentFile(source.path), service, online: true, supported: true, notices: [],
    getUIContext() {
      return { getHostContext: () => service, getPromptAction: () => ({ showToast: o => this.notices.push(o.message) }) };
    }
  });
  value.aboutToAppear();
  return value;
}

test('double taps and a second card cannot share during save, even while cancel waits for a chunk', async () => {
  const service = hosts();
  const first = card(service);
  const second = card(service);
  const save = first.start(false);
  await first.start(true);
  await second.start(true);
  assert.equal(second.message, 'attachment_busy');
  first.cancel();
  const [pending] = service.calls;
  assert.equal(pending.transfer.active(), false);
  pending.transfer.progress('download', 90, 100);
  assert.match(first.message, /取消中/);
  assert.equal(first.busy, true);
  await second.start(true);
  assert.equal(service.calls.length, 1);
  pending.resolve();
  await save;
  assert.equal(first.busy, false);
  assert.equal(first.retry, false);
  assert.equal(first.message, 'canceled');
  const share = second.start(true);
  assert.equal(service.calls[1].transfer.share, true);
  service.calls[1].resolve();
  await share;
  assert.match(second.message, /已打开系统分享.*另存为/);
  assert.doesNotMatch(second.message, /已安装|签名|分享成功/);
});

test('reusing the same card for a different path releases it immediately and ignores stale callbacks', async () => {
  const service = hosts();
  const first = card(service);
  const other = card(service);
  const old = first.start(false);
  first.file = botAttachmentFile(root + 'new.hap');
  first.sourceChanged();
  assert.equal(first.busy, false);
  const next = first.start(true);
  const previousPath = other.start(false);
  const [a, b, c] = service.calls;
  assert.equal(a.transfer.active(), false);
  assert.equal(b.transfer.path, first.file.path);
  assert.equal(c.transfer.path, source.path);
  b.transfer.progress('download', 5, 20);
  a.transfer.progress('copy', 100, 100);
  a.reject(new Error('old'));
  await old;
  assert.equal(first.busy, true);
  assert.equal(first.received, 5);
  assert.equal(first.retry, false);
  assert.throws(() => new AttachmentDelivery(service, source).begin(), busy);
  first.aboutToDisappear();
  other.aboutToDisappear();
  assert.equal(b.transfer.active(), false);
  assert.equal(c.transfer.active(), false);
  b.resolve();
  c.resolve();
  await Promise.all([next, previousPath]);
  assert.equal(first.message, '');
  const fresh = new AttachmentDelivery(service, source);
  fresh.release(fresh.begin());
});

test('select clears download progress, copy starts at zero, picker cancellation never requests retry', async () => {
  const service = hosts();
  const ui = card(service);
  const save = ui.start(false);
  const [pending] = service.calls;
  pending.transfer.progress('download', 100, 100);
  pending.transfer.progress('select', 0, 0);
  assert.equal(ui.totalBytes, 0);
  assert.match(ui.message, /选择/);
  pending.reject(new RpcError('canceled', 'Picker canceled'));
  await save;
  assert.equal(ui.retry, false);
  assert.equal(ui.message, 'canceled');
  assert.equal(service.calls.length, 1);
  const copy = ui.start(false);
  const write = service.calls[1];
  write.transfer.progress('copy', 0, 100);
  assert.deepEqual([ui.message, ui.received, ui.totalBytes], ['正在复制', 0, 100]);
  write.transfer.targetStarted();
  ui.cancel();
  write.reject(new Error('write interrupted'));
  await copy;
  assert.equal(ui.message, 'canceled partial');
  assert.equal(ui.retry, false);
});

test('disconnect after writing warns on the card or on detach, without reporting success on a replacement', async () => {
  for (const detach of [true, false]) {
    const service = hosts();
    const ui = card(service);
    const save = ui.start(false);
    service.calls[0].transfer.targetStarted();
    service.host.connectionEpoch++;
    if (detach) {
      ui.connectionEpoch++;
      ui.sourceChanged();
      assert.equal(ui.busy, false);
      assert.deepEqual(ui.notices, ['partial']);
    }
    service.calls[0].resolve();
    await save;
    assert.equal(ui.message, detach ? '' : 'disconnected partial');
  }
});

test('manual retry checks the original runtime, capability, epoch and RPC before starting another transfer', async () => {
  for (const [change, reason] of [
    [service => { service.current.status = async () => ({ ...status, runtimeId: 'other' }); }, 'disconnected'],
    [service => { service.current.status = async () => ({ ...status, capabilities: [] }); }, 'attachment_unsupported'],
    [service => { service.current = { status: async () => status }; }, 'disconnected'],
    [service => { service.host.connectionEpoch++; }, 'disconnected']
  ]) {
    const service = hosts();
    const ui = card(service);
    const save = ui.start(false);
    service.calls[0].reject(new RpcError('timeout', 'Timeout'));
    await save;
    assert.equal(ui.retry, true);
    change(service);
    await ui.start(false);
    assert.equal(service.calls.length, 1);
    assert.equal(ui.message, reason);
    assert.equal(ui.busy, false);
  }
});

test('chat sheet retries stay on the tapped host and only accept its freshly verified generation', async () => {
  const service = hosts();
  const sheet = Object.assign(new Sheet(), {
    visible: true, online: true, connectionEpoch: 7, rpc: service.original,
    media: { kind: 'file', source: source.path },
    getUIContext: () => ({ getSharedLocalStorage: () => ({ get: () => service }) })
  });
  await sheet.load();
  assert.equal(sheet.hostId, source.hostId);
  assert.equal(sheet.mediaEpoch, 7);
  assert.equal(sheet.attachment.path, source.path);
  service.host.connectionEpoch = sheet.connectionEpoch = 8;
  service.original.status = async () => ({ ...status, runtimeId: 'other' });
  await sheet.load();
  assert.equal(sheet.problem, 'disconnected');
  assert.equal(sheet.mediaEpoch, 7);
  service.original.status = async () => status;
  await sheet.load();
  assert.equal(sheet.mediaEpoch, 8);
  service.current = {};
  await sheet.load();
  assert.equal(sheet.problem, 'disconnected');
  service.current = sheet.rpc = { status: async () => status };
  service.host.connectionEpoch = sheet.connectionEpoch = 9;
  await sheet.load();
  assert.equal(sheet.problem, 'disconnected');
  assert.equal(sheet.mediaEpoch, 8);
});

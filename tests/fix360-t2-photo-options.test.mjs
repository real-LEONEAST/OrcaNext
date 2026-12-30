import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { AttachmentStage, attachmentTiming } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';

const pane = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
const methods = ['openOptionPage', 'wantsCommands', 'loadChatOptions', 'syncChatOptions', 'rewindBinding',
  'imagesAllowed', 'attachmentHint', 'attachmentEnabled', 'stopWork'].map(name =>
  pane.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
// Capture the actual add builder's arguments once, then re-evaluate the row attributes with those same values.
const add = pane.split('  composerAddOptions() {')[1].split("}.width('100%')")[0].split('Column() {')[1];
const row = pane.split('  optionRow(')[1].split('  private attachmentEnabled')[0];
const gate = row.match(/\.enabled\((.+)\)/)[1];
const hint = row.match(/Text\((this\.attachmentHint\(.+?\))\)\.fontSize/)[1];
const code = ts.transpile('class Pane {\n' + methods.join('\n') + '\nmount(){' + add +
  '}\noptionRow(label,detail,enabled,action,selected,glyph,navigates,stage){ this.rows.set(stage, {' +
  'enabled:()=>(' + gate + '),hint:()=>(' + hint + '),action}); }\n}', { target: ts.ScriptTarget.ES2022 });
const deps = { ConnectionState, AttachmentStage, attachmentTiming, pairingScope, localized: String, $r: String };
const Pane = Function(...Object.keys(deps), code + '\nreturn Pane;')(...Object.values(deps));

function fixture() {
  const calls = [], picked = [];
  const profile = { hostId: 'h', publicKeyB64: 'fixture' };
  const host = { profile, connectionEpoch: 1, state: ConnectionState.Connected };
  const rpc = new RuntimeRpc({ call(method, params, timeout, keepalive) {
    const request = Promise.withResolvers();
    calls.push({ method, params, timeout, keepalive, ...request });
    return request.promise;
  } });
  rpc.cancelChat = async () => ({ ok: true, fence: 8 });
  const timeline = new ChatTimeline();
  timeline.trackFence(1);
  const ui = Object.assign(new Pane(), {
    rows: new Map(), hostId: 'h', previewIdentity: pairingScope(profile), sessionId: 'chat', connectionEpoch: 1,
    generation: 2, visible: true, online: true, active: true, canWrite: true, phoneAttachments: true,
    draft: {}, timeline, optionsBinding: '', optionsAttempt: '', optionsRequest: 0, optionsFailed: false,
    optionsLoading: false, working: true, canStopWork: () => true,
    service: { getHostSnapshot: () => host, rpcFor: () => rpc },
    getUIContext: () => ({ getFocusController: () => ({ clearFocus() {} }) }),
    cancelSheetSearch() {}, optionDivider() {}, renderTimeline() { this.syncChatOptions(); },
    closeOptionFor(action) { this.optionOpen = false; action(); }, pickAttachments(photo) { picked.push(photo); }
  });
  ui.openOptionPage('add');
  ui.mount();
  return { ui, calls, picked, host, photo: ui.rows.get(AttachmentStage.Photo), file: ui.rows.get(AttachmentStage.File) };
}

for (const acceptsImages of [true, undefined, false]) {
  test('the mounted photo button observes a deferred reply, acceptsImages=' + acceptsImages, async () => {
    const { ui, calls, photo, file, picked } = fixture();
    assert.equal(photo.enabled(), false);
    assert.equal(photo.hint(), 'app.string.loading');
    assert.equal(file.enabled(), true);
    photo.action();
    assert.equal(ui.optionOpen, true);
    ui.syncChatOptions(true);
    const merged = ui.loadChatOptions(ui.generation);
    assert.equal(calls.length, 1);
    const { method, params, timeout, keepalive } = calls[0];
    assert.deepEqual([method, params, timeout, keepalive], ['agentSession.options', { sessionId: 'chat' }, 12000, false]);
    calls[0].resolve(acceptsImages === undefined ? { current: {} } : { current: {}, models: [], acceptsImages });
    await merged;
    assert.equal(ui.optionOpen, true);
    assert.equal(ui.optionsLoading, false);
    assert.equal(photo.enabled(), acceptsImages !== false);
    if (acceptsImages !== false) assert.equal(photo.hint(), '');
    ui.rows.clear();
    ui.mount();
    assert.equal(ui.rows.has(AttachmentStage.Photo), acceptsImages !== false);
    assert.equal(ui.rows.get(AttachmentStage.File).enabled(), true);
    photo.action();
    assert.deepEqual(picked, acceptsImages === false ? [] : [true]);
    assert.equal(calls.length, 1);
  });
}

test('reopen follows a new fence and a stop reply refreshes it without a render, dropping superseded reads', async () => {
  const { ui, calls, photo } = fixture();
  calls[0].resolve({ current: {} });
  await settle();
  ui.optionOpen = false;
  ui.timeline.trackFence(5);
  assert.equal(ui.imagesAllowed(), false);
  ui.openOptionPage('add');
  ui.openOptionPage('add');
  assert.equal(calls.length, 2);
  assert.equal(photo.enabled(), false);
  await ui.stopWork();
  assert.equal(calls.length, 3);
  calls[1].resolve({ current: {}, acceptsImages: false });
  await settle();
  assert.equal(ui.optionsLoading, true);
  calls[2].resolve({ current: {}, acceptsImages: true });
  await settle();
  assert.equal(photo.enabled(), true);
  assert.equal(ui.optionsBinding, ui.rewindBinding());
  assert.equal(calls.length, 3);
});

test('timeout, refusal and malformed options are retryable in place and do not cause recursive reads', async () => {
  const { ui, calls, photo, file, picked } = fixture();
  for (const result of [new Error('timeout'), new Error('refused'), {}, { current: [] }, { current: {}, acceptsImages: 1 }]) {
    const attempt = calls.length;
    if (result instanceof Error) calls.at(-1).reject(result);
    else calls.at(-1).resolve(result);
    await settle();
    assert.equal(ui.optionsLoading, false);
    assert.equal(ui.imagesAllowed(), false);
    assert.equal(file.enabled(), true);
    assert.equal(photo.hint(), 'app.string.action_retry');
    assert.equal(photo.enabled(), true);
    ui.renderTimeline();
    assert.equal(calls.length, attempt);
    photo.action();
    photo.action();
    assert.equal(calls.length, attempt + 1);
    assert.equal(photo.hint(), 'app.string.loading');
    assert.equal(ui.optionOpen, true);
  }
  calls.at(-1).resolve({ current: {} });
  await settle();
  assert.deepEqual(picked, []);
  assert.equal(ui.imagesAllowed(), true);
});

test('a missed fence notification catches up only once and a stale pairing cannot reach the picker', async () => {
  const { ui, calls, photo, host, picked } = fixture();
  ui.timeline.trackFence(2);
  calls[0].resolve({ current: {} });
  await settle();
  assert.equal(calls.length, 2);
  ui.timeline.trackFence(3);
  calls[1].resolve({ current: {} });
  await settle();
  assert.equal(calls.length, 2);
  assert.equal(ui.optionsLoading, false);
  assert.equal(photo.hint(), 'app.string.action_retry');
  ui.openOptionPage('add');
  calls[2].resolve({ current: {} });
  await settle();
  assert.equal(photo.enabled(), true);
  host.profile.publicKeyB64 = 'new';
  assert.equal(photo.enabled(), false);
  photo.action();
  assert.deepEqual(picked, []);
});

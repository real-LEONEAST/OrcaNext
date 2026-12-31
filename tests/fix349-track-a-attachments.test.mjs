import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { attachmentReport, traceAttachment } from '../entry/src/main/ets/ui/models/AttachmentTransfer.ets';
import { setDiagnosticsRecording } from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import { AttachmentStage, attachmentTiming } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { SentImagePreviews } from '../entry/src/main/ets/storage/SentImagePreviews.ets';
import { snapshots, pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import * as room from '../entry/src/main/ets/ui/models/BotGroupRoom.ets';

const source = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const pane = source('ChatPane'), group = source('BotGroupsPage');
const noop = () => {};
const tick = () => new Promise(resolve => setImmediate(resolve));
const item = (uri = 'private-image.png', image = true) =>
  ({ uri, name: uri, image, transfer: { phase: 'queued', percent: 0 } });
const receipt = { path: '/agent-session-attachments/11111111-1111-4111-8111-111111111111/p.png', byteLength: 12 };
const host = () => ({ profile: { hostId: 'h', publicKeyB64: 'fixture', cacheIncarnation: 'first' },
  connectionEpoch: 1, state: ConnectionState.Connected });
const handlers = (text, names, deps) => {
  const methods = names.split(' ').map(name => {
    const match = text.match(new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  });
  const js = ts.transpile('class Page {\n' + methods.join('\n') + '\n}', { target: ts.ScriptTarget.ES2022 });
  return Function(...Object.keys(deps), js + '\nreturn new Page();')(...Object.values(deps));
};

function fixture(isGroup = false) {
  const live = host(), calls = [], toasts = [];
  const actions = { pick: async () => [item()], upload: async () => receipt };
  const ui = { getHostContext: noop, getPromptAction: () => ({ showToast: ({ message }) => toasts.push(message) }) };
  const rpc = {
    prepareChatMessage: (sessionId, fence, text, paths) =>
      ({ envelope: { sessionId, clientOperationId: 'one' }, body: { blocks: paths.map(path => ({ type: 'image-ref', path })) } }),
    sendChat: async () => { calls.push('submit'); return { ok: true }; },
    groups: {
      preparePost: (g, threadId, text, images) => ({ groupId: g.id, revision: g.revision, messageId: 'one', threadId, text, images }),
      send: async () => { calls.push('submit'); return true; }
    }
  };
  const deps = { ...room, pairingScope, ConnectionState, RpcError, attachmentTiming, AttachmentStage,
    MAX_DRAFT_ATTACHMENTS: 20, localized: String, $r: String, friendlyError: (_error, fallback) => fallback,
    pickChatAttachments: (...args) => { calls.push('picker'); return actions.pick(...args); },
    uploadPickedChatAttachment: (...args) => { calls.push('upload'); return actions.upload(...args); } };
  const methods = isGroup ?
    'draftKey roomKey roomScope roomCurrent livePairing ownsRoom composerReady canSend attachmentsChanged chooseAttachment sheetOptions attachmentFeedback pickAttachments saveDraft clearDraft perform send interruptGroupUploads roomBottom' :
    'closeOptionFor optionClosed pickAttachments imagesAllowed rewindBinding attachmentTargetChanged resumeQueuedPhotos preupload transferAttachment retryAttachment send submitChat settleSend';
  const page = Object.assign(handlers(isGroup ? group : pane, methods, deps), {
    getUIContext: () => ui, visible: true, alive: true, active: true, online: true,
    hostId: 'h', sessionId: 's', previewIdentity: pairingScope(live.profile), pairing: pairingScope(live.profile),
    generation: 1, connectionEpoch: 1, epoch: 1, modelRevision: 0, canWrite: true,
    timeline: { journalEpoch: 'journal', fence: 9, trackFence: noop }, optionKind: 'add', cancelSheetSearch: noop,
    chatCurrent: () => true, chatOptions: { current: {}, acceptsImages: true }, phoneAttachments: true,
    service: { getHostSnapshot: () => live, rpcFor: () => rpc }, draft: isGroup ? '' : new ChatDraft(),
    handleCommand: async () => false, scheduleBottom: noop, settlePublishedSend: noop, queueWhileBusy: () => false,
    capabilities: ['agent-session.attachments.phone.v1', 'bots.group-attachments.v1'],
    group: { id: 'room', revision: 1, members: [{ botId: 'bot', sessionId: 'member' }] },
    thread: '', attachments: [], bots: [], drafts: new Map(), deferred: [], roomReady: true, roomGeneration: 1,
    connection: 1, request: 0, sheetBatch: 1, sheet: 'attachments', sheetTitle: () => ' ', resetZoom: noop,
    focusDraft: noop, load: noop
  });
  if (!isGroup) page.optionsBinding = page.rewindBinding();
  return { page, calls, actions, live, rpc, toasts };
}

test('a picker action waits for dismissal and cannot follow a different session during the animation', () => {
  const { page, calls, toasts } = fixture();
  page.closeOptionFor(() => page.pickAttachments(true));
  assert.deepEqual(calls, []);
  page.sessionId = 'another';
  page.optionClosed();
  assert.deepEqual(calls, []);
  assert.match(toasts[0], /重新选择/);
});

for (const mode of ['background', 'new transport', 'host ahead of UI', 'UI ahead of host', 'already revalidated']) {
  test('same draft resumes only after a valid write fence, current transport and model — ' + mode, async () => {
    const { page, calls, live, actions, rpc } = fixture();
    const pick = Promise.withResolvers();
    actions.pick = () => pick.promise;
    const pending = page.pickAttachments(true);
    if (mode === 'background') page.active = false;
    if (mode === 'host ahead of UI') live.connectionEpoch++;
    if (mode === 'UI ahead of host') {
      page.connectionEpoch++;
      page.chatCurrent = () => false;
    }
    if (mode === 'new transport') {
      page.generation++;
      page.online = page.canWrite = false;
      page.chatCurrent = () => false;
      page.chatOptions = undefined;
      live.state = ConnectionState.Reconnecting;
    }
    const next = { ...rpc };
    const restore = () => {
      page.online = page.active = page.canWrite = true;
      page.connectionEpoch = live.connectionEpoch = 2;
      live.state = ConnectionState.Connected;
      page.generation++;
      page.service.rpcFor = () => next;
      page.chatCurrent = () => true;
      page.chatOptions = { current: {}, acceptsImages: true };
      page.optionsBinding = page.rewindBinding();
    };
    if (mode === 'already revalidated') restore();
    actions.upload = async (owner, id, file, valid) => {
      assert.equal(owner, next);
      assert.equal(id, 's');
      assert.ok(valid());
      return receipt;
    };
    pick.resolve([item()]);
    await pending;
    assert.equal(page.draft.attachments.length, 1);
    if (mode !== 'already revalidated') {
      assert.equal(page.draft.attachments[0].transfer.phase, 'queued');
      assert.deepEqual(calls, ['picker']);
      restore();
      page.timeline.fence = 0;
      page.resumeQueuedPhotos();
      page.timeline.fence = 9;
      for (const key of ['canWrite', 'active', 'phoneAttachments', 'optionsBinding', 'chatCurrent']) {
        const initial = page[key];
        page[key] = key === 'chatCurrent' ? () => false : false;
        page.resumeQueuedPhotos();
        page[key] = initial;
      }
      assert.deepEqual(calls, ['picker']);
    }
    page.resumeQueuedPhotos();
    page.resumeQueuedPhotos();
    await tick();
    assert.equal(page.draft.attachments[0].transfer.phase, 'ready');
    assert.deepEqual(calls, ['picker', 'upload']);
    await Promise.all([page.send(), page.send()]);
    assert.deepEqual(calls, ['picker', 'upload', 'submit']);
  });
}

for (const mode of ['host', 'session', 're-pair', 'pair fault', 'draft', 'retired', 'unmounted', 'busy', 'model']) {
  test('no attachment crosses a changed picker owner or write restriction — ' + mode, async () => {
    const { page, live, actions, calls, toasts } = fixture();
    const draft = page.draft;
    const picker = Promise.withResolvers();
    actions.pick = () => picker.promise;
    const pending = page.pickAttachments(true);
    page.generation++;
    if (mode === 'host') page.hostId = 'other';
    if (mode === 'session') page.sessionId = 'other';
    if (mode === 're-pair') live.profile.cacheIncarnation = 'new';
    if (mode === 'pair fault') live.fault = { action: 'pair' };
    if (mode === 'draft') page.draft = new ChatDraft();
    if (mode === 'retired') draft.retire();
    if (mode === 'unmounted') page.visible = false;
    if (mode === 'busy') draft.pendingSend = {};
    if (mode === 'model') page.chatOptions.acceptsImages = false;
    page.optionsBinding = page.rewindBinding();
    picker.resolve([item()]);
    await pending;
    page.resumeQueuedPhotos();
    assert.deepEqual(calls, ['picker']);
    assert.equal(draft.attachments.length + page.draft.attachments.length, 0);
    assert.ok(page.sendProblem || toasts[0]);
  });
}

test('a previously queued photo cannot be resumed, retried or sent to another pairing, host or chat', async () => {
  for (const mode of ['host', 'session', 'pair']) {
    const { page, live, calls } = fixture();
    const pending = page.pickAttachments(true);
    page.active = false;
    await pending;
    const [queued] = page.draft.attachments;
    assert.equal(queued.transfer.phase, 'queued');
    assert.equal(page.attachmentTargetChanged(), false);
    if (mode === 'host') live.profile.hostId = page.hostId = 'other';
    if (mode === 'session') page.sessionId = 'other';
    if (mode === 'pair') live.profile.cacheIncarnation = 'new';
    assert.equal(page.attachmentTargetChanged(), true);
    page.previewIdentity = pairingScope(live.profile);
    page.active = true;
    page.optionsBinding = page.rewindBinding();
    page.resumeQueuedPhotos();
    await page.retryAttachment(structuredClone(queued));
    await page.send();
    assert.match(page.sendProblem, /重新选择/);
    assert.deepEqual(calls, ['picker']);
  }
});

test('cancellation, picker error, invalid URI, mixed duplicates, files and count limit are distinct', async () => {
  const { page, actions, calls } = fixture();
  actions.pick = async () => [];
  await page.pickAttachments(true);
  assert.equal(page.sendProblem, '');
  actions.pick = async () => { throw Error('secret'); };
  await page.pickAttachments(true);
  assert.match(page.sendProblem, /无法选择/);
  actions.pick = async () => [item(''), item(), item(), item('doc', false)];
  await page.pickAttachments(false);
  assert.match(page.sendProblem, /重复/);
  assert.match(page.sendProblem, /无法选择/);
  assert.equal(page.draft.attachments.length, 2);
  assert.equal(calls.filter(x => x === 'upload').length, 1);
  actions.pick = async () => [item()];
  await page.pickAttachments(true);
  assert.match(page.sendProblem, /重复/);
  page.draft.attachments = Array.from({ length: 20 }, (_, i) => item('file' + i, false));
  await page.pickAttachments(true);
  assert.match(page.sendProblem, /20/);
  assert.equal(calls.filter(x => x === 'picker').length, 4);
});

test('large upload failure remains visible, copied chip retry works and stale attempt cannot retry twice', async () => {
  const { page, actions, calls } = fixture();
  actions.upload = async () => { throw Error('Chat attachment is too large'); };
  await page.pickAttachments(true);
  await tick();
  assert.match(page.sendProblem, /50 MiB/);
  const chip = structuredClone(page.draft.attachments[0]);
  assert.equal(chip.transfer.phase, 'failed');
  page.resumeQueuedPhotos();
  await page.retryAttachment(chip);
  await tick();
  await page.retryAttachment(chip);
  assert.deepEqual(calls, ['picker', 'upload', 'upload']);
  actions.upload = async () => receipt;
  await page.retryAttachment(structuredClone(page.draft.attachments[0]));
  await tick();
  assert.equal(page.draft.attachments[0].transfer.phase, 'ready');
  assert.equal(calls.includes('submit'), false);
});

test('old transfer completion cannot claim a newly resumed upload or a removed selection', async () => {
  const { page, actions, calls } = fixture();
  const old = Promise.withResolvers();
  actions.upload = () => old.promise;
  await page.pickAttachments(true);
  page.draft.interruptUploads();
  page.generation++;
  page.optionsBinding = page.rewindBinding();
  actions.upload = async () => receipt;
  page.resumeQueuedPhotos();
  old.resolve({ path: 'stale' });
  await tick();
  assert.equal(page.draft.attachments[0].transfer.uploaded.path, receipt.path);
  page.draft.attachments = [];
  page.resumeQueuedPhotos();
  assert.deepEqual(calls, ['picker', 'upload', 'upload']);
});

test('diagnostics respect opt-in and contain stages and counts only', async t => {
  t.after(() => setDiagnosticsRecording(false));
  setDiagnosticsRecording(false);
  const { page, actions } = fixture();
  page.draft.traceAttachment('tap');
  assert.deepEqual(attachmentReport(), []);
  setDiagnosticsRecording(true);
  page.draft.editText('sensitive body');
  actions.pick = async () => [item(), item()];
  page.closeOptionFor(() => page.pickAttachments(true));
  page.optionClosed();
  await tick();
  await page.send();
  traceAttachment('private-image');
  traceAttachment('tap', 'private-image');
  const logs = attachmentReport();
  assert.deepEqual(logs.map(row => row.split(' ')[1]), ['tap', 'sheet-closed', 'picker-start', 'returned', 'accepted',
    'duplicate', 'upload-start', 'upload-ready', 'submit', 'confirmed']);
  assert.match(logs[3], /count=2 draft=0/);
  assert.match(logs[4], /count=1 draft=1/);
  assert.doesNotMatch(JSON.stringify(logs), /private-image|sensitive body|fixture|agent-session-attachments/);
  setDiagnosticsRecording(false);
  assert.deepEqual(attachmentReport(), []);
});

test('group picker follows sheet dismissal, previews once per URI and waits for Send to upload', async () => {
  const { page, actions, calls } = fixture(true);
  const sheet = page.sheetOptions(1);
  assert.equal(sheet.title.title, 'app.string.bg_attachments');
  actions.pick = async () => [item(), item()];
  page.chooseAttachment(true);
  assert.deepEqual(calls, []);
  sheet.onDisappear();
  await tick();
  assert.match(page.attachmentMessage, /重复/);
  assert.equal(page.attachments.length, 1);
  assert.equal(page.attachments[0].transfer.phase, 'queued');
  assert.deepEqual(calls, ['picker']);
  const upload = Promise.withResolvers();
  actions.upload = async (_rpc, id, _file, valid, progress) => {
    assert.equal(id, 'member');
    assert.ok(valid());
    progress(6, 12);
    return upload.promise;
  };
  const sending = page.send();
  await page.send();
  assert.deepEqual(page.attachments[0].transfer, { phase: 'uploading', percent: 50 });
  upload.resolve(receipt);
  await sending;
  assert.deepEqual(calls, ['picker', 'upload', 'submit']);
  assert.deepEqual(page.attachments, []);
});

test('group cancellation, picker error, count and size failures retain the draft with feedback', async () => {
  const { page, actions, calls } = fixture(true);
  actions.pick = async () => [];
  await page.pickAttachments(true);
  assert.match(page.attachmentMessage, /取消/);
  actions.pick = async () => { throw Error('picker'); };
  await page.pickAttachments(true);
  assert.match(page.attachmentMessage, /无法选择/);
  actions.pick = async () => Array.from({ length: 21 }, (_, i) => item('a' + i));
  await page.pickAttachments(true);
  assert.match(page.attachmentMessage, /20/);
  assert.equal(page.attachments.length, 20);
  page.attachments = page.attachments.slice(0, 2);
  actions.upload = async () => ({ ...receipt, byteLength: 33 * 1024 * 1024 });
  await page.send();
  assert.match(page.problem, /bg_images_too_large/);
  assert.deepEqual(page.attachments.map(x => x.transfer.phase), ['ready', 'failed']);
  assert.equal(calls.includes('submit'), false);
  actions.upload = async () => receipt;
  await page.send();
  assert.equal(calls.filter(x => x === 'submit').length, 1);
});

for (const change of ['membership', 'thread', 'host', 're-pair', 'epoch', 'owner']) {
  test('group target changes block both delayed picker results and in-flight uploads — ' + change, async () => {
    for (const phase of ['picker', 'upload']) {
      const { page, toasts, calls, live, actions } = fixture(true);
      const gate = Promise.withResolvers();
      if (phase === 'picker') actions.pick = () => gate.promise;
      else {
        await page.pickAttachments(true);
        actions.upload = () => gate.promise;
      }
      const task = phase === 'picker' ? page.pickAttachments(true) : page.send();
      if (change === 'membership') page.group.members[0].sessionId = 'changed';
      if (change === 'thread') page.thread = 'other';
      if (change === 'host') page.hostId = 'other';
      if (change === 're-pair') live.profile.cacheIncarnation = 'other';
      if (change === 'epoch') live.connectionEpoch++;
      if (change === 'owner') page.ownsRoom = () => false;
      gate.resolve(phase === 'picker' ? [item()] : receipt);
      await task;
      if (phase === 'picker') {
        assert.match(toasts[0], /重新选择/);
        assert.equal(page.attachments.length, 0);
      }
      assert.equal(calls.includes('submit'), false);
    }
  });
}

test('group picker keeps the stale notice in the same room after reconnect and uses the original toast context', async () => {
  const { page, calls, actions, toasts } = fixture(true);
  const gate = Promise.withResolvers();
  actions.pick = () => gate.promise;
  const pending = page.pickAttachments(true);
  page.connection++;
  page.picking = false;
  page.getUIContext = () => { throw Error('detached'); };
  gate.resolve([item()]);
  await pending;
  assert.match(toasts[0], /重新选择/);
  assert.equal(page.attachmentMessage, toasts[0]);
  assert.deepEqual(calls, ['picker']);
  assert.deepEqual(page.attachments, []);
});

test('group draft chosen before a roster change cannot be uploaded to the replacement member', async () => {
  const { page, calls } = fixture(true);
  await page.pickAttachments(true);
  page.group.members = [{ botId: 'new', sessionId: 'other' }];
  assert.equal(page.canSend(), false);
  await page.send();
  assert.deepEqual(calls, ['picker']);
});

test('only a room consumes the gesture inset and keyboard resize never stacks it', () => {
  const { page } = fixture(true);
  assert.equal(page.roomBottom(), 0);
  page.gestureBottom = 26;
  assert.equal(page.roomBottom(), 26);
  page.keyboardVisible = true;
  assert.equal(page.roomBottom(), 0);
  page.keyboardVisible = false;
  page.group = undefined;
  assert.equal(page.roomBottom(), 0);
  assert.match(group, /bottom: 8 \+ this\.roomBottom\(\)/);
  assert.match(group, /backgroundColor\(this\.group \? \$r\('app.color.orca_chat_canvas'\)/);
  assert.match(pane, /this\.composerFeedback\(\)\s+Scroll\(this\.dockScroller\)/);
  assert.match(pane, /this\.feedbackHeight \+ this\.gestureInset/);
  assert.match(source('ChatRichInput'), /maxHeight: this\.compact \? 46 : 136/);
});

test('new picker photo reopens from memory and a cold encrypted cache only after a confirmed send', async () => {
  const { page, actions, rpc, calls } = fixture();
  const { files } = await import('./platform/sealed.mjs');
  snapshots.bind('/private/fixture');
  const data = 'data:image/jpeg;base64,AAEC';
  const sent = page.service.sentImages = new SentImagePreviews();
  const read = store => store.read('h', page.previewIdentity, 's', receipt.path, () => true);
  actions.upload = async (_rpc, _session, file) => { file.thumbnail = data; return receipt; };
  const gate = Promise.withResolvers();
  rpc.sendChat = () => gate.promise;
  await page.pickAttachments(true);
  await tick();
  const send = page.send();
  await tick();
  assert.deepEqual(calls, ['picker','upload']);
  assert.equal(await read(sent), data);
  assert.equal(await read(new SentImagePreviews()), '');
  gate.resolve({ ok: true });
  await send;
  assert.equal(page.draft.attachments.length, 0);
  assert.equal(await read(sent), data);
  assert.equal(await read(new SentImagePreviews()), data);
  assert.equal(files.size, 1);
  assert.equal([...files.values()][0].includes(data), false);
});

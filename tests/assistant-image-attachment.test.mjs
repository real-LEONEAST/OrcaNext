import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { SentImagePreviews } from '../entry/src/main/ets/storage/SentImagePreviews.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { attachmentRpc } from '../entry/src/main/ets/ui/models/AttachmentDelivery.ets';
import {
  ChatImageReads, allowedChatImageSource, chatImageWorktreeId, immutableChatAttachment, readScopedChatImage
} from '../entry/src/main/ets/ui/models/ChatImageReads.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';

const uuid = '123e4567-e89b-12d3-a456-426614174000';
const filename = uuid + '-screenshot.png';
const screenshot = 'C:\\Users\\fixture\\AppData\\Local\\Temp\\orca-browser-screenshots\\' + filename;
const attachment = '/home/orca/agent-session-attachments/' + uuid + '/photo.png';
const preview = { isImage: true, mimeType: 'image/png', content: 'AAEC' };
const data = 'data:image/png;base64,AAEC';

// Exercise the actual ArkUI handlers with a stub for the device-only PixelMap decoder.
const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const sheetSource = ui('ChatMediaSheet');
const pane = ui('ChatPane');
function handlers(body) {
  const deps = {
    ChatImageReads, immutableChatAttachment, pairingScope, attachmentRpc, chatImageWorktreeId, readScopedChatImage,
    webview: { WebviewController: class {} }, localized: key => key, $r: key => key,
    decodeChatImage: async (uri, limit) => ({ picture: { uri, limit }, bytes: 4 }),
    decodeChatThumbnail: async uri => ({ picture: { uri, release: async () => {} }, bytes: 4 })
  };
  const code = ts.transpile('class View {\n' + body.replace(/@\w+(?:\('[^']+'\))?\s+/g, '') + '\n}',
    { target: ts.ScriptTarget.ES2022 });
  return Function(...Object.keys(deps), code + '\nreturn View;')(...Object.values(deps));
}
const Pane = handlers(pane.slice(pane.indexOf('  private openMedia('), pane.indexOf('  private timelineReady(')));
const Thumb = handlers(sheetSource.split('export struct ChatImageThumbnail {')[1].split('  @Builder')[0]);
const Sheet = handlers(sheetSource.split('export struct ChatMediaSheet {')[1].split('  build() {')[0]);

function fixture(response = () => preview) {
  const calls = [];
  const rpc = new RuntimeRpc({ async call(method, params, timeout, queue) {
    calls.push({ method, params, timeout, queue });
    return response(method, params);
  } });
  const host = { profile: { hostId: 'host', publicKeyB64: 'synthetic' }, connectionEpoch: 7, state: ConnectionState.Connected };
  const service = { sentImages: new SentImagePreviews(), getHostSnapshot: () => host, rpcFor: id => id === 'host' ? rpc : undefined };
  const view = Object.assign(new Pane(), { hostId: 'host', sessionId: 'chat', online: true, visible: true,
    service, draft: new ChatDraft(), chatCurrent: () => service.rpcFor('host') === rpc,
    previewIdentity: pairingScope(host.profile), connectionEpoch: 7, worktreeId: uuid, botFolderWorkspaceId: uuid });
  const thumb = Object.assign(new Thumb(), { hostId: 'host', sessionId: 'chat', online: true, visibleFlag: true,
    connectionEpoch: 7, worktreeId: view.imageWorktreeId(), canOpenMedia: true, onMedia: media => view.openMedia(media),
    media: { kind: 'image', title: filename, source: screenshot, allowOutsideWorktree: true }, imageReads: view.createImageReads() });
  const viewer = () => Object.assign(new Sheet(), { rpc: view.mediaRpc, media: view.media, visible: true,
    sessionId: view.sessionId, online: view.online, connectionEpoch: view.connectionEpoch,
    worktreeId: view.imageWorktreeId(), imageCurrent: view.mediaImageCurrent });
  return { calls, host, view, rpc, thumb, viewer };
}

test('Viewed image uses the Bot folder selector for both the inline image and the tapped viewer', async () => {
  const [chat] = await readBotConversations({ readBotChatTree: async () => ({
    chats: [{ chatId: 'chat', origin: 'side', title: 'Review' }]
  }) }, { id: 'bot', folderWorkspaceId: uuid }, true);
  assert.equal(chat.worktreeId, uuid);
  const body = { kind: 'message', role: 'assistant', blocks: [
    { type: 'text', text: 'Viewed image' }, { type: 'image-ref', path: screenshot }
  ] };
  const [row] = transcriptRows([{ item: { itemId: 'reply', body }, sections: chatSections(body) }], true);
  assert.equal(row.role, 'assistant');
  assert.equal(row.sections[0].detail, 'Viewed image');
  const { view, thumb, calls, viewer } = fixture();
  assert.deepEqual(row.sections[1].media, thumb.media);
  thumb.media = row.sections[1].media;
  thumb.load();
  assert.equal(thumb.statusText(), 'app.string.tool_loading');
  await settle();
  assert.equal(thumb.picture.uri, data);
  assert.equal(immutableChatAttachment(screenshot), false);
  thumb.canOpenMedia = false;
  thumb.openImage();
  assert.ok(!view.mediaOpen);
  thumb.canOpenMedia = true;
  thumb.openImage();
  assert.equal(view.mediaOpen, true);
  assert.equal(view.media, thumb.media);
  const sheet = viewer();
  await sheet.load();
  assert.deepEqual(sheet.picture, { uri: data, limit: 2048 });
  const read = { method: 'files.readChatImage', params: { worktree: 'id:folder:' + uuid, path: screenshot },
    timeout: 15000, queue: false };
  assert.deepEqual(calls, [read, read]);
  thumb.aboutToDisappear();
});

test('folder aliases normalize once, while Git worktrees, stored attachments and inline bytes retain their routes', async () => {
  for (const folder of [uuid, 'folder:' + uuid, 'id:folder:' + uuid]) {
    for (const tree of ['', uuid, 'folder:' + uuid, 'id:folder:' + uuid]) {
      assert.equal(chatImageWorktreeId(tree, folder), 'folder:' + uuid);
    }
  }
  assert.equal(chatImageWorktreeId('repo', uuid), 'repo');
  assert.equal(chatImageWorktreeId('id:repo', ''), 'repo');
  assert.equal(chatImageWorktreeId(uuid, ''), uuid);
  const { calls, rpc } = fixture();
  const read = (tree, source) => readScopedChatImage(rpc, tree, source, () => true);
  assert.equal(await read('repo', 'assets/photo.png'), data);
  assert.equal(await read('', attachment), data);
  assert.equal(await read('', data), data);
  assert.equal(await read('', screenshot), '');
  assert.deepEqual(calls.map(({ method, params }) => [method, params]), [
    ['files.readChatImage', { worktree: 'id:repo', path: 'assets/photo.png' }],
    ['agentSessionAttachment.read', { path: attachment }]
  ]);
});

test('malformed paths never reach the host and other absolute images must belong to the exact workspace', async () => {
  const { rpc, calls } = fixture(method => method === 'worktree.show' ?
    { worktree: { id: 'repo', path: 'C:\\work\\repo' } } : preview);
  const read = source => readScopedChatImage(rpc, 'repo', source, () => true);
  for (const source of [
    'file:///etc/passwd', 'https://example.org/image.png', '\\\\server\\share\\photo.png', 'C:photo.png',
    '../escape.png', 'assets/../escape.png', 'dir\\..\\escape.png', 'assets/%2e%2e/secret.png',
    screenshot.replace(uuid, 'bad'), screenshot.replace('Temp', 'Users'), screenshot + '.txt',
    screenshot.replace(filename, '..\\' + filename), attachment.replace(uuid, 'bad'), attachment + '/../a.png'
  ]) {
    assert.equal(allowedChatImageSource(source), false, source);
    assert.equal(await read(source), '', source);
  }
  assert.equal(calls.length, 0);
  assert.equal(await read('C:\\work\\repo-secret\\a.png'), '');
  assert.equal(await read('/private/a.png'), '');
  assert.equal(await read('C:\\work\\repo\\a.png'), data);
  assert.deepEqual(calls.filter(c => c.method !== 'worktree.show').map(c => c.params),
    [{ worktree: 'id:repo', path: 'C:\\work\\repo\\a.png' }]);
});

test('offline and refused thumbnails show placeholders, never open, and retry without switching APIs', async () => {
  let refused = true;
  const { view, thumb, calls } = fixture(() => {
    if (refused) throw new Error('denied');
    return preview;
  });
  thumb.online = false;
  thumb.load();
  assert.equal(thumb.statusText(), 'app.string.session_disconnected');
  assert.equal(calls.length, 0);
  thumb.online = true;
  thumb.onConnectionChanged();
  await settle();
  assert.equal(thumb.failed, true);
  assert.equal(thumb.statusText(), 'app.string.agent22_media_read_error');
  thumb.openImage();
  assert.ok(!view.mediaOpen);
  refused = false;
  thumb.load();
  await settle();
  assert.equal(thumb.picture.uri, data);
  assert.deepEqual(calls.map(call => call.method), ['files.readChatImage', 'files.readChatImage']);
});

test('late thumbnails and sheet retries cannot follow a changed host, session, worktree, or connection', async () => {
  for (const change of [
    ({ view }) => { view.hostId = 'other'; }, ({ view }) => { view.sessionId = 'other'; },
    ({ view }) => { view.worktreeId = 'other'; }, ({ host }) => { host.connectionEpoch++; },
    ({ host }) => { host.profile.publicKeyB64 = 'other'; },
    ({ host }) => { host.state = ConnectionState.Reconnecting; },
    ({ view }) => { view.draft.retire(); },
    ({ view }) => { view.service.rpcFor = () => new RuntimeRpc({}); }
  ]) {
    const pending = Promise.withResolvers();
    const ctx = fixture(() => pending.promise);
    ctx.thumb.load();
    ctx.view.openMedia(ctx.thumb.media);
    const sheet = ctx.viewer();
    const loading = sheet.load();
    assert.equal(ctx.calls.length, 2);
    change(ctx);
    pending.resolve(preview);
    await loading;
    await settle();
    assert.equal(ctx.thumb.picture, undefined);
    assert.equal(sheet.picture, undefined);
    assert.equal(sheet.problem, 'app.string.agent22_media_connection_changed');
    await sheet.load();
    assert.equal(ctx.calls.length, 2);
  }
});

test('only sent immutable thumbnails reuse local data without flashing loading, a miss follows its own attachment API', async () => {
  const { thumb, view, calls } = fixture();
  const jpg = 'data:image/jpeg;base64,AAEC';
  const media = { kind: 'image', source: attachment, title: '' };
  view.service.sentImages.remember('host', view.previewIdentity, 'chat', [
    { image: true, thumbnail: jpg, transfer: { phase: 'ready', uploaded: { path: attachment } } }
  ], false);
  thumb.media = media;
  thumb.load();
  assert.equal(thumb.statusText(), '');
  await settle();
  assert.equal(thumb.picture.uri, jpg);
  assert.equal(calls.length, 0);
  thumb.aboutToDisappear();
  const cold = fixture();
  cold.thumb.media = media;
  cold.thumb.load();
  await settle();
  assert.equal(cold.thumb.picture.uri, data);
  assert.deepEqual(cold.calls.map(call => call.method), ['agentSessionAttachment.read']);
  cold.thumb.aboutToDisappear();
});

for (const mode of ['draft', 'rpc', 'pair']) {
  test('a thumbnail already on screen cannot open the viewer after changing ' + mode, async () => {
    const { thumb, view, calls, host } = fixture();
    thumb.load();
    await settle();
    assert.equal(thumb.picture.uri, data);
    if (mode === 'draft') view.draft.retire();
    if (mode === 'pair') host.profile.cacheIncarnation = 'new';
    if (mode === 'rpc') view.service.rpcFor = () => new RuntimeRpc({});
    thumb.openImage();
    assert.equal(!!view.mediaOpen, false);
    assert.equal(calls.length, 1);
    thumb.aboutToDisappear();
  });
}

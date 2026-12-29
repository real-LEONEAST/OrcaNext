import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { BotGroupsRpc, matchesGroupPost } from '../entry/src/main/ets/rpc/BotGroupsRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { InitialGroup } from '../entry/src/main/ets/ui/models/HomeBotList.ets';
import * as presentation from '../entry/src/main/ets/ui/models/BotGroupPresentation.ets';
import * as room from '../entry/src/main/ets/ui/models/BotGroupRoom.ets';
import { ChatImageReads } from '../entry/src/main/ets/ui/models/ChatImageReads.ets';
import * as zoom from '../entry/src/main/ets/ui/models/ImageZoom.ets';

const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const page = ui('BotGroupsPage'), transcript = ui('BotGroupTranscript');
const noop = () => {};
const thumb = 'data:image/jpeg;base64,QUJD';
const picture = i => ({ name: i + '.jpg', bytes: 10,
  path: '/agent-session-attachments/11111111-1111-4111-8111-111111111111/' + i + '.jpg' });
const deps = { ChatImageReads, decodeChatThumbnail: async data => ({
  picture: { data, release: async () => {} }, bytes: 64, width: 4, height: 4 }), ...room, ...presentation, ...zoom, InitialGroup, ConnectionState, RpcError, matchesGroupPost,
  GestureControl: { GestureType: { PAN_GESTURE: 'pan' } }, GestureJudgeResult: { CONTINUE: 1, REJECT: 0 },
  SheetSize: { LARGE: 1 }, localized: String, $r: String, friendlyError: (_, message) => message,
  uploadPickedChatAttachment: (rpc, ...args) => rpc.upload(...args) };

// Execute the production click, sheet, send, history, gesture and lifecycle methods without ArkUI.
function controller(source) {
  const js = ts.transpile('class View {\n' + source + '\n}', { target: ts.ScriptTarget.ES2022 });
  return Function(...Object.keys(deps), js + '\nreturn View;')(...Object.values(deps));
}
const Page = controller(page.slice(page.indexOf('  aboutToAppear()'), page.indexOf('  @Builder')) +
  page.match(/  private back\(\)[^]*?\n  }/)[0] + page.match(/  private sheetTitle\(\)[^]*?\n  }/)[0]);
const Post = controller(transcript.match(/  private openImage\([^]*?\n  }/)[0]);

function fixture(count = 2) {
  const live = { state: ConnectionState.Connected, connectionEpoch: 1,
    profile: { hostId: 'h', publicKeyB64: 'fixture', cacheIncarnation: 'pair' } };
  const group = { id: 'g', name: 'group', revision: 1, members: [{ botId: 'b', sessionId: 's' }] };
  const message = { id: 'm', groupId: 'g', sequence: 1, text: '', author: { kind: 'owner' }, turns: [],
    images: Array.from({ length: count }, (_, i) => picture(i)) };
  const calls = [];
  const groups = new BotGroupsRpc({
    async call(method, args) {
      assert.equal(method, 'agentSessionAttachment.read');
      calls.push(args.path);
      return { isImage: true, isBinary: true, mimeType: 'image/png', content: 'YWJj' };
    }
  });
  const rpc = { groups, async upload(session, item, current, progress) {
    assert.equal(session, 's');
    progress(5, 10);
    item.thumbnail = thumb;
    return { path: picture(0).path, byteLength: 10 };
  } };
  const view = Object.assign(new Page(), {
    service: { getHostSnapshot: () => live, rpcFor: () => rpc }, pairing: room.groupPairing(live),
    active: true, alive: true, online: true, roomReady: true, hostId: 'h', boundHost: 'h', epoch: 1,
    cardEpoch: 0, connection: 1, request: 0, roomGeneration: 1, sheetBatch: 0, preview: 0, group, thread: '',
    messages: [message], capabilities: ['agent-session.attachments.phone.v1', 'bots.group-attachments.v1'],
    viewportW: 200, viewportH: 200, draft: '', attachments: [], deferred: [], bots: [],
    drafts: new Map(), revisions: new Map(), workFeed: new room.GroupWorkFeed(),
    load: noop, loadBots: noop, loadCapabilities: noop, onSelection: noop, syncPrompts: noop
  });
  const open = (index = 0, value = message) => {
    let result;
    Object.assign(new Post(), { row: { value }, preview: selection => { result = view.openImages(selection); } })
      .openImage(index);
    return result;
  };
  const swipe = (offsetX, offsetY = 0) => {
    view.beginSwipe();
    return view.endSwipe({ offsetX, offsetY });
  };
  return { view, group, message, open, swipe, live, calls, groups, rpc };
}

for (const count of [1, 2, 4]) {
  test('paging with ' + count + ' image(s) preserves the clicked index, stops at both ends and reuses paths', async () => {
    const { view, open, swipe, calls } = fixture(count);
    await open(count - 1);
    const batch = view.sheetBatch;
    const check = index => {
      assert.equal(view.imageIndex, index);
      assert.equal(view.imagePath, picture(index).path);
      assert.equal(view.sheetTitle(), (count > 1 ? (index + 1) + ' / ' + count + '  ' : '') + index + '.jpg');
      assert.equal(view.sheetBatch, batch);
      assert.equal(view.imageSource, 'data:image/png;base64,YWJj');
    };
    check(count - 1);
    await swipe(-80);
    check(count - 1);
    for (let i = count - 2; i >= 0; i--) { await swipe(80); check(i); }
    await swipe(80);
    check(0);
    for (let i = 1; i < count; i++) { await swipe(-80); check(i); }
    assert.equal(calls.length, count);
  });
}

test('duplicate paths retain positions, other messages require separate reads and stale rows cannot open', async () => {
  const { view, message, open, swipe, calls } = fixture();
  message.images[1] = picture(0);
  await open(1);
  assert.equal(view.imageIndex, 1);
  await swipe(80);
  assert.equal(view.imageIndex, 0);
  const second = { ...message, id: 'second' };
  await open(0, second);
  await open(0, { ...message, threadId: 'other' });
  await open(0, { ...message, groupId: 'other' });
  assert.equal(calls.length, 1);
  view.messages.push(second);
  await open(0, second);
  assert.equal(calls.length, 2);
});

test('horizontal paging leaves downward drags to the sheet, pinch cancels it and zoom only pans', async () => {
  const { view, open, swipe } = fixture();
  assert.match(page, /PanGesture\(\{ fingers: 1, direction: PanDirection.Horizontal, distance: \d+ \}\).tag\('group-page'\)/);
  const judge = tag => view.judgeGesture({ type: 'pan', tag });
  await open();
  assert.equal(judge(), 0);
  assert.equal(judge('group-page'), 1);
  await swipe(-50, 80);
  await swipe(-10);
  assert.equal(view.imageIndex, 0);
  view.imageDecoded(view.preview, view.imagePath)({ width: 200, height: 200 });
  view.beginSwipe();
  view.beginPinch({ scale: 1, pinchCenterX: 100, pinchCenterY: 100 });
  assert.equal(judge('group-page'), 0);
  view.pinchStart = undefined;
  await view.endSwipe({ offsetX: -80, offsetY: 0 });
  assert.equal(view.imageIndex, 0);
  view.beginPinch({ scale: 6, pinchCenterX: 100, pinchCenterY: 100 });
  assert.equal(judge(), 0);
  view.pinchStart = undefined;
  assert.equal(judge(), 1);
  assert.equal(judge('group-page'), 0);
  view.panStart = view.zoom;
  view.updatePan({ offsetX: -80, offsetY: 17 });
  await swipe(-80);
  assert.deepEqual(view.zoom, { scale: 4, offsetX: -80, offsetY: 17 });
  assert.equal(view.imageIndex, 0);
  view.setZoom(1, 0, 0);
  await swipe(-80);
  assert.equal(view.imageIndex, 1);
  assert.deepEqual(view.zoom, { scale: 1, offsetX: 0, offsetY: 0 });
  assert.equal(view.panStart, undefined);
  assert.equal(view.imageW, 0);
});

test('late RPC, completion and decode failure cannot alter a newer page or warm its cache', async () => {
  const { view, groups, open, swipe } = fixture();
  const gate = Promise.withResolvers();
  let reads = 0;
  groups.readImage = async image => ++reads === 1 ? gate.promise : image.name;
  const first = open();
  const failed = view.imageDecodeError(view.preview, view.imagePath);
  const decoded = view.imageDecoded(view.preview, view.imagePath);
  await swipe(-80);
  gate.resolve('stale');
  await first;
  failed();
  decoded({ width: 10, height: 30 });
  assert.equal(view.imageW, 0);
  assert.equal(view.imageProblem, '');
  assert.equal(view.imageSource, '1.jpg');
  await swipe(80);
  assert.equal(view.imageSource, '0.jpg');
  assert.equal(reads, 3);
});

for (const change of ['group', 'topic', 'pairing', 'disconnect', 'epoch', 'host', 'close', 'back', 'exit']) {
  test(change + ' clears the preview and rejects outstanding results', async () => {
    const { view, open, swipe, live, groups, group } = fixture();
    await open();
    assert.ok(view.previews.get(view.imageKey));
    const gate = Promise.withResolvers();
    groups.readImage = () => gate.promise;
    const task = swipe(-80);
    switch (change) {
      case 'group': view.pick({ ...group, id: 'other' }); break;
      case 'topic': view.pick(group, 'other'); break;
      case 'pairing': live.profile.cacheIncarnation = 'new'; view.syncHost(); break;
      case 'disconnect': live.state = ConnectionState.Idle; view.syncHost(); break;
      case 'epoch': live.connectionEpoch++; view.syncHost(); break;
      case 'host': view.hostId = 'other'; view.hostChanged(); break;
      case 'close': view.sheetOptions(view.sheetBatch).onWillDismiss({ dismiss: noop }); break;
      case 'back': view.back(); break;
      case 'exit': view.deactivate(); break;
    }
    assert.equal(view.previews, undefined);
    assert.equal(view.imageMessage, undefined);
    gate.resolve('stale');
    await task;
    assert.equal(view.imageSource, '');
    assert.equal(view.imageProblem, '');
    assert.equal(view.previews, undefined);
  });
}

test('live pairing and permission checks apply before cached reads and on RPC completion', async () => {
  const { view, live, groups, open, swipe } = fixture();
  await open();
  const gate = Promise.withResolvers();
  groups.readImage = () => gate.promise;
  const task = swipe(-80);
  live.profile.cacheIncarnation = 'other';
  await swipe(80);
  assert.equal(view.imageIndex, 1);
  gate.resolve('stale');
  await task;
  assert.equal(view.imageSource, '');
  live.profile.cacheIncarnation = 'pair';
  view.capabilities = [];
  await swipe(80);
  assert.equal(view.imageSource, '');
});

test('identical paths cannot collide across rooms, pairings, hosts, messages or author roles', async () => {
  const { view, open, group, message } = fixture();
  await open();
  const cache = view.previews;
  const lookup = (id = message.id, author = 'owner') =>
    cache.get(cache.key(view.roomScope(), id, author, picture(0).path));
  assert.ok(lookup());
  assert.equal(lookup('second'), undefined);
  assert.equal(lookup(message.id, 'bot'), undefined);
  for (const [field, other] of [['group', { ...group, id: 'different' }], ['thread', 'topic'],
    ['hostId', 'other-host'], ['pairing', 'other-pair'], ['connection', 2], ['roomGeneration', 2]]) {
    const before = view[field];
    view[field] = other;
    assert.equal(lookup(), undefined, field);
    view[field] = before;
  }
});

test('cache limits entries and bytes and evicts the least recently displayed image', () => {
  const cache = new room.GroupImagePreviews();
  const put = (k, source = 'x') => cache.put(k, { source, thumbnail: false, pending: false });
  for (let i = 0; i < 12; i++) put(String(i));
  assert.ok(cache.get('0'));
  put('12');
  assert.equal(cache.get('1'), undefined);
  assert.ok(cache.get('0'));
  put('a', 'x'.repeat(5 * 1024 * 1024));
  put('b', 'y'.repeat(5 * 1024 * 1024));
  assert.equal(cache.get('a'), undefined);
  assert.ok(cache.get('b'));
  put('too big', 'z'.repeat(9 * 1024 * 1024));
  assert.equal(cache.get('too big'), undefined);
});

for (const mode of ['receipt', 'history', 'deferred']) {
  test(mode + ' gates uploaded thumbnails on the exact owner echo and fetches detail only on zoom', async () => {
    const { view, open, message, groups, calls, group } = fixture(1);
    view.attachments = [{ uri: 'picked', image: true, name: 'photo.jpg', transfer: { phase: 'queued', percent: 0 } }];
    groups.preparePost = (target, threadId, text, images) => ({
      groupId: target.id, threadId, messageId: message.id, revision: 1, text, images
    });
    groups.send = async post => {
      assert.equal(view.attachments[0].thumbnail, thumb);
      assert.equal(view.drafts.get(view.roomKey()).attachments[0].thumbnail, undefined);
      const key = view.previews.key(view.roomScope(), post.messageId, 'owner', post.images[0]);
      assert.equal(view.previews.get(key), undefined);
      return mode === 'receipt';
    };
    await view.send();
    if (mode !== 'receipt') {
      if (mode === 'deferred') view.deferHeld();
      const key = view.previews.key(view.roomScope(), message.id, 'owner', picture(0).path);
      const history = async row => {
        groups.read = async () => ({ group, messages: [row], hasEarlier: false });
        await Page.prototype.load.call(view);
      };
      for (const diff of [{ author: { kind: 'bot' } }, { text: 'changed' }, { images: [picture(1)] }]) {
        await history({ ...message, ...diff });
        assert.equal(view.previews.get(key), undefined);
      }
      await history(message);
    }
    assert.equal(view.held, undefined);
    assert.deepEqual(view.deferred, []);
    await open();
    assert.equal(view.imageSource, thumb);
    assert.equal(calls.length, 0);
    view.setZoom(2, 0, 0);
    view.upgradeThumbnail();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(calls.length, 1);
    assert.equal(view.imageSource, 'data:image/png;base64,YWJj');
    view.imageDecodeError(view.preview, view.imagePath)();
    assert.equal(view.imageSource, thumb);
  });
}

test('closing before an owner echo discards the staged derivative even if confirmation arrives later', async () => {
  const { view, group, message, open, calls, groups } = fixture(1);
  view.attachments = [{ uri: 'picked', image: true, name: 'photo.jpg', transfer: { phase: 'queued', percent: 0 } }];
  groups.preparePost = (target, threadId, text, images) => ({
    groupId: target.id, threadId, messageId: message.id, revision: 1, text, images
  });
  groups.send = async () => false;
  await view.send();
  assert.ok(view.held);
  const other = { ...message, id: 'other', sequence: 2 };
  view.messages = [other];
  await open(0, other);
  assert.equal(calls.length, 1);
  view.back();
  assert.equal(view.attachments[0].thumbnail, undefined);
  groups.read = async () => ({ group, messages: [message], hasEarlier: false });
  await Page.prototype.load.call(view);
  assert.equal(view.held, undefined);
  await open();
  assert.equal(calls.length, 2);
});

test('invalid receipts and failed retries never reuse a previous derivative', async () => {
  const { view, group } = fixture();
  const ready = { uri: 'picked', image: true, thumbnail: thumb, transfer: { phase: 'ready', percent: 100 } };
  let items = [ready];
  await assert.rejects(room.uploadGroupAttachments({}, group, view.capabilities, items, () => true,
    async (_, _id, item) => {
      assert.equal(item.thumbnail, undefined);
      item.thumbnail = thumb;
      return { path: '/bad', byteLength: 1 };
    }, (uri, phase, stored, thumbnail) => {
      items = room.groupTransfer(items, uri, phase, 0, stored, thumbnail);
    }), { code: 'protocol' });
  assert.equal(items[0].transfer.phase, 'failed');
  assert.equal(items[0].thumbnail, undefined);
});

test('group cards share confirmed previews with the viewer and reject changed author or room during a read', async () => {
  const { view, message, open, calls, groups } = fixture();
  const reads = view.groupReads();
  const id = { hostId: 'h', sessionId: JSON.stringify([message.id, message.author.kind, message.author.id]),
    worktreeId: view.roomScope(), connectionEpoch: 0, source: picture(0).path };
  const pixels = [];
  const subscribe = () => reads.request({ ...id }, true, true, {
    onLoaded: p => pixels.push(p.data), onFailed: () => pixels.push('failed') });
  const ticket = subscribe();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(pixels.length, 1);
  assert.match(pixels[0], /^data:image/);
  await open();
  assert.equal(view.imageSource, pixels[0]);
  assert.equal(calls.length, 1);
  ticket.cancel();
  message.author.kind = 'bot';
  subscribe();
  assert.equal(pixels.at(-1), 'failed');
  message.author.kind = 'owner';
  const gate = Promise.withResolvers();
  groups.readImage = () => gate.promise;
  id.source = picture(1).path;
  subscribe();
  view.pick(view.group, 'new-thread');
  gate.resolve('data:image/png;base64,AAEC');
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(pixels.length, 2);
  assert.equal(view.previews, undefined);
});

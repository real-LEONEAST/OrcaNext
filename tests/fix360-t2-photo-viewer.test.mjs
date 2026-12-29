import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { SentImagePreviews } from '../entry/src/main/ets/storage/SentImagePreviews.ets';
import { attachmentRpc } from '../entry/src/main/ets/ui/models/AttachmentDelivery.ets';
import { photoGallery, photoLayout } from '../entry/src/main/ets/ui/models/PhotoLayout.ets';
import * as zoom from '../entry/src/main/ets/ui/models/ImageZoom.ets';
import * as reads from '../entry/src/main/ets/ui/models/ChatImageReads.ets';

const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const pane = ui('ChatPane'), sheet = ui('ChatMediaSheet'), message = ui('ChatMessage');
function component(methods) {
  const code = ts.transpile('class View {\n' + methods.replace(/@\w+(?:\('[^']+'\))?\s+/g, '') + '\n}',
    { target: ts.ScriptTarget.ES2022 });
  return (extra = {}) => {
    const deps = { ...reads, ...zoom, pairingScope, attachmentRpc, photoGallery, CHAT_THUMBNAIL_LIMIT: 512,
      webview: { WebviewController: class {} }, AppStorage: { get: () => false }, REDUCED_EFFECTS_STORAGE_KEY: '',
      localized: String, $r: String, DISCLOSURE_MS: 160, motionAnimateParam: () => ({}),
      GestureControl: { GestureType: { PAN_GESTURE: 'pan' } },
      GestureJudgeResult: { CONTINUE: 'allow', REJECT: 'reject' }, ...extra };
    return Function(...Object.keys(deps), code + '\nreturn new View();')(...Object.values(deps));
  };
}
const makeMessage = component(message.match(/^  private openPhoto\([^]*?^  }/m)[0]);
const makePane = component(pane.slice(pane.indexOf('  private openMedia('), pane.indexOf('  private timelineReady(')));
const makeSheet = component(sheet.split('export struct ChatMediaSheet {')[1].split('  build() {')[0]);
const makeThumb = component(sheet.split('export struct ChatImageThumbnail {')[1].split('  @Builder')[0]);
const local = 'data:image/jpeg;base64,AAEC';
const remote = 'data:image/png;base64,AAEC';
const path = i => '/home/agent-session-attachments/123e4567-e89b-12d3-a456-426614174000/' + i + '.png';
const media = (source, title = source, allowOutsideWorktree = false) => ({ kind: 'image', source, title, allowOutsideWorktree });
const gallery = (count, index = 0) => ({ images: Array.from({ length: count }, (_, i) => media(path(i), 'photo ' + i)), index });

for (const n of [1, 2, 4]) {
  test('all collapsed and expanded section taps keep their occurrence and permissions for ' + n + ' photos', () => {
    const { images } = gallery(n);
    if (n > 1) images[1] = media(images[0].source, 'duplicate', true);
    const sections = images.map(media => ({ image: true, media }));
    sections.splice(1, 0, { kind: 'markdown' });
    sections.splice(4, 0, { image: true }, { media: media('https://example.invalid/x.png') });
    const layout = photoLayout(sections, true);
    const opened = [];
    const row = Object.assign(makeMessage(), { online: true, canOpenMedia: true, row: { value: { sections } },
      onMedia: (item, group) => opened.push([item, group]) });
    for (const index of [...layout.stack, ...layout.photos]) {
      const clicked = sections[index].media;
      if (!clicked || !images.includes(clicked)) {
        assert.equal(photoGallery(sections, index), undefined);
        continue;
      }
      row.openPhoto(index, clicked);
      assert.deepEqual(opened.at(-1), [clicked, { images, index: images.indexOf(clicked) }]);
    }
    assert.equal(opened.length, n + Math.min(3, n));
    const group = opened.at(-1)[1];
    images[0].source = 'changed.png';
    assert.equal(group.images[0].source, path(0));
    row.openPhoto(0, group.images[0]);
    assert.equal(opened.length, n + Math.min(3, n));
  });
}

test('only user photos use the deck, which opens the selected occurrence and preserves single-image proportions', () => {
  const deck = ui('PhotoDeck');
  assert.match(message, /PhotoDeck\(\{ photos: this\.layoutPhotos\(\)\.photos\.map[^]*?this\.openPhoto\(this\.layoutPhotos\(\)\.photos\[position\], media\)/);
  assert.match(deck, /userPhoto: true[^]*?this\.select\(index\)/);
  assert.doesNotMatch(message, /userPhoto: true/);
  assert.match(sheet, /aspectRatio\(this\.card \? 1\.2 : this\.userPhoto \? this\.ratio : 4 \/ 3\)/);
  assert.match(sheet, /Math\.min\(200, 240 \* this\.ratio\)/);
  assert.match(sheet, /PanGesture\(\{ fingers: 1, direction: PanDirection\.Horizontal,[^]*?\.tag\('photoPage'\)[^]*?finishSwipe\(event\)/);
  assert.match(sheet, /this\.photoIndex \+ 1[^]*?' \/ '[^]*?this\.gallery\.images\.length/);
});

function fixture(group = gallery(1), { sent = true, read, decode, thumbnail } = {}) {
  const calls = [], pixels = [], releaseLog = [];
  const host = { state: ConnectionState.Connected, connectionEpoch: 2, profile: { hostId: 'h', publicKeyB64: 'fixture' } };
  const rpc = {
    readChatImage: async (tree, source) => { calls.push([tree, source]); return read ? read(source) : remote; },
    readWorktree: async id => ({ id, path: '/workspace' })
  };
  const sentImages = new SentImagePreviews();
  const service = { getHostSnapshot: () => host, rpcFor: () => rpc, sentImages };
  const identity = { hostId: 'h', connectionEpoch: 2, sessionId: 's', worktreeId: 'tree', online: true };
  const previewIdentity = pairingScope(host.profile);
  if (sent) sentImages.remember('h', previewIdentity, 's', group.images.map(image => ({
    image: true, thumbnail: local, transfer: { phase: 'ready', uploaded: { path: image.source } }
  })), false);
  function bitmap(uri, kind) {
    const picture = { uri, kind, released: 0, async release() {
      releaseLog.push({ kind, attached: [thumb.picture, view.picture, view.preview].includes(picture) });
      picture.released++;
    } };
    pixels.push(picture);
    return { picture, bytes: 64, width: kind === 'full' ? 1200 : 300, height: kind === 'full' ? 1600 : 400 };
  }
  const parent = Object.assign(makePane({ decodeChatThumbnail: async uri => {
    const pixel = bitmap(uri, 'borrowed');
    if (thumbnail) await thumbnail();
    return pixel;
  } }), identity, { service, previewIdentity, draft: {}, visible: true, active: true, generation: 1,
    chatCurrent: () => service.rpcFor('h') === rpc, botFolderWorkspaceId: '' });
  const imageReads = parent.imageReads = parent.createImageReads();
  parent.openMedia(group.images[group.index], group);
  const thumb = Object.assign(makeThumb(), identity, { visibleFlag: true, media: parent.media, imageReads, userPhoto: true });
  const view = Object.assign(makeSheet({ decodeChatImage: async (uri, limit) => {
    assert.equal(limit, 2048);
    const pixel = bitmap(uri, 'full');
    if (decode) await decode();
    return pixel;
  } }), identity, { imageHost: 'h', rpc: parent.mediaRpc, media: parent.media, imageReads, gallery: parent.gallery,
    imageCurrent: parent.mediaImageCurrent, getUIContext: () => ({ animateTo: (_, apply) => apply() }) });
  view.resizeViewport({ width: 300, height: 400 });
  const swipe = (offsetX, offsetY = 0) => {
    if (view.judgeGesture({ type: 'pan', tag: 'photoPage' }, { offsetX, offsetY }) !== 'allow') return;
    view.swipeFrom = view.photoIndex;
    view.finishSwipe({ offsetX, offsetY });
  };
  const close = () => {
    view.aboutToDisappear();
    thumb.aboutToDisappear();
    imageReads.clear();
    assert.ok(pixels.every(p => p.released === 1), 'every decoded bitmap released exactly once');
    assert.ok(releaseLog.every(event => !event.attached), 'release runs only after all views detach');
  };
  return { calls, pixels, parent, service, host, imageReads, view, thumb, swipe, close };
}

test('1x horizontal swipes change page without wrapping, vertical dismiss and magnified pan remain separate', async () => {
  const { view, swipe, close, calls } = fixture(gallery(4, 1));
  view.aboutToAppear();
  await settle();
  assert.equal(view.photoIndex, 1);
  assert.equal(view.mediaTitle(), 'photo 1');
  assert.equal(view.judgeGesture({ type: 'pan' }), 'reject');
  assert.equal(view.judgeGesture({ type: 'pan', tag: 'photoPage' }, { offsetX: 18, offsetY: 45 }), 'reject');
  swipe(40, 80);
  swipe(-12);
  assert.equal(view.photoIndex, 1);
  swipe(80);
  assert.equal(view.photoIndex, 0);
  assert.equal(view.mediaTitle(), 'photo 0');
  assert.ok(view.preview, 'already warmed on the previous page');
  swipe(80);
  assert.equal(view.photoIndex, 0);
  swipe(-70);
  swipe(-70);
  assert.equal(view.photoIndex, 2);
  const pinch = { scale: 1, pinchCenterX: 150, pinchCenterY: 200 };
  view.beginPinch(pinch);
  swipe(-60);
  assert.equal(view.photoIndex, 2);
  view.pinchStart = undefined;
  assert.equal(calls.length, 0);
  view.doubleTap({ fingerList: [] });
  assert.equal(view.zoom.scale, 2.5);
  assert.equal(view.judgeGesture({ type: 'pan' }), 'allow');
  view.panStart = view.zoom;
  view.updatePan({ offsetX: 500, offsetY: -500 });
  assert.deepEqual(view.zoom, { scale: 2.5, offsetX: 225, offsetY: -300 });
  swipe(-80);
  assert.equal(view.photoIndex, 2);
  await settle();
  assert.equal(calls.length, 1);
  view.doubleTap({ fingerList: [] });
  swipe(-80);
  swipe(-80);
  assert.equal(view.photoIndex, 3);
  assert.equal(view.mediaTitle(), 'photo 3');
  assert.equal(view.panStart, undefined);
  assert.deepEqual(view.zoom, { scale: 1, offsetX: 0, offsetY: 0 });
  await settle();
  close();
});

test('sent derivative opens without a host read, keeps preview on HD failure, and retries only on demand', async () => {
  let denied = true;
  const { view, thumb, calls, imageReads, close } = fixture(gallery(1), { read() {
    if (denied) throw new Error('denied');
    return remote;
  } });
  view.aboutToAppear();
  await settle();
  assert.equal(view.preview.uri, local);
  assert.equal(view.picture, undefined);
  assert.equal(view.judgeGesture({ type: 'pan', tag: 'photoPage' }), 'reject');
  assert.deepEqual(calls, []);
  thumb.load();
  const borrowed = thumb.picture;
  assert.equal(thumb.ratio, 0.75);
  assert.equal(view.preview, borrowed);
  await view.loadFullImage();
  assert.ok(view.problem);
  assert.equal(view.preview, borrowed);
  assert.equal(borrowed.released, 0);
  denied = false;
  await view.loadFullImage();
  assert.equal(view.picture.uri, remote);
  assert.equal(calls.length, 2);
  imageReads.clear();
  assert.equal(view.preview, undefined);
  assert.equal(thumb.picture, undefined);
  assert.equal(view.picture, undefined);
  close();
});

test('a live workspace thumbnail is borrowed synchronously until both views detach, never cached after', async () => {
  const { view, thumb, calls, close } = fixture({ images: [media('file.png')], index: 0 });
  thumb.load();
  await settle();
  view.aboutToAppear();
  const pixel = thumb.picture;
  assert.ok(pixel);
  assert.equal(view.preview, pixel);
  assert.equal(calls.length, 1);
  view.aboutToDisappear();
  assert.equal(pixel.released, 0);
  thumb.unload();
  assert.equal(pixel.released, 1);
  thumb.load();
  await settle();
  assert.equal(calls.length, 2);
  close();
});

test('a miss joins the thumbnail read and uses its transient original for HD without a second RPC', async () => {
  const gate = Promise.withResolvers();
  const { view, thumb, calls, close } = fixture(gallery(1), { sent: false, read: () => gate.promise });
  thumb.load();
  view.aboutToAppear();
  await settle();
  assert.equal(calls.length, 1);
  gate.resolve(remote);
  await settle();
  assert.equal(view.preview, thumb.picture);
  assert.equal(view.picture.kind, 'full');
  assert.equal(calls.length, 1);
  close();
});

test('a page turn promotes a pending neighbour instead of canceling and downloading it again', async () => {
  const gate = Promise.withResolvers();
  const { view, calls, swipe, close } = fixture(gallery(2), { sent: false, read: source =>
    source === path(1) ? gate.promise : remote });
  view.aboutToAppear();
  await settle();
  assert.equal(calls.length, 2);
  swipe(-80);
  assert.equal(view.photoIndex, 1);
  assert.equal(view.loading, true);
  gate.resolve(remote);
  await settle();
  assert.equal(view.picture.kind, 'full');
  assert.equal(calls.length, 2);
  close();
});

test('prefetch skips mutable paths and disabled caches', () => {
  const id = { hostId: 'h', connectionEpoch: 1, sessionId: 's', worktreeId: 't', source: path(1) };
  for (const config of [{ maxBytes: 0 }, { maxEntries: 1 }, { maxBytes: 2000 }]) {
    const queue = new reads.ChatImageReads({ ...config, read: () => assert.fail('unexpected prefetch') });
    assert.equal(queue.preheat(id, () => true, 1024 * 1024), undefined);
  }
  const queue = new reads.ChatImageReads({ read: () => assert.fail('unexpected prefetch') });
  assert.equal(queue.preheat({ ...id, source: 'mutable.png' }, () => true, 1024 * 1024), undefined);
});

test('duplicate paths with different permissions do not share previews or bypass workspace checks', async () => {
  const group = { images: [media('/outside/p.png', 'trusted', true), media('/outside/p.png', 'ordinary')], index: 0 };
  const { view, calls, swipe, close } = fixture(group);
  view.aboutToAppear();
  await settle();
  assert.ok(view.picture);
  swipe(-64);
  assert.deepEqual([view.imageW, view.imageH], [0, 0]);
  await settle();
  assert.equal(view.picture, undefined);
  assert.equal(view.preview, undefined);
  assert.ok(view.problem);
  assert.equal(calls.length, 1);
  swipe(64);
  await settle();
  assert.equal(view.mediaTitle(), 'trusted');
  close();
});

for (const change of ['page', 'close', 'pair', 'pair fault', 'session', 'tree', 'permission', 'epoch', 'draft', 'clear']) {
  test('HD decoding cannot publish to a stale ' + change + ' and cannot release a borrowed pixel', async () => {
    const gate = Promise.withResolvers();
    const { view, pixels, parent, host, swipe, imageReads, close } = fixture(gallery(2), { decode: () => gate.promise });
    view.aboutToAppear();
    await settle();
    const pending = view.loadFullImage();
    await settle();
    const old = view.preview;
    assert.ok(old);
    assert.equal(pixels.at(-1).kind, 'full');
    if (change === 'page') swipe(-75);
    if (change === 'close') view.aboutToDisappear();
    if (change === 'pair') host.profile.publicKeyB64 = 'other';
    if (change === 'pair fault') host.fault = { action: 'pair' };
    if (change === 'session') parent.sessionId = 'other';
    if (change === 'tree') parent.worktreeId = 'other';
    if (change === 'permission') view.gallery.images[0].allowOutsideWorktree = true;
    if (change === 'epoch') host.connectionEpoch++;
    if (change === 'draft') parent.draft.retired = true;
    if (change === 'clear') imageReads.clear();
    if (['session', 'tree', 'draft'].includes(change)) {
      parent.checkMediaTarget();
      assert.equal(view.preview, undefined);
    }
    gate.resolve();
    await pending;
    assert.equal(view.picture, undefined);
    assert.notEqual(view.preview, old);
    if (change === 'page') assert.ok(view.preview);
    else assert.equal(view.preview, undefined);
    assert.equal(pixels.find(p => p.kind === 'full').released, 1);
    close();
  });
}

test('invalidated preview decodes are discarded before cache insertion or display', async () => {
  const gate = Promise.withResolvers();
  const { view, pixels, host, close } = fixture(gallery(1), { thumbnail: () => gate.promise });
  view.aboutToAppear();
  await settle();
  host.connectionEpoch++;
  gate.resolve();
  await settle();
  assert.equal(view.preview, undefined);
  assert.equal(view.loading, false);
  assert.equal(pixels[0].released, 1);
  close();
});

test('a missing or unreadable sent derivative falls back once to the verified host and leaves failures retryable', async () => {
  for (const mode of ['miss', 'disk', 'corrupt', 'refused']) {
    let refused = mode === 'refused';
    const { parent, thumb, service, calls, close } = fixture(gallery(1), { sent: mode === 'corrupt',
      read: () => { if (refused) throw new Error('permission_denied'); return remote; } });
    if (mode === 'disk') service.sentImages.read = async () => { throw new Error('unavailable'); };
    if (mode === 'corrupt') {
      const decode = parent.decodeChatThumbnailSource.bind(parent);
      parent.decodeChatThumbnailSource = (data, active) => data === local ? Promise.reject(new Error('bad jpeg')) :
        decode(data, active);
    }
    thumb.load();
    await settle();
    assert.deepEqual(calls, [['tree', path(0)]]);
    if (refused) {
      assert.equal(thumb.picture, undefined);
      assert.equal(thumb.failed, true);
      assert.equal(thumb.loading, false);
      refused = false;
      thumb.load();
      await settle();
      assert.equal(calls.length, 2);
    }
    assert.equal(thumb.picture.uri, remote);
    close();
  }
});

test('a sent preview miss followed by cancellation, session switch or re-pair cannot deliver late pixels', async () => {
  for (const change of ['cancel', 'session', 'pair']) {
    const gate = Promise.withResolvers();
    const { thumb, calls, parent, host, pixels, close } = fixture(gallery(1), { sent: false, read: () => gate.promise });
    thumb.load();
    await settle();
    assert.equal(calls.length, 1);
    if (change === 'cancel') thumb.aboutToDisappear();
    if (change === 'session') parent.sessionId = 'another';
    if (change === 'pair') host.profile.cacheIncarnation = 'another';
    gate.resolve(remote);
    await settle();
    assert.equal(thumb.picture, undefined);
    assert.equal(pixels.length, 0);
    close();
  }
});

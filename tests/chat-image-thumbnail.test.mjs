import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import {
  ChatImageReads,
  allowedChatImageData,
  allowedChatImageSource,
  chatImageKey,
  immutableChatAttachment,
  safeImageFileName
} from '../entry/src/main/ets/ui/models/ChatImageReads.ets';

const root = new URL('../', import.meta.url);
const read = path => readFileSync(new URL(path, root), 'utf8').replaceAll('\r\n', '\n');
const pane = read('entry/src/main/ets/ui/ChatPane.ets');
const message = read('entry/src/main/ets/ui/ChatMessage.ets');
const mediaSheet = read('entry/src/main/ets/ui/ChatMediaSheet.ets');
const index = read('entry/src/main/ets/pages/Index.ets');

const ATTACHMENT = '/home/me/agent-session-attachments/123e4567-e89b-12d3-a456-426614174000/photo.png';
const OTHER_ATTACHMENT = '/home/me/agent-session-attachments/123e4567-e89b-12d3-a456-426614174000/other.png';
const WORKSPACE = 'assets/photo.png';
const PNG_DATA = 'data:image/png;base64,AAAA';

function identity(overrides = {}) {
  return {
    hostId: 'host-1',
    connectionEpoch: 1,
    sessionId: 'session-1',
    worktreeId: 'tree-1',
    source: ATTACHMENT,
    ...overrides
  };
}

function listener(loaded, failed = []) {
  return {
    onLoaded: pixel => loaded.push(pixel),
    onFailed: () => failed.push(true)
  };
}

test('image sources keep the existing address and MIME safety boundaries', () => {
  assert.equal(allowedChatImageSource(ATTACHMENT), true);
  assert.equal(allowedChatImageSource(WORKSPACE), true);
  assert.equal(allowedChatImageSource(PNG_DATA), true);
  for (const blocked of [
    '',
    'https://example.com/a.png',
    'http://example.com/a.png',
    'file:///etc/passwd',
    'content://media/pic',
    'blob:https://example.com/id',
    'ftp://example.com/a.png',
    'data:text/plain;base64,AAAA',
    'data:image/svg+xml;base64,AAAA',
    'data:image/png;base64,not-base64!',
    'a'.repeat(4097),
    'dir/bad\u0000.png'
  ]) {
    assert.equal(allowedChatImageSource(blocked), false, blocked);
  }
  assert.equal(allowedChatImageData(PNG_DATA), true);
  assert.equal(allowedChatImageData('data:text/plain;base64,AAAA'), false);
  assert.equal(allowedChatImageData('data:image/png;base64,'), false);
  assert.equal(allowedChatImageData(''), false);
});

test('only validated session attachments count as immutable cached images and labels never leak paths or data', () => {
  assert.equal(immutableChatAttachment(ATTACHMENT), true);
  assert.equal(immutableChatAttachment(OTHER_ATTACHMENT), true);
  assert.equal(immutableChatAttachment(WORKSPACE), false);
  assert.equal(immutableChatAttachment(PNG_DATA), false);
  assert.equal(immutableChatAttachment('/home/me/agent-session-attachments/not-a-uuid/photo.png'), false);
  assert.equal(immutableChatAttachment('/home/me/agent-session-attachments/123e4567-e89b-12d3-a456-426614174000/../photo.png'), false);

  assert.equal(safeImageFileName('/tmp/agent-session-attachments/u/截图 1.PNG', ATTACHMENT), '截图 1.PNG');
  assert.equal(safeImageFileName('', WORKSPACE), 'photo.png');
  assert.equal(safeImageFileName('photo.png', ATTACHMENT), 'photo.png');
  assert.equal(safeImageFileName('data:image/png;base64,AAAA', 'data:image/png;base64,AAAA'), '');
  assert.equal(safeImageFileName('C:\\temp\\photo.png', ATTACHMENT), 'photo.png');
  assert.equal(safeImageFileName('bad\u0000name.png', ''), '');
  assert.equal(safeImageFileName('https://example.com/photo.png', ''), 'photo.png');

  const base = identity();
  assert.equal(chatImageKey(base), chatImageKey(identity()));
  const keys = new Set([
    chatImageKey(base),
    chatImageKey(identity({ hostId: 'host-2' })),
    chatImageKey(identity({ connectionEpoch: 2 })),
    chatImageKey(identity({ sessionId: 'session-2' })),
    chatImageKey(identity({ worktreeId: 'tree-2' })),
    chatImageKey(identity({ source: OTHER_ATTACHMENT }))
  ]);
  assert.equal(keys.size, 6, 'host, epoch, session, worktree and source isolate image reads');
});

test('reads run at most two at a time and merge in-flight requests for the same identity', async () => {
  const pending = [];
  const releases = [];
  let pixelId = 0;
  const reads = new ChatImageReads({
    read: ({ source }, active) => {
      const deferred = Promise.withResolvers();
      pending.push({ source, active, deferred });
      return deferred.promise;
    },
    decode: async () => ({ pixel: { id: ++pixelId }, bytes: 50 }),
    release: pixel => releases.push(pixel)
  });
  const loadedA = [];
  const loadedB = [];
  const loadedC = [];
  const failed = [];
  const ticketA1 = reads.request(identity({ source: 'workspace-a.png' }), true, true, listener(loadedA, failed));
  const ticketA2 = reads.request(identity({ source: 'workspace-a.png' }), true, true, listener(loadedA, failed));
  const ticketB = reads.request(identity({ source: 'workspace-b.png' }), true, true, listener(loadedB, failed));
  const ticketC = reads.request(identity({ source: 'workspace-c.png' }), true, true, listener(loadedC, failed));

  assert.equal(pending.length, 2, 'third source waits for a slot');
  assert.deepEqual(pending.map(item => item.source), ['workspace-a.png', 'workspace-b.png']);
  assert.equal(loadedA.length, 0);

  pending[0].deferred.resolve(PNG_DATA);
  await settle();
  assert.equal(loadedA.length, 2, 'both merged callers receive the shared thumbnail');
  assert.equal(loadedA[0], loadedA[1]);
  assert.equal(pending.length, 3, 'queued source starts once a slot frees');
  assert.equal(pending[2].source, 'workspace-c.png');

  pending[1].deferred.resolve(PNG_DATA);
  pending[2].deferred.resolve(PNG_DATA);
  await settle();
  assert.equal(loadedB.length, 1);
  assert.equal(loadedC.length, 1);
  assert.equal(failed.length, 0);

  ticketA1.cancel();
  assert.equal(releases.length, 0, 'merged pixel stays alive for the other caller');
  ticketA2.cancel();
  ticketB.cancel();
  ticketC.cancel();
  assert.equal(releases.length, 3, 'uncached workspace pixels release after their last viewer leaves');

  const before = pending.length;
  reads.request(identity({ source: 'workspace-d.png' }), false, true, listener(loadedB, failed));
  reads.request(identity({ source: 'workspace-d.png' }), true, false, listener(loadedB, failed));
  reads.request(identity({ source: 'https://example.com/d.png' }), true, true, listener(loadedB, failed));
  assert.equal(pending.length, before, 'offline, invisible and remote sources never issue reads');
  assert.equal(failed.length, 3);
});

test('immutable attachments cache by identity with entry and byte limits while workspace and inline images do not persist', async () => {
  let pixelId = 0;
  const released = [];
  const reads = [];
  const loaded = [];
  const cache = new ChatImageReads({
    read: async ({ source }) => {
      reads.push(source);
      return PNG_DATA;
    },
    decode: async () => ({ pixel: { id: ++pixelId }, bytes: 100 }),
    release: pixel => released.push(pixel),
    maxEntries: 2,
    maxBytes: 150
  });
  const collect = listener(loaded);
  const base = identity();

  const first = cache.request(base, true, true, collect);
  await settle();
  assert.equal(reads.length, 1);
  assert.equal(loaded.length, 1);
  first.cancel();
  assert.equal(released.length, 0, 'cached immutable attachment survives losing its viewer');

  const hit = cache.request(identity(), true, true, collect);
  assert.equal(reads.length, 1, 'same identity is a synchronous cache hit');
  assert.equal(loaded.length, 2);
  assert.equal(loaded[1], loaded[0]);
  hit.cancel();

  for (const change of [{ hostId: 'host-2' }, { connectionEpoch: 2 }, { sessionId: 'session-2' }, { worktreeId: 'tree-2' }]) {
    const before = reads.length;
    const ticket = cache.request(identity({ ...base, ...change }), true, true, collect);
    await settle();
    assert.equal(reads.length, before + 1, `identity change misses: ${JSON.stringify(change)}`);
    ticket.cancel();
  }
  assert.ok(released.length >= 1, 'byte limit evicts older attachments');

  const workspaceTicket = cache.request(identity({ source: WORKSPACE }), true, true, collect);
  await settle();
  const workspaceReads = reads.length;
  workspaceTicket.cancel();
  assert.equal(released.at(-1), loaded.at(-1), 'workspace pixel releases when its viewer leaves');
  const workspaceAgain = cache.request(identity({ source: WORKSPACE }), true, true, collect);
  await settle();
  assert.equal(reads.length, workspaceReads + 1, 'workspace images are not kept in the long-term cache');
  workspaceAgain.cancel();

  const inlineTicket = cache.request(identity({ source: PNG_DATA }), true, true, collect);
  await settle();
  const inlineReads = reads.length;
  inlineTicket.cancel();
  const inlineAgain = cache.request(identity({ source: PNG_DATA }), true, true, collect);
  await settle();
  assert.equal(reads.length, inlineReads + 1, 'inline data is decoded again rather than cached as an attachment');
  inlineAgain.cancel();
});

test('cache entry limits and eviction keep displayed pixels alive until their last viewer cancels', async () => {
  let pixelId = 0;
  const released = [];
  const calls = [];
  const loaded = [];
  const entries = new ChatImageReads({
    read: async ({ source }) => {
      calls.push(source);
      return PNG_DATA;
    },
    decode: async () => ({ pixel: { id: ++pixelId }, bytes: 10 }),
    release: pixel => released.push(pixel),
    maxEntries: 1,
    maxBytes: 1000
  });
  const collect = listener(loaded);
  const first = entries.request(identity(), true, true, collect);
  await settle();
  first.cancel();
  const second = entries.request(identity({ source: OTHER_ATTACHMENT }), true, true, collect);
  await settle();
  second.cancel();
  assert.equal(released.length, 1, 'entry limit evicts and releases the older attachment');
  const again = entries.request(identity(), true, true, collect);
  await settle();
  again.cancel();
  assert.equal(calls.length, 3);
  assert.equal(released.length, 2);

  let liveId = 0;
  const liveReleased = [];
  const live = new ChatImageReads({
    read: async () => PNG_DATA,
    decode: async () => ({ pixel: { id: ++liveId }, bytes: 10 }),
    release: pixel => liveReleased.push(pixel),
    maxEntries: 1,
    maxBytes: 1000
  });
  const inUse = live.request(identity(), true, true, collect);
  await settle();
  const replacement = live.request(identity({ source: OTHER_ATTACHMENT }), true, true, collect);
  await settle();
  assert.equal(liveReleased.length, 0, 'in-use evicted pixel cannot be released under a viewer');
  inUse.cancel();
  assert.equal(liveReleased.length, 1);
  replacement.cancel();
  assert.equal(liveReleased.length, 1, 'still-cached replacement waits for cache clear');
  live.clear();
  assert.equal(liveReleased.length, 2);
});

test('offscreen cancellation and disconnect clear discard late results and release pixel maps', async () => {
  const released = [];
  const loaded = [];
  const failed = [];
  const pendingRead = Promise.withResolvers();
  let decodeCalls = 0;
  const early = new ChatImageReads({
    read: () => pendingRead.promise,
    decode: async () => {
      decodeCalls++;
      return { pixel: { id: 'never' }, bytes: 10 };
    },
    release: pixel => released.push(pixel)
  });
  const earlyTicket = early.request(identity(), true, true, listener(loaded, failed));
  earlyTicket.cancel();
  pendingRead.resolve(PNG_DATA);
  await settle();
  assert.equal(decodeCalls, 0, 'a canceled read never decodes the late payload');
  assert.equal(loaded.length, 0);
  assert.equal(failed.length, 0);
  assert.equal(released.length, 0);

  const pendingDecode = Promise.withResolvers();
  let latePixel = null;
  const duringDecode = new ChatImageReads({
    read: async () => PNG_DATA,
    decode: () => pendingDecode.promise,
    release: pixel => released.push(pixel)
  });
  const decodeTicket = duringDecode.request(identity(), true, true, listener(loaded, failed));
  await settle();
  decodeTicket.cancel();
  latePixel = { id: 'late' };
  pendingDecode.resolve({ pixel: latePixel, bytes: 10 });
  await settle();
  assert.deepEqual(released, [latePixel], 'late decoded bitmap is released instead of delivered or cached');
  assert.equal(loaded.length, 0);

  let cacheId = 0;
  let cacheReads = 0;
  const cleared = [];
  const cache = new ChatImageReads({
    read: async () => {
      cacheReads++;
      return PNG_DATA;
    },
    decode: async () => ({ pixel: { id: ++cacheId }, bytes: 10 }),
    release: pixel => cleared.push(pixel)
  });
  const cachedTicket = cache.request(identity(), true, true, listener(loaded, failed));
  await settle();
  cachedTicket.cancel();
  cache.clear();
  assert.equal(cleared.length, 1, 'disconnect releases cached attachment pixels');
  const reread = cache.request(identity(), true, true, listener(loaded, failed));
  await settle();
  assert.equal(cacheReads, 2, 'clear invalidates cache entries');
  reread.cancel();

  const clearRead = Promise.withResolvers();
  const clearDecode = Promise.withResolvers();
  const clearReleased = [];
  const clearLoaded = [];
  const disconnecting = new ChatImageReads({
    read: () => clearRead.promise,
    decode: () => clearDecode.promise,
    release: pixel => clearReleased.push(pixel)
  });
  disconnecting.request(identity(), true, true, listener(clearLoaded, failed));
  clearRead.resolve(PNG_DATA);
  await settle();
  disconnecting.clear();
  const clearPixel = { id: 'clear' };
  clearDecode.resolve({ pixel: clearPixel, bytes: 10 });
  await settle();
  assert.deepEqual(clearReleased, [clearPixel], 'disconnect releases a bitmap that finishes decoding later');
  assert.equal(clearLoaded.length, 0);
});

test('errors and rejected payloads are not cached and online retries issue fresh reads', async () => {
  let attempt = 0;
  const loaded = [];
  const failed = [];
  const decodes = [];
  const reads = new ChatImageReads({
    read: async () => {
      attempt++;
      if (attempt === 1) {
        throw new Error('connection dropped');
      }
      if (attempt === 2) {
        return 'data:text/plain;base64,AAAA';
      }
      return PNG_DATA;
    },
    decode: async data => {
      decodes.push(data);
      return { pixel: { attempt }, bytes: 20 };
    },
    release: () => {}
  });
  const collect = listener(loaded, failed);
  const first = reads.request(identity(), true, true, collect);
  await settle();
  assert.equal(failed.length, 1);
  assert.equal(loaded.length, 0);
  assert.equal(decodes.length, 0);
  first.cancel();
  const second = reads.request(identity(), true, true, collect);
  await settle();
  assert.equal(failed.length, 2, 'invalid MIME payloads fail before decoding');
  assert.equal(decodes.length, 0);
  second.cancel();
  const third = reads.request(identity(), true, true, collect);
  await settle();
  assert.equal(loaded.length, 1);
  assert.deepEqual(decodes, [PNG_DATA]);
  third.cancel();

  let decodeAttempt = 0;
  const failed2 = [];
  const loaded2 = [];
  const decodeRetry = new ChatImageReads({
    read: async () => PNG_DATA,
    decode: async () => {
      decodeAttempt++;
      return decodeAttempt === 1 ? undefined : { pixel: { ok: true }, bytes: 5 };
    },
    release: () => {}
  });
  const collect2 = listener(loaded2, failed2);
  const bad = decodeRetry.request(identity(), true, true, collect2);
  await settle();
  assert.equal(failed2.length, 1);
  bad.cancel();
  const retry = decodeRetry.request(identity(), true, true, collect2);
  await settle();
  assert.equal(failed2.length, 1);
  assert.equal(loaded2.length, 1);
  assert.equal(decodeAttempt, 2);
  retry.cancel();

  const offlineFailed = [];
  reads.request(identity({ source: WORKSPACE }), false, true, listener(loaded, offlineFailed));
  assert.equal(offlineFailed.length, 1);
});

test('images of every role route before the generic button and list keys reload a replaced same-slot image', () => {
  const messageAt = message.indexOf('message() {');
  assert.ok(messageAt > -1);
  const body = message.slice(messageAt, message.indexOf('build() {', messageAt));
  const markdownAt = body.indexOf("sections[index].kind === 'markdown'");
  const imageAt = body.indexOf("else if (this.row.value.sections[index].media?.kind === 'image')");
  const mediaAt = body.indexOf('this.row.value.sections[index].media && this.canOpenMedia');
  const disclosureAt = body.indexOf('ChatDisclosure({ section: this.row.value.sections[index]', mediaAt);
  assert.ok(markdownAt > -1 && imageAt > markdownAt && mediaAt > imageAt && disclosureAt > mediaAt);
  assert.match(body, /ChatImageThumbnail\(\{ media: this\.imageMedia\(index\), imageReads: this\.imageReads,\s*hostId: this\.hostId, sessionId: this\.sessionId, worktreeId: this\.worktreeId,\s*connectionEpoch: this\.connectionEpoch, online: this\.online,\s*canOpenMedia: this\.canOpenMedia, onMedia: this\.onMedia \}\)/);
  assert.match(body, /Button\(this\.row\.value\.sections\[index\]\.title \+ ' · ' \+ this\.row\.value\.sections\[index\]\.media!\.title[\s\S]*?this\.onMedia\(this\.row\.value\.sections\[index\]\.media!\)/);
  assert.match(body, /\}, \(index: number\) => JSON\.stringify\(\[index, this\.row\.value\.sections\[index\]\.kind,\s*this\.row\.value\.sections\[index\]\.media\?\.kind \?\? '', this\.row\.value\.sections\[index\]\.media\?\.source \?\? '',\s*this\.row\.value\.sections\[index\]\.media\?\.title \?\? '',\s*this\.row\.value\.sections\[index\]\.media\?\.allowOutsideWorktree === true\]\)\)/);
  assert.match(message, /section\.media\.kind !== 'image' && this\.canOpenMedia[\s\S]*?agent22_media_open_visual/);
  assert.doesNotMatch(message, /agent22_media_open_image/);
  const mail = message.slice(message.indexOf('struct ChatMailRow'), message.indexOf('export struct ChatMessage'));
  assert.match(mail, /media\?\.kind === 'image'\) \{\s*ChatImageThumbnail\(\{[\s\S]*?imageReads: this\.imageReads,[\s\S]*?onMedia: this\.onMedia/);
  assert.match(message, /private imageMedia\(index: number\): ChatMediaRef \{\s*const media = this\.row\.value\.sections\[index\]\.media;\s*return media \?\? \{ kind: 'image', source: '', title: '' \};\s*\}/);
});

test('thumbnail view bounds size, keeps safe names, releases on leave and opens the full-size media on tap', () => {
  const view = mediaSheet.slice(mediaSheet.indexOf('export struct ChatImageThumbnail'));
  assert.match(view, /constraintSize\(\{ maxWidth: 200 \}\)/);
  assert.match(view, /\.aspectRatio\(this\.card \? 1\.2 : 4 \/ 3\)/);
  assert.match(view, /\.objectFit\(this\.card \? ImageFit\.Cover : ImageFit\.Contain\)/);
  assert.equal(view.match(/\.borderRadius\(RADIUS\.control\)\.clip\(true\)/g)?.length, 2);
  assert.equal(view.match(/\.backgroundColor\(this\.userPhoto \? Color\.Transparent : \$r\('app\.color\.orca_panel'\)\)/g)?.length, 1);
  assert.equal(view.match(/\.border\(\{ width: this\.userPhoto \? 0 : 0\.5, color: \$r\('app\.color\.orca_border_subtle'\) \}\)/g)?.length, 1);
  assert.match(view, /\.clip\(true\)/);
  assert.match(view, /\.maxLines\(2\)/);
  assert.match(view, /safeImageFileName\(this\.media\.title, this\.media\.source\)/);
  assert.doesNotMatch(view, /Text\(this\.media\./);
  assert.doesNotMatch(view, /accessibilityText\(this\.media\./);
  assert.match(view, /localized\(\$r\('app\.string\.agent22_media_open_image'\)\) \+ '，' \+ this\.displayName\(\)/);
  assert.match(view, /onClick\(\(\) => this\.openImage\(\)\)/);
  assert.match(view, /@Watch\('onMediaChanged'\)/);
  assert.match(view, /@Watch\('onConnectionChanged'\)/);
  assert.match(view, /if \(!this\.visibleFlag \|\| !this\.online\) \{\s*return;\s*\}/);
  assert.match(view, /this\.ticket\?\.cancel\(\);/);
  assert.match(view, /this\.picture = undefined;/);
  assert.match(view, /\.onVisibleAreaChange\(\[0\],/);
  assert.match(view, /agent22_media_read_error/);
  assert.match(view, /tool_loading/);
  assert.match(view, /session_disconnected/);
  assert.match(view, /if \(this\.online && this\.failed && this\.media\.source\) \{\s*Button\(localized\(\$r\('app\.string\.action_retry'\)\)[\s\S]*?onClick\(\(\) => this\.load\(\)\)/);
});

test('shared decode keeps the 512 px thumbnail bound while the viewer keeps its 2048 px limit', () => {
  assert.match(mediaSheet, /export const CHAT_THUMBNAIL_LIMIT = 512;/);
  assert.match(mediaSheet, /const CHAT_IMAGE_MAX_PIXELS = 64 \* 1024 \* 1024;/);
  assert.match(mediaSheet, /export async function decodeChatImage\(data: string, limit: number,\s*active: \(\) => boolean\): Promise<DecodedChatImage \| undefined> \{[\s\S]*?width <= 0 \|\| height <= 0 \|\| width \* height > CHAT_IMAGE_MAX_PIXELS[\s\S]*?const scale = Math\.min\(1, limit \/ Math\.max\(width, height\)\);[\s\S]*?source\.createPixelMap\(\{ desiredSize: \{ width: targetWidth, height: targetHeight \} \}\)[\s\S]*?bytes: targetWidth \* targetHeight \* 4[\s\S]*?await source\.release\(\);/);
  assert.match(mediaSheet, /export function decodeChatThumbnail\(data: string,\s*active: \(\) => boolean\): Promise<DecodedChatImage \| undefined> \{\s*return decodeChatImage\(data, CHAT_THUMBNAIL_LIMIT, active\);\s*\}/);
  assert.match(mediaSheet, /imageLimit: number = 2048;/);
  assert.match(mediaSheet, /const decoded = await decodeChatImage\(data, this\.imageLimit, active\);/);
  assert.match(mediaSheet, /ChatMediaSheet\(\{ media: this\.media, rpc: this\.rpc, online: true, connectionEpoch: this\.connectionEpoch,\s*imageLimit: 512 \}\)/);
  assert.match(pane, /decodeChatThumbnail\(data, active\)/);
  assert.match(pane, /readScopedChatImage\(rpc, identity\.worktreeId, identity\.source,/);
  assert.doesNotMatch(pane.slice(pane.indexOf('private createImageReads()'), pane.indexOf('private timelineReady()')), /mediaRpc/);
  assert.match(pane, /aboutToDisappear\(\): void \{[\s\S]*?this\.imageReads\?\.clear\(\);/);
  assert.match(pane, /this\.activeEpoch = this\.connectionEpoch;\s*this\.imageReads\?\.clear\(\);\s*this\.load\(\);/);
  assert.match(pane, /this\.activeEpoch = 0;\s*this\.imageReads\?\.clear\(\);/);
  assert.match(pane, /private openMedia\(media: ChatMediaRef, gallery\?: PhotoGallery\): void \{[\s\S]*?this\.mediaRpc = rpc;[\s\S]*?this\.mediaOpen = true;/);
  assert.match(pane, /ChatMediaSheet\(\{ rpc: this\.mediaRpc, media: this\.media, hostTitle: this\.mediaSheetTitle\(\), sessionId: this\.sessionId,\s*worktreeId: this\.imageWorktreeId\(\), imageCurrent: this\.mediaImageCurrent/);
});

test('inline ask inputs reach BotItemChatCard and canAnswer waits for the real timeline', () => {
  const paneCallAt = index.indexOf('ChatPane({ service: this.service, hostId: this.route!.hostId,');
  assert.ok(paneCallAt > -1, 'BotDetail must render ChatPane with the host binding');
  const paneCallBlock = index.slice(paneCallAt, index.indexOf('.layoutWeight(1)', paneCallAt));
  for (const fragment of [
    'service: this.service',
    'hostId: this.route!.hostId',
    'botId: this.route!.bot.id',
    'connectionEpoch: this.epoch',
    'caps: this.capabilities',
    'onItemsChanged: this.onItemsChanged',
    'onSourceChat: (chatId: string) => this.openSourceChat(chatId)'
  ]) {
    assert.ok(paneCallBlock.includes(fragment), fragment);
  }
  const sourceChat = index.slice(index.indexOf('private openSourceChat(chatId: string): void {'), index.indexOf('private browserWorktreeId('));
  assert.match(sourceChat, /const id = chatId\.trim\(\);/);
  assert.match(sourceChat, /id === this\.chat\.id/);
  assert.match(sourceChat, /const target = this\.botChats\.find\(chat => chat\.id === id\) \?\? this\.botChats\.find\(chat => chat\.liveSessionId === id\);/);
  assert.match(sourceChat, /if \(!target\) \{\s*return;\s*\}/);
  assert.match(sourceChat, /this\.onSwitchChat\(target\);/);
  assert.match(index, /if \(ownerBotId && ownerBotId !== bot\.id\)/);
  assert.match(index, /private openBotItemChat\(itemsRoute: BotItemsRoute, chat: BotConversation\): void \{[\s\S]*?this\.paths\.pop\(\);/);
  const items = read('entry/src/main/ets/ui/BotItemsPage.ets');
  assert.match(items, /private async openChat\(\): Promise<void> \{[\s\S]*?readBotChatTree\(this\.bot!\.id\)[\s\S]*?this\.onChat\(\{ id: row\.chatId/);

  const paneHead = pane.slice(0, pane.indexOf('  aboutToAppear()'));
  for (const field of ['caps: string[] = []', 'onItemsChanged: () => void = () => {}', 'onSourceChat: (chatId: string) => void = () => {}']) {
    assert.ok(paneHead.includes(field), field);
  }
  assert.match(pane, /canAnswerItems\(\): boolean \{\s*return this\.timelineReady\(\) && this\.online && !this\.readOnly && this\.canWrite && this\.canOpenBotItem;\s*\}/);
  assert.match(pane, /timelineReady\(\): boolean \{\s*return !!this\.journalEpoch && this\.journalEpoch === this\.timeline\.journalEpoch && !this\.loading &&\s*\(!this\.chatCurrent \|\| this\.chatCurrent\(\)\);\s*\}/);
  const paneMessage = pane.slice(pane.indexOf('ChatMessage({ row: message, disclosures: this.draft.disclosures,'));
  const paneMessageBlock = paneMessage.slice(0, paneMessage.indexOf('canOpenDiff:'));
  for (const fragment of [
    'online: this.online',
    'hostId: this.hostId',
    'sessionId: this.sessionId',
    'worktreeId: this.imageWorktreeId()',
    'connectionEpoch: this.connectionEpoch',
    'imageReads: this.imageReads',
    'service: this.service',
    'botId: this.botId',
    'caps: this.caps',
    'canAnswer: this.canAnswerItems()',
    'onItemsChanged: this.onItemsChanged',
    'onSourceChat: (chatId: string) => this.onSourceChat(chatId)'
  ]) {
    assert.ok(paneMessageBlock.includes(fragment), fragment);
  }

  const messageHead = message.slice(message.indexOf('struct ChatMessage'), message.indexOf('private imageMedia('));
  const mailStart = message.indexOf('struct ChatMailRow');
  const mailHead = message.slice(mailStart, message.indexOf('private disclosureKey()', mailStart));
  for (const field of ['service?: OrcaClientService', 'hostId: string', 'botId: string', 'sessionId: string',
    'connectionEpoch: number', 'caps: string[]', 'canAnswer: boolean', 'onItemsChanged: () => void', 'onSourceChat: (chatId: string) => void']) {
    assert.ok(messageHead.includes(field), `ChatMessage ${field}`);
    assert.ok(mailHead.includes(field), `ChatMailRow ${field}`);
  }
  for (const component of ['ChatMailRow', 'BotItemChatCard']) {
    const args = message.match(new RegExp(`\\b${component}\\(\\{([\\s\\S]*?)\\}\\)`))?.[1];
    assert.ok(args, `Missing ${component} call`);
    for (const prop of ['service', 'hostId', 'botId', 'sessionId', 'connectionEpoch', 'caps', 'canAnswer',
      'onItemsChanged', 'onSourceChat']) {
      assert.match(args, new RegExp(`(?:^|,)\\s*${prop}:\\s*this\\.${prop}\\s*(?:,|$)`), `${component}.${prop}`);
    }
  }
});

test('visual preview reloads after the initial about:blank finishes and logs blocked loads', () => {
  assert.match(mediaSheet, /\.onControllerAttached\(\(\) => this\.showPage\(\)\)\s*\.onPageEnd\(event => \{\s*if \(\(event\?\.url \?\? ''\)\.startsWith\('about:blank'\)\) \{\s*this\.showPage\(\);/);
  assert.match(mediaSheet, /private showPage\(\): void \{\s*if \(!this\.page \|\| this\.pageAttempts >= 2\) \{\s*return;\s*\}\s*this\.pageAttempts\+\+;/);
  assert.match(mediaSheet, /this\.pageAttempts = 0;\s*this\.page = toBase64\(utf8\(visualDocument\(html, media\.title\)\)\);/);
  assert.match(mediaSheet, /const blocked = !visualNavigationAllowed\(url, this\.page\);[\s\S]*?hilog\.warn\([\s\S]*?return blocked;/);
});

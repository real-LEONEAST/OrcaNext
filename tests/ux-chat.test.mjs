import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { cachedBotHome } from '../entry/src/main/ets/app/BotConversations.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import {
  CHAT_CACHE_BYTES, CHAT_CACHE_SESSIONS, ChatTailCache,
} from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { CHAT_NETWORK_PAGE_SIZE } from '../entry/src/main/ets/storage/CachePolicy.ets';
import './platform/sealed.mjs';
import { openChatTailCache } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import {
  botMentionToken, editBotMentions, visibleBotMentions,
} from '../entry/src/main/ets/ui/models/ChatMentions.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { Drafts } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { chatTailIndex, FollowTail } from '../entry/src/main/ets/ui/models/FollowTail.ets';
import { SPACING } from '../entry/src/main/ets/ui/theme/Theme.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';

const source = path => readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
const message = (sequence, text, itemId = 'message-' + sequence, revision = 1) => ({
  itemId, sequence, revision, body: { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text }] },
});
const words = item => item.body.blocks[0].text;
const cursor = (sequence, epoch = 'journal') => ({ epoch, sequence });
const history = (items, { epoch = 'journal', sequence = items.at(-1)?.sequence ?? 0, hasOlder = true } = {}) => ({
  sessionId: 'chat', epoch, items, hasOlder, liveCursor: cursor(sequence, epoch),
  window: { oldest: items.length ? cursor(items[0].sequence, epoch) : null },
});

test('native edits keep the existing replacement event and external draft changes can set a precise caret', () => {
  const drafts = new Drafts();
  const draft = drafts.chat('host', 'chat');
  const bot = botMentionToken('fixture', '开发协作');
  draft.replaceText('请 ' + bot + ' 检查新文件');
  const inserted = draft.replacement;
  const deletion = editBotMentions(draft.text, '请 @开发协作 检查文件');
  draft.editText(deletion.raw);
  assert.equal(draft.replacement, inserted);
  assert.equal(draft.text, '请 ' + bot + ' 检查文件');

  const dictated = editBotMentions(draft.text, '请 @开发协作 帮忙检查文件');
  draft.editText(dictated.raw);
  assert.equal(draft.replacement, inserted);
  assert.equal(visibleBotMentions(draft.text), '请 @开发协作 帮忙检查文件');
  draft.replaceText(draft.text, 2);
  assert.notEqual(draft.replacement, inserted);
  assert.equal(draft.replacement.caret, 2);

  const other = drafts.chat('other-host', 'chat');
  const next = drafts.chat('host', 'other-chat');
  assert.equal(other.text, '');
  assert.equal(next.replacement, undefined);
  draft.replaceText('');
  assert.deepEqual(draft.replacement, { raw: '', caret: 0 });
  assert.deepEqual(drafts.chat('host', 'chat').replacement, draft.replacement);
});

test('the native editor leaves IME preview and caret edits in the input, and related forms bind only their seeds', () => {
  const editor = source('ui/ChatRichInput.ets');
  assert.match(editor, /new RichEditorController\(\)/);
  assert.match(editor, /\.enablePreviewText\(true\)/);
  assert.match(editor, /getPreviewText\(\)\?\.value/);
  assert.doesNotMatch(editor, /setStyledString|StyledStringController/);
  const onNativeEdit = editor.slice(editor.indexOf('private didChange'), editor.indexOf('private acceptChange'));
  assert.match(onNativeEdit, /this\.onInput\(edit\.raw/);
  assert.doesNotMatch(onNativeEdit, /deleteSpans|addTextSpan|setCaretOffset|syncReplacement/);
  assert.match(source('ui/ChatComposer.ets'), /this\.draft\.editText\(raw, caret\)/);
  assert.match(source('ui/ChatPromptCard.ets'), /TextArea\(\{ text: this\.initialText/);
  assert.match(source('ui/WorkspaceCreateSheet.ets'), /TextInput\(\{ text: this\.nameSeed/);
  assert.doesNotMatch(source('ui/ChatPane.ets'), /TextArea\(\{ text: visibleBotMentions\(this\.queueText\)/);
});

test('the Harmony cache reopens with the last page, strictly scoped by host, session and navigation hint', async () => {
  const workspace = { worktreeId: 'tree', tabId: 'tab' };
  const host = 'fixture-primary';
  const secondHost = 'fixture-secondary';
  const profiles = [host, secondHost].map(hostId => ({ hostId, publicKeyB64: hostId + '-key' }));
  const hosts = { list: () => profiles.map(profile => ({ profile })) };
  const cache = await openChatTailCache({cacheDir:'/private/test'}, hosts);
  cache.write(host, 'chat', 'journal', Array.from({ length: 70 }, (_, index) => message(index + 1, 'primary')),
    workspace, undefined, pairingScope(profiles[0]));
  cache.write(secondHost, 'chat', 'journal', [message(1, 'secondary')], workspace, 'bot', pairingScope(profiles[1]));
  await cache.flush();

  const reopened = await openChatTailCache({cacheDir:'/private/test'}, hosts);
  for (const p of profiles) await reopened.hydrate(p.hostId, pairingScope(p), 'chat');
  assert.equal(reopened.read(host, 'chat').items.length, 70);
  assert.equal(reopened.read(host, 'chat').items[0].sequence, 1);
  assert.equal(words(reopened.read(secondHost, 'chat').items[0]), 'secondary');
  assert.equal(reopened.read(host, 'wrong-session'), undefined);
  assert.equal(reopened.workspaceChat(host, 'tree', 'tab', '').sessionId, 'chat');
  assert.equal(reopened.workspaceChat(host, 'tree', 'other-tab', ''), undefined);
  assert.equal(reopened.workspaceChat(host, 'tree', '', 'wrong-session'), undefined);
  assert.equal(reopened.workspaceChat(host, 'other-tree', '', ''), undefined);
  const bot = { id: 'bot', name: '鸿蒙开发' };
  assert.equal(cachedBotHome(reopened, secondHost, bot).liveSessionId, 'chat');
  assert.equal(cachedBotHome(reopened, host, bot), undefined);
  assert.equal(cachedBotHome(reopened, secondHost, bot, { home: true, closed: true, liveSessionId: 'chat' }), undefined);

  reopened.write(secondHost, 'new-home', 'journal', [message(1, 'new Bot home')], undefined, 'bot', pairingScope(profiles[1]));
  assert.ok(reopened.read(secondHost, 'chat'));
  assert.equal(cachedBotHome(reopened, secondHost, bot).liveSessionId, 'new-home');
  reopened.keepHosts([secondHost]);
  await reopened.flush();
  const pruned = await openChatTailCache({cacheDir:'/private/test'}, hosts);
  for (const p of profiles) await pruned.hydrate(p.hostId, pairingScope(p), 'chat');
  assert.equal(pruned.read(host, 'chat'), undefined);
  assert.equal(words(pruned.read(secondHost, 'chat').items[0]), 'secondary');
});

test('the tail cache evicts least recently used entries and enforces its total encoded byte limit', async () => {
  let saved = '';
  const cache = new ChatTailCache('', async value => { saved = value; });
  for (let index = 0; index < CHAT_CACHE_SESSIONS; index++) {
    cache.write('host', 'chat-' + index, 'journal', [message(1, 'small')]);
  }
  assert.ok(cache.read('host', 'chat-0'));
  cache.write('host', 'new', 'journal', [message(1, 'new')]);
  assert.ok(cache.read('host', 'chat-0'));
  assert.equal(cache.read('host', 'chat-1'), undefined);
  await cache.flush();
  assert.equal(JSON.parse(saved).length, CHAT_CACHE_SESSIONS);

  for (let index = 0; index < CHAT_CACHE_SESSIONS; index++) {
    cache.write('host', 'large-' + index, 'journal', Array.from({ length: 8 }, (_, row) =>
      message(row, '高'.repeat(12000))));
  }
  await cache.flush();
  assert.ok(Buffer.byteLength(saved) <= CHAT_CACHE_BYTES);
  assert.ok(JSON.parse(saved).length < CHAT_CACHE_SESSIONS);
  assert.ok(new ChatTailCache(saved).read('host', 'large-' + (CHAT_CACHE_SESSIONS - 1)));
  assert.equal(new ChatTailCache('bad storage').read('host', 'new'), undefined);
});

test('identical sanitized chat tails skip repeated savedAt writes until renewal and still flush on demand', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1700000000000 });
  const settle = () => new Promise(resolve => setImmediate(resolve));
  const saved = [];
  const cache = new ChatTailCache('', async value => { saved.push(JSON.parse(value)); });
  const item = message(1, 'stable preview');
  const location = { worktreeId: 'tree', tabId: 'tab' };
  const pairing = 'a'.repeat(64);
  cache.write('host', 'chat', 'journal', [item], location, 'bot', pairing);
  cache.write('host', 'chat', 'journal', [item], location, 'bot', pairing);
  t.mock.timers.tick(10);
  cache.write('host', 'chat', 'journal', [item], location, 'bot', pairing);
  t.mock.timers.tick(600);
  await settle();
  assert.equal(saved.length, 1);
  assert.equal(saved[0][0].savedAt, 1700000000000);
  assert.equal(cache.read('host', 'chat').savedAt, 1700000000000);

  cache.write('host', 'chat', 'journal', [item], location, 'bot', pairing);
  t.mock.timers.tick(600);
  await settle();
  assert.equal(saved.length, 1);

  t.mock.timers.tick(10);
  const changedAt = Date.now();
  cache.write('host', 'chat', 'journal', [message(1, 'changed preview')], location, 'bot', pairing);
  t.mock.timers.tick(600);
  await settle();
  assert.equal(saved.length, 2);
  assert.equal(saved[1][0].savedAt, changedAt);

  t.mock.timers.tick(3600000);
  const renewedAt = Date.now();
  cache.write('host', 'chat', 'journal', [message(1, 'changed preview')], location, 'bot', pairing);
  t.mock.timers.tick(600);
  await settle();
  assert.equal(saved.length, 3);
  assert.equal(saved[2][0].savedAt, renewedAt);

  await cache.flush();
  assert.equal(saved.length, 4);
});

test('cached previews omit RPC credentials, tool payloads, attachment paths and credential-shaped message text', async () => {
  let saved = '';
  const cache = new ChatTailCache('', async value => { saved = value; });
  const first = message(1, '正常对话\norca://pair?code=fixture-pair\norca://pair/#fixture-fragment\n' +
    'eyJfixture.fixture-payload.fixture-signature\nAuthorization: Bearer fixture-token\n' +
    'deviceToken="fixture-device"\n-----BEGIN PRIVATE KEY-----\nfixture-key\n-----END PRIVATE KEY-----');
  first.body.blocks.push({ type: 'tool-result', output: { inviteToken: 'fixture-nested' } });
  first.body.blocks.push({ type: 'image-ref', path: 'fixture-file' });
  first.deviceToken = 'fixture-item-token';
  const location = { worktreeId: 'tree', tabId: 'tab', key: 'fixture-location-secret' };
  const attachment = message(2, '');
  attachment.body.blocks = [{ type: 'image-ref', path: 'fixture-file', name: '截图' }];
  cache.write('host', 'chat', 'journal', [first, attachment], location);
  await cache.flush();
  for (const secret of ['fixture-pair', 'fixture-fragment', 'fixture-payload', 'fixture-token', 'fixture-device',
    'fixture-key', 'fixture-nested',
    'fixture-file', 'fixture-item-token', 'fixture-location-secret']) {
    assert.ok(!saved.includes(secret), secret);
  }
  const preview = new ChatTailCache(saved).read('host', 'chat');
  assert.match(words(preview.items[0]), /^正常对话/);
  assert.deepEqual(preview.items[1].body.blocks, [{ type: 'image-ref', name: '截图' }]);
  cache.write('host', 'chat', 'journal', []);
  await cache.flush();
  assert.equal(saved, '[]');
});

test('a later persistent cache flush follows an in-flight write even when the first write fails', async () => {
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  const attempted = [];
  const cache = new ChatTailCache('', async value => {
    attempted.push(value);
    if (attempted.length === 1) {
      await gate;
      throw new Error('simulated storage failure');
    }
  });
  cache.write('host', 'chat', 'journal', [message(1, 'before')]);
  const first = assert.rejects(cache.flush(), /simulated storage failure/);
  cache.write('host', 'chat', 'journal', [message(1, 'after', 'message-1', 2)]);
  const latest = cache.flush();
  await Promise.resolve();
  assert.equal(attempted.length, 1);
  release();
  await Promise.all([first, latest]);
  assert.equal(words(new ChatTailCache(attempted.at(-1)).read('host', 'chat').items[0]), 'after');
});

test('a cached transcript is visible before the tail RPC, then promotes revisions and subscribes from the remote cursor', async () => {
  let reply;
  const waitForRemote = new Promise(resolve => { reply = resolve; });
  let stream;
  const rpc = new RuntimeRpc({
    call(method, request) {
      assert.equal(method, 'agentSession.history');
      assert.deepEqual(request, { sessionId: 'chat', direction: 'tail', limit: CHAT_NETWORK_PAGE_SIZE });
      return waitForRemote;
    },
    subscribe(method, request, _close, _closeParams, listener) {
      assert.equal(method, 'agentSession.subscribe');
      assert.deepEqual(request, { sessionId: 'chat', cursor: cursor(6) });
      stream = listener;
    },
  }, {});
  const timeline = new ChatTimeline();
  const source = new KeyedDataSource(item => item.itemId);
  timeline.restorePreview('journal', [
    message(1, 'reading anchor'), message(3, 'old row'), message(4, '短预览'), message(5, 'retracted'),
  ]);
  source.replace(timeline.ordered());
  const anchored = source.getData(0);
  const pending = rpc.readChat({ sessionId: 'chat', direction: 'tail', limit: CHAT_NETWORK_PAGE_SIZE });
  assert.equal(timeline.fence, 0);
  assert.equal(timeline.liveCursor, undefined);
  assert.equal(words(source.getData(2).value), '短预览');
  reply({ ok: true, page: history([message(4, '完整消息'), message(6, 'recent')]), fence: 8 });

  const resolved = await pending;
  timeline.refreshTail(resolved.page, resolved.fence);
  source.replace(timeline.ordered());
  assert.equal(source.getData(0), anchored);
  assert.deepEqual(timeline.ordered().map(words), ['reading anchor', 'old row', '完整消息', 'recent']);
  assert.equal(timeline.fence, 8);
  assert.deepEqual(timeline.olderCursor, cursor(4));
  assert.deepEqual(timeline.confirmedTail(timeline.ordered(), CHAT_NETWORK_PAGE_SIZE).map(words), ['完整消息', 'recent']);

  rpc.subscribeChat('chat', event => {
    timeline.apply(event.batch, event.fence);
    source.replace(timeline.ordered());
  }, timeline.liveCursor);
  stream({ batch: { cursor: cursor(5), items: [message(5, 'stale batch')], removedItemIds: [] }, fence: 7 });
  stream({ batch: { cursor: cursor(7), items: [message(7, 'streamed')], removedItemIds: ['message-3'] }, fence: 9 });
  assert.equal(source.getData(0), anchored);
  assert.deepEqual(timeline.ordered().map(words), ['reading anchor', '完整消息', 'recent', 'streamed']);

  timeline.refreshTail(history([message(1, 'new epoch')], { epoch: 'other-journal', hasOlder: false }));
  assert.deepEqual(timeline.ordered().map(words), ['new epoch']);
  assert.equal(timeline.olderCursor, undefined);
});

test('initial placement includes the trailing anchor and live scrolling stays paused during history reading', t => {
  assert.equal(chatTailIndex(50, false, false), 50);
  assert.equal(chatTailIndex(50, true, true), 52);
  const pane = source('ui/ChatPane.ets');
  assert.match(pane, /List\(\{ scroller: this\.scroller, initialIndex: this\.follow \? this\.tailIndex\(\) : 0/);
  assert.match(pane, /LazyForEach\(this\.rows/);
  assert.match(pane, /maintainVisibleContentPosition\(true\)/);
  assert.match(pane, /scrollToIndex\(this\.tailIndex\(\), false, ScrollAlign\.END\)/);
  assert.doesNotMatch(pane, /scrollEdge\(Edge\.Bottom/);

  t.mock.timers.enable({ apis: ['setTimeout'] });
  const follow = new FollowTail();
  let jumps = 0;
  const streamAppend = () => follow.schedule(() => jumps++);
  streamAppend();
  follow.userScroll();
  follow.scrollStopped(false);
  streamAppend();
  t.mock.timers.tick(64);
  assert.equal(jumps, 0);
  follow.resume();
  streamAppend();
  t.mock.timers.tick(64);
  assert.equal(jumps, 1);
});

test('measured dock clears the last row on resize without pulling a reader out of history', t => {
  const pane = source('ui/ChatPane.ets');
  const methods = pane.slice(pane.indexOf('  private historyHeader('), pane.indexOf('  private async transferAttachment('));
  const js = ts.transpileModule('class Pane {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const page = Function('chatTailIndex', 'SPACING', 'ScrollAlign', js + '\nreturn new Pane();')(
    chatTailIndex, SPACING, { END: 'end' });
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const jumps = [], offsets = [];
  Object.assign(page, {
    dockHeight: 0, dockContentHeight: 0, visible: true, readOnly: false, messageCount: 30,
    online: true, hasOlder: true, historyProblem: '', tail: new FollowTail(),
    scroller: { scrollToIndex: (...args) => jumps.push(args) },
    dockScroller: { scrollTo: options => offsets.push(options.yOffset) }
  });
  for (const [width, height] of [[390, 64], [1040, 116], [1280, 168], [390, 221.25]]) {
    page.resizeDock({ width, height }, true);
    page.resizeDock({ width, height: height + 'vp' }, false);
    assert.equal(page.transcriptEndInset(), Math.ceil(height) + SPACING.sm);
    t.mock.timers.tick(64);
    assert.deepEqual(jumps.pop(), [31, false, 'end']);
  }
  page.tail.userScroll();
  page.resizeDock({ height: 196 }, false);
  page.resizeDock({ height: 336 }, true);
  assert.equal(offsets.at(-1), 140);
  assert.equal(page.transcriptEndInset(), 196 + SPACING.sm);
  page.tail.scrollStopped(false);
  page.resizeDock({ height: 116 }, true);
  page.resizeDock({ height: 116 }, false);
  t.mock.timers.tick(64);
  assert.deepEqual(jumps, []);
  page.bottom();
  t.mock.timers.tick(64);
  assert.deepEqual(jumps, [[31, false, 'end']]);
  page.readOnly = true;
  assert.equal(page.transcriptEndInset(), SPACING.sm);
});

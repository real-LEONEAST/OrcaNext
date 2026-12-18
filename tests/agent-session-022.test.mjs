import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { currentThreadGoal, mergeCatalogModels, rewindFloor, rewindTarget } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { inlineVisualImages, visualDirective, visualDocument, visualNavigationAllowed,
  VISUAL_INLINE_MAX_CHARS } from '../entry/src/main/ets/rpc/ChatMedia.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { offeredRestartIds, workspaceRestartOffers } from '../entry/src/main/ets/ui/models/AgentRestart.ets';
import { canReleaseRewind, restoreRewindDraft } from '../entry/src/main/ets/ui/models/ChatRewind.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';

function mockRpc(handler) {
  const calls = [];
  const rpc = new RuntimeRpc({
    async call(method, params, timeout, queue) {
      calls.push({ method, params: params && JSON.parse(JSON.stringify(params)), timeout, queue });
      return handler(method, params);
    },
  }, { bytes: size => new Uint8Array(size).fill(calls.length) });
  return { rpc, calls };
}

function checkMutation(call, fields) {
  const { envelope, ...wireFields } = call.params;
  assert.deepEqual(wireFields, fields);
  assert.equal(envelope.expectedRuntimeFence, 11);
  assert.equal(envelope.payloadFingerprint, createHash('sha256').update(
    JSON.stringify({ fields, method: call.method, sessionId: 's' }),
  ).digest('hex'));
  assert.equal(call.queue, false);
}

test('rewind requests always omit workspace restoration and both mutations match Android fingerprints', async () => {
  const { rpc, calls } = mockRpc(() => ({ ok: true }));
  await rpc.rewindCheckpoint('s', 'message');
  await rpc.rewindChat('s', 11, { itemId: 'message', expectedEpoch: 'old' });
  await rpc.rewindChat('s', 11, { itemId: 'message', expectedEpoch: 'old', restoreFiles: true });
  await rpc.changeThreadGoal('s', 11, { objective: 'Keep tests green', kind: 'set' });
  assert.deepEqual(calls[0].params, { sessionId: 's', itemId: 'message' });
  checkMutation(calls[1], { expectedEpoch: 'old', itemId: 'message' });
  checkMutation(calls[2], { expectedEpoch: 'old', itemId: 'message' });
  checkMutation(calls[3], { change: { kind: 'set', objective: 'Keep tests green' } });
});

test('restart, deletion, MCP and skip requests send scoped parameters without replaying on connection loss', async () => {
  const { rpc, calls } = mockRpc(() => ({}));
  await rpc.restartOffers();
  await rpc.resumeChats(['workspace-chat']);
  await rpc.deleteChat('s');
  await rpc.chatMcp('s', { action: 'toggle', server: 'local', enabled: false });
  await rpc.skipAsyncQuestions('s', 'question');
  assert.deepEqual(calls.map(({ method, params, queue }) => [method, params, queue]), [
    ['agentSession.restartResumable', undefined, false],
    ['agentSession.restartContinue', { sessionIds: ['workspace-chat'] }, false],
    ['agentSession.delete', { sessionId: 's' }, false],
    ['agentSession.mcp', { sessionId: 's', operation: { action: 'toggle', server: 'local', enabled: false } }, false],
    ['agentSession.skipAsyncQuestions', { sessionId: 's', itemId: 'question' }, false],
  ]);
});

test('restart selections are scoped to current chat offers and incomplete replies cannot reuse stale data', async () => {
  const a = { sessionId: 'a', workspaceId: 'work' };
  const b = { sessionId: 'b', workspaceId: 'work' };
  const foreign = { sessionId: 'foreign', workspaceId: 'other' };
  const terminal = { sessionId: 'shell', workspaceId: 'work', surface: 'terminal' };
  const offer = workspaceRestartOffers({ sessions: [a, a, foreign, terminal, b], failed: [b, foreign] }, 'work');
  assert.deepEqual(offer, { sessions: [a, b], failed: 1 });
  assert.equal(workspaceRestartOffers(undefined, 'work'), undefined);
  assert.equal(workspaceRestartOffers({ failed: [b] }, 'work'), undefined);
  assert.deepEqual(workspaceRestartOffers({ sessions: [] }, 'work'), { sessions: [], failed: 0 });
  assert.deepEqual(offeredRestartIds(offer.sessions, ['b', foreign.sessionId]), []);
  assert.deepEqual(offeredRestartIds([a], ['a', 'b']), []);
  const { rpc, calls } = mockRpc(() => ({ sessions: [] }));
  await rpc.resumeChats(offeredRestartIds(offer.sessions, ['b']));
  await rpc.resumeChats(offeredRestartIds(offer.sessions, ['a', 'b']));
  assert.deepEqual(calls.map(call => call.params.sessionIds), [['b'], ['a', 'b']]);
});

test('a fresh same-epoch check allows manual release without altering the draft or calling rewind', async () => {
  const { rpc, calls } = mockRpc(() => ({ ok: true, page: { epoch: 'before' } }));
  const draft = new ChatDraft();
  draft.replaceText('existing draft');
  draft.unconfirmedRewindEpoch = 'before';
  assert.equal(canReleaseRewind(draft.unconfirmedRewindEpoch, '', 3, 3), false);
  const { page } = await rpc.readChat({ sessionId: 's', direction: 'tail' });
  assert.equal(canReleaseRewind(draft.unconfirmedRewindEpoch, page.epoch, 3, 4), false);
  assert.equal(canReleaseRewind(draft.unconfirmedRewindEpoch, 'after', 3, 3), false);
  assert.equal(canReleaseRewind(draft.unconfirmedRewindEpoch, page.epoch, 3, 3), true);
  assert.equal(draft.text, 'existing draft');
  assert.deepEqual(calls.map(call => call.method), ['agentSession.history']);
});

test('a confirmed rewind hands text and unique stored images back to the composer', () => {
  const draft = new ChatDraft();
  draft.replaceText('current text');
  const path = '/host/attachments/image.png';
  restoreRewindDraft(draft, { body: { blocks: [{ type: 'text', text: 'old text' },
    { type: 'image-ref', path }, { type: 'image-ref', path }] } }, 2, 'Image');
  assert.equal(draft.text, 'old text\n\ncurrent text');
  assert.deepEqual(draft.attachments.map(item => [item.name, item.transfer.uploaded.path]), [['image.png', path]]);
});

test('rewind candidates exclude mid-turn messages and old epochs do not merge into a reset journal', () => {
  const opener = { itemId: 'user', sequence: 3, revision: 1, body: { kind: 'message', role: 'user' },
    turnScope: { kind: 'turn', turnItemId: 'turn' } };
  const turn = { itemId: 'turn', sequence: 4, revision: 1, body: { kind: 'turn', userItemId: 'user' } };
  const injected = { ...opener, itemId: 'mid-turn', sequence: 5 };
  assert.equal(rewindTarget(opener, [opener, turn, injected]), true);
  assert.equal(rewindTarget(injected, [opener, turn, injected]), false);
  assert.equal(rewindTarget(opener, [opener, turn], { epoch: 'old', sequence: 4 }), false);
  assert.equal(rewindTarget({ ...opener, body: { ...opener.body, origin: 'automation-run' } }, [turn]), false);
  const journal = new ChatTimeline();
  journal.reset({ epoch: 'old', items: [opener, turn, injected], liveCursor: { epoch: 'old', sequence: 5 } });
  journal.refreshTail({ epoch: 'new', items: [], liveCursor: { epoch: 'new', sequence: 1 } });
  assert.equal(journal.apply({ cursor: { epoch: 'old', sequence: 6 }, items: [injected], removedItemIds: [] }), false);
  assert.deepEqual(journal.ordered(), []);
});

test('journal transitions replace reported goals and a context boundary limits rewind', () => {
  const report = { current: { objective: 'Previous', status: 'active' },
    contextFloor: { epoch: 'current', sequence: 1 } };
  const changed = { sequence: 2, body: { kind: 'status',
    threadGoal: { state: 'set', goal: { objective: 'Current', status: 'paused' } } } };
  const cleared = { sequence: 3, body: { kind: 'status', contextClear: {} } };
  assert.equal(currentThreadGoal([changed], 'current', report).objective, 'Current');
  assert.equal(currentThreadGoal([changed, cleared], 'current', report), null);
  assert.deepEqual(rewindFloor([changed, cleared], 'current', { epoch: 'old', sequence: 9 }),
    { epoch: 'current', sequence: 3 });
});

test('one status feed tracks saved skip receipts across observers and removes deleted sessions', () => {
  let frame;
  let subscriptions = 0;
  const rpc = new RuntimeRpc({
    subscribe(method, params, _, unsubscribe, listener) {
      assert.equal(method, 'agentSession.subscribeStatus');
      assert.equal(params, undefined);
      assert.equal(unsubscribe('id'), undefined);
      subscriptions++;
      frame = listener;
      return { unsubscribe: async () => {} };
    },
  });
  const seen = [];
  const stop = rpc.observeChatStatus('s', status => seen.push(status?.asyncQuestionsSkippedThrough));
  rpc.observeChatStatus('different', status => assert.equal(status, undefined));
  const session = { sessionId: 's', awaitsQuestion: { itemId: 'question', text: 'Continue?' } };
  frame({ type: 'snapshot', sessions: [session] });
  frame({ type: 'status', session: { ...session, asyncQuestionsSkippedThrough: 'question' } });
  frame({ type: 'removed', sessionIds: ['s'] });
  stop();
  frame({ type: 'status', session });
  assert.deepEqual(seen, [undefined, undefined, 'question', undefined]);
  assert.equal(subscriptions, 1);
});

test('full catalog adds choices while preserving effective session effort and falling back on older hosts', async () => {
  const current = [{ id: 'active', label: 'Active', efforts: [{ value: 'high', label: 'High' }] }];
  const { rpc, calls } = mockRpc(() => ({ origin: 'probe', models: [
    { id: 'active', label: 'Active catalog', efforts: [{ value: 'low', label: 'Low' }] },
    { id: 'extra', label: 'Extra', efforts: [{ value: 'medium', label: 'Medium' }] },
  ] }));
  const catalog = await rpc.modelCatalog({ agent: 'codex', sessionId: 's', waitForListing: true });
  assert.equal(calls[0].queue, false);
  assert.deepEqual(mergeCatalogModels(current, catalog).map(row => [row.id, row.efforts[0].value]),
    [['active', 'high'], ['extra', 'medium']]);
  assert.equal(mergeCatalogModels(current, { origin: 'unknown' }), current);
  assert.equal(mergeCatalogModels(current, undefined), current);
});

test('visual directives render only outside code fences and accept safe scratch filenames', () => {
  assert.equal(visualDirective('::orca-visual{file="../chart.html"}'), undefined);
  assert.equal(visualDirective('::orca-visual{file="NUL.html"}'), undefined);
  assert.equal(visualDirective('::orca-visual{file="a.html" file="b.html"}'), undefined);
  assert.equal(visualDirective('::orca-visual{file="a.html"title="No space"}'), undefined);
  const directive = '::orca-visual{file="趋势.html" title="完成趋势"}';
  const sections = chatSections({ kind: 'message', role: 'assistant', blocks: [
    { type: 'text', text: ['Report', directive, '~~~md', directive, '~~~'].join('\n') },
    { type: 'image-ref', path: '/host/tool.png' },
  ] });
  assert.deepEqual(sections.map(section => section.kind), ['markdown', 'visual', 'markdown', 'attachment']);
  assert.deepEqual(sections[1].media, { kind: 'visual', source: '趋势.html', title: '完成趋势' });
  assert.equal(sections[3].media.source, '/host/tool.png');
  const doc = visualDocument('"><script>chart()</script>', '"><iframe>');
  assert.match(doc, /sandbox=""/);
  assert.match(doc, /script-src 'none'/);
  assert.match(doc, /default-src 'none'/);
  assert.match(doc, /title="&quot;&gt;&lt;iframe&gt;"/);
  assert.ok(doc.includes('&quot;&gt;&lt;script&gt;chart()&lt;/script&gt;'));
});

test('the static preview allows only its own document and blank frames and caps repeated inline images', () => {
  const preview = Buffer.from(visualDocument('<p>Chart</p>', 'Chart')).toString('base64');
  assert.equal(visualNavigationAllowed('about:srcdoc', preview), true);
  assert.equal(visualNavigationAllowed('data:text/html;charset=utf-8;base64,' + preview, preview), true);
  for (const url of ['https://example.com/chart', 'file:///local/file', 'intent://test', 'orca://pair',
    'javascript:void(0)', 'data:text/html;base64,PHNjcmlwdD4=', 'about:blank?external']) {
    assert.equal(visualNavigationAllowed(url, preview), false, url);
  }
  const data = 'data:image/png;base64,' + 'A'.repeat(VISUAL_INLINE_MAX_CHARS / 2);
  const out = inlineVisualImages('<img src="repeat.png"><img src="repeat.png"><img src="repeat.png">',
    new Map([['repeat.png', data]]));
  assert.equal(out, '<img src="' + data + '"><img src=""><img src="">');
});

test('attachment ranges pin the snapshot and visual image ranges pin the revision', async () => {
  const path = '/host/agent-session-attachments/abcd/output.png';
  const snapshot = 'a'.repeat(64);
  const { rpc, calls } = mockRpc((method, params) => {
    switch (method) {
      case 'agentSessionAttachment.read': throw new RpcError('read', 'file_too_large');
      case 'agentSessionAttachment.readTextChunk': return { snapshot, size: 6, contentBase64: 'AAECAwQF',
        bytesRead: 6, eof: true };
      case 'agentSession.readVisual': return { ok: true, html: '<img src="local.png"><img src="https://remote/image">' };
      case 'agentSession.readVisualImage': return { ok: true, offset: params.offset, sizeBytes: 6,
        revision: 'abc', mimeType: 'image/png', base64: params.offset ? 'AwQF' : 'AAEC' };
      default: throw new Error(method);
    }
  });
  assert.equal(await rpc.readChatImage('work', path, () => true), 'data:image/png;base64,AAECAwQF');
  assert.equal(calls[2].params.expectedSnapshot, snapshot);
  assert.equal(await rpc.readChatVisual('s', 'report.html', () => true),
    '<img src="data:image/png;base64,AAECAwQF"><img src="https://remote/image">');
  assert.deepEqual(calls.slice(4).map(call => [call.params.src, call.params.offset]), [['local.png', 0], ['local.png', 3]]);
});

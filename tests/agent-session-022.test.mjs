import { CHAT_STATUS_FEED } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { currentThreadGoal, mergeCatalogModels, rewindFloor, rewindTarget, rewindTargets,
  PHONE_REWIND, REWIND_FILES } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { transcriptRows, sameTranscriptMessage } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { inlineVisualImages, visualDirective, visualDocument, visualNavigationAllowed,
  VISUAL_INLINE_MAX_CHARS } from '../entry/src/main/ets/rpc/ChatMedia.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { offeredRestartIds, workspaceRestartOffers } from '../entry/src/main/ets/ui/models/AgentRestart.ets';
import { canReleaseRewind, restoreRewindDraft } from '../entry/src/main/ets/ui/models/ChatRewind.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { extractChatTurnAnchors, scrubberActiveTurnFromRow } from '../entry/src/main/ets/ui/models/ChatTurnScrubber.ets';
import { firstUserMessageTitle } from '../entry/src/main/ets/ui/models/SessionHeader.ets';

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

const userId = 'orca:mobile%3A1';
const user = { itemId: userId, sequence: 3, revision: 1, turnScope: { kind: 'thread' },
  body: { kind: 'message', role: 'user', blocks: [{ type: 'text', text: 'hello' }] } };
const marker = { itemId: 'turn', sequence: 4, revision: 1, body: { kind: 'turn', userItemId: userId } };
const accepted = { clientMessageId: 'mobile:1', dispatchState: 'accepted', providerItemId: 'codex:a:b:0' };
const cursor = sequence => ({ epoch: 'e', sequence });
const history = (items, submissions) => ({ sessionId: 'chat', epoch: 'e', fence: 7, hasOlder: true,
  items, submissions, liveCursor: cursor(5), window: { oldest: cursor(items[0].sequence) } });

test('only confirmed personal openers with restorable input are eligible in native and portable modes', () => {
  const eligible = (input, submissions = [], portable = false) =>
    rewindTargets([input, marker], cursor(2), submissions, portable).has(userId);
  for (const fields of [
    { from: { kind: 'agent' } }, { asker: {} }, { origin: 'connector' }, { command: {} }, { sentAs: 'other' },
    { typedBy: { by: 'agent' } }, { typedBy: { by: 'device', own: false } }, { automationRun: {} },
    { origin: 'automation-run' }, { origin: 'card-answer' }, { origin: 'bot-created' }, { tookOver: {} },
    { queued: true }, { queuedMessageId: 'queued' }, { undelivered: true }, { notStarted: true },
    { dispatchState: 'rejected' }, { state: 'pending' }, { state: 'failed' }, { status: 'undelivered' },
    { blocks: [{ type: 'image-ref', path: ' ' }] }, { blocks: [...user.body.blocks, { type: 'image-ref' }] },
  ]) assert.equal(eligible({ ...user, body: { ...user.body, ...fields } }), false, JSON.stringify(fields));
  for (const patch of [{ sequence: 2 }, { agentId: 'subagent' }, { queued: true }, { shortened: true },
    { turnScope: { kind: 'unknown' } }, { turnScope: { kind: 'turn', turnItemId: 'unloaded' } },
    { previewMail: { sender: 'Worker', detail: 'test', subject: 'topic' } }]) {
    assert.equal(eligible({ ...user, ...patch }), false);
  }
  assert.equal(rewindTargets([user]).size, 0);
  assert.equal(eligible(user), true);
  assert.equal(eligible({ ...user, turnScope: undefined }), true);
  for (const by of ['host', 'device']) for (const blocks of [
    user.body.blocks, [{ type: 'image-ref', path: '/a.png' }], [...user.body.blocks, { type: 'image-ref', path: '/a.png' }],
  ]) assert.equal(eligible({ ...user, body: { ...user.body, typedBy: { by }, blocks } }), true);
  for (const providerItemId of [null, undefined, 'orca:a', 'codex:a:b:-1', 'claude:%zz:b', 'malformed']) {
    const evidence = [{ ...accepted, providerItemId }];
    assert.equal(eligible(user, evidence), false);
    assert.equal(eligible(user, evidence, true), true);
  }
  assert.equal(eligible(user, [accepted]), true);
  assert.equal(eligible(user, [{ ...accepted, providerItemId: 'claude:session:uuid' }]), true);
  for (const patch of [{ dispatchState: 'rejected' }, { dispatchState: 'unknown' },
    { dispatchState: 'pending', handoverRecorded: true }, { answeredInTurn: { via: 'steer' } }]) {
    for (const portable of [true, false]) assert.equal(eligible(user, [{ ...accepted, ...patch }], portable), false);
  }
  assert.equal(eligible(user, [{ ...accepted, handoverRecorded: true, handedOverAt: 200 }]), true);
});

test('paged and live submission evidence merges within one epoch and never promotes cached items', () => {
  const journal = new ChatTimeline();
  journal.restorePreview('e', [user]);
  journal.refreshTail(history([marker], [{ ...accepted, dispatchState: 'rejected' }]));
  assert.equal(journal.isPreview(userId), true);
  assert.equal(journal.startsPage(marker.itemId), true);
  journal.prepend(history([user], [accepted, { clientMessageId: 'older' }]));
  assert.equal(journal.isPreview(userId), false);
  assert.equal(journal.submissionHistory().length, 2);
  const ids = () => rewindTargets(journal.ordered(), cursor(0), journal.submissionHistory());
  assert.equal(ids().size, 0);
  journal.apply({ items: [], cursor: cursor(6), removedItemIds: [], submissions: [accepted] });
  assert.equal(ids().has(userId), true);
  assert.equal(journal.submissionHistory().length, 2);
  journal.refreshTail(history([marker]));
  assert.equal(ids().has(userId), true);
  journal.refreshTail({ ...history([marker]), epoch: 'next', liveCursor: { epoch: 'next', sequence: 1 } });
  assert.deepEqual(journal.submissionHistory(), []);
  assert.equal(journal.prepend(history([user], [accepted])), false);
  assert.equal(ids().size, 0);
});

// Execute ChatPane's actual projection, offer and confirm handlers without rendering or writing to a host.
const paneSource = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
const methods = ['renderTimeline', 'historyHeader', 'rewindBinding', 'rewindableIds', 'canRewind', 'timelineReady', 'canChangeOption',
  'offerRewind', 'rewindStamp', 'currentRewindItem', 'rewind'].map(name =>
  paneSource.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
const code = ts.transpileModule('class Pane {\n' + methods.join('\n') + '\n}', {
  compilerOptions: { target: ts.ScriptTarget.ES2022 }
}).outputText;
const dependencies = { rewindFloor, rewindTargets, PHONE_REWIND, REWIND_FILES, chatSections, transcriptRows,
  extractChatTurnAnchors, scrubberActiveTurnFromRow, firstUserMessageTitle,
  CHAT_NETWORK_PAGE_SIZE: 50, streamingAssistantKey: () => '', localized: key => key, $r: key => key,
  chatRefusalMessage: code => code };
const Pane = Function(...Object.keys(dependencies), code + '\nreturn Pane;')(...Object.values(dependencies));
function paneFixture() {
  const calls = [];
  const rpc = { async rewindChat(...args) { calls.push(args); return { ok: false, refusal: { code: 'denied' } }; } };
  const timeline = new ChatTimeline();
  timeline.reset(history([user, marker], [accepted]));
  const ui = Object.assign(new Pane(), { timeline, messages: new Map(), rows: { replace() {} }, hostId: 'host',
    sessionId: 'chat', connectionEpoch: 2, generation: 1, journalEpoch: 'e', online: true, visible: true,
    rewindScope: 0, queued: [], draft: {}, prompts: [], promptReady: true, capabilities: [PHONE_REWIND],
    turnAnchors: [], currentTurnIndex: 0, firstVisible: 0,
    chatOptions: { rewind: { supported: true } }, service: { chatTails: { write() {} }, rpcFor: () => rpc },
    updateWork() {}, updateGoal() {}, updateContext() {}, settlePublishedSend() {}, async load() {} });
  ui.optionsBinding = ui.rewindBinding();
  ui.renderTimeline(false);
  return { ui, calls };
}

test('row eligibility updates before rendering on preview replacement, submission and context floor changes', () => {
  const { ui } = paneFixture();
  const row = () => ui.lastDisplayRows[0];
  const original = row();
  assert.equal(original.rewindItemId, userId);
  ui.chatOptions.threadGoal = { contextFloor: cursor(3) };
  ui.renderTimeline(false);
  assert.equal(row().rewindItemId, undefined);
  assert.equal(sameTranscriptMessage(original, row()), false);
  ui.chatOptions.contextUsage = { contextFloor: cursor(2) };
  ui.renderTimeline(false);
  assert.equal(row().rewindItemId, userId);
  ui.chatOptions.contextUsage = { contextFloor: { epoch: 'previous', sequence: 1 } };
  ui.renderTimeline(false);
  assert.equal(row().rewindItemId, undefined);
  ui.chatOptions.threadGoal = undefined;
  ui.timeline.apply({ items: [], cursor: cursor(6), removedItemIds: [], submissions: [{ ...accepted, dispatchState: 'rejected' }] });
  ui.renderTimeline(false);
  assert.equal(row().rewindItemId, undefined);
  ui.timeline.restorePreview('e', [user]);
  ui.timeline.refreshTail(history([marker]));
  ui.renderTimeline(false);
  assert.equal(row().rewindItemId, undefined);
  ui.timeline.prepend(history([user]));
  ui.renderTimeline(false);
  assert.equal(row().rewindItemId, userId);
});

test('confirmation rechecks the live map, binding, epoch, cursor and fence before chat-only rewind', async () => {
  for (const change of [
    ui => ui.messages.delete(userId),
    ui => ui.messages.set(userId, { item: { ...user, body: { ...user.body, command: {} } } }),
    ui => ui.messages.set(userId, { item: { ...user, revision: 2 } }),
    ui => { ui.working = true; }, ui => { ui.connectionEpoch++; }, ui => { ui.generation++; },
    ui => { ui.sessionId = 'other'; }, ui => { ui.hostId = 'other'; }, ui => ui.timeline.trackFence(8),
    ui => ui.timeline.apply({ items: [], cursor: cursor(6), removedItemIds: [] }),
    ui => ui.timeline.reset({ ...history([user, marker]), epoch: 'other' }),
    ui => { ui.chatOptions.contextUsage = { contextFloor: cursor(3) }; },
  ]) {
    const { ui, calls } = paneFixture();
    await ui.offerRewind(userId);
    assert.equal(ui.rewindOpen, true);
    change(ui);
    await ui.rewind();
    assert.deepEqual(calls, [], String(change));
  }
  const stale = paneFixture();
  await stale.ui.offerRewind(userId);
  stale.ui.timeline.apply({ items: [], cursor: cursor(6), removedItemIds: [] });
  stale.ui.renderTimeline(false);
  assert.equal(stale.ui.rewindOpen, false);
  assert.deepEqual(stale.calls, []);
  const { ui, calls } = paneFixture();
  await ui.offerRewind(userId);
  await ui.rewind();
  assert.deepEqual(calls, [['chat', 7, { itemId: userId, expectedEpoch: 'e' }]]);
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

test('status reads join only within the same connection and Bot summaries bound list and closed page reads', async () => {
  const gates = [Promise.withResolvers(), Promise.withResolvers()];
  let calls = 0;
  const session = { connectionEpoch: 1, call() { return gates[calls++].promise; } };
  const rpc = new RuntimeRpc(session, {});
  const one = rpc.status(), joined = rpc.status();
  session.connectionEpoch++;
  const next = rpc.status();
  assert.equal(calls, 2);
  gates[1].resolve({ runtimeId: 'new' });
  gates[0].resolve({ runtimeId: 'old' });
  assert.equal((await next).runtimeId, 'new');
  assert.deepEqual(await one, await joined);
  const items = mockRpc(() => ({ items: [] }));
  await items.rpc.readBotItems('b');
  await items.rpc.readBotItems('b', 'page');
  assert.deepEqual(items.calls.map(c => c.params), [{ botId: 'b', summary: true },
    { botId: 'b', summary: true, closedCursor: 'page', closedOnly: true }]);
  assert.ok(items.calls.every(c => c.queue === false && c.timeout > 0));
});

import { currentAsyncQuestion, questionReply, SKIP_ASYNC_QUESTIONS } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';

const waiting = { sessionId: 'chat', awaitsQuestion: { itemId: 'ask', text: 'Pick\none?', singlePick: true,
  options: [{ label: 'Alpha' }, { label: 'Beta', description: 'Second' }, { label: 'Gamma' }] } };
test('only structured choices from the same live question can become selectable', () => {
  const prompt = currentAsyncQuestion(waiting, 'chat');
  assert.equal(prompt.options.length, 3);
  assert.equal(questionReply(prompt, 1), '> Pick one?\n\nBeta');
  assert.equal(questionReply(prompt, -1), '');
  assert.equal(currentAsyncQuestion(waiting, 'other'), undefined);
  assert.equal(currentAsyncQuestion({ ...waiting, asyncQuestionsSkippedThrough: 'ask' }, 'chat'), undefined);
  const old = { sessionId: 'chat', awaitsQuestion: { itemId: 'ask', text: 'Pick A or B?' } };
  const row = { itemId: 'ask', body: { kind: 'message', role: 'assistant', blocks: [{ type: 'tool-call',
    name: 'request_user_input_async', input: JSON.stringify({ questions: [{ title: 'Pick A or B?', options: ['A', 'B'] }] }) }] } };
  assert.equal(currentAsyncQuestion(old, 'chat').options, undefined);
  assert.deepEqual(currentAsyncQuestion(old, 'chat', row).options.map(choice => choice.label), ['A', 'B']);
  for (const bad of [{ ...row, itemId: 'other' }, { ...row, agentId: 'worker' }, { ...row, shortened: true },
    { ...row, body: { ...row.body, blocks: [...row.body.blocks, ...row.body.blocks] } }]) {
    assert.equal(currentAsyncQuestion(old, 'chat', bad).options, undefined);
  }
  for (const options of [[], [{ label: 'a' }, { label: 'a' }], [{}], ['Only'], [null]]) {
    assert.equal(currentAsyncQuestion({ ...waiting, awaitsQuestion: { ...waiting.awaitsQuestion, options } }, 'chat').options, undefined);
  }
  const withInput = input => ({ ...row, body: { ...row.body, blocks: [{ type: 'tool-call', name: 'request_user_input_async', input }] } });
  assert.deepEqual(currentAsyncQuestion(old, 'chat', withInput({ questions: [{ title: 'Pick A or B?', options: ['A', 'B'] }] })).options.map(choice => choice.label), ['A', 'B']);
  for (const input of [undefined, null, 'null', '{bad json', '[]', { questions: [null] }, { questions: [{ title: 'Pick A or B?', options: 'not-array' }] }]) {
    assert.equal(currentAsyncQuestion(old, 'chat', withInput(input)).options, undefined);
  }
});

function questionFixture(seed = true) {
  const handlers = ['rememberPromptEpoch', 'receive', 'replaceWorkState', 'loadCapabilities', 'showQuestion', 'questionKey', 'questionReady', 'answerQuestion', 'timelineReady',
    'canChangeOption', 'deliveryUncertain'].map(name =>
    paneSource.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
  const js = ts.transpileModule('class Chat {\n' + handlers.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const imports = { ...dependencies, CHAT_STATUS_FEED, currentAsyncQuestion, questionReply, SKIP_ASYNC_QUESTIONS, pairingScope, ConnectionState, RpcError };
  const ui = Function(...Object.keys(imports), js + 'return new Chat();')(...Object.values(imports));
  const host = { state: ConnectionState.Connected, connectionEpoch: 2, profile: { hostId: 'h', publicKeyB64: 'paired' } };
  const gate = Promise.withResolvers();
  const { rpc, calls } = mockRpc(() => gate.promise);
  Object.assign(ui, { messages: new Map(), questionVersion: 0, visible: true, active: true, online: true, canWrite: true, promptReady: true, prompts: [],
    hostId: 'h', sessionId: 'chat', journalEpoch: 'j', timeline: { journalEpoch: 'j', fence: 8, trackFence() {}, wasRemoved: () => false },
    generation: 1, connectionEpoch: 2, activeEpoch: 2, capabilities: [SKIP_ASYNC_QUESTIONS], draft: new ChatDraft(),
    previewIdentity: pairingScope(host.profile), service: { getHostSnapshot: () => host, rpcFor: () => rpc }, queueWhileBusy: () => false });
  ui.draft.text = 'unrelated draft';
  if (seed) ui.showQuestion(waiting);
  return { ui, gate, calls, host };
}

test('question send and skip check identity, current revision, active prompt and duplicate taps without settling a draft', async () => {
  for (const skip of [false, true]) {
    const { ui, calls, gate, host } = questionFixture();
    const first = ui.asyncQuestion;
    ui.questionChoice = 1;
    const revision = ui.questionVersion;
    ui.showQuestion(waiting);
    assert.equal(ui.questionVersion, revision);
    ui.showQuestion({ ...waiting, awaitsQuestion: { ...waiting.awaitsQuestion, header: 'revision' } });
    assert.equal(ui.questionChoice, -1);
    assert.equal(ui.questionVersion, revision + 1);
    await ui.answerQuestion(first, skip);
    const question = ui.asyncQuestion;
    ui.questionChoice = 1;
    for (const [field, value] of [['active', false], ['prompts', [{}]], ['canWrite', false], ['online', false],
      ['readOnly', true], ['promptReady', false], ['activeEpoch', 3]]) {
      const original = ui[field];
      ui[field] = value;
      await ui.answerQuestion(question, skip);
      ui[field] = original;
    }
    host.profile.publicKeyB64 = 'other';
    await ui.answerQuestion(question, skip);
    host.profile.publicKeyB64 = 'paired';
    assert.equal(calls.length, 0);
    const pending = ui.answerQuestion(question, skip);
    await ui.answerQuestion(question, !skip);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].method, skip ? 'agentSession.skipAsyncQuestions' : 'agentSession.send');
    assert.equal(calls[0].queue, false);
    if (skip) assert.deepEqual(calls[0].params, { sessionId: 'chat', itemId: 'ask' });
    else assert.deepEqual(calls[0].params.body.blocks, [{ type: 'text', text: '> Pick one?\n\nBeta' }]);
    gate.resolve({ ok: true, fence: 9 });
    await pending;
    await ui.answerQuestion(question, skip);
    assert.equal(calls.length, 1);
    assert.equal(ui.draft.text, 'unrelated draft');
    assert.equal(ui.draft.busy, false);
  }
});

test('status snapshots, updates and removals are isolated from closed streams and uncertain sends never replay', async () => {
  // Start with the real stream's initial pending value. A synthetic earlier question would be revoked by removal.
  const { ui, calls, gate } = questionFixture(false);
  const listeners = [];
  let releases = 0;
  const rpc = new RuntimeRpc({ subscribe(_m, _p, _u, _a, cb) {
    listeners.push(cb);
    return { unsubscribe: async () => { releases++; } };
  } }, {});
  const attach = () => rpc.observeChatStatus('chat', (status, confirmed) => ui.showQuestion(status, confirmed));
  const stop = attach();
  listeners[0]({ type: 'snapshot', sessions: [waiting] });
  assert.equal(ui.asyncQuestion.options.length, 3);
  listeners[0]({ type: 'status', session: { ...waiting, asyncQuestionsSkippedThrough: 'ask' } });
  assert.equal(ui.asyncQuestion, undefined);
  stop();
  assert.equal(releases, 1);
  const end = attach();
  listeners[0]({ type: 'status', session: waiting });
  assert.equal(ui.asyncQuestion, undefined);
  listeners[1]({ type: 'status', session: waiting });
  assert.equal(ui.asyncQuestion, undefined);
  listeners[1]({ type: 'snapshot', sessions: [waiting] });
  assert.equal(ui.asyncQuestion, undefined, 'a confirmed skip receipt cannot be replayed');
  const fresh = { ...waiting, awaitsQuestion: { ...waiting.awaitsQuestion, itemId: 'fresh' } };
  listeners[1]({ type: 'status', session: fresh });
  assert.equal(ui.asyncQuestion.options.length, 3);
  ui.questionChoice = 2;
  const pending = ui.answerQuestion(ui.asyncQuestion, false);
  listeners[1]({ type: 'removed', sessionIds: ['chat'] });
  assert.equal(ui.asyncQuestion, undefined);
  gate.reject(new Error('timeout'));
  await pending;
  listeners[1]({ type: 'snapshot', sessions: [fresh] });
  ui.questionChoice = 2;
  await ui.answerQuestion(ui.asyncQuestion, false);
  assert.equal(calls.length, 1);
  end();
});

test('D4 reset and removal retire both stale controls and replayed status even out of order', async () => {
  for (const mode of ['new-journal','same-journal','snapshot','removed','blocking','answered']) {
    const { ui, calls, gate }=questionFixture();
    const old=ui.asyncQuestion;
    ui.questionChoice=1;
    let listener,unsub=0;
    const rpc=ui.service.rpcFor();
    rpc.status=async()=>({capabilities:[CHAT_STATUS_FEED,SKIP_ASYNC_QUESTIONS]});
    rpc.observeChatStatus=(_,cb)=>{listener=cb;return ()=>unsub++;};
    Object.assign(ui,{statusRead:0,questionStream:0,settledPrompts:new Map(),windowVersion:0,
      follow:true,loading:false,resetWorkflow(){},updateQueue(){},replaceWorkflow(){},remoteTailChanged(){},
      renderTimeline(){this.promptReady=true;},timeline:{...ui.timeline,apply:()=>true,
        reset(page,fence){this.journalEpoch=page.epoch;this.fence=fence;}}});
    await ui.loadCapabilities(1);
    const stale=listener;
    if(mode==='answered') {
      gate.resolve({ok:true,fence:10});
      await ui.answerQuestion(old,false);
    }
    if(mode==='blocking') {
      listener({...waiting,awaitsBlockingQuestion:{itemId:'blocking',text:'first'}});
      assert.equal(ui.questionReady(ui.asyncQuestion),false);
      await ui.answerQuestion(ui.asyncQuestion,true);
      listener(waiting);
      assert.notEqual(ui.asyncQuestion,old);
    } else if(mode==='removed') {
      ui.receive({batch:{items:[],removedItemIds:['ask'],cursor:{sequence:2,epoch:'j'}}});
      listener(waiting);
      assert.equal(ui.asyncQuestion,undefined);
    } else {
      ui.receive({type:mode==='snapshot'?'snapshot':'reset',page:{epoch:mode==='same-journal'?'j':'next',items:[]},fence:11});
      await new Promise(setImmediate);
      assert.equal(unsub,1);
      stale({...waiting,awaitsQuestion:{...waiting.awaitsQuestion,itemId:'other'}});
      listener(waiting);
      assert.equal(ui.asyncQuestion,undefined);
    }
    assert.equal(ui.questionChoice,-1);
    ui.questionChoice=1;
    await ui.answerQuestion(old,true);
    await ui.answerQuestion(old,false);
    assert.equal(calls.length,mode==='answered'?1:0);
    listener({...waiting,awaitsQuestion:{...waiting.awaitsQuestion,itemId:'fresh'}});
    assert.equal(ui.questionReady(ui.asyncQuestion),true);
    assert.equal(ui.questionChoice,-1);
  }
});

test('D4 transcript removal before the first matching status cannot resurrect a detached prompt',async()=>{
  const {ui,calls}=questionFixture(false);
  ui.timeline=new ChatTimeline();
  ui.timeline.reset({epoch:'j',items:[],liveCursor:{epoch:'j',sequence:2}},4);
  assert.equal(ui.timeline.apply({items:[],removedItemIds:['ask'],cursor:{epoch:'j',sequence:3}},5),true);
  ui.showQuestion(waiting);
  assert.equal(ui.asyncQuestion,undefined);
  await ui.answerQuestion(waiting.awaitsQuestion,true);
  assert.equal(calls.length,0);
});

function recoveringQuestion() {
  const draft = new ChatDraft();
  const frames = [], calls = [];
  const wire = { connectionEpoch: 2, subscribe(_method, _params, _un, _args, receive) {
    frames.push(receive);
    return { unsubscribe: async () => {} };
  }};
  const rpc = new RuntimeRpc(wire, {});
  rpc.status = async () => ({ capabilities: [CHAT_STATUS_FEED, SKIP_ASYNC_QUESTIONS] });
  rpc.prepareChatMessage = (sessionId, fence, text) => ({ sessionId, fence, text });
  rpc.sendChat = async message => { calls.push(message); return { ok: true, fence: message.fence }; };
  rpc.skipAsyncQuestions = async (_session, id) => { calls.push({ skip: id }); return { ok: true }; };
  async function enter(epoch = 'j') {
    const { ui, host } = questionFixture(false);
    Object.assign(ui, { draft, statusRead: 0, questionStream: 0, settledPrompts: new Map() });
    ui.service.rpcFor = () => rpc;
    ui.rememberPromptEpoch(epoch);
    ui.timeline.journalEpoch = epoch;
    ui.promptReady = true;
    await ui.loadCapabilities(ui.generation);
    return { ui, host };
  }
  return { frames, calls, draft, enter };
}

for (const close of ['leave', 'error', 'end']) {
  test('D4 a new snapshot restores the unanswered question exactly once after ' + close, async () => {
    const { frames, calls, draft, enter } = recoveringQuestion();
    const { ui: first } = await enter();
    frames[0]({ type: 'snapshot', sessions: [waiting] });
    const old = first.asyncQuestion;
    assert.equal(first.questionReady(old), true);
    first.questionChoice = 1;
    if (close === 'error') frames[0](undefined, new Error('temporary'));
    if (close === 'end') frames[0]({ type: 'end' });
    if (close !== 'leave') {
      assert.equal(first.questionChoice, -1);
      assert.equal(first.asyncQuestion, undefined);
      assert.equal(first.lastStatus, undefined);
      assert.equal(first.questionReady(old), false);
      await first.answerQuestion(old, true);
      await first.answerQuestion(old, false);
    }
    first.active = false;
    first.stopChatStatus();
    assert.equal(draft.pendingQuestion, 'ask');
    assert.equal(draft.retiredQuestions.has('ask'), false);
    const { ui } = await enter();
    assert.equal(frames.length, 2);
    frames[0]({ type: 'removed', sessionIds: ['chat'] });
    frames[1]({ type: 'status', session: waiting });
    assert.equal(ui.asyncQuestion, undefined, 'delta alone cannot reauthorize');
    frames[1]({ type: 'snapshot', sessions: [waiting] });
    assert.equal(ui.questionChoice, -1);
    const current = ui.asyncQuestion;
    assert.equal(current.itemId, old.itemId);
    assert.notEqual(current, old);
    assert.equal(ui.questionReady(current), true);
    ui.questionChoice = 1;
    await ui.answerQuestion(old, false);
    await ui.answerQuestion(old, true);
    assert.equal(calls.length, 0);
    await Promise.all([ui.answerQuestion(current, false), ui.answerQuestion(current, false), ui.answerQuestion(current, true)]);
    assert.equal(calls.length, 1);
    assert.match(calls[0].text, /Beta$/);
    frames[1]({ type: 'snapshot', sessions: [waiting] });
    assert.equal(ui.asyncQuestion, undefined);
    ui.stopChatStatus();
    const { ui: again } = await enter();
    frames[2]({ type: 'snapshot', sessions: [waiting] });
    assert.equal(again.asyncQuestion, undefined, 'settled question stays retired');
    frames[2]({ type: 'status', session: { ...waiting, awaitsQuestion: { ...waiting.awaitsQuestion, itemId: 'next' } } });
    assert.equal(again.questionReady(again.asyncQuestion), true);
    await again.answerQuestion(again.asyncQuestion, true);
    assert.deepEqual(calls[1], { skip: 'next' });
    again.stopChatStatus();
  });
}

test('D4 a gap cannot bypass withdrawal, removal, reset, changed pairing or blocking prompts', async () => {
  for (const mode of ['withdrawn', 'empty', 'removed', 'reset', 'identity', 'blocked']) {
    const { frames, calls, enter } = recoveringQuestion();
    const { ui: first } = await enter();
    frames[0]({ type: 'snapshot', sessions: [waiting] });
    const old = first.asyncQuestion;
    frames[0](undefined, new Error('temporary'));
    first.stopChatStatus();
    const { ui, host } = await enter(mode === 'reset' ? 'j2' : 'j');
    if (mode === 'removed') frames[1]({ type: 'removed', sessionIds: ['chat'] });
    if (mode === 'empty') frames[1]({ type: 'snapshot', sessions: [] });
    if (mode === 'withdrawn') frames[1]({ type: 'snapshot', sessions: [{ sessionId: 'chat' }] });
    if (mode === 'identity') host.profile.pairedDeviceId = 'different';
    const entry = mode === 'blocked' ? { ...waiting, awaitsBlockingQuestion: { itemId: 'first', text: 'block' } } : waiting;
    frames[1]({ type: 'snapshot', sessions: [entry] });
    if (!['identity', 'blocked'].includes(mode)) assert.equal(ui.asyncQuestion, undefined, mode);
    if (mode === 'blocked') assert.equal(ui.questionReady(ui.asyncQuestion), false);
    ui.questionChoice = 1;
    for (const question of [old, ui.asyncQuestion]) {
      await ui.answerQuestion(question, false);
      await ui.answerQuestion(question, true);
    }
    assert.deepEqual(calls, [], mode);
    ui.stopChatStatus();
  }
});

for (const reason of ['journal removal', 'skip receipt']) {
  test('D4 a confirmed ' + reason + ' during a status gap survives re-entry', async () => {
    const { frames, calls, draft, enter } = recoveringQuestion();
    const { ui: first } = await enter();
    frames[0]({ type: 'snapshot', sessions: [waiting] });
    const old = first.asyncQuestion;
    frames[0]({ type: 'end' });
    assert.equal(first.asyncQuestion, undefined);
    assert.equal(draft.pendingQuestion, 'ask');
    first.stopChatStatus();
    if (reason === 'journal removal') {
      Object.assign(first, { timeline: new ChatTimeline(), updateQueue() {}, renderTimeline() {}, remoteTailChanged() {} });
      first.timeline.reset({ epoch: 'j', items: [], liveCursor: { epoch: 'j', sequence: 2 } }, 4);
      const remove = (sequence, sessionId) => first.receive({ sessionId,
        batch: { items: [], removedItemIds: ['ask'], cursor: { epoch: 'j', sequence } } });
      remove(1, 'chat');
      remove(3, 'other');
      assert.equal(draft.retiredQuestions.has('ask'), false);
      remove(3, 'chat');
      assert.equal(first.timeline.wasRemoved('ask'), true);
    } else {
      const { ui: retry } = await enter();
      frames[1]({ type: 'status', session: { sessionId: 'other', asyncQuestionsSkippedThrough: 'ask' } });
      assert.equal(draft.retiredQuestions.has('ask'), false);
      frames[1]({ type: 'status', session: { ...waiting, asyncQuestionsSkippedThrough: 'ask' } });
      retry.stopChatStatus();
    }
    const { ui } = await enter();
    frames.at(-1)({ type: 'snapshot', sessions: [waiting] });
    ui.questionChoice = 1;
    for (const question of [old, ui.asyncQuestion]) {
      await ui.answerQuestion(question, false);
      await ui.answerQuestion(question, true);
    }
    assert.deepEqual(calls, []);
    assert.equal(ui.asyncQuestion, undefined);
    assert.equal(draft.retiredQuestions.has('ask'), true);
    frames.at(-1)({ type: 'status', session: { ...waiting, awaitsQuestion: { ...waiting.awaitsQuestion, itemId: 'new' } } });
    assert.equal(ui.questionReady(ui.asyncQuestion), true);
    ui.stopChatStatus();
  });
}

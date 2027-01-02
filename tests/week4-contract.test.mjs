import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { workflowSummary } from '../entry/src/main/ets/ui/models/WorkflowSummary.ets';

import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { PromptSuggestions, PROMPT_SUGGESTION, acceptPromptSuggestion, acceptsSwipe,
  canShowPromptSuggestion } from '../entry/src/main/ets/ui/models/OfficialParity.ets';
import { emptyContextDetails } from '../entry/src/main/ets/ui/models/ChatComposerDisplay.ets';

const src = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
const pane = src('ui/ChatPane');
const roster = extra => ({ state: 'monitoring', ...extra });
const task = { id: 'task', kind: 'workflow', description: 'Build', state: 'working' };
const view = { id: 'child', providerId: 'task', kind: 'workflow', name: 'Check', state: 'working', membership: 'live',
  invocation: { invocationId: 'one', generation: 0 }, firstObservedAt: 1, observedAt: 2, stoppable: false };
const tree = { phases: [{ index: 0, title: 'Test', total: 1, done: 1, failed: 0, queued: 0 }],
  agents: [{ index: 0, phaseIndex: 0, label: 'Unit', state: 'done' }] };
const live = name => roster({ children: [{ ...view, name, workflow: tree }] });
const ended = roster({ finishedRuns: [{ ...view, membership: 'settled', outcome: 'succeeded',
  state: 'done', settledAt: 5, workflow: tree }] });

// Synthetic phone responses after the host's capability projection. No provider or version guessing.
test('1.4.322 and 323 with no declaration, child-views only, and both reading capabilities', () => {
  for (const version of ['1.4.322', '1.4.323']) {
    const plain = workflowSummary(roster({ tasks: [task] }));
    assert.equal(plain[0].title, 'Build', version);
    assert.equal(plain[0].state, 'running');
    assert.equal(plain[0].stages.length, 0);
    const [settled] = workflowSummary(roster({ settledTasks: [{ ...task, state: 'done' }] }));
    assert.equal(settled.settled, true);
    assert.equal(settled.state, 'unknown');
    const children = workflowSummary(roster({ tasks: [task], children: [view] }));
    assert.deepEqual(children.map(run => [run.title, run.total]), [['Check', 0]]);
    const both = version === '1.4.322' ? roster({ children: [view] }) : { ...live('Check'), finishedRuns: [
      { ...ended.finishedRuns[0], invocation: { invocationId: 'prior', generation: 0 } }] };
    assert.deepEqual(workflowSummary(both).map(run => run.total), version === '1.4.322' ? [0] : [1, 1]);
  }
});

test('Unstoppable legacy rows may be filtered out entirely, non-Claude commands, agent work and empty data stay hidden', () => {
  const filtered = roster({ supportsTaskStop: true, tasks: [{ ...task, kind: 'command', stoppable: true }] });
  for (const sample of [filtered, null, undefined, roster({}), roster({ incomplete: true }),
    roster({ children: [{ ...view, kind: 'agent', workflow: tree }], workerDock: { revision: '1', open: true } }),
    roster({ tasks: [{ ...task, kind: 'monitor' }], finishedRuns: [{ ...view, kind: 'command' }] })]) {
    assert.deepEqual(workflowSummary(sample), []);
  }
  // A child explicitly supplied despite stoppable=false is still readable.
  assert.equal(workflowSummary(roster({ children: [view] }))[0].title, 'Check');
});

const sessionId = 'chat';
const page = (backgroundTasks, epoch = 'journal') => ({ sessionId, epoch, fence: 7, hasOlder: true,
  window: { oldest: { epoch, sequence: 1 } }, liveCursor: { epoch, sequence: 2 }, backgroundTasks,
  items: [{ itemId: 'msg', revision: 1, sequence: 1, body: { kind: 'message', role: 'assistant' } }] });
const batch = (backgroundTasks, sequence = 3, fence = 7, epoch = 'journal') => ({
  type: 'batch', sessionId, fence, backgroundTasks, batch: { cursor: { epoch, sequence }, items: [], removedItemIds: [] }
});

// Exercise the actual ChatPane methods with a real RuntimeRpc and timeline. Stub only UI and unrelated side effects.
const methods = ['load', 'receive', 'stopStream', 'syncConnection', 'older', 'rememberPromptEpoch', 'resetWorkflow',
  'replaceWorkflow', 'replaceWorkState', 'updateQueue', 'verifiedTailCompletion', 'remoteTailChanged', 'reportTail',
  'invalidateTail', 'timelineReady', 'suggestionValue', 'acceptSuggestion', 'predictionPreference', 'loadCapabilities'].map(name => {
  const method = pane.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
  assert.ok(method, name);
  return method[0];
});
const js = ts.transpileModule('class Pane {\n' + methods.join('\n') + '\n}', {
  compilerOptions: { target: ts.ScriptTarget.ES2022 }
}).outputText;
const Pane = Function('workflowSummary', 'CHAT_NETWORK_PAGE_SIZE', 'localized', '$r', 'friendlyError', 'RpcError',
  'PROMPT_SUGGESTION', 'acceptPromptSuggestion', 'canShowPromptSuggestion', 'pairingScope', 'ConnectionState',
  'CHAT_STATUS_FEED', 'emptyContextDetails',
  js + '\nreturn Pane;')(workflowSummary, 50, key => key, key => key, error => error.message, Error,
  PROMPT_SUGGESTION, acceptPromptSuggestion, canShowPromptSuggestion, pairingScope, { Connected: 'ready' },
  'status', emptyContextDetails);
const noop = () => {};
const random = { bytes: n => new Uint8Array(n) };

function fixture() {
  const calls = [], frames = [], visible = [], renders = [];
  const host = {
    asks: [], tail: page(live('history')),
    async call(method, params) {
      calls.push(method);
      if (method !== 'agentSession.history') throw new Error(method);
      if (this.denied) throw new Error('permission_denied');
      return { ok: true, page: params.direction === 'tail' ? this.tail : page(live('older')) };
    },
    subscribe(method, params, release, unsubscribe, listener) {
      calls.push(method);
      this.asks.push(params);
      frames.push(listener);
      return { unsubscribe: async () => calls.push(release) };
    }
  };
  const rpc = new RuntimeRpc(host, random);
  const profile = { hostId: 'A', publicKeyB64: 'fixture-A' };
  const snapshot = { profile, connectionEpoch: 1, state: 'ready' };
  const ui = Object.assign(new Pane(), {
    previewIdentity: pairingScope(profile),
    service: { rpcFor: () => rpc, chatRequested: noop,
      getHostSnapshot: id => id === snapshot.profile.hostId ? snapshot : undefined }, loadCapabilities: async () => {}, timeline: new ChatTimeline(), generation: 0, windowVersion: 0, workflows: [],
    online: true, visible: true, activeEpoch: 1, connectionEpoch: 1, sessionId, hostId: 'A', follow: true, tailEpoch: 0,
    tail: { pause: noop }, messageCount: 1, settledPrompts: new Map(), contentVersion: 0, readOnly: false,
    closeQueueEdit: noop, cancelSheetSearch: noop, clearMentions: noop, stopElapsedTimer: noop,
    scheduleHistoryBackfill: noop, cancelHistoryBackfill: noop,
    draft: { text: 'do not replace' }, onReady: noop, loadChatOptions: async () => {},
    renderTimeline(scroll) { renders.push(scroll); this.canWrite = this.timeline.fence > 0; },
    onVisibleTail: info => visible.push(info)
  });
  return { ui, host, snapshot, calls, frames, visible, renders };
}

test('History and snapshot/reset are full replacements. Top-level null wins. Loading older cannot replace the tail', async () => {
  const { ui, frames } = fixture();
  await ui.load();
  const [push] = frames;
  assert.equal(ui.workflows[0].title, 'history');
  assert.ok(!('backgroundTasks' in ui.work));
  push({ type: 'snapshot', backgroundTasks: live('top'), page: page(live('nested')) });
  assert.equal(ui.workflows[0].title, 'top');
  await ui.older();
  assert.equal(ui.workflows[0].title, 'top');
  push({ type: 'reset', backgroundTasks: null, page: page(live('ignored')) });
  assert.deepEqual(ui.workflows, []);
  push({ type: 'snapshot', page: page(ended) });
  assert.equal(ui.workflows[0].state, 'succeeded');
  ui.workflowOpen = true;
  push({ type: 'reset', page: page(undefined, 'other') });
  assert.equal(ui.workflowOpen, false);
  push(batch(live('stale journal'), 4, 9));
  assert.deepEqual(ui.workflows, []);
  push(batch(live('new journal'), 4, 9, 'other'));
  assert.equal(ui.workflows[0].title, 'new journal');
  push({ type: 'reset' });
  assert.deepEqual(ui.workflows, []);
});

test('remote history completion is visible only at the tail and revoked by a roster-only batch or disconnect', async () => {
  const { ui, frames, host, visible } = fixture();
  const turn = { turnId: 'turn', state: 'completed', completedAt: 101 };
  host.tail = { ...host.tail, working: false, hasNewer: false, latestTurn: { itemId: 'marker', turn },
    items: [{ itemId: 'marker', revision: 1, sequence: 0, body: { kind: 'turn', ...turn } }, ...host.tail.items] };
  await ui.load();
  assert.equal(visible.at(-1).verifiedCompletedAt, undefined);
  ui.reportTail(true);
  assert.deepEqual(visible.at(-1), { hostId: 'A', sessionId, connectionEpoch: 1, contentVersion: 1,
    atTail: true, verifiedCompletedAt: 101 });
  frames[0](batch(live('new roster')));
  assert.equal(visible.at(-1).verifiedCompletedAt, undefined);
  assert.equal(visible.at(-1).contentVersion, 1);
  frames[0]({ type: 'reset', page: host.tail });
  ui.reportTail(true);
  assert.equal(visible.at(-1).verifiedCompletedAt, 101);
  ui.online = false;
  ui.syncConnection();
  assert.equal(visible.at(-1).atTail, false);
  assert.equal(ui.verifiedCompletedAt, undefined);
});

test('Empty batches respect cursor and fence, retain absence, accept same-cursor revisions and clear on null', async () => {
  const { ui, frames, calls, visible, renders } = fixture();
  await ui.load();
  const [push] = frames;
  push(batch(undefined));
  visible.length = renders.length = 0;
  const before = ui.contentVersion;
  assert.equal(ui.workflows[0].title, 'history');
  push(batch(live('updated'), 4, 8));
  const updated = ui.workflows;
  push(batch(live('updated'), 4, 8));
  assert.equal(ui.workflows, updated);
  for (const old of [batch(null, 3, 8), batch(null, 5, 7), batch(null, 6, 9, 'former'), batch(null, NaN, 8),
    { ...batch(null, 6, 10), sessionId: 'elsewhere' }, { type: 'reset', sessionId, page: { ...page(null), sessionId: 'x' } }]) {
    push(old);
    assert.equal(ui.workflows[0].title, 'updated');
  }
  push(batch(ended, 4, 8));
  assert.equal(ui.workflows[0].state, 'succeeded');
  push(batch(null, 5, 8));
  assert.deepEqual(ui.workflows, []);
  assert.equal(ui.contentVersion, before);
  assert.deepEqual(visible, []);
  assert.deepEqual(renders, []);
  assert.ok(ui.canWrite);
  assert.equal(ui.timeline.ordered()[0].itemId, 'msg');
  assert.equal(ui.draft.text, 'do not replace');
  assert.deepEqual(calls, ['agentSession.history', 'agentSession.subscribe']);
  const message = batch(live('combined'), 6, 8);
  message.batch.items.push({ itemId: 'new', sequence: 6, revision: 1, body: { kind: 'message' } });
  push(message);
  assert.equal(ui.workflows[0].title, 'combined');
  assert.ok(!('backgroundTasks' in ui.work));
  assert.equal(ui.contentVersion, before + 1);
  assert.equal(visible.length, 1);
  assert.equal(ui.timeline.ordered().length, 2);
});

test('A roster sharing a turn update keeps input available, a closed subscription cannot revive the sheet', async () => {
  const { ui, frames, visible, renders, host } = fixture();
  host.tail.fence = 0;
  await ui.load();
  assert.equal(ui.canWrite, false);
  const [push] = frames;
  visible.length = 0;
  push(batch(live('started')));
  assert.ok(ui.canWrite);
  push({ ...batch(ended), working: false });
  assert.equal(ui.work.working, false);
  assert.equal(ui.workflows[0].state, 'succeeded');
  assert.equal(renders.at(-1), false);
  assert.deepEqual(visible, []);
  push({ type: 'end', sessionId });
  push(batch(live('stale')));
  assert.deepEqual(ui.workflows, []);
});

test('Host, connection, session, generation, offline and denied subscriptions fence out late replies', async () => {
  const { ui, frames, host, calls, snapshot } = fixture();
  await ui.load();
  for (const key of ['hostId', 'sessionId', 'connectionEpoch', 'generation']) {
    const old = ui[key];
    ui[key] = key.endsWith('Id') ? 'B' : old + 1;
    frames[0](batch(live('wrong scope')));
    assert.equal(ui.workflows[0].title, 'history', key);
    ui[key] = old;
  }
  ui.workflowOpen = true;
  ui.online = false;
  ui.syncConnection();
  assert.deepEqual(ui.workflows, []);
  assert.equal(ui.workflowOpen, false);
  ui.hostId = 'B';
  ui.online = true;
  ui.connectionEpoch = ui.activeEpoch = 2;
  snapshot.profile = {hostId:'B', publicKeyB64:'fixture-B'};
  snapshot.connectionEpoch = 2;
  ui.previewIdentity = pairingScope(snapshot.profile);
  host.tail = page(undefined);
  await ui.load();
  frames[0](batch(live('old host')));
  frames[1](batch(undefined));
  assert.deepEqual(ui.workflows, []);
  frames[1](batch(live('new host')));
  frames[1](undefined, new Error('permission_denied'));
  frames[1](batch(live('late')));
  assert.deepEqual(ui.workflows, []);
  assert.equal(ui.problem, 'permission_denied');
  host.denied = true;
  await ui.load();
  assert.deepEqual(ui.workflows, []);
  assert.equal(ui.draft.text, 'do not replace');
  assert.deepEqual(calls, ['agentSession.history', 'agentSession.subscribe', 'agentSession.unsubscribe',
    'agentSession.history', 'agentSession.subscribe', 'agentSession.unsubscribe', 'agentSession.history']);
});

test('Read-only sheet is independent of working, cache, read receipts, polling and operational RPCs', () => {
  assert.match(pane, /this\.turnElapsedBar\(\)\s+}\s+if \(this\.workflows\.length > 0 && this\.online\) \{\s+WorkflowSummaryCard/);
  assert.match(pane, /this\.messageCount > 0 \|\| this\.workflows\.length > 0/);
  const source = src('ui/WorkflowSummaryCard') + src('ui/models/WorkflowSummary');
  assert.doesNotMatch(source, /ChatTailCache|chatTails|setInterval|setTimeout|\.rpcFor|\.call\(|\.subscribe\(|onVisibleTail|markRead|onReady/);
  assert.doesNotMatch(pane + src('rpc/RuntimeRpc'), /workflowAgentTranscript|sessionActiveRuns|chatOpenTarget/);
  assert.doesNotMatch(pane.slice(pane.indexOf('  private renderTimeline('), pane.indexOf('  private updateContext(')), /workflow|backgroundTasks/i);
});

test('queuedMessageSend keeps the 322 strict shape on 323, even after the reviewed draft was replaced', async () => {
  const sent = [];
  const rpc = new RuntimeRpc({ call: async (method, params) => sent.push([method, JSON.parse(JSON.stringify(params))]) }, random);
  const old = rpc.prepareQueueEdit(sessionId, { messageId: 'q', body: rpc.prepareChatMessage(sessionId, 7, 'before').body });
  const method = 'agentSession.queuedMessageSend';
  await rpc.writeQueue(sessionId, 7, method, 'q');
  await rpc.writeQueue(sessionId, 7, method, 'q', null, old, 'after');
  for (const [name, wire] of sent) {
    assert.equal(name, method);
    assert.deepEqual(Object.keys(wire).sort(), ['envelope', 'messageId']);
    assert.equal(wire.messageId, 'q');
    assert.equal(wire.envelope.sessionId, sessionId);
    assert.equal(wire.envelope.payloadFingerprint, sent[0][1].envelope.payloadFingerprint);
  }
});

const prediction = (id, text = '再检查一下') => ({ id, text });
const publication = (value, seq = 2, fence = 7) => ({ ...batch(undefined, seq, fence), promptSuggestion: value });
async function codex(overrides = {}, status = [PROMPT_SUGGESTION]) {
  const f = fixture();
  const { ui, host } = f;
  const profile = { hostId: 'A', publicKeyB64: 'k' };
  host.connectionEpoch = 1;
  host.profile = profile;
  host.state = 'ready';
  ui.service.getHostSnapshot = () => host;
  Object.assign(ui, { agent: 'codex', active: true, predictionsEnabled: true, predictions: new PromptSuggestions(),
    previewIdentity: pairingScope(profile), draft: new ChatDraft(), prompts: [], statusRead: 0, ...overrides });
  if (status instanceof Promise) {
    ui.service.rpcFor().status = () => status;
    ui.loadCapabilities = Pane.prototype.loadCapabilities;
  } else {
    ui.loadCapabilities = async () => { ui.capabilities = status; };
  }
  await ui.load();
  ui.promptReady = true;
  return f;
}

test('Codex in a normal session, Bot home and side chat negotiate and accept only current explicit top-level batches', async () => {
  for (const botId of ['', 'home', 'side']) {
    const { ui, host, calls, frames: [push] } = await codex({ botId });
    assert.deepEqual(host.asks[0], { sessionId, cursor: { epoch: 'journal', sequence: 2 }, capabilities: { promptSuggestions: 1 } });
    const nested = batch(undefined, 2);
    nested.batch.promptSuggestion = prediction('ignored');
    push(nested);
    assert.equal(ui.suggestionValue(), '');
    push(publication(prediction('a')));
    assert.equal(ui.suggestionValue(), '再检查一下');
    const first = ui.candidate.token;
    push(batch(undefined, 2));
    push(publication(prediction('a', 'duplicate')));
    assert.equal(ui.suggestionValue(), '再检查一下');
    push(publication(null));
    push(publication(prediction('a')));
    assert.equal(ui.suggestionValue(), '');
    push(publication(prediction('b'), 3));
    push(publication(null, 2));
    push(publication(null, 3, 6));
    push({ ...publication(null, 3), sessionId: 'stale' });
    assert.equal(ui.suggestionValue(), '再检查一下');
    ui.acceptSuggestion(first);
    assert.equal(ui.draft.text, '');
    const token = ui.candidate.token;
    for (const [key, value] of Object.entries({ active: false, working: true, picking: true, dictating: true,
      queuedCount: 1, queued: [{}], prompts: [{}], asyncQuestion: {}, lastStatus: { awaitsBlockingQuestion: true },
      optionOpen: true, hostWorking: true, online: false, readOnly: true, promptReady: false })) {
      const prev = ui[key];
      ui[key] = value;
      ui.acceptSuggestion(token);
      assert.equal(ui.draft.text, '', key);
      ui[key] = prev;
    }
    for (const [key, value] of Object.entries({ composing: true, text: ' ', attachments: [{}], pendingSend: {}, pendingQuestion: 'q' })) {
      const prev = ui.draft[key];
      ui.draft[key] = value;
      ui.acceptSuggestion(token);
      assert.equal(ui.draft.text.trim(), '', key);
      ui.draft[key] = prev;
    }
    host.profile.publicKeyB64 = 'other';
    ui.acceptSuggestion(token);
    host.profile.publicKeyB64 = 'k';
    assert.equal(ui.draft.text, '');
    ui.acceptSuggestion(token);
    ui.acceptSuggestion(token);
    assert.equal(ui.draft.text, '再检查一下');
    assert.equal(ui.draft.version, 1);
    assert.equal(ui.suggestionValue(), '');
    ui.draft.editText('', 0);
    assert.equal(ui.suggestionValue(), '');
    assert.deepEqual(calls, ['agentSession.history', 'agentSession.subscribe']);
  }
});

test('Slow status upgrades once at live cursor, rejects retired streams, disabled settings and superseded sessions', async () => {
  const status = Promise.withResolvers();
  const { ui, host, frames } = await codex({}, status.promise);
  assert.equal(host.asks[0].capabilities, undefined);
  frames[0](publication(prediction('a'), 3));
  assert.equal(ui.suggestionValue(), '');
  status.resolve({ capabilities: [PROMPT_SUGGESTION] });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(host.asks.length, 2);
  assert.equal(host.asks[1].cursor.sequence, 3);
  frames[1](publication(prediction('b'), 3));
  frames[0](publication(null, 4));
  assert.equal(ui.suggestionValue(), '再检查一下');
  ui.predictionsEnabled = false;
  ui.predictionPreference();
  assert.equal(host.asks[2].capabilities, undefined);
  frames[1](publication(prediction('late'), 4));
  assert.equal(ui.suggestionValue(), '');
  ui.predictionsEnabled = true;
  ui.predictionPreference();
  frames[3](publication(prediction('fresh'), 4));
  assert.equal(ui.suggestionValue(), '再检查一下');
  ui.stopStream();
  ui.sessionId = 'other';
  frames[3](publication(prediction('stale'), 5));
  assert.equal(ui.candidate, undefined);
  for (const [overrides, caps] of [[{}, []], [{ readOnly: true }], [{ agent: 'other' }], [{ predictionsEnabled: false }]]) {
    const f = await codex(overrides, caps);
    assert.equal(f.host.asks[0].capabilities, undefined);
    f.frames[0](publication(prediction('bad')));
    assert.equal(f.ui.suggestionValue(), '');
  }
});

test('Rejecting optional capability downgrades once per connection and discards late frames', async () => {
  const { host, frames, ui } = await codex();
  const rpc = ui.service.rpcFor();
  frames[0](undefined, Object.assign(new Error(), { code: 'invalid_params' }));
  assert.equal(host.asks[1].capabilities, undefined);
  frames[0](publication(prediction('old')));
  frames[1](publication(prediction('unsolicited')));
  assert.equal(ui.suggestionValue(), '');
  const received = [];
  rpc.subscribeChat('other', () => received.push(1), undefined, true);
  assert.equal(host.asks[2].capabilities, undefined);
  host.connectionEpoch++;
  frames[2](publication(null));
  assert.deepEqual(received, []);
  rpc.subscribeChat('other', noop, undefined, true);
  assert.equal(host.asks[3].capabilities.promptSuggestions, 1);
});

test('Rightward gesture, Tab and right arrow only fill an empty draft. IME, modifiers and newline never send', async () => {
  const method = src('ui/ChatRichInput').match(/^  private handleKey\([^]*?^  }/m)[0];
  const body = ts.transpileModule('class Editor {\n' + method + '\n}', { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const Editor = Function('KeyType', 'KeyCode', body + '\nreturn Editor;')({ Down: 1, Up: 0 },
    { KEYCODE_TAB: 1, KEYCODE_DPAD_RIGHT: 2, KEYCODE_ENTER: 3 });
  let sent = 0;
  for (const key of [1, 2, 'swipe']) {
    const { ui, frames, calls } = await codex();
    frames[0](publication(prediction('one')));
    const input = Object.assign(new Editor(), { held: new Set(), editable: true, draft: ui.draft,
      input: { getPreviewText: () => ({ value: '' }) }, suggestionAvailable: true, suggestionToken: ui.candidate.token,
      onAcceptSuggestion: token => ui.acceptSuggestion(token), onSend: () => sent++, enterAction: 'newline' });
    const press = (keyCode, mod = '', type = 1) => input.handleKey({ keyCode, type, metaKey: Number(mod === 'meta'),
      getModifierKeyState: ([name]) => {
        assert.ok(['Shift', 'Ctrl', 'Alt'].includes(name));
        return name.toLowerCase() === mod;
      } });
    for (const sample of [[100,-45,1,600],[9,45,1,500],[50,18,1,200],[50,50,60,500]]) assert.equal(acceptsSwipe(...sample), false);
    assert.equal(acceptsSwipe(30,16,2,450), true);
    assert.equal(press(1, 'shift'), false);
    assert.equal(press(2, 'ctrl'), false);
    input.draft.composing = true;
    assert.equal(press(2), false);
    assert.equal(press(3), false);
    input.draft.composing = false;
    assert.equal(input.draft.text, '');
    if (key === 'swipe') {
      if (acceptsSwipe(50,40,0,1)) input.onAcceptSuggestion(input.suggestionToken);
    } else {
      assert.equal(press(key), true);
      assert.equal(press(key), true);
      press(key, '', 0);
    }
    assert.equal(input.draft.text, '再检查一下');
    assert.equal(press(3), false);
    input.enterAction = 'send';
    assert.equal(press(3, 'shift'), false);
    assert.equal(press(3, 'meta'), false);
    assert.equal(press(3, 'alt'), false);
    input.input.getPreviewText = () => ({ value: 'pin' });
    assert.equal(press(3), false);
    assert.equal(sent, 0);
    assert.deepEqual(calls, ['agentSession.history', 'agentSession.subscribe']);
    input.input.getPreviewText = () => undefined;
    assert.equal(press(3), true);
    assert.equal(press(3), true);
    assert.equal(sent, 1);
    sent = 0;
  }
});

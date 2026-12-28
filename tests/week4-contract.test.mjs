import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { workflowSummary } from '../entry/src/main/ets/ui/models/WorkflowSummary.ets';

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
  'invalidateTail', 'timelineReady'].map(name => {
  const method = pane.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
  assert.ok(method, name);
  return method[0];
});
const js = ts.transpileModule('class Pane {\n' + methods.join('\n') + '\n}', {
  compilerOptions: { target: ts.ScriptTarget.ES2022 }
}).outputText;
const Pane = Function('workflowSummary', 'CHAT_NETWORK_PAGE_SIZE', 'localized', '$r', 'friendlyError', 'RpcError',
  js + '\nreturn Pane;')(workflowSummary, 50, key => key, key => key, error => error.message, Error);
const noop = () => {};
const random = { bytes: n => new Uint8Array(n) };

function fixture() {
  const calls = [], frames = [], visible = [], renders = [];
  const host = {
    tail: page(live('history')),
    async call(method, params) {
      calls.push(method);
      if (method !== 'agentSession.history') throw new Error(method);
      if (this.denied) throw new Error('permission_denied');
      return { ok: true, page: params.direction === 'tail' ? this.tail : page(live('older')) };
    },
    subscribe(method, params, release, unsubscribe, listener) {
      calls.push(method);
      frames.push(listener);
      return { unsubscribe: async () => calls.push(release) };
    }
  };
  const rpc = new RuntimeRpc(host, random);
  const ui = Object.assign(new Pane(), {
    service: { rpcFor: () => rpc, chatRequested: noop }, loadCapabilities: async () => {}, timeline: new ChatTimeline(), generation: 0, windowVersion: 0, workflows: [],
    online: true, visible: true, activeEpoch: 1, connectionEpoch: 1, sessionId, hostId: 'A', follow: true, tailEpoch: 0,
    tail: { pause: noop }, messageCount: 1, settledPrompts: new Map(), contentVersion: 0, readOnly: false,
    closeQueueEdit: noop, cancelSheetSearch: noop, clearMentions: noop, stopElapsedTimer: noop,
    draft: { text: 'do not replace' }, onReady: noop, loadChatOptions: async () => {},
    renderTimeline(scroll) { renders.push(scroll); this.canWrite = this.timeline.fence > 0; },
    onVisibleTail: info => visible.push(info)
  });
  return { ui, host, calls, frames, visible, renders };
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
  const { ui, frames, host, calls } = fixture();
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

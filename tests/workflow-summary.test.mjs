import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { workflowSummary } from '../entry/src/main/ets/ui/models/WorkflowSummary.ets';

const phase = (extra = {}) => ({ index: 1, title: 'Verify', total: 1, done: 1, failed: 0, queued: 0, ...extra });
const agent = (extra = {}) => ({ index: 0, label: 'Lint', state: 'done', phaseIndex: 1, ...extra });
const tree = (extra = {}) => ({ phases: [phase()], agents: [agent()], ...extra });
const child = (extra = {}) => ({ id: 'work:1', kind: 'workflow', providerId: 'task-1', name: 'Build',
  invocation: { invocationId: 'call:1', generation: 1 }, membership: 'live', state: 'working',
  firstObservedAt: 1, observedAt: 2, stoppable: false, workflow: tree(), ...extra });
const finished = (extra = {}) => child({ membership: 'settled', state: 'done', outcome: 'succeeded',
  observedAt: 4, settledAt: 4, ...extra });
const roster = (extra = {}) => ({ state: 'monitoring', ...extra });
const decode = (workflow, extra = {}) => workflowSummary(roster({ finishedRuns: [finished({ workflow })], ...extra }))[0];
const card = readFileSync(new URL('../entry/src/main/ets/ui/WorkflowSummaryCard.ets', import.meta.url), 'utf8');
const helpers = card.slice(card.indexOf('function stateText'), card.indexOf('@Component'));
const { summary, compact, tone } = Function('localized', 'localizedArgs', '$r', ts.transpileModule(helpers, {}).outputText +
  '\nreturn { summary: summaryText, compact: compactProgress, tone: workflowTone };')(
  key => key, (key, ...args) => key + '(' + args.join(',') + ')', key => key);

test('Workflow groups by phase id, keeps unphased counts separate, never uses an index as an offset', () => {
  const workflow = tree({
    phases: [phase(), phase({ index: 8, title: '', total: 3, done: 0, failed: 1, queued: 1 })],
    unphased: { total: 1, done: 1, failed: 0, queued: 0 },
    agents: [agent(), agent({ index: 1, phaseIndex: 8, state: 'running' }),
      agent({ index: 2, phaseIndex: 8, state: 'failed', error: 'bad step' }),
      agent({ index: 3, phaseIndex: 8, state: 'queued' }), agent({ index: 4, phaseIndex: undefined })]
  });
  const [run] = workflowSummary(roster({ children: [child({ workflow })] }));
  assert.equal(run.state, 'running');
  assert.equal(run.incomplete, false);
  assert.deepEqual(run.stages.map(s => [s.index, s.agents.length]), [[1, 1], [8, 3], [-1, 1]]);
  assert.match(summary(run), /workflow_stage_progress\(2,2\).*workflow_completed_summary\(2,5\).*failed_count\(1\).*queued_count\(1\)/);
  assert.equal(run.stages[1].agents[1].error, 'bad step');
  assert.equal(decode(tree()).state, 'succeeded');
  assert.match(summary(decode(tree())), /workflow_finished.*workflow_succeeded.*succeeded_count\(1\)/);
});

test('Duplicate views, provider task aliases and old invocations count once, active work stays first after a send', () => {
  const active = child({ invocation: { invocationId: 'call:1', generation: 2 } });
  const rows = roster({ children: [child(), child(), active, child({ invocation: { invocationId: 'next', generation: 2 } })],
    tasks: [{ id: 'task-1', kind: 'workflow' }], settledTasks: [{ id: 'work:1', kind: 'workflow' }],
    finishedRuns: [finished({ outcome: 'failed' }), finished({ observedAt: 3 })], lastSendAt: 4 });
  const before = structuredClone(rows);
  const runs = workflowSummary(rows);
  assert.deepEqual(rows, before);
  assert.deepEqual(runs.map(row => row.state), ['running', 'running', 'failed']);
  assert.equal(runs[2].previous, true);
  assert.match(compact(runs[2]), /workflow_failed/);
  assert.equal(tone(runs[2]), 'danger');
  assert.match(summary(runs[2]), /workflow_previous.*workflow_failed/);
  assert.equal(workflowSummary(roster({ finishedRuns: [finished()], lastSendAt: 3 }))[0].previous, false);
});

test('compact workflow entrance reserves success for explicit complete outcomes and surfaces exceptions', () => {
  const success = decode(tree());
  assert.equal(tone(success), 'done');
  assert.match(compact(success), /workflow_stage_progress\(1,1\)/);
  for (const patch of [{ settled: false }, { truncated: true }, { incomplete: true }, { done: 0 },
    { state: 'cancelled' }, { state: 'unknown' }]) {
    assert.notEqual(tone({ ...success, ...patch }), 'done');
  }
  assert.match(compact({ ...success, incomplete: true }), /workflow_incomplete/);
  assert.match(compact({ ...success, previous: true }), /workflow_previous/);
  assert.match(compact({ ...success, truncated: true }), /workflow_truncated_hint/);
  assert.match(compact({ ...success, failed: 2, previous: true, truncated: true }), /workflow_failed_count\(2\)/);
  const header = card.slice(card.indexOf('  entrance('), card.indexOf('.bindSheet'));
  assert.match(header, /CompactStatusRow[\s\S]+Color\.Transparent/);
  assert.doesNotMatch(header, /maxLines\(2\)|minHeight: 44|orca_code_block_surface|\.border\(|\.shadow\(/);
  assert.match(card, /case 'done': return \$r\('app.media.ui_check_circle'\)/);
});

test('Only verified settled outcomes can succeed, an ended run never leaves live or queued agents', () => {
  for (const outcome of ['failed', 'cancelled', 'succeeded', 'unknown', 'future', undefined]) {
    const [run] = workflowSummary(roster({ finishedRuns: [finished({ outcome })] }));
    assert.equal(run.state, ['failed', 'cancelled', 'succeeded'].includes(outcome) ? outcome : 'unknown');
  }
  for (const state of ['unverifiable', 'new', null, undefined]) {
    const [run] = workflowSummary(roster({ children: [finished({ state })] }));
    assert.equal(run.state, 'unknown');
    assert.doesNotMatch(summary(run), /succeeded|completed_summary/);
  }
  const pending = tree({ phases: [phase({ done: 0 })], agents: [agent({ state: 'running' })] });
  for (const outcome of ['cancelled', 'failed', 'succeeded', 'unknown']) {
    const [row] = workflowSummary(roster({ finishedRuns: [finished({ outcome, workflow: pending })] }));
    assert.equal(row.state, outcome === 'succeeded' ? 'unknown' : outcome);
    assert.equal(row.stages[0].agents[0].state, outcome === 'cancelled' ? 'cancelled' : 'unknown');
  }
  assert.deepEqual(workflowSummary(roster({ finishedRuns: [child()] })), []);
  assert.equal(workflowSummary(roster({ children: [child({ outcome: 'succeeded' })] }))[0].state, 'running');
});

test('Incompleteness and mobile trimming suppress success and denominators while reporting known omissions', () => {
  const trimmed = decode(tree({ phases: [phase({ total: 13, done: 13 })],
    agents: Array.from({ length: 5 }, (_, index) => agent({ index })) }));
  assert.equal(trimmed.stages[0].omitted, 8);
  assert.equal(trimmed.truncated, true);
  assert.equal(trimmed.total, 13);
  for (const run of [trimmed, decode(tree(), { incomplete: true }),
    decode(tree({ phases: [], agents: [agent({ phaseIndex: undefined })] }))]) {
    assert.equal(run.incomplete, true);
    assert.equal(run.state, 'unknown');
    assert.doesNotMatch(summary(run), /succeeded|completed_summary|stage_progress/);
  }
  assert.match(summary(trimmed), /workflow_truncated_hint/);
});

test('Reject unsafe integers, duplicate or dangling indices, inconsistent breakdowns and malformed arrays', () => {
  for (const n of [NaN, Infinity, -1, 1.5, '1', null, Number.MAX_SAFE_INTEGER + 1]) {
    for (const key of ['total', 'done', 'failed', 'queued', 'index']) {
      assert.equal(decode(tree({ phases: [phase({ [key]: n })] })).incomplete, true, key);
    }
    assert.equal(decode(tree({ agents: [agent({ index: n })] })).incomplete, true);
  }
  for (const bad of [null, {}, [], tree({ phases: [null] }), tree({ agents: 'bad' }), tree({ unphased: null }),
    tree({ phases: [phase(), phase()] }), tree({ agents: [agent(), agent()] }), tree({ agents: [agent({ phaseIndex: 2 })] }),
    tree({ agents: [agent({ state: 'future' })] }), tree({ phases: [phase({ failed: 1 })] }),
    tree({ phases: [phase({ done: 0 })] }), tree({ agents: [agent({ label: {} })] })]) {
    const run = decode(bad);
    assert.equal(run.state, 'unknown');
    assert.equal(run.incomplete, true);
    assert.equal(run.stages.length, 0);
  }
  for (const bad of [null, [], 2, 'bad', { children: [child()] }, roster({ children: [null, child({ id: '' }),
    child({ invocation: null }), child({ invocation: { generation: NaN } }), child({ membership: '?' })] })]) {
    assert.deepEqual(workflowSummary(bad), []);
  }
});

test('Bound the entire panel and render only sanitized plain labels, messages and failed agent errors', () => {
  const phases = Array.from({ length: 201 }, (_, index) => phase({ index, title: 'x'.repeat(81) }));
  const agents = phases.map(({ index }) => agent({ index, phaseIndex: index, label: 'a'.repeat(90) }));
  const run = decode({ phases, agents });
  assert.equal(run.stages.length, 200);
  assert.equal(run.omittedPhases, 1);
  assert.equal(run.stages.flatMap(group => group.agents).length, 200);
  assert.equal(run.stages[0].title.length, 80);
  assert.equal(run.stages[0].agents[0].label.length, 80);
  assert.equal(run.truncated && run.incomplete, true);
  assert.equal(run.state, 'unknown');
  const [failed] = workflowSummary(roster({ finishedRuns: [finished({ outcome: 'failed', name: 'x'.repeat(100),
    lastMessage: 'Hello\n\u202eWorld', operation: { input: 'DO_NOT_USE' },
    workflow: tree({ phases: [phase({ failed: 1, done: 0 })],
      agents: [agent({ state: 'failed', error: 'e'.repeat(301), toolName: 'DO_NOT_USE' })] }) })] }));
  assert.equal(failed.title.length, 80);
  assert.equal(failed.stages[0].agents[0].error.length, 300);
  assert.equal(failed.truncated, true);
  assert.doesNotMatch(JSON.stringify(failed), /DO_NOT_USE|\u202e|\\n/);
  assert.doesNotMatch(card, /WebView|Web\(|RichText|Markdown|onVisibleTail|setInterval|setTimeout|rpcFor/);
  assert.match(card, /bindSheet[\s\S]*SheetSize.LARGE/);
  for (const name of ['focusBox', 'accessibilityText', 'RADIUS.control', 'workflow_omitted_count']) assert.ok(card.includes(name));
});

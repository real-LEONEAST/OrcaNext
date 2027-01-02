import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { agentActivityRows, agentNeedsYou, agentRunning, copyAgentRow } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { agentClearedKey, partitionAgentSessions } from '../entry/src/main/ets/ui/models/AgentSessionFilter.ets';
import { agentSemanticStatus, filterAgentSessions } from '../entry/src/main/ets/ui/models/Batch1Polish.ets';
import { worktreeTitle } from '../entry/src/main/ets/ui/models/RecentWorktrees.ets';
import { resolveSessionBot } from '../entry/src/main/ets/ui/models/SessionIdentity.ets';

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8').replaceAll('\r', '');
const index = read('ets/pages/Index.ets');
const strings = new Map(JSON.parse(read('resources/base/element/string.json')).string.map(s => [s.name, s.value]));
function part(text, start, end) {
  const a = text.indexOf(start), b = text.indexOf(end, a + start.length);
  assert.ok(a >= 0 && b > a, start + ' to ' + end);
  return text.slice(a, b);
}

// Run the actual builder with the argument retained by ForEach. Evaluate the row's
// display expressions against its returned props, without an ArkUI renderer.
const item = part(index, 'struct SessionActivityRowItem', '@Entry({ useSharedStorage: true })');
const weight = part(item, '.fontWeight(', ')\n').slice('.fontWeight('.length);
const label = part(item, '.accessibilityText(', ')\n    .onClick').slice('.accessibilityText('.length);
const eligible = part(read('ets/ui/ActivityPage.ets'), 'export function eligibleActivity', '@Component')
  .replace('export ', '');
const methods = part(index, '  private sessionBatchRows()', '  private currentSessionRow(') +
  part(index, '  private currentSessionRow(', '  @Builder\n  sessionFilterOptionRow(')
    .replace('  @Builder\n', '').replace('SessionActivityRowItem({', 'return ({') +
  part(index, '  private agentsListed()', '  // The first button centre');
const deps = { agentNeedsYou, agentRunning, copyAgentRow, ConnectionState, agentClearedKey, partitionAgentSessions,
  filterAgentSessions, worktreeTitle, resolveSessionBot, FontWeight: { Bold: 'bold', Medium: 'medium', Regular: 'regular' },
  localized: key => strings.get(key), $r: key => key.replace('app.string.', '') };
const js = ts.transpileModule(eligible + '\nclass Page {\n' + methods + '\n}\n' +
  'function render() { return { weight: ' + weight + ', label: ' + label + ' }; }',
  { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
const { Page, render } = Function(...Object.keys(deps), js + '\nreturn {Page, render}')(...Object.values(deps));

const pane = (paneKey, sortAt, unread = true, status = 'done') =>
  ({ paneKey, state: status, activity: { listed: true, status, sortAt, title: paneKey, unread } });
function fixture(agents, workspaceUnread = false) {
  const writes = [], messages = [];
  const host = { profile: { hostId: 'pc' }, state: ConnectionState.Connected, connectionEpoch: 7 };
  const rpc = new RuntimeRpc({ async call(method, params) {
    writes.push({ method, ...params });
    return { applied: params.paneKeys[0] !== 'failed' };
  } }, {});
  const client = { listHostSnapshots: () => [host], getHostSnapshot: () => host, rpcFor: () => rpc };
  const page = Object.assign(new Page(), { client, agentFilterHost: '', sessionQuery: '', agentSortMode: 'recent',
    clearedDoneKeys: [], navigationRequest: 1, homeBots: [], tabInteractive: () => true,
    getUIContext: () => ({ getPromptAction: () => ({ showToast: ({ message }) => messages.push(message) }) }) });
  const feed = page.agentFeed = new AgentFeed(client, snapshot => { page.agentRows = snapshot.rows; });
  const rows = agentActivityRows('pc', 'Desktop', { worktrees: [
    { worktreeId: 'w', displayName: '项目', branch: 'refs/heads/main', unread: workspaceUnread, agents }
  ] });
  const online = { hostId: 'pc', name: 'Desktop', epoch: 7, received: true, rpc, writes: new Map(),
    rows, worktreeRows: rows, readVersion: 0 };
  feed.online.set('pc', online);
  feed.refreshHost = () => {}; // No network polling. Keep the real setRead acknowledgement and watermark merge.
  feed.update();
  return { page, online, host, writes, messages };
}

test('已完成 64 keeps the done indicator and updates the same row props and accessibility text after each receipt', async () => {
  const { page, writes, messages } = fixture(Array.from({ length: 64 }, (_, i) => pane('p' + i, 100 + i)));
  const anchors = page.sessionGroups().done;
  assert.equal(anchors.length, 64);
  assert.equal(page.agentStatusText('other'), '状态待确认');
  assert.doesNotMatch(item, /UnreadBellIcon\(/);
  assert.match(item, /this\.row\.status === 'done' && !this\.row\.unread\)/);
  assert.match(item, /app\.media\.ui_check/);
  assert.match(item, /SemanticStatusDot\(\{\s+status: agentSemanticStatus\(this.row.status\),[^]*?label: this.statusText/);
  for (const row of anchors) {
    const props = page.sessionActivityRow(row);
    assert.equal(props.previewText, 'main');
    assert.deepEqual(render.call(props), { weight: 'bold', label: row.title + ' · 已完成 · 项目 · 未读' });
  }
  await page.sessionMenu()[0].action();
  assert.deepEqual(writes, anchors.map(row => ({ method: 'agentActivity.setRead', paneKeys: [row.paneKey],
    read: true, upToTimestamp: row.time })));
  assert.deepEqual(messages, ['标为已读 64 · 已跳过 0 · 失败 0']);
  assert.equal(page.sessionMenu()[0].enabled, false);
  assert.equal(page.sessionGroups().done.length, 64);
  for (const anchor of anchors) {
    const props = page.sessionActivityRow(anchor);
    assert.notEqual(props.row, anchor);
    assert.equal(page.sessionRowKey(props.row), page.sessionRowKey(anchor));
    assert.equal(agentSemanticStatus(props.row.status), 'done');
    assert.equal(props.previewText, 'main');
    assert.deepEqual(render.call(props), { weight: 'regular', label: anchor.title + ' · 已完成 · 项目' });
  }
});

test('legacy workspace unread stays on the shared feed, with no pane bells, menu writes or clear fallback reads', async () => {
  const legacy = Array.from({ length: 64 }, (_, i) => ({ paneKey: 'old' + i, state: 'done', updatedAt: 1 + i }));
  const { page, writes } = fixture(legacy, true);
  assert.ok(page.agentRows.every(row => row.tree.isUnread && row.unread && row.paneUnread === false));
  assert.equal(page.sessionMenu()[0].enabled, false);
  for (const row of page.sessionGroups().done) {
    assert.equal(row.paneUnread, false);
    assert.equal(render.call(page.sessionActivityRow(row)).weight, 'regular');
  }
  await page.sessionMenu()[0].action();
  assert.deepEqual(writes, []);
  page.client.rpcFor = () => ({ clearAgentActivity: async () => false });
  await page.runActivityBatch('clear-done', page.sessionBatchRows(), true);
  assert.deepEqual(writes, []);
  assert.ok(page.agentRows.every(row => row.unread));
});

test('mixed batch counts only unread panes, skips pending prompts, invalid times and changed cutoffs, and reports rejected writes', async () => {
  const { page, online, writes, messages } = fixture([
    pane('ok', 100, true, 'working'), pane('failed', 90), pane('changed', 80), pane('seen', 70, false),
    pane('waiting', 60, true, 'waiting'), pane('invalid', 0), { paneKey: 'legacy', state: 'done', updatedAt: 50 }
  ], true);
  const working = page.sessionGroups().working.find(row => row.paneKey === 'ok');
  online.worktreeRows = online.worktreeRows.map(row => row.paneKey === 'changed' ? { ...row, time: 81 } : row);
  assert.equal(page.sessionMenu()[0].enabled, true);
  await page.sessionMenu()[0].action();
  assert.deepEqual(writes.map(w => w.paneKeys[0]), ['ok', 'failed']);
  assert.deepEqual(messages, ['标为已读 1 · 已跳过 3 · 失败 1']);
  assert.equal(render.call(page.sessionActivityRow(working)).weight, 'regular');
  assert.equal(page.sessionGroups().done.find(row => row.paneKey === 'failed').unread, true);
  assert.equal(page.batchBusy, false);
});

test('late replies never clear a newer event or count a different connection as confirmed', async () => {
  const { page, online, host, writes, messages } = fixture([pane('one', 30), pane('two', 20), pane('three', 10)]);
  const anchor = page.sessionGroups().done[0];
  const batch = page.sessionMenu()[0].action();
  online.rows = online.worktreeRows = online.rows.map(row =>
    row === anchor ? { ...row, time: 31, title: '更新', tree: { ...row.tree, branch: 'new' } } : row);
  host.connectionEpoch++;
  await batch;
  assert.equal(writes.length, 1);
  assert.deepEqual(messages, ['标为已读 0 · 已跳过 3 · 失败 0']);
  const props = page.sessionActivityRow(anchor);
  assert.equal(props.previewText, 'new');
  assert.deepEqual(render.call(props), { weight: 'bold', label: '更新 · 已完成 · 项目 · 未读' });
});

test('done sessions omit redundant status preview when branch matches worktree title or is empty', () => {
  const { page } = fixture([
    pane('same', 100, false, 'done'),
    pane('empty', 90, false, 'done')
  ]);
  const rows = page.sessionGroups().done;
  const same = rows.find(r => r.paneKey === 'same');
  const empty = rows.find(r => r.paneKey === 'empty');
  same.tree = { ...same.tree, displayName: 'main', branch: 'refs/heads/main' };
  empty.tree = { ...empty.tree, displayName: '杂项', branch: '' };
  assert.equal(page.sessionActivityRow(same).previewText, '');
  assert.equal(page.sessionActivityRow(empty).previewText, '');
});

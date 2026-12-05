import assert from 'node:assert/strict';
import { agentActivityRows } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { workspaceConversationRows } from '../entry/src/main/ets/ui/models/WorkspaceConversationRows.ets';
import { otherTerminalTabs } from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import test from 'node:test';
import { HandshakeError } from '../entry/src/main/ets/crypto/ClientHandshake.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { chatContextLabel, chatPermissions, mergeChatContext } from '../entry/src/main/ets/rpc/ChatComposerOptions.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { chatRefusalMessage, connectionLabel, friendlyError, pathSummary, sendError } from '../entry/src/main/ets/ui/models/Presentation.ets';
import { TerminalBuffer } from '../entry/src/main/ets/ui/models/TerminalBuffer.ets';

const cursor = (sequence, epoch = 'fixture-epoch') => ({ epoch, sequence });
const message = (itemId, sequence, revision = 1, sequenceIndex = 0) => ({
  itemId, sequence, revision, sequenceIndex, body: {
    kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: 'fixture' }]
  }
});
const page = (items, { newest = 9, oldest = 4, epoch = 'fixture-epoch', hasOlder = true, fence = 1 } = {}) => ({
  items, epoch, fence, hasOlder, liveCursor: cursor(newest, epoch),
  window: { oldest: cursor(oldest, epoch), nextCursor: cursor(oldest, epoch) }
});

test('workspace sessions include idle children in order without adding them to the home feed', () => {
  const ready = (paneKey, parentPaneKey) => ({ paneKey, parentPaneKey, state: 'ready', agentType: 'claude' });
  const fixture = { worktrees: [
    { worktreeId: 'alpha', hostId: 'local', agents: [
      ready('child', 'parent'), ready('orphan', 'absent'), ready('cycle-a', 'cycle-b'),
      { paneKey: 'parent', state: 'done', agentType: 'codex' }, ready('cycle-b', 'cycle-a')
    ] },
    { worktreeId: 'other', hostId: 'paired-elsewhere', agents: [ready('outside', 'parent')] }
  ] };
  assert.deepEqual(agentActivityRows('fixture', 'Fixture', fixture).map(row => row.paneKey), ['parent']);
  const rows = workspaceConversationRows(agentActivityRows('fixture', 'Fixture', fixture, true));
  assert.deepEqual(rows.map(row => [row.agent.paneKey, row.agent.agentType, row.depth]), [
    ['orphan', 'claude', 0], ['parent', 'codex', 0], ['child', 'claude', 1],
    ['cycle-a', 'claude', 0], ['cycle-b', 'claude', 1]
  ]);
});

test('composer displays reported context and only current estimated token usage', () => {
  const estimate = {
    window: { tokens: 10000, capturedAt: 1 },
    used: { kind: 'estimate', capturedAt: 2, usage: { inputTokens: 1000, cacheReadInputTokens: 500 } }
  };
  assert.equal(chatContextLabel(estimate), '上下文约 15% · 1.5k/10k');
  assert.equal(chatContextLabel({ used: {
    kind: 'report', capturedAt: 3, usedTokens: 2000, windowTokens: 8000, percentage: 25
  } }), '上下文 25% · 2k/8k');
  const reset = mergeChatContext(estimate, { used: { kind: 'unknown', capturedAt: 4 } });
  assert.equal(chatContextLabel(mergeChatContext(reset, estimate)), '上下文暂无数据');
  assert.deepEqual(chatPermissions('codex', undefined, true).map(option => option.value),
    ['ask', 'auto', 'full-access', 'own']);
  assert.equal(chatPermissions('claude').some(option => option.value === 'auto'), false);
});

test('chat timeline merges revisions, deletes by id, and sorts by journal position', () => {
  const timeline = new ChatTimeline();
  timeline.reset(page([message('b', 7), message('c', 4, 1, 1), message('a', 4, 1, 0)]));
  timeline.apply({
    cursor: cursor(10), items: [message('a', 4, 2), message('d', 10)], removedItemIds: ['b']
  }, 3);
  timeline.apply({
    cursor: cursor(10), items: [message('a', 4, 1)], removedItemIds: []
  }, 3);
  timeline.apply({ cursor: cursor(8), items: [message('ignored', 8)], removedItemIds: ['a'] }, 3);
  timeline.apply({ cursor: cursor(11), items: [], removedItemIds: ['a'] }, 2);
  assert.deepEqual(timeline.ordered().map(item => [item.itemId, item.revision]), [['a', 2], ['c', 1], ['d', 1]]);
  assert.deepEqual(timeline.liveCursor, cursor(10));
  assert.equal(timeline.fence, 3);
});

test('older pages keep live revisions, tombstones and fence until the journal resets', () => {
  const timeline = new ChatTimeline();
  timeline.reset(page([message('live', 4, 5)]));
  assert.deepEqual(timeline.olderCursor, cursor(4));
  timeline.apply({ cursor: cursor(13), items: [], removedItemIds: ['deleted'] }, 7);
  assert.ok(timeline.prepend(page([message('first', 1), message('deleted', 2), message('live', 4, 2)],
    { hasOlder: false, oldest: 1, fence: 1 })));
  assert.deepEqual(timeline.ordered().map(item => [item.itemId, item.revision]), [['first', 1], ['live', 5]]);
  assert.equal(timeline.olderCursor, undefined);
  assert.equal(timeline.fence, 7);
  assert.equal(timeline.prepend(page([], { epoch: 'previous' })), false);
  timeline.reset(page([message('replacement', 1)], { epoch: 'new', fence: 2 }));
  assert.deepEqual(timeline.ordered().map(item => item.itemId), ['replacement']);
  assert.equal(timeline.fence, 2);
});

test('terminal strips split CSI and OSC sequences while merging output fragments and CRLF', () => {
  const terminal = new TerminalBuffer();
  terminal.replace(['old', 'prompt> ']);
  terminal.append('\x1b[3');
  terminal.append('1m新');
  terminal.append('内容\x1b[0m\r');
  terminal.append('\n\x1b]0;title\x1b');
  terminal.append('\\finish');
  assert.deepEqual(terminal.lines(), ['old', 'prompt> 新内容', 'finish']);
});

test('terminal caps retained rows and width, and updates carriage-return output in place', () => {
  const terminal = new TerminalBuffer(3);
  terminal.replace(['discard', 'one', 'two', 'three']);
  terminal.append('\rfinal\n' + 'x'.repeat(8000) + '\nend');
  assert.deepEqual(terminal.lines(), ['final', 'x'.repeat(4096), 'end']);
  terminal.append('\n\nnext');
  assert.deepEqual(terminal.lines(), ['end', '', 'next']);
  terminal.replace(['new']);
  assert.deepEqual(terminal.lines(), ['new']);
});

test('connection and send messages use Chinese and hide raw desktop errors', () => {
  assert.equal(connectionLabel(ConnectionState.Connected), '已连接');
  assert.equal(connectionLabel(ConnectionState.Reconnecting), '重连中');
  for (const [error, code] of [
    [new HandshakeError('auth', 'fixture data'), 'A01'],
    [new HandshakeError('auth_unconfirmed', 'fixture data'), 'A02'],
    [new HandshakeError('protocol', 'fixture data'), 'H05'],
    [new HandshakeError('crypto', 'fixture data'), 'H04'],
    [new HandshakeError('storage', 'fixture data'), 'S02'],
    [new RpcError('connect', 'fixture data'), 'N01'],
    [new RpcError('connect_timeout', 'fixture data'), 'N02'],
    [new RpcError('handshake_timeout', 'fixture data'), 'N03']
  ]) {
    const message = friendlyError(error, '通用失败');
    assert.ok(message.endsWith(`\n诊断码 ${code}`));
    assert.ok(!message.includes('fixture data'));
  }
  assert.match(friendlyError(new RpcError('timeout', 'fixture data'), '通用失败'), /响应超时/);
  assert.match(friendlyError(new Error('Saved pairing credential is unavailable'), '通用失败'), /重新添加/);
  assert.equal(friendlyError(new Error('fixture data'), '通用失败'), '通用失败');
  assert.match(sendError(new RpcError('disconnected', 'fixture data'), '发送失败'), /检查会话中的发送结果/);
  assert.match(chatRefusalMessage('agent_session_checkpoint_stale'), /草稿已保留.*\n诊断码 C02/);
  assert.match(chatRefusalMessage('agent_session_operation_unknown'), /查看是否已发送/);
  assert.equal(pathSummary('projects\\orca\\example'), '…/orca/example');
});

test('dual terminal selection excludes the primary, duplicate, and pending handles', () => {
  const tabs = [
    { id: 'primary', type: 'terminal', terminal: 'first' },
    { id: 'secondary', type: 'terminal', terminal: 'second' },
    { id: 'duplicate', type: 'agent-session', terminal: 'second' },
    { id: 'pending', type: 'terminal', terminal: 'waiting', status: 'pending-handle' },
    { id: 'chat', type: 'agent-session', sessionId: 'conversation' },
  ];
  assert.deepEqual(otherTerminalTabs(tabs, 'first').map(tab => tab.id), ['secondary']);
  assert.deepEqual(otherTerminalTabs(tabs, 'second').map(tab => tab.id), ['primary']);
});

import assert from 'node:assert/strict';
import { agentActivityRows } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { workspaceConversationRows, workspaceVisible } from '../entry/src/main/ets/ui/models/WorkspaceConversationRows.ets';
import { otherTerminalTabs } from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import test from 'node:test';
import { AutomationRpc, nextAutomationSchedule } from '../entry/src/main/ets/rpc/AutomationRpc.ets';
import { BotGroupsRpc } from '../entry/src/main/ets/rpc/BotGroupsRpc.ets';
import { BotGroupPrompts } from '../entry/src/main/ets/ui/models/BotGroupPrompts.ets';
import { groupContacts, groupRemoteReplyText } from '../entry/src/main/ets/ui/models/BotGroupRoom.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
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

test('repository avatar ids remain bound to their execution host and resolve in one catalog read', async () => {
  const calls = [];
  const rpc = new RuntimeRpc({
    activeTransport: 'lan',
    async call(method, details) {
      calls.push([method, details.ids]);
      return { icons: [{ id: 'asset-local', dataUrl: 'data:image/png;base64,local' },
        { id: 'asset-ssh', dataUrl: 'data:image/png;base64,remote' },
        { id: 'other', dataUrl: 'data:image/png;base64,ignored' }] };
    }
  }, {});
  const catalog = {
    repos: [{ id: 'same', displayName: 'Local', path: '', badgeColor: '#123456', hiddenAt: 42 },
      { id: 'same', displayName: 'Remote', path: '', executionHostId: 'ssh:target' }],
    repoIconIds: { 'local|same': 'asset-local', 'ssh:target|same': 'asset-ssh' }
  };
  const resolved = await rpc.readRepoImages(catalog, () => true);
  assert.deepEqual(resolved.map(row => row.repoIcon.src),
    ['data:image/png;base64,local', 'data:image/png;base64,remote']);
  assert.equal(resolved[0].badgeColor, '#123456');
  assert.equal(resolved[0].hiddenAt, 42);
  await rpc.readRepoImages(catalog, () => true);
  assert.deepEqual(calls, [['sidebarInputs.repoIcons', ['asset-local', 'asset-ssh']]]);
});

test('automation schedule selects the next local occurrence and rejects invalid input', () => {
  const friday = new Date(2026, 11, 4, 15, 0);
  const daily = nextAutomationSchedule('09:30', -1, 'Asia/Shanghai', friday);
  assert.equal(daily.dtstart, new Date(2026, 11, 5, 9, 30).getTime());
  assert.equal(daily.rrule, 'FREQ=DAILY;BYHOUR=9;BYMINUTE=30');
  const weekly = nextAutomationSchedule('15:00', 5, 'Asia/Shanghai', friday);
  assert.equal(weekly.dtstart, new Date(2026, 11, 11, 15, 0).getTime());
  assert.equal(weekly.rrule, 'FREQ=WEEKLY;BYDAY=FR;BYHOUR=15;BYMINUTE=0');
  assert.equal(nextAutomationSchedule('24:00', 5, 'Asia/Shanghai', friday), undefined);
});

test('automation lists a unique local owner and carries that owner through mutations', async () => {
  const calls = [];
  const self = { selector: { kind: 'self' } };
  const rpc = new AutomationRpc({ async call(method, params) {
    calls.push([method, params]);
    if (method === 'automation.list') {
      return { automations: [{ id: 'one' }, { id: 'duplicate' }, { id: 'remote' }], items: [
        { automationId: 'one', ...self }, { automationId: 'duplicate', ...self },
        { automationId: 'duplicate', ...self }, { automationId: 'remote', selector: { kind: 'ssh' } }
      ] };
    }
    return { automation: { id: 'one', enabled: false } };
  } });
  assert.deepEqual(await rpc.list(), [{ id: 'one' }]);
  await rpc.update('one', { enabled: false });
  assert.deepEqual(calls, [
    ['automation.list', self], ['automation.update', { id: 'one', expectedOwner: self, updates: { enabled: false } }]
  ]);
});

test('automation creates, edits and runs a schedule and opens only that task’s history', async () => {
  const owner = { selector: { kind: 'self' } };
  const time = new Date(2026, 11, 4, 8, 30);
  const daily = nextAutomationSchedule('09:00', -1, 'Asia/Shanghai', time);
  const weekly = nextAutomationSchedule('17:30', 5, 'Asia/Shanghai', time);
  const draft = { name: 'Fixture', prompt: 'Fixture instructions', enabled: false, creationKey: 'fixture-creation',
    agentId: 'codex', workspace: 'id:test-workspace', repo: 'id:test-repo', workspaceMode: 'existing', ...daily };
  const run = { id: 'run', automationId: 'fixture', status: 'success', outputSnapshot: { content: 'Fixture output' } };
  let automation;
  const rpc = new AutomationRpc({ async call(method, params) {
    switch (method) {
      case 'automation.create':
        assert.deepEqual(params, draft);
        automation = { ...params, id: 'fixture' };
        return { automation };
      case 'automation.update':
        assert.deepEqual({ id: params.id, expectedOwner: params.expectedOwner }, { id: 'fixture', expectedOwner: owner });
        automation = { ...automation, ...params.updates };
        return { automation };
      case 'automation.runNow':
        assert.deepEqual(params, { id: 'fixture', expectedOwner: owner });
        return { run };
      case 'automation.runs':
        assert.deepEqual(params.expectedOwner, owner);
        assert.equal(params.automationId, 'fixture');
        if (params.runId) return { run: params.runId === run.id ? run : { ...run, automationId: 'other' } };
        assert.deepEqual({ limit: params.limit, cursor: params.cursor, preview: params.preview },
          { limit: 20, cursor: 'history-cursor', preview: true });
        return { runs: [run, { ...run, automationId: 'other' }], nextCursor: 'next' };
      default: assert.fail(method);
    }
  } });
  assert.equal((await rpc.create(draft)).enabled, false);
  assert.equal((await rpc.update('fixture', { ...weekly, enabled: true })).rrule, 'FREQ=WEEKLY;BYDAY=FR;BYHOUR=17;BYMINUTE=30');
  assert.equal((await rpc.run('fixture')).status, 'success');
  assert.deepEqual(await rpc.runs('fixture', 'history-cursor'), { runs: [run], nextCursor: 'next' });
  assert.equal((await rpc.readRun('fixture', 'run')).outputSnapshot.content, 'Fixture output');
  assert.equal(await rpc.readRun('fixture', 'foreign-run'), undefined);
  assert.equal((await rpc.update('fixture', { enabled: false })).enabled, false);
});

test('a group retry requires the original message receipt', async () => {
  const posted = { groupId: 'fixture', threadId: 'topic', revision: 2, messageId: 'stable-id', text: 'fixture' };
  const calls = [];
  const rpc = new BotGroupsRpc({ async call(method, params) {
    calls.push([method, params]);
    return { message: { id: calls.length === 1 ? 'unexpected' : posted.messageId, groupId: posted.groupId,
      threadId: posted.threadId } };
  } });
  await assert.rejects(rpc.send(posted), error => error.code === 'protocol');
  await rpc.send(posted);
  assert.deepEqual(calls, [['bots.groups.send', posted], ['bots.groups.send', posted]]);
});

test('remote roster states keep namesakes and uncertain delivery distinct', () => {
  const group = { members: [{ botId: 'id', sessionId: 'local' }], remoteMembers: [
    { botId: 'id', environmentId: 'peer', chatSessionId: 'remote', name: 'Local', computer: 'Fixture peer' }
  ] };
  const rows = groupContacts(group, [{ id: 'id', name: 'local' }]);
  assert.notEqual(rows[0].key, rows[1].key);
  assert.ok(rows.every(row => !row.mentionable));
  assert.equal(groupRemoteReplyText({ state: 'unknown' }), '送达待确认');
  assert.equal(groupRemoteReplyText({ state: 'sent', stopped: true }), '群聊已停止等待');
  assert.equal(groupRemoteReplyText({ state: 'unknown', reply: { kind: 'answer', text: 'fixture' } }), 'fixture');
});

test('legacy group prompts use the journal fence and packed answers and ignore the prior room’s stream', async () => {
  const epoch = 'fixture-prompt-journal';
  const member = { botId: 'one', sessionId: 'member-session' };
  const prompt = { itemId: 'question', sequence: 1, revision: 1, body: {
    kind: 'question', question: 'Color?', options: [{ id: 'blue', label: 'Blue' }], resolution: { state: 'pending' }
  } };
  const saved = { ...prompt, revision: 2 };
  const calls = [];
  let listener;
  const rpc = {
    async readChat({ sessionId }) {
      return { ok: true, page: { sessionId, fence: 5, epoch, items: [prompt], liveCursor: { epoch, sequence: 1 } } };
    },
    subscribeChat(sessionId, emit) {
      assert.equal(sessionId, member.sessionId);
      listener = emit;
      return { async unsubscribe() {} };
    },
    async respondToPrompt(...args) {
      calls.push(args);
      return { ok: true, value: { itemId: prompt.itemId, revision: 3, resolution: { state: 'resolved' } } };
    }
  };
  let prompts = [];
  const feed = new BotGroupPrompts(rpc, [], 'fixture-owner/room', rows => { prompts = rows; });
  feed.sync([member]);
  await Promise.resolve();
  const stale = prompts[0];
  const sourceListener = listener;
  const other = new BotGroupPrompts(rpc, [], 'fixture-second-owner/room', () => {});
  other.sync([member]);
  await Promise.resolve();
  await assert.rejects(other.respond(stale, undefined, [{ questionId: 'q1', optionIds: ['blue'] }]),
    { code: 'group_prompt_changed' });
  other.close();
  sourceListener({ type: 'batch', fence: 6, batch: {
    cursor: { epoch, sequence: 2 }, items: [saved], removedItemIds: []
  } });
  await assert.rejects(feed.respond(stale, undefined, [{ questionId: 'q1', optionIds: ['blue'] }]),
    { code: 'group_prompt_changed' });
  await feed.respond(prompts[0], undefined, [{ questionId: 'q1', optionIds: ['blue'] }]);
  assert.deepEqual(calls, [[member.sessionId, 6, 'question', prompt.itemId, 2, 'blue', undefined]]);
  feed.close();
  sourceListener({ type: 'batch', fence: 6, batch: {
    cursor: { epoch, sequence: 3 }, items: [{ ...prompt, revision: 3 }], removedItemIds: []
  } });
  assert.deepEqual(prompts, []);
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

test('workspace hides archived branches by default and respects hidden projects', () => {
  assert.equal(workspaceVisible('', true, true), false);
  assert.equal(workspaceVisible('unread', true, true), false);
  assert.equal(workspaceVisible('archived', true), true);
  assert.equal(workspaceVisible('archived', false), false);
  assert.equal(workspaceVisible('', false, true, 123), false);
  assert.equal(workspaceVisible('archived', true, false, 123), false);
  assert.equal(workspaceVisible('', false, false, 'stale'), true);
  assert.equal(workspaceVisible(''), true);
  assert.equal(workspaceVisible('unread', false, true), true);
  assert.equal(workspaceVisible('', false, false), true);
});

test('workspace excludes explicitly unlisted parents but keeps idle children and old hosts', () => {
  const agents = [
    { paneKey: 'hidden', state: 'done', activity: { listed: false } },
    { paneKey: 'child', state: 'ready', parentPaneKey: 'hidden' }
  ];
  const rows = agentActivityRows('host', 'Host', { worktrees: [{ worktreeId: 'w', agents }] }, true);
  assert.deepEqual(workspaceConversationRows(rows).map(r => [r.agent.paneKey, r.depth]), [['child', 0]]);
});

test('group writes enforce local roster and UTF-16 limits before the RPC and never send remoteBots', async () => {
  const calls = [];
  const group = { id: 'g', revision: 7, members: [{ botId: 'a', sessionId: 's' }],
    remoteMembers: [{ botId: 'r', environmentId: 'peer' }] };
  const rpc = new BotGroupsRpc({ async call(method, params) {
    calls.push([method, params]);
    return { group };
  } });
  const ids = Array.from({ length: 33 }, (_, i) => 'b' + i);
  const valid = '汉'.repeat(62) + '🙂';
  for (const [name, selected, existing] of [['x', ['a']], ['x', [], group], ['x', ids], ['x', ids, group],
    ['x', ['a', 'a']], ['x', ['a', ' ']], [' ', ids.slice(1)], [valid + '字', ['a', 'b']],
    ['a\u0000b', ['a', 'b']], ['a\u007fb', ['a', 'b']], ['ok\n', ['a'], group]]) {
    await assert.rejects(rpc.save(name, selected, existing), { code: 'invalid_argument' });
  }
  assert.equal(calls.length, 0);
  await rpc.save(' ' + valid + ' ', ids.slice(1));
  await rpc.save('Edit', ['a'], group);
  assert.deepEqual(calls.map(([method]) => method), ['bots.groups.create', 'bots.groups.update']);
  assert.equal(calls[0][1].name, valid);
  assert.deepEqual(calls[1][1], { name: 'Edit', botIds: ['a'], groupId: 'g', revision: 7 });
  assert.ok(calls.every(([, write]) => !Object.hasOwn(write, 'remoteBots')));
});

test('group history refuses out-of-bound earlier pages and partial stop failures', async () => {
  const group = { id: 'g', members: [] };
  const row = { id: 'x', groupId: 'g', sequence: 9 };
  let messages = [row];
  const rpc = new BotGroupsRpc({ async call(method) {
    if (method === 'bots.groups.stop') return { results: [{ ok: true }, { ok: false }] };
    return { group, messages, hasEarlier: false };
  } });
  await assert.rejects(rpc.read('g', undefined, 9), { code: 'protocol' });
  assert.equal((await rpc.read('g', undefined, 10)).messages.length, 1);
  messages = [row, { ...row, sequence: 2 }];
  await assert.rejects(rpc.read('g'), { code: 'protocol' });
  await assert.rejects(rpc.stop('g', 't'), { code: 'rejected' });
});

test('group and projected topic each require a one-to-one bot/session mapping', async () => {
  const a = { botId: 'a', sessionId: 's1' }, b = { botId: 'b', sessionId: 's2' };
  const valid = [a, b];
  const read = (members, threads, topic = 't') => new BotGroupsRpc({ async call() {
    return { group: { id: 'g', members, threads }, messages: [] };
  } }).read('g', topic);
  for (const invalid of [[b, b], [a, { ...b, sessionId: 's1' }], [a, { ...b, botId: 'a' }],
    [{ botId: 'a', sessionId: 's2' }, { botId: 'b', sessionId: 's1' }], [a, { ...b, sessionId: '' }]]) {
    await assert.rejects(read(valid, [{ id: 't', members: invalid }]), { code: 'protocol' });
    await assert.rejects(read(invalid, [{ id: 't', members: valid }]), { code: 'protocol' });
  }
  await assert.rejects(read([a, a], [], ''), { code: 'protocol' });
  await assert.rejects(read(valid, [{ id: 't' }]), { code: 'protocol' });
  await assert.rejects(read(valid, [{ id: 't', members: valid }, { id: 't', members: valid }]), { code: 'protocol' });
  assert.deepEqual((await read(valid, [{ id: 't', members: [b, a] }])).group.members, valid);
});

test('a same-id group receipt still checks text, ordered images and owner, including legacy partial replies', async () => {
  const post = { groupId: 'g', messageId: 'm1', text: 'hello', images: ['p1', 'p2'] };
  const echo = { id: 'm1', groupId: 'g', text: 'hello', author: { kind: 'owner' }, images: [{ path: 'p1' }, { path: 'p2' }] };
  const send = patch => new BotGroupsRpc({ async call() { return { message: { ...echo, ...patch } }; } }).send(post);
  for (const patch of [{ text: 'wrong' }, { author: { kind: 'bot' } }, { images: [] },
    { images: [{ path: 'p2' }, { path: 'p1' }] }]) {
    await assert.rejects(send(patch), { code: 'protocol' });
  }
  assert.equal(await send({ text: undefined }), false);
  assert.equal(await send({}), true);
});

test('a replacement Bot cannot inherit the prior approval key or accept its old card', async () => {
  const item = { itemId: 'approval', sequence: 1, revision: 1, body: {
    kind: 'approval', options: [{ id: 'ok', label: 'OK' }], resolution: { state: 'pending' }
  } };
  const calls = [];
  const rpc = {
    async readChat({ sessionId }) {
      return { ok: true, page: { sessionId, fence: 5, epoch: 'e', items: [item], liveCursor: { epoch: 'e', sequence: 1 } } };
    },
    subscribeChat() { return { async unsubscribe() {} }; },
    async respondToPrompt(...args) {
      calls.push(args);
      return { ok: true, value: { itemId: item.itemId, revision: 2, resolution: { state: 'resolved' } } };
    }
  };
  let prompts = [];
  const feed = new BotGroupPrompts(rpc, [], 'host/group', rows => { prompts = rows; });
  const a = { botId: 'a', sessionId: 's' }, b = { botId: 'b', sessionId: 's' };
  feed.sync([a]);
  await Promise.resolve();
  const old = prompts[0];
  assert.equal(old.botId, 'a');
  feed.sync([b]);
  assert.deepEqual(prompts, []);
  await Promise.resolve();
  const current = prompts[0];
  assert.equal(current.botId, 'b');
  assert.notEqual(current.key, old.key);
  await assert.rejects(feed.respond(old, 'ok'), { code: 'group_prompt_changed' });
  await assert.rejects(feed.respond({ ...current, botId: 'a' }, 'ok'), { code: 'group_prompt_changed' });
  assert.deepEqual(calls, []);
  await feed.respond(current, 'ok');
  assert.equal(calls.length, 1);
  feed.sync([a]);
  await Promise.resolve();
  assert.equal(prompts.length, 1);
  assert.notEqual(prompts[0].key, old.key);
  await assert.rejects(feed.respond(old, 'ok'), { code: 'group_prompt_changed' });
  feed.sync([a, b]);
  await Promise.resolve();
  assert.deepEqual(prompts, []);
  item.body.owner = { botId: 'a' };
  feed.sync([b]);
  await Promise.resolve();
  assert.deepEqual(prompts, []);
  assert.equal(calls.length, 1);
  feed.close();
});

test('late approval success and failure cannot settle, refence or restart a replacement epoch', async () => {
  for (const fail of [false, true]) {
    const pending = Promise.withResolvers();
    let listener, prompts = [], reads = 0, closed = 0;
    const sent = [];
    const journal = (epoch, fence) => ({ sessionId: 's', epoch, fence, liveCursor: { epoch, sequence: 1 },
      items: [{ itemId: 'same', sequence: 1, revision: 1, body: {
        kind: 'approval', options: [{ id: 'ok', label: 'OK' }], resolution: { state: 'pending' }
      } }] });
    const resolved = fence => ({ ok: true, fence, value: {
      itemId: 'same', revision: 2, resolution: { state: 'resolved' }
    } });
    const rpc = {
      async readChat() { reads++; return { ok: true, page: journal('old', 1) }; },
      subscribeChat(_id, fn) { listener = fn; return { async unsubscribe() { closed++; } }; },
      async respondToPrompt(_id, fence) {
        sent.push(fence);
        return sent.length === 1 ? pending.promise : resolved(4);
      }
    };
    const feed = new BotGroupPrompts(rpc, [], 'host/group', rows => { prompts = rows; });
    feed.sync([{ sessionId: 's', botId: 'a' }]);
    await Promise.resolve();
    const old = prompts[0];
    const submitting = feed.respond(old, 'ok');
    listener({ type: 'batch', sessionId: 's', page: journal('new', 3), fence: 3 });
    const current = prompts[0];
    assert.notEqual(current.key, old.key);
    if (fail) pending.reject(new Error('late failure'));
    else pending.resolve(resolved(99));
    await submitting;
    assert.equal(reads, 1);
    assert.equal(closed, 0);
    assert.deepEqual(prompts, [current]);
    await feed.respond(current, 'ok');
    assert.deepEqual(sent, [1, 3]);
    assert.deepEqual(prompts, []);
    feed.close();
  }
});

test('model picker groups provider IDs, deduplicates choices and searches labels', async () => {
  const { modelSections, modelEfforts } = await import('../entry/src/main/ets/rpc/ChatComposerOptions.ets');
  const models = ['gpt-5', 'custom/m1', 'custom/m2', 'plain', 'plain', 'claude-x'].map(id => ({id,label:id}));
  models[2].label = 'Fast';
  const groups = modelSections(models, '', 'Other');
  assert.deepEqual(groups.map(g => [g.title,g.items.length]), [['OpenAI',1],['custom',2],['Other',1],['Claude',1]]);
  assert.deepEqual(modelSections(models, ' FAST ', 'Other')[0].items, [models[2]]);
  assert.deepEqual(modelSections(models, 'absent', 'Other'), []);
  const medium = {value:'medium', label:'Medium'}, high = {value:'high',label:'High'};
  assert.deepEqual(modelEfforts({efforts:[medium],chatEfforts:[medium,high]}),[medium,high]);
  assert.deepEqual(modelEfforts(),[]);
});

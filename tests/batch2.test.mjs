import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { agentHistoryRows, historyWorkspacePath } from '../entry/src/main/ets/ui/models/AgentHistoryRows.ets';
import { commandInput, composerToken, usageMeters } from '../entry/src/main/ets/rpc/ChatCommands.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { TerminalStreamDecoder, terminalViewport } from '../entry/src/main/ets/rpc/TerminalStream.ets';
import { workspacePath, workspaceReference } from '../entry/src/main/ets/rpc/WorkspaceRpc.ets';
import { BotSearchCatalog } from '../entry/src/main/ets/ui/models/BotSearch.ets';
import { activeSection, Drafts } from '../entry/src/main/ets/ui/models/DetailState.ets';
import {
  hasAuthoritativeTabRead, isPublishedTabSnapshot, normalizeTabName, PHONE_SESSION_RENAME, publishedTab, reconcilePublishedTabs,
  tabActionObserved, tabActionUnavailable, TERMINAL_CLOSE_TARGET
} from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import { workspaceDiff } from '../entry/src/main/ets/ui/models/WorkspaceDiff.ets';

function canonical(value) {
  if (Array.isArray(value)) {
    return value.map(canonical);
  }
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])]));
  }
  return value;
}

function checkFingerprint(method, params) {
  const { envelope, ...fields } = params;
  const json = JSON.stringify(canonical({ method, sessionId: envelope.sessionId, fields }));
  assert.equal(envelope.payloadFingerprint, createHash('sha256').update(json).digest('hex'));
}

test('queued chat, queue edits and slash commands use the host fingerprint and request identity', async () => {
  const calls = [];
  const rpc = new RuntimeRpc({
    async call(method, params) {
      calls.push([method, params]);
      if (method === 'agentSession.sendRecorded') {
        return { recorded: true };
      }
      checkFingerprint(method, params);
      return { ok: true };
    }
  }, { bytes: size => new Uint8Array(size).fill(calls.length) });
  const drafts = new Drafts();
  const draft = drafts.chat('host-a', 'session-a');
  const message = rpc.prepareChatMessage('session-a', 8, 'test', [], [], true);
  draft.pendingSend = message;
  assert.equal(drafts.chat('host-b', 'session-a').pendingSend, undefined);
  assert.equal(drafts.chat('host-a', 'session-b').pendingSend, undefined);
  assert.equal(drafts.chat('host-a', 'session-a').pendingSend, message);
  await rpc.sendChat(message);
  assert.equal((await rpc.chatSendRecorded('session-a', message.envelope.clientOperationId)).recorded, true);
  await rpc.sendChat(draft.pendingSend);
  assert.deepEqual(calls[0], calls[2]);
  assert.equal(calls[0][1].delivery, 'queue-if-active');
  const card = { messageId: 'queued-a', position: 1, body: message.body, state: 'waiting' };
  const edit = rpc.prepareQueueEdit('session-a', card);
  const bodyFingerprint = rpc.prepareChatMessage('session-a', 8, 'test').envelope.payloadFingerprint;
  assert.equal(edit.expectedBodyFingerprint, bodyFingerprint);
  await rpc.writeQueue('session-a', 8, 'agentSession.queuedMessageUpdate', card.messageId, undefined, edit, 'edited');
  await rpc.writeQueue('session-a', 8, 'agentSession.queuedMessageMove', card.messageId, null);
  await rpc.writeQueue('session-a', 8, 'agentSession.queuedMessagesResume');
  assert.equal(calls[4][1].beforeMessageId, null);
  await rpc.conversationCommand(rpc.prepareConversationCommand('session-a', 8, 'compact', 'save facts', true));
  assert.equal(calls[6][1].delivery, 'queue-if-active');
  await rpc.conversationCommand(rpc.prepareConversationCommand('session-a', 8, 'clear', undefined, true));
  assert.equal(calls[7][1].delivery, undefined);
});

test('binary terminal snapshots preserve VT output and ignore another stream', () => {
  const stream = new TerminalStreamDecoder(4);
  const secondary = new TerminalStreamDecoder(7);
  const frame = (opcode, bytes = '', id = 4) => {
    const payload = Buffer.from(bytes, 'utf8');
    const frame = Buffer.alloc(16 + payload.length);
    frame.writeUInt8(0x74, 0);
    frame.writeUInt8(1, 1);
    frame.writeUInt8(opcode, 2);
    frame.writeUInt32LE(id, 4);
    payload.copy(frame, 16);
    return frame;
  };
  assert.equal(stream.accept(frame(1, 'other terminal', 7)), undefined);
  assert.equal(stream.accept(frame(2, '{"cols":81,"rows":24}')), undefined);
  assert.equal(secondary.accept(frame(3, 'primary snapshot')), undefined);
  assert.equal(secondary.accept(frame(1, 'secondary output', 7)).chunk, 'secondary output');
  assert.equal(stream.accept(frame(3, '\x1b[31m颜色')), undefined);
  assert.equal(stream.accept(frame(3, '\x1b[0m\x1b[2;3H')), undefined);
  assert.deepEqual(stream.accept(frame(4)), { type: 'scrollback', streamId: 4, cols: 81, rows: 24,
    serialized: '\x1b[31m颜色\x1b[0m\x1b[2;3H', truncated: undefined });
  assert.equal(stream.accept(frame(1, '\x1b[?1049h')).chunk, '\x1b[?1049h');
  assert.throws(() => stream.accept(frame(3, 'without first frame')));
  assert.deepEqual(terminalViewport(8, 600), { cols: 20, rows: 500 });
});

test('workspace file reads reject outside paths and PR checks carry the PR fork and exact head', async () => {
  const calls = [];
  const fork = { owner: 'test-fork', repo: 'test-repo', host: 'github.example.invalid' };
  const pr = { number: 14, title: 'Test PR', headSha: 'c'.repeat(40), prRepo: fork };
  const rpc = new RuntimeRpc({
    async call(method, params) {
      calls.push([method, params]);
      switch (method) {
        case 'github.prForBranch': return { kind: 'found', pr };
        case 'github.prChecks': return [{ name: 'Smoke test', status: 'completed', conclusion: 'success', observedHeadSha: pr.headSha }];
        case 'files.readPreview': throw new RpcError('method_not_found', 'Older host');
        case 'files.read': return { content: 'test file' };
        default: throw new Error('unexpected request');
      }
    }
  }, { bytes: size => new Uint8Array(size) }).workspace;
  for (const path of ['/test', 'C:/test', '../test', 'inside/../test', '\\\\server\\share', 'inside//file']) {
    assert.equal(workspacePath(path), '');
    await assert.rejects(rpc.readFile('id:testing', path));
  }
  assert.equal(calls.length, 0);
  assert.equal(workspacePath('fixtures\\test report.md'), 'fixtures/test report.md');
  assert.equal(workspaceReference('test report.md'), '@"test report.md"');
  assert.equal((await rpc.readFile('id:testing', 'test report.md')).content, 'test file');
  const result = await rpc.pullRequest('id:testing-repo', 'test-branch', 'a'.repeat(40));
  assert.equal(result.number, 14);
  const checks = await rpc.pullRequestChecks('id:testing-repo', result, true);
  assert.equal(checks[0].conclusion, 'success');
  const [method, params] = calls.at(-1);
  assert.equal(method, 'github.prChecks');
  assert.equal(params.repo, 'id:testing-repo');
  assert.equal(params.headSha, pr.headSha);
  assert.deepEqual(params.prRepo, fork);
  await assert.rejects(rpc.pullRequestChecks('id:testing-repo', { ...pr, headSha: undefined }, true));
});

test('file comparisons, slash tokens and usage windows reflect host data without inventing numbers', () => {
  assert.match(workspaceDiff('before\nsame', 'after\nsame'), /-before\n\+after\n same/);
  assert.equal(workspaceDiff('one\n', 'one\n'), '');
  assert.equal(workspaceDiff('a\n'.repeat(1000), 'b\n'.repeat(1000)), undefined);
  assert.deepEqual(composerToken('Read @README'), { kind: 'file', query: 'README', start: 5 });
  assert.deepEqual(composerToken('/COM'), { kind: 'slash', query: 'com', start: 0 });
  assert.equal(composerToken('ops@example.invalid'), undefined);
  assert.deepEqual(commandInput('/compact preserve the result'), { name: 'compact', argument: 'preserve the result' });
  assert.deepEqual(usageMeters({ provider: 'codex', status: 'ok', session: { usedPercent: 21,
    windowMinutes: 300, resetsAt: null, resetDescription: '14:05' },
  weekly: { usedPercent: -1, windowMinutes: 10080, resetsAt: null, resetDescription: null } }),
  [{ label: '会话额度 · 5 小时', percent: 21, reset: '14:05' }]);
});

test('Usage is a primary section and Settings preserves it as the originating section', () => {
  assert.equal(activeSection('usage', ''), 'usage');
  assert.equal(activeSection('usage', 'settings'), 'settings');
});

test('Bot search finds names and conversation titles across the selected computer', () => {
  const bots = [{ id: 'alpha', name: 'Release Bot' }, { id: 'beta', name: 'Checks' }];
  const search = new BotSearchCatalog();
  const archived = { id: 'old', title: 'Release checklist', home: false, closed: true };
  const home = { id: 'home', title: null, home: true };
  search.setChats('beta', [archived, home]);

  assert.deepEqual(search.matches(bots, ' ReLeAse '), [{ bot: bots[0] }, { bot: bots[1] },
    { bot: bots[1], chat: archived }]);
  assert.deepEqual(search.matches(bots, 'checks'), [{ bot: bots[1] }, { bot: bots[1], chat: archived },
    { bot: bots[1], chat: home }]);
  assert.deepEqual(search.matches(bots, '主对话'), [{ bot: bots[1] }, { bot: bots[1], chat: home }]);
  assert.deepEqual(search.matches(bots, 'missing'), []);
  assert.deepEqual(search.matches(bots, ' '), []);
});

test('Bot search keeps available matches when one read fails and retries only unread Bots', async () => {
  const bots = [{ id: 'alpha', name: 'First Bot' }, { id: 'beta', name: 'Second Bot' }];
  const search = new BotSearchCatalog();
  const chat = { id: 'result', title: 'Review', home: false };
  const tried = [];
  const incomplete = [];

  await search.readMissing(bots, async bot => {
    tried.push(bot.id);
    if (bot.id === 'alpha') {
      throw new Error('Read failed');
    }
    return [chat];
  }, () => {}, value => incomplete.push(value));
  assert.deepEqual(search.matches(bots, 'review'), [{ bot: bots[1] }, { bot: bots[1], chat }]);

  await search.readMissing(bots, async bot => {
    tried.push(bot.id);
    return [];
  }, () => {}, value => incomplete.push(value));
  assert.deepEqual(tried, ['alpha', 'beta', 'alpha']);
  assert.deepEqual(incomplete, [true, false]);
});

test('resetting Bot search drops in-flight replies even when the next computer has identical Bot IDs', async () => {
  const oldBots = [{ id: 'alpha', name: 'Old Bot' }, { id: 'beta', name: 'Other Old Bot' }];
  const newBots = [{ id: 'alpha', name: 'New Bot' }];
  const search = new BotSearchCatalog();
  const oldReply = Promise.withResolvers();
  const tried = [];
  const oldUpdates = [];
  const oldSearch = search.readMissing(oldBots, bot => {
    tried.push(bot.id);
    return oldReply.promise;
  }, () => oldUpdates.push('chats'), () => oldUpdates.push('done'));

  search.reset();
  const newChat = { id: 'new', title: 'New computer thread', home: false };
  await search.readMissing(newBots, async () => [newChat], () => {}, () => {});
  oldReply.resolve([{ id: 'old', title: 'Old computer thread', home: false }]);
  await oldSearch;

  assert.deepEqual(tried, ['alpha']);
  assert.deepEqual(oldUpdates, []);
  assert.deepEqual(search.matches(newBots, 'old'), []);
  assert.deepEqual(search.matches(newBots, 'thread'), [{ bot: newBots[0] }, { bot: newBots[0], chat: newChat }]);
});

test('session management RPCs use the official selectors and require positive write receipts', async () => {
  const calls = [];
  let closeReply = { closed: true };
  let nameReply = { name: '新名称', applied: true };
  let workspaceId = 'tree-a';
  const rpc = new RuntimeRpc({
    async call(method, params, timeout) {
      calls.push([method, JSON.parse(JSON.stringify(params)), timeout]);
      switch (method) {
        case 'agentSession.rename': return nameReply;
        case 'terminal.rename': return { rename: { handle: params.terminal, tabId: 'parent', title: params.title } };
        case 'session.tabs.close': return closeReply;
        case 'aiVault.listSessions': return { sessions: [], issues: [] };
        case 'agentSession.reveal': return { ok: true, sessionId: params.sessionId, workspaceId };
        default: throw new Error('unexpected request');
      }
    }
  }, {});
  await rpc.renameAgentSession('chat-a', '新名称');
  await rpc.renameTerminal('handle-a', null);
  await rpc.closeSessionTab('id:tree-a', 'pane-a', 'handle-a');
  await rpc.closeSessionTab('id:tree-a', 'tab-a');
  await rpc.listAgentHistory('C:\\repo', true);
  await rpc.revealAgentSession({ sessionId: 'chat-a', workspaceId: 'tree-a' });
  assert.deepEqual(calls.map(call => call.slice(0, 2)), [
    ['agentSession.rename', { sessionId: 'chat-a', name: '新名称' }],
    ['terminal.rename', { terminal: 'handle-a', title: null }],
    ['session.tabs.close', { worktree: 'id:tree-a', tabId: 'pane-a', reason: 'user', terminal: 'handle-a' }],
    ['session.tabs.close', { worktree: 'id:tree-a', tabId: 'tab-a', reason: 'user' }],
    ['aiVault.listSessions', { limit: 500, scopePaths: ['C:\\repo'], scopeOnly: true, force: true }],
    ['agentSession.reveal', { sessionId: 'chat-a', navigation: 'caller' }]
  ]);
  assert.equal(calls[4][2], 150000);
  nameReply = { name: '旧名称', applied: false };
  await assert.rejects(rpc.renameAgentSession('chat-a', '新名称'), { code: 'protocol' });
  closeReply = { closed: true, refused: true, refusalReason: 'stale-terminal' };
  await assert.rejects(rpc.closeSessionTab('id:tree-a', 'pane-a', 'handle-a'),
    { code: 'tab_close_refused', message: 'stale-terminal' });
  closeReply = {};
  await assert.rejects(rpc.closeSessionTab('id:tree-a', 'tab-a'), { code: 'protocol' });
  workspaceId = 'tree-b';
  await assert.rejects(rpc.revealAgentSession({ sessionId: 'chat-a', workspaceId: 'tree-a' }), { code: 'protocol' });
});

test('tab actions use published identity, refuse unsafe targets and verify the host readback', () => {
  const chat = { id: 'tab-a', type: 'agent-session', sessionId: 'chat-a', title: '旧名称' };
  const siblingChat = { ...chat, id: 'tab-b', sessionId: 'chat-b', title: '新名称' };
  const terminal = { id: 'pane-a', type: 'terminal', parentTabId: 'parent', leafId: 'a', terminal: 'handle',
    incarnationId: 'pty-a', title: '终端' };
  const siblingPane = { ...terminal, id: 'pane-b', leafId: 'b', terminal: 'other', incarnationId: 'pty-b' };
  assert.equal(normalizeTabName('  新\r\n名称\u202e\t👩‍💻\uD800 '), '新 名称 👩‍💻');
  assert.equal(normalizeTabName(' \u200b\u200d '), '');
  assert.ok(tabActionUnavailable('rename', chat, [chat], ['agent-session.structured.rename.v1']));
  assert.equal(tabActionUnavailable('rename', chat, [chat], [PHONE_SESSION_RENAME]), '');
  assert.ok(tabActionUnavailable('rename', terminal, [terminal, siblingPane], []));
  assert.ok(tabActionUnavailable('close', terminal, [terminal, siblingPane], []));
  assert.equal(tabActionUnavailable('close', terminal, [terminal, siblingPane], [TERMINAL_CLOSE_TARGET]), '');
  assert.ok(tabActionUnavailable('close', { ...terminal, id: 'parent' }, [terminal], [TERMINAL_CLOSE_TARGET]));
  assert.equal(tabActionUnavailable('close', terminal, [terminal], []), '');
  assert.ok(tabActionUnavailable('close', { id: 'legacy-parent', type: 'terminal', terminal: 'legacy' }, [], []));
  assert.ok(tabActionUnavailable('close', { ...chat, isPinned: true }, [], []));
  assert.ok(tabActionUnavailable('close', { ...chat, type: 'markdown', isDirty: true }, [], []));
  assert.equal(publishedTab([{ ...terminal, incarnationId: 'pty-replaced' }], terminal), undefined);
  assert.equal(isPublishedTabSnapshot({ publicationEpoch: 'none:client-navigation', tabs: [] }), false);
  assert.equal(isPublishedTabSnapshot({ publicationEpoch: 'host-epoch', tabs: [] }), true);
  const partial = { publicationEpoch: 'host-epoch', agentSessionsUnverifiable: true, tabs: [siblingPane] };
  assert.equal(hasAuthoritativeTabRead(partial, 'agent-session'), false);
  assert.equal(hasAuthoritativeTabRead(partial, 'terminal'), true);
  assert.deepEqual(reconcilePublishedTabs(partial, [chat, terminal, siblingPane]), [siblingPane, chat]);
  assert.equal(tabActionObserved([chat, siblingChat], chat, 'rename', '新名称'), false);
  assert.equal(tabActionObserved([{ ...chat, title: '新名称' }, siblingChat], chat, 'rename', '新名称'), true);
  assert.equal(tabActionObserved([{ ...terminal, customTitle: '新名称' }], terminal, 'rename', '新名称'), true);
  assert.equal(tabActionObserved([terminal, siblingPane], terminal, 'close', null), false);
  assert.equal(tabActionObserved([siblingPane], terminal, 'close', null), true);
});

test('Agent history shows saved workspace transcripts and only opens a host-proven native chat', () => {
  const base = { id: 'older', agent: 'codex', title: 'Saved conversation', cwd: 'c:/REPO/tree/subfolder',
    messageCount: 2, updatedAt: '2026-09-18T11:00:00Z', previewMessages: [
      { role: 'user', text: 'older prompt' }, { role: 'assistant', text: 'last reply' },
      { role: 'tool', text: 'internal tool output' }
    ] };
  const native = { ...base, id: 'newer', updatedAt: '2026-09-18T12:00:00Z', previewMessages: [],
    cwd: null, cwdAliases: ['C:\\repo\\tree'], structuredSession: { sessionId: 'native', workspaceId: 'tree-a' } };
  const other = { ...base, id: 'other', cwd: 'C:\\repo\\tree-other' };
  const empty = { ...base, id: 'empty', previewMessages: [], messageCount: 0 };
  const moved = { ...base, id: 'moved', structuredSession: { sessionId: 'moved', workspaceId: 'tree-b' } };
  const rows = agentHistoryRows([base, other, empty, native, moved], 'C:\\Repo\\Tree', 'tree-a');
  assert.deepEqual(rows.map(row => row.id), ['newer', 'older', 'moved']);
  assert.equal(rows[0].chat.sessionId, 'native');
  assert.equal(rows[1].preview, 'last reply');
  assert.match(rows[1].searchText, /older prompt/);
  assert.doesNotMatch(rows[1].searchText, /tool output/);
  assert.equal(rows[2].chat, undefined);
  const wsl = { ...base, cwd: '/home/dev/tree', filePath: '\\\\wsl$\\Ubuntu\\home\\dev\\log.jsonl' };
  assert.equal(agentHistoryRows([wsl], '\\\\wsl.localhost\\Ubuntu\\home\\dev\\tree', 'tree-a').length, 1);
  assert.equal(agentHistoryRows([wsl], '\\\\wsl.localhost\\Debian\\home\\dev\\tree', 'tree-a').length, 0);
  assert.equal(agentHistoryRows([wsl], '/home/Dev/tree', 'tree-a').length, 0);
  assert.equal(historyWorkspacePath({ id: 'folder:repo', path: 'C:\\repo' }), '');
  assert.equal(historyWorkspacePath({ id: 'global-floating-terminal', path: '/tmp' }), '');
});

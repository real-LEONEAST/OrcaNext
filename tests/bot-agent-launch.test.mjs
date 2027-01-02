import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { BOT_CREATE_CAP, BOT_GROUPS_CAP, decodeBotAgentChoices } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { CHAT_ATTACHMENT_MAX_BYTES, RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  botSideChatAgents, launchBotTab, sameBotTabRequest
} from '../entry/src/main/ets/ui/models/BotSideChatAgents.ets';
import { hasAuthoritativeTabRead } from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import { sameBotTabOwner } from '../entry/src/main/ets/ui/models/DrawerTabs.ets';

const bot = { id: 'bot', name: 'Tester', agent: 'codex', folderWorkspaceId: 'w' };
const snapshot = { worktree: 'folder:w', publicationEpoch: 'published', tabs: [
  { id: 'new', sessionId: 'reused', type: 'agent-session', agent: 'opencode2' },
  { id: 'other', sessionId: 'other-session', type: 'agent-session', agent: 'pi' }
] };
const tree = { chats: [
  { chatId: 'stable', liveSessionId: 'reused', title: 'Existing', origin: 'side', closed: false },
  { chatId: 'other-session', origin: 'side', closed: false },
  { chatId: 'home', liveSessionId: 'home-now', origin: 'home', closed: false },
  { chatId: 'terminal', run: {}, origin: 'automation' }
] };

function fixture(overrides = {}) {
  const calls = [];
  const handlers = {
    'bots.list': () => ({ bots: [bot] }),
    'bots.create': () => ({ bot }),
    'bots.chatTree': () => structuredClone(tree),
    'bots.chat.open': () => ({ sessionId: 'home-now' }),
    'bots.chat.reset': () => ({ sessionId: 'home-now' }),
    'bots.session.start': () => ({ sessionId: 'reused' }),
    'session.tabs.list': () => structuredClone(snapshot),
    'bots.agentChoices': () => ({ agents: ['codex', 'pi'], unavailable: { pi: 'off' },
      newChatAgents: [{ agent: 'codex' }, { agent: 'opencode2' }] }),
    ...overrides
  };
  const session = { connectionEpoch: 7, async call(method, params) {
    calls.push([method, params]);
    return handlers[method](params);
  } };
  const client = new RuntimeRpc(session, {});
  const request = { client, hostId: 'h', workspaceId: 'w', botId: 'bot', botAgent: bot.agent,
    connectionGeneration: 7, activeTabId: 'old', requestSeq: 1 };
  return { session, client, request, calls };
}

test('manual Bot create sends only reviewed fields, trims the name and encodes identity as a proposal seed', async () => {
  const { client, calls } = fixture();
  assert.equal(BOT_CREATE_CAP, 'bots.create.v1');
  assert.equal(BOT_GROUPS_CAP, 'bots.groups.v1');
  assert.deepEqual(await client.createBot({ name: ' Tester ', agent: 'codex', purpose: 'ignored' }), { bot });
  await client.createBot({ name: 'Tester', agent: 'pi', avatar: 'mascot:owl', seed: ' Review code ', extra: 'ignored' });
  assert.deepEqual(calls, [
    ['bots.create', { name: 'Tester', agent: 'codex' }],
    ['bots.create', { name: 'Tester', agent: 'pi', avatar: 'mascot:owl', seed: { purpose: 'Review code' } }]
  ]);
  for (const params of [{ name: '' }, { name: 'a\nb' }, { name: '😀'.repeat(33) },
    { agent: 'openai-codex' }, { seed: 'x'.repeat(1001) }]) {
    await assert.rejects(client.createBot({ name: 'Test', agent: 'pi', ...params }), { code: 'invalid_params' });
  }
  assert.equal(calls.length, 2);
  await assert.rejects(fixture({ 'bots.create': () => ({}) }).client.createBot({ name: 'Test', agent: 'pi' }),
    { code: 'protocol' });
});

const rows = (raw, own = 'codex') => botSideChatAgents(own, decodeBotAgentChoices(raw, true))
  .map(({ id, available }) => [id, available]);

test('newChatAgents is authoritative, including empty and shared replies, with disabled rows and unknown self', () => {
  assert.deepEqual(rows({ agents: ['pi'], newChatAgents: [
    { agent: 'opencode2' }, { agent: 'goose', unavailable: 'too-old' }, { agent: 'codex', unavailable: 'check-failed' },
    { agent: 'codex' }, { agent: 'newer' }, { agent: 'aider' }, { agent: 'openai' }
  ] }), [['codex', true], ['opencode2', true], ['goose', false]]);
  assert.deepEqual(rows({ agents: ['codex'], newChatAgents: [{ agent: 'pi' }] }), [['pi', true]]);
  assert.deepEqual(rows({ agents: ['pi'], newChatAgents: [] }), [['codex', true]]);
  assert.deepEqual(rows({ newChatAgents: [{ agent: 'pi', unavailable: 'not-installed' }] }),
    [['codex', true], ['pi', false]]);
  assert.deepEqual(rows({ newChatAgents: [{ agent: 'kiro' }, { agent: 'future' }] }, 'future'),
    [['future', true], ['kiro', true]]);
  assert.deepEqual(rows({ agents: ['codex'], unavailable: { pi: 'off' }, newChatAgents: [{ agent: 'pi' }] }),
    [['pi', true]], 'creation availability must not mask a modern chat offer');
  assert.deepEqual(rows({ newChatAgents: ['qoder-cn', 'pi'], unavailable: ['pi'] }), [['qoder-cn', true], ['pi', false]]);
});

test('older hosts exclude non-startable programs and distinguish explicitly off from a failed check', async () => {
  const agents = ['codex', 'pi', 'claude', 'future'];
  assert.deepEqual(rows({ agents, unavailable: { codex: 'off', pi: 'not-installed' } }), [['claude', true]]);
  assert.deepEqual(rows({ agents: ['pi', 'future'] }, 'future'), [['future', true], ['pi', true]]);
  assert.deepEqual(rows({ agents, unavailable: { codex: 'check-failed', pi: 'off' } }), [['codex', true], ['claude', true]]);
  assert.deepEqual(rows({ agents: ['codex'], unavailable: { codex: 'off' } }), [['codex', true]]);
  const { client, calls } = fixture({ 'bots.agentChoices': () => { throw new RpcError('timeout', 'late'); } });
  const reply = await client.readBotAgentChoices('bot');
  assert.equal(reply.failed, true);
  assert.deepEqual(reply.agents, []);
  assert.deepEqual(botSideChatAgents('future', reply).map(row => row.id), ['future']);
  const createChoices = await client.readBotAgentChoices();
  assert.equal(createChoices.failed, true);
  assert.ok(createChoices.agents.includes('codex') && !createChoices.agents.includes('aider'));
  assert.deepEqual(calls.map(([name]) => name), ['bots.agentChoices', 'bots.agentChoices']);
});

test('self and omitted agents never override the default, other legal IDs are sent unchanged', async () => {
  const { client, calls } = fixture();
  await client.listBots();
  for (const agent of [undefined, ' ', 'codex', 'opencode2']) {
    const chat = await client.startBotConversation(bot.id, agent);
    assert.equal(chat.agent, agent === 'opencode2' ? agent : 'codex');
    assert.equal(chat.sessionId, 'reused');
    assert.equal(chat.liveSessionId, 'reused');
  }
  await assert.rejects(client.startBotConversation('bot', 'openai'), { code: 'invalid_params' });
  assert.deepEqual(calls.slice(1), [undefined, undefined, undefined, 'opencode2'].map(agent =>
    ['bots.session.start', agent ? { botId: 'bot', agent } : { botId: 'bot' }]));
  assert.equal(bot.agent, 'codex');
});

test('selected ID wins on the launch receipt, later reads follow the live session, never another workspace or worker', async () => {
  const { request, client, calls } = fixture();
  const result = await launchBotTab(request, 'side', 'qoder-cn', () => true);
  assert.deepEqual([result.action, result.sessionId, result.agent], ['side', 'reused', 'qoder-cn']);
  assert.deepEqual([result.chat.id, result.chat.liveSessionId, result.chat.agent, result.chat.agentSource],
    ['stable', 'reused', 'qoder-cn', 'selected']);
  assert.deepEqual(calls[0], ['bots.session.start', { botId: 'bot', agent: 'qoder-cn' }]);
  assert.ok(calls.some(([method, params]) => method === 'session.tabs.list' && params.worktree === 'id:folder:w'));
  const chats = await readBotConversations(client, bot, true);
  assert.deepEqual(chats.map(c => [c.agent, c.agentSource]), [['opencode2', 'tab'], ['pi', 'tab'], ['codex', 'bot']]);
  const other = fixture({ 'session.tabs.list': () => ({ ...snapshot, worktree: 'folder:different' }) });
  assert.equal((await readBotConversations(other.client, bot, true))[0].agent, 'codex');
  const delayed = fixture({ 'session.tabs.list': () => ({ ...snapshot, tabs: [] }) });
  await launchBotTab(delayed.request, 'side', 'opencode2', () => true);
  assert.equal((await readBotConversations(delayed.client, bot, true))[0].agent, 'opencode2');
  delayed.session.connectionEpoch++;
  assert.equal((await readBotConversations(delayed.client, bot, true))[0].agent, 'codex');
});

test('timeouts check both read paths without retry or guessed focus, refusal stays distinct', async () => {
  for (const [action, method] of [['side', 'bots.session.start'], ['reset', 'bots.chat.reset']]) {
    const { request, calls } = fixture({ [method]: () => { throw new RpcError('timeout', 'unknown'); } });
    const result = await launchBotTab(request, action, 'codex', () => true);
    assert.equal(result.chat, undefined);
    assert.equal(result.directory.chats.length, 3);
    assert.deepEqual(calls.filter(([name]) => name === method), [[method, { botId: 'bot' }]]);
    assert.ok(calls.some(([name]) => name === 'session.tabs.list'));
    assert.ok(calls.some(([name]) => name === 'bots.chatTree'));
  }
  const denied = fixture({ 'bots.session.start': () => { throw new RpcError('agent_not_offered', 'no'); } });
  await assert.rejects(launchBotTab(denied.request, 'side', 'pi', () => true), { code: 'agent_not_offered' });
  assert.deepEqual(denied.calls, [['bots.session.start', { botId: 'bot', agent: 'pi' }]]);
});

test('client, host, generation, Bot, default, workspace, tab, request and leaving all invalidate a late reply', async () => {
  const { request } = fixture();
  assert.ok(sameBotTabRequest(request, { ...request }));
  for (const key of Object.keys(request)) {
    assert.equal(sameBotTabRequest(request, { ...request, [key]: 'different' }), false, key);
  }
  assert.equal(sameBotTabRequest(request, undefined), false);
  const late = Promise.withResolvers();
  const host = fixture({ 'bots.session.start': () => late.promise });
  let current = true;
  const started = launchBotTab(host.request, 'side', 'codex', () => current);
  current = false;
  late.resolve({ sessionId: 'reused' });
  assert.equal(await started, undefined);
  assert.equal(host.calls.length, 1);
});

// Execute the real ArkUI handlers with only the view and resource APIs stubbed.
function handlers(file, begin, end, deps) {
  const source = readFileSync(new URL('../entry/src/main/ets/ui/' + file + '.ets', import.meta.url), 'utf8');
  const body = source.slice(source.indexOf(begin), source.indexOf(end, source.indexOf(begin)));
  assert.ok(body.length && source.includes(begin) && source.includes(end));
  const js = ts.transpileModule('class Sheet {\n' + body + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(deps), js + '\nreturn new Sheet()')(...Object.values(deps));
}

function sheetFixture(overrides) {
  const host = fixture(overrides);
  const results = [];
  const sheet = handlers('NewTabSheet', '  aboutToAppear()', '  private submitWeb()', {
    botSideChatAgents, launchBotTab, sameBotTabRequest, ConnectionState, localized: id => id, $r: id => id,
    friendlyError: (_, text) => text
  });
  Object.assign(sheet, host.request, { mode: 'bot', connected: true, webCreateSupported: false,
    service: { rpcFor: () => host.client, getHostSnapshot: () => ({
      state: ConnectionState.Connected, connectionEpoch: host.session.connectionEpoch }) },
    isCurrent: () => true, onClose: () => {}, onBotResult: result => results.push(result),
    getUIContext: () => ({ showAlertDialog: options => sheet.dialog = options }), visible: true });
  return { ...host, sheet, results };
}

test('no browser required, cancel reset writes nothing, confirming uses reset only and opening uses open only', async () => {
  const { sheet, results, calls, request } = sheetFixture();
  await sheet.reload();
  assert.deepEqual(sheet.choices.map(row => row.id), ['codex', 'opencode2']);
  sheet.confirmReset();
  assert.equal(sheet.dialog.message, 'app.string.session_new_tab_keep_history');
  sheet.dialog.primaryButton.action();
  assert.deepEqual(calls.map(([name]) => name), ['bots.agentChoices']);
  sheet.confirmReset();
  sheet.dialog.secondaryButton.action();
  sheet.dialog.secondaryButton.action();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(results[0].chat.home, true);
  assert.deepEqual(calls.filter(([name]) => name.includes('chat.')), [['bots.chat.reset', { botId: 'bot' }]]);
  assert.ok(calls.some(([name]) => name === 'bots.list'));
  assert.equal((await launchBotTab(request, 'open', '', () => true)).chat.home, true);
  assert.equal(calls.filter(([name]) => name === 'bots.chat.open').length, 1);
});

test('sheet ignores late reads, stale confirmations, double taps and a delayed write after disconnection', async () => {
  const delayed = Promise.withResolvers();
  const late = Promise.withResolvers();
  const { sheet, calls, results, session } = sheetFixture({
    'bots.agentChoices': () => delayed.promise, 'bots.session.start': () => late.promise
  });
  const first = sheet.reload();
  sheet.activeTabId = 'another';
  sheet.agentChoices = { agents: ['pi'], newChatAgents: ['pi'], unavailable: [] };
  await sheet.reload();
  delayed.resolve({ agents: ['codex'] });
  await first;
  assert.deepEqual(sheet.choices.map(row => row.id), ['pi']);
  sheet.confirmReset();
  await sheet.reload();
  sheet.dialog.secondaryButton.action();
  await sheet.submitBot('side', 'openai');
  const submit = sheet.submitBot('side', 'pi');
  await sheet.submitBot('side', 'pi');
  session.connectionEpoch++;
  late.resolve({ sessionId: 'late' });
  await submit;
  assert.deepEqual(results, []);
  assert.deepEqual(calls.map(([name]) => name), ['bots.agentChoices', 'bots.session.start']);
});

test('the Bot drawer reconciles an uncertain write without switching and accepts receipts only on its own sheet', () => {
  const page = handlers('../pages/Index', '  private cancelTabRead()', '  @Builder', { ConnectionState, sameBotTabOwner });
  const route = { hostId: 'h', bot, shown: true }, actions = [];
  Object.assign(page, { route, visible: true, epoch: 7, state: ConnectionState.Connected, chatsRequest: 2,
    setChatsOpen: open => actions.push(['drawer', open]), publishView: () => actions.push(['update']),
    onSwitchChat: chat => actions.push(['switch', chat.id, page.newTabOpen]) });
  page.openNewTab();
  const directory = { chats: [{ id: 'sibling' }], tabs: { worktree: 'w', tabs: [] } };
  page.botTabResult(route, { action: 'reset', directory });
  assert.equal(page.newTabOpen, true);
  assert.equal(page.botTabs, directory.tabs);
  assert.equal(page.botChats, directory.chats);
  assert.equal(page.chatsRequest, 3);
  const receipt = { action: 'side', chat: { id: 'confirmed' } };
  page.botTabResult({ ...route }, receipt);
  route.shown = false;
  page.botTabResult(route, receipt);
  route.shown = true;
  assert.deepEqual(actions, [['drawer', false], ['update']]);
  page.botTabResult(route, receipt);
  page.botTabResult(route, receipt);
  assert.deepEqual(actions, [['drawer', false], ['update'], ['switch', 'confirmed', false]]);
});

test('workspace preflight rejection writes nothing, uncertainty checks only the original session in this worktree', async () => {
  const sheet = handlers('AgentLaunchSheet', '  private finish(', '  build()', {
    ConnectionState, hasAuthoritativeTabRead, RpcError, localized: id => id, $r: id => id, friendlyError: () => 'unknown'
  });
  const calls = [];
  let support = false;
  let published = false;
  const rpc = {
    readAgentCreateSupport: async () => { calls.push('support'); return { supported: support }; },
    prepareAgentCreate: (worktree, agent) => ({ agent, worktree, envelope: { sessionId: 'expected' } }),
    createAgent: async () => { calls.push('create'); throw new RpcError('timeout', 'unknown'); },
    listTabs: async () => {
      calls.push('list');
      return { worktree: published ? 'id:w' : 'other', publicationEpoch: 'p',
        tabs: [{ type: 'agent-session', sessionId: 'expected' }] };
    }
  };
  Object.assign(sheet, { visible: true, service: { rpcFor: () => rpc, getHostSnapshot: () =>
    ({ state: ConnectionState.Connected, connectionEpoch: 7 }) }, connectionGeneration: 7, requestSeq: 0,
    worktreeId: 'w', hostId: 'h', draft: {}, selected: 'pi', isCurrent: () => true,
    onCreated: (id, agent) => calls.push([id, agent]) });
  await sheet.submit();
  assert.deepEqual(calls, ['support']);
  support = true;
  await sheet.submit();
  await sheet.submit();
  assert.equal(sheet.draft.pending.envelope.sessionId, 'expected');
  published = true;
  await sheet.submit();
  assert.deepEqual(calls, ['support', 'support', 'create', 'list', 'list', ['expected', 'pi']]);
  assert.equal(sheet.draft.pending, undefined);
});

test('failed, invalid or stale file stat closes the file without starting a chat upload', async () => {
  const source = readFileSync(new URL('../entry/src/main/ets/ui/ChatAttachmentPicker.ets', import.meta.url), 'utf8');
  const js = ts.transpileModule(source.slice(source.indexOf('export async function uploadPickedChatAttachment(')), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const calls = [];
  const rpc = new RuntimeRpc({ async call(method) { calls.push(method); } }, {});
  const fileIo = { OpenMode: { READ_ONLY: 0 }, open: async () => ({ fd: 7 }),
    close: async file => calls.push(['close', file.fd]) };
  const upload = Function('exports', 'fileIo', 'CHAT_ATTACHMENT_MAX_BYTES',
    js + '\nreturn exports.uploadPickedChatAttachment')({}, fileIo, CHAT_ATTACHMENT_MAX_BYTES);
  let active = true;
  const send = () => upload(rpc, 'session', { uri: 'file://fixture', name: 'test.txt' }, () => active, () => {});
  fileIo.stat = async () => { throw new Error('stat failed'); };
  await assert.rejects(send(), /stat failed/);
  assert.deepEqual(calls.splice(0), [['close', 7]]);
  for (const size of [undefined, NaN, -1, 1.5, '10']) {
    fileIo.stat = async () => ({ size });
    await assert.rejects(send(), /Invalid chat attachment file size/);
    assert.deepEqual(calls.splice(0), [['close', 7]]);
  }
  fileIo.stat = async () => {
    active = false; // The user switched rooms while the picker was awaiting stat.
    return { size: 10 };
  };
  await assert.rejects(send(), { code: 'disconnected', message: 'Attachment upload canceled' });
  assert.deepEqual(calls, [['close', 7]]);
});

test('custom ACP offers are scoped to the host connection and to the operation', async () => {
  const reply = { agents: ['codex', 'Local_Acp', 'disabled', 'bad id', 'constructor', 'Local_Acp'],
    unavailable: { disabled: 'off' }, defaultAgent: 'Local_Acp',
    newChatAgents: [{ agent: 'Local_Acp' }, { agent: 'disabled', unavailable: 'off' }, { agent: 'bad id' }] };
  const { session, client, calls } = fixture({ 'bots.agentChoices': () => reply });
  const create = agent => client.createBot({ name: 'Test', agent });
  await assert.rejects(create('Local_Acp'), { code: 'invalid_params' });
  const choices = await client.readBotAgentChoices();
  assert.equal(choices.defaultAgent, 'Local_Acp');
  assert.deepEqual(choices.agents, ['codex', 'Local_Acp', 'disabled']);
  assert.deepEqual(rows(reply), [['Local_Acp', true], ['disabled', false]]);
  await create('Local_Acp');
  await client.startBotConversation('bot', 'Local_Acp');
  assert.equal(calls.at(-1)[1].agent, 'Local_Acp');
  await assert.rejects(create('disabled'), { code: 'invalid_params' });
  await assert.rejects(client.startBotConversation('bot', 'disabled'), { code: 'invalid_params' });
  session.connectionEpoch++;
  await assert.rejects(create('Local_Acp'), { code: 'invalid_params' });
  await assert.rejects(client.startBotConversation('bot', 'Local_Acp'), { code: 'invalid_params' });
});

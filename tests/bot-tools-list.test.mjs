import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { BotFactsToolsRpc, classifyBotFactsError } from '../entry/src/main/ets/rpc/BotFactsToolsRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import {
  BotToolsController, HOST_MCP_CAPABILITY, botToolStatusText, botToolsErrorText, buildBotToolsView,
  isComposioTool, safeToolName, showHostMcpGroup, toolOrigin
} from '../entry/src/main/ets/ui/models/BotToolList.ets';

const TOKEN = 'SECRET_TOKEN_123';
const CAPS = [HOST_MCP_CAPABILITY];

function sampleList() {
  return {
    agent: 'claude',
    own: [
      { name: 'web', detail: 'https://Example.com:8443/mcp/path?api_key=' + TOKEN + '&user=a@b', remote: true },
      { name: 'cmd', detail: 'node --token ' + TOKEN + ' /home/alice/script.js', remote: false },
      { name: 'quoted', detail: '"C:\\Users\\Alice\\bin\\tool.exe" --secret ' + TOKEN, remote: false },
      { name: 'badurl', detail: 'https://user:pass@?token=' + TOKEN, remote: true },
      { name: 'composio1', detail: 'https://mcp.composio.dev/abc?token=' + TOKEN, remote: true },
      { name: 'composio2', detail: 'https://api.composio.dev/v1', remote: true },
      { name: 'keep', detail: 'https://notcomposio.example/x', remote: true },
      { name: 'missing-key', detail: 'https://x.example', remote: true, keyMissing: true },
      { name: 'lost', detail: 'https://y.example', remote: true, signIn: { state: 'lost' } },
      { name: 'signed-out', detail: 'https://z.example', remote: true, signIn: { state: 'signed-out' } },
      { name: 'unreachable', detail: 'https://u.example', remote: true, signIn: { state: 'signed-out', problem: 'unreachable' } },
      { name: 'unsupported', detail: 'https://s.example', remote: true, signIn: { state: 'lost', problem: 'unsupported' } },
      { name: 'weird', detail: 'https://w.example', remote: true, signIn: { state: 'weird' } },
      { name: 'signed-in', detail: 'https://i.example', remote: true, signIn: { state: 'signed-in', limited: true } }
    ],
    inherited: [{ name: 'agent-tool' }, { name: 'plugin-tool', plugin: true }],
    hostMcpServers: true,
    hostMcpWorkspaceKey: 'ws-key'
  };
}

function rowByName(view, name) {
  return view.own.find(row => row.name === name);
}

test('tool view groups own, inherited and plugin tools, filters Composio and keeps only safe origins', () => {
  const view = buildBotToolsView(sampleList(), undefined, CAPS);
  assert.equal(view.agent, 'claude');
  assert.equal(view.hiddenComposio, 2);
  assert.deepEqual(view.own.map(row => row.name), [
    'web', 'cmd', 'quoted', 'badurl', 'keep', 'missing-key', 'lost', 'signed-out', 'unreachable', 'unsupported',
    'weird', 'signed-in'
  ]);
  assert.equal(rowByName(view, 'web').origin, 'https://example.com');
  assert.equal(rowByName(view, 'cmd').origin, 'node');
  assert.equal(rowByName(view, 'quoted').origin, 'tool.exe');
  assert.equal(rowByName(view, 'badurl').origin, '');
  assert.equal(rowByName(view, 'keep').origin, 'https://notcomposio.example');
  assert.deepEqual(view.inherited.map(row => [row.name, row.plugin, row.group]), [
    ['agent-tool', false, 'inherited'], ['plugin-tool', true, 'inherited']
  ]);
  assert.equal(view.hostMcpVisible, true);
  assert.equal(view.hostMcpEnabled, true);
  const text = JSON.stringify(view) + botToolStatusText('none');
  for (const secret of [TOKEN, 'api_key', 'mcp/path', '/home/alice', '--token', 'script.js', 'user:pass', 'C:\\Users', 'Alice']) {
    assert.equal(text.includes(secret), false, secret);
  }
  assert.equal(text.includes('已连通'), false);
});

test('statuses cover key missing, sign-in, lost login, unreachable, unsupported, unknown and never claim connected', () => {
  const view = buildBotToolsView(sampleList(), undefined, CAPS);
  assert.equal(rowByName(view, 'missing-key').status, 'key-missing');
  assert.equal(rowByName(view, 'lost').status, 'sign-in-lost');
  assert.equal(rowByName(view, 'signed-out').status, 'sign-in');
  assert.equal(rowByName(view, 'unreachable').status, 'unreachable');
  assert.equal(rowByName(view, 'unsupported').status, 'unsupported');
  assert.equal(rowByName(view, 'weird').status, 'unconfirmed');
  assert.equal(rowByName(view, 'weird').statusText, botToolStatusText('unconfirmed'));
  assert.equal(rowByName(view, 'signed-in').status, 'none');
  assert.equal(rowByName(view, 'signed-in').statusText, '');
  assert.equal(rowByName(view, 'web').status, 'none');
  assert.equal(rowByName(view, 'web').statusText, '');
  for (const status of ['key-missing', 'sign-in', 'sign-in-lost', 'unreachable', 'unsupported',
    'problem-sign-in', 'problem-failed', 'problem-unconfirmed', 'unconfirmed']) {
    assert.ok(botToolStatusText(status).length > 0, status);
  }
  assert.equal(botToolStatusText('none'), '');
});

test('host MCP group appears only with capability and a provided boolean field', () => {
  const list = { agent: 'claude', own: [], inherited: [], hostMcpServers: true };
  assert.equal(showHostMcpGroup([], list), false);
  assert.equal(buildBotToolsView(list, undefined, []).hostMcpVisible, false);
  assert.equal(buildBotToolsView({ agent: 'claude', own: [], inherited: [] }, undefined, CAPS).hostMcpVisible, false);
  const visible = buildBotToolsView(list, undefined, CAPS);
  assert.equal(visible.hostMcpVisible, true);
  assert.equal(visible.hostMcpEnabled, true);
  const disabled = buildBotToolsView({ agent: 'claude', own: [], inherited: [], hostMcpServers: false }, undefined, CAPS);
  assert.equal(disabled.hostMcpVisible, true);
  assert.equal(disabled.hostMcpEnabled, false);
});

test('manual problems map to diagnostic statuses without leaking raw detail or error strings', () => {
  const list = {
    agent: 'claude',
    own: [
      { name: 'failed', detail: 'https://a.example', remote: true },
      { name: 'signin', detail: 'https://b.example', remote: true },
      { name: 'unconfirmed', detail: 'https://c.example', remote: true },
      { name: 'mystery', detail: 'https://d.example', remote: true },
      { name: 'keymissing', detail: 'https://e.example', remote: true, keyMissing: true },
      { name: 'noproblem', detail: 'https://f.example', remote: true }
    ],
    inherited: []
  };
  const problems = {
    problems: {
      failed: { kind: 'failed', detail: TOKEN + ' raw error', reason: 'lost-login' },
      signin: { kind: 'sign-in', detail: 'token ' + TOKEN },
      unconfirmed: { kind: 'unconfirmed', detail: TOKEN },
      mystery: { kind: 'something-new', detail: TOKEN },
      keymissing: { kind: 'failed', detail: TOKEN }
    }
  };
  const view = buildBotToolsView(list, problems, CAPS);
  assert.equal(rowByName(view, 'failed').status, 'problem-failed');
  assert.equal(rowByName(view, 'signin').status, 'problem-sign-in');
  assert.equal(rowByName(view, 'unconfirmed').status, 'problem-unconfirmed');
  assert.equal(rowByName(view, 'mystery').status, 'unconfirmed');
  assert.equal(rowByName(view, 'keymissing').status, 'key-missing');
  assert.equal(rowByName(view, 'noproblem').status, 'none');
  assert.equal(rowByName(view, 'noproblem').statusText, '');
  assert.equal(JSON.stringify(view).includes(TOKEN), false);
  assert.equal(JSON.stringify(view).includes('raw error'), false);
});

test('URL and command sanitizers expose only safe origins or program names', () => {
  assert.equal(toolOrigin('https://user:pass@Host.Example:443/path?token=' + TOKEN), 'https://host.example');
  assert.equal(toolOrigin('HTTPS://MCP.Example.COM/' + TOKEN), 'https://mcp.example.com');
  assert.equal(toolOrigin('http://[::1]:8080/x?y=1'), 'http://::1');
  assert.equal(toolOrigin('ftp://example.com/' + TOKEN), '');
  assert.equal(toolOrigin('https:///broken'), '');
  assert.equal(toolOrigin('/usr/local/bin/node --token ' + TOKEN), 'node');
  assert.equal(toolOrigin('C:\\Program Files\\Orca\\orca.exe --secret'), '');
  assert.equal(toolOrigin('"C:\\Users\\Alice\\bin\\tool.exe" --secret ' + TOKEN), 'tool.exe');
  assert.equal(toolOrigin('FOO=' + TOKEN + ' node script.js'), '');
  assert.equal(toolOrigin(TOKEN), '');
  assert.equal(isComposioTool('https://mcp.composio.dev/x?token=' + TOKEN), true);
  assert.equal(isComposioTool('https://api.composio.dev/v1'), true);
  assert.equal(isComposioTool('https://composio.dev'), true);
  assert.equal(isComposioTool('https://notcomposio.example'), false);
  assert.equal(isComposioTool('node composio.dev'), false);
  assert.equal(safeToolName('  tool-name  '), 'tool-name');
  assert.equal(safeToolName('https://x.example/?token=' + TOKEN), '');
  assert.equal(safeToolName('bad\u0007name'), 'badname');
  assert.equal(safeToolName('x'.repeat(130)).length, 121);
});

test('tool error mapping separates legacy, permission, disconnected, timeout and never echoes raw messages', () => {
  assert.equal(classifyBotFactsError(new RpcError('method_not_found', TOKEN)), 'legacy');
  for (const error of [
    new RpcError('method_not_found', TOKEN), new RpcError('permission_denied', TOKEN),
    new RpcError('disconnected', TOKEN), new RpcError('timeout', TOKEN), new Error(TOKEN)
  ]) {
    const text = botToolsErrorText(error);
    assert.ok(text.length > 0);
    assert.equal(text.includes(TOKEN), false);
  }
});

test('listTools and checkTools call exact RPC methods and normalize field shapes', async () => {
  const calls = [];
  let listReply = {
    agent: 'codex',
    own: [
      { name: 'ok', detail: 'https://a.example', remote: true, keyMissing: false },
      { name: '  ', detail: 'bad' },
      { name: '', detail: 'bad' },
      { name: 'unknown-sign-in', detail: 'n/a', signIn: { state: 'mystery', limited: 'yes' } },
      { name: 'missing-signin-state', detail: 'n/a', signIn: {} }
    ],
    inherited: [{ name: 'a' }, { name: 'b', plugin: true }, { name: 'c', plugin: false }, { name: '' }],
    hostMcpServers: false,
    hostMcpWorkspaceKey: ''
  };
  const session = {
    async call(method, params, timeout, extend) {
      calls.push({ method, params, timeout, extend });
      if (method === 'bots.tools.list') {
        return listReply;
      }
      if (method === 'bots.tools.problems') {
        return {
          problems: {
            ok: { kind: 'failed', detail: TOKEN, reason: 'lost-login' },
            bad: { detail: TOKEN },
            empty: null
          }
        };
      }
      return { cancelled: true };
    }
  };
  const rpc = new BotFactsToolsRpc(session);
  const list = await rpc.listTools('bot-1');
  assert.equal(calls[0].method, 'bots.tools.list');
  assert.deepEqual(calls[0].params, { botId: 'bot-1' });
  assert.equal(list.agent, 'codex');
  assert.deepEqual(list.own.map(tool => tool.name), ['ok', 'unknown-sign-in', 'missing-signin-state']);
  assert.equal(Object.prototype.hasOwnProperty.call(list.own[0], 'keyMissing'), false);
  assert.equal(list.own[1].signIn.state, 'mystery');
  assert.equal(Object.prototype.hasOwnProperty.call(list.own[1].signIn, 'limited'), false);
  assert.equal(list.own[2].signIn.state, '');
  assert.deepEqual(list.inherited, [{ name: 'a' }, { name: 'b', plugin: true }, { name: 'c' }]);
  assert.equal(list.hostMcpServers, false);
  assert.equal(Object.prototype.hasOwnProperty.call(list, 'hostMcpWorkspaceKey'), false);

  listReply = { agent: 'codex' };
  const sparse = await rpc.listTools('bot-1');
  assert.deepEqual(sparse, { agent: 'codex', own: [], inherited: [] });
  assert.equal(Object.prototype.hasOwnProperty.call(sparse, 'hostMcpServers'), false);

  await assert.rejects(rpc.checkTools('bot-1', 'invalid'), error => {
    assert.equal(error.code, 'invalid_argument');
    return true;
  });
  const beforeInvalid = calls.length;
  assert.equal(calls.length, beforeInvalid);
  const problems = await rpc.checkTools('bot-1', 'remote');
  assert.equal(calls[beforeInvalid].method, 'bots.tools.problems');
  assert.deepEqual(calls[beforeInvalid].params, { botId: 'bot-1', scope: 'remote' });
  assert.equal(calls[beforeInvalid].timeout, 125000);
  assert.equal(calls[beforeInvalid].extend, false);
  assert.deepEqual(problems, { problems: { ok: { kind: 'failed' } } });
  assert.equal(JSON.stringify(problems).includes(TOKEN), false);
  await rpc.cancelToolCheck('bot-1');
  const cancel = calls[calls.length - 1];
  assert.equal(cancel.method, 'bots.tools.cancelProblems');
  assert.deepEqual(cancel.params, { botId: 'bot-1' });
  await assert.rejects(new BotFactsToolsRpc({ async call() { return undefined; } }).listTools('bot-1'), error => {
    assert.equal(error.code, 'protocol');
    return true;
  });
});

test('controller defaults to list only and manual check sends problems and updates view', async () => {
  const calls = [];
  let replyList = {
    agent: 'claude',
    own: [{ name: 'web', detail: 'https://a.example', remote: true }],
    inherited: []
  };
  const rpc = {
    async listTools(botId) {
      calls.push(['list', botId]);
      return replyList;
    },
    async checkTools(botId, scope) {
      calls.push(['problems', botId, scope]);
      return { problems: { web: { kind: 'failed', detail: TOKEN } } };
    },
    async cancelToolCheck(botId) {
      calls.push(['cancel', botId]);
    }
  };
  let notifications = 0;
  const controller = new BotToolsController(rpc, () => notifications++);
  controller.setTarget('bot-1', CAPS);
  await controller.load();
  assert.deepEqual(calls, [['list', 'bot-1']]);
  assert.equal(controller.snapshot().loading, false);
  assert.equal(controller.snapshot().loaded, true);
  assert.equal(controller.snapshot().view.own[0].status, 'none');
  assert.ok(notifications > 0);
  await controller.requestCheck('all');
  assert.deepEqual(calls, [['list', 'bot-1'], ['problems', 'bot-1', 'all']]);
  assert.equal(controller.snapshot().checking, false);
  assert.equal(controller.snapshot().view.own[0].status, 'problem-failed');
  assert.equal(JSON.stringify(controller.snapshot()).includes(TOKEN), false);
});

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

test('canceling a tool check calls cancelProblems and discards late results', async () => {
  const calls = [];
  const pendingCheck = deferred();
  const rpc = {
    async listTools() {
      calls.push(['list']);
      return { agent: 'claude', own: [{ name: 'web', detail: 'https://a.example', remote: true }], inherited: [] };
    },
    checkTools(botId, scope) {
      calls.push(['problems', botId, scope]);
      return pendingCheck.promise;
    },
    async cancelToolCheck(botId) {
      calls.push(['cancel', botId]);
    }
  };
  const controller = new BotToolsController(rpc, () => {});
  controller.setTarget('bot-1', CAPS);
  await controller.load();
  const checking = controller.requestCheck('all');
  assert.equal(controller.snapshot().checking, true);
  assert.deepEqual(calls, [['list'], ['problems', 'bot-1', 'all']]);
  await controller.cancelCheck();
  assert.equal(controller.snapshot().checking, false);
  assert.match(controller.snapshot().hint, /取消/);
  assert.deepEqual(calls[2], ['cancel', 'bot-1']);
  pendingCheck.resolve({ problems: { web: { kind: 'failed' } } });
  await checking;
  assert.equal(controller.snapshot().view.own[0].status, 'none');
  assert.equal(controller.snapshot().view.own[0].statusText, '');
  assert.equal(controller.snapshot().stale, false);
});

test('failed reload keeps the previous list marked stale while target switches clear old data', async () => {
  let fail = false;
  const rpc = {
    async listTools(botId) {
      if (fail) {
        throw new RpcError('timeout', 'raw host text ' + TOKEN);
      }
      return {
        agent: 'claude',
        own: [{ name: botId + '-tool', detail: 'https://' + botId + '.example', remote: true }],
        inherited: []
      };
    },
    async checkTools() { return { problems: {} }; },
    async cancelToolCheck() {}
  };
  const controller = new BotToolsController(rpc, () => {});
  controller.setTarget('bot-1', CAPS);
  await controller.load();
  const kept = controller.snapshot().view;
  assert.equal(kept.own[0].name, 'bot-1-tool');
  fail = true;
  await controller.load();
  assert.equal(controller.snapshot().view, kept);
  assert.equal(controller.snapshot().stale, true);
  assert.equal(controller.snapshot().problem.includes(TOKEN), false);
  assert.match(controller.snapshot().problem, /超时/);
  fail = false;
  controller.setTarget('bot-2', CAPS);
  assert.equal(controller.snapshot().view, undefined);
  assert.equal(controller.snapshot().stale, false);
  assert.equal(controller.snapshot().loaded, false);
  await controller.load();
  assert.equal(controller.snapshot().view.own[0].name, 'bot-2-tool');
  assert.equal(controller.snapshot().stale, false);
});

test('late list responses after target change are discarded', async () => {
  const pending = deferred();
  let first = true;
  const rpc = {
    listTools(botId) {
      if (botId === 'bot-1' && first) {
        first = false;
        return pending.promise;
      }
      return Promise.resolve({ agent: 'claude', own: [{ name: botId + '-tool', detail: 'https://x.example', remote: true }], inherited: [] });
    },
    async checkTools() { return { problems: {} }; },
    async cancelToolCheck() {}
  };
  const controller = new BotToolsController(rpc, () => {});
  controller.setTarget('bot-1', CAPS);
  const stale = controller.load();
  controller.setTarget('bot-2', CAPS);
  pending.resolve({ agent: 'claude', own: [{ name: 'stale-tool', detail: 'https://x.example', remote: true }], inherited: [] });
  await stale;
  assert.equal(controller.snapshot().view, undefined);
  await controller.load();
  assert.equal(controller.snapshot().view.own[0].name, 'bot-2-tool');
});

test('going offline cancels an in-flight check and marks an existing list stale', async () => {
  const calls = [];
  const pending = deferred();
  const rpc = {
    async listTools() {
      return { agent: 'claude', own: [{ name: 'web', detail: 'https://a.example', remote: true }], inherited: [] };
    },
    checkTools() {
      return pending.promise;
    },
    async cancelToolCheck(botId) {
      calls.push(botId);
    }
  };
  const controller = new BotToolsController(rpc, () => {});
  controller.setTarget('bot-1', CAPS);
  await controller.load();
  const checking = controller.requestCheck('all');
  controller.markOffline();
  assert.equal(controller.snapshot().checking, false);
  assert.equal(controller.snapshot().stale, true);
  assert.deepEqual(calls, ['bot-1']);
  pending.resolve({ problems: { web: { kind: 'failed' } } });
  await checking;
  assert.equal(controller.snapshot().view.own[0].status, 'none');
  assert.equal(controller.snapshot().checking, false);
});

test('tools pane uses the agreed props and only triggers problems after an explicit confirmation', () => {
  const source = readFileSync(new URL(
    '../entry/src/main/ets/ui/BotToolsPane.ets', import.meta.url), 'utf8');
  for (const needle of [
    '@Require @Prop rpc: BotFactsToolsRpc', '@Prop @Watch(\'onTargetChanged\') hostId: string = \'\'',
    '@Prop @Watch(\'onTargetChanged\') botId: string = \'\'', 'botName: string = \'\'',
    '@Prop @Watch(\'onTargetChanged\') epoch: number = 0', '@Prop @Watch(\'onlineChanged\') online: boolean = false',
    'locked: boolean = false', '@Prop @Watch(\'revisionChanged\') revision: number = 0',
    '@Prop @Watch(\'onTargetChanged\') capabilities: string[] = []', 'onBack: () => void',
    'new BotToolsController(this.rpc', 'this.controller.load()', 'confirmCheck()', 'requestCheck(\'all\')',
    'cancelCheck()', 'showAlertDialog', '检查可能启动主机进程或联网探测工具', '请在电脑端操作',
    'setTarget(\'\', [])'
  ]) {
    assert.ok(source.includes(needle), needle);
  }
  for (const forbidden of ['bots.tools.add', 'bots.tools.update', 'bots.tools.remove', 'setHostMcpServers',
    'connect', 'finishSignIn', 'signIn', 'console.log', 'hilog']) {
    assert.equal(source.includes(forbidden), false, forbidden);
  }
  const controller = readFileSync(new URL(
    '../entry/src/main/ets/ui/models/BotToolList.ets', import.meta.url), 'utf8');
  assert.equal(controller.includes('bots.tools.problems'), false);
});

import test from 'node:test';
import { visibleConnectionError } from '../entry/src/main/ets/ui/models/Presentation.ets';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { pairingScope, snapshots, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { previewBotDirectory } from '../entry/src/main/ets/app/BotConversations.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  botCreateInput, botCreateTarget, createUnconfirmed, botEntry, createTargets, validBotName
} from '../entry/src/main/ets/ui/models/BotCreateTargets.ets';

const source = path => readFileSync(new URL('../entry/src/main/ets/ui/' + path + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const page = source('BotConversationsPage');
const form = source('BotCreateSheet');
const all = [BOTS_MOBILE, 'bots.create.v1', 'bots.groups.v1'];
const host = (hostId, connectionEpoch = 1) => ({
  profile: { hostId, name: 'same' }, connectionEpoch, state: ConnectionState.Connected
});
const listing = count => ({ botsEnabled: true, bots: Array.from({ length: count },
  (_, id) => ({ id: String(id), name: 'same' })) });
function computer(id, count, caps = all, enabled = true) {
  const creation = botCreateTarget(id, 'same', 1, { ...listing(count), botsEnabled: enabled }, caps);
  return { hostId: id, hostName: 'same', groups: [], folders: [], creation };
}

test('root creation matrix counts the complete, distinct roster of each enabled computer', () => {
  assert.equal(botEntry([], false), 'none');
  assert.equal(botEntry([computer('a', 0)], false), 'first');
  assert.equal(botEntry([computer('a', 2, all, false)], false), 'none');
  for (const capabilities of [[], [BOTS_MOBILE], all.slice(1)]) {
    assert.equal(botEntry([computer('a', 2, capabilities)], true), 'none');
  }
  const a = computer('a', 1), b = computer('b', 1);
  assert.equal(botEntry([a, b], true), 'bot');
  assert.equal(botEntry([computer('a', 2)], true), 'both');
  assert.equal(botEntry([computer('b', 2, [BOTS_MOBILE, 'bots.groups.v1'])], true), 'group');
  assert.equal(botEntry([computer('a', 2, all.slice(0, 2))], true), 'bot');
  const unknown = botCreateTarget('a', 'same', 1, { bots: listing(2).bots }, all);
  assert.equal(unknown.bot, 'unreadable');
  assert.equal(unknown.group, 'unreadable');
  const duplicate = listing(2);
  duplicate.bots[1].id = duplicate.bots[0].id;
  assert.equal(botCreateTarget('a', 'same', 1, duplicate, all).group, 'members');
  assert.deepEqual(createTargets([a, computer('b', 2)], 'group').map(r => r.hostId), ['b']);
  assert.match(page, /botEntry\(this\.homeHosts, this\.hasHomeRows\(\)\)/);
  assert.doesNotMatch(page, /quickStartChat|startBotConversation|ui_ellipsis|bot_new_conversation/);
  assert.match(page, /this\.entry\(\) === 'first'[^]*?bot_create_new[^]*?this\.startCreate\('bot'\)/);
  assert.match(page, /this\.showBack[^]*?ui_users_round[^]*?this\.onGroups/);
  assert.match(page, /this\.hostId \? this\.refresh\(\) : this\.onPair\(\)/);
});

test('zero Bots still probe live capabilities; no summary reads, stale reconnect or failed reads grant creation', async () => {
  const pending = Promise.withResolvers(), calls = [];
  let epoch = 1, last, rpc;
  const directory = new HomeBots({ rpcFor() { return rpc; } }, (rows, hosts) => { last = { rows, hosts }; });
  rpc = {
    listBots: async () => listing(0),
    status: async () => { calls.push(epoch); return epoch === 1 ? pending.promise : { capabilities: all }; },
    readBotChatTree: () => assert.fail('empty host has no chat tree')
  };
  directory.sync([host('a')], false, true);
  const stale = directory.listingFor('a');
  await settle();
  assert.equal(last.hosts[0].creation.bot, 'loading');
  epoch++;
  directory.sync([host('a', epoch)], false, false, false, true);
  assert.deepEqual((await directory.listingFor('a')).capabilities, all);
  assert.deepEqual(calls, [1, 2]);
  assert.equal(last.hosts[0].creation.epoch, 2);
  assert.equal(botEntry(last.hosts, false), 'first');
  pending.resolve({ capabilities: [] });
  await assert.rejects(stale, e => e.code === 'disconnected');
  assert.equal(last.hosts[0].creation.bot, 'ready');
  rpc.status = async () => { throw Error('denied'); };
  rpc.listBots = async () => listing(1);
  directory.sync([host('a', 2)], true, true);
  assert.equal(botEntry(last.hosts, false), 'none');
  await directory.listingFor('a');
  assert.equal(last.rows.length, 1);
  assert.equal(last.hosts[0].creation.bot, 'unreadable');
  rpc.listBots = async () => { throw Error('offline'); };
  directory.sync([host('a', 2)], true, true);
  await assert.rejects(directory.listingFor('a'));
  assert.equal(last.hosts[0].creation.bot, 'unreadable');
  directory.sync([{ ...host('a', 2), state: ConnectionState.Idle }]);
  assert.deepEqual(last, { rows: [], hosts: [] });
});

test('name uses UTF-16 units, controls are rejected, and purpose is confined to seed', () => {
  for (const value of ['', ' \t ', 'a'.repeat(65), '🐳'.repeat(32) + '字', 'a\0b', 'a\nb', 'a\u009fb']) {
    assert.equal(validBotName(value), false);
  }
  assert.equal(validBotName('🐳'.repeat(32)), true);
  assert.equal(validBotName('  ' + '中'.repeat(64) + ' '), true);
  const input = (description, avatar = '') => botCreateInput('  Whale  ', 'raw-id', ['raw-id'], avatar, description);
  assert.deepEqual(input(' '), { name: 'Whale', agent: 'raw-id' });
  assert.deepEqual(input('  Review  ', '🐳'), { name: 'Whale', agent: 'raw-id', avatar: '🐳',
    seed: { purpose: 'Review' } });
  assert.equal(input('x'.repeat(1001)), undefined);
  assert.equal(input('', 'upload:other'), undefined);
  assert.equal(botCreateInput('valid', 'foreign', ['available'], '', ''), undefined);
});

function component(code, start, end) {
  const from = code.indexOf(start), to = code.indexOf(end, from);
  assert.ok(from >= 0 && to > from);
  const deps = { visibleConnectionError, botEntry, createTargets, ConnectionState, botCreateInput, createUnconfirmed, RpcError,
    pairingScope, snapshotKind, snapshots, previewBotDirectory,
    localized: x => x, $r: x => x };
  const js = ts.transpileModule('class Page {\n' + code.slice(from, to) + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(deps), js + '\nreturn new Page()')(...Object.values(deps));
}

function createRoot(hosts = [computer('a', 2), computer('b', 2)]) {
  const root = component(page, '  private entry()', '  @Builder\n  private createSheet');
  const opened = [], notices = [];
  return Object.assign(root, {
    active: true, visible: true, acrossHosts: () => true, hasHomeRows: () => true, homeHosts: hosts,
    createOpen: false, opened, notices, refreshes: 0, blurCount: 0,
    service: { getHostSnapshot: id => host(id), rpcFor() { assert.fail('opening never writes'); } },
    getUIContext: () => ({
      getFocusController: () => ({ clearFocus() { root.blurCount++; } }),
      getPromptAction: () => ({ showToast({ message }) { notices.push(message); } })
    }),
    refresh() { this.refreshes++; }, onCreateGroup: id => opened.push(id)
  });
}

test('creation and filters have distinct permanent hosts and dismissal callbacks', () => {
  const build = page.slice(page.indexOf('  build() {'));
  assert.match(build, /build\(\) \{\s*Column\(\) \{\s*Row\(\) \{[^]*?this\.createAction\(\)\s*\}\.height\(56\)[^{}]*?\{ right: 6 \}[^{}]*?\.bindSheet\(\$\$this\.createOpen,/);
  assert.match(build, /\}\.width\('100%'\)\.height\('100%'\)\.alignItems\(HorizontalAlign.Start\)\.backgroundColor\([^\n]+\n\s*\.bindSheet\(\$\$this\.filterOpen,/);
  assert.equal(build.match(/\.bindSheet\(/g).length, 2);
  assert.doesNotMatch(build, /\.bindSheet\([^]*?\}\)\s*\.bindSheet\(/);
  assert.match(build, /onWillDismiss: .*this\.dismissCreation\(action\),\s*onDisappear: .*this\.createDismissed\(\)/);
  assert.match(page, /\.bindMenu\(this\.creationMenu\(\), \{\s*onWillAppear: .*this\.menuOpening\(\),\s*onDisappear: .*this\.menuClosed\(\)/);
  assert.match(page, /onBusy: .*this\.createBusy = busy/);
  assert.match(page, /FloatingSearchBar\(\{[^]*?onSubmit: .*this\.clearSearchFocus\(\)/);
});

test('menu actions only commit once after exit and are discarded on cancel, navigation or destruction', () => {
  const root = createRoot();
  const menu = root.creationMenu();
  root.menuOpening();
  root.menuClosed();
  assert.equal(root.createOpen, false);
  root.menuOpening();
  menu[0].action();
  menu[1].action();
  assert.equal(root.createOpen, false);
  assert.equal(root.blurCount, 0);
  root.menuClosed();
  root.menuClosed();
  assert.equal(root.createOpen, true);
  assert.equal(root.createKind, 'bot');
  root.startCreate('bot');
  assert.equal(root.blurCount, 1);
  root.createDismissed();
  for (const flag of ['visible', 'active']) {
    root.menuOpening();
    menu[0].action();
    root[flag] = false;
    root.menuClosed();
    root[flag] = true;
    assert.equal(root.createOpen, false);
    assert.equal(root.menuKind, undefined);
  }
  root.menuOpening();
  menu[1].action();
  root.resetCreation();
  root.menuClosed();
  assert.deepEqual(root.opened, []);
  assert.equal(root.createOpen, false);
  assert.match(page, /aboutToDisappear\(\): void \{\s*this\.visible = false;\s*this\.resetCreation\(\)/);
  assert.match(page, /private syncHost\(\): void \{\s*if \(!this\.visible \|\| !this\.active\) \{\s*this\.resetCreation\(\)/);
  assert.match(page, /private hostChanged\(\): void \{\s*this\.epoch = 0;\s*this\.resetCreation\(\)/);
});

test('menu rechecks the offered computers and reports loading, missing and reconnected targets', () => {
  const a = computer('a', 2);
  const root = createRoot([a]);
  const reconnect = computer('a', 2), loading = computer('a', 2);
  reconnect.creation.epoch++;
  loading.creation.bot = loading.creation.group = 'loading';
  for (const next of [[], [computer('b', 2)], [reconnect], [loading]]) {
    root.homeHosts = [a];
    root.menuOpening();
    root.creationMenu()[1].action();
    root.homeHosts = next;
    root.menuClosed();
    assert.equal(root.createOpen, false);
  }
  assert.deepEqual(root.opened, []);
  assert.deepEqual(root.notices, ['app.string.bot_create_no_target', 'app.string.agent_problem_target_changed',
    'app.string.agent_problem_target_changed', 'app.string.bot_loading']);
});

test('group target waits for the picker to disappear, then checks both epoch and eligibility exactly once', () => {
  for (const change of ['none', 'epoch', 'missing', 'inactive', 'destroyed']) {
    const root = createRoot();
    root.startCreate('group');
    assert.equal(root.createOpen, true);
    root.chooseGroup(root.homeHosts[1].creation);
    root.chooseGroup(root.homeHosts[0].creation);
    assert.equal(root.createOpen, false);
    assert.deepEqual(root.opened, []);
    root.startCreate('bot');
    assert.equal(root.createOpen, false);
    if (change === 'epoch') root.service.getHostSnapshot = id => host(id, 2);
    if (change === 'missing') root.homeHosts.pop();
    if (change === 'inactive') root.active = false;
    if (change === 'destroyed') root.resetCreation();
    root.createDismissed();
    root.createDismissed();
    assert.deepEqual(root.opened, change === 'none' ? ['b'] : []);
    assert.equal(root.refreshes, ['epoch', 'missing'].includes(change) ? 1 : 0);
    assert.equal(root.notices.length, root.refreshes);
  }
});

test('first Bot opens directly, busy blocks gestures and disconnect releases the selected computer', () => {
  const root = createRoot([computer('a', 0)]);
  root.hasHomeRows = () => false;
  assert.equal(root.entry(), 'first');
  root.startCreate('bot');
  assert.equal(root.createOpen, true);
  let dismissed = 0;
  const action = { dismiss() { dismissed++; } };
  root.createBusy = true;
  root.dismissCreation(action);
  assert.equal(dismissed, 0);
  root.createBusy = false;
  root.dismissCreation(action);
  assert.equal(dismissed, 1);
  root.createDismissed();
  assert.equal(root.createOpen, false);
  root.startCreate('bot');
  const sync = component(page, '  private syncHost()', '  private loadBots(');
  Object.assign(root, { hostId: 'a', syncCatalog() {}, loadBots() {}, cancelReads() {}, resetAction() {} });
  root.service.getHostSnapshot = id => host(id, 2);
  sync.syncHost.call(root);
  assert.equal(root.createOpen, false);
  assert.equal(root.sheetTargets, undefined);
  assert.deepEqual(root.notices, ['app.string.agent_problem_target_changed']);
});

test('a disconnected directory is read-only, survives a new epoch and clears on identity change or revocation', async () => {
  const device = host('a');
  device.profile.publicKeyB64 = 'key';
  const scope = pairingScope(device.profile);
  await snapshots.write('a', snapshotKind('chats', scope, 'bot'), { chats: [{ id: 'chat', title: 'Old' }] });
  const list = Object.assign(component(page, '  private syncHost()', '  private loadBots('), {
    hostId: 'a', botId: 'bot', visible: true, active: true, epoch: 0, previewTicket: 0,
    service: { getHostSnapshot: () => device }, syncCatalog() {}, acrossHosts: () => true,
    loadBots() {}, cancelReads() { this.chatStatus = { phase: 'idle' }; }, resetAction() {}
  });
  device.state = ConnectionState.Reconnecting;
  list.syncHost();
  await settle();
  assert.equal(list.chats[0].title, 'Old');
  device.state = ConnectionState.Connected;
  device.connectionEpoch++;
  list.syncHost();
  assert.equal(list.chats[0].title, 'Old');
  assert.notEqual(list.chatStatus.phase, 'ready');
  assert.deepEqual(list.capabilities, []);
  device.profile.publicKeyB64 = 'new-key';
  list.syncHost();
  await settle();
  assert.deepEqual(list.chats, []);
  list.chats = [{ id: 'new' }];
  device.fault = { action: 'pair' };
  list.syncHost();
  assert.deepEqual(list.chats, []);
  await snapshots.clearAll();
});

test('a refused Bot allows correction, an unknown receipt requires checking the list', async () => {
  let calls = 0;
  const rpc = { async createBotResult() { return { status: ++calls === 1 ? 'refused' : 'unknown' }; } };
  const sheet = Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private title'), {
    service: { getHostSnapshot: id => host(id), rpcFor: () => rpc }, hosts: [computer('a', 0)],
    request: 0, kind: 'bot', name: 'A', description: '', readAgents: async () => ({ agents: ['pi'], unavailable: [] })
  });
  sheet.aboutToAppear();
  await settle();
  await sheet.submit();
  assert.equal(sheet.problem, 'app.string.remembered_write_refused');
  await sheet.submit();
  assert.equal(sheet.problem, 'app.string.remembered_write_unknown_roster');
  await sheet.submit();
  assert.equal(calls, 2);
});

test('the creation sheet reads host choices and passes seed text to the same computer for a confirmed Bot', async () => {
  const calls = [], created = [];
  const bot = { id: 'new', name: 'Whale', agent: 'pi' };
  const rpc = {
    async readBotAgentChoices(...args) {
      calls.push(['read', ...args]);
      return { agents: ['codex', 'pi'], unavailable: ['codex'], defaultAgent: 'codex' };
    },
    async createBotResult(input) {
      calls.push(['create', input]);
      return { status: 'confirmed', value: { bot } };
    }
  };
  const service = { getHostSnapshot: id => host(id), rpcFor(id) { assert.equal(id, 'b'); return rpc; } };
  const sheet = Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private title'), {
    service, hosts: [computer('b', 0)], request: 0, kind: 'bot', avatar: '🐳', name: ' Whale ',
    description: ' Review ', onCreated: row => created.push(row)
  });
  sheet.aboutToAppear();
  await settle();
  assert.deepEqual(sheet.agents, ['pi']);
  await sheet.submit();
  assert.deepEqual(calls, [['read'], ['create', { name: 'Whale', agent: 'pi', avatar: '🐳', seed: 'Review' }]]);
  assert.equal(created[0].hostId, 'b');
  assert.equal(created[0].bot, bot);
  await sheet.submit();
  assert.equal(calls.length, 2);
});

test('opening, choosing a computer and cancelling never write; only a valid submission writes once to that computer', async () => {
  const hosts = [computer('a', 2), computer('b', 2)], writes = [], opened = [], calls = [];
  const service = { getHostSnapshot: id => host(id) };
  const root = createRoot(hosts);
  root.onCreateGroup = id => opened.push(id);
  const menu = root.creationMenu();
  assert.deepEqual(menu.map(i => i.value), ['app.string.bot_create_new', 'app.string.bot_create_group']);
  root.menuOpening();
  menu[1].action();
  assert.equal(root.createOpen, false);
  root.menuClosed();
  assert.equal(root.createKind, 'group');
  assert.deepEqual(opened, []);
  root.createDismissed();
  root.homeHosts = [hosts[1]];
  root.startCreate('group');
  assert.deepEqual(opened, ['b']);
  root.homeHosts = hosts;
  root.menuOpening();
  menu[0].action();
  root.menuClosed();
  assert.equal(root.createKind, 'bot');
  const receipt = Promise.withResolvers(), slow = Promise.withResolvers();
  const make = () => Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private title'), {
    service, hosts, request: 0, kind: 'bot', avatar: '', name: '', description: '',
    readAgents: async target => target.hostId === 'a' ? slow.promise :
      { agents: ['bad', 'other'], unavailable: ['bad'], defaultAgent: 'bad' },
    onSubmit: async (target, input) => { writes.push([target.hostId, input]); return receipt.promise; },
    onCreated: row => calls.push(row)
  });
  const cancelled = make();
  cancelled.aboutToAppear();
  assert.equal(cancelled.selected.hostId, 'a');
  await cancelled.choose(hosts[1].creation);
  cancelled.name = 'Cancelled';
  cancelled.aboutToDisappear();
  await cancelled.submit();
  assert.deepEqual(writes, []);
  const sheet = make();
  const busy = [];
  sheet.onBusy = value => busy.push(value);
  sheet.aboutToAppear();
  const late = sheet.choose(hosts[0].creation);
  await sheet.choose(hosts[1].creation);
  slow.resolve({ agents: ['stale'] });
  await late;
  assert.deepEqual(sheet.agents, ['other']);
  await sheet.submit();
  sheet.name = 'B';
  service.getHostSnapshot = id => host(id, 2);
  await sheet.submit();
  assert.deepEqual(writes, []);
  service.getHostSnapshot = id => host(id);
  const pending = sheet.submit();
  await sheet.submit();
  assert.deepEqual(writes, [['b', { name: 'B', agent: 'other' }]]);
  assert.deepEqual(busy, [true]);
  receipt.resolve({ id: 'new', name: 'B' });
  await pending;
  assert.deepEqual(busy, [true, false]);
  assert.equal(calls[0].hostId, 'b');
  assert.equal(calls[0].bot.id, 'new');
});

test('first eligible host opens immediately, retains manual Agent across switches and shows refusal details', async () => {
  const hosts = [computer('disabled', 2, all, false), computer('a', 2), computer('b', 2)];
  const sheet = Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private title'), {
    service: { getHostSnapshot: id => host(id) }, hosts, request: 0, kind: 'bot',
    readAgents: async target => ({ agents: ['codex', 'pi', 'claude'], defaultAgent: 'codex',
      unavailable: target.hostId === 'b' ? ['claude'] : [], unavailableReasons: { claude: 'Not installed' } })
  });
  sheet.aboutToAppear();
  await settle();
  assert.equal(sheet.selected.hostId, 'a');
  assert.equal(sheet.reason(sheet.computers()[0]), 'app.string.bot_mgmt_disabled');
  sheet.preferredAgent = 'pi';
  await sheet.choose(hosts[2].creation);
  assert.equal(sheet.agent, 'pi');
  assert.equal(sheet.agentReason('claude'), 'Not installed');
  sheet.preferredAgent = 'claude';
  await sheet.choose(hosts[2].creation);
  assert.equal(sheet.agent, 'codex');
  await sheet.choose(hosts[1].creation);
  assert.equal(sheet.agent, 'claude');
});

test('a rejected Bot can be corrected, while a missing receipt blocks another write or host change', async () => {
  for (const code of ['timeout', 'disconnected', 'protocol']) {
    const writes = [];
    const hosts = [computer('a', 2), computer('b', 2)];
    const sheet = Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private title'), {
      service: { getHostSnapshot: id => host(id) }, hosts, request: 0, kind: 'bot', name: 'A', description: '',
      readAgents: async () => ({ agents: ['pi'], unavailable: [] }),
      onSubmit: async (target, input) => {
        writes.push([target.hostId, input.name]);
        if (writes.length === 1) throw new RpcError('permission_denied', 'rejected', undefined, true);
        if (code === 'protocol') return {};
        throw new RpcError(code, 'lost');
      }
    });
    sheet.aboutToAppear();
    await settle();
    await sheet.submit();
    assert.equal(sheet.unconfirmed, false);
    assert.equal(sheet.problem, 'app.string.parity_bot_refused');
    sheet.name = 'B';
    await sheet.submit();
    assert.equal(sheet.unconfirmed, true);
    assert.equal(sheet.problem, 'app.string.remembered_write_unknown_roster');
    await sheet.choose(hosts[1].creation);
    await sheet.submit();
    assert.equal(sheet.selected.hostId, 'a');
    assert.deepEqual(writes, [['a', 'A'], ['a', 'B']]);
  }
});

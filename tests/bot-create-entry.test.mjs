import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  botCreateInput, botCreateTarget, botEntry, createTargets, validBotName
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
  const deps = { botEntry, createTargets, ConnectionState, botCreateInput, sendError: e => e.message,
    localized: x => x, $r: x => x };
  const js = ts.transpileModule('class Page {\n' + code.slice(from, to) + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(deps), js + '\nreturn new Page()')(...Object.values(deps));
}

test('the creation sheet reads host choices and passes seed text to the same computer for a confirmed Bot', async () => {
  const calls = [], created = [];
  const bot = { id: 'new', name: 'Whale', agent: 'pi' };
  const rpc = {
    async readBotAgentChoices(...args) {
      calls.push(['read', ...args]);
      return { agents: ['codex', 'pi'], unavailable: ['codex'], defaultAgent: 'codex' };
    },
    async createBot(input) {
      calls.push(['create', input]);
      return { bot };
    }
  };
  const service = { getHostSnapshot: id => host(id), rpcFor(id) { assert.equal(id, 'b'); return rpc; } };
  const sheet = Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private form'), {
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
});

test('opening, choosing a computer and cancelling never write; only a valid submission writes once to that computer', async () => {
  const hosts = [computer('a', 2), computer('b', 2)], writes = [], opened = [], calls = [];
  const service = { getHostSnapshot: id => host(id) };
  const root = Object.assign(component(page, '  private entry()', '  @Builder\n  private createSheet'), {
    service, active: true, acrossHosts: () => true, hasHomeRows: () => true, homeHosts: hosts,
    searchInput: { stopEditing() {} }, onCreateGroup: id => opened.push(id)
  });
  const menu = root.creationMenu();
  assert.deepEqual(menu.map(i => i.value), ['app.string.bot_create_new', 'app.string.bot_create_group']);
  menu[1].action();
  assert.equal(root.createKind, 'group');
  assert.deepEqual(opened, []);
  root.createOpen = false;
  root.homeHosts = [hosts[1]];
  root.startCreate('group');
  assert.deepEqual(opened, ['b']);
  root.homeHosts = hosts;
  menu[0].action();
  assert.equal(root.createKind, 'bot');
  const receipt = Promise.withResolvers(), slow = Promise.withResolvers();
  const make = () => Object.assign(component(form, '  aboutToAppear()', '  @Builder\n  private form'), {
    service, hosts, request: 0, kind: 'bot', avatar: '', name: '', description: '',
    readAgents: async target => target.hostId === 'a' ? slow.promise :
      { agents: ['bad', 'other'], unavailable: ['bad'], defaultAgent: 'bad' },
    onSubmit: async (target, input) => { writes.push([target.hostId, input]); return receipt.promise; },
    onCreated: row => calls.push(row)
  });
  const cancelled = make();
  cancelled.aboutToAppear();
  assert.equal(cancelled.selected, undefined);
  await cancelled.choose(hosts[1].creation);
  cancelled.name = 'Cancelled';
  cancelled.aboutToDisappear();
  await cancelled.submit();
  assert.deepEqual(writes, []);
  const sheet = make();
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
  receipt.resolve({ id: 'new', name: 'B' });
  await pending;
  assert.equal(calls[0].hostId, 'b');
  assert.equal(calls[0].bot.id, 'new');
});

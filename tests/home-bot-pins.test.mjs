import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as flush } from 'node:timers/promises';
import test from 'node:test';
import ts from 'typescript';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { HomeBotPins, homeFolded, homePinKey, PINNED_SECTION } from '../entry/src/main/ets/storage/HomeBotPins.ets';
import { homeBotList, InitialGroup } from '../entry/src/main/ets/ui/models/HomeBotList.ets';
import { ReadState } from '../entry/src/main/ets/ui/models/PageRead.ets';
import { preferences, resetPreferences } from './platform/storage.mjs';

const host = (hostId, connectionEpoch = 1) => ({
  profile: { hostId, name: 'Computer ' + hostId }, connectionEpoch, state: ConnectionState.Connected
});
const row = (hostId, id, count = 0, extra = {}) => ({
  key: JSON.stringify([hostId, id]), hostId, hostName: 'Computer ' + hostId,
  bot: { id, name: id, folderWorkspaceId: 'folder', ...extra },
  needsYouCount: count, needsYou: count > 0, workingCount: 0
});
const group = (id, ...members) => ({
  id, name: id, revision: 1, members: members.map(botId => ({ botId, sessionId: 's-' + botId }))
});
const mirror = (hostId, folders = [], groups = []) => ({ hostId, hostName: 'Computer ' + hostId, folders, groups });
const folder = (...ids) => ({ id: 'folder', name: 'Design', folded: true, keys: ids.map(id => 'local/' + id) });
const pins = (keys = [], folded = []) => ({ keys, folded });
const ids = items => items.map(item => item.id);
const readUI = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');

function pageMethods(methods, dependencies = {}) {
  const js = ts.transpileModule('class Page { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Page = Function(...Object.keys(dependencies), js + ';return Page')(...Object.values(dependencies));
  return new Page();
}

test('pin identities include host, kind and id, retaining the original scoped Bot row for navigation', () => {
  const a = 'host/one';
  const b = 'host/two';
  const allKeys = [a, b].flatMap(id => ['bot', 'group', 'folder'].map(kind => homePinKey(id, kind, 'same')));
  assert.equal(new Set(allKeys).size, 6);
  assert.equal(allKeys[0], JSON.stringify([a, 'bot', 'same']));
  const rows = [row(a, 'same', 2), row(b, 'same', 5)];
  const groups = [a, b].map(id => mirror(id, [], [group('same')]));
  const view = homeBotList(rows, groups, pins([allKeys[0], allKeys[4]]));
  assert.deepEqual(view.pinned.map(item => item.key), [allKeys[0], allKeys[4]]);
  assert.deepEqual(view.ordinary.map(item => item.key), [allKeys[3], allKeys[1]]);
  assert.deepEqual(view.pinned.map(item => item.hostName), ['Computer ' + a, 'Computer ' + b]);
  assert.equal(view.pinned[0].row, rows[0]);
  assert.equal(view.ordinary[0].row.key, '["host/two","same"]');
});

test('only local unambiguous sidebar keys group Bots and groups, malformed optional fields degrade to flat rows', async () => {
  const bots = ['a', 'b', 'c', 'd', 'e', 'f'].map(id => row('a', id));
  let botSidebarFolders;
  const rpc = new RuntimeRpc({ async call(method) {
    assert.equal(method, 'bots.list');
    return { bots: bots.map(r => r.bot), botSidebarFolders };
  } }, {});
  assert.equal((await rpc.listBots()).botSidebarFolders, undefined);
  botSidebarFolders = { folders: true };
  assert.deepEqual((await rpc.listBots()).botSidebarFolders, { folders: [] });
  botSidebarFolders = { folders: [null, { id: 'bad', name: '  ', keys: [] },
    { ...folder('a', 'a', 'd', 'e', 'room'), keys: ['local/a', 'local/a', 'local/d', 'local/e',
      'local/room', 'b', 'runtime:other/c', 'local/remote/f', 0, null] },
    { id: 'other', name: 'Other', keys: ['local/d'] }] };
  const listing = await rpc.listBots();
  assert.equal(listing.bots.length, 6);
  const folders = listing.botSidebarFolders.folders;
  assert.equal(folders.length, 2);
  assert.deepEqual(folders[0].keys, ['local/a', 'local/d', 'local/e', 'local/room', 'b', 'runtime:other/c', 'local/remote/f']);
  const hosts = [mirror('a', folders, [group('e'), group('room')])];
  const result = homeBotList(bots, hosts, pins());
  assert.deepEqual(ids(result.ordinary), ['folder', 'b', 'c', 'd', 'e', 'f', 'e']);
  const opened = homeBotList(bots, hosts, pins(), { query: 'design' });
  assert.deepEqual(ids(opened.ordinary), ['folder', 'a', 'room']);
});

test('folded totals are unique across group rosters, folder members, separate pins and computers', () => {
  const rows = [row('a', 'solo', 7), row('a', 'b', 2), row('a', 'c', 3), row('b', 'b', 11)];
  const hosts = [
    mirror('a', [folder('solo', 'b', 'b', 'room')], [group('room', 'solo', 'b', 'c', 'c'), group('other', 'b', 'c')]),
    mirror('b', [folder('b')])
  ];
  const keys = [homePinKey('a', 'bot', 'solo'), homePinKey('a', 'folder', 'folder'),
    homePinKey('a', 'group', 'other'), homePinKey('b', 'folder', 'folder')];
  const result = homeBotList(rows, hosts, pins(keys));
  assert.deepEqual(result.pinned.map(item => item.needsYouCount), [7, 5, 5, 11]);
  assert.equal(result.pinnedNeeds, 23);
  assert.deepEqual(ids(result.ordinary), ['c']);
  const collapsed = homeBotList(rows, hosts, pins(keys, [PINNED_SECTION]));
  assert.equal(collapsed.pinnedNeeds, 23);
  assert.equal(collapsed.pinnedCount, 4);
  assert.deepEqual(collapsed.pinned, []);
  const expanded = homeBotList(rows, hosts, pins(keys, ['open:' + keys[1]]));
  assert.deepEqual(ids(expanded.pinned), ['solo', 'folder', 'b', 'room', 'other', 'folder']);
  assert.equal(expanded.pinned.filter(item => item.id === 'solo').length, 1);
  assert.equal(expanded.pinned[2].nested, true);
});

test('a full search pierces both folds and the preview cap, and clearing it restores the exact structure', () => {
  const rows = ['solo', 'buried', 'one', 'two', 'three', 'four'].map(id => row('alpha', id));
  rows.push(row('beta', 'outside'));
  const hosts = [mirror('alpha', [folder('buried', 'meeting')], [group('meeting')]), mirror('beta')];
  const state = pins([homePinKey('alpha', 'bot', 'solo'), homePinKey('alpha', 'folder', 'folder')], [PINNED_SECTION]);
  const original = structuredClone([rows, hosts, state]);
  const show = query => homeBotList(rows, hosts, state, { preview: true, query });
  const before = show('');
  assert.deepEqual(ids(before.ordinary), ['one', 'two', 'three']);
  assert.deepEqual(before.pinned, []);
  assert.deepEqual(ids(show('  BurIED ').pinned), ['folder', 'buried']);
  assert.deepEqual(ids(show('meeting').pinned), ['folder', 'meeting']);
  assert.deepEqual(ids(show('design').pinned), ['folder', 'buried', 'meeting']);
  assert.deepEqual(ids(show('computer beta').ordinary), ['outside']);
  assert.deepEqual(ids(show('four').ordinary), ['four']);
  assert.equal(show('Design').pinned[0].folded, false);
  assert.deepEqual(show('  '), before);
  assert.deepEqual([rows, hosts, state], original);
  assert.deepEqual(ids(homeBotList(rows, hosts, state).ordinary), ['one', 'two', 'three', 'four', 'outside']);
});

test('grouping precedes the preview cap, while paused and needs-only filters also affect search and totals', () => {
  const rows = [row('a', 'one', 2, { paused: true }), row('a', 'two', 3),
    row('a', 'three'), row('a', 'four'), row('a', 'five')];
  const hosts = [mirror('a', [folder('one', 'two')])];
  assert.deepEqual(ids(homeBotList(rows, hosts, pins(), { preview: true }).ordinary), ['folder', 'three', 'four']);
  const filtered = homeBotList(rows, hosts, pins(), { needsOnly: true, showPaused: false });
  assert.deepEqual(ids(filtered.ordinary), ['folder']);
  assert.equal(filtered.ordinary[0].needsYouCount, 3);
  assert.deepEqual(homeBotList(rows, hosts, pins(), { query: 'one', showPaused: false }).ordinary, []);
});

test('serialized local edits survive restart, desktop fold changes, late reads and offline pins', async t => {
  resetPreferences();
  const open = preferences.getPreferences;
  const saved = await open({}, 'orca-home');
  const offline = homePinKey('offline', 'group', 'room');
  const here = homePinKey('here', 'folder', 'folder');
  const bot = homePinKey('here', 'bot', 'bot');
  await saved.put('orca:homeBotPins:v1', JSON.stringify(pins([offline, offline])));
  const gate = Promise.withResolvers();
  let writing = 0;
  t.mock.method(preferences, 'getPreferences', async (ctx, name) => {
    assert.equal(name, 'orca-home');
    await gate.promise;
    return { ...saved, async put(key, value) {
      assert.equal(++writing, 1);
      await flush();
      await saved.put(key, value);
    }, async flush() { await flush(); writing--; } };
  });
  const store = new HomeBotPins();
  const seen = [];
  const stop = store.observe(state => seen.push(state));
  const loading = store.load({});
  const edits = [store.setPinned(bot, true), store.setPinned(here, true), store.setFolded(here, false),
    store.setFolded(PINNED_SECTION, true), store.setPinned(bot, false)];
  gate.resolve();
  await Promise.all([loading, ...edits]);
  stop();
  const state = await new HomeBotPins().load({});
  assert.deepEqual(state.keys, [here, offline]);
  assert.deepEqual(state, seen.at(-1));
  assert.equal(homeFolded(state, PINNED_SECTION), true);
  assert.equal(homeFolded(state, here, true), false);
  assert.equal(homeFolded(state, here, false), false);
  assert.equal(homeFolded(state, 'untouched', true), true);
  assert.equal(homeFolded(state, 'untouched', false), false);
  await store.setFolded(here, true);
  await store.setFolded(PINNED_SECTION, false);
  const next = await new HomeBotPins().load({});
  assert.equal(homeFolded(next, here, false), true);
  assert.equal(homeFolded(next, PINNED_SECTION), false);
  assert.deepEqual(next.keys, [here, offline]);
  assert.deepEqual(seen.at(-1), state);
});

test('unreadable preferences never overwrite offline pins and a failed write does not poison the queue', async t => {
  resetPreferences();
  const saved = await preferences.getPreferences({}, 'orca-home');
  const offline = homePinKey('offline', 'bot', 'a');
  const current = homePinKey('here', 'group', 'b');
  await saved.put('orca:homeBotPins:v1', JSON.stringify(pins([offline])));
  let reads = 0, writes = 0;
  t.mock.method(preferences, 'getPreferences', async () => {
    if (++reads === 1) throw new Error('read unavailable');
    return { ...saved, async put(key, value) {
      if (++writes === 1) throw new Error('write unavailable');
      await saved.put(key, value);
    }};
  });
  const store = new HomeBotPins();
  await assert.rejects(store.load({}), /read unavailable/);
  await assert.rejects(store.setPinned(current, true));
  assert.equal(writes, 0);
  assert.deepEqual((await store.load({})).keys, [offline]);
  const failed = store.setPinned(offline, false);
  const next = store.setPinned(current, true);
  await assert.rejects(failed, /write unavailable/);
  await next;
  assert.deepEqual((await new HomeBotPins().load({})).keys, [current, offline]);
});

test('group reads are explicit and per host, and neither an error nor a slow reply blocks Bots', async () => {
  const calls = [];
  const pending = Promise.withResolvers();
  const client = { rpcFor(id) { return new RuntimeRpc({ async call(method) {
    calls.push([id, method]);
    if (method === 'bots.list') return { bots: [{ id: 'bot', name: 'Bot' }], botSidebarFolders: { folders: [folder('bot')] } };
    if (method === 'bots.groups.list') {
      if (id === 'old') throw new Error('method unavailable');
      return pending.promise;
    }
    throw new Error('unexpected ' + method);
  } }, {}); } };
  const snapshots = [host('old'), host('new')];
  let rows, hosts;
  const catalog = new HomeBots(client, (bots, info) => { rows = bots; hosts = info; });
  catalog.sync(snapshots);
  await flush();
  assert.deepEqual(calls, [['old', 'bots.list'], ['new', 'bots.list']]);
  catalog.sync(snapshots, false, false, true);
  await flush();
  assert.deepEqual(calls.slice(2), [['old', 'bots.groups.list'], ['new', 'bots.groups.list']]);
  assert.deepEqual(rows.map(r => r.hostId), ['old', 'new']);
  assert.equal(hosts[0].folders[0].id, 'folder');
  assert.deepEqual(hosts.map(info => info.groups), [[], []]);
  pending.resolve({ groups: [group('room')] });
  await flush();
  assert.deepEqual(hosts.map(info => ids(info.groups)), [[], ['room']]);
  assert.equal((await catalog.listingFor('new')).bots[0].id, 'bot');
  assert.equal(calls.length, 4);
});

test('late group, Bot and live responses cannot repopulate a refreshed or disconnected catalog', async () => {
  const botReads = [], groupReads = [], liveReads = [];
  function defer(queue) {
    const read = Promise.withResolvers();
    queue.push(read);
    return read.promise;
  }
  const rpc = { listBots: () => defer(botReads), groups: { list: () => defer(groupReads) },
    status: async () => ({ capabilities: [BOTS_MOBILE] }), readBotChatTree: () => defer(liveReads) };
  let rows, hosts;
  const catalog = new HomeBots({ rpcFor: () => rpc }, (bots, info) => { rows = bots; hosts = info; });
  const sync = (epoch, force = false) => catalog.sync([host('a', epoch)], force, true, true);
  sync(1);
  const stale = catalog.listingFor('a');
  sync(2);
  botReads[1].resolve({ bots: [{ id: 'bot', name: 'Old' }] });
  await flush();
  assert.equal(liveReads.length, 1);
  sync(2, true);
  groupReads[2].resolve([group('fresh')]);
  botReads[2].resolve({ bots: [{ id: 'bot', name: 'New' }] });
  await flush();
  botReads[0].resolve({ bots: [{ id: 'late', name: 'Late' }] });
  await assert.rejects(stale, error => error.code === 'disconnected');
  groupReads[0].resolve([group('late')]);
  groupReads[1].resolve([group('superseded')]);
  liveReads[0].resolve({ chats: [{ working: true }] });
  await flush();
  assert.deepEqual(rows.map(r => r.bot.name), ['New']);
  assert.equal(rows[0].liveState, undefined);
  assert.deepEqual(ids(hosts[0].groups), ['fresh']);
  sync(3);
  catalog.sync([]);
  botReads[3].resolve({ bots: [{ id: 'late', name: 'Late' }] });
  groupReads[3].resolve([group('late')]);
  liveReads[1].resolve({ chats: [] });
  await flush();
  assert.deepEqual([rows, hosts], [[], []]);
});

test('the group route picks its exact initial id once, even across refresh and back to the list', async () => {
  const source = readUI('BotGroupsPage');
  const method = source.slice(source.indexOf('  private roomKey()'), source.indexOf('  private saveDraft(')) +
    source.slice(source.indexOf('  private async load('), source.indexOf('  private beginEdit('));
  const chosen = [];
  let groups = [group('similar')];
  const page = Object.assign(pageMethods(method), { online: true, alive: true, request: 0, initialGroupId: 'target',
    initialGroup: new InitialGroup(), rpc: () => ({ list: async () => groups }), pick: g => chosen.push(g.id) });
  await page.load();
  assert.deepEqual(chosen, []);
  groups = [group('similar'), group('target')];
  await page.load();
  await page.load();
  assert.deepEqual(chosen, ['target']);
  page.initialGroupId = '';
  page.initialGroup = new InitialGroup();
  await page.load();
  assert.deepEqual(chosen, ['target']);
});

test('the root disclosure switches by host before expanding, even with the same Bot id and an active search', async () => {
  const source = readUI('BotConversationsPage');
  const methods = source.slice(source.indexOf('  private loadBots('), source.indexOf('  private loadChats(')) +
    source.slice(source.indexOf('  private expandBot('), source.indexOf('  private selectBot('));
  const calls = [];
  const target = row('two', 'same');
  const page = Object.assign(pageMethods(methods, { ConnectionState, ReadState }), {
    service: { getHostSnapshot: host, rpcFor: () => ({}) },
    catalog: { listingFor: async id => {
      calls.push(['list', id]);
      return { bots: [target.bot], capabilities: [] };
    } },
    botRead: { ensure: async (_id, _kind, _epoch, _all, _force, read, apply) => apply(await read()) },
    botStatus: { phase: 'ready' }, searchInput: { stopEditing() {} },
    resetSearch() {}, acrossHosts: () => true, botId: 'same', hostId: 'one', query: 'same',
    onSwitchHost: profile => calls.push(['switch', profile.hostId]),
    loadChats() { calls.push(['chats', this.hostId, this.botId]); }
  });
  page.expandBot(target.bot, target);
  assert.deepEqual(calls, [['switch', 'two']]);
  page.hostId = 'two';
  page.botId = '';
  page.chatRead = { cancel() {} };
  page.resetAction = () => {};
  page.loadBots(false);
  await flush();
  assert.deepEqual(calls, [['switch', 'two'], ['list', 'two'], ['chats', 'two', 'same']]);
  assert.equal(page.pendingExpand, undefined);
  assert.equal(page.query, 'same');
});

test('Feed observes pins without a menu while Bots retains its menu, search and host-aware callbacks', () => {
  const feed = readUI('HomePage'), root = readUI('BotConversationsPage'), list = readUI('HomeBotList');
  const strip = readUI('HomeBotStrip');
  assert.match(feed, /HomeBotStrip\(\{/);
  assert.match(feed, /watchHomePins\(/);
  assert.doesNotMatch(feed + strip, /homePinMenu|HomeBotList\(\{|home_view_all_bots|InlineSearchField/);
  assert.doesNotMatch(strip, /LongPress|bindContextMenu/);
  assert.match(root, /HomeBotList\(\{/);
  assert.match(root, /InlineSearchField\(/);
  for (const page of [feed, root]) {
    assert.match(page, /onGroupOpen\?: \(hostId: string, groupId: string\) => void/);
  }
  for (const page of [root, list, readUI('BotGroupsPage')]) {
    assert.match(page, /\.bindContextMenu\(homePinMenu\(/);
  }
  assert.match(root, /onHomeBotOpen\?: \(row: HomeBotRow\) => void/);
  assert.match(root, /item\.hostId === this\.hostId && item\.id === this\.botId/);
  const strings = locale => new Map(JSON.parse(readFileSync(new URL(
    '../entry/src/main/resources/' + locale + '/element/string.json', import.meta.url), 'utf8')).string.map(s => [s.name, s.value]));
  const zh = strings('base'), en = strings('en_US');
  assert.equal(zh.get('nav_usage_full'), '用量');
  assert.equal(en.get('nav_activity'), 'Feed');
  assert.equal(en.get('nav_activity_feed'), 'Activity');
  for (const [, key] of (feed + root + list).matchAll(/app\.string\.(home_\w+)/g)) {
    assert.ok(zh.has(key) && en.has(key), key);
    assert.deepEqual(zh.get(key).match(/%[ds]/g), en.get(key).match(/%[ds]/g), key);
  }
});

test('group portraits retain missing members and never borrow a namesake across computers', () => {
  const room = group('room', 'one', 'missing');
  room.remoteMembers = [{ botId: 'one', name: 'Alice', environmentId: 'other' }];
  const rows = [row('a', 'one', 0, { name: 'Alice', avatar: 'upload:A' }),
    row('b', 'one', 0, { name: 'Alice', avatar: 'upload:B' }), row('b', 'missing')];
  const portraits = () => homeBotList(rows, [mirror('a', [], [room]), mirror('b', [], [room])], pins())
    .ordinary.filter(item => item.kind === 'group').map(item => item.portrait);
  const [a, b] = portraits();
  assert.deepEqual(a.members.map(bot => bot.avatar), ['upload:A', undefined, undefined]);
  assert.deepEqual(a.members.map(bot => bot.name), ['Alice', '?', 'Alice']);
  assert.equal(b.members[0].avatar, 'upload:B');
  assert.notEqual(a.version, b.version);
  for (const change of [() => rows[0].bot.name = 'Renamed', () => rows[0].bot.avatar = 'upload:C',
    () => room.revision++, () => room.members[0].sessionId = 'replaced', () => room.remoteMembers[0].botId = 'new']) {
    const previous = portraits()[0].version;
    change();
    assert.notEqual(portraits()[0].version, previous);
  }
  const list = readUI('HomeBotList');
  assert.match(list, /item\.portrait\?\.version/);
  assert.match(list, /BotGroupFaces\([\s\S]*faceSize: 40/);
  assert.match(list, /bg_member_count[\s\S]*ui_chevron_right[\s\S]*this\.onGroupOpen\?\.\(item\.hostId, item\.id\)/);
});

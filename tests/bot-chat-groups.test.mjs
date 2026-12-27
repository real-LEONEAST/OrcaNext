import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { groupBotChats, botChatGroupKey } from '../entry/src/main/ets/ui/models/BotChatGroups.ets';
import { BotSearchCatalog } from '../entry/src/main/ets/ui/models/BotSearch.ets';
import { homeBotList } from '../entry/src/main/ets/ui/models/HomeBotList.ets';
import { homePinKey, PINNED_SECTION } from '../entry/src/main/ets/storage/HomeBotPins.ets';

const source = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const rows = source('ui/BotChatRows');
const bots = source('ui/BotConversationsPage');
const index = source('pages/Index');
const bot = { id: 'b', name: 'Tester', agent: 'test', folderWorkspaceId: 'folder' };
const run = (chatId, extra = {}) => ({ chatId, title: 'Nightly checks', origin: 'automation', originLabel: 'Nightly',
  foldableRunOf: 'checks', lastActiveAt: 100, closed: false, live: 'idle', running: [], ...extra });

function handlers(code, names, deps) {
  const methods = names.map(name => {
    const match = code.match(new RegExp('^  private ' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  });
  const js = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(deps), js + '\nreturn new Page()')(...Object.values(deps));
}

test('chatTree keeps chat ids, flags and origin, excluding terminal-only targets without writing read state', async () => {
  const tree = [
    run('working', { live: 'replying', foldableRunOf: undefined }),
    run('waiting', { running: [{ state: 'needs-you' }], foldableRunOf: undefined }),
    run('new', { liveSessionId: 'live', lastActiveAt: 300 }),
    run('earlier', { unread: true }),
    run('terminal', { run: { automationId: 'checks', runId: 'run' } })
  ];
  const original = structuredClone(tree);
  const chats = await readBotConversations({ readBotChatTree: async id => {
    assert.equal(id, bot.id);
    return { chats: tree };
  } }, bot, true);
  const groups = groupBotChats(chats);
  assert.deepEqual(groups.map(g => g.chats.map(c => c.id)), [['working'], ['waiting'], ['new', 'earlier']]);
  assert.ok(groups[0].working && groups[1].needsYou && groups[2].unread);
  assert.equal(groups[2].latest.originLabel, 'Nightly');
  assert.equal(groups[2].latest.lastActiveAt, 300);
  assert.equal(groups[2].latest.liveSessionId, 'live');
  assert.equal(groups[2].latest.worktreeId, 'folder');
  assert.deepEqual(tree, original);
  const legacy = [{ id: 'a', title: 'Nightly checks' }, { id: 'b', title: 'Nightly checks' }];
  assert.equal(groupBotChats(await readBotConversations({
    listBotConversations: async () => ({ chats: legacy })
  }, bot, false)).length, 2);
});

test('the two badge sources survive tree projection and a refreshed sibling keeps its folded group marked', async () => {
  const turnDone = { paneKey: chatPaneKey('live'), at: 40 };
  const tree = [run('one', { liveSessionId: 'live', unread: true, unseen: false, turnDone }),
    run('two', { unread: false, unseen: true })];
  const project = () => readBotConversations({ readBotChatTree: async () => ({ chats: tree }) }, bot, true);
  const [one, two] = await project();
  assert.deepEqual([one.activityUnread, one.unseen, one.turnDone, one.unread], [true, false, turnDone, true]);
  assert.deepEqual([two.activityUnread, two.unseen, two.unread], [false, true, true]);
  const status = rows.slice(rows.indexOf('function chatMembers'), rows.indexOf('@Builder'));
  const js = ts.transpileModule(status, { compilerOptions: { module: ts.ModuleKind.CommonJS } }).outputText;
  const label = Function('exports', 'localized', '$r', js + ';return chatStatusLabel')({}, x => x, x => x);
  const group = () => project().then(chats => groupBotChats(chats)[0]);
  assert.match(label(await group()), /read_state_unread.*read_state_unseen/);
  tree[0].unread = false;
  const remaining = await group();
  assert.equal(remaining.unread, true);
  assert.match(label(remaining), /read_state_unseen/);
  assert.doesNotMatch(label(remaining), /read_state_unread/);
  tree[1].unseen = false;
  assert.equal((await group()).unread, false);
  assert.equal(label(await group()), '');
});

test('only consecutive host-certified runs with the same automation and closed state can fold', async () => {
  const tree = [run('a'), run('b', { title: 'Renamed', lastActiveAt: 400, unseen: true }),
    run('other', { foldableRunOf: 'other' }), run('side', { origin: 'side' }), run('home', { origin: 'home' }),
    run('uncertified', { foldableRunOf: undefined, automationId: 'checks' }), run('empty', { foldableRunOf: ' ' }),
    run('single'), run('closed', { closed: true }), run('last', { closed: true })];
  const chats = await readBotConversations({ readBotChatTree: async () => ({ chats: tree }) }, bot, true);
  const groups = groupBotChats(chats);
  assert.deepEqual(groups.map(g => g.chats.map(c => c.id)), [
    ['a', 'b'], ['other'], ['side'], ['home'], ['uncertified'], ['empty'], ['single'], ['closed', 'last']
  ]);
  assert.equal(groups[0].latest.id, 'b');
  assert.equal(groups[0].unread, true);
  assert.deepEqual(groups.flatMap(g => g.chats), chats);
  assert.deepEqual(groupBotChats([]), []);
});

test('a summary bubbles up all status flags and toggles locally, scoped to the host, bot and consecutive block', async () => {
  const tree = [run('first', { runningTotal: 3 }), run('decision', { live: 'needs-you' }),
    run('old', { unread: true }), run('interruption', { origin: 'side' }), run('a'), run('b')];
  const chats = await readBotConversations({ readBotChatTree: async () => ({ chats: tree }) }, bot, true);
  const original = structuredClone(chats);
  const [group, , other] = groupBotChats(chats);
  assert.ok(group.working && group.needsYou && group.unread);
  const view = Object.assign(handlers(rows, ['isOpen', 'toggle'], { botChatGroupKey }),
    { hostId: 'h', bot, expanded: [] });
  assert.equal(view.isOpen(group), false);
  view.toggle(group);
  assert.ok(view.isOpen(group));
  assert.equal(view.isOpen(other), false);
  view.hostId = 'other';
  assert.equal(view.isOpen(group), false);
  view.hostId = 'h';
  view.bot = { id: 'other' };
  assert.equal(view.isOpen(group), false);
  view.bot = bot;
  const refreshed = groupBotChats([{ ...chats[0], id: 'next' }, ...chats])[0];
  assert.ok(view.isOpen(refreshed));
  view.toggle(refreshed);
  assert.equal(view.isOpen(group), false);
  assert.deepEqual(chats, original);
  assert.doesNotMatch(rows, /markRead|markSeen|rpcFor|onOpen/);
  assert.match(rows, /group\.chats\.length === 1[^]*?this\.isOpen\(group\)[^]*?ForEach\(group\.chats[^]*?this\.chatContent\(this\.bot, chat\)/);
});

test('calendar clock and shared run headers cover detail, switcher, Bots and flat search chat rows', () => {
  assert.match(rows, /origin === 'automation'[^]*?app\.media\.ui_calendar_clock/);
  assert.match(rows, /botChatGlyph\(group.latest\)[^]*?if \(!this\.isOpen\(group\)\) \{\s+chatBadges\(group\)\s+}/);
  assert.match(rows, /this\.isOpen\(group\) \? '' : chatStatusLabel\(group\)/);
  assert.equal(index.match(/glyph: botChatGlyph\(item\)/g).length, 2);
  assert.match(bots, /glyph: botChatGlyph\(chat\)/);
  assert.match(index, /chatContent: this\.detailChatRow/);
  assert.match(index, /chatContent: this\.switcherChatRow/);
  assert.match(bots, /chatContent: this\.chatRow/);
  assert.match(index, /onSearchChat: [^]*?this\.showHomeBot\(row, chat\)/);
  const icon = readFileSync(new URL('../entry/src/main/resources/base/media/ui_calendar_clock.svg', import.meta.url), 'utf8');
  assert.match(icon, /viewBox="0 0 24 24"/);
});

test('a search pierces collapsed pinned Bots on two hosts with identical ids and clears without choosing a Bot', async () => {
  const homeRows = ['one', 'two'].map(hostId => ({ key: JSON.stringify([hostId, bot.id]), hostId, hostName: hostId,
    bot, needsYouCount: 0 }));
  const pins = { keys: [homePinKey('two', 'bot', bot.id)], folded: [PINNED_SECTION] };
  const page = Object.assign(handlers(bots, ['readChats', 'syncHomeSearch', 'updateHomeMatches', 'changeQuery', 'resetSearch'],
    { BOTS_MOBILE, readBotConversations }), {
    catalog: { listingFor: async () => ({ capabilities: [BOTS_MOBILE] }) },
    service: { getHostSnapshot: () => ({ connectionEpoch: 1 }),
      rpcFor: id => ({ readBotChatTree: async () => ({ chats: [run(id + '-new'), run(id + '-old',
        { title: 'Only ' + id, originLabel: 'Backup' })] }) }) },
    treeVersions: new Map(), chatRequests: new Map(), nextTree: 0,
    active: true, visible: true, botId: '', homeRows, query: '', searchScope: '', homeSearch: new BotSearchCatalog(),
    searchCatalog: new BotSearchCatalog(), acrossHosts: () => true, listScroller: { scrollTo() {} }, restorePosition() {}
  });
  const view = () => homeBotList(homeRows, [], pins, { query: page.query, chatMatches: page.homeMatches });
  const original = view();
  page.changeQuery('ONLY TWO');
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(view().pinned[0].matchingChats.map(chat => chat.id), ['two-old']);
  assert.deepEqual(view().ordinary, []);
  page.changeQuery('backup');
  assert.deepEqual(view().ordinary[0].matchingChats.map(chat => chat.id), ['one-old']);
  assert.equal(page.botId, '');
  page.changeQuery('');
  assert.deepEqual(view(), original);
  assert.equal(page.botId, '');
});

test('clearing a cross-host search invalidates late replies without expanding a Bot or reading further chats', async () => {
  const catalog = new BotSearchCatalog();
  const late = Promise.withResolvers();
  const reads = [];
  const request = catalog.readRows([{ key: 'alpha' }, { key: 'beta' }], row => row.key, async row => {
    reads.push(row.key);
    return await late.promise;
  }, assert.fail, assert.fail);
  catalog.reset();
  late.resolve([{ id: 'old', title: 'Nightly' }]);
  await request;
  assert.deepEqual(reads, ['alpha']);
  assert.deepEqual(catalog.matchingChats('alpha', 'nightly'), []);
});

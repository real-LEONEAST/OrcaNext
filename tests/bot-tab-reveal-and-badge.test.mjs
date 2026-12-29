import { hostConnectionDisplay } from '../entry/src/main/ets/ui/models/Presentation.ets';
import { verifiedBotChat } from '../entry/src/main/ets/app/ViewedActivity.ets';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { readBotConversations, readBotDirectory, readBotTabsResult } from '../entry/src/main/ets/app/BotConversations.ets';
import { BOTS_ITEMS, BOTS_MOBILE, botFolderWorktreeTarget } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { isPublishedTabSnapshot } from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  botChatTab, botDrawerTabCount, botTabsNeedingYou, isCurrentBotChat, mergeDrawerWebTabs, sameBotTabOwner, sessionBrowserTabs, tabBadgeText
} from '../entry/src/main/ets/ui/models/DrawerTabs.ets';

export const tabBadgeResources = [
  {"key":"bot_tab_count_one","zh":"%d 个标签页","en":"%d tab","placeholders":["%d"]},
  {"key":"bot_tab_needs_you_one","zh":"，其中 %d 个需要你处理","en":", %d needs you","placeholders":["%d"]},
  {"key":"bot_tab_needs_you_other","zh":"，其中 %d 个需要你处理","en":", %d need you","placeholders":["%d"]}
];

const read = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const index = read('pages/Index');
const bot = { id: 'bot', name: 'Bot', folderWorkspaceId: 'f' };
const home = { id: 'home', liveSessionId: 'home', home: true, worktreeId: 'folder:f' };
const side = { id: 'catalog', liveSessionId: 'live', home: false, worktreeId: 'id:folder:f' };
const agent = (sessionId, state = 'idle') => ({
  type: 'agent-session', id: 'tab-' + sessionId, sessionId, chatStatus: { state }
});
const snapshot = (...tabs) => ({
  worktree: 'folder:f', publicationEpoch: 'published', activeTabId: 'tab-home', tabs: [agent('home'), ...tabs]
});
const pane = id => ({ id, type: 'terminal', parentTabId: 'split', agentStatus: { state: 'waiting' } });

test('published Bot counts deduplicate splits and browser listings and never inflate legacy counts with history', () => {
  const web = [{ browserPageId: 'a' }, { browserPageId: 'b' }, { browserPageId: 'a' }];
  const tabs = snapshot(agent('live'), agent('other'), pane('left'), pane('right'),
    ...web.map((page, i) => ({ ...page, type: 'browser', id: 'web' + i })),
    { ...agent('gone'), closed: true }, { ...agent('foreign'), worktreeId: 'folder:other' });
  assert.equal(botDrawerTabCount('f', tabs, web, side), 6);
  assert.equal(botDrawerTabCount('f', undefined, web, side), 3);
  for (const publicationEpoch of ['none', 'none:client-navigation']) {
    const unpublished = { ...tabs, publicationEpoch };
    assert.equal(botDrawerTabCount('f', unpublished, web, side), 3);
    assert.equal(botTabsNeedingYou('f', unpublished), 0);
    assert.equal(botChatTab('f', unpublished, side), undefined);
  }
  assert.equal(tabBadgeText(99), '99');
  assert.equal(tabBadgeText(100), '99+');
});

test('matching prefers a live session, then the catalog id, only among open agent tabs in the Bot folder', () => {
  const tabs = snapshot({ ...agent('live'), closed: true }, { ...agent('live'), type: 'terminal' },
    { ...agent('live'), worktreeId: 'other' }, agent('catalog'));
  assert.equal(botChatTab('f', tabs, side).id, 'tab-catalog');
  tabs.tabs.push(agent('live'));
  assert.equal(botChatTab('id:folder:f', tabs, side).id, 'tab-live');
  assert.equal(botChatTab('different', tabs, side), undefined);
  assert.equal(botChatTab('f', tabs, { ...side, closed: true }), undefined);
});

test('attention count skips the active tab, closed, interrupted, unconfirmed and foreign rows and merges panes', () => {
  const tabs = snapshot(agent('live', 'blocked'), agent('other', 'permission'), agent('running', 'working'),
    { ...agent('closed', 'waiting'), closed: true }, { ...agent('x', 'blocked'), worktreeId: 'other' },
    { ...agent('stopped'), chatStatus: { state: 'waiting', interrupted: true } },
    { ...pane('old'), parentTabId: 'old', agentStatus: { state: 'blocked', restoredUnconfirmed: true } },
    pane('left'), pane('right'));
  tabs.tabs[0].chatStatus.state = 'waiting';
  assert.equal(botTabsNeedingYou('folder:f', tabs), 3);
  tabs.activeTabId = null;
  tabs.tabs[0].isActive = true;
  assert.equal(botTabsNeedingYou('f', tabs), 3);
});

test('directory delivers partial success, keeps the tree error for chat-only callers and survives tab failures', async () => {
  const error = new RpcError('timeout', 'chat tree timeout');
  const tabs = snapshot(agent('live'));
  const rpc = { readBotChatTree: async () => { throw error; }, listTabs: async () => tabs };
  const result = await readBotDirectory(rpc, bot, true);
  assert.equal(result.tabs, tabs);
  assert.equal(result.chatsError, error);
  await assert.rejects(readBotConversations(rpc, bot, true), e => e === error);
  rpc.listTabs = async () => { throw new Error('no tabs'); };
  await assert.rejects(readBotDirectory(rpc, bot, true), e => e === error);
  rpc.readBotChatTree = async () => ({ chats: [{ chatId: 'home', origin: 'home' }] });
  const chats = await readBotDirectory(rpc, bot, true);
  assert.equal(chats.chats[0].id, 'home');
  assert.equal(chats.tabs, undefined);
});

test('Bot RPCs normalize caller targets and reject mismatched receipts without changing history reveal', async () => {
  const calls = [];
  let receipt = { ok: true, sessionId: 'live', workspaceId: 'folder:f' };
  const rpc = new RuntimeRpc({ async call(name, params) { calls.push([name, params]); return receipt; } }, {});
  for (const folder of ['f', 'folder:f', 'id:folder:f']) await rpc.revealBotChat('live', folder);
  for (const target of ['folder:f', 'id:folder:f']) await rpc.activateSessionTab(target, 'existing');
  for (const call of calls.slice(3)) assert.deepEqual(call, ['session.tabs.activate', {
    worktree: 'id:folder:f', tabId: 'existing', navigation: 'caller', notifyClients: false, intent: 'user'
  }]);
  for (const change of [{ workspaceId: 'folder:other' }, { sessionId: 'wrong' }, { ok: undefined }]) {
    receipt = { ok: true, sessionId: 'live', workspaceId: 'folder:f', ...change };
    await assert.rejects(rpc.revealBotChat('live', 'f'), { code: 'protocol' });
  }
  receipt = { ok: false, refusal: { code: 'agent_missing' } };
  await assert.rejects(rpc.revealBotChat('live', 'f'), { code: 'agent_missing' });
});

// Run the actual route replacement, visibility hooks and BotDetail methods without rendering ArkUI.
function slice(text, start, end) {
  const begin = text.indexOf(start);
  const finish = text.indexOf(end, begin + start.length);
  assert.ok(begin >= 0 && finish > begin, start);
  return text.slice(begin, finish);
}
const detail = slice(index, 'struct BotDetail {', '@Entry(');
const row = slice(detail, '  private switcherChatRow(', '  chatSwitcherDrawer(');
const click = slice(row, '.onClick(() => {', '\n      })').split('.onClick(() => {')[1];
const source = [
  slice(index, 'class SessionRoute', 'class HostToolsRoute'),
  slice(index, 'let nextBotPage', '@Component\nstruct BotDetailPage'),
  'class Router {',
  slice(index, '  private destinationVisibility(', '  private destinationFocus('),
  slice(index, '  private pageReturned(', '  private replaceBotChat('),
  slice(index, '  private switchBotChat(', '  private openBotItems('), '}',
  'class Detail {',
  slice(detail, '  aboutToAppear()', '  private publishView('),
  slice(detail, '  private cancelTabRead()', '  private browserUnavailable('),
  slice(detail, '  private syncViewingTab()', '  private showWebTab('),
  slice(detail, '  private tabsAction()', '  private setChatsOpen('),
  '  click(item) {', click, '}', '}'
].join('\n');
const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
const bindings = { hostConnectionDisplay, verifiedBotChat,
  ConnectionState, BOTS_ITEMS, BOTS_MOBILE, readBotDirectory, readBotTabsResult, isPublishedTabSnapshot, botFolderWorktreeTarget,
  botDrawerTabCount, botChatTab, botTabsNeedingYou, isCurrentBotChat, mergeDrawerWebTabs, sameBotTabOwner, sessionBrowserTabs, tabBadgeText,
  $r: key => key.slice('app.string.'.length),
  localizedArgs: (key, count) => (tabBadgeResources.find(entry => entry.key === key)?.en ?? '%d tabs')
    .replace('%d', String(count))
};
const { BotRoute, Router, Detail } = Function(...Object.keys(bindings), js +
  '\nreturn { BotRoute, Router, Detail };')(...Object.values(bindings));

function fixture(initial = snapshot()) {
  const host = { state: ConnectionState.Connected, connectionEpoch: 7 };
  const calls = [];
  const handlers = {
    'status.get': () => ({ capabilities: [BOTS_MOBILE] }),
    'bots.chatTree': () => ({ chats: [home, side].map(chat => ({ ...chat, chatId: chat.id })) }),
    'session.tabs.list': () => initial,
    'agentSession.reveal': ({ sessionId }) => ({ ok: true, sessionId, workspaceId: 'folder:f' }),
    'session.tabs.activate': () => ({})
  };
  const rpc = new RuntimeRpc({ async call(name, params) {
    calls.push([name, params]);
    return handlers[name](params);
  } }, {});
  rpc.browser.listTabs = async () => ({ supported: false, tabs: [] });
  const streams = [];
  rpc.subscribeTabs = (worktree, emit) => {
    const stream = { worktree, emit, closed: false, async unsubscribe() { this.closed = true; } };
    streams.push(stream);
    return stream;
  };
  const current = { name: 'bot-chat', param: new BotRoute('pc', home, { ...bot }) };
  const router = Object.assign(new Router(), {
    topRoute: current.name, navigationRequest: 0, shown: 0, syncVisibleChat() {}, syncHomeBots() {},
    getUIContext: () => ({ getSharedLocalStorage: () => undefined }),
    syncRoute() { this.countRoute = current.param; },
    paths: { size: () => 1, getParamByIndex: () => current.param, replacePath: next => Object.assign(current, next) }
  });
  function mount() {
    const route = current.param;
    const page = Object.assign(new Detail(), {
      route, connectionDisplay: hostConnectionDisplay(), epoch: 0, pushedFrames: 0, streamGeneration: 0, chatsRequest: 0, tabRequest: 0, webTabsRequest: 0, botChats: [], webTabs: [],
      isCurrentRoute: () => current.param === route,
      service: { rpcFor: () => rpc, getHostSnapshot: () => host,
        observeHosts(listener) { page.notify = listener; listener(); return () => {}; } },
      setChat(chat) { this.chat = chat; }, publishView() {}, verifyHome() {},
      catalogChatId() { return ''; }, setChatsOpen() {},
      onSwitchChat(chat) { router.switchBotChat('bot-chat', route, chat); }
    });
    page.aboutToAppear();
    router.destinationVisibility(route, true);
    router.pageReturned();
    return page;
  }
  const tabsCalls = () => calls.filter(([name]) => name.startsWith('session.tabs.') || name === 'agentSession.reveal');
  return { host, current, router, mount, handlers, calls, tabsCalls, streams };
}

test('drawer reveal happens once on the replacement route and raises the live badge before the chat tree settles', async () => {
  const f = fixture();
  const old = f.mount();
  await settle();
  assert.equal(old.tabsAction().badgeText, '1');
  assert.equal(old.tabsAction().label, '1 tab');
  f.calls.length = 0;
  const tree = Promise.withResolvers();
  f.handlers['bots.chatTree'] = () => tree.promise;
  f.handlers['session.tabs.list'] = () => snapshot(agent('live'));
  old.click(side);
  old.click(side);
  assert.equal(f.router.navigationRequest, 1);
  const page = f.mount();
  f.router.pageReturned();
  page.notify();
  await settle();
  assert.deepEqual(f.tabsCalls(), [
    ['agentSession.reveal', { sessionId: 'live', navigation: 'caller' }],
    ['session.tabs.list', { worktree: 'id:folder:f' }]
  ]);
  assert.equal(page.tabsAction().badgeText, '2');
  assert.equal(page.chatsLoading, true);
  page.botChats = [side];
  tree.reject(new Error('timeout'));
  await settle();
  assert.equal(page.chatsLoading, false);
  assert.equal(page.tabsAction().badgeText, '2');
  assert.deepEqual(page.botChats, [side]);
});

test('source chat activates its existing tab once and return and reconnect only refresh the inventory', async () => {
  const f = fixture(snapshot(agent('live')));
  const old = f.mount();
  await settle();
  f.calls.length = 0;
  old.openSourceChat('catalog');
  const page = f.mount();
  await settle();
  assert.deepEqual(f.tabsCalls(), [
    ['session.tabs.activate', { worktree: 'id:folder:f', tabId: 'tab-live', navigation: 'caller',
      notifyClients: false, intent: 'user' }],
    ['session.tabs.list', { worktree: 'id:folder:f' }]
  ]);
  f.calls.length = 0;
  f.handlers['session.tabs.list'] = () => snapshot(agent('live'), agent('more'));
  f.router.destinationVisibility(page.route, false);
  f.router.destinationVisibility(page.route, true);
  f.router.pageReturned();
  f.router.pageReturned();
  await settle();
  assert.equal(page.tabsAction().badgeText, '3');
  f.host.connectionEpoch++;
  page.notify();
  page.notify();
  assert.equal(page.botTabs, undefined);
  await settle();
  assert.deepEqual(f.tabsCalls().map(([name]) => name), ['session.tabs.list', 'session.tabs.list']);
  assert.equal(page.tabsAction().badgeText, '3');
});

test('unsupported browser listing shares the published snapshot without adding closed or foreign pages', async () => {
  const web = { id: 'browser', type: 'browser', browserPageId: 'one' };
  const f = fixture(snapshot(web, { ...web, id: 'closed', browserPageId: 'two', closed: true },
    { ...web, id: 'foreign', browserPageId: 'three', worktreeId: 'folder:other' }));
  const page = f.mount();
  await settle();
  assert.equal(page.tabsAction().badgeText, '2');
  assert.deepEqual(page.webTabs.map(tab => tab.browserPageId), ['one']);
  assert.deepEqual(f.tabsCalls(), [['session.tabs.list', { worktree: 'id:folder:f' }]]);
});

test('direct side chat opens inspect inventory first and unsupported navigation leaves the local route usable', async () => {
  const f = fixture(snapshot(agent('live')));
  f.handlers['session.tabs.activate'] = () => { throw new RpcError('method_not_found', 'legacy'); };
  f.current.param = new BotRoute('pc', side, bot);
  const page = f.mount();
  await settle();
  assert.equal(page.chat, side);
  assert.equal(page.tabsAction().badgeText, '2');
  assert.deepEqual(f.tabsCalls().map(([name]) => name), ['session.tabs.list', 'session.tabs.activate', 'session.tabs.list']);
  for (const restored of [true, false]) {
    f.calls.length = 0;
    f.current.param = new BotRoute('pc', { ...side, closed: !restored }, bot);
    f.current.param.restored = restored;
    f.mount();
    await settle();
    assert.deepEqual(f.tabsCalls().map(([name]) => name), ['session.tabs.list']);
  }
});

test('old reveal and activate receipts never trigger a refresh after host, folder, epoch, session or route changes', async () => {
  for (const existing of [true, false]) {
    for (const change of ['host', 'folder', 'epoch', 'session', 'route', 'request']) {
      const f = fixture(existing ? snapshot(agent('live')) : snapshot());
      const old = f.mount();
      await settle();
      const late = Promise.withResolvers();
      const operation = existing ? 'session.tabs.activate' : 'agentSession.reveal';
      f.handlers[operation] = () => late.promise;
      f.calls.length = 0;
      old.click({ ...side });
      const page = f.mount();
      assert.equal(f.tabsCalls()[0][0], operation);
      if (change === 'host') page.route.hostId = 'another';
      if (change === 'folder') page.route.bot.folderWorkspaceId = 'another';
      if (change === 'epoch') page.epoch++;
      if (change === 'session') page.route.chat.liveSessionId = 'another';
      if (change === 'route') f.current.param = new BotRoute('pc', home, bot);
      if (change === 'request') page.cancelTabRead();
      const latest = snapshot(agent('new'));
      page.botTabs = latest;
      late.resolve({ ok: true, sessionId: 'live', workspaceId: 'folder:f' });
      await settle();
      assert.equal(page.botTabs, latest, change);
      assert.equal(f.tabsCalls().length, 1, change);
    }
  }
});

test('a late list cannot overwrite a newer return refresh, and an unpublished frame keeps the inventory', async () => {
  const f = fixture();
  const page = f.mount();
  await settle();
  const old = Promise.withResolvers();
  f.handlers['session.tabs.list'] = () => old.promise;
  const read = page.loadBotTabs();
  f.router.destinationVisibility(page.route, false);
  f.handlers['session.tabs.list'] = () => snapshot(agent('new'));
  f.router.destinationVisibility(page.route, true);
  f.router.pageReturned();
  await settle();
  old.resolve(snapshot(agent('stale'), agent('stale-2')));
  await read;
  assert.equal(page.botTabs.tabs[1].sessionId, 'new');
  f.handlers['session.tabs.list'] = () => ({ ...snapshot(), publicationEpoch: 'none:client-navigation' });
  await page.loadBotTabs();
  assert.equal(page.botTabs.tabs[1].sessionId, 'new');
  assert.equal(page.tabsAction().badgeText, '2');
});

test('a live source ID resolves its catalog chat and the web drawer normalizes a bare Bot folder', async () => {
  const f = fixture();
  const page = f.mount();
  await settle();
  page.chat = { ...page.chat, worktreeId: 'f' };
  assert.equal(page.browserWorktreeId(), 'id:folder:f');
  page.openSourceChat('live');
  assert.equal(f.current.param.chat.id, side.id);
});

test('Bot pushes win over late lists, reject old or foreign frames and update web fallback through confirmed zero', async () => {
  const f = fixture();
  const page = f.mount();
  await settle();
  const list = Promise.withResolvers();
  f.handlers['session.tabs.list'] = () => list.promise;
  const pending = page.loadBotTabs();
  assert.equal(f.streams.length, 1);
  const { emit, worktree } = f.streams[0];
  assert.equal(worktree, 'id:folder:f');
  const pushed = { ...snapshot(agent('live'), { id: 'page', type: 'browser', browserPageId: 'one' }),
    type: 'updated', snapshotVersion: 4 };
  emit(pushed);
  emit({ ...pushed, tabs: [], snapshotVersion: 3 });
  emit({ ...pushed, tabs: [], publicationEpoch: 'none' });
  emit({ ...pushed, tabs: [], worktree: 'folder:elsewhere' });
  list.resolve({ ...snapshot(), publicationEpoch: 'older' });
  await pending;
  assert.equal(page.tabsAction().badgeText, '3');
  assert.equal(page.route.tabs, page.botTabs);
  assert.deepEqual(page.webTabs.map(row => row.browserPageId), ['one']);
  emit({ ...pushed, type: 'snapshot', tabs: [], publicationEpoch: 'empty:confirmed' });
  assert.equal(page.tabsAction().badgeText, '0');
  assert.deepEqual(page.webTabs, []);
  f.handlers['session.tabs.list'] = () => { throw new RpcError('unknown_method', 'legacy'); };
  await page.loadBotTabs();
  assert.equal(page.tabsAction().badgeText, '1');
});

test('Bot streams close on hide, connection change and leave and ignore detached pushes', async () => {
  const f = fixture();
  const page = f.mount();
  await settle();
  f.router.destinationVisibility(page.route, false);
  assert.equal(f.streams[0].closed, true);
  f.router.destinationVisibility(page.route, true);
  f.router.pageReturned();
  await settle();
  f.host.connectionEpoch++;
  page.notify();
  await settle();
  assert.equal(f.streams.length, 3);
  assert.equal(f.streams[1].closed, true);
  f.streams[0].emit({ type: 'updated', ...snapshot(agent('late')) });
  assert.equal(page.tabsAction().badgeText, '1');
  page.aboutToDisappear();
  assert.equal(f.streams[2].closed, true);
});

test('only the same connection and normalized folder retain a good snapshot across transient failures', async () => {
  for (const change of ['host', 'folder', 'epoch']) {
    const f = fixture(snapshot(agent('live')));
    const page = f.mount();
    await settle();
    const original = page.botTabs;
    f.handlers['session.tabs.list'] = () => { throw new RpcError('timeout', 'temporary'); };
    page.route.bot.folderWorkspaceId = 'id:folder:f';
    await page.loadBotChats(true);
    assert.equal(page.botTabs, original);
    assert.equal(page.tabsAction().badgeText, '2');
    if (change === 'host') page.route.hostId = 'pc-2';
    if (change === 'folder') page.route.bot.folderWorkspaceId = 'another';
    if (change === 'epoch') page.epoch++;
    const pending = page.loadBotTabs();
    assert.equal(page.botTabs, undefined, change);
    await pending;
    assert.equal(page.route.tabs, undefined, change);
  }
});

test('99+ keeps the exact accessible total, with singular and plural attention suffixes', async () => {
  const tabs = snapshot(...Array.from({ length: 100 }, (_, n) => agent('side-' + n)));
  tabs.tabs[0].chatStatus.state = 'waiting';
  const f = fixture(tabs);
  const page = f.mount();
  await settle();
  assert.equal(page.tabsAction().badgeText, '99+');
  assert.equal(page.tabsAction().label, '101 tabs');
  tabs.tabs[1].chatStatus.state = 'blocked';
  assert.equal(page.tabsAction().label, '101 tabs, 1 needs you');
  tabs.tabs[2].chatStatus.state = 'waiting';
  assert.equal(page.tabsAction().label, '101 tabs, 2 need you');
  for (const entry of tabBadgeResources) {
    assert.ok(index.includes("$r('app.string." + entry.key + "')"));
    for (const text of [entry.zh, entry.en]) assert.deepEqual(text.match(/%[ds]/g), entry.placeholders);
  }
});

test('DetailHeader uses compact tabular text, bounded scaling, a flexible frame and a 44 vp touch target', () => {
  const header = read('ui/DetailHeader');
  const button = slice(header, '  quickActionButton(', '  workspaceInfo(');
  assert.match(button, /\.fontSize\(item\.badgeText === '99\+' \? 10 : 11\)/);
  assert.match(button, /\.letterSpacing\(item\.badgeText === '99\+' \? -0\.3 : 0\)/);
  assert.match(button, /\.minFontScale\(1\)\.maxFontScale\(1\)/);
  assert.match(button, /\.fontWeight\(FontWeight\.Bold\)[\s\S]+\.fontFeature\(TABULAR_NUMS_FEATURE\)[\s\S]+\.maxLines\(1\)/);
  assert.match(button, /\.constraintSize\(\{ minWidth: 22 \}\)\.height\(22\)\.padding\(\{ left: 3, right: 3 \}\)/);
  assert.match(button, /\.border\(\{ width: 2, [^\n]+\n\s*\.borderRadius\(5\)/);
  assert.match(button, /\.width\(44\)\.height\(44\)[\s\S]+\.accessibilityText\(item\.label\)/);
  assert.match(header, /Text\(this\.title\)[\s\S]+\.maxLines\(1\)\.textOverflow\(\{ overflow: TextOverflow\.Ellipsis \}\)/);
  assert.match(index, /\.onShown\(\(\) => \{\s+this\.destinationVisibility\(param, true\);\s+this\.pageReturned\(\)/);
});

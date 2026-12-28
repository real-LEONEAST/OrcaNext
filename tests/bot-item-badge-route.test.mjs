import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { sessionIdForPane } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { botDrawerTabCount, botTabsNeedingYou, mergeDrawerWebTabs, tabBadgeText } from '../entry/src/main/ets/ui/models/DrawerTabs.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { BotItemCounts } from '../entry/src/main/ets/app/BotItemCounts.ets';
import { findBotConversation, readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

const read = file => readFileSync(new URL('../entry/src/main/ets/' + file, import.meta.url), 'utf8');
const index = read('pages/Index.ets').replaceAll('\r\n', '\n');
const bot = { id: 'b', name: 'same title', folderWorkspaceId: 'home' };

function fixture(t) {
  const streams = [], requests = [], closed = [], values = [];
  const session = {
    state: ConnectionState.Connected, connectionEpoch: 1,
    subscribe(method, params, unsubscribe, release, emit) {
      streams.push({ method, params, unsubscribe, emit });
      return { async unsubscribe() { closed.push(release('client-request')); } };
    },
    call(method) {
      if (method !== 'bots.list') throw new Error('Unexpected ' + method);
      const request = Promise.withResolvers();
      requests.push(request);
      return request.promise;
    }
  };
  const rpc = new RuntimeRpc(session, {});
  const counts = new BotItemCounts(value => values.push(value));
  t.after(() => counts.stop());
  function start(host = 'host', id = 'b', epoch = 1) {
    session.connectionEpoch = epoch;
    counts.sync(host, id, epoch, rpc);
    return streams.at(-1).emit;
  }
  return { start, counts, rpc, streams, requests, closed, values, last: () => values.at(-1) };
}

test('one live connection updates 0 → 1 → 0 and unsubscribes using the desktop id', async t => {
  const { start, counts, requests, streams, closed, values } = fixture(t);
  const emit = start();
  start();
  assert.equal(streams.length, 1);
  assert.equal(streams[0].method, 'runtime.clientEvents.subscribe');
  assert.deepEqual(streams[0].params, {});
  assert.equal(streams[0].unsubscribe, 'runtime.clientEvents.unsubscribe');
  emit({ type: 'ready', subscriptionId: 'server-1' });
  requests[0].resolve({ needsYou: {}, needsYouAt: 1 });
  await settle();
  emit({ type: 'botsChanged', needsYou: { counts: { b: 1 }, at: 3 } });
  emit({ type: 'botsChanged', needsYou: { counts: { b: 99 }, at: 2 } });
  emit({ type: 'other', needsYou: { counts: { b: 4 }, at: 4 } });
  emit({ type: 'botsChanged', needsYou: { counts: { another: 5 }, at: 5 } });
  counts.stop();
  emit({ type: 'botsChanged', needsYou: { counts: { b: 5 }, at: 6 } });
  assert.deepEqual(values.filter(Boolean).map(v => v.count), [0, 1, 0]);
  assert.equal(requests.length, 2, 'ready during list queues one catch-up read');
  assert.deepEqual(closed, [{ subscriptionId: 'server-1' }]);
});

test('closing before ready consumes the late subscription id without delivering its events', t => {
  const { start, counts, closed, last } = fixture(t);
  const emit = start();
  counts.stop();
  assert.deepEqual(closed, []);
  emit({ type: 'ready', subscriptionId: 'late' });
  assert.deepEqual(closed, [{ subscriptionId: 'late' }]);
  assert.equal(last(), undefined);
});

test('snooze deadlines on both list and stream trigger a reread and stop cancels timers', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { start, requests, last, counts } = fixture(t);
  const emit = start();
  emit({ type: 'ready', subscriptionId: 's' });
  requests[0].resolve({ needsYou: {} });
  await settle();
  requests[1].resolve({ needsYou: {}, needsYouStaleInMs: 650 });
  await settle();
  t.mock.timers.tick(649);
  assert.equal(requests.length, 2);
  t.mock.timers.tick(1);
  requests[2].resolve({ needsYou: { b: 1 } });
  await settle();
  assert.equal(last().count, 1);
  emit({ type: 'botsChanged', needsYou: { counts: {}, staleInMs: 480 } });
  assert.equal(last().count, 0);
  t.mock.timers.tick(480);
  requests[3].resolve({ needsYou: { b: 2 }, needsYouStaleInMs: 140 });
  await settle();
  assert.equal(last().count, 2);
  counts.stop();
  t.mock.timers.tick(60000);
  assert.equal(requests.length, 4);
});

test('last successful count survives network and missing-map failures, until an explicit zero', async t => {
  const { start, requests, counts, last } = fixture(t);
  start();
  requests[0].resolve({ needsYou: { b: 3 } });
  await settle();
  const saved = last();
  assert.ok(saved.updatedAt > 0);
  counts.refresh();
  requests[1].reject(new Error('offline'));
  await settle();
  assert.equal(last(), saved);
  counts.refresh();
  requests[2].resolve({ bots: [bot] });
  await settle();
  assert.equal(last(), saved);
  counts.refresh();
  requests[3].resolve({ needsYou: { b: 0 } });
  await settle();
  assert.equal(last().count, 0);
});

test('a failed drawer refresh cannot postpone an imminent snooze expiry', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 2000 });
  const { start, counts, requests, last } = fixture(t);
  start()({ type: 'ready', subscriptionId: 's' });
  requests[0].resolve({ needsYou: {} });
  await settle();
  requests[1].resolve({ needsYou: {}, needsYouStaleInMs: 700 });
  await settle();
  t.mock.timers.tick(500);
  counts.refresh();
  requests[2].reject(new Error('offline'));
  await settle();
  t.mock.timers.tick(200);
  requests[3].resolve({ needsYou: { b: 1 } });
  await settle();
  assert.equal(last().count, 1);
});

test('host, bot and epoch isolate cached counts and reject stale replies including a list overtaken by a push', async t => {
  const { start, requests, last, counts } = fixture(t);
  const old = start();
  old({ type: 'ready', subscriptionId: 'old' });
  const next = start('host', 'b', 2);
  next({ type: 'ready', subscriptionId: 'new' });
  next({ type: 'botsChanged', needsYou: { counts: { b: 7 }, at: 20 } });
  requests[1].resolve({ needsYou: { b: 4 } });
  requests[0].resolve({ needsYou: { b: 50 }, needsYouAt: 90 });
  old({ type: 'botsChanged', needsYou: { counts: { b: 51 }, at: 91 } });
  await settle();
  const saved = last();
  assert.equal(saved.count, 7);
  counts.refresh();
  start('other', 'b', 2);
  assert.equal(last(), undefined);
  requests[3].resolve({ needsYou: { b: 2 } });
  await settle();
  requests[2].resolve({ needsYou: { b: 83 } });
  await settle();
  assert.equal(last().hostId, 'other');
  assert.equal(last().count, 2);
  start('host', 'c', 2);
  assert.equal(last(), undefined);
  const reads = requests.length;
  start('host', 'b', 2);
  assert.equal(last(), undefined, 'leaving a host retires its unverified snapshot');
  assert.equal(requests.length, reads, 'changing Bot on the same host reuses the watch');
  requests.at(-1).resolve({ needsYou: { b: 1 } });
  await settle();
  assert.equal(last().count, 1);
});

test('missing counts coalesce invalidations and unsupported streams still poll while visible', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { start, requests, last } = fixture(t);
  const emit = start();
  emit({ type: 'botsChanged' });
  emit({ type: 'botsChanged' });
  emit(undefined, new Error('unknown_method'));
  requests[0].resolve({ needsYou: {} });
  await settle();
  assert.equal(requests.length, 2);
  requests[1].resolve({ needsYou: { b: 1 } });
  await settle();
  assert.equal(last().count, 1);
  t.mock.timers.tick(60000);
  assert.equal(requests.length, 3);
});

test('a slow or failed chat tree never gates the count and a failed count never hides chats', async t => {
  const { rpc, start, last, requests, counts } = fixture(t);
  const tree = Promise.withResolvers();
  rpc.readBotChatTree = () => tree.promise;
  const chats = readBotConversations(rpc, bot, true);
  start();
  requests[0].resolve({ needsYou: { b: 2 } });
  await settle();
  assert.equal(last().count, 2);
  tree.reject(new Error('chat tree unavailable'));
  await assert.rejects(chats, /unavailable/);
  counts.refresh();
  requests[1].reject(new Error('no list'));
  rpc.readBotChatTree = async () => ({ chats: [{ chatId: 'home' }] });
  assert.equal((await readBotConversations(rpc, bot, true))[0].id, 'home');
  assert.equal(last().count, 2);
  assert.doesNotMatch(index.slice(index.indexOf('struct BotDetailPage'), index.indexOf('struct Index')), /rpc\.listBots\(/);
});

test('activity and notifications match only a unique host, Bot folder and structured chat or live session', async () => {
  const rpc = {
    listBots: async () => ({ bots: [bot, { ...bot, id: 'other', folderWorkspaceId: 'other' }] }),
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async id => ({ chats: [
      { chatId: id + '-chat', liveSessionId: id + '-live', origin: 'home', title: 'same title' },
      { chatId: 'run', run: {} }
    ] })
  };
  function match(session, hostId = 'h', worktreeId = 'folder:home', current = () => true) {
    return findBotConversation(rpc, 'h', { hostId, worktreeId, paneKey: chatPaneKey(session), title: 'same title' }, current);
  }
  assert.equal((await match('b-chat')).bot.id, 'b');
  assert.equal((await match('b-live', 'h', 'id:folder:home')).chat.id, 'b-chat');
  assert.equal(await match('b-live', 'second'), undefined);
  assert.equal(await match('b-chat', 'h', 'folder:other'), undefined);
  assert.equal(await match('same title'), undefined);
  assert.equal(await match('run'), undefined);
  assert.equal(await match('b-live', 'h', 'folder:home', () => false), undefined);
  rpc.status = async () => ({ capabilities: [] });
  rpc.listBotConversations = async () => ({ chats: [{ id: 'archived', liveSessionId: 'legacy' }] });
  assert.equal((await match('legacy')).chat.id, 'archived');
  rpc.listBots = async () => ({ bots: [bot, { ...bot, id: 'duplicate' }] });
  assert.equal(await match('legacy'), undefined);
});

// Exercise the actual routing handlers without constructing ArkUI components.
function router() {
  const part = (start, end) => index.slice(index.indexOf(start), index.indexOf(end));
  const source = [
    part('class SessionRoute', '@Component\nstruct BotDetailPage'),
    'class Router {',
    part('  private publishBotCounts(', '  private syncHomeBots('),
    part('  private syncRoute(', '  private pageReturned('),
    part('  private openBotItems(', '  private openBotItemChat('),
    part('  private async openAgent(', '  private async markRead('),
    '}'
  ].join('\n');
  const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const bindings = { ConnectionState, findBotConversation, ChatDraft, pairingScope, sessionIdForPane, SessionSelection: class {}, $r: x => x, localized: x => x };
  const Router = Function(...Object.keys(bindings), js + '\nreturn Router;')(...Object.values(bindings));
  const stack = [{ name: 'chat', param: {} }];
  const paths = {
    size: () => stack.length, getAllPathName: () => stack.map(row => row.name), getParamByIndex: i => stack[i].param,
    replacePath: path => stack.splice(-1, 1, path), pushPathByName: (name, param) => stack.push({ name, param }), pop: () => stack.pop()
  };
  const client = {
    listHostSnapshots() { return [this.getHostSnapshot('h')]; },
    chatTails: { localPreview() {} }, getHostSnapshot: hostId => ({ profile: { hostId, publicKeyB64: 'key' }, state: ConnectionState.Connected, connectionEpoch: 1 }),
    rpcFor: () => ({ listBots: async () => ({ bots: [bot] }) })
  };
  const page = Object.assign(new Router(), {
    paths, client, pageVisible: true, interactive: () => true, navigationRequest: 0, reportChrome() {}, notifier() {}, selectHost() {},
    itemCounts: { syncHosts() {} },
    openDetail(name, param) {
      paths.pushPathByName(name, param);
      this.syncRoute();
    }
  });
  return { page, stack };
}

test('openAgent routes a verified notification to the Bot and keeps normal sessions on the session page', async () => {
  const { page, stack } = router();
  const target = { hostId: 'h', worktreeId: 'folder:home', paneKey: chatPaneKey('live') };
  const rpc = {
    listBots: async () => ({ bots: [bot] }), status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async () => ({ chats: [{ chatId: 'c', liveSessionId: 'live', origin: 'home' }] })
  };
  page.client.rpcFor = () => rpc;
  let read;
  page.markRead = (row, time) => { read = [row, time]; };
  await page.openAgent(target, undefined, 42, true);
  assert.equal(stack.at(-1).name, 'bot-chat');
  assert.equal(stack.at(-1).param.chat.id, 'c');
  assert.equal(read, undefined);
  page.botAgentOpened(stack.at(-1).param);
  assert.deepEqual(read, [target, 42]);
  await page.openAgent({ ...target, paneKey: chatPaneKey('unrelated') }, { id: target.worktreeId });
  assert.equal(stack.at(-1).name, 'session');
  rpc.listBots = async () => { throw new Error('no bots'); };
  await page.openAgent(target, { id: target.worktreeId });
  assert.equal(stack.at(-1).name, 'session');
});

test('banner visibility follows actual chat panes, top route, background and lock state', () => {
  const { page, stack } = router();
  let current;
  page.agentFeed = { resumePolling() {}, pausePolling() {}, setVisibleChat: chat => { current = chat; } };
  page.privacyAgreed = page.isForeground = true;
  const session = { hostId: 'h', tree: { id: 'tree' } };
  stack.push({ name: 'session', param: session });
  page.syncRoute();
  assert.equal(current, undefined);
  page.chatVisibility(session, 'first', true);
  page.chatVisibility(session, 'next', true);
  page.chatVisibility(session, 'first', false);
  assert.equal(current.sessionId, 'next', 'old tab unmount cannot clear the new chat');
  page.chatVisibility(session, 'next', false);
  assert.equal(current, undefined, 'terminal and browser are not conversations');
  const route = { hostId: 'other', chat: { id: 'main', liveSessionId: 'live' }, bot };
  stack.push({ name: 'home-bot-chat', param: route });
  page.chatVisibility(route, 'live', true);
  assert.deepEqual(current, { hostId: 'other', sessionId: 'live', conversationId: 'main' });
  page.sheetOpen = true;
  page.syncVisibleChat();
  assert.equal(current, undefined);
  page.sheetOpen = false;
  page.isForeground = false;
  page.foregroundChanged();
  assert.equal(current, undefined);
  page.isForeground = page.locked = true;
  page.foregroundChanged();
  assert.equal(current, undefined);
  page.locked = false;
  stack.push({ name: 'tasks', param: {} });
  page.syncRoute();
  assert.equal(current, undefined);
  stack.pop();
  page.syncVisibleChat();
  assert.equal(current.sessionId, 'live');
});

test('chat and detail share one stream, refresh on return and resubscribe on foreground', async t => {
  const { page, stack } = router();
  const { counts, rpc, requests, streams, closed } = fixture(t);
  page.client.rpcFor = () => rpc;
  page.itemCounts = counts;
  page.isForeground = true;
  page.syncItemCounts();
  assert.equal(streams.length, 1, 'watch starts at the root before opening a chat');
  stack.push({ name: 'bot-chat', param: { bot, hostId: 'h', chat: { id: 'chat' } } });
  page.syncRoute();
  streams[0].emit({ type: 'ready', subscriptionId: 'chat' });
  requests[0].resolve({ needsYou: { b: 1 } });
  await settle();
  page.openBotItems('h', bot);
  assert.equal(streams.length, 1);
  stack.pop();
  page.syncRoute();
  assert.equal(requests.length, 2);
  page.isForeground = false;
  page.syncItemCounts();
  assert.deepEqual(closed, [{ subscriptionId: 'chat' }]);
  page.isForeground = true;
  page.syncItemCounts();
  assert.equal(streams.length, 2);
  assert.equal(requests.length, 3);
});

test('root badges use valid enabled catalog rows and route host-scoped refresh events independently', async () => {
  const { page } = router();
  const hosts = ['h', 'other', 'off'].map(id => page.client.getHostSnapshot(id));
  page.client.listHostSnapshots = () => hosts;
  page.client.rpcFor = id => ({ listBots: async () => ({
    bots: [bot, bot, { id: 'bad', name: ' ' }], botsEnabled: id !== 'off', needsYou: { b: 99 }
  }) });
  page.isForeground = true;
  const catalog = new HomeBots(page.client, rows => page.publishBotCounts(rows));
  page.homeBotCatalog = catalog;
  catalog.setSharedNeedsYou({ h: { b: 2, bad: 8, missing: 7 }, other: { b: 3 }, off: { b: 9 } });
  catalog.sync(hosts);
  await settle();
  assert.equal(page.botsBadgeCount, 5);
  page.openBotItems('h', bot);
  assert.equal(page.needsYouCount(page.countRoute), 2);
  const agents = [];
  page.agentFeed = { refreshHost: id => agents.push(id) };
  const event = { hostId: 'h', epoch: 1, version: 1, chatBotIds: [], agentListChanged: false, catalog: false };
  page.botChanged(event);
  assert.equal(page.itemVersion, 1);
  page.botChanged({ ...event, hostId: 'other', version: 2 });
  page.botChanged({ ...event, epoch: 2, version: 3 });
  page.botChanged({ ...event, itemBotIds: ['another'], version: 4 });
  page.botChanged({ ...event, agentListChanged: true, itemBotIds: [], version: 5 });
  assert.equal(page.itemVersion, 1);
  assert.equal(page.chatRefreshSignal, undefined);
  assert.deepEqual(agents, ['h']);
  page.botChanged({ ...event, itemBotIds: [bot.id], chatBotIds: undefined, version: 6 });
  assert.equal(page.itemVersion, 6);
  assert.equal(page.chatRefreshSignal.version, 6);
  catalog.sync(hosts.slice(1));
  assert.equal(page.botsBadgeCount, 3);
  assert.equal(page.needsYouCount(page.countRoute), 0);
  catalog.setSharedNeedsYou({});
  assert.equal(page.botsBadgeCount, 0);
  catalog.stop();
});

test('route keeps uid, owner, number and question independent of the mail event and an earlier detail', async () => {
  const { page, stack } = router();
  page.openBotItems('h', bot, 38, 'e12');
  assert.equal(stack.at(-1).param.itemNumber, 38);
  stack.push({ name: 'chat', param: {} });
  page.openBotItems('h', bot, 38, 'e12', 'items', 'uid-1', 'b', 'e203');
  const route = stack.at(-1).param;
  assert.equal(route.uid, 'uid-1');
  assert.equal(route.ownerBotId, 'b');
  assert.equal(route.questionId, 'e203');
  assert.equal(route.itemEventId, 'e12');
  await page.openOwnedItem('h', undefined, 'e12', 'uid-2', 'b', 'e204');
  assert.equal(stack.at(-1).param.uid, 'uid-2');
  assert.equal(stack.at(-1).param.questionId, 'e204');
  assert.match(index, /this\.onItems\(this\.route!\.bot, itemNumber, itemEventId, 'items', uid, ownerBotId, questionId\)/);
  assert.match(read('ui/SessionDetailPage.ets'), /onOpenItem: this\.onOpenItem/);
});

test('an ordinary chat can open a change only for a verified owner on the same connection and source page', async () => {
  const { page, stack } = router();
  const source = stack[0];
  const open = owner => page.openOwnedItem('h', 27, undefined, 'item-A', owner);
  await open(undefined);
  await open('unknown');
  assert.deepEqual(stack, [source]);
  const pending = Promise.withResolvers();
  page.client.rpcFor = () => ({ listBots: () => pending.promise });
  const stale = open(bot.id);
  page.client.getHostSnapshot = () => ({ state: ConnectionState.Connected, connectionEpoch: 2 });
  pending.resolve({ bots: [bot] });
  await stale;
  assert.deepEqual(stack, [source]);
  const leaving = open(bot.id);
  stack.push({ name: 'another-chat', param: {} });
  await leaving;
  assert.equal(stack.at(-1).name, 'another-chat');
  stack.pop();
  await open(bot.id);
  assert.equal(stack.at(-1).name, 'bot-items');
  assert.equal(stack.at(-1).param.uid, 'item-A');
  assert.equal(stack.at(-1).param.ownerBotId, bot.id);
  assert.equal(stack.at(-1).param.itemEventId, '');
  stack.pop();
  assert.deepEqual(stack, [source]);
});

test('the clipboard dot and segment badge disappear at zero without replacing the combined tab counter', () => {
  const header = read('ui/DetailHeader.ets');
  const segment = read('ui/primitives/SegmentedControl.ets');
  assert.match(header, /Stack\(\{ alignContent: Alignment\.TopEnd \}\)[\s\S]*?UiIcon[\s\S]*?if \(\(item\.badgeCount \?\? 0\) > 0\)[\s\S]*?tone: 'question'/);
  assert.match(header, /item\.badgeText \?\? ''\) \+ ':' \+ \(item\.badgeCount/);
  assert.match(segment, /if \(\(option\.badgeCount \?\? 0\) > 0\)[\s\S]*?UnreadDotBadge/);
  assert.match(segment, /=> option\.value .*option\.badgeCount/);
  assert.match(index, /ui_clipboard_list'\),\s+badgeCount: this\.needsYouCount/);
  const quick = index.slice(index.indexOf('  private headerQuickActions('), index.indexOf('  private setChatsOpen('));
  assert.match(quick, /const count = botDrawerTabCount\([^]*?bot_tab_count'\), count\)[^]*?badgeText: tabBadgeText\(count\)/);
  assert.match(index, /quickActions: this\.headerQuickActions\(\), tabAction: this\.tabsAction\(\)/);
  assert.doesNotMatch(quick, /botChats\.length|count = this\.needsYouCount/);
  assert.match(quick, /badgeText:[^]*?this\.setChatsOpen\(true\)/);
  assert.match(index, /if \(!this.itemDetail\) \{\s*DetailHeader\([^]*?this.botSegmentBar\(\)/);
  assert.match(index, /onBackPressed\(\(\) => \{[^]*?param.detailBack\(\)/);
  const segments = index.slice(index.indexOf('  private botSegmentOptions('), index.indexOf('  @Builder\n  botSettingsSheet'));
  const code = ts.transpileModule('class Segments { ' + segments + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const page = Function('localized', '$r', 'botItemsLabel', code + 'return new Segments()')(String, String, String);
  for (const [needsYouCount, itemCount, pending, expected] of [[3, -1, 1, 3], [0, -1, 1, 1], [2, 1, 1, 2], [2, 0, 0, 0]]) {
    Object.assign(page, { needsYouCount, itemCount, asks: Array(pending) });
    const items = page.botSegmentOptions().find(option => option.value === 'items');
    assert.equal(items.badgeCount, expected);
    assert.equal(items.accessibilityLabel, String(expected));
  }
  assert.match(index, /if \(this\.needsYouCount > 0\) \{\s+UnreadDotBadge/);
});

test('the drawer badge reflects the current chat and deduplicated web pages, never closed Bot history', () => {
  const method = index.slice(index.indexOf('  private headerQuickActions('), index.indexOf('  private setChatsOpen('));
  const js = ts.transpileModule('class Header { ' + method + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { botDrawerTabCount, botTabsNeedingYou, tabBadgeText, botItemsLabel: String, localizedArgs: (_, count) => String(count), $r: id => id };
  const header = Function(...Object.keys(deps), js + '\nreturn new Header()')(...Object.values(deps));
  const page = { browserPageId: 'web', index: 0 };
  Object.assign(header, { supportsItems: true, chat: { id: 'current' }, needsYouCount: 11, route: { bot: { folderWorkspaceId: 'w' } },
    botChats: [{ id: 'old', closed: true }], webTabs: mergeDrawerWebTabs([page, page]) });
  assert.equal(header.headerQuickActions()[0].badgeCount, 11);
  assert.equal(header.headerQuickActions().length, 1);
  assert.equal(header.tabsAction().badgeText, '2');
  header.webTabs = [];
  assert.equal(header.tabsAction().badgeText, '1');
  header.botTabs = { worktree: 'folder:w', publicationEpoch: 'live', tabs: [
    { id: 'left', type: 'terminal', parentTabId: 'split' }, { id: 'right', type: 'terminal', parentTabId: 'split' },
    { id: 'other', worktreeId: 'folder:other' }, { id: 'closed', closed: true },
    ...Array.from({ length: 99 }, (_, i) => ({ id: 'tab-' + i, type: 'agent-session' }))
  ] };
  assert.equal(header.tabsAction().label, '100');
  assert.equal(header.tabsAction().badgeText, '99+');
});

test('owner.comment keeps the original request and forwards skipped question indices', async () => {
  const calls = [];
  const rpc = new RuntimeRpc({ call: async (method, params) => calls.push([method, JSON.stringify(params)]) }, {});
  const params = rpc.prepareBotItemComment('uid', 'answer', false, 'e204');
  params.skipped = [0, 2];
  await rpc.commentOnBotItem(params);
  assert.equal(calls[0][0], 'bots.items.owner.comment');
  assert.deepEqual(JSON.parse(calls[0][1]), { item: 'uid', text: 'answer', questionId: 'e204', skipped: [0, 2] });
});

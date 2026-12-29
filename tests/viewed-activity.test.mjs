import { botChatAsks } from '../entry/src/main/ets/app/BotConversations.ets';
import { CHAT_STATUS_FEED } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as settle } from 'node:timers/promises';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import {
  affectsBot, ReadChanges, verifiedBotChat, ViewedActivity, ViewedPane
} from '../entry/src/main/ets/app/ViewedActivity.ets';
import { readBotConversations, readBotDirectory } from '../entry/src/main/ets/app/BotConversations.ets';
import { agentActivityRows, chatPaneKey, sessionIdForPane } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE, botFolderWorktreeTarget } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { sessionTabForPane, viewedTabPane } from '../entry/src/main/ets/ui/models/ChatActions.ets';
import { publishedTab } from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import { BotSearchCatalog } from '../entry/src/main/ets/ui/models/BotSearch.ets';

const source = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const index = source('pages/Index');
const botDetail = index.slice(index.indexOf('struct BotDetail {'), index.indexOf('struct Index {'));
const session = source('ui/SessionDetailPage');
const catalog = source('ui/BotConversationsPage');
const bot = { id: 'bot', folderWorkspaceId: 'w' };
const live = 'live';
const paneKey = chatPaneKey(live);
const done = { paneKey, at: 100 };
const chat = { id: 'original', liveSessionId: live, home: true, worktreeId: 'w', turnDone: done };
const tab = { id: 'tab', type: 'agent-session', sessionId: live, unread: true, unreadAt: 100 };
const connected = ConnectionState.Connected;
const row = (time = 100, fields = {}) => ({ hostId: 'a', worktreeId: 'folder:w', paneKey, time,
  unread: true, paneUnread: true, ...fields });

function component(text, names, fields, bindings = {}, prefix = '') {
  const methods = names.map(name => {
    const found = text.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(found, name);
    return found[0];
  });
  const js = ts.transpileModule(prefix + '\nclass Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { ConnectionState, ViewedPane, verifiedBotChat, affectsBot, BOTS_MOBILE, readBotConversations, readBotDirectory,
    botFolderWorktreeTarget, sessionIdForPane, sessionTabForPane, viewedTabPane, publishedTab,
    localized: x => x, $r: x => x, ...bindings };
  return Object.assign(Function(...Object.keys(deps), js + ';return new Page()')(...Object.values(deps)), fields);
}

function ready(view, contentVersion = 1, atTail = true, extra = {}) {
  view.tail({ sessionId: view.sessionId, connectionEpoch: view.epoch, contentVersion, atTail, ...extra });
  return view;
}

function conversation(fields = {}, hostId = 'a', epoch = 1) {
  const view = new ViewedPane(hostId, epoch, 'folder:w', live);
  view.bot = bot;
  view.chat = verifiedBotChat(bot, chat, [{ ...chat, ...fields }]);
  view.visible = true;
  return view;
}

function fixture(overrides = {}) {
  const controller = new ViewedActivity();
  const reads = [], seen = [], failures = [];
  const actions = {
    read: async target => { reads.push(target); return true; },
    seen: async ids => { seen.push(ids); return true; },
    failed: () => failures.push('unconfirmed'), ...overrides
  };
  function sync(view, rows = [], interactive = true, epoch = view.epoch, hint) {
    controller.sync(view, epoch, interactive, rows, hint, actions);
  }
  return { controller, sync, reads, seen, failures };
}

test('independent unread, unseen, both, neither, no time and invalid time respect the actual pane', async () => {
  for (const [flags, count, threads] of [
    [{ unread: true, activityUnread: true }, 1, 0],
    [{ unread: true, activityUnread: false, unseen: true }, 0, 1],
    [{ activityUnread: true, unseen: true }, 1, 1],
    [{ unread: true }, 0, 0],
    [{ activityUnread: true, turnDone: undefined, lastActiveAt: 999 }, 0, 0],
    [{ activityUnread: true, unseen: true, turnDone: { paneKey, at: 0 } }, 0, 1],
    ...[-1, Infinity, NaN, '100'].map(at => [{ activityUnread: true, turnDone: { paneKey, at } }, 0, 0])
  ]) {
    const f = fixture();
    const view = ready(conversation(flags));
    f.sync(view);
    await settle();
    f.sync(view);
    assert.equal(f.reads.length, count);
    if (count) assert.deepEqual(f.reads[0], { hostId: 'a', worktreeId: 'folder:w', paneKey, through: 100 });
    assert.deepEqual(f.seen, threads ? [['original', live]] : []);
  }
  const f = fixture();
  f.sync(ready(conversation({ id: 'original', unseen: true, turnDone: undefined })), [row(67)]);
  assert.equal(f.reads[0].through, 67);
  const same = ready(conversation());
  same.chat = verifiedBotChat(bot, { ...chat, id: live }, [{ ...chat, id: live, unseen: true }]);
  f.sync(same);
  assert.deepEqual(f.seen[1], [live]);
});

test('only a unique, owned live mapping can authorize a thread. A group, sibling or raw id cannot be a pane', () => {
  const f = fixture();
  for (const rows of [[], [chat, { ...chat, id: 'sibling' }], [{ ...chat, closed: true }],
    [{ ...chat, worktreeId: 'another' }], [{ ...chat, liveSessionId: 'foreign' }], [{ ...chat, id: 'foreign' }]]) {
    const view = ready(conversation());
    view.chat = verifiedBotChat(bot, chat, rows.map(r => ({ ...r, unseen: true, activityUnread: true })));
    assert.equal(view.chat, undefined);
    f.sync(view, [row()]);
  }
  for (const key of [bot.id, chat.id, chatPaneKey('sibling')]) {
    const view = ready(conversation({ activityUnread: true, turnDone: { paneKey: key, at: 55 } }));
    f.sync(view, [row(100, { hostId: 'b' }), row(100, { worktreeId: 'folder:other' }), row(100, { paneKey: key })]);
  }
  assert.deepEqual([f.seen, f.reads], [[], []]);
  const original = chatPaneKey(chat.id);
  f.sync(ready(conversation({ activityUnread: true, turnDone: { paneKey: original, at: 97 } })),
    [row(101), row(95, { paneKey: original })]);
  assert.equal(f.reads[0].paneKey, original);
  assert.equal(f.reads[0].through, 95);
  assert.doesNotMatch(source('ui/BotGroupsPage'), /markBotChatsSeen|markAgentRead|onVisibleTail/);
});

test('visibility and tail meet in either order. Cache, history, lock, background, drawer and stale epochs never write', () => {
  for (const visibleFirst of [true, false]) {
    const f = fixture();
    const view = conversation({ activityUnread: true, unseen: true });
    view.visible = visibleFirst;
    if (!visibleFirst) ready(view);
    f.sync(view);
    view.visible = true;
    ready(view, 1, false);
    f.sync(view);
    ready(view, 1, true, { sessionId: 'different' });
    ready(view, 1, true, { connectionEpoch: 2 });
    f.sync(view);
    ready(view);
    f.sync(view, [], false);
    f.sync(view, [], true, 0);
    f.sync(view, [], true, 2);
    view.covered = true;
    f.sync(view);
    assert.deepEqual([f.reads, f.seen], [[], []]);
    view.covered = false;
    f.sync(view);
    assert.deepEqual([f.reads.length, f.seen.length], [1, 1]);
  }
});

test('one displayed content version cannot consume a later reply or lift its captured cutoff', async () => {
  const f = fixture();
  const view = ready(conversation({ activityUnread: true }));
  const target = { hostId: 'a', worktreeId: 'folder:w', paneKey, through: 90 };
  view.visible = false;
  f.sync(view, [row(95)], true, 1, target);
  view.visible = true;
  view.chat = { ...chat, activityUnread: true, turnDone: { paneKey, at: 200 } };
  f.sync(view, [row(200)]);
  await settle();
  f.sync(ready(view), [row(200)]);
  f.sync(ready(view, 2, false), [row(200)]);
  f.sync(ready(view, 1), [row(200)]);
  assert.deepEqual(f.reads.map(r => r.through), [90]);
  f.sync(ready(view, 2), [row(200)]);
  assert.deepEqual(f.reads.map(r => r.through), [90, 200]);
  ready(view, 3);
  f.sync(view, []);
  f.sync(view, [row(300)]);
  assert.deepEqual(f.reads.map(r => r.through), [90, 200, 300]);
});

test('same ids on two hosts, rapid return and reconnect deduplicate only identical in-flight writes', async () => {
  const deferred = Promise.withResolvers();
  const writes = [];
  const f = fixture({ read: target => { writes.push(target.hostId); return deferred.promise; },
    seen: ids => { writes.push(ids); return deferred.promise; } });
  const open = (host, epoch) => ready(conversation({ activityUnread: true, unseen: true }, host, epoch));
  f.sync(open('a', 1));
  f.sync(open('b', 1));
  f.sync(open('a', 1));
  f.sync(open('a', 1), [], true, 2);
  f.sync(open('a', 2));
  assert.deepEqual(writes, ['a', ['original', live], 'b', ['original', live], 'a', ['original', live]]);
  f.controller.leave();
  deferred.reject(new Error('offline'));
  await settle();
  assert.deepEqual(f.failures, []);
  assert.equal(writes.length, 6);
});

test('the actual session handlers fence A-B-A callbacks, overlays, synthetic previews and replacement hints', () => {
  const f = fixture();
  const other = { ...tab, id: 'b', sessionId: 'b' };
  const page = component(session, ['select', 'selectMode', 'publishView', 'viewVisibility', 'visibleTail', 'targetReady'], {
    drawerReads: new Map(), refreshDrawerRows() {},
    views: [], selection: {}, tabs: [tab, other], drafts: { chat() {} }, hostId: 'a', worktree: { id: 'tree' },
    state: connected, tabsReady: true, connectionEpoch: 1, publishedChats: true, visible: true, onSelection() {},
    onView: view => view ? f.sync(view) : f.controller.leave()
  }, { drawerReadKey: tab => tab.id });
  const enter = selected => {
    page.select(selected, 'chat');
    const view = page.views[0];
    page.viewVisibility(view, true);
    return view;
  };
  const tail = view => page.visibleTail(view,
    { sessionId: view.target, connectionEpoch: 1, contentVersion: 1, atTail: true });
  const first = enter(tab), second = enter(other), current = enter(tab);
  tail(first);
  tail(second);
  page.viewVisibility(first, false);
  page.tabsOpen = true;
  tail(current);
  page.tabsOpen = false;
  page.detailSheetOpen = true;
  page.publishView();
  assert.equal(f.reads.length, 0);
  page.detailSheetOpen = false;
  page.publishView();
  assert.equal(f.reads[0].paneKey, paneKey);
  tail(enter({ ...tab, id: 'synthetic', sessionId: 'temp' }));
  assert.equal(f.reads.length, 1);
  const replacement = { ...tab, replacesSessionId: 'old' };
  assert.equal(sessionTabForPane([replacement], chatPaneKey('old')), replacement);
  assert.equal(viewedTabPane([replacement], replacement, 'chat'), paneKey);
  assert.equal(viewedTabPane([replacement, { ...tab, id: 'ambiguous' }], replacement, 'chat'), '');
});

test('a terminal needs its displayed primary handle and exact leaf. A workspace flag alone cannot clear a child', () => {
  const f = fixture();
  const terminal = { ...tab, type: 'terminal', terminal: 'handle', parentTabId: 'parent', leafId: 'leaf' };
  const key = viewedTabPane([terminal], terminal, 'terminal');
  assert.equal(key, 'parent:leaf');
  const view = new ViewedPane('a', 1, 'tree', 'handle', key);
  view.tab = terminal;
  view.visible = true;
  f.sync(view);
  f.sync(ready(view, 1, true, { sessionId: 'secondary' }));
  assert.equal(f.reads.length, 0);
  f.sync(ready(view));
  assert.equal(f.reads[0].paneKey, key);
  const legacy = agentActivityRows('a', 'host', { worktrees: [{ worktreeId: 'tree', unread: true,
    agents: [{ state: 'done', paneKey, updatedAt: 101 }] }] });
  assert.equal(legacy[0].unread, true);
  const child = ready(new ViewedPane('a', 1, 'tree', live));
  child.tab = { ...tab, unread: undefined };
  child.visible = true;
  f.sync(child, legacy);
  assert.equal(f.reads.length, 1);
  assert.doesNotMatch(source('app/ViewedActivity'), /reveal|updateWorktree|clearAgentActivity|markBotItemsOpened|Date\.now/);
});

test('a new list timestamp behind the initial clean tail waits for a new remote content version', () => {
  const f = fixture();
  const view = ready(conversation({ activityUnread: false }));
  f.sync(view);
  f.sync(view, [row(200)]);
  f.sync(ready(view, 1), [row(200)]);
  assert.equal(f.reads.length, 0);
  f.sync(ready(view, 2), [row(200)]);
  assert.equal(f.reads[0].through, 200);
});

test('the top route alone can confirm. Cold restore, lock, modal focus, group and verification block writes', async () => {
  const seen = [], read = [], updates = [];
  const rpc = { markBotChatsSeen: async ids => { seen.push(ids); return true; } };
  const stack = [];
  const routes = {};
  const page = component(index, ['syncRead', 'syncVisibleChat', 'viewChanged', 'chatVisibility', 'canShowFeedback',
    'interactive', 'activateRestored', 'destinationVisibility', 'destinationFocus', 'botAgentOpened', 'markRead'], {
    paths: { size: () => stack.length, getAllPathName: () => stack.map(r => r.name), getParamByIndex: i => stack[i]?.param },
    pageVisible: true, clientReady: true, privacyChecked: true, privacyAgreed: true, securityReady: true, isForeground: true,
    security: { privacyAccepted: () => true }, metrics: { width: 320, height: 480 },
    client: { rpcFor: () => rpc, getHostSnapshot: () => ({ state: connected, connectionEpoch: 1 }) },
    viewed: new ViewedActivity(),
    agentFeed: { setVisibleChat() {}, confirmedRows: () => [], markRead: async (r, t) => read.push([r.paneKey, t]),
      refreshAfterRead: (...args) => updates.push(args) }
  }, { routes }, index.slice(index.indexOf('class SessionRoute'), index.indexOf('@Component\nstruct BotDetailPage')) +
    '\nroutes.BotRoute = BotRoute;');
  const route = new routes.BotRoute('a', chat, bot);
  page.countRoute = route;
  stack.push({ name: 'home-bot-chat', param: route });
  route.restored = true;
  page.viewChanged(route, ready(conversation({ unseen: true, activityUnread: true })));
  page.destinationVisibility(route, true);
  page.locked = true;
  page.activateRestored(route);
  assert.equal(route.restored, true);
  page.locked = false;
  page.destinationFocus(route, false);
  page.activateRestored(route);
  page.sheetOpen = true;
  page.destinationFocus(route, true);
  page.sheetOpen = false;
  route.verifyHome = true;
  page.syncVisibleChat();
  stack.push({ name: 'bot-groups', param: { hostId: 'a' } });
  route.verifyHome = false;
  page.syncVisibleChat();
  assert.deepEqual([read, seen], [[], []]);
  stack.pop();
  page.isForeground = false;
  page.syncVisibleChat();
  assert.equal(seen.length, 0);
  page.isForeground = true;
  page.syncVisibleChat();
  await settle();
  assert.deepEqual([read, seen], [[[paneKey, 100]], [['original', live]]]);
  assert.deepEqual(updates, [['a', 1, 'folder:w', bot.id]]);
});

test('same-epoch drawer and items-directory reads discard late older trees and never issue a reveal', async () => {
  for (const [text, name] of [[botDetail, 'loadBotChats'], [index, 'loadMeta']]) {
    const reads = [];
    const rpc = { status: async () => ({ capabilities: [BOTS_MOBILE] }), readHostCapabilities: async () => ({ capabilities: [BOTS_MOBILE] }), readBotChatTree: () => {
      const pending = Promise.withResolvers();
      reads.push(pending);
      return pending.promise;
    } };
    const page = component(text, name === 'loadBotChats' ? [name,'acceptTarget'] : [name], {
      visible: true, active: true, present: true, isCurrentRoute: () => true, state: connected, epoch: 1, chatsEpoch: -1, chatsRequest: 0, chatIdentity: 'paired',
      route: { hostId: 'a', chat, bot }, service: { rpcFor: () => rpc },
      publishView() {}, catalogChatId() { return ''; }, loadWebTabs() {}, async loadBotTabs() {}
    }, { BOTS_ITEMS: 'items', botChatAsks, CHAT_STATUS_FEED });
    const old = page[name]();
    await settle();
    const fresh = page[name](true);
    await settle();
    const result = unread => ({ chats: [{ chatId: chat.id, liveSessionId: live, unread }] });
    reads[1].resolve(result(false));
    await fresh;
    reads[0].resolve(result(true));
    await old;
    assert.equal(page.botChats[0].unread, false);
    assert.equal(page.chatsLoading, false);
  }
});

test('search invalidation refreshes only the matching host and Bot, even when the parent is retained', async () => {
  const reads = [];
  const rows = ['a', 'b'].map(hostId => ({ key: hostId, hostId, bot }));
  const page = component(catalog, ['readChats', 'refreshRead', 'updateHomeMatches'], {
    visible: true, active: false, bots: [], hostId: 'b', botId: '', homeRows: rows,
    catalog: { listingFor: async () => ({ capabilities: [BOTS_MOBILE] }) },
    service: { getHostSnapshot: () => ({ connectionEpoch: 2, state: connected }),
      rpcFor: host => ({ readBotChatTree(id) {
        const request = Promise.withResolvers();
        reads.push({ host, id, request });
        return request.promise;
      } }) },
    treeVersions: new Map(), nextTree: 0, chatRequests: new Map(), homeSearch: new BotSearchCatalog(),
    acrossHosts: () => true, query: 'nightly', searchScope: 'scope', capabilities: [BOTS_MOBILE]
  });
  rows.forEach(r => page.homeSearch.setChats(r.key, [{ ...chat, title: 'Nightly', unread: true }]));
  const old = page.readChats(bot, false, 'a');
  await settle();
  const change = { hostId: 'a', epoch: 2, botId: bot.id, worktreeId: 'folder:w' };
  page.refreshRead({ ...change, epoch: 1 });
  page.refreshRead({ ...change, botId: 'another' });
  page.refreshRead(change);
  await settle();
  assert.deepEqual(reads.map(r => [r.host, r.id]), [['a', 'bot'], ['a', 'bot']]);
  reads[1].request.resolve({ chats: [{ chatId: chat.id, title: 'Nightly', unread: false }] });
  await settle();
  reads[0].request.resolve({ chats: [{ chatId: chat.id, title: 'Nightly', unread: true }] });
  await assert.rejects(old, /Superseded/);
  assert.equal(page.homeMatches.a[0].unread, false);
  assert.equal(page.homeMatches.b[0].unread, true);
});

test('readVersion forces fresh ps and worktree.list; old replies, a newer turn and approvals survive correctly', async t => {
  const queries = [], worktrees = [], writes = [], changes = new ReadChanges(), events = [];
  let snapshot;
  const rpc = {
    subscribeNotifications: () => ({ unsubscribe: async () => {} }),
    readAgentActivity: cursor => {
      const pending = Promise.withResolvers();
      queries.push({ cursor, pending });
      return pending.promise;
    },
    markAgentRead: (key, time) => {
      const pending = Promise.withResolvers();
      writes.push({ key, time, pending });
      return pending.promise;
    },
    readWorktrees: async (repo, force) => { worktrees.push([repo, force]); return { worktrees: [] }; }
  };
  let host = { profile: { hostId: 'a', name: 'a' }, state: connected, connectionEpoch: 1 };
  const service = { rpcFor: () => rpc, listHostSnapshots: () => [host],
    observeHosts(cb) { this.notify = cb; cb(); return () => {}; } };
  const feed = new AgentFeed(service, value => snapshot = value, undefined, changes);
  const stop = changes.observe(change => events.push(change));
  t.after(() => { stop(); feed.stop(); });
  const ps = (at, unread = true) => ({ snapshotId: String(at), worktrees: [{ worktreeId: 'folder:w', unread: true, agents: [
    { paneKey, state: 'done', activity: { listed: true, sortAt: at, unread } },
    { paneKey: 'sibling', state: 'permission', activity: { listed: true, sortAt: 50, unread: true } }
  ] }] });
  feed.start();
  queries[0].pending.resolve(ps(100));
  await settle();
  const target = snapshot.rows[0];
  const first = feed.markRead(target, 100, bot.id);
  const duplicate = feed.markRead(target, 100);
  assert.equal(writes.length, 1);
  feed.refreshHost('a');
  queries[1].pending.resolve(ps(200));
  await settle();
  feed.refreshHost('a');
  assert.equal(queries[2].cursor, '200');
  writes[0].pending.resolve();
  await Promise.all([first, duplicate]);
  assert.equal(snapshot.rows[0].time, 200);
  assert.equal(snapshot.rows[0].unread, true);
  assert.equal(snapshot.worktreeRows[1].unread, true);
  assert.equal(snapshot.worktreeRows[1].status, 'permission');
  assert.deepEqual(worktrees, [[undefined, true]]);
  assert.equal(events[0].botId, bot.id);
  queries[2].pending.resolve(ps(100, false));
  await settle();
  assert.equal(snapshot.rows[0].time, 200);
  assert.equal(queries[3].cursor, null);
  queries[3].pending.resolve(ps(200));
  await settle();
  const inFlight = feed.markRead(snapshot.rows[0], 200);
  host = { ...host, state: ConnectionState.Reconnecting };
  service.notify();
  assert.equal(feed.confirmedRows('a', 1), undefined);
  await assert.rejects(feed.markRead(target, 200), { code: 'disconnected' });
  host = { ...host, state: connected, connectionEpoch: 2 };
  service.notify();
  assert.equal(feed.confirmedRows('a', 2), undefined);
  queries[4].pending.resolve(ps(300));
  writes[1].pending.resolve();
  await inFlight;
  await settle();
  assert.equal(events.length, 1);
  assert.equal(writes.length, 2);
  assert.equal(feed.confirmedRows('a', 2)[0].time, 300);
  assert.equal(snapshot.rows[0].unread, true);
});

test('failed confirmations keep their source independent; manual item opened failure never advances seenEventId', async () => {
  const f = fixture({ seen: async () => false });
  const view = ready(conversation({ activityUnread: true, unseen: true }));
  f.sync(view);
  await settle();
  f.sync(view);
  await settle();
  assert.deepEqual(f.failures, ['unconfirmed']);
  assert.equal(f.reads.length, 1);
  const writes = [];
  const items = component(source('ui/BotItemsPage'), ['markRead', 'write', 'online'], {
    visible: true, state: connected, epoch: 1, token: 8, hostId: 'a', bot, seen: 2,
    items: [{ lastEventId: 'e6' }], refresh: async () => {},
    service: { rpcFor: () => ({ markBotItemsOpened: async (...args) => { writes.push(args); throw Error('denied'); } }) }
  }, { itemEventNumber: value => Number(value.slice(1)), sendError: error => error.message });
  items.markRead();
  await settle();
  assert.deepEqual(writes, [[bot.id, 'e6']]);
  assert.equal(items.seen, 2);
  assert.equal(items.problem, 'denied');
  const activity = source('ui/ActivityPage');
  assert.match(activity, /onClick\(\(\) => this.onOpen\(row\)\)/);
  assert.doesNotMatch(activity.slice(0, activity.indexOf('  build()')), /this\.onRead\(/);
  assert.match(activity, /onClick\(\(\) => this.onRead\(row\)\)/);
});

test('new tail frames coalesce a single evidence read; covering or leaving cancels it without replay', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let checks = 0;
  const f = fixture({ check: () => checks++ });
  const view = ready(conversation({ activityUnread: false }));
  f.sync(view);
  for (let version = 2; version <= 6; version++) {
    f.sync(ready(view, version, false));
    f.sync(ready(view, version));
    t.mock.timers.tick(200);
  }
  assert.equal(checks, 0);
  t.mock.timers.tick(700);
  assert.equal(checks, 1);
  f.sync(view);
  t.mock.timers.tick(700);
  assert.equal(checks, 1);
  f.sync(ready(view, 7));
  view.covered = true;
  f.sync(view);
  t.mock.timers.tick(700);
  view.covered = false;
  f.sync(ready(view, 8));
  f.controller.leave();
  t.mock.timers.tick(700);
  assert.equal(checks, 1);
  assert.equal(f.reads.length, 0);
});

test('cached Bot home and a web tab do not qualify. A verified home uses its directory id and actual tail', () => {
  const f = fixture();
  const opened = { ...chat, id: live };
  const route = { bot, hostId: 'a', chat: opened };
  const page = component(botDetail, ['publishView', 'paneVisibility', 'readOnly'], {
    visible: true, present: true, visibleId: '', epoch: 1, verifiedEpoch: 1, state: connected, route, chat: opened,
    homeReady: false, botChats: [{ ...chat, activityUnread: true, unseen: true }],
    onView(view) { if (view) f.sync(view); else f.controller.leave(); }
  });
  page.paneVisibility(live, true);
  assert.equal(page.pane, undefined);
  page.homeReady = true;
  page.publishView();
  assert.equal(route.chat.id, 'original');
  assert.equal(page.pane.sessionId, live);
  assert.equal(f.seen.length, 0);
  page.viewingPage = 'web';
  page.publishView();
  assert.equal(page.pane, undefined);
  page.viewingPage = '';
  page.chatsOpen = true;
  page.publishView();
  ready(page.pane);
  page.publishView();
  assert.deepEqual([f.reads, f.seen], [[], []]);
  page.chatsOpen = false;
  page.publishView();
  assert.equal(f.reads[0].paneKey, paneKey);
  assert.deepEqual(f.seen, [['original', live]]);
});

test('items join live questions with the owned tree independently from slow tabs and failed reads', async () => {
  let frame, stopped = 0, fail = false;
  const rpc = { status: async () => ({ capabilities: [BOTS_MOBILE, CHAT_STATUS_FEED] }),
    listTabs() { assert.fail('items waited for tabs'); },
    async readBotChatTree() {
      if (fail) throw Error('timeout');
      return { chats: [
        { chatId: 'first', liveSessionId: 's', unread: true }, { chatId: 'duplicate', liveSessionId: 's' },
        { chatId: 'closed', live: 'needs-you', closed: true }, { chatId: 'tool', run: {}, live: 'needs-you' },
        { chatId: 'second', running: [{ state: 'needs-you', key: 'w' }, { state: 'needs-you', key: 'w' }] }
      ] };
    }, observeChatStatuses(fn) { frame = fn; return () => stopped++; } };
  const page = component(index, ['loadMeta', 'metaChanged'], {
    visible: true, active: true, state: connected, epoch: 1, chatsEpoch: -1, chatsRequest: 0, chatIdentity: 'paired',
    route: { hostId: 'a', bot }, service: { rpcFor: () => rpc }
  }, { botChatAsks, CHAT_STATUS_FEED });
  await page.loadMeta();
  const status = { sessionId: 's', awaitsQuestion: { itemId: 'q', text: 'Example?' } };
  const live = new Map([['s', status], ['unrelated', { ...status, sessionId: 'unrelated' }]]);
  frame(live);
  assert.deepEqual(page.asks.map(a => a.key), ['chat:s', 'worker:w']);
  assert.equal(page.asks[0].question, 'Example?');
  fail = true;
  await page.loadMeta(true);
  assert.equal(page.metaFailed, true);
  assert.equal(page.chatsLoading, false);
  assert.equal(page.asks.length, 2);
  const newer = new Map([['s', { ...status, asyncQuestionsSkippedThrough: 'q' }]]);
  frame(newer);
  assert.deepEqual(page.asks.map(a => a.key), ['chat:s','worker:w'], 'a detached stream cannot edit retained data');
  assert.equal(page.chatConfirmed, false);
  fail = false;
  await page.loadMeta(true);
  assert.equal(page.chatConfirmed, false);
  assert.equal(page.chatsLoading, true);
  frame(newer);
  assert.deepEqual(page.asks.map(a => a.key), ['worker:w']);
  assert.equal(page.chatConfirmed, true);
  assert.equal(page.metaFailed, false);
  assert.equal(stopped, 1);
  page.active = false;
  page.metaChanged();
  frame(live);
  assert.equal(stopped, 2);
  assert.deepEqual(page.asks.map(a => a.key), ['worker:w']);
});

test('a restored Bot on a new connection waits through partial failure and closes on authoritative removal', async () => {
  const route = { hostId: 'a', bot, chat, restoreEpoch: 1 };
  let closed = 0, entries;
  const rpc = { status: async () => ({ capabilities: [BOTS_MOBILE] }), readHostCapabilities: async () => ({ capabilities: [BOTS_MOBILE] }), readBotChatTree: async () => {
    if (!entries) throw Error('timeout');
    return { chats: entries };
  } };
  const page = component(botDetail, ['loadBotChats','acceptTarget'], {
    visible: true, present: true, isCurrentRoute: () => true, state: connected, epoch: 2, chatsEpoch: -1,
    chatsRequest: 0, route, service: { rpcFor: () => rpc }, verifiedEpoch: -1, stopTabStream() {}, onBack() { closed++; },
    publishView() {}, catalogChatId() { return ''; }, loadWebTabs() {}, async loadBotTabs() {}
  }, { BOTS_ITEMS: 'items' });
  await page.loadBotChats();
  assert.equal(page.verifiedEpoch, -1);
  assert.equal(closed, 0);
  entries = [{ chatId: chat.id, liveSessionId: live, origin: 'home' }];
  await page.loadBotChats(true);
  assert.equal(page.verifiedEpoch, 2);
  entries = [];
  page.epoch++;
  await page.loadBotChats();
  assert.equal(closed, 1);
  assert.notEqual(page.verifiedEpoch, page.epoch);
});

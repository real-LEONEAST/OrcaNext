import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { AgentNotify } from '../entry/src/main/ets/app/AgentNotify.ets';
import { agentNotifyId, decodeAgentNotifyTarget, encodeAgentNotifyTarget } from '../entry/src/main/ets/app/AgentNotifyHint.ets';
import { findBotConversation } from '../entry/src/main/ets/app/BotConversations.ets';
import { chatPaneKey, notificationKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { activeSection, SessionSelection } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { wideLayout } from '../entry/src/main/ets/ui/models/WideNavigation.ets';
import { partitionAgentSessions } from '../entry/src/main/ets/ui/models/AgentSessionFilter.ets';
import { wantAgent } from './platform/ability.mjs';
import { notificationManager, resetNotifications } from './platform/notification.mjs';
import { resetPreferences } from './platform/storage.mjs';

const source = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8').replaceAll('\r', '');
const index = source('pages/Index');
const home = source('ui/HomePage');

// Exercise real handlers. ArkUI's keyed reconciliation and modifiers are checked at the call site.
function handlers(code, names, types = '') {
  const methods = names.map(name => {
    const match = code.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  }).join('\n');
  const js = ts.transpileModule(types + '\nclass Page {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const bindings = { activeSection, wideLayout, partitionAgentSessions, ConnectionState, findBotConversation,
    SessionSelection, $r: key => key, localized: key => key };
  const Page = Function(...Object.keys(bindings), js + '\nreturn Page;')(...Object.values(bindings));
  return new Page();
}

test('compact and split roots lazily append stable keys, keep list and full panes and disable hidden tabs', () => {
  const root = index.split('struct Index {')[1];
  assert.match(root, /mountedTabs: PrimarySection\[\] = \['feed'\]/);
  for (const field of ['section', 'topRoute']) {
    assert.ok(root.includes("@Watch('rememberTab') private " + field));
  }
  for (const compact of [true, false]) {
    const page = Object.assign(handlers(root, ['changeSection', 'rememberTab', 'rootTab', 'tabsInPane',
      'tabInteractive', 'handleBottomTabTap']), {
      mountedTabs: ['feed'], section: 'feed', topRoute: '', navigationRequest: 0,
      compact: () => compact, paths: { getAllPathName: () => [], clear: () => assert.fail('empty stack reset') },
      syncRoute() { this.rememberTab(); }
    });
    const keys = () => compact ? page.tabsInPane('compact') : page.tabsInPane('list').concat(page.tabsInPane('full'));
    assert.deepEqual(keys(), ['feed']);
    for (const id of ['bot', 'agents', 'usage', 'feed']) {
      const before = keys();
      page.handleBottomTabTap(id);
      for (const visited of before) assert.ok(keys().includes(visited));
      assert.deepEqual(keys().filter(tab => page.tabInteractive(tab)), [id]);
    }
    const visited = page.mountedTabs;
    page.shown = 7;
    page.rememberTab();
    assert.notEqual(page.botShown, 7, 'no hidden Bots refresh');
    for (const tab of ['agents', 'usage', 'bot', 'bot', 'feed']) page.handleBottomTabTap(tab);
    assert.equal(page.botShown, 7, 'deliver the pending refresh to the revealed Bots tab');
    assert.equal(page.mountedTabs, visited, 'no mount list update on warm switches');
    assert.deepEqual(visited, ['feed', 'bot', 'agents', 'usage']);
    page.topRoute = 'bot-chat';
    page.rememberTab();
    assert.deepEqual(keys().filter(tab => page.tabInteractive(tab)), compact ? [] : ['bot']);
    page.topRoute = 'settings';
    assert.deepEqual(keys().filter(tab => page.tabInteractive(tab)), []);
  }
  const stack = root.slice(root.indexOf('  tabStack('), root.indexOf('  nativeRoot()'));
  assert.match(stack, /ForEach\(this\.tabsInPane\(pane\)[^]*?this\.tabContent\(tab\)[^]*?\(tab: PrimarySection\) => tab\)/);
  assert.match(stack, /\.visibility\(this\.rootTab\(\) === tab \? Visibility\.Visible : Visibility\.None\)/);
  assert.match(stack, /\.enabled\(this\.tabInteractive\(tab\)\)/);
  assert.match(stack, /HitTestMode\.Default : HitTestMode\.None/);
  assert.match(stack, /'auto' : 'no-hide-descendants'/);
  for (const pane of ['list', 'compact', 'full']) assert.ok(root.includes("this.tabStack('" + pane + "')"));
  assert.match(root, /active: this\.tabInteractive\('bot'\)/);
  assert.match(root, /paused: !this\.tabInteractive\('agents'\)/);
});

test('usage observes only the visible root and marks direct Activity entries once', () => {
  const root = index.split('struct Index {')[1];
  const builder = root.match(/^  accountUsage\(\) \{[^]*?^  }/m)[0];
  const render = Function('AccountUsagePage', ts.transpile('class View {\n' + builder + '\n}',
    { target: ts.ScriptTarget.ES2022 }) + '\nreturn View.prototype.accountUsage;');
  for (const compact of [true, false]) {
    let props;
    const page = Object.assign(handlers(root, ['changeSection', 'rootTab', 'tabInteractive', 'syncPolling']), {
      section: 'activity', topRoute: '', navigationRequest: 0, compact: () => compact,
      paths: { getAllPathName: () => page.topRoute ? [page.topRoute] : [], clear() { page.topRoute = ''; } },
      syncRoute() {}, metrics: {}, bottomInset: () => 0, pageVisible: true, isForeground: true,
      privacyAgreed: true, locked: false, accountUsage: render(value => { props = value; })
    });
    const check = (active, fromActivity) => {
      page.accountUsage();
      assert.deepEqual([props.active, props.fromActivity], [active, fromActivity]);
    };
    page.changeSection('usage');
    check(true, true);
    page.isForeground = false;
    page.syncPolling();
    check(false, false);
    page.isForeground = true;
    check(true, false);
    page.changeSection('feed');
    check(false, false);
    page.topRoute = 'agent-activity';
    page.changeSection('usage');
    check(true, true);
    page.changeSection('activity');
    page.topRoute = 'settings';
    page.changeSection('usage');
    check(true, false);
    page.topRoute = 'settings';
    check(false, false);
    page.topRoute = '';
    for (const field of ['pageVisible', 'privacyAgreed', 'locked']) {
      page[field] = !page[field];
      check(false, false);
      page[field] = !page[field];
    }
  }
});

test('session groups reuse the sorted projection until inputs change', () => {
  let calls = 0;
  const page = Object.assign(handlers(index, ['sessionGroups']), {
    agentRows: [{ status: 'working' }], clearedDoneKeys: [], agentsListed() { calls++; return this.agentRows; }
  });
  const initial = page.sessionGroups();
  for (let i = 0; i < 8; i++) assert.equal(page.sessionGroups(), initial);
  assert.equal(calls, 1);
  page.sessionQuery = 'term';
  assert.notEqual(page.sessionGroups(), initial);
  page.agentRows = [];
  assert.deepEqual(page.sessionGroups().working, []);
  assert.equal(calls, 3);
});

test('Home keeps its warm rows during background refresh and coalesces hidden refresh signals', () => {
  let syncs = 0;
  const page = Object.assign(handlers(home, ['showReadOnlyHint', 'refreshBots', 'visibilityChanged']), {
    inactive: true, stripItems: [{ key: 'cached' }], botHosts: [{ syncing: true, stale: true }],
    botCatalog: { sync: () => syncs++ }
  });
  page.refreshBots();
  page.refreshBots();
  assert.equal(syncs, 0);
  page.inactive = false;
  page.visibilityChanged();
  page.visibilityChanged();
  assert.equal(syncs, 1);
  assert.equal(page.showReadOnlyHint(), false);
  assert.doesNotMatch(home, /cache_sync_updating|正在同步/);
  assert.match(home, /HomeBotStrip\(\{ items: this\.stripItems, loaded: this\.catalogReady \|\| this\.stripItems\.length > 0/);
  page.botHosts[0].syncing = false;
  assert.equal(page.showReadOnlyHint(), true, 'stale data still warns after a failed refresh');
  page.botHosts[0].stale = false;
  assert.equal(page.showReadOnlyHint(), false);
});

const hostId = 'pc';
const target = { hostId, paneKey: chatPaneKey('session'), worktreeId: 'tree' };
const context = { abilityInfo: { bundleName: 'com.leoneast.orcanext', name: 'EntryAbility' } };
const alert = (seq, agentState = 'permission') => ({ ...target, key: notificationKey(hostId, 'epoch', seq),
  notificationId: 'desktop-' + seq, hostName: 'Computer', title: 'Private title', body: 'Private body', agentState });

async function notifier() {
  resetPreferences();
  resetNotifications();
  wantAgent.calls.length = 0;
  return AgentNotify.open(context);
}

test('event IDs, Wants and cancellation stay independent even for the same pane and after a restart', async t => {
  const notify = await notifier();
  const entries = [alert(1), alert(2), { ...alert(3), hostId: 'pc2', key: notificationKey('pc2', 'epoch', 1) },
    { ...alert(4), key: notificationKey('pc', 'new-epoch', 1) }];
  await Promise.all(entries.map(item => notify.post(item)));
  const ids = notificationManager.published.map(item => item.id);
  assert.equal(new Set(ids).size, entries.length);
  assert.ok(ids.every(id => Number.isInteger(id) && id > 0 && id <= 2147483647 && id !== 7001));
  assert.deepEqual(wantAgent.calls.map(call => call.requestCode), ids);
  const hint = wantAgent.calls[1].wants[0].parameters.orcanextAgent;
  assert.deepEqual(decodeAgentNotifyTarget(hint), { ...target, key: entries[1].key });
  assert.deepEqual(decodeAgentNotifyTarget(encodeAgentNotifyTarget(entries[1])), target, 'summary is target-only');
  assert.equal(decodeAgentNotifyTarget('["a","b","c",7001]'), undefined);
  for (const item of notificationManager.published) {
    assert.equal(item.tapDismissed, true);
    assert.equal(item.groupName, undefined);
    assert.equal(item.autoDeletedTime, undefined);
    assert.doesNotMatch(JSON.stringify(item.content), /Private/);
  }
  notificationManager.getActiveNotifications = async () => notificationManager.published.slice();
  t.after(() => { delete notificationManager.getActiveNotifications; });
  const reopened = await AgentNotify.open(context);
  reopened.cancel(target);
  reopened.cancel(decodeAgentNotifyTarget(hint));
  assert.deepEqual(notificationManager.cancelled, [ids[1]]);
  assert.equal(notificationManager.cancelAllCalls, 0);
  await reopened.post(entries[0]);
  assert.equal(notificationManager.published.at(-1).id, ids[0]);
});

test('a numeric collision with an existing entry probes a free ID and cancels the resolved ID only', async t => {
  const item = alert(3);
  const taken = agentNotifyId(item);
  notificationManager.getActiveNotifications = async () => [
    { id: taken, extraInfo: { orcaEvent: 'older' } }, { id: 7001 }
  ];
  t.after(() => { delete notificationManager.getActiveNotifications; });
  const notify = await notifier();
  await notify.post(item);
  const id = notificationManager.published[0].id;
  assert.notEqual(id, taken);
  assert.notEqual(id, 7001);
  notify.cancel(item);
  assert.deepEqual(notificationManager.cancelled, [id]);
  assert.equal(notificationManager.cancelAllCalls, 0);
});

test('only explicit owner actions get high priority, all other events and aggregate counts stay quiet', async () => {
  const notify = await notifier();
  const important = ['needs-input', 'blocked', 'waiting', 'needs-you', 'question', 'decision', 'ask',
    'approval', 'permission', 'approval-request', 'permission-request', 'waiting-on-owner'];
  const routine = ['done', 'finished', 'working', 'monitoring', 'status', 'sync', 'unknown', undefined];
  for (const [seq, agentState] of important.concat(routine).entries()) {
    await notify.post({ ...alert(seq), agentState, title: 'Permission approval needed?' });
    const request = notificationManager.published.at(-1);
    assert.equal(request.notificationSlotType, important.includes(agentState) ?
      notificationManager.SlotType.SERVICE_INFORMATION : notificationManager.SlotType.CONTENT_INFORMATION);
    if (!important.includes(agentState)) assert.doesNotMatch(request.content.normal.title, /需要你/);
  }
  await notify.syncStatus(2, 3, target);
  assert.equal(notificationManager.published.at(-1).notificationSlotType, notificationManager.SlotType.CONTENT_INFORMATION);
});

test('opening a banner reuses the verified workspace and leaves other prompts in the same chat intact', async () => {
  const notify = await notifier();
  const host = { state: ConnectionState.Connected, profile: { hostId }, connectionEpoch: 3 };
  const row = { ...target, tree: { id: target.worktreeId } };
  const live = [];
  let snapshot;
  const rpc = {
    readWorktree() { assert.fail('unexpected worktree.show'); },
    async markAgentRead() {}
  };
  const service = {
    notificationCursor() {}, saveNotificationCursor: async () => {}, getHostSnapshot: () => host, rpcFor: () => rpc
  };
  const feed = new AgentFeed(service, value => snapshot = value, notice => live.push(notice));
  const online = { name: 'PC', epoch: 3, received: true, rows: [], worktreeRows: [row], loading: true, writes: new Map(), rpc };
  feed.online.set(hostId, online);
  const send = (seq, fields) => feed.acceptNotifications(hostId, online, [{
    type: 'notification', source: 'agent-task-complete', notificationId: 'same-pane', notificationEpoch: 'epoch',
    notificationSeq: seq, title: 'Private', paneKey: target.paneKey, worktreeId: target.worktreeId,
    emittedAt: seq, ...fields
  }], true);
  send(1, { agentState: 'done' });
  send(2, { agentState: 'permission' });
  send(3, { structuredOrigin: { sessionId: 'session', cause: { kind: 'prompt', promptId: 'question' } } });
  send(4, { agentState: 'needs-you' });
  send(5, { agentState: 'finished' });
  assert.deepEqual(snapshot.notices.map(n => n.time), [4, 3, 2]);
  assert.equal(live.length, 5);
  await Promise.all(live.map(notice => notify.post(notice)));
  assert.equal(notificationManager.published[2].notificationSlotType, notificationManager.SlotType.SERVICE_INFORMATION);
  const page = Object.assign(handlers(index, ['openAgent'], index.slice(index.indexOf('class SessionRoute'),
    index.indexOf('class BotRoute'))), {
    interactive: () => true, client: service, agentFeed: feed, notifier: () => notify, navigationRequest: 0,
    selectHost() {}, openDetail(name, route) { this.opened = { name, route }; }
  });
  const tapped = snapshot.notices[0];
  const opening = page.openAgent(tapped, undefined, tapped.time, true);
  assert.deepEqual(snapshot.notices.map(n => n.time), [3, 2], 'advance without waiting for RPC');
  await opening;
  assert.equal(page.opened.name, 'session');
  assert.equal(page.opened.route.tree, row.tree);
  assert.deepEqual(notificationManager.cancelled, [notificationManager.published[3].id]);
  assert.equal(notificationManager.cancelAllCalls, 0);
  feed.setVisibleChat({ hostId, sessionId: 'session' });
  await feed.markRead(target, 4);
  assert.deepEqual(snapshot.notices.map(n => n.time), [3, 2]);
  send(6, { type: 'dismiss', dismissedDelivery: { notificationEpoch: 'epoch', notificationSeq: 2 } });
  assert.deepEqual(snapshot.notices.map(n => n.time), [3]);
  feed.setVisibleChat();
  send(7, { agentState: 'decision' });
  send(8, { type: 'dismiss' });
  assert.deepEqual(snapshot.notices.map(n => n.time), [3], 'legacy dismiss removes only one delivery');
  feed.dismiss(snapshot.notices[0].key);
  assert.deepEqual(snapshot.notices, []);
});

test('a notification waiting for a connection opens on the host signal and respects a superseding navigation', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 });
  const host = { state: ConnectionState.Connecting };
  const opened = [];
  const page = Object.assign(handlers(index, ['openAgentClick']), {
    interactive: () => true, client: { getHostSnapshot: () => host }, navigationRequest: 1, openAgent: item => opened.push(item)
  });
  const first = page.openAgentClick(alert(1), 1);
  page.navigationRequest++;
  const second = page.openAgentClick(alert(2), 2);
  host.state = ConnectionState.Connected;
  page.resumeNotice();
  await Promise.all([first, second]);
  assert.deepEqual(opened.map(item => item.key), [alert(2).key]);
  assert.equal(Date.now(), 1000);
  assert.equal(page.resumeNotice, undefined);
  host.state = ConnectionState.Connecting;
  const failed = page.openAgentClick(alert(3), 2);
  t.mock.timers.tick(20000);
  await failed;
  assert.equal(page.agentProblem, 'app.string.agent_problem_not_connected');
});

test('an already connected notification waits for an unlocked visible page within its own deadline', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 });
  const opened = [];
  const page = Object.assign(handlers(index, ['openAgentClick']), {
    interactive() { return this.visible; }, visible: false,
    client: { getHostSnapshot: () => ({ state: ConnectionState.Connected }) },
    navigationRequest: 2, openAgent: item => opened.push(item)
  });
  const request = page.openAgentClick(alert(4), 2);
  t.mock.timers.tick(15000);
  page.resumeNotice();
  assert.deepEqual(opened, []);
  page.visible = true;
  page.resumeNotice();
  await request;
  assert.deepEqual(opened.map(x => x.key), [alert(4).key]);
});

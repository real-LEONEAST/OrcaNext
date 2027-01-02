import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ViewedActivity, ViewedPane } from '../entry/src/main/ets/app/ViewedActivity.ets';
import { viewedTabPane } from '../entry/src/main/ets/ui/models/ChatActions.ets';
import { detailKey, Drafts, replaceTopDetail } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { publishedSession } from '../entry/src/main/ets/ui/models/LaunchPlace.ets';
import { publishedTabCount } from '../entry/src/main/ets/ui/models/OfficialParity.ets';
import { tabBadgeText, drawerScrollBottomPadding, drawerFabBottomPadding } from '../entry/src/main/ets/ui/models/DrawerTabs.ets';
import * as management from '../entry/src/main/ets/ui/models/SessionManagement.ets';
import * as drawer from '../entry/src/main/ets/ui/models/SessionDrawer.ets';
import { SharedCatalog } from '../entry/src/main/ets/app/SharedCatalog.ets';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { agentActivityRows } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8').replaceAll('\r', '');
const session = read('ui/SessionDetailPage');
const index = read('pages/Index');
const chat = { type: 'agent-session', id: 'a', sessionId: 'A', terminal: 'tty', title: 'one' };
const next = { type: 'agent-session', id: 'b', sessionId: 'B', title: 'two' };
const web = { type: 'browser', id: 'web', browserPageId: 'page' };
const frame = (tabs, snapshotVersion = 1) => ({ worktree: 'tree', publicationEpoch: 'p', snapshotVersion, tabs });

// Run production handlers with synchronous ArkUI watch/animation callbacks and no host.
function pageFor(tabs = [chat, next, web]) {
  const names = ['setTabsOpen', 'drawerChanged', 'tabsAction', 'chooseTab', 'canCloseDrawerTab', 'closeDrawerTab', 'select', 'selectMode', 'publishView',
    'openNewTab', 'creationBusy', 'canLaunch', 'tabsClosed', 'cancelBrowserFocus', 'applyTabs', 'applyTabSnapshot',
    'missingSession', 'runSessionMenuAction', 'beginTabAction', 'tabScope', 'tabActionReason', 'canSubmitTabAction',
    'submitTabAction', 'updatePresence', 'createdSession', 'prepareDrawer', 'drawerActive', 'openDrawerTool', 'openTools',
    'refreshDrawerRows', 'viewVisibility', 'visibleTail', 'targetReady', 'chooseWorkspace', 'probeChecks'];
  const methods = names.map(name => session.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
  const js = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { ...management, ...drawer, ConnectionState, ViewedPane, viewedTabPane, publishedTabCount, publishedSession,
    tabBadgeText, detailKey, RpcError, localized: String, localizedArgs: String, $r: String, friendlyError: String,
    PANEL_MS: 200, Curve: { EaseOut: 1 }, motionAnimateParam: ms => ms };
  const page = Function(...Object.keys(deps), js + 'return new Page();')(...Object.values(deps));
  Object.assign(page, {
    state: ConnectionState.Connected, present: true, visible: true, hostId: 'h', identity: 'pair', connectionEpoch: 1, version: -1,
    isCurrentRoute: () => true, connectedTo: () => true, worktree: { id: 'tree' }, exactSession: 'A',
    service: { catalog: { peek() {} } },
    workspaceChoices: () => [],
    drawerReads: new Map(), drawerRows: [],
    views: [], tabs: [], drafts: new Drafts(), selection: {}, selectionVersion: 0, unavailableWrites: [],
    onSelection() {}, onRestoreMissing() {}, launchDraft: {}, stopTabs() {}, browserFocusRequest: 0,
    bindDrawer(dismiss) { this.dismiss = dismiss; }, coverage: [], onView(view) { this.coverage.push(view?.covered); },
    focusClears: 0, animations: [], getUIContext: () => ({
      getFocusController: () => ({ clearFocus: () => page.focusClears++ }),
      animateTo: (ms, change) => { page.animations.push(ms); change(); }
    })
  });
  for (const key of ['tabsOpen', 'launchOpen', 'detailSheetOpen', 'publishedTabs']) {
    const watch = session.match(new RegExp("@Watch\\('(\\w+)'\\) private " + key + ':'))[1];
    let value = false;
    Object.defineProperty(page, key, { get: () => value, set(v) {
      if (value !== v) { value = v; page[watch](); }
    } });
  }
  page.applyTabs(frame(tabs));
  return page;
}

test('count opens only the drawer, first Back dismisses it, and + keeps the old chat covered through Agent creation', () => {
  assert.match(session, /if \(this\.tabsOpen\) \{\s*this\.tabDrawer\(\)/);
  assert.doesNotMatch(session, /bindSheet\(\$\$this\.tabsOpen/);
  assert.match(session, /bindSheet\(\$\$this\.launchOpen, this\.newTabSheet\(\)/);
  assert.match(session, /this\.agentOpen && this\.launchOpen && this\.canLaunch\(\)/);
  assert.match(session, /hitTestBehavior\(HitTestMode\.Block\)\s*\.onClick\(\(\) => this\.setTabsOpen\(false\)\)/);
  assert.match(index, /this\.sessionDrawerOpen && !this\.compact\(\)[^]*?HitTestMode\.Block[^]*?dismissTabs/);
  const back = index.match(/\.onBackPressed\(\(\) => \{([^]*?)\n    \}\)/)[1];
  class SessionRoute {}
  const route = new SessionRoute();
  const press = Function('name', 'param', 'SessionRoute', back).bind(null, 'session', route, SessionRoute);
  for (const reducedEffects of [true, false]) {
    const page = pageFor();
    page.reducedEffects = reducedEffects;
    page.bindDrawer = dismiss => route.dismissTabs = dismiss;
    const button = page.tabsAction();
    assert.equal(button.badgeText, '3');
    button.action();
    button.action();
    assert.equal(page.focusClears, 1);
    assert.equal(page.tabsOpen, true);
    assert.equal(page.launchOpen, false);
    assert.equal(page.pane.covered, true);
    assert.equal(press(), true);
    assert.equal(press(), false);
    assert.deepEqual(page.animations, reducedEffects ? [] : [200, 200]);
    button.action();
    page.coverage.length = 0;
    page.openNewTab();
    page.agentOpen = true;
    page.openNewTab();
    button.action();
    assert.equal(page.agentOpen, true);
    assert.equal(page.launchOpen, true);
    assert.equal(page.tabsOpen, false);
    assert.ok(page.coverage.every(Boolean));
    let loads = 0;
    page.loadTabs = () => loads++;
    page.createdSession('B', 'agent');
    assert.equal(page.views[0].target, 'B');
    assert.equal(page.launchOpen, false);
    assert.equal(loads, 1);
  }
});

test('rapid changes reject retired chat and page targets, preserve drafts and ignore late row clicks', () => {
  const page = pageFor();
  const draft = page.activeDraft;
  draft.editText('A only');
  const open = () => page.tabsAction().action();
  open();
  page.chooseTab({ ...next, sessionId: 'retired' }, 'chat');
  page.chooseTab({ ...web, browserPageId: 'old' }, 'browser');
  assert.equal(page.selectionVersion, 0);
  page.chooseTab(next, 'chat');
  page.chooseTab(chat, 'chat');
  assert.equal(page.views[0].target, 'B');
  assert.equal(page.activeDraft.text, '');
  for (const [row, mode, target] of [[web, 'browser', 'page'], [chat, 'terminal', 'tty'], [chat, 'chat', 'A']]) {
    open();
    page.chooseTab(row, mode);
    assert.equal(page.views[0].target, target);
    assert.equal(page.selection.mode, mode);
    assert.equal(page.tabsOpen, false);
  }
  assert.equal(page.activeDraft, draft);
  assert.equal(page.activeDraft.text, 'A only');
  assert.equal(page.selectionVersion, 4);
});

test('unverified and hidden sessions cannot switch from stale rows and restore from the next publication', () => {
  const page = pageFor();
  const button = page.tabsAction();
  button.action();
  page.applyTabs({ ...frame([next], 2), agentSessionsUnverifiable: true });
  page.chooseTab(next, 'chat');
  assert.equal(page.tabsAction().badgeText, '0');
  assert.equal(page.views[0].target, 'A');
  page.updatePresence(false);
  button.action();
  assert.equal(page.tabsOpen, false);
  page.state = ConnectionState.Idle;
  assert.equal(page.tabsAction().enabled, false);
  page.ensureTabs = () => { page.state = ConnectionState.Connected; page.applyTabs(frame([next, chat], 3)); };
  page.updatePresence(true);
  assert.equal(page.tabsAction().badgeText, '2');
  assert.equal(page.views[0].target, 'A');
  button.action();
  page.chooseTab(next, 'chat');
  assert.equal(page.views[0].target, 'B');
});

test('menu close is single-flight, retains the tab on refusal and allows explicit choice after an exact target closes', async () => {
  const page = pageFor([chat, next]);
  let writes = 0;
  const rpc = {
    listTabs: async () => writes === 2 ? frame([next], 2) : frame([chat, next]),
    async closeSessionTab(tree, id) {
      assert.deepEqual([tree, id], ['id:tree', 'a']);
      if (++writes === 1) throw new Error('refused');
    }
  };
  page.service.rpcFor = () => rpc;
  page.runSessionMenuAction({ id: 'close', enabled: true, tabId: 'a' });
  assert.equal(page.detailSheetOpen, true);
  await Promise.all([page.submitTabAction(), page.submitTabAction()]);
  assert.equal(writes, 1);
  assert.equal(page.tabsAction().badgeText, '2');
  assert.equal(page.views[0].target, 'A');
  await page.submitTabAction();
  assert.equal(writes, 2);
  assert.equal(page.detailSheetOpen, false);
  assert.equal(page.tabsAction().badgeText, '1');
  assert.deepEqual(page.views, []);
  page.tabsAction().action();
  page.chooseTab(next, 'chat');
  assert.equal(page.views[0].target, 'B');
});

test('a single chat can open existing tools without exposing its tail, GitHub checks require a current slug', async () => {
  const page = pageFor([chat]);
  page.worktree = { id: 'tree', repoId: 'project', displayName: 'main', branch: 'refs/heads/main' };
  const repo = { id: 'project', displayName: 'Orca' };
  page.service.catalog.peek = () => ({ repos: [repo] });
  let probes = 0;
  const rpc = { workspace: { async githubRepo(id) {
    assert.equal(id, 'id:project');
    if (++probes === 1) throw Error('offline');
    return { owner: 'test', repo: 'Orca' };
  } } };
  page.service.rpcFor = () => rpc;
  const button = page.tabsAction();
  assert.equal(button.badgeText, '1');
  button.action();
  await new Promise(resolve => setImmediate(resolve));
  page.openDrawerTool('pr');
  assert.equal(page.detailSheetOpen, false);
  page.dismiss();
  for (const mode of ['git', 'files', 'pr']) {
    button.action();
    await new Promise(resolve => setImmediate(resolve));
    page.coverage.length = 0;
    page.openDrawerTool(mode);
    page.openDrawerTool('files');
    assert.equal(page.toolsMode, mode);
    assert.equal(page.detailSheet, 'workspace');
    assert.ok(page.detailSheetOpen && !page.tabsOpen && page.coverage.every(Boolean));
    page.detailSheetOpen = false;
  }
  assert.equal(probes, 2);
  assert.equal(drawer.drawerSubtitle(page.worktree, repo), 'Orca');
  assert.equal(drawer.drawerSubtitle({ ...page.worktree, branch: 'refs/heads/topic' }, repo), 'topic');
  assert.equal(drawer.drawerSubtitle(page.worktree, { displayName: 'main' }), '');
  assert.equal(drawer.drawerFiles({ id: 'folder:abc' }), true);
  assert.equal(drawer.drawerGit({ id: 'folder:abc', repoId: 'abc' }), false);
  for (const tree of [{ id: 'global-floating-terminal', repoId: 'x' }, { id: 'runtime:temp', repoId: 'x' },
    { id: 'orphan' }, { ...page.worktree, isArchived: true }]) {
    assert.equal(drawer.drawerFiles(tree), false);
    assert.equal(drawer.drawerGit(tree), false);
  }
});

test('other workspaces read only local, fresh, unambiguous cache rows and recheck targets on tap', () => {
  const methods = ['sessionWorkspaces', 'switchWorkspace'].map(name =>
    index.match(new RegExp('^  private ' + name + '\\([^]*?^  }', 'm'))[0]);
  const js = ts.transpileModule('class Host {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const ui = Function('drawerWorkspaces', 'ConnectionState', js + 'return new Host();')(drawer.drawerWorkspaces, ConnectionState);
  let now = 1;
  const catalog = new SharedCatalog(() => now);
  const tree = (id, extra) => ({ id, displayName: id, repoId: 'project', lastActivityAt: 999, ...extra });
  const route = { hostId: 'h', identity: 'pair', tree: tree('tree'), dismissTabs() {} };
  const pending = { hostId: 'h', paneKey: 'wanted', tree: tree('ask'), worktreeId: 'ask', status: 'permission', time: 2 };
  const host = { received: true, identity: 'pair', epoch: 1, lastSyncedAt: Date.now(), worktreeRows: [] };
  const feed = { online: new Map([['h', host]]), reconnecting: new Map(), cachedWorkspaceRows: AgentFeed.prototype.cachedWorkspaceRows };
  const actions = [];
  Object.assign(ui, {
    interactive: () => true, detailActive: () => true, agentFeed: feed,
    client: { catalog, rpcFor: () => ({ visibility: { visible: (_, t) => t.id !== 'hidden' } }),
      getHostSnapshot: () => ({ state: ConnectionState.Connected, connectionEpoch: 1 }) },
    openAgent(row) { actions.push(row.paneKey); route.dismissTabs = undefined; },
    openTree(t, intent, session, agent, hostId) { actions.push([hostId, t.id]); route.dismissTabs = undefined; }
  });
  const choices = () => ui.sessionWorkspaces(route, 1);
  assert.deepEqual(choices(), []);
  const list = [tree('tree'), tree('hidden'), tree('runtime:temp'), tree('foreign', { hostId: 'runtime:remote' }),
    tree('ssh', { executionHostId: 'ssh:x' }), tree('gone', { isArchived: true }), tree('dup'), tree('dup'),
    tree('first', { lastOutputAt: 82, lastActivityAt: 0 }), tree('old', { lastActivityAt: 5 }),
    tree('ask', { lastActivityAt: 1 }), tree('second', { lastActivityAt: 43 })];
  const scope = JSON.stringify(['worktrees', '', null]);
  catalog.seed('workspaces', 'old', 'h', 1, scope, { worktrees: list });
  catalog.seed('workspaces', 'pair', 'h', 2, scope, { worktrees: list });
  assert.deepEqual(choices(), []);
  catalog.seed('workspaces', 'pair', 'h', 1, scope, { worktrees: list });
  host.worktreeRows = [pending, { ...pending, worktreeId: 'old', tree: tree('old'), hostId: 'other' }];
  const rows = choices();
  assert.deepEqual(rows.map(r => r.tree.id), ['ask', 'first', 'second']);
  host.worktreeRows = [{ ...pending, paneKey: 'changed' }];
  assert.equal(ui.switchWorkspace(route, 1, rows[0]), false);
  host.worktreeRows = [pending];
  assert.equal(ui.switchWorkspace(route, 2, rows[0]), false);
  assert.equal(ui.switchWorkspace(route, 1, rows[0]), true);
  assert.equal(ui.switchWorkspace(route, 1, rows[1]), false);
  route.dismissTabs = () => {};
  assert.equal(ui.switchWorkspace(route, 1, rows[1]), true);
  assert.deepEqual(actions, ['wanted', ['h', 'first']]);
  now += 30000;
  const remote = agentActivityRows('h', 'PC', { worktrees: [
    { worktreeId: 'remote', repoId: 'r', displayName: 'remote', executionHostId: 'runtime:other',
      agents: [{ paneKey: 'remote-leaf', state: 'waiting' }] }
  ] }, true);
  host.worktreeRows = [pending, ...remote];
  assert.deepEqual(choices().map(r => r.tree.id), ['ask']);
  host.identity = 'old';
  assert.deepEqual(choices(), []);
  host.identity = 'pair';
  host.error = true;
  assert.deepEqual(choices(), []);
  assert.equal(catalog.stats().fetches, 0);
});

test('group labels count logical tabs, ordering survives updates and unconfirmed terminal state stays quiet', () => {
  const terminal = (id, state, extra) => ({ type: 'terminal', id, parentTabId: 'split', leafId: id,
    terminal: id, agentStatus: { state, ...extra } });
  const tabs = [web, { ...chat, chatStatus: { state: 'working', workingMode: 'monitoring' } },
    terminal('left', 'idle'), terminal('right', 'permission'), { ...next, chatStatus: { state: 'waiting' } },
    { type: 'markdown', id: 'md' }, { type: 'file', id: 'file' }, { ...web, id: 'duplicate' },
    { ...next, id: 'closed', closed: true }];
  const page = pageFor(tabs);
  assert.equal(page.tabsAction().badgeText, '6');
  page.tabsAction().action();
  const ids = () => page.drawerRows.map(r => r.tab.id);
  assert.deepEqual(ids(), ['left', 'right', 'b', 'a', 'web', 'md', 'file']);
  assert.deepEqual(page.drawerRows.filter(r => r.headingCount).map(r => [r.group, r.headingCount]),
    [[0, 2], [1, 1], [2, 3]]);
  assert.equal(page.drawerRows[3].state, 'monitoring');
  page.applyTabs(frame(tabs.slice().reverse(), 2));
  assert.deepEqual(ids(), ['left', 'right', 'b', 'a', 'web', 'md', 'file']);
  page.applyTabs(frame([terminal('left', 'blocked', { restoredUnconfirmed: true }),
    { ...chat, chatStatus: { state: 'working', interrupted: true } }, web], 3));
  assert.ok(page.drawerRows.every(row => row.group === 2 && !row.headingCount));
  assert.equal(page.drawerRows[0].state, '');
  assert.equal(drawer.drawerTabRows([chat], new Map())[0].headingCount, 0);
  assert.deepEqual(drawer.drawerTabRows([], new Map()), []);
});

test('only the visible tail and accepted read remove the exact dot, preserving newer and sibling activity', async () => {
  const a = { ...chat, unread: true, unreadAt: 100 };
  const b = { ...next, unread: true, unreadAt: 102 };
  const page = pageFor([a, b]);
  const controller = new ViewedActivity();
  const reads = [];
  let confirm;
  page.onView = pane => pane ? controller.sync(pane, 1, true, [], undefined, {
    read(target) { reads.push(target); return new Promise(resolve => confirm = resolve); },
    failed() {}, seen: async () => true
  }) : controller.leave();
  const open = () => page.tabsAction().action();
  open();
  page.chooseTab(b, 'chat');
  const view = page.views[0];
  page.viewVisibility(view, true);
  open();
  page.visibleTail(view, { sessionId: 'B', connectionEpoch: 1, contentVersion: 1, atTail: true });
  assert.equal(reads.length, 0);
  page.dismiss();
  assert.equal(reads[0].through, 102);
  open();
  assert.ok(page.drawerRows.every(r => r.unread));
  confirm(false);
  await new Promise(resolve => setImmediate(resolve));
  assert.ok(page.drawerRows.every(r => r.unread));
  page.dismiss();
  open();
  assert.equal(reads.length, 2);
  confirm(true);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(page.drawerRows.map(r => r.unread), [true, false]);
  page.applyTabs(frame([a, { ...b, unreadAt: 103 }], 2));
  assert.ok(page.drawerRows.every(r => r.unread));
});

test('retired read and repository responses cannot change a new connection, failure keeps tools independent', async () => {
  const a = { ...chat, unread: true, unreadAt: 24 };
  const page = pageFor([a]);
  const prior = page.pane;
  page.worktree.repoId = 'repo';
  let resolve;
  const rpc = { workspace: { githubRepo: () => new Promise(done => resolve = done) } };
  page.service.rpcFor = () => rpc;
  page.tabsAction().action();
  const oldProbe = resolve;
  page.dismiss();
  page.connectionEpoch++;
  page.drawerReads = new Map();
  page.tabsAction().action();
  const nextProbe = resolve;
  nextProbe(null);
  oldProbe({ owner: 'old', repo: 'repo' });
  prior.onReadConfirmed(24);
  await new Promise(done => setImmediate(done));
  assert.equal(page.checksAvailable, false);
  assert.equal(page.drawerRows[0].unread, true);
  page.problem = 'offline';
  page.tabsReady = false;
  assert.equal(page.tabsAction().badgeText, '0');
  page.chooseTab(chat, 'chat');
  assert.ok(page.tabsOpen);
  page.connectedTo = () => false;
  page.openDrawerTool('git');
  assert.ok(!page.detailSheetOpen && page.tabsOpen);
  page.connectedTo = () => true;
  page.openDrawerTool('files');
  assert.ok(page.detailSheetOpen && !page.tabsOpen);
});

test('narrow and wide return policies retain the original navigation owner and gesture inset', () => {
  for (const compact of [true, false]) {
    assert.equal(replaceTopDetail(compact, 'session', false, false), !compact);
  }
  for (const inset of [0, 16, 38]) {
    assert.ok(drawerScrollBottomPadding(true, inset) > drawerFabBottomPadding(inset) + 46);
    assert.equal(drawerScrollBottomPadding(false, inset), 16 + inset);
  }
  assert.match(session, /hitTestBehavior\(this.tabsOpen \? HitTestMode.None[^]*?no-hide-descendants/);
  assert.match(session, /drawerTool\('git'[^]*?drawerTool\('files'[^]*?drawerTool\('pr'[^]*?ForEach\(this.drawerRows[^]*?ForEach\(this.otherWorkspaces/);
});

test('drawer rows use a neutral active pill without checkmark and show muted close buttons on closable tabs', async () => {
  assert.doesNotMatch(session, /sys\.symbol\.checkmark/);
  assert.match(session, /if \(this\.canCloseDrawerTab\(tab\)\) \{\s*IconButton\(\{\s*glyph: \$r\('app\.media\.ui_x'\),\s*iconSize: 16,\s*muted: true,[^]*?this\.closeDrawerTab\(tab\)/);
  assert.match(session, /rgba\(0, 0, 0, 0\.08\)/);
  assert.match(session, /rgba\(255, 255, 255, 0\.12\)/);
  const page = pageFor([chat, next]);
  const toasts = [];
  page.getUIContext = () => ({
    getFocusController: () => ({ clearFocus: () => page.focusClears++ }),
    animateTo: (ms, change) => { page.animations.push(ms); change(); },
    getPromptAction: () => ({ showToast: ({ message }) => toasts.push(message) })
  });
  let writes = 0;
  let closed = false;
  const rpc = {
    listTabs: async () => closed ? frame([next], 2) : frame([chat, next]),
    async closeSessionTab(tree, id) {
      assert.deepEqual([tree, id], ['id:tree', 'a']);
      if (++writes === 1) throw new Error('refused');
      closed = true;
    }
  };
  page.service.rpcFor = () => rpc;
  page.tabsAction().action();
  assert.equal(page.canCloseDrawerTab(chat), true);
  assert.equal(page.canCloseDrawerTab(next), true);
  assert.equal(page.canCloseDrawerTab({ ...chat, isPinned: true }), false);
  await Promise.all([page.closeDrawerTab(chat), page.closeDrawerTab(chat)]);
  assert.equal(writes, 1);
  assert.equal(toasts.length, 1);
  assert.equal(page.tabsAction().badgeText, '2');
  assert.equal(page.views[0].target, 'A');
  await page.closeDrawerTab(chat);
  assert.equal(writes, 2);
  assert.equal(page.tabsAction().badgeText, '1');
  assert.equal(page.tabsOpen, true);
  assert.deepEqual(page.views, []);
  page.chooseTab(next, 'chat');
  assert.equal(page.views[0].target, 'B');
});

test('drawer tab badge uses dot spinner for working, waveform for monitoring, muted check for read done, and semantic dot otherwise', () => {
  const tabMark = session.slice(session.indexOf('  tabMark('), session.indexOf('  @Builder\n  tabRow('));
  assert.match(tabMark, /if \(agentWorking\(state\)\)[^]*?WorkingSpinnerRing\(\{ dots: true, ringSize: 10, paused: !this\.visible \|\| !this\.tabsOpen \}\)/);
  assert.match(tabMark, /else if \(agentMonitoring\(state\)\)[^]*?MonitoringWaveIcon\(\{ iconSize: 10 \}\)/);
  assert.match(tabMark, /else if \(agentSemanticStatus\(state\) === 'done' && !unread\)[^]*?app\.media\.ui_check/);
  assert.match(tabMark, /else if \(agentSemanticStatus\(state\) !== 'idle'\)[^]*?SemanticStatusDot\(\{ status: agentSemanticStatus\(state\), dotSize: 8 \}\)/);
});

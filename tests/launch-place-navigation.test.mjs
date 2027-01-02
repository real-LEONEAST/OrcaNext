import { hostConnectionDisplay } from '../entry/src/main/ets/ui/models/Presentation.ets';
import { findBotConversation, beginBotHome } from '../entry/src/main/ets/app/BotConversations.ets';
import test from 'node:test';
import { parseHiddenTabs } from '../entry/src/main/ets/ui/models/TabOrder.ets';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { preferences } from './platform/storage.mjs';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { chatPaneKey, sessionIdForPane } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { LaunchPlaceStore } from '../entry/src/main/ets/storage/LaunchPlaceStore.ets';
import { snapshots, pairingScope, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { chatMessageText } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { ChatDraft, Drafts, replaceTopDetail, SessionSelection } from '../entry/src/main/ets/ui/models/DetailState.ets';
import {
  launchDenied, launchRoot, launchTab, publishedSession, verifyLaunch
} from '../entry/src/main/ets/ui/models/LaunchPlace.ets';
import { publishedTab, reconcilePublishedTabs } from '../entry/src/main/ets/ui/models/SessionManagement.ets';

const source = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8').replaceAll('\r', '');
const index = source('pages/Index');
const ability = source('entryability/EntryAbility');
const detail = source('ui/SessionDetailPage');
const bots = source('ui/BotConversationsPage');
const groups = source('ui/BotGroupsPage');
function part(text, start, end) {
  const from = text.indexOf(start);
  const to = text.indexOf(end, from + start.length);
  assert.ok(from >= 0 && to > from, start + ' ... ' + end);
  return text.slice(from, to);
}

// Execute actual handlers with a small NavPathStack, without importing ArkUI.
function methods(code, bindings = {}, types = '') {
  const src = types + '\nclass Page {\n' + code + '\n}';
  const js = ts.transpileModule(src, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const Page = Function(...Object.keys(bindings), js + '\nreturn Page;')(...Object.values(bindings));
  return new Page();
}

const hostId = 'original';
const now = 1_700_000_000_000;
const tab = { tab: 'agents', kind: 'tab', leftAt: now, attempts: 0 };
const session = { ...tab, kind: 'session', hostId, sessionId: 'wanted' };
const bot = { ...tab, tab: 'bot', kind: 'bot', hostId, botId: 'bot-id' };
const chat = { ...bot, tab: 'feed', kind: 'bot-chat', chatId: 'stable' };
const group = { ...tab, tab: 'feed', kind: 'group', hostId, groupId: 'group' };
const targetTab = { type: 'agent-session', sessionId: session.sessionId, id: 'target-tab', title: 'chat' };
const firstTab = { ...targetTab, sessionId: 'wrong', id: 'first', isActive: true };

function desktop() {
  const profile = { hostId, name: 'same', publicKeyB64: 'original-key', hostDescriptor: { installationId: 'one' } };
  const other = { ...profile, hostId: 'other', publicKeyB64: 'other-key' };
  const host = { profile, state: ConnectionState.Connected, connectionEpoch: 4 };
  const workspace = { worktreeId: 'repo::/private/tree', agents: [{ state: 'idle', paneKey: chatPaneKey('wanted') }] };
  const env = {
    host, hosts: [other, profile], calls: [], selected: [],
    status: { runtimeId: 'runtime', hostDescriptor: { installationId: 'one' }, capabilities: [BOTS_MOBILE] },
    activity: { worktrees: [workspace] },
    tree: { id: workspace.worktreeId },
    tabs: { worktree: workspace.worktreeId, publicationEpoch: 'published', snapshotVersion: 5,
      activeTabId: firstTab.id, tabs: [firstTab, targetTab] },
    botTabs: { worktree: 'folder:folder', publicationEpoch: 'published', snapshotVersion: 5, tabs: [
      { id: 'bot-tab', type: 'agent-session', sessionId: 'live-now', agent: 'pi' },
      { id: 'legacy-tab', type: 'agent-session', sessionId: 'live-legacy', agent: 'codex' }
    ] },
    listing: { botsEnabled: true, bots: [{ id: bot.botId, name: 'same', folderWorkspaceId: 'folder' }] },
    mobile: { chats: [{ chatId: chat.chatId, liveSessionId: 'live-now', origin: 'home', closed: false }] },
    legacy: { chats: [{ id: 'stable', liveSessionId: 'live-legacy', worktreeId: 'folder:folder' }] },
    groups: [{ id: 'group', members: [] }],
    history: { group: { id: 'group', members: [] }, messages: [] }
  };
  const read = key => async (...params) => {
    env.calls.push([key, ...params]);
    if (env.before) await env.before(key);
    return key === 'tabs' && params[0] === 'id:folder:folder' ? env.botTabs : env[key];
  };
  env.rpc = {
    status: read('status'), readAgentActivity: read('activity'), readWorktree: read('tree'), listTabs: read('tabs'),
    listBots: read('listing'), readBotChatTree: read('mobile'), listBotConversations: read('legacy'),
    groups: { list: read('groups'), read: read('history') }
  };
  env.client = {
    chatTails: new ChatTailCache(),
    listHosts: () => env.hosts,
    getHostSnapshot: id => id === hostId ? env.host : undefined,
    rpcFor(id) { assert.equal(id, hostId); return env.rpc; },
    selectHost(id) { env.selected.push(id); }
  };
  return env;
}

function router(env, launch) {
  const handlers = [
    part(index, '  private interactive()', '  aboutToDisappear(): void {\n    this.navigationRequest++'),
    part(index, '  private syncRoute()', '  private foregroundChanged()'),
    part(index, '  private canShowFeedback()', '  private syncItemCounts()'),
    part(index, '  private handleBottomTabTap(', '  private openMoreTab('),
    part(index, '  private openHomeBot(', '  // Called by ViewedActivity'),
    part(index, '  private openDetail(', '  @Builder\n  diagnosticsContent()'),
    part(index, '  private selectHost(host:', '  private openHost('),
    part(index, '  onBackPress(): boolean', '  private compact()'),
    part(index, '  private receiveAgentClick()', '  private async openAgentClick('),
    part(index, '  private receivePairing()', '  private syncRoute()')
  ].join('\n');
  const page = methods(handlers, {
    SessionSelection, ConnectionState, launchRoot, launchTab, parseHiddenTabs, decodeAgentNotifyTarget: JSON.parse,
    findBotConversation, beginBotHome, pairingScope, localized: key => key, $r: key => key,
    verifyLaunch, launchDenied, ChatDraft, replaceTopDetail, sessionIdForPane,
    systemDateTime: { getUptime: Date.now, TimeType: { STARTUP: 0 } }, WorkspaceFilters: class {}
  }, part(index, 'class SessionRoute', '@Component\nstruct BotDetailPage'));
  const stack = [];
  const paths = {
    getAllPathName: () => stack.map(p => p.name), size: () => stack.length, getParamByIndex: i => stack[i]?.param,
    replacePath: path => stack.splice(-1, 1, path), pushPath: path => stack.push(path), clear: () => stack.splice(0), pop: () => stack.pop()
  };
  return Object.assign(page, {
    launch, stack, paths, launchDraft: new ChatDraft(), drafts: new Drafts(), pageVisible: true, navigationRequest: 0, section: 'feed', topRoute: '', isForeground: true, locked: false,
    privacyChecked: true, privacyAgreed: true, securityReady: true, security: { privacyAccepted: () => true },
    client: env.client, clientReady: true, metrics: { width: 420, height: 780 }, compact: () => true, tabOrder: () => [],
    hostId: 'other', agentClick: '', pairingUri: '', reportChrome() {}, syncVisibleChat() {}, syncItemCounts() {}
  });
}

function fixture(t, place = session) {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now });
  const env = desktop();
  const writes = [];
  const prefs = {
    get: async () => JSON.stringify(place),
    put: async (_, raw) => writes.push(raw ? JSON.parse(raw) : null),
    flush: async () => {}
  };
  t.mock.method(preferences, 'getPreferences', async () => prefs);
  const launch = new LaunchPlaceStore({});
  return { env, prefs, writes, launch, page: router(env, launch) };
}

test('use fresh worktree.ps and the exact published session, never the first tab or write RPCs', async () => {
  const env = desktop();
  const target = await verifyLaunch(session, env.client, () => true);
  assert.equal(target.tree, env.tree);
  assert.equal(publishedSession(target.tabs, env.tree.id, session.sessionId), targetTab);
  assert.deepEqual(env.calls, [['status'], ['activity', null], ['tree', env.tree.id], ['tabs', 'id:' + env.tree.id]]);
  assert.deepEqual(env.selected, []);
});

test('deleted, archived, mirrored, ambiguous, incomplete and unpublished sessions are rejected', async () => {
  for (const change of [
    e => e.activity.worktrees.pop(), e => e.activity.truncated = true, e => e.activity.unchanged = true,
    e => e.activity.worktrees.push(e.activity.worktrees[0]), e => e.activity.worktrees[0].isArchived = true,
    e => e.activity.worktrees[0].hostId = 'foreign', e => e.activity.worktrees[0].removing = true,
    e => e.activity.worktrees[0].agents[0].paneKey += 'spoof',
    e => e.tree.isArchived = true, e => e.tree.id = 'wrong',
    e => e.tabs.worktree = 'elsewhere', e => e.tabs.tabs.pop(), e => e.tabs.tabs.push(targetTab),
    e => e.tabs.tabs.push({ ...firstTab, id: targetTab.id }), e => e.tabs.publicationEpoch = 'none:waiting',
    e => e.tabs.agentSessionsUnverifiable = true, e => e.tabs.publicationEpoch = ''
  ]) {
    const env = desktop();
    change(env);
    assert.equal(await verifyLaunch(session, env.client, () => true), undefined, String(change));
  }
});

test('stable Bot chat resolves its new live session through mobile or legacy scoped reads, never open/create', async () => {
  const env = desktop();
  const mobile = (await verifyLaunch(chat, env.client, () => true)).chat;
  assert.equal(mobile.liveSessionId, 'live-now');
  assert.equal(mobile.agent, 'pi');
  assert.deepEqual(env.calls, [['status'], ['listing'], ['tabs', 'id:folder:folder'], ['mobile', 'bot-id']]);
  env.status.capabilities = [];
  const legacy = (await verifyLaunch(chat, env.client, () => true)).chat;
  assert.equal(legacy.liveSessionId, 'live-legacy');
  assert.equal(legacy.agent, 'codex');
  assert.deepEqual(env.calls.at(-2), ['tabs', 'id:folder:folder']);
  assert.deepEqual(env.calls.at(-1), ['legacy', 'bot-id']);
  env.legacy.chats[0].worktreeId = 'folder:foreign';
  assert.equal(await verifyLaunch(chat, env.client, () => true), undefined);
  env.calls = [];
  assert.equal((await verifyLaunch(bot, env.client, () => true)).bot.id, bot.botId);
  assert.deepEqual(env.calls, [['status'], ['listing']]);
});

test('disabled, deleted, closed or ambiguous Bot targets and mismatched groups fail closed', async () => {
  for (const change of [
    e => e.listing.botsEnabled = false, e => delete e.listing.botsEnabled, e => e.listing.bots.pop(),
    e => e.listing.bots.push(e.listing.bots[0]), e => e.mobile.chats.pop(),
    e => e.mobile.chats[0].closed = true, e => e.mobile.chats[0].run = {}, e => e.mobile.chats[0].chatId = 'different',
    e => e.mobile.chats.push(e.mobile.chats[0])
  ]) {
    const env = desktop();
    change(env);
    assert.equal(await verifyLaunch(chat, env.client, () => true), undefined, String(change));
  }
  for (const change of [e => e.groups.pop(), e => e.groups.push(e.groups[0]), e => e.history.group.id = 'other']) {
    const env = desktop();
    change(env);
    assert.equal(await verifyLaunch(group, env.client, () => true), undefined, String(change));
  }
  const env = desktop();
  assert.equal((await verifyLaunch(group, env.client, () => true)).group, env.history);
  assert.deepEqual(env.calls, [['status'], ['groups'], ['history', 'group']]);
});

test('no name matching, no reconnect. Identity, directory, RPC reference and authenticated epoch remain pinned', async () => {
  for (const change of [
    e => e.hosts.pop(), e => e.hosts.push(e.host.profile), e => e.host.state = ConnectionState.Idle,
    e => e.host.connectionEpoch = 0, e => e.status.hostDescriptor.installationId = 'two'
  ]) {
    const env = desktop();
    change(env);
    assert.equal(await verifyLaunch(session, env.client, () => true), undefined, String(change));
  }
  for (const change of [
    e => e.hosts.pop(), e => e.host.profile.publicKeyB64 = 'different', e => e.host.profile.pairedDeviceId = 'changed',
    e => e.host.profile.hostDescriptor.installationId = 'changed', e => e.rpc = { ...e.rpc },
    e => e.host.connectionEpoch++, e => e.host.state = ConnectionState.Reconnecting
  ]) {
    const env = desktop();
    env.before = async key => { if (key === 'activity') change(env); };
    assert.equal(await verifyLaunch(session, env.client, () => true), undefined, String(change));
    assert.deepEqual(env.calls, [['status'], ['activity', null]]);
  }
});

function cache(env, id = session.sessionId, homeBotId) {
  const identity = pairingScope(env.host.profile);
  env.client.chatTails.write(hostId, id, 'epoch', [{ itemId: 'msg', revision: 1, sequence: 1,
    body: { kind: 'message', role: 'assistant', text: 'Last reply' } }],
    homeBotId ? undefined : { worktreeId: env.tree.id, tabId: targetTab.id }, homeBotId, identity);
}

test('one scoped offline route with a draft survives slow status, then promotes in place after verification', async t => {
  const { env, page, writes } = fixture(t);
  const gate = Promise.withResolvers();
  env.before = key => key === 'status' ? gate.promise : undefined;
  cache(env);
  page.tryLaunch();
  await settle();
  assert.equal(chatMessageText(page.launchPreview.items[0].body), 'Last reply');
  assert.deepEqual(env.calls, [['status']]);
  assert.equal(page.stack[0].name, 'launch-preview');
  assert.deepEqual(env.selected, [hostId]);
  assert.deepEqual(writes, [{ ...session, attempts: 1 }]);
  assert.equal(page.launchCurrent(page.pendingLaunch), true);
  env.host.profile.publicKeyB64 = 'replacement';
  assert.equal(page.launchCurrent(page.pendingLaunch), false);
  env.host.profile.publicKeyB64 = 'original-key';
  page.launchDraft.editText('local draft');
  t.mock.timers.tick(6000);
  await settle();
  assert.equal(page.stack[0].name, 'launch-preview');
  assert.equal(writes.at(-1).attempts, 0);
  const preview = part(index, "if (name === 'launch-preview')", "} else if (name === 'session')");
  assert.match(preview, /ChatPane[^]*draft: this.launchDraft[^]*online: false, connectionEpoch: 0/);
  assert.doesNotMatch(preview, /onVisibleTail|onOpenItem|onView|onReady|markRead/);
  gate.resolve();
  await settle();
  assert.equal(page.launchPreview, undefined);
  assert.equal(page.stack.length, 1);
  assert.equal(page.stack[0].param.publishedSessionId, session.sessionId);
  assert.equal(page.drafts.chat(hostId, session.sessionId).text, 'local draft');
});

test('offline and timed-out previews remain readable, confirmed absence exits to the safe parent', async t => {
  const { env, page } = fixture(t);
  cache(env);
  env.host.state = ConnectionState.Idle;
  page.tryLaunch();
  await settle();
  assert.deepEqual(env.calls, []);
  assert.equal(page.stack[0].name, 'launch-preview');
  env.host.state = ConnectionState.Connected;
  env.before = async () => { throw new RpcError('timeout', 'slow'); };
  page.checkLaunch();
  await settle();
  assert.equal(page.stack[0].name, 'launch-preview');
  env.before = undefined;
  env.activity.worktrees = [];
  page.checkLaunch();
  await settle();
  assert.deepEqual(page.stack, []);
  assert.equal(page.section, 'agents');
  assert.equal(page.launchPreview, undefined);
});

for (const reason of ['permission_denied', 'repaired', 'removed', 'cleared', 'missing-tab']) {
  test('local preview cannot survive ' + reason, async t => {
    const { env, page } = fixture(t);
    cache(env);
    const gate = Promise.withResolvers();
    env.before = async key => {
      if (key === 'status') await gate.promise;
      if (reason === 'permission_denied') throw new RpcError(reason, 'denied');
    };
    page.tryLaunch();
    await settle();
    assert.equal(page.stack.length, 1);
    if (reason === 'repaired') env.host.profile.pairedDeviceId = 'new';
    if (reason === 'removed') env.hosts.pop();
    if (reason === 'cleared') env.client.chatTails.keepHosts([]);
    if (reason === 'missing-tab') env.tabs.tabs.pop();
    page.checkLaunch();
    gate.resolve();
    await settle();
    assert.equal(page.launchPreview, undefined);
    assert.deepEqual(page.stack, []);
  });
}

test('Bot preview needs exact scoped directory and a matching tail, verifies the stable id before enabling actions', async t => {
  const { env, page } = fixture(t, chat);
  const identity = pairingScope(env.host.profile);
  const key = snapshotKind('chats', identity, bot.botId);
  t.mock.method(snapshots, 'read', async (id, kind) => {
    assert.equal(id, hostId);
    assert.equal(kind, key);
    return { payload: { chats: [{ id: chat.chatId, liveSessionId: 'original-live', home: true }] } };
  });
  cache(env, 'original-live', bot.botId);
  env.host.state = ConnectionState.Reconnecting;
  page.tryLaunch();
  await settle();
  assert.equal(page.launchPreview.sessionId, 'original-live');
  assert.deepEqual(env.calls, []);
  page.launchDraft.editText('draft');
  env.host.state = ConnectionState.Connected;
  page.checkLaunch();
  await settle();
  assert.equal(page.stack.length, 1);
  assert.equal(page.stack[0].param.chat.liveSessionId, 'live-now');
  assert.equal(page.stack[0].param.selectTab, false);
  assert.equal(page.drafts.chat(hostId, 'live-now').text, 'draft');
});

test('only first interactive foreground counts. At 999ms one exact detail opens over its logical root', async t => {
  const { env, page, writes, launch } = fixture(t);
  const gate = Promise.withResolvers();
  env.before = key => key === 'tabs' ? gate.promise : undefined;
  for (const [field, value] of [
    ['isForeground', false], ['pageVisible', false], ['sheetOpen', true], ['privacyAgreed', false], ['privacyChecked', false], ['locked', true],
    ['security', undefined], ['appLock', { isLocked: () => true }], ['clientReady', false], ['metrics', { width: 0, height: 0 }]
  ]) {
    const previous = page[field];
    page[field] = value;
    page.tryLaunch();
    t.mock.timers.tick(1100);
    await settle();
    assert.equal(launch.decided, false);
    page[field] = previous;
  }
  page.tryLaunch();
  page.tryLaunch();
  await settle();
  t.mock.timers.tick(999);
  assert.deepEqual(writes, [{ ...session, attempts: 1 }]);
  assert.equal(launch.decided, true);
  gate.resolve();
  await settle();
  page.tryLaunch();
  page.syncRoute();
  assert.deepEqual(env.selected, [hostId]);
  assert.equal(page.stack.length, 1);
  assert.equal(page.section, 'agents');
  assert.equal(page.stack[0].param.publishedSessionId, 'wanted');
  assert.equal(page.stack[0].param.target, undefined);
  assert.deepEqual(writes, [{ ...session, attempts: 1 }]);
  page.popPage();
  await settle();
  assert.equal(page.stack.length, 0);
  assert.equal(writes.at(-1).tab, 'agents');
  assert.equal(writes.at(-1).kind, 'tab');
});

test('missing mapping shows its safe root and late network results cannot overwrite a new page', async t => {
  const { env, launch, page, writes } = fixture(t);
  const gate = Promise.withResolvers();
  env.before = () => gate.promise;
  page.tryLaunch();
  await settle();
  t.mock.timers.tick(1000);
  assert.equal(launch.decided, true);
  assert.equal(page.section, 'agents');
  assert.deepEqual(page.stack, []);
  page.changeSection('activity');
  gate.resolve();
  await settle();
  assert.equal(page.section, 'activity');
  assert.deepEqual(page.stack, []);
  assert.deepEqual(env.calls, [['status']]);
  assert.equal(writes.at(-1).tab, 'activity');
});

test('exactly 1s is too late for pending local I/O, and no online request or selection can escape', async t => {
  const { env, launch, page, prefs } = fixture(t);
  const gate = Promise.withResolvers();
  prefs.flush = () => gate.promise;
  cache(env);
  page.tryLaunch();
  await settle();
  assert.deepEqual(env.calls, []);
  t.mock.timers.tick(1000);
  assert.equal(launch.decided, true);
  gate.resolve();
  await settle();
  assert.deepEqual([page.stack, env.calls, env.selected], [[], [], []]);
});

test('a connecting host starts no poll, authenticates on host signal and rechecks epoch after tabs', async t => {
  const { env, page } = fixture(t);
  env.host.state = ConnectionState.Connecting;
  const gate = Promise.withResolvers();
  env.before = key => key === 'tabs' ? gate.promise : undefined;
  page.tryLaunch();
  await settle();
  t.mock.timers.tick(1500);
  assert.deepEqual(env.calls, []);
  assert.equal(page.section, 'agents');
  env.host.state = ConnectionState.Connected;
  page.checkLaunch();
  page.checkLaunch();
  await settle();
  assert.equal(env.calls.at(-1)[0], 'tabs');
  env.host.connectionEpoch++;
  gate.resolve();
  await settle();
  assert.deepEqual(page.stack, []);
  assert.deepEqual(env.selected, [hostId]);
  page.checkLaunch();
  await settle();
  assert.equal(page.stack.length, 1);
});

test('Want precedence is sticky before and after consumption. Preserve the separate 20s notification path', async t => {
  const { env } = fixture(t);
  for (const want of [{ parameters: { orcanextAgent: JSON.stringify({ hostId }) } }, { uri: 'orca://pair?code=sample' }]) {
    const launch = new LaunchPlaceStore({});
    const page = router(env, launch);
    const entry = methods(ability.slice(ability.indexOf('  private receiveAgent('), ability.lastIndexOf('}')),
      { parsePairingUri: () => true });
    entry.launch = launch;
    entry.ui = { set(k, v) { page[k === 'pairingUri' ? 'pairingUri' : 'agentClick'] = v; } };
    entry.receiveAgent(want);
    entry.receivePairing(want);
    assert.equal(launch.decided, true);
    let received;
    page.openAgentClick = target => received = target;
    page.receiveAgentClick();
    page.receivePairing();
    if (want.uri) assert.equal(page.pairingSeed, want.uri);
    else assert.deepEqual(received, { hostId });
    page.sheetOpen = false;
    page.tryLaunch();
    await settle();
    assert.deepEqual(env.calls, []);
    assert.deepEqual(page.stack, []);
  }
  assert.match(index, /openAgentClick[\s\S]+?Date\.now\(\) \+ 20000/);
  assert.ok(ability.indexOf('new LaunchPlaceStore') < ability.indexOf('this.receivePairing(want)'));
});

test('manual navigation, gestures, overlays, foreground loss, lock, destruction or removal supersede in-flight reads', async t => {
  const { env } = fixture(t);
  for (const action of [
    p => p.changeSection('activity'), p => p.changeSection('feed'), p => p.selectHost(env.host.profile),
    p => p.handleBottomTabTap('more'), p => p.openPairing(), p => p.openDiagnostics(hostId),
    p => p.openSessionFilter(), p => p.onBackPress(), p => p.navigationRequest++,
    p => p.pageVisible = false, p => p.sheetOpen = true, p => p.locked = true, p => p.isForeground = false, p => p.launch.background(), p => p.launch.dispose(),
    p => p.launch.removeHost(hostId), p => p.stack.push({ name: 'manual' }),
    p => { p.agentClick = '{}'; p.openAgentClick = () => {}; p.receiveAgentClick(); }
  ]) {
    const launch = new LaunchPlaceStore({});
    const page = router(env, launch);
    const gate = Promise.withResolvers();
    env.calls = [];
    env.before = key => key === 'activity' ? gate.promise : undefined;
    page.tryLaunch();
    await settle();
    action(page);
    const before = [page.section, ...page.stack];
    gate.resolve();
    await settle();
    page.tryLaunch();
    assert.deepEqual([page.section, ...page.stack], before, String(action));
    assert.deepEqual(env.calls, [['status'], ['activity', null]], String(action));
  }
});

test('real detail handlers bypass the preview and active tab, and return to feed if that session disappears', async t => {
  const { env, page } = fixture(t);
  page.tryLaunch();
  await settle();
  const route = page.stack[0].param;
  const selected = [];
  const view = methods([
    part(detail, '  aboutToAppear()', '  private adoptCreatedSession()'),
    part(detail, '  private applyTabSnapshot(', '  private targetReady()'),
    part(detail, '  private select(tab?', '  @Builder')
  ].join('\n'), { pairingScope, sessionIdForPane, parseAgentViewPreference: () => 'tui', publishedSession, publishedTab, reconcilePublishedTabs });
  Object.assign(view, {
    hostId, restoredTabs: route.restoredTabs, restoredSessionId: route.publishedSessionId, worktree: route.tree,
    service: { observeHosts() {}, getHostSnapshot: () => env.host }, selection: route.selection, drafts: { chat: (_, id) => ({ id }) },
    views: [], tabs: [], epoch: '', version: -1, selectedId: '',
    onSelection(id) { selected.push(id); page.sessionSelected(route, id); },
    onRestoreMissing() { page.restoreMissing(route); },
    restoreChatPreview() { assert.fail('must never look up another cached preview'); }
  });
  view.aboutToAppear();
  assert.equal(view.views[0].target, 'wanted');
  assert.equal(view.views[0].kind, 'chat');
  assert.equal(view.selection.tabId, 'target-tab');
  view.applyTabSnapshot({ ...env.tabs, snapshotVersion: 6, tabs: [firstTab] });
  assert.deepEqual(selected, ['wanted']);
  assert.deepEqual(view.views, []);
  assert.equal(page.section, 'feed');
  assert.deepEqual(page.stack, []);
});

test('publication callback ignores synthetic tabs, terminal mode and cached session ids', () => {
  const view = methods(part(detail, '  private select(tab?', '  @Builder'), { publishedTab });
  const selected = [];
  Object.assign(view, { tabs: [firstTab], views: [], selection: {}, publishedChats: true, drafts: { chat() {} },
    onSelection: id => selected.push(id) });
  view.select(targetTab, 'chat');
  view.tabs.push(targetTab);
  view.select(targetTab, 'chat');
  view.select(targetTab, 'terminal');
  view.publishedChats = false;
  view.select(firstTab, 'chat');
  assert.deepEqual(selected, ['', 'wanted', '', '']);
});

test('Bot disclosure starts collapsed even on wide screens and retains explicit selections only', () => {
  const selected = [];
  const list = methods(part(bots, '  private loadBots(', '  private loadChats(') +
    part(bots, '  private selectBot(', '  private isSelected('), { ConnectionState, ReadState: class {} });
  const listing = { botsEnabled: true, bots: [{ id: 'first' }, { id: 'chosen' }] };
  Object.assign(list, {
    hostId, wide: true, botId: '', state: ConnectionState.Connected, service: { rpcFor: () => ({}) },
    catalog: {}, botRead: { ensure: (_a, _b, _c, _d, _e, _f, apply) => apply(listing) },
    chatRead: { cancel() {} }, resetAction() {}, resetSearch() {}, acrossHosts: () => true, loadChats() {},
    onSelection: id => selected.push(id)
  });
  list.loadBots(false);
  assert.equal(list.botId, '');
  assert.deepEqual(selected.filter(Boolean), []);
  list.selectBot('chosen');
  list.loadBots(true);
  assert.equal(list.botId, 'chosen');
  list.selectBot('chosen');
  list.loadBots(true);
  assert.equal(list.botId, '');
  assert.deepEqual(selected.slice(-2), ['chosen', '']);
});

test('Bot restoration uses no target/verifyHome, and items save only their owning Bot on the actual host', async t => {
  const { env, page, writes } = fixture(t, chat);
  page.tryLaunch();
  await settle();
  assert.equal(page.stack.length, 1);
  const route = page.stack[0].param;
  assert.equal(route.chat.liveSessionId, 'live-now');
  assert.equal(route.verifyHome, false);
  assert.equal(route.target, undefined);
  assert.deepEqual(writes, [{ ...chat, attempts: 1 }]);
  page.stack.push({ name: 'bot-items', param: { hostId: 'different', bot: env.listing.bots[0],
    itemNumber: 1, questionId: 'q1', itemEventId: 'e1' } });
  page.syncRoute();
  await settle();
  assert.deepEqual(writes.at(-1), { ...bot, tab: 'feed', hostId: 'different' });
});

test('group picks report entry, topic, switch and exit without storing draft, topic or send state', async t => {
  const { page, writes } = fixture(t, group);
  page.tryLaunch();
  await settle();
  assert.equal(page.stack.length, 1);
  const route = page.stack[0].param;
  assert.equal(route.entryMode, 'room');
  const room = methods(part(groups, '  private roomKey()', '  private async load(') +
    part(groups, '  private clearPreviews()', '  private canPreview()') +
    part(groups, '  private resetZoom()', '  private setZoom(') +
    part(groups, '  private back()', '  @Builder'));
  Object.assign(room, { hostId, drafts: new Map(), attachments: [], preview: 0,
    draft: 'never persist', held: { messageId: 'pending' },
    load() {}, closePrompts() {}, onSelection: id => page.groupSelected(route, id) });
  room.pick({ id: 'group' });
  room.pick({ id: 'group' }, 'topic');
  room.pick({ id: 'next' });
  room.back();
  await settle();
  assert.deepEqual(writes, [{ ...group, attempts: 1 }, { ...group, groupId: 'next' },
    { ...tab, tab: 'bot', hostId }]);
});

test('group route preserves explicit creation, direct room and legacy list origins', () => {
  const page = methods('make(...args) { return new HostToolsRoute(...args); }', {},
    part(index, 'class HostToolsRoute', 'class BotCatalogRoute'));
  assert.equal(page.make('a').entryMode, 'list');
  assert.equal(page.make('b', '', '', 'room-id').entryMode, 'room');
  assert.equal(page.make('c', '', '', '', 'create').entryMode, 'create');
  assert.match(index, /onCreateGroup: \(hostId: string\) => this.openDetail\('bot-groups', new HostToolsRoute\(hostId, '', '', '', 'create'\)\)/);
  assert.match(index, /entryMode: \(param as HostToolsRoute\)\.entryMode/);
  assert.match(index, /bindBack: .*\.groupBack = handler/);
  assert.match(index, /onBackPressed\(\(\) => \{\s*if \(name === 'bot-groups'[^]*?return param\.groupBack\?\.\(\) \?\? false/);
  assert.match(index, /onGroupChanged: \(hostId: string, groupId: string\) => this\.refreshGroups\(hostId, groupId\)/);
  assert.match(bots, /HomeBotList\(\{ service: this\.service/);
  const route = part(index, 'BotGroupsPage({', "} else if (name === 'automations')");
  assert.match(route, /restoredGroup:[^]*?onSelection:[^]*?onBack: \(\) => \{[^]*?if \(this\.paths\.getParamByIndex\(this\.paths\.size\(\) - 1\) === param\) this\.popPage\(\);/);
  assert.doesNotMatch(route.slice(route.indexOf('onBack:')), /refreshGroups|syncHomeBots|pageReturned\(/);
  assert.match(index, /\.onShown\(\(\) => \{\s*this\.destinationVisibility\(param, true\);\s*this\.pageReturned\(\);/);
  assert.match(index, /\.onNavBarStateChange\(visible => \{\s*if \(visible\) \{\s*this\.pageReturned\(\);/);
});

test('opening a room or cancelling group creation preserves the underlying wide detail', () => {
  const page = methods(part(index, '  private openDetail(', '  private changeSection(') +
    part(index, '  private popPage()', '  aboutToDisappear()') +
    'make(...args) { return new HostToolsRoute(...args); }', { replaceTopDetail },
    part(index, 'class HostToolsRoute', 'class BotCatalogRoute'));
  const previous = { name: 'bot-chat' }, stack = [previous];
  Object.assign(page, { compact: () => false, syncRoute() {}, navigationRequest: 0, paths: {
    getAllPathName: () => stack.map(path => path.name), pushPath: path => stack.push(path),
    getParamByName: name => stack.filter(path => path.name === name).map(path => path.param),
    replacePath: path => stack.splice(-1, 1, path), pop: () => stack.pop()
  } });
  const direct = page.make('a', '', '', 'room-id');
  page.openDetail('bot-groups', direct);
  page.openDetail('bot-groups', page.make('a', '', '', '', 'create'));
  page.popPage();
  assert.equal(stack.at(-1).param, direct);
  page.popPage();
  assert.deepEqual(stack, [previous]);
});

test('both compact and wide navigation allow one create route at a time and promote a saved room', () => {
  for (const compact of [true, false]) {
    const stack = [];
    const page = methods(part(index, '  private openDetail(', '  private changeSection(') +
      part(index, '  private groupSelected(', '  private pairFromDiagnostics(') +
      'make(id) { return new HostToolsRoute(id, "", "", "", "create"); }', { replaceTopDetail },
      part(index, 'class HostToolsRoute', 'class BotCatalogRoute'));
    Object.assign(page, { compact: () => compact, syncRoute() {}, rememberPlace() {}, navigationRequest: 0,
      paths: { getAllPathName: () => stack.map(p => p.name), pushPath: p => stack.push(p),
        getParamByName: name => stack.filter(p => p.name === name).map(p => p.param) } });
    const first = page.make('a');
    for (const route of [first, page.make('a'), page.make('b')]) page.openDetail('bot-groups', route);
    assert.equal(stack.length, 1);
    assert.equal(stack[0].param, first);
    assert.equal(page.navigationRequest, 1);
    page.groupSelected(first, 'saved');
    assert.equal(first.entryMode, 'room');
    assert.equal(first.groupId, 'saved');
    page.openDetail('bot-groups', page.make('b'));
    assert.equal(stack.length, 2);
    assert.equal(stack[1].param.hostId, 'b');
  }
});

for (const compact of [true, false]) {
  test('same restored detail stays single and Back reveals its root, compact=' + compact, async t => {
    const { env, page } = fixture(t);
    page.compact = () => compact;
    page.activateRestored = route => route.restored = false;
    cache(env);
    page.tryLaunch();
    await settle();
    const route = page.stack[0].param;
    page.openDetail('session', route);
    assert.equal(route.restored, false);
    assert.equal(page.stack.length, 1);
    page.popPage();
    assert.equal(page.section, 'agents');
    assert.equal(page.stack.length, 0);
  });
}
for (const action of ['pair', 'notification', 'back', 'gesture', 'manual']) {
  test(action + ' retires the pending preview and its delayed verification', async t => {
    const { env, page } = fixture(t);
    cache(env);
    const gate = Promise.withResolvers();
    env.before = () => gate.promise;
    page.tryLaunch();
    await settle();
    assert.equal(page.stack[0].name, 'launch-preview');
    if (action === 'notification') {
      page.agentClick = '{}';
      page.openAgentClick = () => {};
      page.receiveAgentClick();
    } else if (action === 'pair') {
      page.pairingUri = 'orca://pair?code=sample';
      page.receivePairing();
    } else if (action === 'back') {
      assert.equal(page.onBackPress(), true);
    } else if (action === 'gesture') {
      page.paths.pop();
      page.syncRoute();
    } else page.changeSection('activity');
    gate.resolve();
    await settle();
    assert.equal(page.stack.length, 0);
    assert.equal(page.launchPreview, undefined);
    assert.deepEqual(env.calls, [['status']]);
    assert.equal(page.section, action === 'manual' ? 'activity' : 'agents');
  });
}

for (const compact of [true, false]) {
  test('a tap commits detail before any awaited RPC and late A cannot displace B, compact=' + compact, async t => {
    const { page, env } = fixture(t);
    page.compact = () => compact;
    const gate = Promise.withResolvers();
    env.before = () => gate.promise;
    const target = { hostId, paneKey: chatPaneKey('live-now'), worktreeId: 'folder:folder' };
    const first = page.openAgent(target);
    assert.equal(page.stack[0].name, 'opening-session');
    page.openAgent(target);
    assert.equal(page.stack.length, 1);
    t.mock.timers.tick(2000);
    const b = page.openAgent({ hostId, paneKey: chatPaneKey('wanted'), worktreeId: env.tree.id }, env.tree);
    assert.equal(page.stack.length, 1);
    assert.equal(page.stack[0].name, 'session');
    assert.equal(page.stack[0].param.tree.id, env.tree.id);
    gate.resolve();
    await Promise.all([first, b]);
    assert.equal(page.stack[0].name, 'session');
    assert.deepEqual(env.calls, [['listing']]);
    page.popPage();
    assert.equal(page.stack.length, 0);
  });
}

test('pending Bot lookup is backable, offline stays retryable, cold and warm homes never await open', async t => {
  const { page, env } = fixture(t);
  const gate = Promise.withResolvers();
  env.before = () => gate.promise;
  const target = { hostId, paneKey: chatPaneKey('live-now'), worktreeId: 'folder:folder' };
  const first = page.openAgent(target);
  page.popPage();
  gate.resolve();
  await first;
  assert.equal(page.stack.length, 0);
  env.host.state = ConnectionState.Idle;
  await page.openAgent(target);
  assert.ok(page.openingProblem);
  const opening = page.stack[0].param;
  env.host.state = ConnectionState.Connected;
  await page.resolveAgent(opening);
  assert.equal(page.stack[0].name, 'bot-chat');
  page.popPage();
  env.calls = [];
  const row = { hostId, bot: env.listing.bots[0] };
  page.openHomeBot(row);
  assert.equal(page.stack[0].name, 'home-bot-chat');
  assert.equal(page.stack[0].param.verifyHome, true);
  assert.equal(page.stack[0].param.chat.id, '');
  page.popPage();
  cache(env, 'warm', row.bot.id);
  page.openHomeBot(row);
  assert.equal(page.stack[0].param.chat.id, 'warm');
  assert.deepEqual(env.calls, []);
});

test('ordinary session subscribes only while shown, drops retired frames and resumes once per connection', async t => {
  const { env } = fixture(t);
  const view = methods(part(detail, '  private updatePresence(', '  private applyTabSnapshot('),
    { ConnectionState, pairingScope, hostConnectionDisplay, isPublishedTabSnapshot: () => true });
  const streams = [], frames = [];
  const list = Promise.withResolvers();
  const rpc = {
    listTabs: () => list.promise,
    subscribeTabs(tree, emit) {
      assert.equal(tree, 'id:' + env.tree.id);
      const stream = { emit, closed: 0, async unsubscribe() { this.closed++; } };
      streams.push(stream);
      return stream;
    }
  };
  env.client.rpcFor = () => rpc;
  let shown = false;
  Object.assign(view, { hostId, worktree: env.tree, service: env.client, visible: true, present: false,
    connectionDisplay: hostConnectionDisplay(),
    state: ConnectionState.Connected, generation: 0, startedEpoch: 0, connectionEpoch: 4, capabilityRequest: 0,
    selectionVersion: 0, isCurrentRoute: () => shown, tabsClosed() {}, readCapabilities() {}, cancelBrowserFocus() {},
    resolveProjectRepo() {},
    publishView() {}, views: [{ kind: 'chat', target: 'wanted' }], applyTabs: event => frames.push(event),
    applyTabSnapshot: () => assert.fail('late list') });
  view.ensureTabs();
  assert.equal(streams.length, 0);
  shown = true;
  view.updatePresence(true);
  view.updatePresence(true);
  view.ensureTabs();
  assert.equal(streams.length, 1);
  const frame = { type: 'snapshot', ...env.tabs };
  streams[0].emit(frame);
  for (const ms of [10000, 600000, 10]) {
    shown = false;
    view.updatePresence(false);
    view.ensureTabs();
    t.mock.timers.tick(ms);
    assert.equal(view.views[0].target, 'wanted');
    streams.at(-1).emit(frame);
    assert.equal(streams.at(-1).closed, 1);
    shown = true;
    view.updatePresence(true);
    view.updatePresence(true);
    assert.equal(streams.filter(s => !s.closed).length, 1);
  }
  env.host.connectionEpoch++;
  view.ensureTabs();
  view.ensureTabs();
  assert.equal(streams.length, 5);
  assert.equal(streams.filter(s => !s.closed).length, 1);
  streams.at(-1).emit(frame);
  list.resolve(env.tabs);
  await settle();
  assert.deepEqual(frames, [frame, frame]);
  view.aboutToDisappear();
  assert.equal(streams.every(s => s.closed === 1), true);
});

test('D2 a legacy summary without a pane opens a backable placeholder without reading another session', async t => {
  const { page, env } = fixture(t);
  const scope = pairingScope(env.host.profile);
  cache(env, 'A');
  cache(env, 'B');
  const target = { hostId, worktreeId: env.tree.id, paneKey: '', previewPairing: scope };
  env.host.state = ConnectionState.Idle;
  await page.openAgent(target, env.tree);
  assert.equal(page.stack[0].name, 'opening-session');
  const opening = page.stack[0].param;
  assert.equal(opening.preview, undefined);
  env.host.state = ConnectionState.Connected;
  await page.resolveAgent(opening);
  assert.equal(page.stack[0].name, 'opening-session');
  assert.deepEqual(env.calls, []);
  page.popPage();
  assert.equal(page.stack.length, 0);
  await page.openAgent({...target,previewPairing:'stale',paneKey:chatPaneKey('A')},env.tree);
  assert.equal(page.stack.length,0);
});

for(const value of ['replacement',''])test('opening-session preserves a new edit through the old send callback and route swap: '+value,async t=>{
  const {env,page}=fixture(t);
  cache(env);
  const scope=pairingScope(env.host.profile);
  const live=page.drafts.chat(hostId,session.sessionId,scope);
  live.editText('sent');
  live.busy=true;
  live.pendingVersion=live.version;
  const message=live.pendingSend={envelope:{clientOperationId:'op'}};
  const gate=Promise.withResolvers();
  env.before=key=>key==='tree'?gate.promise:undefined;
  const opening=page.openAgent({hostId,paneKey:chatPaneKey(session.sessionId),worktreeId:env.tree.id});
  assert.equal(page.stack.at(-1).name,'opening-session');
  const copy=page.openingDraft;
  copy.editText('first');
  copy.editText(value);
  const pane=source('ui/ChatPane');
  const sender=methods(part(pane,'  private settleSend(', '  private settlePublishedSend('));
  Object.assign(sender,{draft:live,service:{},scheduleBottom:()=>{}}).settleSend(message);
  live.busy=false;
  gate.resolve();
  await opening;
  assert.equal(page.stack.at(-1).name,'session');
  assert.equal(page.drafts.chat(hostId,session.sessionId,scope).text,value);
  assert.equal(copy.pendingSend,undefined);
  assert.equal(live.pendingSend,undefined);
});

for(const preview of [true,false])test('directory result cannot discard an independent editor before a versioned choice '+preview,async t=>{
  const {env,page}=fixture(t);
  cache(env);
  const live=page.drafts.chat(hostId,session.sessionId,pairingScope(env.host.profile));
  const gate=Promise.withResolvers();
  env.before=key=>key==='tree'?gate.promise:undefined;
  const opening=page.openAgent({hostId,paneKey:chatPaneKey(session.sessionId),worktreeId:env.tree.id});
  const copy=page.openingDraft;
  copy.editText('mine');
  live.editText('other');
  gate.resolve();
  await opening;
  assert.equal(page.stack.at(-1).name,'opening-session');
  assert.ok(copy.previewConflict);
  const version=copy.originalVersion;
  live.editText('newer');
  copy.choosePreview(preview,version);
  assert.deepEqual([copy.text,copy.originalText,copy.previewConflict],['mine','newer',true]);
  copy.choosePreview(preview,copy.originalVersion);
  assert.equal(copy.holdPreview(),false);
  assert.equal(live.text,preview?'mine':'newer');
  assert.equal(copy.text,live.text);
  await page.resolveAgent(page.stack.at(-1).param);
  assert.equal(page.stack.at(-1).name,'session');
});

for(const keep of [true,false])test('startup verification waits for composition and an explicit draft choice '+keep, async t=>{
  const {env,page}=fixture(t);
  cache(env);
  const live=page.drafts.chat(hostId,session.sessionId,pairingScope(env.host.profile));
  env.host.state=ConnectionState.Idle;
  page.tryLaunch();await settle();
  const copy=page.launchDraft;
  copy.composing=true;
  env.host.state=ConnectionState.Connected;
  page.checkLaunch();await settle();
  assert.equal(page.stack[0].name,'launch-preview');
  copy.composing=false;copy.editText('here');live.editText('there');
  page.checkLaunch();await settle();
  assert.equal(page.stack[0].name,'launch-preview');
  assert.equal(copy.previewConflict,true);
  copy.choosePreview(keep,copy.originalVersion);
  page.checkLaunch();await settle();
  assert.equal(page.stack[0].name,'session');
  assert.equal(live.text,keep?'here':'there');
});

test('discardHostPages ignores undefined and unrelated nav params while retiring target host routes', () => {
  class SessionRoute { constructor(hostId) { this.hostId = hostId; this.calls = []; this.refreshTabs = shown => this.calls.push(shown); } }
  class BotRoute { constructor(hostId) { this.hostId = hostId; this.refreshTabs = () => {}; } }
  class BotItemsRoute { constructor(hostId) { this.hostId = hostId; } }
  class OpeningSession { constructor(hostId) { this.hostId = hostId; this.generation = 0; } }
  class BotCatalogRoute { constructor(hostId) { this.hostId = hostId; } }
  class HostToolsRoute { constructor(hostId) { this.hostId = hostId; } }
  const source = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  const fn = source.match(/^  private discardHostPages\([^]*?^  }/m)?.[0];
  assert.ok(fn);
  const js = ts.transpileModule('class Page {\n' + fn + '\n}', { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const Page = Function('SessionRoute', 'BotRoute', 'BotItemsRoute', 'OpeningSession', 'BotCatalogRoute', 'HostToolsRoute', js + '\nreturn Page;')(
    SessionRoute, BotRoute, BotItemsRoute, OpeningSession, BotCatalogRoute, HostToolsRoute);
  const kept = new SessionRoute('h2');
  const dropped = new SessionRoute('h1');
  const opening = new OpeningSession('h1');
  const stack = [undefined, { unrelated: true }, dropped, kept, opening];
  let retired = 0;
  let synced = 0;
  const page = Object.assign(new Page(), {
    detailCount: { hostId: 'h1' },
    navigationRequest: 0,
    openingDraft: { retire: () => { retired++; } },
    launchDraft: { retire: () => { retired++; } },
    syncRoute: () => { synced++; },
    exitPreview: () => {},
    paths: {
      size: () => stack.length,
      getParamByIndex: i => stack[i],
      removeByIndexes: idxs => { for (const i of idxs.sort((a, b) => b - a)) stack.splice(i, 1); }
    }
  });
  page.discardHostPages('h1');
  assert.equal(page.detailCount, undefined);
  assert.equal(opening.generation, 1);
  assert.equal(retired, 1);
  assert.equal(synced, 1);
  assert.deepEqual(dropped.calls, [false]);
  assert.deepEqual(kept.calls, []);
  assert.deepEqual(stack, [undefined, { unrelated: true }, kept]);
});

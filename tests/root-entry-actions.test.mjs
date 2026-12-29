import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { agentNeedsYou, agentRunning } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { groupBotItems, isBotItemUnread, itemEventNumber } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { agentClearedKey, partitionAgentSessions } from '../entry/src/main/ets/ui/models/AgentSessionFilter.ets';
import { filterAgentSessions } from '../entry/src/main/ets/ui/models/Batch1Polish.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';

const read = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const index = read('pages/Index'), activity = read('ui/ActivityPage'), home = read('ui/HomePage');
const workspace = read('ui/WorkspaceCreateSheet'), items = read('ui/BotItemsPage'), auto = read('ui/AutomationsPage');
function part(source, start, end) {
  const a = source.indexOf(start), b = source.indexOf(end, a + start.length);
  assert.ok(a >= 0 && b > a, start + ' to ' + end);
  return source.slice(a, b);
}
function methods(code, prefix = '') {
  const deps = { $r: key => key, localized: key => key, agentNeedsYou, agentRunning, ConnectionState,
    agentClearedKey, partitionAgentSessions, filterAgentSessions, groupBotItems, isBotItemUnread, itemEventNumber };
  const js = ts.transpileModule(prefix + '\nclass Page {\n' + code + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(deps), js + '\nreturn new Page()')(...Object.values(deps));
}

const connected = hostId => ({ profile: { hostId }, state: ConnectionState.Connected, connectionEpoch: 7 });

test('Feed search stays local; starting a side chat requires an explicit selection and the same connected computer', async () => {
  const row = { key: 'b/x', hostId: 'b', bot: { id: 'x', name: 'Bot', agent: 'claude' } };
  const writes = [], opens = [];
  const feed = Object.assign(methods(part(home, '  private online()', '  @Builder\n  private startButton')), {
    hosts: [connected('a'), connected('b')], catalogRows: [],
    botHosts: [{ hostId: 'b', creation: { epoch: 7, mobile: true } }],
    onWorkspace: () => opens.push('workspace'), onSideChat: (...args) => opens.push(args),
    query: 'design', stripItems: [{ name: 'Design' }, { name: 'other' }], agentRows: []
  });
  feed.start();
  assert.deepEqual(opens, ['workspace']);
  feed.catalogRows = [row];
  feed.start();
  assert.equal(feed.startOpen, true);
  assert.equal(opens.length, 1);
  assert.deepEqual(feed.matchingBots(), [{ name: 'Design' }]);
  feed.startSideChat(row);
  assert.deepEqual(opens[1], [row, 7]);
  assert.doesNotMatch(part(index, '  feed() {', '  allActivity() {'), /sessionSubTab|onSearch:/);
  assert.match(home, /home_pair_computer[^]*?this\.addComputer\(\)/);
  let pending = Promise.withResolvers();
  const page = Object.assign(methods(part(index, '  private async startFeedChat(', '  private openHomeGroup(')), {
    section: 'feed', navigationRequest: 1, client: {
      getHostSnapshot: connected,
      rpcFor: id => ({ startBotConversation: bot => { writes.push([id, bot]); return pending.promise; } })
    }, showHomeBot: (item, chat) => opens.push([item.hostId, chat.liveSessionId])
  });
  await page.startFeedChat(row, 6);
  const stale = page.startFeedChat(row, 7);
  await page.startFeedChat(row, 7);
  page.navigationRequest++;
  pending.resolve({ sessionId: 'stale' });
  await stale;
  assert.deepEqual(writes, [['b', 'x']]);
  assert.equal(opens.length, 2);
  pending = Promise.withResolvers();
  pending.resolve({ sessionId: 'new' });
  await page.startFeedChat(row, 7);
  assert.deepEqual(opens.at(-1), ['b', 'new']);
});

test('workspace-only has no second picker, explicit launch does, a confirmed session carries its agent', async () => {
  const tree = { id: 'work' }, routes = [];
  const page = Object.assign(methods(part(index, '  private openTree(', '  private async startFeedChat('),
    'class SessionRoute { constructor(hostId, tree) { this.hostId = hostId; this.tree = tree; } }'), {
    hostId: 'active', paths: { getAllPathName: () => [] },
    openDetail: (name, route) => routes.push(route)
  });
  page.openTree(tree, 'workspace-only', '', '', 'selected');
  page.openTree(tree, 'open-existing-agent');
  page.openTree(tree, 'created-session', 'session', 'pi');
  assert.deepEqual(routes.map(route => route.launchOnOpen), [false, true, false]);
  assert.equal(routes[0].hostId, 'selected');
  assert.equal(routes[2].createdAgent, 'pi');
  assert.equal(routes[2].createdSessionId, 'session');
  assert.doesNotMatch(index, /openTree\(tree, !sessionId/);
  const events = [];
  const sheet = Object.assign(methods(part(workspace, '  private finish(', '  private agentLabel()')), {
    draft: { created: tree, agent: '' }, connected: () => true,
    createAgentFor: async () => '', onCreated: (...args) => events.push(args)
  });
  await sheet.submit();
  assert.deepEqual(events, [[tree, 'workspace-only', '', '']]);
  sheet.draft = { created: tree, agent: 'pi' };
  await sheet.submit();
  assert.equal(events.length, 1, 'a rejected launch must not close or recreate the workspace');
  assert.equal(sheet.draft.created, tree);
  sheet.createAgentFor = async () => 'ok';
  await sheet.submit();
  assert.deepEqual(events[1], [tree, 'created-session', 'ok', 'pi']);
});

function batchFixture() {
  const actions = [], rows = [];
  function add(hostId, paneKey, time, status, unread, title = 'match') {
    rows.push({ key: hostId + paneKey, hostId, paneKey, worktreeId: 'w', tree: { displayName: 'tree' },
      status, unread, paneUnread: unread, title, time });
  }
  add('a', 'done', 200, 'done', true);
  add('a', 'working', 50, 'working', false);
  add('a', 'read', 75, 'done', false);
  add('a', 'different', 300, 'done', true, 'other');
  add('b', 'done', 50, 'done', true);
  for (const status of ['waiting', 'permission', 'blocked', 'unverifiable']) {
    add('a', status, 10, status, true);
    add('a', status + '-seen', 10, status, false);
  }
  add('a', 'no-time', 0, 'done', true);
  const eligible = part(activity, 'export function eligibleActivity', '@Component').replace('export ', '');
  const page = Object.assign(methods(part(index, '  private activityRows()', '  private sessionSegmentOptions()'), eligible), {
    agentRows: rows, agentFilterHost: 'a', sessionQuery: 'match', sessionSubTab: 'sessions',
    agentsListed() { return filterAgentSessions(rows, this.agentFilterHost, this.sessionQuery, 'recent'); },
    clearedActivityKeys: [], clearedDoneKeys: [], navigationRequest: 0,
    client: {
      listHostSnapshots: () => [connected('a'), connected('b')], getHostSnapshot: connected,
      rpcFor: id => ({ clearAgentActivity: async (panes, time) => { actions.push(['clear', id, panes, time]); return true; } })
    },
    agentFeed: {
      confirmedRows: id => rows.filter(row => row.hostId === id),
      markRead: async (row, time) => actions.push(['read', row.hostId, row.paneKey, time]),
      refreshHost() {}
    }
  });
  return { page, rows, actions };
}

test('sessions scope both batch commands to the current query and computer with per-pane timestamps', async () => {
  const { page, actions } = batchFixture();
  await page.sessionMenu()[0].action();
  assert.deepEqual(actions, [['read', 'a', 'done', 200]]);
  await page.runActivityBatch('clear-done', page.sessionBatchRows(), true);
  assert.deepEqual(actions.slice(1), [['clear', 'a', ['done'], 200], ['clear', 'a', ['read'], 75]]);
  assert.equal(page.clearedDoneKeys.length, 2);
  assert.equal(page.clearedActivityKeys.length, 0);
  assert.doesNotMatch(part(index, '  private async runActivityBatch', '  private sessionSegmentOptions'),
    /delete|terminate|answer|approve|closeSession/i);
});

test('activity clears read rows independently of done, skips prompts, unknowns, missing evidence and late updates', async () => {
  const { page, actions, rows } = batchFixture();
  await page.runActivityBatch('clear-read', rows);
  assert.deepEqual(actions, [['clear', 'a', ['working'], 50], ['clear', 'a', ['read'], 75]]);
  assert.equal(page.clearedDoneKeys.length, 0);
  assert.equal(page.activityRows().length, rows.length - 2);
  actions.length = 0;
  const original = page.agentFeed.confirmedRows;
  page.agentFeed.confirmedRows = id => original(id).map(row =>
    row.paneKey === 'different' ? { ...row, time: 301 } : row);
  await page.runActivityBatch('mark-read', rows);
  assert.deepEqual(actions, [['read', 'a', 'done', 200], ['read', 'b', 'done', 50]]);
  assert.match(activity, /activity_clear_read[^]*?this\.onBatch\('clear-read', this\.visibleRows\(\)\)/);
  // The pushed destination and the shared compact/wide tab both wire the batch command.
  assert.equal(index.match(/onBatch: \(action: ActivityBatch/g).length, 2);
  assert.match(index, /tabContent\(tab: PrimarySection\)[^]*?tab === 'activity'[^]*?onBatch: \(action: ActivityBatch/);
});

test('needs-you and unread are independent and the automation action preserves any in-progress draft', () => {
  const list = Object.assign(methods(part(items, '  private itemUnread(', '  private itemBuckets()') + '\n' +
    part(items, '  private groupedItems()', '  private closedSummary()')), {
    items: [{ uid: 'seen', status: 'needs_you', lastEventId: 'e1' }, { uid: 'new', status: 'working', lastEventId: 'e4' }],
    filterMode: 'unread', seen: 2, localReadVersion: 0
  });
  assert.deepEqual(list.groupedItems().active.map(item => item.uid), ['new']);
  list.needsOnly = true;
  assert.deepEqual(list.groupedItems().needsYou.map(item => item.uid), ['seen']);
  assert.deepEqual(list.groupedItems().active, []);
  const origin = { hostId: 'h', bot: { id: 'b' }, chat: { liveSessionId: 's' } };
  const route = { hostId: 'h', bot: origin.bot, originSessionId: 's', originEpoch: 7 };
  let draft, pops = 0;
  const page = Object.assign(methods(part(index, '  private createAutomationFromItems(', '  private openBotItemChat('),
    part(index, 'function isBotChatRoute', 'class HostToolsRoute')), {
    paths: { size: () => 2, getParamByIndex: i => [origin, route][i], getAllPathName: () => ['bot-chat', 'bot-items'] },
    client: { getHostSnapshot: connected }, popPage: () => pops++,
    drafts: { chat(h, id) { assert.deepEqual([h, id], ['h', 's']); return draft; } }
  });
  draft = new ChatDraft();
  page.createAutomationFromItems(route);
  assert.equal(draft.text, 'app.string.bot_automation_prompt');
  assert.equal(draft.replacement.raw, draft.text);
  for (const fields of [{ text: ' ' }, { text: 'mine' }, { attachments: [{}] }, { fileReferences: ['x'] },
    { pendingSend: {} }, { sending: true }]) {
    draft = Object.assign(new ChatDraft(), fields);
    page.createAutomationFromItems(route);
    assert.equal(draft.text, fields.text ?? '');
    assert.equal(draft.replacement, undefined);
  }
  assert.equal(pops, 7);
  draft = new ChatDraft();
  origin.chat.liveSessionId = 'other';
  page.createAutomationFromItems(route);
  assert.equal(draft.text, '');
  assert.equal(pops, 7);
});

test('automation details separate immediate run from scoped history, edit and confirmed deletion', () => {
  const header = part(auto, '  build() {', '      Stack({ alignContent: Alignment.BottomEnd })');
  assert.match(header, /\.bindMenu\(this\.detailMenu\(\)\)/);
  assert.doesNotMatch(header, /act\('run'\)|ui_trash_2|ui_play/);
  assert.match(auto, /Button\(\$r\('app.string.auto_run_now'\)[^]*?\.height\(48\)[^]*?this\.act\('run'\)/);
  const actions = [];
  let dialog;
  const page = Object.assign(methods(part(auto, '  private detailMenu()', '  private runSummaryText(')), {
    visible: true, selected: { id: 'x' }, online: true, epoch: 1, detailScroll: { scrollTo() {} },
    prepareForm: row => actions.push(row.id), act: action => actions.push(action),
    getUIContext: () => ({ showAlertDialog: options => dialog = options })
  });
  const menu = page.detailMenu();
  menu.forEach(item => item.action());
  assert.equal(page.historyOnly, true);
  assert.deepEqual(actions, ['x']);
  dialog.primaryButton.action();
  assert.deepEqual(actions, ['x']);
  page.selected = { id: 'different' };
  dialog.secondaryButton.action();
  assert.deepEqual(actions, ['x']);
  page.detailMenu()[2].action();
  dialog.secondaryButton.action();
  assert.deepEqual(actions, ['x', 'remove']);
});

test('workspace checks an uncertain agent receipt without repeating create or switching computers', async () => {
  const pending = { envelope: { sessionId: 'previous-attempt' } };
  let tabs = [], creates = 0, epoch = 7;
  const rpc = { listTabs: async () => ({ tabs }), createAgent() { creates++; } };
  const page = Object.assign(methods(part(workspace, '  private connected()', '  private finish(')), {
    hostId: 'a', targetHost: 'a', epoch, visible: true, draft: { pendingAgent: pending },
    service: { getHostSnapshot: id => ({ ...connected(id), connectionEpoch: epoch }), rpcFor: () => rpc }
  });
  assert.equal(page.connected(), true);
  page.hostId = 'b';
  assert.equal(page.connected(), false);
  page.hostId = 'a';
  epoch++;
  assert.equal(page.connected(), false);
  epoch--;
  assert.equal(await page.createAgentFor({ id: 'w' }), '');
  assert.equal(page.draft.pendingAgent, pending);
  tabs = [{ sessionId: 'previous-attempt' }];
  assert.equal(await page.createAgentFor({ id: 'w' }), 'previous-attempt');
  assert.equal(creates, 0);
});

test('a connection change or an intervening filter change cannot expand the batch to another host', async () => {
  const { page, actions, rows } = batchFixture();
  page.client.getHostSnapshot = id => ({ ...connected(id), connectionEpoch: id === 'a' ? 8 : 7 });
  await page.runActivityBatch('mark-read', rows);
  assert.deepEqual(actions, [['read', 'b', 'done', 50]]);
  actions.length = 0;
  page.client.getHostSnapshot = connected;
  page.client.rpcFor = id => ({ clearAgentActivity: async (panes, time) => {
    actions.push([id, panes, time]);
    page.sessionQuery = 'other';
    return false;
  } });
  await page.runActivityBatch('clear-done', page.sessionBatchRows(), true);
  assert.deepEqual(actions, [['a', ['done'], 200], ['read', 'a', 'done', 200]]);
  assert.equal(page.clearedDoneKeys.length, 1);
});

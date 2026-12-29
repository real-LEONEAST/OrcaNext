import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import ts from 'typescript';
import { ViewedActivity, ViewedPane } from '../entry/src/main/ets/app/ViewedActivity.ets';
import { agentActivityRows } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_ITEMS, BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { BotItemReadStore } from '../entry/src/main/ets/storage/BotItemReadStore.ets';
import { pairingScope, snapshotKind, snapshots } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { homeBotStrip } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';
import * as BotRpc from '../entry/src/main/ets/rpc/BotRpc.ets';
import * as BotAskSession from '../entry/src/main/ets/ui/models/BotAskSession.ets';
import * as BotItemDecisions from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';
import * as BotItemActivity from '../entry/src/main/ets/ui/models/BotItemActivity.ets';
import * as BotItemDisplay from '../entry/src/main/ets/ui/models/BotItemDisplay.ets';

function compile(source, scope, target) {
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.None, target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(scope), js + '\nreturn ' + target)(...Object.values(scope));
}

function defer() {
  let resolve;
  let reject;
  const promise = new Promise((r, j) => {
    resolve = r;
    reject = j;
  });
  return { promise, resolve, reject };
}

function makeBotItemsPageClass() {
  const raw = readFileSync(new URL('../entry/src/main/ets/ui/BotItemsPage.ets', import.meta.url), 'utf8');
  const lines = raw.split(/\r?\n/);
  const cut = (fromMatch, toMatch) => {
    const start = lines.findIndex(line => line.includes(fromMatch));
    const end = lines.findIndex((line, index) => index > start && line.includes(toMatch));
    assert.ok(start >= 0 && end > start, `slice ${fromMatch}..${toMatch}`);
    return lines.slice(start, end).join('\n');
  };
  const body =
    cut('@Prop hostId:', 'private needsFilterChanged(') + '\n' +
    cut('private itemUnread(', 'private itemBuckets(') + '\n' +
    cut('private canReply(', 'private currentCard(') + '\n' +
    cut('private mediaAvailable(', 'private previewAttachment(') + '\n' +
    cut('private currentDetail(', 'private setStatus(');
  const cleaned = body.replace(/@\w+(\([^)]+\))?\s*/g, '');
  const scope = {
    ConnectionState,
    pairingScope,
    snapshotKind,
    snapshots,
    ...BotRpc,
    ...BotAskSession,
    ...BotItemDecisions,
    ...BotItemActivity,
    ...BotItemDisplay,
    $r: x => x,
    localized: x => x,
    localizedArgs: x => x,
    friendlyError: (_e, x) => x,
    sendError: (_e, x) => x,
    Scroller: class {
      y = 0;
      currentOffset() { return { yOffset: this.y }; }
      scrollTo(o) { this.y = o.yOffset; }
      scrollBy(_x, y) { this.y += y; }
    }
  };
  return compile('class Page {\n' + cleaned + '\n}', scope, 'Page');
}

function makeItem(uid, eventNum, status = 'working') {
  return {
    uid,
    title: uid,
    number: 1,
    status,
    owner: { botId: 'B' },
    lastEventId: 'e' + eventNum,
    othersLastEventId: 'e' + eventNum,
    chat: { id: '' }
  };
}

test('Blocker A: BotItemsPage marks local per-item read only after layout, tail visibility, unoccluded foreground, and matching identity', async () => {
  const Page = makeBotItemsPageClass();
  const profile = { hostId: 'H', publicKeyB64: 'SYNTHETIC', name: 'test', pairedDeviceId: 'local-test' };
  const identity = pairingScope(profile);
  const bot = { id: 'B', name: 'bot', folderWorkspaceId: 'folder:B' };
  let hostSnap = { profile, state: ConnectionState.Connected, connectionEpoch: 1 };
  const store = new BotItemReadStore(() => 10_000, 500, 60_000, false);

  let ev = 10;
  let failDetail = false;
  let movedA = false;
  const itemA = () => makeItem('A', ev);
  const itemB = makeItem('B2', 7, 'waiting');
  const rpc = {
    async status() { return { capabilities: [BOTS_ITEMS], runtimeId: 'rt-1' }; },
    async readBotItems() { return { items: [itemA(), itemB], seenEventId: 'e0' }; },
    async readBotItem(uid) {
      if (failDetail) throw new Error('show failed');
      if (uid === 'A' && movedA) return { item: { ...itemA(), owner: { botId: 'OTHER' } }, events: [] };
      return {
        item: uid === 'A' ? itemA() : itemB,
        events: Array.from({ length: ev }, (_, i) => ({
          kind: 'commented', actor: { kind: 'bot' }, id: 'e' + (i + 1), data: { text: 'note-' + i }
        }))
      };
    }
  };
  const createPage = () => {
    const p = new Page();
    p.hostId = 'H';
    p.bot = bot;
    p.embedded = true;
    p.chatConfirmed = true;
    p.service = {
      rpcFor: () => rpc,
      itemReads: store,
      getHostSnapshot: () => hostSnap,
      observeHosts: fn => { fn(); return () => {}; }
    };
    p.getUIContext = () => ({ getUIObserver: () => ({ on() {}, off() {} }) });
    p.aboutToAppear();
    return p;
  };
  const seenA = () => store.seenEventNumber(identity, 'H', 'B', 'A');
  const seenB = () => store.seenEventNumber(identity, 'H', 'B', 'B2');

  const p = createPage();
  await tick();
  assert.equal(seenA(), 0);
  assert.equal(p.itemUnread(itemA()), true);
  assert.equal(p.itemUnread(itemB), true);

  // Open A (e10): before didLayout fires, must NOT mark read
  p.viewportHeight = 300;
  p.contentHeight = 2100;
  p.itemScroll.y = 615;
  await p.select('A');
  assert.ok(p.afterLayout);
  assert.equal(seenA(), 0, 'must not mark read before didLayout');
  assert.equal(p.itemUnread(itemA()), true);

  // After didLayout fires at tail: immediately marks A at 10, leaves sibling B unread
  p.afterLayout();
  assert.equal(seenA(), 10);
  assert.equal(seenB(), 0);
  assert.equal(p.itemUnread(itemA()), false);
  assert.equal(p.itemUnread(itemB), true);

  // Scroll up to read history (following=false), then e11 arrives -> must stay at 10 and unread
  p.itemScroll.y = 154;
  p.trackPosition();
  assert.equal(p.following, false);
  ev = 11;
  await p.refresh();
  assert.equal(seenA(), 10, 'must not mark newer event read while scrolled up in history');
  assert.equal(p.itemUnread(itemA()), true);
  assert.equal(p.afterLayout, undefined);

  // Scroll back down to tail -> now e11 is visible and confirmed
  p.itemScroll.y = 1800;
  p.trackPosition();
  assert.equal(p.following, true);
  assert.equal(seenA(), 11);
  assert.equal(p.itemUnread(itemA()), false);

  // Attachment preview open while at tail, e12 arrives and even if didLayout runs -> must stay at 11
  p.previewOpen = true;
  ev = 12;
  await p.refresh();
  p.afterLayout?.();
  assert.equal(seenA(), 11, 'must not mark read while attachment preview covers content');
  assert.equal(p.itemUnread(itemA()), true);

  // Close attachment preview -> now e12 is exposed and confirmed
  p.previewOpen = false;
  p.confirmVisibleItemRead();
  assert.equal(seenA(), 12);
  assert.equal(p.itemUnread(itemA()), false);

  // Background arrival e13 must not advance
  p.active = false;
  ev = 13;
  p.requestRefresh();
  await p.refresh();
  assert.equal(seenA(), 12);
  assert.equal(p.itemUnread(itemA()), true);

  // Detail failure while list succeeds must not advance and must block detail reply/status
  p.active = true;
  failDetail = true;
  await p.refresh();
  assert.equal(seenA(), 12);
  assert.equal(p.canReply(), false);
  assert.equal(p.canChangeStatus('A'), false);
  failDetail = false;

  // Fast switch A -> B while stale A read/layout resolves must never mark B or cross identity
  const p2 = createPage();
  await tick();
  await p2.select('A');
  const staleLayout = p2.afterLayout;
  await p2.select('B2');
  staleLayout?.();
  assert.equal(seenB(), 0, 'stale A layout callback must not mark B read before B layout');
  p2.afterLayout?.();
  assert.equal(seenB(), 7);

  // Moved item must not advance or enable writes
  movedA = true;
  await p2.select('A');
  assert.equal(seenA(), 12);
  assert.equal(p2.canReply(), false);
  p2.aboutToDisappear();
  p.aboutToDisappear();
});

test('Blocker B: BotItemsPage independently confirms opened detail when list refresh is superseded, while keeping offline/error/list-level guards', async () => {
  const Page = makeBotItemsPageClass();
  const profile = { hostId: 'H', publicKeyB64: 'SYNTHETIC', name: 'test', pairedDeviceId: 'local-test' };
  const bot = { id: 'B', name: 'bot', folderWorkspaceId: 'folder:B' };
  let hostSnap = { profile, state: ConnectionState.Connected, connectionEpoch: 1 };
  const store = new BotItemReadStore(() => 10_000, 500, 60_000, false);

  const itemA = makeItem('A', 10);
  const itemB = makeItem('B2', 7, 'waiting');
  let listWait;
  let capsList = [BOTS_ITEMS];
  const rpc = {
    async status() { return { capabilities: capsList, runtimeId: 'rt-1' }; },
    async readBotItems() {
      if (listWait) await listWait.promise;
      return { items: [itemA, itemB], seenEventId: 'e0' };
    },
    async readBotItem(uid) {
      return { item: uid === 'A' ? itemA : itemB, events: [] };
    }
  };
  const createPage = () => {
    const p = new Page();
    p.hostId = 'H';
    p.bot = bot;
    p.embedded = true;
    p.chatConfirmed = true;
    p.service = {
      rpcFor: () => rpc,
      itemReads: store,
      getHostSnapshot: () => hostSnap,
      observeHosts: fn => { fn(); return () => {}; }
    };
    p.getUIContext = () => ({ getUIObserver: () => ({ on() {}, off() {} }) });
    p.aboutToAppear();
    return p;
  };

  // Same mounted page: open A -> return to list (list RPC pending) -> tap B2 immediately
  const p = createPage();
  await tick();
  await p.select('A');
  p.afterLayout?.();
  listWait = defer();
  await p.select('');
  await tick();
  assert.equal(p.revalidating, true);
  assert.equal(p.stale, true);

  await p.select('B2');
  listWait.resolve();
  listWait = undefined;
  await tick();
  assert.equal(p.page?.item.uid, 'B2');
  assert.equal(p.stale, false);
  assert.equal(p.loading, false);
  assert.equal(p.problem, '');
  assert.equal(p.canReply(), true);
  assert.equal(p.canChangeStatus('B2'), true);
  assert.equal(p.canChangeStatus('A'), false, 'must never authorize writing to A while viewing B2');
  assert.equal(p.listStale, true, 'list-level actions stay gated until list itself is confirmed');

  // Reopened page: tap A while initial list verification is in flight
  p.aboutToDisappear();
  listWait = defer();
  const p2 = createPage();
  await tick();
  await p2.select('A');
  listWait.resolve();
  listWait = undefined;
  await tick();
  assert.equal(p2.page?.item.uid, 'A');
  assert.equal(p2.stale, false);
  assert.equal(p2.canReply(), true);
  assert.equal(p2.canChangeStatus('A'), true);

  // Offline / disconnected / missing capability must still block writes
  hostSnap = { profile, state: ConnectionState.Reconnecting, connectionEpoch: 1 };
  p2.state = ConnectionState.Reconnecting;
  assert.equal(p2.canReply(), false);
  assert.equal(p2.canChangeStatus('A'), false);

  hostSnap = { profile, state: ConnectionState.Connected, connectionEpoch: 2 };
  p2.state = ConnectionState.Connected;
  p2.epoch = 2;
  capsList = [];
  await p2.select('A');
  assert.equal(p2.canReply(), false, 'missing BOTS_ITEMS capability must block writes');
  assert.equal(p2.canChangeStatus('A'), false);
  p2.aboutToDisappear();
});

test('C2: stale in-flight bots.list cannot overwrite botDefaults after updateBot', async () => {
  const hold = defer();
  let listCount = 0;
  let sentParams;
  const bot = { id: 'B', name: 'bot', agent: 'codex', folderWorkspaceId: 'folder:B' };
  const session = {
    state: ConnectionState.Connected,
    connectionEpoch: 1,
    async call(method, params) {
      if (method === 'bots.list') return ++listCount === 1 ? hold.promise : { bots: [{ ...bot, agent: 'claude' }] };
      if (method === 'bots.update') return { bot: { ...bot, agent: 'claude' } };
      if (method === 'bots.session.start') { sentParams = params; return { sessionId: 's1' }; }
      throw new Error('unexpected ' + method);
    }
  };
  const rpc = new RuntimeRpc(session, {});
  const old = rpc.listBots();
  await rpc.updateBot('B', { agent: 'claude' });
  await rpc.listBots();
  hold.resolve({ bots: [{ ...bot, agent: 'codex' }] });
  await old;
  await rpc.startBotConversation('B', 'codex');
  assert.deepEqual(sentParams, { botId: 'B', agent: 'codex' });
});

test('C3: markCatalogStale during in-flight tree read triggers a fresh reconciliation and avoids caching stale unread', async () => {
  let reads = 0;
  const hold = defer();
  const session = {
    state: ConnectionState.Connected,
    connectionEpoch: 1,
    async call() {
      return ++reads === 1 ? hold.promise : { chats: [{ chatId: 's', unread: false }] };
    }
  };
  const rpc = new RuntimeRpc(session, {});
  const first = rpc.readBotChatTree('B');
  rpc.markCatalogStale('botConversations', 'tree:B');
  const second = rpc.readBotChatTree('B');
  hold.resolve({ chats: [{ chatId: 's', unread: true }] });
  await Promise.all([first, second]);
  const third = await rpc.readBotChatTree('B');
  assert.equal(reads, 2);
  assert.equal(third.chats[0].unread, false);
});

test('C4: ViewedActivity retries failed read confirmation on re-exposure with a strict bound and no tight loop', async () => {
  const view = new ViewedPane('H', 1, 'folder:B', 'S');
  view.bot = { id: 'B', name: 'bot', folderWorkspaceId: 'folder:B' };
  view.chat = { id: 'S', liveSessionId: 'S', activityUnread: true, turnDone: { at: 10, paneKey: view.paneKey } };
  const controller = new ViewedActivity();
  let calls = 0;
  let failedCount = 0;
  let ok = false;
  const actions = {
    async read() { calls++; return ok; },
    async seen() { return true; },
    failed() { failedCount++; }
  };
  view.visible = true;
  view.tail({ sessionId: 'S', connectionEpoch: 1, contentVersion: 1, atTail: true });
  controller.sync(view, 1, true, [], undefined, actions);
  await tick();
  assert.equal(calls, 1);
  assert.equal(failedCount, 1);
  // Continuous sync in same exposure must not tight-loop
  controller.sync(view, 1, true, [], undefined, actions);
  await tick();
  assert.equal(calls, 1);
  // Re-exposure retries up to bound (3 total)
  controller.sync(view, 1, false, [], undefined, actions);
  controller.sync(view, 1, true, [], undefined, actions);
  await tick();
  controller.sync(view, 1, false, [], undefined, actions);
  controller.sync(view, 1, true, [], undefined, actions);
  await tick();
  controller.sync(view, 1, false, [], undefined, actions);
  controller.sync(view, 1, true, [], undefined, actions);
  await tick();
  assert.equal(calls, 3, 'bounded to 3 retries while permanently failing');

  // Next version gets its own budget and succeeds
  ok = true;
  view.chat.turnDone.at = 11;
  view.tail({ sessionId: 'S', connectionEpoch: 1, contentVersion: 2, atTail: true });
  controller.sync(view, 1, true, [], undefined, actions);
  await tick();
  assert.equal(calls, 4);
  controller.leave();
});

test('C5: worktreeRows with idle evidence suppresses stale replying on HomeBotStrip without leaking idle into default feed', () => {
  const reply = {
    worktrees: [{ worktreeId: 'folder:B', agents: [{ paneKey: 'p', activity: { status: 'idle', sortAt: 200 } }] }]
  };
  const defaultRows = agentActivityRows('H', 'host', reply);
  const worktreeRows = agentActivityRows('H', 'host', reply, true);
  assert.equal(defaultRows.length, 0);
  assert.equal(worktreeRows.length, 1);
  const row = { hostId: 'H', bot: { id: 'B', name: 'bot', folderWorkspaceId: 'folder:B' }, liveState: 'replying', lastActiveAt: 100 };
  const fromWorktree = homeBotStrip([row], [], worktreeRows, { keys: [], folded: [] }, new Set())[0];
  assert.equal(fromWorktree.status, 'idle');
  const homePageSrc = readFileSync(new URL('../entry/src/main/ets/ui/HomePage.ets', import.meta.url), 'utf8');
  const indexSrc = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  assert.match(homePageSrc, /stripAgentRows/);
  assert.match(indexSrc, /stripAgentRows:\s*this\.workspaceAgents/);
});

test('C1: reopening chat switcher drawer without changes sends zero redundant RPCs while forced refresh still reloads', async () => {
  const index = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  const block = (a, b) => {
    const from = index.indexOf(a);
    const end = index.indexOf(b, from + 1);
    assert.ok(from >= 0 && end > from, `missing ${a}..${b}`);
    return index.slice(from, end);
  };
  const counts = {};
  const session = {
    state: ConnectionState.Connected,
    connectionEpoch: 1,
    async call(method) {
      counts[method] = (counts[method] ?? 0) + 1;
      if (method === 'status.get') return { capabilities: [BOTS_ITEMS, BOTS_MOBILE] };
      if (method === 'bots.chatTree') return { chats: [{ chatId: 's0', liveSessionId: 's0', title: 'Main', origin: 'home' }] };
      if (method === 'session.tabs.list') return { worktree: 'id:folder:B', publicationEpoch: 'p1', tabs: [] };
      return {};
    },
    subscribe() { return { async unsubscribe() {} }; }
  };
  const rpc = new RuntimeRpc(session, {});
  const bot = { id: 'B', name: 'bot', folderWorkspaceId: 'folder:B' };
  const BotConv = await import('../entry/src/main/ets/app/BotConversations.ets');
  const Drawer = compile(
    'class Drawer {\n' +
      block('private setChatsOpen(', 'private switcherPartition(') +
      block('private async loadBotChats(', 'private openSourceChat(') +
      block('private loadBotTabs(', '// Called as soon as the tree arrives') +
    '\n}',
    {
      ConnectionState,
      BOTS_ITEMS,
      BOTS_MOBILE,
      readBotDirectory: BotConv.readBotDirectory,
      readBotTabsResult: BotConv.readBotTabsResult,
      botFolderWorktreeTarget: BotRpc.botFolderWorktreeTarget,
      sameBotTabOwner: () => true,
      verifiedBotChat: () => ({ id: 's0', liveSessionId: 's0' })
    },
    'Drawer'
  );
  let itemRefreshes = 0;
  const drawer = Object.assign(new Drawer(), {
    visible: true, present: true, isCurrentRoute: () => true, state: ConnectionState.Connected,
    epoch: 1, chatsEpoch: -1, verifiedEpoch: -1, chatsRequest: 0,
    route: { hostId: 'H', bot, shown: true, chat: { id: 's0', liveSessionId: 's0' } },
    service: { rpcFor: () => rpc }, reducedEffects: true, chatsOpen: false,
    drawerInventory: () => ({ historyChats: [], activeChats: [] }),
    onItemsChanged: () => { itemRefreshes++; },
    tabRequest: 0, syncTabOwner: () => bot, tabOwner: () => bot, watchBotTabs: () => {},
    loadWebTabs: () => {}, acceptTarget: () => true, applyBotTabs(t) { this.botTabs = t; },
    publishView: () => {}, catalogChatId: () => ''
  });
  for (let i = 0; i < 3; i++) {
    drawer.setChatsOpen(true);
    for (let j = 0; j < 12; j++) await tick();
    drawer.setChatsOpen(false);
  }
  assert.equal(itemRefreshes, 1, 'drawer reopen must not force itemCounts refresh on verified epoch');
  assert.equal(counts['status.get'], 1, 'drawer reopen must reuse hostCapabilities');
  assert.equal(counts['session.tabs.list'], 1, 'drawer reopen must not force tabs reload when unchanged');
  assert.equal(counts['bots.chatTree'], 1, 'drawer reopen must not force chatTree reload when unchanged');
  await drawer.loadBotChats(true);
  assert.equal(counts['bots.chatTree'], 2, 'forced/realtime refresh still reloads chatTree');
});

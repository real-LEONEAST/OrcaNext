import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import ts from 'typescript';
import { readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { agentActivityRows, chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE, botFolderWorktreeTarget, collectBotLiveEvidence, countRunningWorkers, summarizeBotLive } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  botDrawerTabCount,
  botTabsNeedingYou,
  buildBotDrawerInventory,
  closeFallbackTarget,
  drawerFabBottomPadding,
  drawerScrollBottomPadding,
  isCurrentBotChat,
  mergeDrawerWebTabs,
  partitionBotDrawerChats,
  safeGestureInset,
  sheetGestureInset,
  tabBadgeText
} from '../entry/src/main/ets/ui/models/DrawerTabs.ets';
import { homeBotStrip, stripCellWidth } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';
import { SPINNER_CYCLE_MS } from '../entry/src/main/ets/ui/theme/Motion.ets';
import { safeWindow } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');

function relativeLuminance(hex) {
  const clean = hex.replace('#', '');
  const rgb = clean.length === 8 ? clean.slice(2) : clean;
  const channels = [0, 2, 4].map(offset => {
    const value = parseInt(rgb.slice(offset, offset + 2), 16) / 255;
    return value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function contrastRatio(a, b) {
  const l1 = relativeLuminance(a);
  const l2 = relativeLuminance(b);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

test('summarizeBotLive separates Bot replying, running workers, needs-you workers, closed rows and official unread', () => {
  assert.equal(countRunningWorkers([{ state: 'running' }, { state: 'needs-you' }], 2), 1);
  assert.equal(countRunningWorkers([{ state: 'needs-you' }], 3), 2);
  assert.equal(countRunningWorkers([{ state: 'needs-you' }], 1), 0);
  assert.equal(countRunningWorkers(undefined, 2), 2);

  // Dispatched worker with unread reply: idle Bot, 0 replying, 1 worker, unread=true
  const dispatchedUnread = summarizeBotLive([
    {
      chatId: 'home', title: 'Home', origin: 'home', closed: false, live: 'idle',
      running: [{ state: 'running', title: 'Worker A' }], runningTotal: 1,
      unread: true, unseen: false, lastActiveAt: 5000, preview: '已派发给 Worker'
    }
  ], 0);
  assert.deepEqual(dispatchedUnread, {
    state: 'idle', needsYouCount: 0, workingCount: 0, workerCount: 1, unread: true,
    preview: '已派发给 Worker', lastActiveAt: 5000
  });

  // Dispatched worker after user read the Bot's reply: idle Bot, NOT green/unread
  const dispatchedRead = summarizeBotLive([
    {
      chatId: 'home', title: 'Home', origin: 'home', closed: false, live: 'idle',
      running: [{ state: 'running' }], runningTotal: 1,
      unread: false, unseen: true, lastActiveAt: 5100
    }
  ], 0);
  assert.equal(dispatchedRead.state, 'idle');
  assert.equal(dispatchedRead.workingCount, 0);
  assert.equal(dispatchedRead.workerCount, 1);
  assert.equal(dispatchedRead.unread, false, 'unseen-only or dispatched-only must never masquerade as unread');

  // Idle Bot with a needs-you worker: needs-you wins, never counted as replying or running worker
  const waitingWorker = summarizeBotLive([
    {
      chatId: 'home', title: 'Home', origin: 'home', closed: false, live: 'idle',
      running: [{ state: 'needs-you', title: 'Ask' }], runningTotal: 1, unread: false
    }
  ], 0);
  assert.equal(waitingWorker.state, 'needs-you');
  assert.equal(waitingWorker.workingCount, 0);
  assert.equal(waitingWorker.workerCount, 0);

  // Closed chats and terminal run rows cannot trigger spinning, needs-you, workers, or unread
  const closedAndRun = summarizeBotLive([
    { chatId: 'old', title: 'Old', origin: 'home', closed: true, live: 'replying', runningTotal: 2, unread: true, lastActiveAt: 100, preview: '旧内容' },
    { chatId: 'term', title: 'Run', origin: 'automation', closed: false, run: {}, live: 'needs-you', runningTotal: 1, unread: true }
  ], 0);
  assert.equal(closedAndRun.state, 'idle');
  assert.equal(closedAndRun.workingCount, 0);
  assert.equal(closedAndRun.workerCount, 0);
  assert.equal(closedAndRun.unread, false);
  assert.equal(closedAndRun.preview, '旧内容');
});

test('HomeBots + homeBotStrip transition cleanly: replying -> dispatched unread green dot -> read idle with worker progress', async () => {
  const bot = { id: 'b1', name: 'Helper', folderWorkspaceId: 'w1' };
  let chats = [{ chatId: 'home', origin: 'home', closed: false, live: 'replying', unread: false, lastActiveAt: 10 }];
  const rpc = {
    listBots: async () => ({ bots: [bot], botsEnabled: true, needsYou: {} }),
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async () => ({ chats })
  };
  let latestRows = [];
  const catalog = new HomeBots({ rpcFor: () => rpc }, rows => { latestRows = rows; });
  const host = { profile: { hostId: 'h1', name: 'Mac' }, connectionEpoch: 1, state: ConnectionState.Connected };
  const pins = { keys: [], folded: [] };
  const strip = (agents = [], offline = new Set()) => homeBotStrip(latestRows, [], agents, pins, offline)[0];

  // Phase 1: Bot itself replying -> spinning
  catalog.sync([host], false, true);
  await flush();
  await flush();
  assert.equal(strip().status, 'working');
  assert.equal(strip().hasUnread, false);

  // Phase 2: Bot dispatches worker & finishes turn (unread) -> stops spinning, shows green dot, keeps workerCount=1
  chats = [{
    chatId: 'home', origin: 'home', closed: false, live: 'idle', unread: true,
    running: [{ state: 'running', key: 'w-1' }], runningTotal: 1, lastActiveAt: 20
  }];
  catalog.refreshLive('h1', ['b1']);
  await flush();
  await flush();
  const monitoringAgent = { hostId: 'h1', worktreeId: 'folder:w1', paneKey: chatPaneKey('home'), status: 'monitoring', unread: true, time: 20 };
  const childWorkerAgent = { hostId: 'h1', worktreeId: 'folder:w1', paneKey: 'worker-pane', parentPaneKey: chatPaneKey('home'), status: 'working', unread: false, time: 21 };
  const dispatched = strip([monitoringAgent, childWorkerAgent]);
  assert.equal(dispatched.status, 'unread');
  assert.equal(dispatched.hasUnread, true);
  assert.equal(dispatched.workerCount, 1);

  // Phase 3: User reads chat -> green dot clears immediately, STILL idle (no spinning), worker progress preserved
  chats = [{ ...chats[0], unread: false }];
  catalog.refreshLive('h1', ['b1']);
  await flush();
  await flush();
  const readState = strip([{ ...monitoringAgent, status: 'done', unread: false }, childWorkerAgent]);
  assert.equal(readState.status, 'idle');
  assert.equal(readState.hasUnread, false);
  assert.equal(readState.workerCount, 1);

  // Phase 4: Child worker asks a question -> needs-you prompt surfaces immediately
  const childNeedsYou = strip([{ ...monitoringAgent, status: 'done', unread: false }, { ...childWorkerAgent, status: 'waiting' }]);
  assert.equal(childNeedsYou.status, 'needs-you');

  // Phase 5: Bot replying while another chat has unread -> coexistence keeps both working ring and hasUnread=true
  chats = [
    { chatId: 'home', origin: 'home', closed: false, live: 'replying', unread: false, lastActiveAt: 30 },
    { chatId: 'side', origin: 'side', closed: false, live: 'idle', unread: true, lastActiveAt: 25 }
  ];
  catalog.refreshLive('h1', ['b1']);
  await flush();
  await flush();
  const coexisting = strip([]);
  assert.equal(coexisting.status, 'working');
  assert.equal(coexisting.hasUnread, true);

  // Phase 6: Paused or offline never leaks unread green dot
  const pausedRow = { ...latestRows[0], workingCount: 0, liveState: 'idle', unread: true, bot: { ...bot, paused: true } };
  assert.equal(homeBotStrip([pausedRow], [], [monitoringAgent], pins)[0].status, 'paused');
  assert.equal(homeBotStrip([pausedRow], [], [monitoringAgent], pins)[0].hasUnread, false);
  const offlineRow = { ...latestRows[0], workingCount: 0, liveState: 'idle', unread: true };
  assert.equal(homeBotStrip([offlineRow], [], [monitoringAgent], pins, new Set(['h1']))[0].status, 'offline');
  assert.equal(homeBotStrip([offlineRow], [], [monitoringAgent], pins, new Set(['h1']))[0].hasUnread, false);
  catalog.stop();
});

test('readBotConversations distinguishes Bot replying from worker-only runs and preserves light/dark green dot contrast', async () => {
  const bot = { id: 'b', name: 'Bot', folderWorkspaceId: 'f' };
  const chats = await readBotConversations({
    readBotChatTree: async () => ({
      chats: [
        { chatId: 'reply', origin: 'home', closed: false, live: 'replying', running: [] },
        { chatId: 'workerOnly', origin: 'side', closed: false, live: 'idle', running: [{ state: 'running' }], runningTotal: 1 },
        { chatId: 'askWorker', origin: 'side', closed: false, live: 'idle', running: [{ state: 'needs-you' }], runningTotal: 1 },
        { chatId: 'closedChat', origin: 'side', closed: true, live: 'replying', running: [{ state: 'running' }], runningTotal: 1 }
      ]
    })
  }, bot, true);
  assert.equal(chats[0].replying, true);
  assert.equal(chats[0].runningWorkers, 0);
  assert.equal(chats[1].replying, false);
  assert.equal(chats[1].runningWorkers, 1);
  assert.equal(chats[1].working, true);
  assert.equal(chats[2].replying, false);
  assert.equal(chats[2].runningWorkers, 0);
  assert.equal(chats[2].needsYou, true);
  assert.equal(chats[3].replying, false);
  assert.equal(chats[3].runningWorkers, 0);
  assert.equal(chats[3].working, false);

  // Light/dark unread dot contrast and small strip widths
  for (const mode of ['base', 'dark']) {
    const colors = new Map(JSON.parse(read(`entry/src/main/resources/${mode}/element/color.json`)).color.map(c => [c.name, c.value]));
    assert.ok(contrastRatio(colors.get('orca_status_done'), colors.get('orca_grouped')) >= 3.0, `${mode} strip contrast`);
    assert.ok(contrastRatio(colors.get('orca_status_done'), colors.get('orca_panel')) >= 3.0, `${mode} list contrast`);
  }
  for (const width of [240, 320, 390, 640]) {
    const cell = stripCellWidth(width, 4, true);
    const scale = Math.min(1, Math.max(0, cell - 4) / 64);
    assert.ok(scale > 0.7 && scale <= 1, `width=${width} scale=${scale}`);
  }
  const index = read('entry/src/main/ets/pages/Index.ets');
  const switcherRow = index.slice(index.indexOf('  private switcherChatRow('), index.indexOf('  @Builder\n  chatSwitcherDrawer('));
  assert.doesNotMatch(switcherRow, /SemanticStatusDot\(\{ status: 'done'/);
  assert.match(switcherRow, /sys\.symbol\.checkmark/);
});

test('WorkingSpinnerRing stops on background/hidden, flushes 0 before restart from 360, avoids duplicate stacking and keeps reduced motion', () => {
  const source = read('entry/src/main/ets/ui/primitives/StatusIndicator.ets');
  const body = source.split('export struct WorkingSpinnerRing {')[1];
  const methods = body.slice(body.indexOf('  aboutToAppear()'), body.indexOf('  build() {'));
  const js = ts.transpileModule('class Ring { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const calls = [];
  const animateTo = (options, action) => {
    calls.push({ ...options });
    action();
  };
  const Ring = Function('shouldAnimateMotion', 'SPINNER_CYCLE_MS', 'Curve', js + ';return Ring;')(
    (reduced, paused) => !reduced && !paused, SPINNER_CYCLE_MS, { Linear: 'linear' });
  const ring = Object.assign(new Ring(), {
    mounted: false, running: false, areaVisible: true, foreground: true, startFailures: 0,
    angle: 0, paused: false, forceStatic: false, reducedEffects: false, ringSize: 64, strokeWidth: 2.5,
    getUIContext: () => ({ animateTo })
  });

  ring.aboutToAppear();
  ring.syncAnimation();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].duration, 1000);
  assert.equal(calls[0].iterations, -1);
  assert.equal(ring.angle, 360);

  // Duplicate syncAnimation while already running must not stack animations
  ring.syncAnimation();
  assert.equal(calls.length, 1);

  // Immediate onVisibleAreaChange(true) while angle is 360 must reset to 0 first so ArkUI cannot elide 360->360
  ring.visibilityChanged(true);
  assert.equal(calls.length, 3);
  assert.equal(calls[1].duration, 0);
  assert.equal(calls[2].duration, 1000);
  assert.equal(calls[2].iterations, -1);

  // App backgrounding stops animation and resets angle
  ring.foreground = false;
  ring.syncAnimation();
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);
  assert.equal(calls.at(-1).duration, 0);

  // Hidden while returning to foreground stays stopped until visible again
  ring.visibilityChanged(false);
  ring.foreground = true;
  ring.syncAnimation();
  assert.equal(ring.running, false);

  const beforeVisible = calls.length;
  ring.visibilityChanged(true);
  assert.equal(ring.running, true);
  assert.equal(calls.length, beforeVisible + 1, 'clean 0-degree state starts with one infinite animation');
  assert.equal(calls.at(-1).iterations, -1);

  // Reduced motion always stays static
  ring.reducedEffects = true;
  ring.syncAnimation();
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);

  ring.aboutToDisappear();
  assert.equal(ring.mounted, false);
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);

  // Wiring checks: EntryAbility AppStorage foreground sync, conditional offscreen layer, ~1s/rev cycle
  assert.equal(SPINNER_CYCLE_MS, 1000);
  const ability = read('entry/src/main/ets/entryability/EntryAbility.ets');
  assert.match(ability, /AppStorage\.setOrCreate\('orcaIsForeground', true\)/);
  assert.match(ability, /AppStorage\.setOrCreate\('orcaIsForeground', false\)/);
  const strip = read('entry/src/main/ets/ui/HomeBotStrip.ets');
  assert.match(strip, /this\.items\.length > 4 \? BlendApplyType\.OFFSCREEN : BlendApplyType\.FAST/);
  const home = read('entry/src/main/ets/ui/HomePage.ets');
  assert.equal((home.match(/HomeBotStrip\(\{[^}]*?paused: this\.inactive/g) || []).length, 2);
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /paused: !this\.tabInteractive\('agents'\) \|\| !this\.isForeground \|\| !this\.pageVisible/);
});

test('partitionBotDrawerChats keeps closed and unopened history out of active multi-tabs and matches badge count', () => {
  const home = { id: 'home', liveSessionId: 's-home', home: true, closed: false, worktreeId: 'folder:f' };
  const sideOpen = { id: 'side-open', liveSessionId: 's-side', home: false, closed: false, worktreeId: 'folder:f' };
  const sideUnopened = { id: 'side-hist', liveSessionId: 's-unopened', home: false, closed: false, worktreeId: 'folder:f' };
  const closedMain = { id: 'old-home', liveSessionId: 's-old', home: true, closed: true, worktreeId: 'folder:f' };
  const closedSide = { id: 'old-side', liveSessionId: 's-closed', home: false, closed: true, worktreeId: 'folder:f' };
  const web = [{ browserPageId: 'p1', title: 'Docs', url: 'https://docs.example', active: false, index: 0 }];
  const snapshot = {
    worktree: 'folder:f',
    publicationEpoch: 'published',
    tabs: [
      { id: 't-home', type: 'agent-session', sessionId: 's-home', isActive: true },
      { id: 't-side', type: 'agent-session', sessionId: 's-side', isActive: false },
      { id: 't-closed', type: 'agent-session', sessionId: 's-closed', closed: true, isActive: false },
      { id: 't-web', type: 'browser', browserPageId: 'p1', isActive: false }
    ]
  };

  const part = partitionBotDrawerChats('f', snapshot, [home, sideOpen, sideUnopened, closedMain, closedSide], home);
  assert.deepEqual(part.active.map(c => c.id), ['home', 'side-open']);
  assert.deepEqual(part.history.map(c => c.id), ['side-hist', 'old-home', 'old-side']);
  assert.equal(part.active.length + web.length, botDrawerTabCount('f', snapshot, web, home));
  assert.ok(part.active.every(c => !c.closed));

  // Empty confirmed tabs: 0 active, original main conversation preserved in history
  const emptySnapshot = { worktree: 'folder:f', publicationEpoch: 'empty:confirmed', tabs: [] };
  const emptyPart = partitionBotDrawerChats('f', emptySnapshot, [home, closedMain], home);
  assert.deepEqual(emptyPart.active, []);
  assert.deepEqual(emptyPart.history.map(c => c.id), ['home', 'old-home']);
  assert.equal(botDrawerTabCount('f', emptySnapshot, [], home), 0);

  // Viewing a closed historical chat while directory is empty never puts it into active tabs
  const closedOnly = partitionBotDrawerChats('f', snapshot, [], closedMain);
  assert.deepEqual(closedOnly.active, []);
  assert.deepEqual(closedOnly.history.map(c => c.id), ['old-home']);

  // Legacy host without snapshot: active matches current open chat (1) and never mixes closed chats
  const legacyOpen = partitionBotDrawerChats('f', undefined, [home, sideOpen, closedMain], home);
  assert.deepEqual(legacyOpen.active.map(c => c.id), ['home']);
  assert.deepEqual(legacyOpen.history.map(c => c.id), ['side-open', 'old-home']);
  assert.equal(legacyOpen.active.length + web.length, botDrawerTabCount('f', undefined, web, home));

  const legacyClosed = partitionBotDrawerChats('f', undefined, [home, closedMain], closedMain);
  assert.deepEqual(legacyClosed.active, []);
  assert.deepEqual(legacyClosed.history.map(c => c.id), ['home', 'old-home']);
  assert.equal(botDrawerTabCount('f', undefined, [], closedMain), 0);

  // Closing the active web tab lands on the neighbor or cleanly returns undefined (chat)
  assert.equal(closeFallbackTarget(web, 'p1', 'p1'), undefined);
});

test('Bot and Session multi-tab drawers immerse scroll content behind gesture bar, block hit-through and avoid double inset', () => {
  // Pure layout math: portrait gesture bar, keyboard open, no inset, wide/centered sheet
  assert.equal(safeGestureInset(26), 26);
  assert.equal(safeGestureInset(0), 0);
  assert.equal(safeGestureInset(-4), 0);
  assert.equal(safeGestureInset(Number.NaN), 0);
  assert.equal(sheetGestureInset(26, true), 26);
  assert.equal(sheetGestureInset(26, false), 0);
  assert.equal(drawerFabBottomPadding(0), 12);
  assert.equal(drawerFabBottomPadding(26), 38);
  assert.equal(drawerScrollBottomPadding(true, 0), 84);
  assert.equal(drawerScrollBottomPadding(true, 26), 110);
  assert.equal(drawerScrollBottomPadding(false, 26), 42);

  // Keyboard open clears bottomSafeArea so gestureBottom is absent (no double padding)
  const empty = { top: 0, bottom: 0, left: 0, right: 0 };
  const portraitNoKb = safeWindow(390, 844, empty, empty, { ...empty, bottom: 26 }, { left: 0, top: 0, width: 0, height: 0 });
  const portraitKb = safeWindow(390, 844, empty, empty, { ...empty, bottom: 26 }, { left: 0, top: 544, width: 390, height: 300 });
  assert.equal(portraitNoKb.bottomSafeArea, 26);
  assert.equal(portraitKb.bottomSafeArea, 0);

  // BotDetail drawer wiring: no outer Stack chatsOpen padding, ChatPane keeps steady gestureInset, HitTestMode.Block guard
  const index = read('entry/src/main/ets/pages/Index.ets');
  const botDetail = index.slice(index.indexOf('struct BotDetail {'), index.indexOf('@Entry('));
  assert.doesNotMatch(botDetail, /this\.chatsOpen \? 0 : this\.gestureInset/);
  assert.doesNotMatch(botDetail, /this\.viewingPage \|\| !this\.chat\.id \|\| this\.chatsOpen/);
  assert.match(botDetail, /gestureInset: this\.gestureInset,/);
  assert.match(botDetail, /\.padding\(\{ bottom: this\.viewingPage \|\| this\.viewingTerminal \|\| !this\.chat\.id \? this\.gestureInset : 0 \}\)/);
  assert.match(botDetail, /drawerScrollBottomPadding\(true, this\.gestureInset\)/);
  assert.match(botDetail, /bottomInset: this\.gestureInset/);
  assert.match(botDetail, /height\(safeGestureInset\(this\.gestureInset\)\)\.backgroundColor\(Color\.Transparent\)\s*\.hitTestBehavior\(HitTestMode\.Block\)\.accessibilityLevel\('no'\)/);
  assert.match(botDetail, /clearFocus\(\)/);

  // SessionDetailPage tabSheet wiring: immersive Stack + contentEndOffset + expandSafeArea + HitTestMode.Block + onTypeDidChange
  const session = read('entry/src/main/ets/ui/SessionDetailPage.ets');
  const tabSheet = session.slice(session.indexOf('  tabSheet() {'), session.indexOf('  @Builder\n  manageTabSheet()'));
  assert.match(tabSheet, /Stack\(\{ alignContent: Alignment\.BottomEnd \}\)/);
  assert.match(tabSheet, /\.contentEndOffset\(drawerScrollBottomPadding\(this\.worktree\?\.isArchived !== true, this\.tabSheetGestureInset\(\)\)\)/);
  assert.match(tabSheet, /\.expandSafeArea\(\[SafeAreaType\.SYSTEM\], \[SafeAreaEdge\.BOTTOM\]\)/);
  assert.match(tabSheet, /bottomInset: this\.tabSheetGestureInset\(\)/);
  assert.match(tabSheet, /height\(this\.tabSheetGestureInset\(\)\)\.backgroundColor\(Color\.Transparent\)\s*\.hitTestBehavior\(HitTestMode\.Block\)\.accessibilityLevel\('no'\)/);
  assert.match(session, /onTypeDidChange: \(type: SheetType\) => \{\s*this\.tabSheetBottom = type === SheetType\.BOTTOM;\s*\}/);

  // BotDrawerTabsFab lets taps beside the pill pass through while padding cleanly above gesture bar
  const fab = read('entry/src/main/ets/ui/BotDrawerTabsSection.ets');
  assert.match(fab, /drawerFabBottomPadding\(this\.bottomInset\)/);
  assert.match(fab, /\.hitTestBehavior\(HitTestMode\.Transparent\)/);
});

test('confirmed worker pane ownership and fresher idle chatTree suppress stale working and legacy folder unread while keeping genuine replies and legacy hosts', async () => {
  const bot = { id: 'b', name: 'Helper', folderWorkspaceId: 'f' };
  const workerPane = chatPaneKey('job-1');
  const waitingWorkerPane = chatPaneKey('job-2');
  const homeIdle = {
    origin: 'home',
    chatId: 'catalog-main',
    liveSessionId: 'live-main',
    closed: false,
    live: 'idle',
    lastActiveAt: 200,
    turnDone: { at: 240, paneKey: chatPaneKey('live-main') },
    unread: false,
    running: [{ state: 'running', paneKey: workerPane, worktreeId: 'folder:f' }],
    runningTotal: 1
  };
  const evidence = collectBotLiveEvidence([
    homeIdle,
    { origin: 'side', chatId: 'old', closed: true, live: 'idle', lastActiveAt: 999, running: [{ state: 'running', paneKey: chatPaneKey('closed-worker') }] }
  ]);
  assert.deepEqual(evidence.workerPaneKeys, [workerPane]);
  assert.equal(evidence.idlePaneTimes[chatPaneKey('live-main')], 240);
  assert.equal(evidence.idlePaneTimes[chatPaneKey('catalog-main')], 240);
  assert.equal(evidence.idlePaneTimes[chatPaneKey('old')], undefined);

  let chats = [homeIdle];
  let rows = [];
  const host = { profile: { hostId: 'h1', name: 'PC', publicKeyB64: 'test-only' }, connectionEpoch: 2, state: ConnectionState.Connected };
  const rpc = {
    listBots: async () => ({ bots: [bot], botsEnabled: true, needsYou: {} }),
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async () => ({ chats })
  };
  const catalog = new HomeBots({ getHostSnapshot: () => host, rpcFor: () => rpc }, next => { rows = next; });
  catalog.sync([host], false, true);
  await flush();
  await flush();
  assert.equal(rows.length, 1);

  const feed = (agents, unread = false) => agentActivityRows('h1', 'PC', {
    worktrees: [{ worktreeId: 'folder:f', unread, repoId: 'r', path: '', displayName: 'f', agents }]
  });
  const pin = { keys: [], folded: [] };

  // 1) Worker pane without parentPaneKey must NOT mark Bot as working
  const noParentWorker = feed([{ paneKey: workerPane, state: 'working', activity: { listed: true, status: 'working', unread: false, sortAt: 250 } }]);
  const itemNoParent = homeBotStrip(rows, [], noParentWorker, pin, new Set())[0];
  assert.equal(itemNoParent.status, 'idle');
  assert.equal(itemNoParent.workerCount, 1);

  // 2) Stale main-chat working row (sortAt <= idleAt 240) must be suppressed by fresher idle chatTree
  const staleWorking = feed([
    { paneKey: workerPane, parentPaneKey: chatPaneKey('live-main'), state: 'working', activity: { listed: true, status: 'working', unread: false, sortAt: 201 } },
    { paneKey: chatPaneKey('live-main'), state: 'working', activity: { listed: true, status: 'working', unread: false, sortAt: 220 } }
  ]);
  assert.equal(homeBotStrip(rows, [], staleWorking, pin, new Set())[0].status, 'idle');

  // 3) Genuinely newer Bot reply (sortAt > idleAt 240) MUST still spin immediately
  const freshReply = feed([
    { paneKey: chatPaneKey('live-main'), state: 'working', activity: { listed: true, status: 'working', unread: false, sortAt: 280 } }
  ]);
  assert.equal(homeBotStrip(rows, [], freshReply, pin, new Set())[0].status, 'working');

  // 4) Legacy folder-only unread (paneUnread: false) must NOT override modern all-read chatTree
  const legacyFolderUnread = feed([{ paneKey: chatPaneKey('live-main'), state: 'done' }], true);
  assert.equal(homeBotStrip(rows, [], legacyFolderUnread, pin, new Set())[0].status, 'idle');

  // 5) Waiting worker (needs-you) keeps needs-you status even with stale working activity
  chats = [{ ...homeIdle, running: [{ state: 'needs-you', paneKey: waitingWorkerPane, worktreeId: 'folder:f' }] }];
  catalog.refreshLive('h1', ['b']);
  await flush();
  const waitingStale = feed([
    { paneKey: waitingWorkerPane, state: 'working', activity: { listed: true, status: 'working', unread: false, sortAt: 260 } },
    { paneKey: chatPaneKey('live-main'), state: 'working', activity: { listed: true, status: 'working', unread: false, sortAt: 180 } }
  ]);
  assert.equal(homeBotStrip(rows, [], waitingStale, pin, new Set())[0].status, 'needs-you');

  // 6) Legacy host (liveState === undefined) keeps static monitoring waveform (never spins) and folder-level unread
  const legacyRow = { hostId: 'h2', hostName: 'OldPC', bot: { id: 'b', name: 'Old', folderWorkspaceId: 'f' }, needsYou: false, unread: false };
  const legacyMon = agentActivityRows('h2', 'OldPC', {
    worktrees: [{ worktreeId: 'folder:f', unread: false, repoId: 'r', path: '', displayName: 'f', agents: [
      { paneKey: chatPaneKey('s1'), state: 'working', activity: { listed: true, status: 'monitoring', unread: false, sortAt: 50 } }
    ] }]
  });
  assert.equal(homeBotStrip([legacyRow], [], legacyMon, pin, new Set())[0].status, 'monitoring');
  const legacyUnread = agentActivityRows('h2', 'OldPC', {
    worktrees: [{ worktreeId: 'folder:f', unread: true, repoId: 'r', path: '', displayName: 'f', agents: [
      { paneKey: chatPaneKey('s1'), state: 'done' }
    ] }]
  });
  assert.equal(homeBotStrip([legacyRow], [], legacyUnread, pin, new Set())[0].status, 'unread');
  catalog.stop();
});

test('buildBotDrawerInventory unifies badge, closed-in-tree filtering, confirmed web close, split terminals and unsupported tabs', () => {
  const home = { id: 'catalog-main', liveSessionId: 'live-main', home: true, closed: false, worktreeId: 'folder:f' };
  const side = { id: 'side', liveSessionId: 'side', home: false, closed: false, worktreeId: 'folder:f' };
  const old = { id: 'old', liveSessionId: 'old', home: false, closed: true, worktreeId: 'folder:f' };
  const chats = [home, side, old];

  // Directory already marks old closed while session snapshot lags: badge and active list both exclude old
  const laggingSnapshot = {
    worktree: 'folder:f',
    publicationEpoch: 'live',
    tabs: [
      { id: 't-main', type: 'agent-session', sessionId: 'live-main', closed: false },
      { id: 't-old', type: 'agent-session', sessionId: 'old', closed: false }
    ]
  };
  const laggingInv = buildBotDrawerInventory('f', laggingSnapshot, [], chats, home);
  assert.equal(laggingInv.count, 1);
  assert.deepEqual(laggingInv.activeChats.map(c => c.id), ['catalog-main']);
  assert.deepEqual(laggingInv.historyChats.map(c => c.id), ['side', 'old']);
  assert.equal(botDrawerTabCount('f', laggingSnapshot, [], home, chats), 1);

  // Confirmed web close suppresses stale browser tab in snapshot without waiting for session.tabs push
  const webSnapshot = {
    worktree: 'folder:f',
    publicationEpoch: 'live',
    tabs: [
      { id: 't-main', type: 'agent-session', sessionId: 'live-main', closed: false },
      { id: 't-web', type: 'browser', browserPageId: 'page-1', title: 'Docs', url: 'https://docs.example', closed: false }
    ]
  };
  assert.equal(buildBotDrawerInventory('f', webSnapshot, [], chats, home, []).count, 2);
  const afterClose = buildBotDrawerInventory('f', webSnapshot, [], chats, home, ['page-1']);
  assert.equal(afterClose.count, 1);
  assert.equal(afterClose.webTabs.length, 0);
  assert.equal(botDrawerTabCount('f', webSnapshot, [], home, chats, ['page-1']), 1);

  // Split terminal deduplication: 2 leaves with shared parentTabId collapse into 1 openable terminal entry
  const splitTermSnapshot = {
    worktree: 'folder:f',
    publicationEpoch: 'live',
    tabs: [
      { id: 'leaf-1', parentTabId: 'split-1', type: 'terminal', title: 'Shell', terminal: null, closed: false },
      { id: 'leaf-2', parentTabId: 'split-1', type: 'terminal', title: 'Shell', terminal: 'pty-2', closed: false }
    ]
  };
  const splitInv = buildBotDrawerInventory('f', splitTermSnapshot, [], chats, home);
  assert.equal(splitInv.count, 1);
  assert.equal(splitInv.hasActiveEntries, true);
  assert.equal(splitInv.activeChats.length, 0);
  assert.equal(splitInv.otherTabs.length, 1);
  assert.equal(splitInv.otherTabs[0].paneCount, 2);
  assert.equal(splitInv.otherTabs[0].supported, true);
  assert.equal(splitInv.otherTabs[0].terminal, 'pty-2');

  // Pending terminal (no handle) and unsupported file tab stay counted and explicitly marked unavailable
  const mixedOtherSnapshot = {
    worktree: 'folder:f',
    publicationEpoch: 'live',
    tabs: [
      { id: 't-pending', type: 'terminal', title: 'Build', terminal: null, closed: false },
      { id: 't-file', type: 'file', title: 'README.md', closed: false }
    ]
  };
  const mixedInv = buildBotDrawerInventory('f', mixedOtherSnapshot, [], chats, home);
  assert.equal(mixedInv.count, 2);
  assert.equal(mixedInv.hasActiveEntries, true);
  assert.equal(mixedInv.otherTabs[0].supported, false);
  assert.equal(mixedInv.otherTabs[0].reason, 'pending-terminal');
  assert.equal(mixedInv.otherTabs[1].supported, false);
  assert.equal(mixedInv.otherTabs[1].reason, 'unsupported');

  // Confirmed empty snapshot reports 0 and hasActiveEntries === false
  const emptyInv = buildBotDrawerInventory('f', { worktree: 'folder:f', publicationEpoch: 'live', tabs: [] }, [], chats, home);
  assert.equal(emptyInv.count, 0);
  assert.equal(emptyInv.hasActiveEntries, false);
  assert.deepEqual(emptyInv.historyChats.map(c => c.id), ['catalog-main', 'side', 'old']);

  // botTabsNeedingYou ignores closed-in-tree sessions
  const needsYouLag = {
    worktree: 'folder:f',
    publicationEpoch: 'live',
    tabs: [
      { id: 't-old', type: 'agent-session', sessionId: 'old', chatStatus: { state: 'needs-you' }, closed: false }
    ]
  };
  assert.equal(botTabsNeedingYou('f', needsYouLag, chats), 0);
});

test('isCurrentBotChat aligns liveSessionId with catalog id and enforces folder and closed boundaries', () => {
  const bot = { id: 'b', name: 'Helper', folderWorkspaceId: 'f' };
  const openedByLive = { id: 'live-main', liveSessionId: 'live-main', home: true, closed: false, worktreeId: 'folder:f' };
  const catalogHome = { id: 'catalog-main', liveSessionId: 'live-main', home: true, closed: false, worktreeId: 'folder:f' };
  const side = { id: 'side', liveSessionId: 'side', home: false, closed: false, worktreeId: 'folder:f' };
  const closedOld = { id: 'old', liveSessionId: 'old', home: false, closed: true, worktreeId: 'folder:f' };
  const foreignFolder = { id: 'catalog-main', liveSessionId: 'live-main', home: true, closed: false, worktreeId: 'folder:other' };
  const directory = [catalogHome, side, closedOld];

  // Live-opened home matches verified catalog home and rejects side/closed/foreign
  assert.equal(isCurrentBotChat(bot, openedByLive, catalogHome, directory), true);
  assert.equal(isCurrentBotChat(bot, openedByLive, side, directory), false);
  assert.equal(isCurrentBotChat(bot, openedByLive, closedOld, directory), false);
  assert.equal(isCurrentBotChat(bot, openedByLive, foreignFolder, directory), false);

  // Reading a closed chat matches only that closed chat, never an open chat
  assert.equal(isCurrentBotChat(bot, closedOld, closedOld, directory), true);
  assert.equal(isCurrentBotChat(bot, closedOld, { ...closedOld, closed: false }, directory), false);
});

test('BotDetail real closeWebTab syncs badge immediately on confirmed close and retains tab on failed close', async () => {
  const src = read('entry/src/main/ets/pages/Index.ets');
  const slice = (startMark, endMark) => {
    const start = src.indexOf(startMark);
    const end = src.indexOf(endMark, start);
    assert.ok(start >= 0 && end > start, `missing slice ${startMark}..${endMark}`);
    return src.slice(start, end);
  };
  const body =
    slice('  private applyBotTabs(', '  private tabOwner(') + '\n' +
    slice('  private browserWorktreeId(', '  private browserUnavailable(') + '\n' +
    slice('  private syncViewingTab(', '  private applySessionWebTabs(') + '\n' +
    slice('  private async loadWebTabs(', '  private openNewTab(') + '\n' +
    slice('  private tabsAction(', '  private otherTabTitle(');
  const js = ts.transpileModule(`class Harness {\n${body}\n}`, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const Harness = Function(
    'ConnectionState', 'botFolderWorktreeTarget', 'botDrawerTabCount', 'botTabsNeedingYou', 'buildBotDrawerInventory',
    'isCurrentBotChat', 'closeFallbackTarget', 'mergeDrawerWebTabs', 'tabBadgeText', 'localized', 'localizedArgs', '$r',
    'browserMethodUnavailable', 'friendlyError',
    js + '\nreturn Harness;'
  )(
    ConnectionState, botFolderWorktreeTarget, botDrawerTabCount, botTabsNeedingYou, buildBotDrawerInventory,
    isCurrentBotChat, closeFallbackTarget, mergeDrawerWebTabs, tabBadgeText, () => '', () => '', x => x,
    () => false, (_e, msg) => msg
  );

  const bot = { id: 'b', name: 'Helper', folderWorkspaceId: 'f' };
  const opened = { id: 'live-main', liveSessionId: 'live-main', home: true, closed: false, worktreeId: 'folder:f' };
  const catalogHome = { id: 'catalog-main', liveSessionId: 'live-main', home: true, closed: false, worktreeId: 'folder:f' };
  const web = { browserPageId: 'p1', index: 0, title: 'Docs', url: 'https://docs.example', active: true };
  const snapshotWithWeb = {
    worktree: 'folder:f',
    publicationEpoch: 'live',
    tabs: [
      { id: 't-main', type: 'agent-session', sessionId: 'live-main', closed: false },
      { id: 't-web', type: 'browser', browserPageId: 'p1', title: 'Docs', url: 'https://docs.example', closed: false }
    ]
  };

  let closeReply = { supported: true, closed: false };
  let listReply = { supported: true, tabs: [web] };
  let refreshTabsCalls = 0;
  let activateCalls = [];
  const d = Object.assign(new Harness(), {
    visible: true,
    epoch: 2,
    state: ConnectionState.Connected,
    route: { bot, shown: true, hostId: 'h1' },
    chat: opened,
    botChats: [catalogHome],
    botTabs: snapshotWithWeb,
    webTabs: [web],
    closedWebPages: [],
    viewingPage: 'p1',
    viewingTab: web,
    viewingTerminal: '',
    viewingTerminalTitle: '',
    webTabsSupported: true,
    webCloseSupported: true,
    closingPage: '',
    webTabsRequest: 0,
    pushedFrames: 0,
    reducedEffects: true,
    chatsLoading: false,
    webLoading: false,
    isCurrentRoute: () => true,
    onItemsChanged: () => {},
    loadBotChats: () => {},
    loadBotTabs: async () => { refreshTabsCalls++; },
    syncTabOwner: () => {},
    service: {
      rpcFor: () => ({
        activateSessionTab: async (wt, tabId) => { activateCalls.push([wt, tabId]); },
        browser: {
          closeTab: async () => closeReply,
          listTabs: async () => listReply
        }
      })
    }
  });

  // 1) Refused close MUST retain tab, viewingPage, and badge count 2
  await d.closeWebTab(web);
  assert.equal(d.tabsAction().badgeText, '2');
  assert.equal(d.webTabs.length, 1);
  assert.equal(d.closedWebPages.length, 0);
  assert.equal(d.viewingPage, 'p1');
  assert.equal(refreshTabsCalls, 0);

  // 2) Confirmed close immediately drops badge to 1 even before session.tabs push arrives
  closeReply = { supported: true, closed: true };
  listReply = { supported: true, tabs: [] };
  await d.closeWebTab(web);
  assert.equal(d.tabsAction().badgeText, '1');
  assert.equal(d.webTabs.length, 0);
  assert.deepEqual(d.closedWebPages, ['p1']);
  assert.equal(d.viewingPage, '');
  assert.equal(refreshTabsCalls, 1);

  // 3) Once desktop snapshot catches up without p1, closedWebPages cleans up automatically
  d.applyBotTabs({ worktree: 'folder:f', publicationEpoch: 'live', tabs: [snapshotWithWeb.tabs[0]] });
  assert.deepEqual(d.closedWebPages, []);
  assert.equal(d.tabsAction().badgeText, '1');

  // 4) Terminal tab opens inline and clears back to chat if desktop closes that terminal
  d.applyBotTabs({ worktree: 'folder:f', publicationEpoch: 'live', tabs: [{ id: 't-shell', type: 'terminal', title: 'Shell', terminal: 'pty-9', closed: false }] });
  assert.equal(d.switcherOtherTabs().length, 1);
  d.showTerminalTab(d.switcherOtherTabs()[0]);
  assert.equal(d.viewingTerminal, 'pty-9');
  assert.deepEqual(activateCalls, [['id:folder:f', 't-shell']]);
  d.applyBotTabs({ worktree: 'folder:f', publicationEpoch: 'live', tabs: [] });
  assert.equal(d.viewingTerminal, '');
});

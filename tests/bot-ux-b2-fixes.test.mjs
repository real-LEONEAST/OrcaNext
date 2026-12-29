import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import ts from 'typescript';
import { readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { BOTS_MOBILE, countRunningWorkers, summarizeBotLive } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  botDrawerTabCount,
  closeFallbackTarget,
  drawerFabBottomPadding,
  drawerScrollBottomPadding,
  partitionBotDrawerChats,
  safeGestureInset,
  sheetGestureInset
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
  assert.equal(calls[0].duration, 900);
  assert.equal(calls[0].iterations, -1);
  assert.equal(ring.angle, 360);

  // Duplicate syncAnimation while already running must not stack animations
  ring.syncAnimation();
  assert.equal(calls.length, 1);

  // Immediate onVisibleAreaChange(true) while angle is 360 must reset to 0 first so ArkUI cannot elide 360->360
  ring.visibilityChanged(true);
  assert.equal(calls.length, 3);
  assert.equal(calls[1].duration, 0);
  assert.equal(calls[2].duration, 900);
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
  assert.equal(SPINNER_CYCLE_MS, 900);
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

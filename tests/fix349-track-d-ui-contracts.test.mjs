import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import test from 'node:test';
import ts from 'typescript';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8').replaceAll('\r', '');

function methods(source, names) {
  return names.map(name => {
    const pattern = new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm');
    const found = source.match(pattern);
    assert.ok(found, name);
    return found[0];
  }).join('\n');
}

function component(body, dependencies) {
  const js = ts.transpileModule('class Page {\n' + body + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(dependencies), js + '\nreturn new Page();')(...Object.values(dependencies));
}

test('every root and secondary list page accepts an optional gestureBottom and keyboardVisible contract', () => {
  const pages = [
    'ui/HomePage.ets',
    'ui/ActivityPage.ets',
    'ui/BotConversationsPage.ets',
    'ui/WorkspaceListPage.ets',
    'ui/AccountUsageSheet.ets',
    'ui/AutomationsPage.ets',
    'ui/TasksPage.ets',
    'ui/ArtifactsPage.ets',
    'ui/SettingsPage.ets',
    'ui/BotFilesPane.ets',
    'ui/BotItemsPage.ets'
  ];
  for (const page of pages) {
    const src = read(page);
    assert.match(src, /@Prop gestureBottom: number = 0;/, page);
    assert.match(src, /@Prop keyboardVisible: boolean = false;/, page);
  }
  const floating = read('ui/FloatingSearchBar.ets');
  assert.match(floating, /@Prop gestureBottom: number = 0;/);
  assert.match(floating, /@Prop keyboardVisible: boolean = false;/);
  assert.match(floating, /bottom: withGestureBottom\(10 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);

  const accountUsage = read('ui/AccountUsageSheet.ets');
  assert.match(accountUsage, /@Prop gestureBottom: number = 0;/);
  assert.match(accountUsage, /@Prop keyboardVisible: boolean = false;/);
  assert.match(accountUsage, /bottom: withGestureBottom\(16 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(accountUsage, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);
});

test('Index forwards gesture insets to full pages, never to modal sheet contents', () => {
  const index = read('pages/Index.ets');
  const components = ['HomePage', 'BotGroupsPage', 'ActivityPage', 'BotConversationsPage', 'AccountUsagePage',
    'AutomationsPage', 'WorkspaceListPage', 'TasksPage', 'ArtifactsPage', 'SettingsPage', 'BotDetailPage',
    'BotFilesPane', 'BotItemsPage', 'FloatingSearchBar', 'HomeBotCatalogPage'];
  for (const name of components) {
    const calls = index.split(name + '({').slice(1);
    const twice = ['ActivityPage', 'BotConversationsPage', 'AutomationsPage', 'TasksPage', 'ArtifactsPage'];
    assert.equal(calls.length, twice.includes(name) ? 2 : 1, name);
    for (const call of calls) {
      const props = call.split('})')[0];
      assert.match(props, /gestureBottom: this\.(?:metrics\.gestureBottom \?\? 0|gestureBottom), keyboardVisible: this\.(?:metrics\.)?keyboardVisible/, name);
      if (name === 'ActivityPage') assert.match(props, /settled: this\.feedSettled/);
    }
  }
  assert.match(index, /bottomInset: back \? 0 : this\.bottomInset\(\)/);
  assert.match(index, /PrivacyConsentPage\(\{ bottomSafeArea: this\.metrics\.bottomSafeArea/);
  for (const call of index.split(/(?:PairingSheet|AccountUsageSheet|BotSettingsSheet)\(\{/).slice(1)) {
    assert.doesNotMatch(call.split('})')[0], /gestureBottom|bottomSafeArea/);
  }
});

test('scrollable pages append gestureBottom to their existing tail padding', () => {
  const home = read('ui/HomePage.ets');
  assert.match(home, /homeCompactBottomPadding\(this\.bottomInset, false,\s+this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(home, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);

  const activity = read('ui/ActivityPage.ets');
  assert.match(activity, /bottom: withGestureBottom\(88 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(activity, /bottom: withGestureBottom\(18 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);

  const bots = read('ui/BotConversationsPage.ets');
  assert.match(bots, /bottom: withGestureBottom\(this\.wide \? 16 : 74 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(bots, /bottom: withGestureBottom\(this\.wide \? 8 : 74 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(bots, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);

  const workspace = read('ui/WorkspaceListPage.ets');
  assert.match(workspace, /padding\(\{ bottom: withGestureBottom\(8, this\.gestureBottom, this\.keyboardVisible\) \}\)/);
  assert.match(workspace, /bottom: withGestureBottom\(8, this\.gestureBottom, this\.keyboardVisible\) \}\)/);
  assert.match(workspace, /padding\(\{ bottom: withGestureBottom\(68 \+ Math\.max\(0, this\.bottomInset\), this\.gestureBottom, this\.keyboardVisible\) \}\)/);
  assert.match(workspace, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);

  const automations = read('ui/AutomationsPage.ets');
  assert.match(automations, /bottom: withGestureBottom\(84 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(automations, /bottom: withGestureBottom\(16 \+ this\.bottomInset, this\.gestureBottom, this\.keyboardVisible\)/);

  const tasks = read('ui/TasksPage.ets');
  assert.match(tasks, /const gesture = this\.keyboardVisible \? 0 :/);
  assert.match(tasks, /return \(this\.wide \? 16 : 74 \+ Math\.max\(0, this\.bottomInset\)\) \+ gesture;/);
  assert.match(tasks, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);

  const artifacts = read('ui/ArtifactsPage.ets');
  assert.match(artifacts, /return withGestureBottom\(this\.wide \? 16 : 74 \+ Math\.max\(0, this\.bottomInset\),\s+this\.gestureBottom, this\.keyboardVisible\);/);
  assert.match(artifacts, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);

  const settings = read('ui/SettingsPage.ets');
  assert.match(settings, /bottom: withGestureBottom\(20, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(settings, /private detailGestureBottom\(\): number \{\s+return this\.wide \? effectiveGestureBottom\(this\.gestureBottom, this\.keyboardVisible\) : 0;/);
  assert.match(settings, /gestureBottom: this\.detailGestureBottom\(\),\s+keyboardVisible: this\.wide \? this\.keyboardVisible : false/);

  const files = read('ui/BotFilesPane.ets');
  assert.match(files, /return withGestureBottom\(this\.wide \? 16 : 74 \+ Math\.max\(0, this\.bottomInset\),\s+this\.gestureBottom, this\.keyboardVisible\);/);
  assert.match(files, /gestureBottom: this\.gestureBottom,\s+keyboardVisible: this\.keyboardVisible/);

  const items = read('ui/BotItemsPage.ets');
  assert.match(items, /private listTailGesture\(\): number \{\s+return this\.uid \? 0 : effectiveGestureBottom\(this\.gestureBottom, this\.keyboardVisible\);/);
  assert.match(items, /\.constraintSize\(\{ maxWidth: 780 \}\)\.padding\(16\)/);
  assert.match(items, /if \(this\.listTailGesture\(\) > 0\) \{\s+Row\(\)\.width\('100%'\)\.height\(this\.listTailGesture\(\)\)/);
  assert.match(items, /bottom: withGestureBottom\(8, this\.gestureBottom, this\.keyboardVisible\)/);
});

test('every modified scrollable page keeps the global BarState.Off scrollbar policy', () => {
  const pages = [
    'ui/HomePage.ets', 'ui/ActivityPage.ets', 'ui/BotConversationsPage.ets', 'ui/WorkspaceListPage.ets',
    'ui/AccountUsageSheet.ets', 'ui/AutomationsPage.ets', 'ui/TasksPage.ets', 'ui/ArtifactsPage.ets',
    'ui/SettingsPage.ets', 'ui/BotFilesPane.ets', 'ui/BotItemsPage.ets', 'ui/FloatingSearchBar.ets',
    'ui/PrivacyConsentPage.ets'
  ];
  for (const page of pages) {
    const src = read(page);
    assert.doesNotMatch(src, /\.scrollBar\(\s*BarState\.(?:On|Auto)\s*\)/, page);
    assert.doesNotMatch(src, /\.barState\(\s*BarState\.(?:On|Auto)\s*\)/, page);
    if (/(?:^|[^\w.])(?:Scroll|List)\s*\(/.test(src)) {
      assert.match(src, /\.scrollBar\(BarState\.Off\)/, page);
    }
  }
});

test('recovering hosts never paint historical lastError or R01 beside the reconnect status', () => {
  const home = read('ui/HomePage.ets');
  assert.match(home, /return visibleConnectionError\(this\.host,/);
  assert.match(home, /if \(this\.showFault\(\)\)/);
  assert.match(home, /if \(this\.problem && !this\.showFault\(\) && !hostConnectionDisplay\(this\.host\)\.suppressError\)/);
  for (const page of ['WorkspaceListPage', 'BotConversationsPage', 'AccountUsageSheet']) {
    const source = read('ui/' + page + '.ets');
    assert.match(source, /this\.(?:connectionProblem|problem) = host \? visibleConnectionError\(host,/, page);
    assert.doesNotMatch(source, /friendlyError\(host\.lastError|faultMessage\(fault/, page);
  }
});

test('cached content keeps read-only silence during online refresh and lists show only one loading hint', () => {
  const bots = read('ui/BotConversationsPage.ets');
  assert.match(bots, /shouldShowCachedReadOnly\(this\.chats\.length > 0, this\.chatStatus\.phase,\s+this\.state === ConnectionState\.Connected\)/);
  assert.match(bots, /shouldShowCachedReadOnly\(this\.bots\.length > 0, this\.botStatus\.phase,\s+this\.state === ConnectionState\.Connected\)/);

  const workspace = read('ui/WorkspaceListPage.ets');
  assert.match(workspace, /shouldShowCachedReadOnly\(this\.rowCount > 0, this\.treeStatus\.phase,\s+this\.state === ConnectionState\.Connected\)/);

  const tasks = read('ui/TasksPage.ets');
  assert.doesNotMatch(tasks, /cache_sync_updating/);
  assert.match(tasks, /if \(this\.lastSyncedAt && !this\.online && \(this\.stale \|\| this\.loading\)\)/);
  assert.match(tasks, /else if \(this\.loading && this\.result\.total > 0 && !this\.result\.rows\.length\)/);

  const items = read('ui/BotItemsPage.ets');
  assert.match(items, /shouldShowItemsSyncBanner\(this\.items\.length, this\.loading, this\.online\(\), this\.problem\) === 'loading' &&\s+!\(this\.chatLoading && !this\.uid && this\.online\(\) && !this\.chatAsks\.length\)/);

  const activity = read('ui/ActivityPage.ets');
  assert.match(activity, /@Prop settled: boolean = true;/);
  assert.match(activity, /else if \(!shouldShowActivityEmpty\(this\.settled, this\.visibleRows\(\)\.length\)\) \{\s+LoadingSkeleton\(/);
  assert.match(activity, /Text\(this\.unreadOnly \? \$r\('app\.string\.activity_no_unread'\)/);
});

test('AccountUsageSheet preserves data on the same target and starts summary and usage reads concurrently', async () => {
  const source = read('ui/AccountUsageSheet.ets');
  const body = methods(source, ['stopStream', 'targetChanged', 'currentRequest', 'loadSummary', 'loadUsage', 'load']);
  const deps = {
    localized: x => String(x),
    friendlyError: (_error, fallback) => fallback,
    t: (_key, fallback) => fallback,
    usageProviders: data => data
  };

  const same = component(body, deps);
  const oldProviders = [{ id: 'provider-a', title: 'A', readings: [] }];
  const oldSummary = { agentsStarted: 4, agentTimeMs: 100, pullRequestsCreated: 1 };
  let loads = [];
  Object.assign(same, {
    visible: true, hostId: 'h1', sessionId: '', targetIdentity: 'h1\n', providers: oldProviders,
    summary: oldSummary, reading: undefined, accountLabel: '', request: 0, streamRevision: 0, streamUpdates: 0,
    onLoadingChange: () => {},
    service: { rpcFor: () => ({ subscribeUsage: () => ({ unsubscribe: async () => {} }) }) },
    load: refresh => { loads.push(refresh); return Promise.resolve(); }
  });
  same.targetChanged();
  assert.equal(same.providers, oldProviders);
  assert.equal(same.summary, oldSummary);
  assert.deepEqual(loads, [false]);

  same.hostId = 'h2';
  same.targetChanged();
  assert.deepEqual(same.providers, []);
  assert.equal(same.summary, undefined);
  assert.deepEqual(loads, [false, false]);

  let resolveStatus;
  const calls = [];
  const rpc = {
    status: () => { calls.push('status'); return new Promise(resolve => { resolveStatus = resolve; }); },
    readUsageSummary: async caps => ({ agentsStarted: caps ? 2 : 0, agentTimeMs: 10, pullRequestsCreated: 1 }),
    hostUsage: async refresh => { calls.push('hostUsage:' + refresh); return [{ id: 'provider-b', title: 'B', readings: [] }]; }
  };
  const page = component(body, deps);
  Object.assign(page, {
    visible: true, hostId: 'h', sessionId: '', targetIdentity: 'h\n', providers: [], summary: undefined,
    reading: undefined, accountLabel: '', request: 0, streamRevision: 0, streamUpdates: 0, loading: false, problem: '',
    onLoadingChange: () => {},
    service: { rpcFor: () => rpc }
  });
  const pending = page.load(false);
  assert.deepEqual(calls, ['status', 'hostUsage:false']);
  await settle();
  assert.deepEqual(page.providers, [{ id: 'provider-b', title: 'B', readings: [] }]);
  assert.equal(page.loading, true);
  resolveStatus({ capabilities: ['usage.analytics.v1'] });
  await pending;
  assert.equal(page.summary.agentsStarted, 2);
  assert.equal(page.loading, false);
  assert.equal(page.problem, '');
});

test('BotItemsPage item read receipts preserve other-event empty strings and missing fields separately', () => {
  const source = read('ui/BotItemsPage.ets');
  assert.match(source, /interface DisplayedItemRead \{[^]*?othersLastEventId\?: string;\s+lastEventId\?: string;/);
  assert.match(source, /othersLastEventId: item\.othersLastEventId,\s+lastEventId: item\.lastEventId/);
  assert.doesNotMatch(source, /othersLastEventId \?\? ''/);
  assert.doesNotMatch(source, /othersLastEventId \|\| undefined/);
  assert.match(source, /shown\.othersLastEventId, shown\.lastEventId\)\)/);

  const body = methods(source, ['confirmVisibleItemRead']);
  const page = component(body, {
    ConnectionState: { Connected: 'connected' },
    pairingScope: profile => profile.publicKeyB64,
    localized: x => String(x),
    $r: x => x
  });
  let captured;
  Object.assign(page, {
    visible: true, active: true, online: () => true, previewOpen: false, afterLayout: undefined, following: true,
    hostId: 'h', epoch: 1, identity: 'pair', uid: 'u', localReadVersion: 0,
    bot: { id: 'b' },
    page: { item: { uid: 'u', owner: { botId: 'b' } } },
    service: {
      getHostSnapshot: () => ({ state: 'connected', connectionEpoch: 1, profile: { publicKeyB64: 'pair' } }),
      itemReads: { recordViewed: (...args) => { captured = args; return true; } }
    }
  });

  page.displayedItemRead = {
    identity: 'pair', hostId: 'h', botId: 'b', epoch: 1, uid: 'u', othersLastEventId: '', lastEventId: 'e9'
  };
  page.confirmVisibleItemRead();
  assert.equal(captured[4], '');
  assert.equal(captured[5], 'e9');
  assert.equal(page.localReadVersion, 1);

  page.displayedItemRead = {
    identity: 'pair', hostId: 'h', botId: 'b', epoch: 1, uid: 'u', othersLastEventId: undefined, lastEventId: 'e9'
  };
  page.confirmVisibleItemRead();
  assert.equal(captured[4], undefined);
  assert.equal(captured[5], 'e9');
});

test('privacy consent reserves the effective bottom safe area and keeps large text tappable', () => {
  const consent = read('ui/PrivacyConsentPage.ets');
  assert.match(consent, /@Prop bottomSafeArea: number = 0;/);
  assert.match(consent, /private bottomPadding\(\): number \{[\s\S]*?return Math\.max\(20, safe \+ 16\);/);
  assert.match(consent, /bottom: this\.bottomPadding\(\)/);
  assert.doesNotMatch(consent, /\.height\(46\)/);
  assert.match(consent, /\.constraintSize\(\{ minHeight: 46 \}\)/);
});

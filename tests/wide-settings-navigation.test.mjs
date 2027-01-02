import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { activeSection, replaceTopDetail } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { launchTab } from '../entry/src/main/ets/ui/models/LaunchPlace.ets';
import { moveTabOrderItem, parseHiddenTabs, parseTabOrder, resolveCompactBottomTabs, resolveMoreSheetTabs, resolveRailTabs } from '../entry/src/main/ets/ui/models/TabOrder.ets';
import { LIST_DIVIDER_WIDTH, RAIL_WIDTH, selectedNavigationTab, wideLayout } from '../entry/src/main/ets/ui/models/WideNavigation.ets';
import { fitsTitleBesideRail, widthClass } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';
import { resolveChromeSurfaceForRoute } from '../entry/src/main/ets/ui/models/TopBarChrome.ets';

const read = name => readFileSync(new URL('../entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const index = read('pages/Index').split('struct Index {')[1];
const settings = read('ui/SettingsPage');
const full = ['usage', 'automation', 'activity', 'tasks', 'artifacts'];

// Run the production event handlers against a small path stack without instantiating ArkUI.
function handlers(source, names, bindings = {}) {
  const code = names.map(name => {
    const method = source.match(new RegExp('^  (?:private )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(method, name);
    return method[0];
  }).join('\n');
  const js = ts.transpileModule('class Page {\n' + code + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Page = Function(...Object.keys(bindings), js + '\nreturn Page;')(...Object.values(bindings));
  return new Page();
}

function router(width) {
  const stack = [];
  const paths = {
    getAllPathName: () => stack.map(item => item.name),
    pushPath: item => stack.push(item),
    replacePath: item => { stack[stack.length - 1] = item; },
    clear: () => stack.splice(0),
    pop: () => stack.pop()
  };
  const page = handlers(index, ['compact', 'expanded', 'listWidth', 'windowChanged', 'handleBottomTabTap',
    'openMoreTab', 'openDetail', 'changeSection', 'popPage', 'onBackPress', 'syncRoute',
    'expandedDesktop', 'showRail', 'needsFullTitle', 'desktopDetailStart', 'chromeSurface', 'chromeColor', 'viewportBottom', 'groupSelected', 'rememberTab', 'rootTab'], {
    widthClass, RAIL_WIDTH, LIST_DIVIDER_WIDTH, wideLayout, activeSection, fitsTitleBesideRail, resolveChromeSurfaceForRoute,
    $r: key => key.split('.').at(-1), replaceTopDetail, parseHiddenTabs, isBotChatRoute: () => false
  });
  return Object.assign(page, {
    paths, stack, metrics: { width, height: 800 }, topRoute: '', section: 'feed', mountedTabs: ['feed'], navigationRequest: 0,
    tabOrder: () => parseTabOrder(), finishMore() { this.moreOpen = false; },
    syncVisibleChat() {}, syncItemCounts() {}, reportChrome() {}, tryLaunch() {}
  });
}

function preferences(wide) {
  const page = handlers(settings, ['resetDetail', 'refreshHosts', 'selected', 'openSetting', 'showConnection',
    'sheetClosed', 'chooseSwitch', 'detailTitle']);
  const hosts = ['A', 'B'].map(hostId => ({ profile: { hostId, name: 'Computer ' + hostId } }));
  Object.assign(page, { wide, active: true, service: { listHostSnapshots: () => hosts }, diagnostics: [],
    onDiagnostics(id) { this.diagnostics.push(id); } });
  page.resetDetail();
  page.refreshHosts();
  return page;
}

test('rail and More track the current order, including a tab moved across the three-slot boundary', () => {
  const initial = resolveCompactBottomTabs();
  assert.deepEqual(initial, ['feed', 'bot', 'agents', 'workspace', 'more']);
  const order = moveTabOrderItem([...initial.slice(1, -1), ...resolveMoreSheetTabs()], 6, 0);
  assert.deepEqual(resolveCompactBottomTabs(order), ['feed', 'tasks', 'bot', 'agents', 'more']);
  const overflow = resolveMoreSheetTabs(order);
  const active = (section, route = '', open = false, rail = true) =>
    selectedNavigationTab(section, route, rail ? resolveMoreSheetTabs(order, [], true) : overflow, open, rail);
  assert.equal(active('tasks'), 'tasks');
  assert.equal(active('activity'), 'activity');
  assert.equal(active('feed', 'agent-activity'), 'activity');
  assert.equal(active('activity', '', false, false), 'more');
  assert.equal(active('feed', 'agent-activity', false, false), 'more');
  assert.deepEqual(resolveRailTabs(order), ['feed', ...order, 'more']);
  assert.deepEqual(resolveRailTabs(), ['feed', 'bot', 'agents', 'workspace', 'activity', 'usage', 'automation', 'tasks', 'artifacts', 'more']);
  const old = Object.freeze(parseTabOrder('artifacts,tasks,usage'));
  assert.deepEqual(resolveCompactBottomTabs(old), ['feed', 'artifacts', 'tasks', 'usage', 'more']);
  assert.deepEqual(resolveRailTabs(old), ['feed', 'artifacts', 'tasks', 'usage', 'bot', 'agents', 'activity', 'automation', 'workspace', 'more']);
  assert.equal(active('feed', 'tasks'), 'tasks');
  assert.equal(active('feed', 'bot-chat'), 'bot');
  assert.equal(active('feed', 'workspace'), 'workspace');
  assert.equal(active('agents', 'session'), 'agents');
  assert.equal(active('activity', 'settings'), 'settings');
  assert.equal(active('activity', 'settings', true), 'more');
  assert.equal(active('feed', 'settings', false, false), 'more');
});

test('Settings replaces the shared list, preserves every underlying root and ignores a second tap', () => {
  for (const width of [720, 1039, 1040, 1440]) {
    const page = router(width);
    for (const root of ['feed', 'bot', 'agents', ...full]) {
      page.changeSection(root);
      const before = full.includes(root) ? 'full' : 'list';
      assert.equal(wideLayout(page.section, page.topRoute), before);
      page.handleBottomTabTap('settings');
      assert.equal(page.section, root);
      assert.equal(page.topRoute, 'settings');
      assert.equal(wideLayout(page.section, page.topRoute), 'settings');
      assert.equal(launchTab(page.section, page.paths.getAllPathName()), root);
      const original = page.stack[0];
      page.openDetail('settings');
      assert.equal(page.stack.length, 1);
      assert.equal(page.stack[0], original);
      page.popPage();
      assert.equal(wideLayout(page.section, page.topRoute), before);
    }
  }
});

test('wide More opens roots even from Settings, compact keeps pushed detail routes and single-step Back', () => {
  for (const width of [720, 1040]) {
    const page = router(width);
    for (const id of [...full, 'bot', 'agents']) {
      page.openDetail('settings');
      page.handleBottomTabTap('more');
      page.openMoreTab(id);
      assert.equal(page.section, id);
      assert.equal(page.topRoute, '');
      assert.equal(page.moreOpen, false);
    }
  }
  const phone = router(420);
  phone.handleBottomTabTap('more');
  assert.equal(phone.onBackPress(), true);
  assert.equal(phone.moreOpen, false);
  for (const id of ['activity', 'tasks', 'artifacts']) {
    phone.openMoreTab(id);
    assert.equal(phone.section, 'feed');
    assert.equal(phone.topRoute, id === 'activity' ? 'agent-activity' : id);
    phone.popPage();
  }
});

test('medium navigation is available over full pages, inside lists and inside the single Settings destination', () => {
  assert.equal(RAIL_WIDTH, 84);
  assert.equal(router(720).listWidth(999), 319.5);
  assert.equal(router(1040).listWidth(999), 340);
  assert.equal(index.match(/SettingsPage\(\{/g)?.length, 1);
  assert.match(index, /name === 'settings'\) \{\s+SettingsPage\(\{[^]*?wide: !this\.compact\(\)[^]*?listWidth: this\.listWidth\(\), listDivider: this\.listDivider, mediumNavigation: this\.mediumNavigation/);
  assert.match(index, /if \(!this\.compact\(\)\) \{\s+this\.wideList\(\)\s+if \(wideLayout\(this\.section, this\.topRoute\) === 'list'\) \{\s+this\.listDivider\(\)/);
  assert.match(index, /wideList\(\) \{[^]*?\.visibility\(wideLayout\(this\.section, this\.topRoute\) === 'list' \? Visibility\.Visible : Visibility\.None\)/);
  assert.match(index, /wideLayout\(this\.section, this\.topRoute\) === 'full'\) \{\s+this\.mediumNavigation\(\)/);
  assert.match(index, /mediumNavigation\(\) \{\s+if \(!this\.expanded\(\) && !this\.compact\(\)\)[^]*?this\.primaryNavItems\(\)/);
  assert.match(index, /wideList\(\) \{\s+Column\(\) \{\s+this\.mediumNavigation\(\)/);
  assert.match(settings, /this\.mediumNavigation\(\)[^]*?width\(this\.wide \? this\.listWidth : '100%'\)/);
  const layout = settings.slice(settings.indexOf('  build() {'));
  const [wide, phone] = layout.split('} else {');
  assert.match(wide, /this\.categories\(\)\s+this\.listDivider\(\)[^]*?this\.settingsContent\(\)/);
  assert.doesNotMatch(wide, /bindSheet/);
  assert.match(phone, /bindSheet\(\$\$this\.sheetOpen, this\.settingsContent\(\)/);
});

test('loading and failed startup retain the whole strip, narrow drag targets keep the same rail and content height', () => {
  const page = router(1040);
  page.metrics.desktopTitle = { height: 37, rightInset: 789 };
  for (const [clientReady, client] of [[false, undefined], [false, {}], [true, undefined]]) {
    Object.assign(page, { clientReady, client });
    assert.equal(page.showRail(), false);
    assert.equal(page.needsFullTitle(), false);
  }
  page.client = {};
  assert.equal(page.showRail(), true);
  assert.equal(page.needsFullTitle(), true);
  page.metrics.desktopTitle.rightInset--;
  assert.equal(page.needsFullTitle(), false);
  const shell = index.slice(index.indexOf('  pageBody() {'), index.indexOf('  agentFeedback() {'));
  assert.match(shell, /if \(this\.needsFullTitle\(\)\)[^]*?\.height\(this\.metrics\.desktopTitle\.height\)[^]*?else \{\s+this\.desktopTitle\(\)/);
  assert.match(shell, /this\.contentPanes\(\)[^]*?if \(this\.needsFullTitle\(\)\)[^]*?this\.desktopTitle\(\)/);
});

test('desktop list, settings and empty canvas join the grouped strip, chat begins at the live divider', () => {
  const page = router(1040);
  Object.assign(page, { clientReady: true, client: {} });
  Object.assign(page.metrics, { left: 0, desktopTitle: { height: 37, rightInset: 168 } });
  assert.equal(LIST_DIVIDER_WIDTH, .5);
  for (const route of ['session', 'bot-chat', 'home-bot-chat']) {
    page.topRoute = route;
    for (const width of [256, 301.5, 320, 340]) {
      page.preferredListWidth = width;
      assert.equal(page.desktopDetailStart(), 84 + width + .5);
      assert.equal(page.chromeColor(), 'orca_chat_canvas');
    }
    page.section = 'activity';
    assert.equal(page.desktopDetailStart(), 84);
    page.section = 'feed';
  }
  page.topRoute = 'settings';
  assert.equal(page.chromeColor(), 'orca_grouped');
  page.metrics.width = 1039;
  assert.equal(page.desktopDetailStart(), 0);
  assert.equal(page.expandedDesktop(), false);
  page.metrics.width = 1040;
  delete page.metrics.desktopTitle;
  assert.equal(page.expandedDesktop(), false);
  assert.match(index, /SettingsPage\(\{[^]*?expandedDesktop: this\.expandedDesktop\(\)/);
  assert.match(settings, /this\.wide && !this\.expandedDesktop \? \$r\('app\.color\.orca_list_surface'\) : \$r\('app\.color\.orca_grouped'\)/);
  assert.match(index, /wideList\(\) \{[^]*?this\.expandedDesktop\(\) \? \$r\('app\.color\.orca_grouped'\) : \$r\('app\.color\.orca_list_surface'\)/);
  assert.match(index, /width\(this\.desktopDetailStart\(\)\)[^]*?orca_grouped[^]*?backgroundColor\(this\.chromeColor\(\)\)/);
  assert.match(index, /width\(LIST_DIVIDER_WIDTH\)[^]*?orca_outline[^]*?\.responseRegion\(\{ x: -4, width: 8\.5/);
  assert.equal(index.match(/DetailPlaceholder\(\{ expandedDesktop: this\.expandedDesktop\(\) \}\)/g).length, 2);
  const empty = read('pages/Index').split('class SessionRoute')[0];
  assert.match(empty, /borderRadius\(18\)\.backgroundColor\(\$r\('app\.color\.orca_list_surface'\)\)/);
  assert.match(empty, /this\.expandedDesktop \? \$r\('app\.color\.orca_grouped'\) : \$r\('app\.color\.orca_background'\)/);
});

test('route colors follow actual group selection and preview availability, only the gesture inset is released', () => {
  const page = router(400);
  const route = { groupId: 'requested' };
  Object.assign(page, { topRoute: 'bot-groups', privacyAgreed: true, rememberPlace() {} });
  Object.assign(page.paths, { size: () => 1, getParamByIndex: () => route });
  assert.equal(page.chromeColor(), 'orca_grouped');
  page.groupSelected(route, 'joined');
  assert.equal(page.chromeColor(), 'orca_chat_canvas');
  page.groupSelected({}, '');
  assert.equal(page.chromeColor(), 'orca_chat_canvas');
  page.groupSelected(route, '');
  assert.equal(page.chromeColor(), 'orca_grouped');
  for (const [name, field] of [['opening-session', 'hasOpeningPreview'], ['launch-preview', 'launchPreview']]) {
    page.topRoute = name;
    assert.equal(page.chromeColor(), 'orca_grouped');
    page[field] = true;
    assert.equal(page.chromeColor(), 'orca_chat_canvas');
    page.locked = true;
    assert.equal(page.chromeColor(), 'orca_grouped');
    page.locked = false;
  }
  page.metrics.bottomSafeArea = 24;
  assert.equal(page.viewportBottom(), 24);
  page.metrics.gestureBottom = 24;
  assert.equal(page.viewportBottom(), 0);
});

test('wide categories change the detail without opening a sheet or changing a switch', () => {
  const page = preferences(true);
  assert.match(settings, /detailKind: SettingsDetail = 'appearance'/);
  assert.ok(page.selected('appearance'));
  for (const kind of ['terminal', 'chat', 'browser', 'computers', 'language', 'privacy', 'about', 'appearance']) {
    page.openSetting(kind);
    assert.ok(page.selected(kind));
    assert.equal(page.sheetOpen, false);
    assert.ok(settings.includes("this.selected('" + kind + "')"));
  }
  for (const kind of ['effects', 'notifications', 'appLock', 'diagnosticsLog']) {
    page.chooseSwitch(kind, () => assert.fail('left category mutated a preference'));
    assert.ok(page.selected(kind));
    assert.equal(page.sheetOpen, false);
  }
  const content = settings.slice(settings.indexOf('  settingsContent() {'), settings.indexOf('  categories() {'));
  assert.doesNotMatch(content.split('SettingsPrefsSheet(')[0], /Scroll\(/);
  assert.match(content, /SettingsPrefsSheet\(\{ group: this\.detailKind, store: this\.themeStore\(\) \}\)/);
});

test('both wide diagnostics entry points replace host subscriptions and removed hosts clear the selection', () => {
  const page = preferences(true);
  page.openSetting('computers');
  page.showConnection('A');
  assert.ok(page.selected('connection', 'A'));
  assert.equal(page.detailTitle(), 'Computer A');
  page.showConnection('B');
  assert.equal(page.selected('connection', 'A'), false);
  assert.ok(page.selected('connection', 'B'));
  assert.equal(page.detailTitle(), 'Computer B');
  assert.deepEqual(page.diagnostics, []);
  assert.equal(page.sheetOpen, false);
  assert.equal(page.openDiagnosticAfterClose, '');
  assert.match(settings, /ForEach\(\[this\.detailHostId\][^]*?ConnectionDiagnosticsSheet\(\{ service: this\.service, hostId \}\)\s+}, \(hostId: string\) => hostId\)/);
  assert.match(settings, /onDiagnostics: \(hostId: string\) => this\.showConnection\(hostId\)/);
  assert.match(settings, /action: \(\) => this\.showConnection\(host\.profile\.hostId\)/);
  page.hosts.pop();
  page.refreshHosts();
  assert.ok(page.selected('appearance'));
  page.openSetting('usage', 'A');
  assert.ok(page.selected('usage', 'A'));
  assert.equal(page.detailTitle(), 'Computer A');
  page.openSetting('language');
  assert.equal(page.detailHostId, '');
});

test('compact preferences keep sheets and direct switches, and resizing cancels stale diagnostic callbacks', () => {
  const page = preferences(false);
  let changes = 0;
  page.chooseSwitch('appLock', () => changes++);
  assert.equal(changes, 1);
  page.showConnection('A');
  page.openSetting('computers');
  assert.equal(page.sheetOpen, true);
  page.showConnection('B');
  assert.equal(page.sheetOpen, false);
  assert.deepEqual(page.diagnostics, ['A']);
  page.sheetClosed();
  assert.deepEqual(page.diagnostics, ['A', 'B']);
  page.openSetting('computers');
  page.showConnection('A');
  page.wide = true;
  page.resetDetail();
  page.sheetClosed();
  assert.ok(page.selected('appearance'));
  assert.deepEqual(page.diagnostics, ['A', 'B']);
  const nav = router(420);
  nav.openDetail('settings');
  nav.diagnosticsOpen = true;
  nav.diagnosticHost = 'B';
  nav.metrics.width = 720;
  nav.windowChanged();
  assert.equal(nav.diagnosticsOpen, false);
  assert.equal(nav.diagnosticHost, '');
  assert.equal(nav.topRoute, 'settings');
});

test('default agent view has its own 16 vp top margin and retains internal spacing and persistence', () => {
  const card = settings.slice(settings.indexOf("this.chooseSwitch('diagnosticsLog'"), settings.indexOf("settingsPrefsTitle('terminal')"));
  assert.match(card, /Column\(\) \{\s+GroupedCard\(\) \{\s+Column\(\{ space: 10 \}\)[^]*?智能体默认视图/);
  assert.match(card, /this\.setAgentDefaultView\(value\)[^]*?padding\(14\)\s+}\s+}\.width\('100%'\)\.margin\(\{ top: 16 \}\)/);
  assert.match(settings, /prefs\?\.putSync\(AGENT_VIEW_PREFERENCE_KEY, next\)/);
});

test('328 upgrades untouched defaults and avoids double counting asks in More', async () => {
  const { tabNeedsYou } = await import('../entry/src/main/ets/ui/models/TabOrder.ets');
  const old = ['bot', 'agents', 'activity', 'usage', 'automation', 'tasks', 'artifacts'];
  assert.deepEqual(resolveCompactBottomTabs(parseTabOrder(JSON.stringify(old))), ['feed','bot','agents','workspace','more']);
  assert.deepEqual(parseTabOrder(JSON.stringify({order:old, hidden:['bot']})), [...old,'workspace']);
  assert.equal(tabNeedsYou('agents', 2, 3), 3);
  assert.equal(tabNeedsYou('bot', 2, 3), 2);
  assert.equal(tabNeedsYou('activity', 2, 3), 5);
  assert.equal(tabNeedsYou('more', 2, 3, ['agents','bot','activity']), 5);
  assert.equal(tabNeedsYou('more', 2, 3, ['bot']), 2);
  assert.equal(tabNeedsYou('more', 2, 3, []), 0);
});

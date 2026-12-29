import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { chromeSurfaceForRoute, resolveChromeSurface } from '../entry/src/main/ets/ui/models/TopBarChrome.ets';
import {
  decorHeightForRestore,
  desktopTitleBarHeight,
  desktopTitleDevice,
  desktopTitleEnabled,
  desktopTitleRightInset,
  DESKTOP_TITLE_GUTTER,
  DESKTOP_TITLE_MAX_HEIGHT,
  fitsTitleBesideRail,
  resolveDesktopTitleLayout,
  safeWindow,
  validTitleButtonRect,
  WINDOW_STATUS_FLOATING,
  WINDOW_STATUS_FULL_SCREEN,
  WINDOW_STATUS_MAXIMIZE
} from '../entry/src/main/ets/ui/theme/WindowLayout.ets';
import { RAIL_WIDTH } from '../entry/src/main/ets/ui/models/WideNavigation.ets';

const source = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

function colorMap(path) {
  const entries = JSON.parse(source(path)).color;
  const map = new Map();
  for (const entry of entries) {
    map.set(entry.name, entry.value);
  }
  return map;
}

test('route top chrome resolves grouped pages and chat canvas consistently in light and dark', () => {
  assert.equal(resolveChromeSurface('', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('', 'bot'), 'orca_grouped');
  assert.equal(resolveChromeSurface('', 'agents'), 'orca_grouped');
  assert.equal(resolveChromeSurface('settings', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('bot-items', 'bot'), 'orca_grouped');
  assert.equal(resolveChromeSurface('automations', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('agent-activity', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('artifacts', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('tasks', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('session', 'feed'), 'orca_chat_canvas');
  assert.equal(resolveChromeSurface('bot-chat', 'bot'), 'orca_chat_canvas');
  assert.equal(resolveChromeSurface('home-bot-chat', 'bot'), 'orca_chat_canvas');
  assert.equal(chromeSurfaceForRoute('session'), 'orca_chat_canvas');
  assert.equal(chromeSurfaceForRoute('settings'), 'orca_grouped');

  const light = colorMap('entry/src/main/resources/base/element/color.json');
  const dark = colorMap('entry/src/main/resources/dark/element/color.json');
  assert.equal(light.get('orca_grouped'), '#F5F5F5');
  assert.equal(dark.get('orca_grouped'), '#0C0C0C');
  assert.equal(light.get('orca_chat_canvas'), '#FFFFFF');
  assert.equal(dark.get('orca_chat_canvas'), '#151515');
  assert.equal(light.get('orca_list_surface'), '#F8F9FB');
  assert.equal(dark.get('orca_list_surface'), '#131313');
  assert.equal(light.get('orca_panel'), '#FFFFFF');
  assert.equal(dark.get('orca_panel'), '#191919');
});

test('the canvas covers the bottom inset and the floating navigation stays above it', () => {
  const index = source('entry/src/main/ets/pages/Index.ets');
  const root = index.slice(index.lastIndexOf('  build() {'));
  const tabs = index.slice(index.indexOf('  nativeRoot() {'), index.indexOf('  wideList() {'));
  const detail = index.slice(index.indexOf('  detailBody('), index.indexOf('  desktopTitle() {'));
  assert.match(root, /SafeAreaEdge\.TOP, SafeAreaEdge\.BOTTOM/);
  assert.doesNotMatch(root, /bottom: this\.metrics\.bottomSafeArea/);
  assert.match(tabs, /\.padding\(\{ bottom: this\.viewportBottom\(\) \}\)[\s\S]*?if \(!this\.metrics\.keyboardVisible\)/);
  assert.match(tabs, /this\.primaryNavItems\(\)\s+}\.width\('100%'\)\.padding\(\{ left: 14, right: 14, bottom: this\.metrics\.bottomSafeArea \+ NAV_BAR_GAP/);
  assert.match(index, /return Math\.max\(0, this\.metrics\.bottomSafeArea - \(this\.metrics\.gestureBottom \?\? 0\)\)/);
  assert.match(detail, /name === 'bot-groups' && !this\.hasActiveGroupRoom \? this\.metrics\.bottomSafeArea : this\.viewportBottom\(\)[\s\S]*?backgroundColor\(this\.chromeColor\(name\)\)/);
  assert.doesNotMatch(detail, /bottomInset: this\.bottomInset\(\)/);
  const chat = source('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(chat, /backgroundColor\(\$r\('app\.color\.orca_chat_canvas'\)\)/);
  assert.match(chat, /this\.chatUsageSheet\(\), \{[^]*?backgroundColor: \$r\('app\.color\.orca_grouped'\)/);
  assert.doesNotMatch(tabs, /\.expandSafeArea\(/);
  assert.match(tabs, /\.padding\(\{ bottom: this\.viewportBottom\(\) \}\)\s+\.backgroundColor\(\$r\('app\.color\.orca_grouped'\)\)/);
  const safe = source('entry/src/main/ets/ui/theme/WindowSafeArea.ets');
  assert.match(safe, /TYPE_NAVIGATION_INDICATOR/);
  assert.match(safe, /setKeyboardAvoidMode\(KeyboardAvoidMode\.RESIZE\)/);
  const bar = source('entry/src/main/ets/ui/theme/ThemeStore.ets');
  assert.match(bar, /navigationBarColor: '#00000000', navigationBarContentColor: foreground/);
  const empty = { top: 0, bottom: 0, left: 0, right: 0 };
  const metrics = height => safeWindow(400, 800, empty, empty, { ...empty, bottom: 26 },
    { top: 800 - height, left: 0, width: 400, height });
  assert.equal(metrics(0).bottomSafeArea, 26);
  assert.equal(metrics(300).bottomSafeArea, 0);
  assert.equal(metrics(0).bottomSafeArea, 26);
});

test('title clearance includes the bottom of shifted buttons and ignores a zero-width rectangle', () => {
  const rect = { right: 12, top: 4, width: 120, height: 36 };
  assert.equal(validTitleButtonRect(rect, 900), true);
  assert.equal(desktopTitleRightInset(rect), 140);
  assert.equal(desktopTitleBarHeight(rect), 40);
  assert.deepEqual(resolveDesktopTitleLayout(rect, 900), { height: 40, rightInset: 140 });

  assert.equal(validTitleButtonRect({ ...rect, right: 0, width: 0 }, 900), false);
  assert.deepEqual(resolveDesktopTitleLayout({ ...rect, width: 0 }, 900), { height: 40, rightInset: 168 });
  assert.equal(validTitleButtonRect({ ...rect, right: -1 }, 900), false);
  assert.equal(validTitleButtonRect({ ...rect, top: -1 }, 900), false);
  assert.equal(validTitleButtonRect({ ...rect, height: 0 }, 900), false);
  assert.equal(validTitleButtonRect({ ...rect, top: 12, height: 37 }, 900), false);
  assert.equal(validTitleButtonRect({ ...rect, width: 900 }, 900), false);
  assert.equal(validTitleButtonRect({ ...rect, width: Number.NaN }, 900), false);
  assert.equal(validTitleButtonRect(undefined, 900), false);

  assert.equal(desktopTitleBarHeight({ ...rect, top: 0, height: 20 }), 36);
  assert.equal(desktopTitleBarHeight({ ...rect, top: 0, height: 37 }), 37);
  assert.equal(desktopTitleBarHeight({ ...rect, top: 1.1, height: 36 }), 38);
  assert.equal(desktopTitleBarHeight({ ...rect, top: 8, height: 40 }), 48);
  assert.equal(DESKTOP_TITLE_MAX_HEIGHT, 40);
  assert.deepEqual(resolveDesktopTitleLayout({ ...rect, right: -1 }, 900), { height: 40, rightInset: 168 });
  assert.deepEqual(resolveDesktopTitleLayout(undefined, 0), { height: 40, rightInset: 168 });
  assert.deepEqual(resolveDesktopTitleLayout({ ...rect, width: 900 }, 900), { height: 40, rightInset: 168 });
});

test('drag safety checks both gutters, reserves the entire button area and falls back below 160 vp', () => {
  assert.equal(DESKTOP_TITLE_GUTTER, 8);
  for (const width of [1040, 1280]) {
    const fallback = resolveDesktopTitleLayout(undefined, width);
    assert.ok(fitsTitleBesideRail(width, RAIL_WIDTH, fallback));
    assert.equal(width - RAIL_WIDTH - DESKTOP_TITLE_GUTTER - fallback.rightInset, width - 260);
    const buttons = { right: 0, top: 0, width: width - 84 - 160 - 16, height: 37 };
    const exact = resolveDesktopTitleLayout(buttons, width);
    const narrow = resolveDesktopTitleLayout({ ...buttons, right: 0.1 }, width);
    assert.equal(fitsTitleBesideRail(width, RAIL_WIDTH, exact), true);
    assert.equal(fitsTitleBesideRail(width, RAIL_WIDTH, narrow), false);
    assert.equal(width - DESKTOP_TITLE_GUTTER - narrow.rightInset, 243);
  }
  const safe = source('entry/src/main/ets/ui/theme/WindowSafeArea.ets');
  assert.match(safe, /metrics\.height = Math\.max\(0, metrics\.height - titleLayout\.height\)/);
});

test('desktop title gating stays active in floating and maximized windows and the first invalid rect keeps immersion', () => {
  assert.equal(desktopTitleDevice('pc'), true);
  assert.equal(desktopTitleDevice('2in1'), true);
  assert.equal(desktopTitleDevice('phone'), false);
  assert.equal(desktopTitleEnabled('2in1', WINDOW_STATUS_FLOATING), true);
  assert.equal(desktopTitleEnabled('2in1', WINDOW_STATUS_MAXIMIZE), true);
  assert.equal(desktopTitleEnabled('pc', WINDOW_STATUS_FLOATING), true);
  assert.equal(desktopTitleEnabled('2in1', WINDOW_STATUS_FULL_SCREEN), false);
  assert.equal(desktopTitleEnabled('phone', WINDOW_STATUS_FLOATING), false);

  const safeArea = source('entry/src/main/ets/ui/theme/WindowSafeArea.ets');
  assert.doesNotMatch(safeArea, /fitsDesktopTitle/);
  assert.doesNotMatch(safeArea, /updateDecor\(buttons !== undefined\)/);
  assert.match(safeArea, /desktopTitleEnabled\(deviceInfo\.deviceType, status\)/);
  assert.match(safeArea, /resolveDesktopTitleLayout\(area, windowWidth\)/);
  assert.match(safeArea, /setWindowDecorVisible\(false\)/);
  assert.match(safeArea, /const delays: number\[\] = \[150, 400\]/);
  assert.match(safeArea, /this\.titleRectFailures <= 3/);
  assert.match(safeArea, /if \(this\.decorApplied && !rect\)/);
});

test('window decor height restore is limited to the 37..112 vp range', () => {
  assert.equal(decorHeightForRestore(36), undefined);
  assert.equal(decorHeightForRestore(37), 37);
  assert.equal(decorHeightForRestore(56), 56);
  assert.equal(decorHeightForRestore(112), 112);
  assert.equal(decorHeightForRestore(113), undefined);
  assert.equal(decorHeightForRestore(0), undefined);
  assert.equal(decorHeightForRestore(Number.NaN), undefined);
});

test('WindowSafeArea and Index keep API 13 runtime guards and wire drag plus double-tap maximize', () => {
  const safeArea = source('entry/src/main/ets/ui/theme/WindowSafeArea.ets');
  assert.match(safeArea, /startTitleMove\(\): void/);
  assert.match(safeArea, /deviceInfo\.sdkApiVersion < 14/);
  assert.match(safeArea, /startMoving\(\)/);
  assert.match(safeArea, /setDecorButtonStyle\(\{ colorMode \}\)/);
  assert.match(safeArea, /setWindowTitleMoveEnabled\(false\)/);
  assert.match(safeArea, /setWindowTitleMoveEnabled\(true\)/);
  assert.match(safeArea, /MaximizePresentation\.EXIT_IMMERSIVE/);
  assert.match(safeArea, /deviceInfo\.sdkApiVersion >= 18/);
  assert.match(safeArea, /getWindowDecorVisible\(\)/);
  assert.match(safeArea, /windowTitleButtonRectChange/);
  assert.match(safeArea, /decorHeightForRestore\(this\.decorOriginalHeight\)/);
  assert.match(safeArea, /windowStatusChange/);
  assert.match(safeArea, /windowStatus=\$\{status\}/);
  assert.match(safeArea, /titleButtonRect=\$\{rectLog\}/);
  assert.match(safeArea, /rightInset=\$\{rightInset\}/);
  assert.match(safeArea, /barHeight=\$\{barHeight\}/);
  assert.match(safeArea, /decorApplied=\$\{this\.decorApplied\}/);
  assert.match(safeArea, /routeChromeColor=\$\{routeChrome\}/);

  const index = source('entry/src/main/ets/pages/Index.ets');
  const start = index.indexOf('desktopTitle() {');
  const end = index.indexOf('navigationRail() {');
  assert.ok(start > 0 && end > start);
  const strip = index.slice(start, end);
  assert.match(strip, /Blank\(\)\.layoutWeight\(1\)\.height\('100%'\)/);
  assert.match(strip, /maxHeight: DESKTOP_TITLE_MAX_HEIGHT/);
  assert.match(strip, /left: DESKTOP_TITLE_GUTTER, right: this\.metrics\.desktopTitle\?\.rightInset/);
  assert.match(strip, /HitTestMode\.Transparent/);
  assert.match(strip, /event\.stopPropagation\(\)/);
  assert.match(strip, /startTitleMove\(\)/);
  assert.match(strip, /TapGesture\(\{ count: 2 \}\)/);
  assert.match(strip, /toggleTitleWindowSize\(\)/);
  assert.match(strip, /Color\.Transparent/);
  assert.doesNotMatch(strip, /\.border\(/);
  assert.doesNotMatch(strip, /orca_outline/);
  assert.match(index, /backgroundColor\(this\.chromeColor\(\)\)/);
  assert.match(index, /expandSafeArea\(\[SafeAreaType\.SYSTEM, SafeAreaType\.CUTOUT\]/);
  assert.match(index, /resolveChromeSurface/);
  assert.match(index, /orcaChromeSurface/);
  assert.doesNotMatch(index, /Column\(\)\.width\('100%'\)\.height\('100%'\)\.backgroundColor\(\$r\('app\.color\.orca_background'\)\)/);

  const detailHeader = source('entry/src/main/ets/ui/DetailHeader.ets');
  assert.match(detailHeader, /@Prop surface: ChromeSurface/);
  assert.match(detailHeader, /backgroundColor\(this\.surfaceColor\(\)\)/);

  const entryAbility = source('entry/src/main/ets/entryability/EntryAbility.ets');
  assert.match(entryAbility, /hilog\.warn\(0x0000, 'OrcaNext', 'setWindowLayoutFullScreen failed/);

  const themeStore = source('entry/src/main/ets/ui/theme/ThemeStore.ets');
  assert.match(themeStore, /'#FAFAFA' : '#0A0A0A'/);
  assert.match(themeStore, /hilog\.warn\(0x0000, 'OrcaNext', 'setWindowSystemBarProperties failed/);
});

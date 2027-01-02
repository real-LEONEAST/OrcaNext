import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import ts from 'typescript';
import {
  DEFAULT_REORDERABLE_TABS, moveTabOrderItem, normalizeTabOrder, parseHiddenTabs, parseTabOrder,
  resolveCompactBottomTabs, resolveMoreSheetTabs, serializeTabOrder, tabNeedsYou
} from '../entry/src/main/ets/ui/models/TabOrder.ets';
import { BOTTOM_NAV_HEIGHT, NAV_BAR_HEIGHT, NAV_BAR_GAP, surfaceShadow } from '../entry/src/main/ets/ui/theme/SurfaceMaterial.ets';

const base = fileURLToPath(new URL('../entry/src/main/ets/', import.meta.url));
const read = file => readFileSync(join(base, file), 'utf8').replaceAll('\r', '');
const index = read('pages/Index.ets').split('struct Index {')[1];
const reorder = read('ui/MoreTabReorderView.ets');

test('floating navigation reserves its own height, gutters, and the live bottom inset', () => {
  assert.equal(BOTTOM_NAV_HEIGHT, NAV_BAR_HEIGHT + NAV_BAR_GAP);
  assert.ok(NAV_BAR_GAP >= 6 && NAV_BAR_HEIGHT >= 54);
  const bar = index.slice(index.indexOf('  primaryNavItems() {'), index.indexOf('  private agentHosts()'));
  assert.match(bar, /\.height\(NAV_BAR_HEIGHT\)[^]*?\.border\(surfaceBorder\('navBar'[^]*?\.borderRadius\(NAV_BAR_HEIGHT \/ 2\)\.clip\(true\)[^]*?\.shadow\(/);
  assert.match(index, /if \(!this\.metrics\.keyboardVisible\) \{\s+Column\(\) \{\s+this\.primaryNavItems\(\)\s+}\.width\('100%'\)\.padding\(\{ left: 14, right: 14, bottom: this\.metrics\.bottomSafeArea \+ NAV_BAR_GAP/);
  assert.match(index, /this\.compact\(\) && !this\.metrics\.keyboardVisible \? BOTTOM_NAV_HEIGHT : 0/);
  const rail = index.slice(index.indexOf('  navigationRail() {'), index.indexOf('  contentPanes() {'));
  assert.match(rail, /orca_panel[^]*?orca_outline[^]*?\.borderRadius\(RADIUS\.floating\)\.clip\(true\)\s+\.shadow\(surfaceShadow\('navBar'/);
  assert.doesNotMatch(rail, /backgroundBlurStyle/);
  assert.match(rail, /width\(RAIL_WIDTH\)\.height\('100%'\)/);
  const padding = rail.match(/width\(RAIL_WIDTH\)[^]*?\.padding\((\{[^}]+\})\)/)[1];
  const measure = Function('return (' + padding + ')');
  const page = handlers(index, ['railMargin']);
  for (const height of [0, 36, 37, 40]) {
    for (const bottomSafeArea of [0, 24]) {
      page.metrics = { desktopTitle: height ? { height } : undefined, bottomSafeArea };
      const { top, bottom, left, right } = measure.call(page);
      assert.ok(Math.abs(top - (bottom - bottomSafeArea)) <= 1);
      assert.equal(top, height ? height - 7.5 : 10);
      assert.deepEqual([left, right], [8, 8]);
    }
  }
  for (const dark of [true, false]) {
    assert.equal(surfaceShadow('navBar', dark, true).radius, 12);
    assert.equal(surfaceShadow('navBar', dark, false).radius, 8);
  }
});

test('default Settings label fits the fixed button and ten destinations can overflow only the scroll area', () => {
  const button = index.slice(index.indexOf('  sideNavButton('), index.indexOf('  primaryNavItems() {'));
  assert.match(button, /Column\(\{ space: 3 \}\)[^]*?this\.navIcon[^]*?\.fontSize\(11\)\.lineHeight\('15fp'\)[^]*?\.maxLines\(1\)/);
  assert.match(button, /\.height\(54\)\.padding\(\{ top: 6, bottom: 6/);
  assert.match(index, /navIcon\(tabKey: [^]*?}\.width\(32\)\.height\(24\)/);
  assert.equal(24 + 3 + 15, 54 - 2 * 6);
  const rail = index.slice(index.indexOf('  navigationRail() {'), index.indexOf('  contentPanes() {'));
  assert.match(rail, /Column\(\{ space: 4 \}\)\s+{\s+Scroll\(\)[^]*?\.layoutWeight\(1\)\.align\(Alignment\.Top\)/);
  assert.match(rail, /padding\(\{ top: 8, left: 5, right: 5, bottom: 8 \}\)[^]*?border\(\{ width: 0\.5/);
  const scrollHeight = h => h - 2 * (29.5 + .5 + 8) - 4 - 54;
  assert.ok(scrollHeight(480 + 37) > 54 && scrollHeight(480 + 37) < 10 * 54 + 9 * 4);
  assert.ok(scrollHeight(800) >= 10 * 54 + 9 * 4);
});

function handlers(source, methods, imports = {}) {
  const code = methods.map(name => {
    const method = source.match(new RegExp('^  private ' + name + '\\([^]*?^  }', 'm'));
    assert.ok(method, name);
    return method[0];
  }).join('\n');
  const js = ts.transpileModule('class Host {\n' + code + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(imports), js + '\nreturn new Host();')(...Object.values(imports));
}

test('rail, phone and reorder rows use the same inbox, face, speech bubble, bell and dots', () => {
  const host = handlers(index, ['tabGlyph', 'tabSelectedGlyph'], { $r: key => key.split('.').pop() });
  for (const [id, outline, solid] of [
    ['feed', 'nav_feed', 'nav_feed_solid'], ['bot', 'nav_bots', 'nav_bots_solid'],
    ['agents', 'nav_agents', 'nav_agents_solid'], ['activity', 'ui_bell', 'nav_activity_solid'],
    ['more', 'ui_ellipsis', 'ui_ellipsis']
  ]) {
    assert.equal(host.tabGlyph(id), outline);
    assert.equal(host.tabSelectedGlyph(id), solid);
    assert.ok(reorder.includes("app.media." + outline));
    for (const name of [outline, solid]) assert.match(read('../resources/base/media/' + name + '.svg'), /viewBox="0 0 24 24"/);
  }
  assert.match(index, /'settings', \$r\('app.media.ui_settings'\)/);
  assert.match(index, /Image\(selectedGlyph\)[^]*?\.fillColor\([^]*?orca_rail_active[^]*?orca_ink/);
  const svg = name => read('../resources/base/media/' + name + '.svg');
  assert.match(svg('nav_feed'), /M2 13\.5h/);
  assert.match(svg('nav_bots'), /<circle[^]*?<ellipse[^]*?<ellipse/);
  const path = svg('nav_agents').match(/ d="([^"]+)"/)[1];
  assert.match(path, /-2\.8 4\.2/);
  assert.ok(svg('nav_agents_solid').includes(path));
  assert.equal(svg('ui_ellipsis').match(/cy="12"/g).length, 3);
});

test('More has a dedicated sheet host, stable height, and commits a drag and arrow moves only on Done', () => {
  const sheet = index.match(/\.bindSheet\(\$\$this\.moreOpen,[^]*?\n +}\)/)[0];
  assert.match(sheet, /height: SheetSize\.LARGE,/);
  assert.doesNotMatch(sheet, /moreEditing|onDisappear/);
  assert.match(index, /this\.pageBody\(\)\s+}\.width[^]*?\.bindSheet\(\$\$this\.moreOpen/);
  assert.doesNotMatch(index, /\.bindSheet\(\$\$this\.diagnosticsOpen,[^]*?\n +}\)\s*\.bindSheet/);
  assert.match(index, /Button\(\$r\('app\.string\.more_done'\)[^]*?onClick\(\(\) => this\.finishMore\(\)\)/);
  assert.doesNotMatch(index + reorder, /moreEditing|more_edit|LongPressGesture/);
  assert.match(index, /order: this\.moreDraft,[^]*?this\.moreDraft = next;[^]*?this\.moreDraft = DEFAULT_REORDERABLE_TABS\.slice\(\)/);
  assert.match(index, /enableScrollInteraction\(!this\.moreDragging\)/);
  assert.match(sheet, /dragBar: false/);
  const DismissReason = { PRESS_BACK: 0, SLIDE_DOWN: 3 };
  const page = handlers(index, ['tabOrder', 'handleBottomTabTap', 'finishMore', 'dismissMore', 'moreOpenChanged'], {
    parseHiddenTabs, parseTabOrder, serializeTabOrder, DismissReason
  });
  const writes = [];
  Object.assign(page, { navigationRequest: 0, moreOpen: false, tabOrderRaw: serializeTabOrder(DEFAULT_REORDERABLE_TABS),
    syncVisibleChat() {}, themeStore: () => ({ async setTabOrder(order) {
      writes.push(order);
      page.tabOrderRaw = serializeTabOrder(order);
    } }) });
  page.handleBottomTabTap('more');
  assert.deepEqual(page.moreDraft, DEFAULT_REORDERABLE_TABS);
  page.dismissMore({ reason: DismissReason.SLIDE_DOWN, dismiss: assert.fail });
  assert.equal(page.moreOpen, true);
  const view = dragView(false, order => { page.moreDraft = order; }, dragging => { page.moreDragging = dragging; });
  view.startDrag(5, -2);
  assert.equal(page.moreDragging, true);
  page.dismissMore({ reason: DismissReason.PRESS_BACK, dismiss: assert.fail });
  view.finishDrag(5, -208);
  assert.equal(page.moreDragging, false);
  view.move(1, 0);
  assert.equal(page.moreDraft[0], 'automation');
  assert.equal(writes.length, 0);
  page.finishMore();
  assert.equal(writes.length, 1);
  assert.deepEqual(resolveCompactBottomTabs(page.tabOrder()), ['feed', 'automation', 'bot', 'agents', 'more']);
  assert.ok(resolveMoreSheetTabs(page.tabOrder()).includes('activity'));
  assert.equal(page.moreOpen, false);
  page.moreOpenChanged();
  page.handleBottomTabTap('more');
  assert.deepEqual(page.moreDraft, writes[0]);
  page.moreDraft = DEFAULT_REORDERABLE_TABS.slice();
  page.dismissMore({ reason: DismissReason.PRESS_BACK, dismiss() { page.moreOpen = false; } });
  page.moreOpenChanged();
  assert.deepEqual(page.moreDraft, []);
  assert.equal(writes.length, 1);
});

function dragView(rail, change = () => {}, onDragging = () => {}) {
  const view = handlers(reorder, ['rowTop', 'mouseButton', 'mouseMotion', 'judgeDrag', 'startDrag', 'trackDrag', 'finishDrag', 'cancelDrag', 'move', 'displacement'], {
    LAST_INDEX: DEFAULT_REORDERABLE_TABS.length - 1, ROW_HEIGHT: 52,
    deviceInfo: { sdkApiVersion: 26 }, MouseAction: { Press: 'down', Move: 'move', Release: 'up' }, MouseButton: { Left: 'left' },
    SourceType: { Mouse: 1 }, GestureJudgeResult: { CONTINUE: 0, REJECT: 1 }, normalizeTabOrder, moveTabOrderItem
  });
  return Object.assign(view, { rail, order: DEFAULT_REORDERABLE_TABS.slice(), pressedHandle: -1, dragFrom: -1, onDragging,
    onChange(order) { view.order = order; change(order); } });
}

test('touch and mouse/trackpad button pans cross every slot, while wheel scrolling and cancellation never reorder', () => {
  for (const rail of [false, true]) {
    for (const [source, id] of [[2, 0], [1, 1001]]) {
      for (let from = 0; from < DEFAULT_REORDERABLE_TABS.length; from++) {
        for (let to = 0; to < DEFAULT_REORDERABLE_TABS.length; to++) {
          const view = dragView(rail);
          const dy = (to - from) * 52;
          const mouse = source === 1;
          assert.equal(view.judgeDrag({ source, fingerList: [{ id }] }), mouse ? 1 : 0);
          if (mouse) {
            view.mouseButton(from, { action: 'down', button: 'left', windowY: 460 });
            view.mouseMotion({ action: 'move', windowY: 460 + dy });
          } else {
            view.startDrag(from, Math.sign(dy));
            view.trackDrag(from, dy);
          }
          assert.equal(view.displacement(from), dy);
          if (dy || !mouse) assert.equal(view.dragTo, to);
          if (mouse) view.mouseMotion({ action: 'up', button: 'left', windowY: 460 + dy });
          else view.finishDrag(from, dy);
          assert.deepEqual(view.order, moveTabOrderItem(DEFAULT_REORDERABLE_TABS, from, to));
          assert.equal(view.dragFrom, -1);
        }
      }
    }
  }
  const view = dragView(false, assert.fail);
  const axis = { source: 1, fingerList: [{ id: 0 }] };
  assert.equal(view.judgeDrag(axis), 1);
  view.mouseButton(6, { action: 'down', button: 'right', windowY: 460 });
  view.mouseMotion({ action: 'move', windowY: 120 });
  assert.equal(view.dragFrom, -1);
  view.mouseButton(6, { action: 'down', button: 'left', windowY: 460 });
  view.mouseMotion({ action: 'move', windowY: 458 });
  assert.equal(view.dragFrom, -1);
  view.mouseMotion({ action: 'up', button: 'left', windowY: 458 });
  assert.equal(view.pressedHandle, -1);
  view.mouseButton(6, { action: 'down', button: 'left', windowY: 460 });
  view.mouseButton(6, { action: 'move', windowY: 330, pressedButtons: ['left'] });
  assert.equal(view.dragFrom, 6);
  view.mouseMotion({ action: 'move', windowY: 250, pressedButtons: [] });
  assert.equal(view.dragFrom, -1);
  view.startDrag(6, -1000);
  assert.equal(view.dragTo, 0);
  view.cancelDrag();
  view.finishDrag(6, -1000);
  assert.deepEqual(view.order, DEFAULT_REORDERABLE_TABS);
});

test('the More badge follows a hidden Bots entry on the phone and never duplicates the rail badge', () => {
  const page = handlers(index, ['bottomTabBadge'], {tabNeedsYou});
  Object.assign(page, { botsBadgeCount: 7, threadsBadgeCount: 3, moreSheetTabs: () => ['bot'], expanded: () => false });
  assert.equal(page.bottomTabBadge('more'), 7);
  page.expanded = () => true;
  assert.equal(page.bottomTabBadge('more'), 7, 'hidden Bots still routes its badge to More on the rail');
  page.moreSheetTabs = () => [];
  assert.equal(page.bottomTabBadge('more'), 0);
  assert.equal(page.bottomTabBadge('bot'), 7);
  page.expanded = () => false;
  page.moreSheetTabs = () => ['tasks'];
  assert.equal(page.bottomTabBadge('more'), 0);
});

test('both filter states keep the 38 vp Unread button clipped after the conditional border', () => {
  const filter = read('ui/ActivityPage.ets').split('Button({ type: ButtonType.Capsule })')[1];
  assert.match(filter, /'全部' : '未读'[^]*?\.height\(38\)[^]*?\.border\(this\.unreadOnly \? \{ width: 0 \} : surfaceBorder[^]*?\.borderRadius\(19\)\.clip\(true\)\s+\.shadow/);
});

// Scan each modifier chain to its end. A radius on another child or a sibling cannot satisfy it.
function modifiers(text) {
  let end = 0;
  while (true) {
    const call = text.slice(end).match(/^\s*\.\w+\(/);
    if (!call) return text.slice(0, end);
    end += call[0].length;
    let depth = 1;
    while (depth && end < text.length) {
      if (text[end] === '(') depth++;
      if (text[end] === ')') depth--;
      end++;
    }
  }
}

test('closed borders own a final radius and normal buttons round their hover/focus surface throughout ArkUI', () => {
  const failures = [];
  for (const file of readdirSync(base, { recursive: true }).filter(f => f.endsWith('.ets'))) {
    const code = read(file);
    const report = offset => failures.push(file + ':' + code.slice(0, offset).split('\n').length);
    assert.doesNotMatch(code, /\.borderRadius\(\s*(?:999|RADIUS\.pill)\s*\)/, file);
    for (const match of code.matchAll(/\.border\(/g)) {
      const chain = modifiers(code.slice(match.index));
      if (/width:\s*\{\s*(left|right|top|bottom):[^,}]+\}/.test(chain)) continue; // Single-edge separator.
      if (!chain.includes('.borderRadius(')) report(match.index);
    }
    for (const match of code.matchAll(/ButtonType\.Normal[^}\n]*}\)/g)) {
      let rest = code.slice(match.index + match[0].length);
      if (rest.startsWith(' {')) {
        const indent = code.slice(code.lastIndexOf('\n', match.index) + 1, match.index).match(/^ */)[0];
        rest = rest.slice(rest.indexOf('\n' + indent + '}') + indent.length + 2);
      }
      if (!modifiers(rest).includes('.borderRadius(')) report(match.index);
    }
  }
  assert.deepEqual(failures, []);
});

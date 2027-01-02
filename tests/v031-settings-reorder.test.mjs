import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks } from 'node:module';
import { join } from 'node:path';
import test from 'node:test';
import { preferences } from './platform/storage.mjs';
import {
  DEFAULT_SETTINGS_PREFS, SETTINGS_PREFS_KEY, SettingsKeys, TERMINAL_FONT_SIZES,
  normalizeSettingsPrefs, parseSettingsPrefs, serializeSettingsPrefs
} from '../entry/src/main/ets/ui/models/SettingsPrefs.ets';
import {
  DEFAULT_REORDERABLE_TABS, isDefaultTabOrder, moveTabOrderItem, normalizeTabOrder, parseTabOrder,
  resolveCompactBottomTabs, resolveMoreSheetTabs
} from '../entry/src/main/ets/ui/models/TabOrder.ets';

const readUi = file => readFileSync(new URL('../entry/src/main/ets/ui/' + file + '.ets', import.meta.url), 'utf8');

const NEW_DEFAULT_TABS = ['bot', 'agents', 'workspace', 'activity', 'usage', 'automation', 'tasks', 'artifacts'];
const LEGACY_DEFAULT_TABS = ['bot', 'agents', 'usage', 'activity', 'automation', 'tasks', 'artifacts'];

const defaults = {
  terminalFontSize: 14, terminalInputMode: 'line', terminalSendEnter: true, terminalKeepScreenOn: false,
  chatWrapCode: false, chatEnterAction: 'send', chatSuggestions: true, chatAutoFollow: true, chatShowElapsed: true,
  browserConnection: 'auto', browserAddressDetails: false, browserConfirmExternal: true
};
const custom = {
  terminalFontSize: 15, terminalInputMode: 'direct', terminalSendEnter: false, terminalKeepScreenOn: true,
  chatWrapCode: true, chatEnterAction: 'newline', chatSuggestions: false, chatAutoFollow: false, chatShowElapsed: false,
  browserConnection: 'relay', browserAddressDetails: true, browserConfirmExternal: false
};

test('settings use independent defaults, strict booleans and closed enums', () => {
  assert.deepEqual(DEFAULT_SETTINGS_PREFS, defaults);
  const copy = normalizeSettingsPrefs();
  copy.terminalFontSize = 16;
  assert.deepEqual(normalizeSettingsPrefs(), defaults);
  assert.deepEqual(normalizeSettingsPrefs({
    terminalFontSize: '12', terminalInputMode: 'raw', terminalSendEnter: 'false', terminalKeepScreenOn: 1,
    chatWrapCode: 'true', chatEnterAction: 'enter', chatSuggestions: 'yes', chatAutoFollow: 0, chatShowElapsed: null,
    browserConnection: 'proxy', browserAddressDetails: {}, browserConfirmExternal: 'no'
  }), defaults);
  assert.deepEqual(normalizeSettingsPrefs({ chatWrapCode: false, browserConnection: 'lan' }, custom),
    { ...custom, chatWrapCode: false, browserConnection: 'lan' });
});

test('terminal size rounds and clamps finite numbers to 12 … 16, with a safe non-finite fallback', () => {
  assert.deepEqual(TERMINAL_FONT_SIZES, [12, 13, 14, 15, 16]);
  for (const [input, expected] of [[-1, 12], [12.4, 12], [12.5, 13], [15.9, 16], [100, 16],
    [NaN, 14], [Infinity, 14], [-Infinity, 14], ...TERMINAL_FONT_SIZES.map(n => [n, n])]) {
    assert.equal(normalizeSettingsPrefs({ terminalFontSize: input }).terminalFontSize, expected);
  }
});

test('preferences round-trip, discard unknown fields and recover from malformed or old records', () => {
  const json = serializeSettingsPrefs({ ...custom, extra: 'discard' });
  assert.deepEqual(JSON.parse(json), custom);
  assert.deepEqual(parseSettingsPrefs(json), custom);
  assert.equal(serializeSettingsPrefs(parseSettingsPrefs(json)), json);
  assert.deepEqual(parseSettingsPrefs('{"terminalFontSize":22,"browserConnection":"lan","chatAutoFollow":"no"}'),
    { ...defaults, terminalFontSize: 16, browserConnection: 'lan' });
  for (const raw of [undefined, null, '', '  ', '{', 'null', '0', 'false', '[]', '"line"', {}]) {
    assert.deepEqual(parseSettingsPrefs(raw), defaults);
  }
});

test('tab order uses new defaults only without valid preferences and fills short orders in legacy order', () => {
  assert.deepEqual(DEFAULT_REORDERABLE_TABS, NEW_DEFAULT_TABS);
  assert.equal(isDefaultTabOrder(), true);
  assert.deepEqual(resolveCompactBottomTabs(), ['feed', 'bot', 'agents', 'workspace', 'more']);
  assert.deepEqual(resolveMoreSheetTabs(), ['activity', 'usage', 'automation', 'tasks', 'artifacts']);

  for (const raw of [undefined, null, '', '  ', '[]', '["feed","more","bogus"]', ['feed', 'more']]) {
    assert.deepEqual(parseTabOrder(raw), NEW_DEFAULT_TABS);
  }
  assert.deepEqual(normalizeTabOrder(), NEW_DEFAULT_TABS);
  assert.deepEqual(normalizeTabOrder([]), NEW_DEFAULT_TABS);

  assert.deepEqual(parseTabOrder(JSON.stringify(LEGACY_DEFAULT_TABS)), [...LEGACY_DEFAULT_TABS, 'workspace']);
  assert.deepEqual(normalizeTabOrder(LEGACY_DEFAULT_TABS), [...LEGACY_DEFAULT_TABS, 'workspace']);
  assert.equal(isDefaultTabOrder(LEGACY_DEFAULT_TABS), false);
  assert.deepEqual(resolveCompactBottomTabs(LEGACY_DEFAULT_TABS), ['feed', 'bot', 'agents', 'usage', 'more']);
  assert.deepEqual(resolveMoreSheetTabs(LEGACY_DEFAULT_TABS), ['activity', 'automation', 'tasks', 'artifacts', 'workspace']);

  const customOrder = ['artifacts', 'tasks', 'automation', 'activity', 'usage', 'agents', 'bot'];
  assert.deepEqual(parseTabOrder(JSON.stringify(customOrder)), [...customOrder, 'workspace']);
  assert.deepEqual(resolveCompactBottomTabs(customOrder), ['feed', 'artifacts', 'tasks', 'automation', 'more']);
  assert.deepEqual(resolveMoreSheetTabs(customOrder), ['activity', 'usage', 'agents', 'bot', 'workspace']);

  assert.deepEqual(parseTabOrder('["tasks","bot"]'),
    ['tasks', 'bot', 'agents', 'usage', 'activity', 'automation', 'artifacts', 'workspace']);
  assert.deepEqual(normalizeTabOrder(['activity', 'tasks']),
    ['activity', 'tasks', 'bot', 'agents', 'usage', 'automation', 'artifacts', 'workspace']);
});

test('ThemeStore restores, merges and queues edits without clobbering appearance or tab order', async t => {
  // Supply only the platform color constants missing from the shared Node AbilityKit shim.
  const hook = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === '@kit.AbilityKit') {
        return { shortCircuit: true, url: 'data:text/javascript,export const ConfigurationConstant=' +
          '{ColorMode:{COLOR_MODE_DARK:1,COLOR_MODE_LIGHT:0,COLOR_MODE_NOT_SET:-1}}' };
      }
      return next(specifier, context);
    }
  });
  t.after(() => hook.deregister());
  const { ThemeStore } = await import('../entry/src/main/ets/ui/theme/ThemeStore.ets');
  const context = { config: { colorMode: 0 }, getApplicationContext: () => ({ setColorMode() {} }) };
  const saved = new Map([['mode', 'dark'], ['reducedEffects', true], ['tabOrder', '["tasks","bot"]'],
    [SETTINGS_PREFS_KEY, serializeSettingsPrefs(custom)]]);
  const app = new Map();
  const previous = globalThis.AppStorage;
  globalThis.AppStorage = { setOrCreate: (key, value) => app.set(key, value) };
  t.after(() => {
    if (previous === undefined) delete globalThis.AppStorage;
    else globalThis.AppStorage = previous;
  });
  let failRead = false;
  let failFlush = false;
  const get = (key, fallback) => saved.get(key) ?? fallback;
  t.mock.method(preferences, 'getPreferences', async (_context, options) => {
    assert.equal(options.name, 'appearance');
    return {
      getSync(key, fallback) {
        if (failRead) throw new Error('read failed');
        return get(key, fallback);
      },
      get, put: async (key, value) => saved.set(key, value),
      async flush() { if (failFlush) throw new Error('flush failed'); }
    };
  });
  const checkPublished = values => {
    for (const [field, value] of Object.entries(values)) {
      const key = 'orca' + field[0].toUpperCase() + field.slice(1);
      assert.equal(SettingsKeys[field], key);
      assert.equal(app.get(key), value, key);
    }
  };
  const store = new ThemeStore(context);
  checkPublished(defaults);
  await store.open();
  checkPublished(custom);
  const pending = store.setSettingsPrefs({ terminalFontSize: 99 });
  assert.equal(app.get('orcaTerminalFontSize'), 16);
  await Promise.all([pending, store.setSettingsPrefs({ chatWrapCode: false }),
    store.setSettingsPrefs({ browserConnection: 'lan' })]);
  const next = { ...custom, terminalFontSize: 16, chatWrapCode: false, browserConnection: 'lan' };
  assert.deepEqual(parseSettingsPrefs(saved.get(SETTINGS_PREFS_KEY)), next);
  const reopened = new ThemeStore(context);
  await reopened.open();
  checkPublished(next);
  assert.equal(app.get('orcaThemeMode'), 'dark');
  assert.equal(app.get('orcaReducedEffects'), true);
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), normalizeTabOrder(['tasks', 'bot']));
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')),
    ['tasks', 'bot', 'agents', 'usage', 'activity', 'automation', 'artifacts', 'workspace']);

  const lateTabs = new ThemeStore(context);
  await Promise.all([lateTabs.setTabOrder(['activity', 'usage']), lateTabs.open()]);
  const lateExpected = ['activity', 'usage', 'bot', 'agents', 'automation', 'tasks', 'artifacts', 'workspace'];
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), lateExpected);
  assert.equal(saved.get('tabOrder'), JSON.stringify(lateExpected));
  const restartedTabs = new ThemeStore(context);
  await restartedTabs.open();
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), lateExpected);
  await restartedTabs.setTabOrder(lateExpected, ['bot', 'activity']);
  const withHidden = new ThemeStore(context);
  await withHidden.open();
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), { order: lateExpected, hidden: ['bot', 'activity'] });
  assert.equal(saved.get('tabOrder'), app.get('orcaTabOrder'));
  await withHidden.resetTabOrder();
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), NEW_DEFAULT_TABS);
  assert.equal(saved.get('tabOrder'), JSON.stringify(NEW_DEFAULT_TABS));
  const resetRestart = new ThemeStore(context);
  await resetRestart.open();
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), NEW_DEFAULT_TABS);

  failFlush = true;
  await assert.rejects(reopened.setSettingsPrefs({ chatShowElapsed: true }), /flush failed/);
  failFlush = false;
  await reopened.setSettingsPrefs({ terminalSendEnter: true });
  checkPublished({ ...next, chatShowElapsed: true, terminalSendEnter: true });
  const early = new ThemeStore(context);
  await Promise.all([early.setSettingsPrefs({ chatWrapCode: true }), early.open()]);
  checkPublished({ ...next, chatShowElapsed: true, terminalSendEnter: true, chatWrapCode: true });
  const snapshot = saved.get(SETTINGS_PREFS_KEY);
  failRead = true;
  const unavailable = new ThemeStore(context);
  await unavailable.open();
  await assert.rejects(unavailable.setSettingsPrefs({ chatWrapCode: false }), /read settings/);
  assert.equal(saved.get(SETTINGS_PREFS_KEY), snapshot);
  assert.equal(app.get('orcaThemeMode'), 'dark');
});

test('ThemeStore restores the new default across restarts when no tab order is saved, without writing it back', async t => {
  const hook = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === '@kit.AbilityKit') {
        return { shortCircuit: true, url: 'data:text/javascript,export const ConfigurationConstant=' +
          '{ColorMode:{COLOR_MODE_DARK:1,COLOR_MODE_LIGHT:0,COLOR_MODE_NOT_SET:-1}}' };
      }
      return next(specifier, context);
    }
  });
  t.after(() => hook.deregister());
  const { ThemeStore } = await import('../entry/src/main/ets/ui/theme/ThemeStore.ets');
  const context = { config: { colorMode: 0 }, getApplicationContext: () => ({ setColorMode() {} }) };
  const saved = new Map();
  const app = new Map();
  const previous = globalThis.AppStorage;
  globalThis.AppStorage = { setOrCreate: (key, value) => app.set(key, value) };
  t.after(() => {
    if (previous === undefined) delete globalThis.AppStorage;
    else globalThis.AppStorage = previous;
  });
  t.mock.method(preferences, 'getPreferences', async (_context, options) => {
    assert.equal(options.name, 'appearance');
    return {
      getSync: (key, fallback) => saved.get(key) ?? fallback,
      get: (key, fallback) => saved.get(key) ?? fallback,
      put: async (key, value) => saved.set(key, value),
      flush: async () => {}
    };
  });
  const fresh = new ThemeStore(context);
  await fresh.open();
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), NEW_DEFAULT_TABS);
  assert.equal(saved.has('tabOrder'), false);
  const restarted = new ThemeStore(context);
  await restarted.open();
  assert.deepEqual(JSON.parse(app.get('orcaTabOrder')), NEW_DEFAULT_TABS);
  assert.equal(saved.has('tabOrder'), false);
});

test('every insertion preserves the other positions in order and the locked compact slots', () => {
  const order = Object.freeze([...DEFAULT_REORDERABLE_TABS]);
  for (let from = 0; from < order.length; from++) {
    for (let to = 0; to < order.length; to++) {
      const next = moveTabOrderItem(order, from, to);
      assert.equal(next[to], order[from]);
      assert.deepEqual(next.filter((_, i) => i !== to), order.filter((_, i) => i !== from));
      const bar = resolveCompactBottomTabs(next);
      assert.deepEqual(bar, ['feed', ...next.slice(0, 3), 'more']);
      assert.deepEqual(resolveMoreSheetTabs(next), next.slice(3));
    }
  }
});

test('locked, invalid, duplicate and out-of-range rows never move an unrelated tab', () => {
  const dirty = ['feed', 'usage', 'usage', 'unknown', 'bot', 'tasks', 'more'];
  const normalized = normalizeTabOrder(dirty);
  for (const index of [-1, 0, 3, 6, 7, 1.2, Infinity, NaN]) {
    assert.deepEqual(moveTabOrderItem(dirty, index, 4), normalized);
    assert.deepEqual(moveTabOrderItem(dirty, 4, index), normalized);
  }
  assert.deepEqual(moveTabOrderItem(dirty, 1, 2), normalized);
  assert.deepEqual(moveTabOrderItem(dirty, 5, 1), normalizeTabOrder(['tasks', 'usage', 'bot']));
  assert.deepEqual(moveTabOrderItem([], 0, 1), DEFAULT_REORDERABLE_TABS);
});

test('three preference sheets bind all keys and use the shared visual primitives', () => {
  const page = readUi('SettingsPage');
  const sheet = readUi('SettingsPrefsSheet');
  for (const group of ['terminal', 'chat', 'browser']) {
    assert.ok(page.includes("this.openSetting('" + group + "')"));
    assert.ok(page.includes("selected: this.selected('" + group + "')"));
    assert.ok(sheet.includes('this.' + group + '()'));
  }
  for (const field of Object.keys(defaults)) {
    assert.ok(sheet.includes('@StorageProp(SettingsKeys.' + field + ')'), field);
    assert.match(sheet, new RegExp('this\\.save\\(\\{\\s*' + field + ':'));
  }
  for (const name of ['GroupedCard', 'GroupedDivider', 'SegmentedControl', 'Typography', 'Motion']) {
    assert.ok(sheet.includes(name));
  }
  assert.match(page, /export \{ MoreTabReorderView \} from '\.\/MoreTabReorderView'/);
});

test('API 13 drag uses a direct handle pan with cancellation and accessible alternatives', () => {
  const view = readUi('MoreTabReorderView');
  assert.match(view, /more_rail_hint.*more_reorder_hint/);
  assert.doesNotMatch(view, /底部标签栏|in the tab bar/);
  assert.doesNotMatch(view, /GestureMode\.Sequence|LongPressGesture|this\.editing/);
  assert.match(view, /priorityGesture\(\s*PanGesture\(\{ direction: PanDirection\.Vertical, distance: 1/);
  assert.match(view, /onGestureJudgeBegin.*this\.judgeDrag/);
  assert.match(view, /\.onActionEnd\([\s\S]*?this\.finishDrag\(index, event\.offsetY\)/);
  assert.match(view, /\.onActionCancel\(\(\) => \{\s*if \(this\.pressedHandle < 0\) this\.cancelDrag\(\)/);
  assert.match(view, /@StorageProp\(REDUCED_EFFECTS_STORAGE_KEY\)/);
  assert.match(view, /this\.dragFrom < 0 \|\| this\.reducedEffects/);
  assert.match(view, /accessibilityText\(localized\([\s\S]*?more_move_up[\s\S]*?more_move_down/);
  assert.match(view, /this\.onReset\(\)/);
  assert.match(view, /this\.destination\('feed'[^]*?this\.item\(id, index\)/);
  assert.match(view, /onClick\(\(\) => \{\s*if \(this\.dragFrom < 0 && Date\.now\(\) >= this\.suppressClickUntil\) this\.onOpen\(id\)/);
  for (const src of [view, readUi('SettingsPrefsSheet'), readUi('SettingsPage')]) {
    assert.doesNotMatch(src, /(?<![.\w])animateTo\s*\(|\b(?:GestureHandler|PanGestureHandler|LongPressGestureHandler|systemMaterial|BlurStyleActivePolicy)\b/);
    assert.doesNotMatch(src, /Circle\(\).*\.fill\(/);
  }
  // When a local SDK is present, verify the exact legacy signatures, including the zero-argument cancel callback.
  if (process.env.DEVECO_SDK_HOME) {
    const dir = join(process.env.DEVECO_SDK_HOME, 'default', 'openharmony', 'ets', 'component');
    const gesture = readFileSync(join(dir, 'gesture.d.ts'), 'utf8');
    assert.match(gesture, /mouse: 1001[^]*?mouse wheel: 0/);
    for (const signature of ['Vertical,', 'offsetY: number;', '} | PanGestureOptions): PanGestureInterface;',
      'onActionCancel(event: () => void): PanGestureInterface;',
      ...['Start', 'Update', 'End'].map(phase => 'onAction' + phase + '(event: (event: GestureEvent) => void): PanGestureInterface;')]) {
      const end = gesture.lastIndexOf(signature);
      assert.ok(end >= 0, signature);
      const doc = gesture.slice(gesture.lastIndexOf('/**', end), end);
      assert.ok(Number(doc.match(/@since\s+(\d+)/)?.[1]) <= 13, signature);
    }
  }
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks } from 'node:module';
import test from 'node:test';
import { preferences } from './platform/storage.mjs';
import {
  DEFAULT_USAGE_DISPLAY_MODE,
  USAGE_DISPLAY_PREF_KEY,
  USAGE_DISPLAY_STORAGE_KEY,
  formatResetCountdownText,
  parseUsageDisplayMode,
  resolveUsageDisplay,
  serializeUsageDisplayMode,
  visibleUsageProviders
} from '../entry/src/main/ets/ui/models/UsageDisplay.ets';
import { usageMeters } from '../entry/src/main/ets/rpc/ChatCommands.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

function strings(locale) {
  const parsed = JSON.parse(read(`entry/src/main/resources/${locale}/element/string.json`));
  return new Map(parsed.string.map(entry => [entry.name, entry.value]));
}

test('usage display resolves used and remaining values with a single rounding step', () => {
  assert.equal(DEFAULT_USAGE_DISPLAY_MODE, 'used');
  assert.deepEqual(resolveUsageDisplay(0, 'used'),
    { mode: 'used', usedPercent: 0, percent: 0, fillFromEnd: false, tone: 'ok' });
  assert.deepEqual(resolveUsageDisplay(0, 'remaining'),
    { mode: 'remaining', usedPercent: 0, percent: 100, fillFromEnd: false, tone: 'ok' });
  assert.deepEqual(resolveUsageDisplay(74.5, 'used'),
    { mode: 'used', usedPercent: 75, percent: 75, fillFromEnd: false, tone: 'warning' });
  assert.deepEqual(resolveUsageDisplay(74.5, 'remaining'),
    { mode: 'remaining', usedPercent: 75, percent: 25, fillFromEnd: false, tone: 'warning' });
  assert.deepEqual(resolveUsageDisplay(85, 'used'),
    { mode: 'used', usedPercent: 85, percent: 85, fillFromEnd: false, tone: 'danger' });
  assert.deepEqual(resolveUsageDisplay(85, 'remaining'),
    { mode: 'remaining', usedPercent: 85, percent: 15, fillFromEnd: false, tone: 'danger' });
  assert.deepEqual(resolveUsageDisplay(100, 'remaining'),
    { mode: 'remaining', usedPercent: 100, percent: 0, fillFromEnd: false, tone: 'danger' });
  assert.equal(resolveUsageDisplay(74.5, 'remaining').percent + resolveUsageDisplay(74.5, 'used').percent, 100);
});

test('usage display clamps invalid percentages before deriving remaining', () => {
  for (const [raw, used, remaining] of [
    [Number.NaN, 0, 100],
    [Number.POSITIVE_INFINITY, 0, 100],
    [Number.NEGATIVE_INFINITY, 0, 100],
    [-12, 0, 100],
    [100.4, 100, 0],
    [240, 100, 0]
  ]) {
    const usedResult = resolveUsageDisplay(raw, 'used');
    const remainingResult = resolveUsageDisplay(raw, 'remaining');
    assert.equal(usedResult.usedPercent, used);
    assert.equal(usedResult.percent, used);
    assert.equal(remainingResult.usedPercent, used);
    assert.equal(remainingResult.percent, remaining);
  }
  for (const raw of [null, undefined, '', {}, [], -1, 2]) {
    assert.equal(parseUsageDisplayMode(raw), 'used');
  }
  assert.equal(parseUsageDisplayMode('remaining'), 'remaining');
  assert.equal(parseUsageDisplayMode(' remaining '), 'remaining');
  assert.equal(parseUsageDisplayMode('used'), 'used');
  assert.equal(parseUsageDisplayMode('unknown'), 'used');
  assert.equal(serializeUsageDisplayMode('remaining'), 'remaining');
  assert.equal(serializeUsageDisplayMode('used'), 'used');
});

test('usage warning colors stay tied to raw used percent in both display modes', () => {
  assert.equal(resolveUsageDisplay(64.9, 'remaining').tone, 'ok');
  assert.equal(resolveUsageDisplay(65, 'remaining').tone, 'warning');
  assert.equal(resolveUsageDisplay(84.9, 'remaining').tone, 'warning');
  assert.equal(resolveUsageDisplay(85, 'remaining').tone, 'danger');
  assert.equal(resolveUsageDisplay(-20, 'remaining').tone, 'ok');
  assert.equal(resolveUsageDisplay(Number.NaN, 'remaining').tone, 'ok');
});

test('bilingual usage mode and percent copy keep exactly one visible percent sign', () => {
  const base = strings('base');
  const english = strings('en_US');
  assert.equal(base.get('usage_mode_used'), '已用');
  assert.equal(base.get('usage_mode_remaining'), '剩余');
  assert.equal(english.get('usage_mode_used'), 'Used');
  assert.equal(english.get('usage_mode_remaining'), 'Remaining');
  for (const key of ['aux_usage_percent_used', 'aux_usage_percent_remaining',
    'aux_usage_percent_used_a11y', 'aux_usage_percent_remaining_a11y',
    'aux_usage_used', 'aux_usage_used_a11y', 'aux_usage_remaining', 'aux_usage_remaining_a11y']) {
    for (const [locale, map] of [['base', base], ['en_US', english]]) {
      const template = map.get(key);
      assert.ok(template, `${locale}:${key}`);
      assert.match(template, /%s%%/, `${locale}:${key}`);
      assert.equal(template.replace(/%s/g, '').replace(/%%/g, '').includes('%'), false, `${locale}:${key}`);
      const args = template.startsWith('%s,') || template.startsWith('%s，') ? ['weekly', '75'] : ['75'];
      let formatted = template;
      for (const arg of args) {
        formatted = formatted.replace(/%s/, arg);
      }
      formatted = formatted.replace(/%%/g, '%');
      assert.equal((formatted.match(/%/g) ?? []).length, 1, `${locale}:${key}`);
      assert.match(formatted, /75%/);
    }
    assert.deepEqual(english.get(key).match(/%s/g), base.get(key).match(/%s/g), key);
  }
});

test('AccountUsageSheet shares one mode control across summary, provider, and session cards', () => {
  const sheet = read('entry/src/main/ets/ui/AccountUsageSheet.ets');
  const summaryIndex = sheet.indexOf('this.summaryCard()');
  const controlIndex = sheet.indexOf('this.usageDisplayControl()');
  const listIndex = sheet.indexOf('if (this.reading)');
  assert.ok(summaryIndex > 0 && controlIndex > summaryIndex && listIndex > controlIndex);
  assert.match(sheet, /UsageProviderCard\(\{ provider, displayMode: this\.displayMode\(\) \}\)/);
  assert.match(sheet, /displayMode: this\.displayMode\(\)/);
  assert.match(sheet, /resolveUsageDisplay\(meter\.percent, this\.displayMode\)/);
  assert.doesNotMatch(sheet, /clampUsagePercent\(/);
  assert.doesNotMatch(sheet, /%d%/);
});

test('ThemeStore persists usage display mode in appearance preferences with late-read protection', async t => {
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
  const { SETTINGS_PREFS_KEY, parseSettingsPrefs, serializeSettingsPrefs } =
    await import('../entry/src/main/ets/ui/models/SettingsPrefs.ets');
  const context = { config: { colorMode: 0 }, getApplicationContext: () => ({ setColorMode() {} }) };
  const saved = new Map();
  const settingsSnapshot = serializeSettingsPrefs(parseSettingsPrefs(''));
  saved.set(SETTINGS_PREFS_KEY, settingsSnapshot);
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
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'used');
  await fresh.open();
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'used');
  assert.equal(saved.has(USAGE_DISPLAY_PREF_KEY), false);
  assert.equal(saved.get(SETTINGS_PREFS_KEY), settingsSnapshot);
  assert.equal(JSON.parse(saved.get(SETTINGS_PREFS_KEY)).usageDisplayMode, undefined);

  saved.set(USAGE_DISPLAY_PREF_KEY, 'remaining');
  const restored = new ThemeStore(context);
  await restored.open();
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'remaining');

  saved.set(USAGE_DISPLAY_PREF_KEY, 'bogus');
  const invalid = new ThemeStore(context);
  await invalid.open();
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'used');

  const queued = new ThemeStore(context);
  await queued.open();
  await Promise.all([queued.setUsageDisplayMode('remaining'), queued.setUsageDisplayMode('used')]);
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'used');
  assert.equal(saved.get(USAGE_DISPLAY_PREF_KEY), 'used');

  saved.set(USAGE_DISPLAY_PREF_KEY, 'used');
  const late = new ThemeStore(context);
  await Promise.all([late.setUsageDisplayMode('remaining'), late.open()]);
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'remaining');
  assert.equal(saved.get(USAGE_DISPLAY_PREF_KEY), 'remaining');
  assert.equal(saved.get(SETTINGS_PREFS_KEY), settingsSnapshot);

  const restarted = new ThemeStore(context);
  await restarted.open();
  assert.equal(app.get(USAGE_DISPLAY_STORAGE_KEY), 'remaining');
});

test('visibleUsageProviders keeps only providers with meters or active fetches, with empty-all fallback', () => {
  const meterWindow = { usedPercent: 50, windowMinutes: 300, resetsAt: null };
  const codex = { id: 'codex', title: 'Codex', readings: [{ key: 'active', label: '当前登录', fetching: false,
    rateLimits: { provider: 'codex', status: 'ok', session: meterWindow } }] };
  const claudeError = { id: 'claude', title: 'Claude Code', readings: [{ key: 'active', label: '当前登录', fetching: false,
    rateLimits: { provider: 'claude', status: 'error' } }] };
  const agy = { id: 'antigravity', title: 'Antigravity', readings: [{ key: 'active', label: '当前登录', fetching: false,
    rateLimits: { provider: 'antigravity', status: 'ok', session: meterWindow } }] };
  const cursorEmpty = { id: 'cursor', title: 'Cursor', readings: [{ key: 'active', label: '当前登录', fetching: false,
    rateLimits: { provider: 'cursor', status: 'ok' } }] };
  const grokFetching = { id: 'grok', title: 'Grok', readings: [{ key: 'active', label: '当前登录', fetching: true }] };

  assert.deepEqual(visibleUsageProviders([codex, claudeError, agy, cursorEmpty]).map(p => p.id), ['codex', 'antigravity']);
  assert.deepEqual(visibleUsageProviders([claudeError, grokFetching]).map(p => p.id), ['grok']);
  assert.deepEqual(visibleUsageProviders([claudeError, cursorEmpty]).map(p => p.id), ['claude', 'cursor']);
  assert.deepEqual(visibleUsageProviders([]), []);
});

test('AccountUsageSheet keys provider and reading cards by timestamp and meter values so refresh repaints', () => {
  const sheet = read('entry/src/main/ets/ui/AccountUsageSheet.ets');
  assert.match(sheet, /private providerRenderKey\(provider: UsageProvider\): string/);
  assert.match(sheet, /\(provider: UsageProvider\) => this\.providerRenderKey\(provider\)/);
  assert.match(sheet, /row\.rateLimits\?\.updatedAt/);
});

test('usageMeters deduplicates period labels into concise Chinese, groups by model, and sorts shorter first', () => {
  const meters = usageMeters({
    provider: 'antigravity',
    status: 'ok',
    buckets: [
      { name: 'Gemini Models · Weekly', windowName: 'Weekly Limit', usedPercent: 11, windowMinutes: 0, resetsAt: 1799024997000, resetDescription: null },
      { name: 'Gemini Models · Five Hour', windowName: 'Five Hour Limit', usedPercent: 41, windowMinutes: 0, resetsAt: 1798869837000, resetDescription: null },
      { name: 'Claude and GPT models · Weekly', windowName: 'Weekly', usedPercent: 50, windowMinutes: 10080, resetsAt: 1799385216000, resetDescription: null },
      { name: 'Claude and GPT models · Five Hour', windowName: 'Five Hour', usedPercent: 0, windowMinutes: 300, resetsAt: null, resetDescription: null }
    ]
  });
  assert.deepEqual(meters.map(m => m.label), [
    'Gemini Models · 5 小时',
    'Gemini Models · 每周',
    'Claude and GPT models · 5 小时',
    'Claude and GPT models · 每周'
  ]);
  assert.equal(meters[0].resetsAt, 1798869837000);
  assert.equal(meters[2].resetsAt, undefined);
});

test('formatResetCountdownText formats relative reset countdown cleanly', () => {
  const now = 1000000000000;
  assert.equal(formatResetCountdownText(now + 30 * 1000, '天', '小时', '分钟', now), '');
  assert.equal(formatResetCountdownText(now - 5000, '天', '小时', '分钟', now), '');
  assert.equal(formatResetCountdownText(now + 45 * 60000, '天', '小时', '分钟', now), '45 分钟');
  assert.equal(formatResetCountdownText(now + 2 * 3600000, '天', '小时', '分钟', now), '2 小时');
  assert.equal(formatResetCountdownText(now + (2 * 60 + 15) * 60000, '天', '小时', '分钟', now), '2 小时 15 分钟');
  assert.equal(formatResetCountdownText(now + 3 * 86400000, '天', '小时', '分钟', now), '3 天');
  assert.equal(formatResetCountdownText(now + (2 * 24 + 5) * 3600000, '天', '小时', '分钟', now), '2 天 5 小时');
  assert.equal(formatResetCountdownText(Number.NaN, '天', '小时', '分钟', now), undefined);
  assert.equal(formatResetCountdownText(0, '天', '小时', '分钟', now), undefined);
});

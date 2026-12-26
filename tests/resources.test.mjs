import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

function strings(locale) {
  const path = new URL(`../entry/src/main/resources/${locale}/element/string.json`, import.meta.url);
  const parsed = JSON.parse(readFileSync(path, 'utf8'));
  const map = new Map();
  for (const entry of parsed.string) {
    assert.equal(map.has(entry.name), false, `duplicate string name: ${entry.name}`);
    assert.equal(typeof entry.value, 'string');
    assert.notEqual(entry.value.trim(), '', `empty value: ${entry.name}`);
    map.set(entry.name, entry.value);
  }
  return map;
}

test('base and en_US string resources expose the same keys', () => {
  const base = strings('base');
  const english = strings('en_US');
  assert.deepEqual([...english.keys()].sort(), [...base.keys()].sort());
  for (const [key, text] of base) {
    assert.deepEqual(english.get(key).match(/%(?:\d+\$)?[dsf]/g), text.match(/%(?:\d+\$)?[dsf]/g), key);
  }
});

test('recovery diagnostics and attachment delivery have complete bilingual labels', () => {
  const base = strings('base');
  const english = strings('en_US');
  const sheet = readFileSync(new URL('../entry/src/main/ets/ui/ConnectionDiagnosticsSheet.ets', import.meta.url), 'utf8');
  const keys = new Set([...sheet.matchAll(/app\.string\.(diag_recovery_\w+)/g)].map(match => match[1]));
  assert.deepEqual(keys, new Set([...base.keys()].filter(key => key.startsWith('diag_recovery_'))));
  for (const key of [...keys, 'bot_att_busy', 'bot_att_partial', 'bot_att_share_unavailable', 'bot_att_timeout']) {
    assert.match(base.get(key), /\p{Script=Han}/u, key);
    assert.match(english.get(key), /[a-z]/i, key);
    assert.doesNotMatch(english.get(key), /\p{Script=Han}/u, key);
  }
});

test('Index string references resolve in both locales with matching format arguments', () => {
  const base = strings('base');
  const english = strings('en_US');
  const code = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  for (const [, key] of code.matchAll(/(?:app\.string\.|\bt\(')(\w+)/g)) {
    assert.ok(base.has(key) && english.has(key), key);
    assert.deepEqual(english.get(key).match(/%[ds]/g), base.get(key).match(/%[ds]/g), key);
  }
});

test('English strings are actually translated for navigation and settings', () => {
  const english = strings('en_US');
  for (const key of ['nav_home', 'nav_workspace', 'settings_title', 'settings_app_lock', 'settings_system_notifications']) {
    assert.match(english.get(key), /[A-Za-z]/);
  }
});

test('Bot management strings match all pane and model references, fallbacks and format arguments', () => {
  const base = strings('base');
  const english = strings('en_US');
  const files = ['../pages/Index', 'BotManagementSheet', 'BotMemoryHistoryPane', 'BotTidyUpPane', 'BotItemsPage', 'models/BotUpkeep',
    'BotMemoryFactsPane', 'BotToolsPane', 'models/BotMemoryFacts', 'models/BotToolList'];
  const code = files.map(file => readFileSync(new URL(
    '../entry/src/main/ets/ui/' + file + '.ets', import.meta.url), 'utf8')).join('\n');
  const pattern = /^bot_(?:mgmt|memory_history|tidy|memory_fact|tools)_/;
  const keys = new Set([...code.matchAll(/'(?:app\.string\.)?(bot_\w+)'/g)].map(m => m[1]).filter(k => pattern.test(k)));
  assert.deepEqual(new Set([...base.keys()].filter(k => pattern.test(k))), keys);
  for (const key of keys) {
    assert.doesNotMatch(english.get(key), /\p{Script=Han}/u, key);
    assert.deepEqual(english.get(key).match(/%[ds]/g), base.get(key).match(/%[ds]/g), key);
  }
  for (const [, key, fallback] of code.matchAll(/\bt\('(bot_\w+)', '([^']+)'\)/g)) {
    if (pattern.test(key)) assert.equal(base.get(key), fallback, key);
  }
});

test('usage mode labels and unified percent copy keep one visible percent sign in both locales', () => {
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
      assert.match(template, /%s%%/, `${locale}:${key}`);
      assert.equal(template.replace(/%s/g, '').replace(/%%/g, '').includes('%'), false, `${locale}:${key}`);
    }
    assert.deepEqual(english.get(key).match(/%s/g), base.get(key).match(/%s/g), key);
  }
});

test('shared reorder hint, silent notification label, and retained navigation keys stay bilingual', () => {
  const base = strings('base');
  const english = strings('en_US');
  assert.doesNotMatch(base.get('more_reorder_hint'), /底部/);
  assert.doesNotMatch(english.get('more_reorder_hint'), /\bbottom\b/i);
  assert.match(base.get('settings_system_notifications'), /静默/);
  assert.match(base.get('settings_system_notifications'), /通知中心/);
  assert.match(english.get('settings_system_notifications'), /silent/i);
  assert.match(english.get('settings_system_notifications'), /notification center/i);
  for (const key of ['nav_home']) {
    assert.ok(base.has(key) && english.has(key), key);
  }
  for (const key of ['nav_expand', 'nav_collapse']) {
    assert.equal(base.has(key) || english.has(key), false, key);
  }
});

test('Agent session release strings have English translations, matching format arguments and a call site', () => {
  const base = strings('base');
  const english = strings('en_US');
  const files = ['ui/AgentHistorySheet', 'ui/SessionDetailPage', 'ui/ChatPane', 'ui/ChatMediaSheet', 'ui/ChatRewindPanel',
    'ui/ChatMessage', 'ui/models/ChatMarkdown', 'rpc/AgentSessionExtras'];
  const code = files.map(file => readFileSync(new URL(
    '../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')).join('\n');
  for (const [key, value] of base) {
    if (!key.startsWith('agent22_')) continue;
    assert.match(english.get(key), /[A-Za-z]/, key);
    assert.doesNotMatch(english.get(key), /\p{Script=Han}/u, key);
    assert.deepEqual(value.match(/%[ds]/g), english.get(key).match(/%[ds]/g), key);
    assert.ok(code.includes("'" + key + "'") || code.includes("'app.string." + key + "'"), key);
  }
});

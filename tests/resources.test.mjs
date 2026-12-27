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

test('week 4 shared strings have both translations and the agreed argument lists', () => {
  // Reserved before the four consumers land. A missing key in both locales must still fail.
  const names = [
    'tasks_repo_all', 'tasks_repo_filter', 'tasks_repo_source', 'tasks_repo_unavailable',
    'tasks_repo_selection_reset', 'tasks_repo_list_failed', 'tasks_repo_partial_error', 'tasks_repo_all_failed',
    'tasks_repo_incomplete', 'tasks_repo_empty_repos', 'tasks_repo_empty_page', 'tasks_repo_unauthorized',
    'tasks_repo_unsupported', 'tasks_repo_progress', 'tasks_repo_first_page', 'tasks_repo_retry', 'tasks_repo_load_more',
    'chat_auto_ran_scheduled', 'chat_auto_expand', 'chat_auto_collapse', 'chat_auto_copy', 'chat_auto_view_full',
    'chat_auto_today', 'chat_auto_yesterday',
    'read_state_unconfirmed', 'read_state_mark_read', 'read_state_unread_only', 'read_state_unread',
    'read_state_unseen', 'read_state_unread_chats', 'read_state_other_unread',
    'workflow_title', 'workflow_runs', 'workflow_previous', 'workflow_stage_progress', 'workflow_completed_summary', 'workflow_succeeded_count',
    'workflow_failed_count', 'workflow_queued_count', 'workflow_running', 'workflow_queued', 'workflow_finished',
    'workflow_succeeded', 'workflow_failed', 'workflow_cancelled', 'workflow_unknown_state', 'workflow_stage',
    'workflow_unphased', 'workflow_agents', 'workflow_expand', 'workflow_collapse', 'workflow_incomplete',
    'workflow_truncated_hint', 'workflow_omitted_count'
  ];
  const args = {
    tasks_repo_source: ['%s'],
    tasks_repo_progress: ['%d', '%d'],
    workflow_runs: ['%d'],
    workflow_stage_progress: ['%d', '%d'],
    workflow_completed_summary: ['%d', '%d'],
    workflow_succeeded_count: ['%d'],
    workflow_failed_count: ['%d'],
    workflow_queued_count: ['%d'],
    workflow_stage: ['%d'],
    workflow_omitted_count: ['%d']
  };
  for (const locale of ['base', 'en_US']) {
    const map = strings(locale);
    const reserved = [...map.keys()].filter(key => /^(tasks_repo|chat_auto|read_state|workflow)_/.test(key));
    assert.deepEqual(reserved.sort(), [...names].sort(), locale);
    for (const key of names) {
      const value = map.get(key);
      assert.match(value, locale === 'base' ? /\p{Script=Han}/u : /[a-z]/i, key);
      if (locale === 'en_US') assert.doesNotMatch(value, /\p{Script=Han}/u, key);
      assert.deepEqual(value.match(/%[dsf]/g) ?? [], args[key] ?? [], key);
      assert.doesNotMatch(value.replace(/%[dsf]/g, ''), /%/, key);
    }
  }
});

test('workflow card resolves all reserved strings and uses theme colors available in both modes', () => {
  const card = readFileSync(new URL('../entry/src/main/ets/ui/WorkflowSummaryCard.ets', import.meta.url), 'utf8');
  const names = new Set([...card.matchAll(/app\.string\.(workflow_\w+)/g)].map(m => m[1]));
  for (const locale of ['base', 'en_US']) {
    assert.deepEqual(names, new Set([...strings(locale).keys()].filter(key => key.startsWith('workflow_'))));
  }
  for (const mode of ['base', 'dark']) {
    const file = new URL('../entry/src/main/resources/' + mode + '/element/color.json', import.meta.url);
    const colors = new Set(JSON.parse(readFileSync(file, 'utf8')).color.map(item => item.name));
    for (const [, name] of card.matchAll(/app\.color\.(\w+)/g)) assert.ok(colors.has(name), mode + '/' + name);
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

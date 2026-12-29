import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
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

test('all literal app.string references resolve in both catalogs including terminal resources', t => {
  const root = new URL('../entry/src/main/ets/', import.meta.url);
  const keys = readdirSync(root, { recursive: true }).filter(file => /\.(ets|ts)$/.test(file)).flatMap(file =>
    [...readFileSync(new URL(file.replaceAll('\\', '/'), root), 'utf8')
      .matchAll(/\$r\(\s*['"]app\.string\.(\w+)['"]/g)].map(match => match[1]));
  assert.ok(keys.length > 0);
  for (const locale of ['base', 'en_US']) {
    const all = strings(locale);
    const terminal = new URL('../entry/src/main/resources/' + locale + '/element/terminal.json', import.meta.url);
    for (const { name, value } of JSON.parse(readFileSync(terminal, 'utf8')).string) {
      assert.ok(!all.has(name), name);
      all.set(name, value);
    }
    for (const key of keys) assert.ok(all.has(key), locale + '/' + key);
  }
  t.diagnostic(keys.length + ' references, ' + new Set(keys).size + ' distinct keys, both locales');
});

test('base and en_US string resources expose the same keys', () => {
  const base = strings('base');
  const english = strings('en_US');
  assert.deepEqual([...english.keys()].sort(), [...base.keys()].sort());
  for (const [key, text] of base) {
    assert.deepEqual(english.get(key).match(/%(?:\d+\$)?[dsf]/g), text.match(/%(?:\d+\$)?[dsf]/g), key);
  }
});

test('item labels are reserved once and every recovery string has a consumer and matching translations', () => {
  const base = strings('base');
  const english = strings('en_US');
  for (const [key, zh, en] of [
    ['bot_item_status_label', '状态', 'Status'], ['bot_item_done_means_label', '完成条件', 'Done means'],
    ['bot_item_activity_heading', '活动记录', 'Activity'], ['bot_item_filter_label', '筛选', 'Filter']
  ]) {
    assert.deepEqual([base.get(key), english.get(key)], [zh, en]);
  }
  const source = ['ui/HomePage', 'ui/PairingSheet', 'ui/WorkspaceListPage', 'ui/ConnectionDiagnosticsSheet',
    'ui/models/Presentation', 'pages/Index'].map(file =>
    readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')).join('\n');
  for (const key of ['pairing_again', 'pairing_other_host', 'pairing_old_code', 'pairing_again_hint',
    'pres_catalog_recovery', 'pres_storage_read', 'pres_unlock_retry', 'pres_memory_retry', 'pres_pairing_missing',
    'pres_pairing_corrupt', 'pres_relay_repair', 'pres_secure_connection', 'pres_storage_retry']) {
    assert.match(base.get(key), /\p{Script=Han}/u);
    assert.match(english.get(key), /[a-z]/i);
    assert.doesNotMatch(english.get(key), /\p{Script=Han}/u);
    assert.ok(source.includes("'" + key + "'") || source.includes("'app.string." + key + "'"), key);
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

test('attachment feedback and connection strings include both languages and format host names once', () => {
  const keys = ['attach_target_changed', 'attach_not_available', 'attach_duplicate', 'attach_too_large', 'attach_waiting',
    'conn_reconnecting', 'conn_reconnecting_host', 'conn_connecting', 'conn_connecting_host', 'conn_offline',
    'conn_offline_host', 'conn_no_network', 'conn_manual', 'conn_manual_host', 'conn_pair_required',
    'conn_action_pair', 'conn_unlock_required'];
  for (const locale of ['base', 'en_US']) {
    const map = strings(locale);
    for (const key of keys) {
      const value = map.get(key);
      assert.match(value, locale === 'base' ? /\p{Script=Han}/u : /[a-z]/i, key);
      if (locale === 'en_US') assert.doesNotMatch(value, /\p{Script=Han}/u, key);
      assert.deepEqual(value.match(/%[dsf]/g) ?? [], key.endsWith('_host') ? ['%s'] : [], key);
      assert.doesNotMatch(value, /\{\{host\}\}/, key);
    }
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

test('shared reorder hint, tiered notification label, and retained navigation keys stay bilingual', () => {
  const base = strings('base');
  const english = strings('en_US');
  assert.doesNotMatch(base.get('more_reorder_hint'), /底部/);
  assert.doesNotMatch(english.get('more_reorder_hint'), /\bbottom\b/i);
  assert.match(base.get('settings_system_notifications'), /待决事项优先提醒/);
  assert.match(base.get('settings_system_notifications'), /普通动态低优先级/);
  assert.match(english.get('settings_system_notifications'), /priority for decisions/i);
  assert.match(english.get('settings_system_notifications'), /lower priority for updates/i);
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

test('v0.4.1 D0 five-track bilingual keys match both locales and format arguments', () => {
  const base = strings('base');
  const english = strings('en_US');
  const expected = {
    tasks_filter_for_you: ['为你', 'For you'],
    tasks_filter_issues: ['Issues', 'Issues'],
    tasks_filter_prs: ['Pull requests', 'Pull requests'],
    tasks_filter_all_types: ['全部类型', 'All types'],
    tasks_filter_review_requested: ['等我审查', 'Review requested'],
    tasks_filter_my_prs: ['我的 PR', 'My PRs'],
    tasks_filter_assigned: ['指派给我', 'Assigned to me'],
    tasks_filter_status: ['状态', 'State'],
    tasks_filter_open: ['开放中', 'Open'],
    tasks_filter_closed: ['已关闭', 'Closed'],
    tasks_filter_merged: ['已合并', 'Merged'],
    tasks_filter_sort: ['排序', 'Sort'],
    tasks_filter_newest: ['最新', 'Newest'],
    tasks_filter_by_repo: ['按仓库', 'Repository'],
    tasks_filter_search_placeholder: ['搜索任务、仓库或编号', 'Search tasks, repos or #number'],
    tasks_filter_reset: ['重置', 'Reset'],
    tasks_filter_done: ['完成', 'Done'],
    tasks_filter_loaded_only: ['仅筛选已加载内容', 'Filtering loaded items only'],
    tasks_filter_for_you_unsupported: ['此主机暂不支持「为你」视图', 'This computer doesn’t support For you yet'],
    tasks_filter_selected_count: ['已选 %d 个仓库', '%d repositories selected'],
    tasks_filter_more: ['筛选', 'Filters'],
    tasks_filter_query_too_long: ['搜索条件过长，请缩短后再试', 'Search query is too long. Shorten it and try again.'],
    tasks_filter_no_results: ['没有符合条件的任务', 'No matching tasks'],
    pairing_step_get_code: ['获取配对码', 'Get pairing code'],
    pairing_step_confirm: ['确认电脑', 'Confirm computer'],
    pairing_manual_entry: ['输入配对码或链接', 'Enter pairing code or link'],
    pairing_hint_desktop: ['电脑端 Orca 设置 → 移动端配对', 'Orca on desktop → Settings → Mobile Pairing'],
    pairing_capability_lan: ['局域网直连', 'Local network'],
    pairing_replace_code: ['换新配对码', 'Use a new code'],
    pairing_connected_toast: ['已连接到 %s', 'Connected to %s'],
    pairing_back_hosts: ['返回电脑列表', 'Back to computers'],
    chat_working_remaining_unread: ['还有 %d 条未读', '%d more unread'],
    chat_working_verified_done: ['已完成', 'Done'],
    chat_compact_worked_seconds: ['工作了 %s', 'Worked for %s'],
    chat_compact_interrupted: ['已中断', 'Interrupted'],
    chat_compact_scheduled_short: ['定时', 'Scheduled'],
    chat_compact_tool_result: ['工具结果', 'Tool result'],
    chat_compact_item_completed: ['已完成', 'Completed'],
    chat_compact_item_added: ['已添加', 'Added'],
    chat_compact_item_commented: ['Bot 评论了', 'Bot commented'],
    chat_compact_started: ['已启动协作', 'Started'],
    chat_compact_handoff: ['已交接', 'Handoff'],
    chat_compact_done: ['已完成', 'Done'],
    chat_compact_blocked: ['阻塞', 'Blocked'],
    chat_compact_question: ['待回复', 'Needs reply'],
    about_upstream_repo: ['上游 Orca 仓库', 'Upstream Orca repository'],
    about_qingqi_store: ['轻启商店', 'Qingqi Store'],
    about_qingqi_fallback_hint: ['未安装时打开网页版', 'Opens web page if not installed'],
    about_store_web: ['HAP Store（网页版）', 'HAP Store (Web)'],
    about_store_web_hint: ['直接打开网页', 'Opens in browser'],
    about_author_github_hint: ['打开 GitHub 主页', 'Open GitHub profile']
  };
  for (const [key, [zh, en]] of Object.entries(expected)) {
    assert.equal(base.get(key), zh, `base:${key}`);
    assert.equal(english.get(key), en, `en_US:${key}`);
    assert.match(english.get(key), /[A-Za-z]/, key);
    assert.doesNotMatch(english.get(key), /\p{Script=Han}/u, key);
    assert.deepEqual(english.get(key).match(/%(?:\d+\$)?[dsf]/g) ?? [], zh.match(/%(?:\d+\$)?[dsf]/g) ?? [], key);
  }
  for (const prefix of ['tasks_filter_', 'chat_compact_']) {
    for (const [, map] of [['base', base], ['en_US', english]]) {
      assert.deepEqual([...map.keys()].filter(key => key.startsWith(prefix)).sort(),
        Object.keys(expected).filter(key => key.startsWith(prefix)).sort(), prefix);
    }
  }
  for (const prefix of ['pairing_', 'chat_working_', 'about_']) {
    for (const key of [...base.keys()].filter(k => k.startsWith(prefix))) {
      assert.ok(english.has(key), key);
      assert.deepEqual(english.get(key).match(/%(?:\d+\$)?[dsf]/g) ?? [],
        base.get(key).match(/%(?:\d+\$)?[dsf]/g) ?? [], key);
      assert.doesNotMatch(english.get(key), /\p{Script=Han}/u, key);
    }
  }
  for (const reused of ['pairing_scan_cancelled', 'pairing_relay_supported', 'chat_working_elapsed']) {
    assert.ok(base.has(reused) && english.has(reused), reused);
  }
  assert.deepEqual([...base.keys()].filter(key => key.startsWith('chat_working_')).sort(),
    ['chat_working_elapsed', 'chat_working_remaining_unread', 'chat_working_verified_done']);
});

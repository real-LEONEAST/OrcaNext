import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  SETTINGS_ICON_MAP,
  USAGE_DANGER_THRESHOLD,
  USAGE_WARNING_THRESHOLD,
  agentSemanticStatus,
  automationRunSemanticStatus,
  clampUsagePercent,
  detailSubtitleText,
  filterAgentSessions,
  homeCompactBottomPadding,
  hostSemanticStatus,
  hostSummarySubtitle,
  sessionFilterActiveCount,
  settingsIconName,
  usageMeterColorName,
  usageMeterTone
} from '../entry/src/main/ets/ui/models/Batch1Polish.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('usage progress thresholds map <65% ok, 65-84% warning, >=85% danger and clamp percent', () => {
  assert.equal(USAGE_WARNING_THRESHOLD, 65);
  assert.equal(USAGE_DANGER_THRESHOLD, 85);

  assert.equal(clampUsagePercent(-10), 0);
  assert.equal(clampUsagePercent(Number.NaN), 0);
  assert.equal(clampUsagePercent(65.6), 66);
  assert.equal(clampUsagePercent(140), 100);

  assert.equal(usageMeterTone(0), 'ok');
  assert.equal(usageMeterTone(64), 'ok');
  assert.equal(usageMeterTone(64.9), 'ok');
  assert.equal(usageMeterTone(65), 'warning');
  assert.equal(usageMeterTone(66), 'warning');
  assert.equal(usageMeterTone(84.9), 'warning');
  assert.equal(usageMeterTone(85), 'danger');
  assert.equal(usageMeterTone(100), 'danger');

  assert.equal(usageMeterColorName(44), 'orca_status_done');
  assert.equal(usageMeterColorName(66), 'orca_status_working');
  assert.equal(usageMeterColorName(90), 'orca_status_failed');
});

test('settings icon map assigns a distinct Lucide icon to every Settings row without repetition', () => {
  const entries = Object.entries(SETTINGS_ICON_MAP);
  assert.ok(entries.length >= 10);
  const icons = entries.map(([, icon]) => icon);
  assert.equal(new Set(icons).size, icons.length, 'settings rows must not duplicate icons');
  assert.equal(settingsIconName('computers'), 'ui_monitor');
  assert.equal(settingsIconName('appearance'), 'ui_sun_moon');
  assert.equal(settingsIconName('surfaceEffects'), 'ui_sparkles');
  assert.equal(settingsIconName('language'), 'ui_globe');
  assert.equal(settingsIconName('notifications'), 'ui_bell');
  assert.equal(settingsIconName('appLock'), 'ui_shield');
  assert.equal(settingsIconName('diagnosticsLog'), 'ui_wrench');
  assert.equal(settingsIconName('privacy'), 'ui_shield_alert');
  assert.equal(settingsIconName('connectionDiagnostics'), 'ui_terminal');
  assert.equal(settingsIconName('about'), 'ui_info');
});

test('session filtering, semantic statuses, host summaries and detail subtitles behave cleanly', () => {
  const rows = [
    { hostId: 'h1', hostName: 'Mac', title: 'Build app', status: 'working', time: 100, agentType: 'codex', tree: { displayName: 'main', branch: 'refs/heads/main' } },
    { hostId: 'h2', hostName: 'MateBook', title: 'Audit UI', status: 'done', time: 300, agentType: 'antigravity', tree: { displayName: 'batch1', branch: 'feat/batch1' } },
    { hostId: 'h1', hostName: 'Mac', title: 'Ask approval', status: 'blocked', time: 200, agentType: 'claude', tree: { displayName: 'fix', branch: '' } }
  ];

  assert.deepEqual(filterAgentSessions(rows, '', '', 'recent').map(r => r.title), ['Audit UI', 'Ask approval', 'Build app']);
  assert.deepEqual(filterAgentSessions(rows, '', '', 'name').map(r => r.title), ['Ask approval', 'Audit UI', 'Build app']);
  assert.deepEqual(filterAgentSessions(rows, 'h1', '', 'recent').map(r => r.title), ['Ask approval', 'Build app']);
  assert.deepEqual(filterAgentSessions(rows, '', 'antigravity', 'recent').map(r => r.title), ['Audit UI']);
  assert.deepEqual(filterAgentSessions(rows, '', 'batch1', 'recent').map(r => r.title), ['Audit UI']);

  assert.equal(sessionFilterActiveCount('', 'recent'), 0);
  assert.equal(sessionFilterActiveCount('h1', 'recent'), 1);
  assert.equal(sessionFilterActiveCount('h1', 'name'), 2);

  assert.equal(agentSemanticStatus('working'), 'working');
  assert.equal(agentSemanticStatus('monitoring'), 'working');
  assert.equal(agentSemanticStatus('blocked'), 'question');
  assert.equal(agentSemanticStatus('waiting'), 'question');
  assert.equal(agentSemanticStatus('permission'), 'question');
  assert.equal(agentSemanticStatus('done'), 'done');
  assert.equal(agentSemanticStatus('failed'), 'failed');
  assert.equal(agentSemanticStatus('idle'), 'idle');

  assert.equal(automationRunSemanticStatus('running'), 'working');
  assert.equal(automationRunSemanticStatus('queued'), 'working');
  assert.equal(automationRunSemanticStatus('completed'), 'done');
  assert.equal(automationRunSemanticStatus('succeeded'), 'done');
  assert.equal(automationRunSemanticStatus('failed'), 'failed');
  assert.equal(automationRunSemanticStatus('skipped'), 'idle');

  assert.equal(hostSemanticStatus(ConnectionState.Connected), 'done');
  assert.equal(hostSemanticStatus(ConnectionState.Reconnecting), 'working');
  assert.equal(hostSemanticStatus(ConnectionState.Failed), 'failed');
  assert.equal(hostSemanticStatus(ConnectionState.Idle), 'idle');

  assert.equal(hostSummarySubtitle(ConnectionState.Connected, 2, '已连接'), '2 个活跃 · 已连接');
  assert.equal(hostSummarySubtitle(ConnectionState.Connected, 0, '已连接'), '已连接');
  assert.equal(detailSubtitleText('MateBook', '工作中', '已连接'), 'MateBook · 工作中');
  assert.equal(detailSubtitleText('', 'OrcaNext开发总监', '已连接'), 'OrcaNext开发总监');
  assert.equal(detailSubtitleText('', '', '已连接'), '已连接');

  assert.equal(homeCompactBottomPadding(57, false), 131);
  assert.equal(homeCompactBottomPadding(57, true), 16);
});

test('FloatingSearchBar replaces hamburger icon with Lucide ui_list_filter, uses 46vp height and light border', () => {
  const bar = read('entry/src/main/ets/ui/FloatingSearchBar.ets');
  assert.doesNotMatch(bar, /line_3_horizontal/);
  assert.match(bar, /app\.media\.ui_list_filter/);
  assert.match(bar, /const BAR_HEIGHT = 46;/);
  assert.match(bar, /resolveSurfaceMaterialForPreference\('capsule'/);
  assert.match(bar, /surfaceBorder\('capsule'/);
});

test('Index.ets removes native Select from agentsSection, migrates segments to SegmentedControl, and flattens drawer', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  const agentsStart = index.indexOf('agentsSection(');
  const botsStart = index.indexOf('  bots() {');
  assert.ok(agentsStart > 0 && botsStart > agentsStart);
  const agentsCode = index.slice(agentsStart, botsStart);
  assert.doesNotMatch(agentsCode, /\bSelect\(/, 'agentsSection must not contain native Select dropdowns');
  assert.doesNotMatch(index, /\bSelect\(/, 'Index.ets must not contain native Select dropdowns');
  assert.match(agentsCode, /FloatingSearchBar\(/);
  assert.match(agentsCode, /sessionFilterSheet\(/);

  assert.match(index, /botSegmentBar\(\)[\s\S]{0,300}SegmentedControl\(/);
  assert.match(index, /sessionSegmentBar\(\)[\s\S]{0,300}SegmentedControl\(/);

  const rowItemStart = index.indexOf('struct SessionActivityRowItem');
  const rowItemEnd = index.indexOf('@Entry({ useSharedStorage: true })');
  const rowItemCode = index.slice(rowItemStart, rowItemEnd);
  const rowStart = index.indexOf('sessionActivityRow(');
  const rowEnd = index.indexOf('sessionFilterOptionRow(');
  const rowCode = index.slice(rowStart, rowEnd);
  assert.match(rowItemCode, /WorkingSpinnerRing\(/);
  assert.match(rowItemCode, /SemanticStatusDot\(/);
  assert.equal(rowItemCode.match(/HarnessIcon\(/g)?.length, 1);
  const rows = rowItemCode.split(/Row\(\{ space: \d+ \}\) \{/);
  const title = rows.find(r => r.includes('Text(this.row.title)'));
  const footer = rows.find(r => r.includes('worktreeTitle(this.row.tree)'));
  assert.match(title, /Text\(this\.row\.title\)[^]*?HarnessIcon\(\{[^}]*iconSize: 1[456] \}\)[^]*?this\.previewText/);
  assert.doesNotMatch(title, /formatRelativeTime/);
  assert.match(footer, /worktreeTitle\(this\.row\.tree\)[^]*?Text\(formatRelativeTime\(this\.row\.time\)\)/);
  assert.match(rowCode, /this\.openAgent\(target, target\.tree, target\.time \|\| undefined\)/);
  assert.equal(index.match(/\(row: AgentActivityRow\) => this\.sessionRowKey\(row\)/g)?.length, 2);
  assert.match(rowItemCode, /BotAvatar\(\{[^}]*hostId: this\.row\.hostId[^}]*service: this\.service/);
  assert.doesNotMatch(index, /TODO\(MB-B\)/);
  assert.match(rowItemCode, /TABULAR_NUMS_FEATURE/);

  const drawerStart = index.indexOf('private switcherChatRow(');
  const drawerEnd = index.indexOf('private readOnly()');
  const drawerCode = index.slice(drawerStart, drawerEnd);
  assert.match(drawerCode, /chatSwitcherDrawer\(\)[^]*?chatContent: this\.switcherChatRow/);
  assert.doesNotMatch(drawerCode, /sys\.symbol\.house/, 'drawer main chat should use BotAvatar instead of house glyph');
  assert.match(drawerCode, /BotAvatar\(/);
  assert.match(drawerCode, /formatRelativeTime\(/);
});

test('HomePage, BotConversationsPage, DetailHeader, AutomationsPage, SettingsPage and AccountUsageSheet apply Batch 1 polish', () => {
  const chrome = read('entry/src/main/ets/ui/Chrome.ets');
  assert.match(chrome, /export struct SectionHeader/);
  assert.match(chrome, /PAGE_TITLE/);
  assert.match(chrome, /HOME_TITLE/);
  assert.match(chrome, /SECTION_HEADER/);

  const home = read('entry/src/main/ets/ui/HomePage.ets');
  assert.match(home, /HOME_TITLE/);
  assert.match(home, /GroupedCard\(/);
  assert.match(home, /Scroll\(\)[\s\S]*?HomeBotStrip\(\{[\s\S]*?if \(this\.onOpenTasks\)/);
  const strip = read('entry/src/main/ets/ui/HomeBotStrip.ets');
  assert.match(strip, /List\(\{ scroller: this\.scroller \}\)[\s\S]*?\.listDirection\(Axis\.Horizontal\)\.scrollBar\(BarState\.Off\)/);
  assert.match(strip, /WorkingSpinnerRing\(\{ ringSize: 64, strokeWidth: 2\.5, paused: !this\.visible \|\| this\.paused \}\)/);
  assert.match(home, /FloatingSearchBar\(/);
  assert.doesNotMatch(home, /sys\.symbol\.folder/);
  assert.doesNotMatch(home, /sys\.symbol\.ellipsis_circle/);
  assert.doesNotMatch(home, /IconButton\(\{ glyph: \$r\('app\.media\.ui_plus'\)/, 'HomePage top bar must not keep redundant + icon button');

  const bots = read('entry/src/main/ets/ui/BotConversationsPage.ets');
  assert.match(bots, /PAGE_TITLE/);
  assert.match(bots, /GroupedCard\(/);
  assert.match(bots, /GroupedDivider\(\{ insetStart: DIVIDER_INSET_AVATAR \}\)/);
  assert.match(bots, /avatarSize: 40/);
  assert.match(bots, /minHeight: 64/);
  assert.match(bots, /this\.openChat\(bot, undefined, true\)/);
  const header = bots.slice(bots.indexOf('  private createAction()'), bots.indexOf('  private emptyMessage()'));
  assert.match(header, /ui_plus[^]*?\.width\(44\)\.height\(44\)[^]*?\.borderRadius\(RADIUS.control\)[^]*?\.bindMenu\(this\.creationMenu\(\),\s*\{[^}]*onDisappear: \(\) => this\.menuClosed\(\)/);
  assert.doesNotMatch(bots, /ui_ellipsis|quickStartChat|startBotConversation/);
  assert.match(bots, /Refresh\(\{ refreshing:[^]*?\.onRefreshing\([^]*?this\.refresh\(\)/);

  const detail = read('entry/src/main/ets/ui/DetailHeader.ets');
  assert.match(detail, /@Prop showBottomBorder: boolean = false;/);
  assert.match(detail, /NAV_TITLE/);
  assert.match(detail, /NAV_SUBTITLE/);
  assert.match(detail, /border\(\{ width: 2, color: \$r\('app\.color\.orca_ink'\) \}\)/);
  assert.match(detail, /TABULAR_NUMS_FEATURE/);
  assert.doesNotMatch(detail, /'\· ' \+ connectionLabel\(this\.state, this\.transport\)/);

  const auto = read('entry/src/main/ets/ui/AutomationsPage.ets');
  assert.match(auto, /GroupedCard\(/);
  assert.match(auto, /GroupedDivider\(/);
  assert.match(auto, /WorkingSpinnerRing\(/);
  assert.match(auto, /SemanticStatusDot\(/);
  assert.match(auto, /HarnessIcon\(/);
  assert.match(auto, /compact: true/);

  const settings = read('entry/src/main/ets/ui/SettingsPage.ets');
  assert.match(settings, /setReducedEffects\(/);
  assert.match(settings, /REDUCED_EFFECTS_STORAGE_KEY/);
  assert.match(settings, /app\.media\.ui_sun_moon/);
  assert.match(settings, /app\.media\.ui_bell/);
  assert.match(settings, /app\.media\.ui_shield/);
  assert.match(settings, /app\.media\.ui_wrench/);
  assert.match(settings, /app\.media\.ui_globe/);
  assert.match(settings, /app\.media\.ui_terminal/);
  assert.match(settings, /app\.media\.ui_external_link/);
  assert.doesNotMatch(settings, /app\.media\.ui_activity/, 'SettingsPage must not reuse ui_activity');

  const usage = read('entry/src/main/ets/ui/AccountUsageSheet.ets');
  assert.match(usage, /HarnessIcon\(/);
  assert.match(usage, /GroupedCard\(/);
  assert.match(usage, /usageMeterTone\(/);
  assert.match(usage, /height\(6\)/);
  assert.match(usage, /showHeader: false/);
  assert.doesNotMatch(usage, /Progress\(\{/, 'AccountUsageSheet must replace raw system Progress with custom 6vp rounded bar');
});

test('all Batch 1 modified UI files remain strictly API 13 compatible', () => {
  const files = [
    'entry/src/main/ets/ui/models/Batch1Polish.ets',
    'entry/src/main/ets/ui/Chrome.ets',
    'entry/src/main/ets/ui/FloatingSearchBar.ets',
    'entry/src/main/ets/ui/DetailHeader.ets',
    'entry/src/main/ets/ui/AgentFeedSection.ets',
    'entry/src/main/ets/ui/HomePage.ets',
    'entry/src/main/ets/ui/BotConversationsPage.ets',
    'entry/src/main/ets/ui/AutomationsPage.ets',
    'entry/src/main/ets/ui/SettingsPage.ets',
    'entry/src/main/ets/ui/AccountUsageSheet.ets',
    'entry/src/main/ets/pages/Index.ets'
  ];
  for (const file of files) {
    const code = read(file);
    assert.doesNotMatch(code, /systemMaterial/, file);
    assert.doesNotMatch(code, /BlurStyleActivePolicy/, file);
    assert.doesNotMatch(code, /inactiveColor\s*:/, file);
    assert.doesNotMatch(code, /backgroundBlurStyle\s*\([^)]*,[^)]*,/, file);
    assert.doesNotMatch(code, /outlineColor\s*:/, file);
  }
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = name => readFileSync(new URL(`../entry/src/main/ets/${name}.ets`, import.meta.url), 'utf8')
  .replaceAll('\r\n', '\n');
const index = read('pages/Index');

// Start at the button's own modifiers, skipping any rounded badges or icons in its content.
function checkButton(source, marker, radius = 'RADIUS.control') {
  const blocks = source.split(/(?=^[ \t]*Button\()/m).filter(block => block.includes(marker));
  assert.equal(blocks.length, 1, marker);
  const head = blocks[0].match(/^([ \t]*)Button\([\s\S]*?\{ type: ButtonType\.Normal \}\)(?: \{[\s\S]*?^\1\})?/m);
  assert.ok(head, marker);
  const style = blocks[0].slice(head[0].length).replace(/\?\s*\n\s*/g, '? ').match(/^(?:\s*\..*)*/)[0];
  assert.ok(style.includes(`.borderRadius(${radius})`), `${marker} needs ${radius} on the button`);
  return style;
}

test('chat, session, filter and More rows round the interactive surface', () => {
  checkButton(index, 'this.onChat(item)');
  checkButton(index, 'this.sessionPreviewText(row)');
  checkButton(index, 'if (selected) {');
  checkButton(index, 'this.clearDoneSessions()', 'RADIUS.tile');
  checkButton(read('ui/MoreTabReorderView'), 'this.onOpen(id)');
  checkButton(index, 'app.string.more_done', 'RADIUS.tile');
  checkButton(index.slice(index.indexOf('  moreSheet() {')), "this.openDetail('settings')");
  assert.equal(index.match(/this\.sessionActivityRow\(row\)/g).length, 2);
});

test('drawer and rail keep selection and highlight on the same rounded button', () => {
  const chat = checkButton(index, 'this.onSwitchChat(item)');
  assert.match(chat, /\.backgroundColor\(this\.isCurrentChat\(item\) \?.*orca_raised.*: Color\.Transparent/);
  const rail = checkButton(index, 'this.handleBottomTabTap(tabKey)');
  assert.match(rail, /\.backgroundColor\(this\.isBottomTabActive\(tabKey\) \?.*orca_rail_selection.*: Color\.Transparent/);
  assert.doesNotMatch(rail, /\.layoutWeight\(/);
  const bottom = index.slice(index.indexOf('  bottomNavButton('), index.indexOf('  moreSheet('));
  assert.doesNotMatch(checkButton(bottom, 'this.navIcon(tabKey', 'RADIUS.floating'), /\.clip\(true\)/);
});

test('session tabs and terminal layout options round their conditional backgrounds', () => {
  const detail = read('ui/SessionDetailPage');
  const tab = checkButton(detail, 'this.chooseTab(tab, mode)');
  const tabRowSection = detail.slice(detail.indexOf('  tabRow('), detail.indexOf('  newTabSheet('));
  const single = checkButton(detail, 'app.string.session_single_terminal');
  const split = checkButton(detail, 'app.string.session_show_tab');
  assert.match(tab, /\.backgroundColor\(Color\.Transparent\)/);
  assert.match(tabRowSection, /\.borderRadius\(RADIUS\.control\)\.clip\(true\)\s+\.backgroundColor\(tab\.id === this\.selectedId && mode === this\.mode \?[\s\S]*?: Color\.Transparent\)/);
  assert.match(single, /\.backgroundColor\(this\.secondaryTerminal \?.*orca_raised.*: .*orca_list_selected/);
  assert.match(split, /\.backgroundColor\(tab\.terminal === this\.secondaryTerminal \?.*orca_list_selected.*: .*orca_raised/);
  const header = read('ui/DetailHeader');
  assert.match(checkButton(header, '.accessibilityText(item.label)', '10'), /\.width\(44\)\.height\(44\)/);
  assert.match(detail, /tabAction: this\.tabsAction\(\), showBottomBorder: true/);
  assert.match(header, /this\.showBottomBorder \? \{ width: \{ bottom: 0\.5 \}/);
  assert.match(detail, /List\(\)[\s\S]+\.scrollBar\(BarState\.Off\)\s+BotDrawerTabsFab\(/);
  assert.match(checkButton(read('ui/BotDrawerTabsSection'), 'sys.symbol.plus', '23'), /minHeight: 46/);
  assert.doesNotMatch(detail, /sys\.symbol\.plus/);
});

test('history and restart panels round both the row and its independent actions', () => {
  const history = read('ui/AgentHistorySheet');
  checkButton(history, 'this.open(row)');
  checkButton(history, 'app.string.action_refresh', 'RADIUS.tile');
  checkButton(history, 'app.string.agent22_restart_one', 'RADIUS.tile');
  checkButton(history, 'this.restartShown += HISTORY_PAGE_SIZE');
  checkButton(history, 'this.shown += HISTORY_PAGE_SIZE');
  checkButton(history, 'this.confirmDelete(row)', 'RADIUS.tile');
  assert.match(history, /\.padding\(8\)\.backgroundColor\(\$r\('app\.color\.orca_panel'\)\)\.borderRadius\(RADIUS\.control\)/);
});

test('workspace subrows and disclosure controls keep the worktree and swipe actions separate', () => {
  const workspace = read('ui/WorkspaceListPage');
  checkButton(workspace, 'this.onAgentOpen(this.row.value.agent!)');
  checkButton(workspace, 'this.onToggleWorktree(this.row.value.worktree!)');
  checkButton(workspace, 'this.onToggle(this.row.value.group');
  checkButton(workspace, 'this.onOpen(this.row.value.worktree!)', '8');
  checkButton(workspace, 'this.organize(tree, action)');
  checkButton(workspace, 'this.onNewTab(tree)');
  checkButton(workspace, 'this.openCreate();');
  checkButton(workspace, 'this.openCreate())');
  assert.equal(workspace.match(/\.swipeAction\(/g).length, 2);
});

test('feed rows and a 16 vp floating notice keep a round close target and unclipped shadow', () => {
  const feed = read('ui/AgentFeedSection');
  checkButton(feed, 'this.onOpen(this.row)');
  assert.match(checkButton(feed, 'this.onOpen(this.notice!)'), /\.opacity\(PRESS_OPACITY\)/);
  const banner = feed.slice(feed.indexOf('export struct AgentNoticeBanner'));
  assert.match(banner, /agent_dismiss[\s\S]*?\.borderRadius\(RADIUS\.floating\)\.clip\(true\)/);
  assert.match(banner, /maxWidth: 460 \}\)\.padding\(4\)\s+\.backgroundColor\(.*\s+\.borderRadius\(RADIUS\.surface\)\s+\.shadow\(ShadowStyle\.OUTER_DEFAULT_SM\)/);
  assert.match(index, /maxWidth: 460 \}\)\.backgroundColor\(.*\.borderRadius\(RADIUS\.surface\)/);
});

test('web tab actions and the drag highlight share the standard radius in either motion mode', () => {
  const tabs = read('ui/BotDrawerTabsSection');
  const sheet = read('ui/NewTabSheet');
  assert.match(checkButton(sheet, 'app.string.action_back'), /\.height\(44\)/);
  assert.match(checkButton(sheet, '!!this.input.trim()'), /\.height\(44\)/);
  assert.match(checkButton(sheet, 'HarnessIcon('), /minHeight: 50/);
  assert.match(tabs, /\.borderRadius\(RADIUS\.control\)\.clip\(true\)\s+\.backgroundColor\(this\.isActive\(tab\) \?/);
  const reorder = read('ui/MoreTabReorderView');
  assert.match(reorder, /\.borderRadius\(RADIUS\.control\)\s+\.backgroundColor\(\(this\.reducedEffects \? this\.dragTo : this\.dragFrom\) === index \?/);
});

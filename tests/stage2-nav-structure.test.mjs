import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  agentClearedKey, drawerWorkspaceRows, partitionAgentSessions
} from '../entry/src/main/ets/ui/models/AgentSessionFilter.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('partitionAgentSessions splits working and done rows and hides only cleared timestamps', () => {
  const rows = [
    { hostId: 'h1', key: 'k1', status: 'working', time: 100 },
    { hostId: 'h1', key: 'k2', status: 'blocked', time: 200 },
    { hostId: 'h1', key: 'k3', status: 'done', time: 300 },
    { hostId: 'h1', key: 'k4', status: 'done', time: 400 }
  ];
  const cleared = [agentClearedKey(rows[2])];
  const grouped = partitionAgentSessions(rows, cleared);
  assert.deepEqual(grouped.working.map(r => r.key), ['k1', 'k2']);
  assert.deepEqual(grouped.done.map(r => r.key), ['k4']);

  // A newer completion on the same key must reappear automatically.
  const newer = [{ hostId: 'h1', key: 'k3', status: 'done', time: 500 }];
  assert.deepEqual(partitionAgentSessions(newer, cleared).done.map(r => r.time), [500]);
});

test('drawerWorkspaceRows excludes current workspace, deduplicates, and enforces limit', () => {
  const rows = [
    { hostId: 'h1', worktreeId: 'wt-current', key: '1' },
    { hostId: 'h1', worktreeId: 'wt-a', key: '2' },
    { hostId: 'h1', worktreeId: 'wt-a', key: '3' },
    { hostId: 'h2', worktreeId: 'wt-a', key: '4' },
    { hostId: 'h1', worktreeId: '', key: '5' },
    { hostId: 'h1', worktreeId: 'wt-b', key: '6' }
  ];
  const out = drawerWorkspaceRows(rows, 'h1', 'wt-current', 2);
  assert.deepEqual(out.map(r => r.hostId + ':' + r.worktreeId), ['h1:wt-a', 'h2:wt-a']);
});

test('Stage 2 separates lightweight Bot chat from 3-segment detail page and right drawer', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /struct BotDetailPage/);
  assert.match(index, /botSegmentBar\(/);
  assert.match(index, /chatSwitcherDrawer\(/);
  assert.match(index, /Stack\(\{ alignContent: Alignment\.End \}\)/);
  assert.doesNotMatch(index, /chatSwitcherSheet\(/);

  // BotDetail build() must not mount botSegmentBar inline.
  const botDetailStart = index.indexOf('struct BotDetail {');
  const indexStart = index.indexOf('struct Index {');
  const botDetailCode = index.slice(botDetailStart, indexStart);
  assert.doesNotMatch(botDetailCode, /botSegmentBar\(/);
});

test('Sessions and Workspaces have distinct destinations and real setRead-backed done clear', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.doesNotMatch(index, /sessionSegmentBar\(/);
  assert.match(index, /sessions_tab_sessions/);
  assert.match(index, /case 'workspace': return .*nav_workspace/);
  assert.match(index, /sessions_clear_done/);
  assert.match(index, /clearDoneSessions\(/);
  assert.match(index, /this\.agentFeed\?\.markRead\(row, row\.time\)/);
  assert.match(index, /agentsSection\([^]*?\.bindMenu\(this.sessionMenu\(\)\)/);
  assert.match(index, /sessionBatchRows\(\)[^]*?partitionAgentSessions\(this.agentsListed\(\), this.clearedDoneKeys\)/);
  assert.equal(index.match(/(?:onAdd|action): \(\) => this.startWorkspace\(this.agentFilterHost\)/g).length, 2);
  assert.doesNotMatch(index, /onAdd:[^\n]+this\.sessionSubTab = 'workspaces'/);
});

test('expanded rail scrolls all ordered destinations and keeps Settings outside the scroller', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.doesNotMatch(index, /railExpanded|line_3_horizontal|nav_expand|nav_collapse|\bActionIcon\b/);
  assert.match(index, /this\.expanded\(\) \? RAIL_WIDTH : 0/);
  assert.match(index, /desktopTitle\?\.rightInset \?\? DESKTOP_TITLE_FALLBACK_RIGHT_INSET/);
  assert.match(index, /return resolveCompactBottomTabs\(this\.tabOrder\(\), parseHiddenTabs\(this\.tabOrderRaw\)\)/);
  assert.match(index, /return resolveMoreSheetTabs\(this\.tabOrder\(\), parseHiddenTabs\(this\.tabOrderRaw\), this\.expanded\(\)\)/);
  const body = index.slice(index.indexOf('  navigationRail() {'), index.indexOf('  contentPanes() {'));
  assert.match(body, /Scroll\(\)[^]*?ForEach\(resolveRailTabs\(this\.tabOrder\(\), parseHiddenTabs\(this\.tabOrderRaw\)\)[^]*?this\.sideNavButton\(this\.tabTitle\(tabId\), tabId, this\.tabGlyph\(tabId\), this\.tabSelectedGlyph\(tabId\)\)/);
  assert.match(body, /scrollBar\(BarState\.Off\)\s+this\.sideNavButton\(.*'settings'.*\)\s+}\.width\('100%'\)[^]*?}\.width\(RAIL_WIDTH\)/);
  assert.equal(index.match(/this\.navIcon\(tabKey, glyph, selectedGlyph\)/g)?.length, 2);
  const more = index.slice(index.indexOf('  moreSheet() {'), index.indexOf('  sideNavButton('));
  assert.match(more, /MoreTabReorderView\([^]*?rail: this\.expanded\(\)[^]*?if \(!this\.expanded\(\)\)[^]*?nav_settings/);
});

test('one stable navigation stack sits below the strip, with a full-height rail and separate sheet hosts', () => {
  const index = read('entry/src/main/ets/pages/Index.ets').split('struct Index {')[1];
  const shell = index.slice(index.indexOf('  pageBody() {'), index.indexOf('  agentFeedback() {'));
  assert.match(shell, /Row\(\) \{\s+if \(this\.showRail\(\)\) \{\s+this\.navigationRail\(\)\s+}\s+Column\(\) \{\s+if \(this\.metrics\.desktopTitle\)/);
  assert.match(shell, /this\.desktopTitle\(\)\s+}\s+}\s+this\.contentPanes\(\)/);
  assert.equal(index.match(/Navigation\(this\.paths\)/g).length, 1);
  assert.equal(index.match(/this\.contentPanes\(\)/g).length, 1);
  assert.match(shell, /\.bindSheet\(\$\$this\.diagnosticsOpen/);
  assert.match(index, /this\.pageBody\(\)[^]*?\.bindSheet\(\$\$this\.moreOpen[^]*?\.bindSheet\(\$\$this\.sheetOpen/);
  const content = index.slice(index.indexOf('  contentPanes() {'), index.indexOf('  pageBody() {'));
  assert.match(content, /if \(this\.clientReady && this\.client\)[^]*?Navigation\(this\.paths\)[^]*?home_hosts_loading/);
  assert.doesNotMatch(content, /desktopTitle/);
});

test('Stage 2 uses FloatingSearchBar in compact mode and keeps wide mode docked', () => {
  const floating = read('entry/src/main/ets/ui/FloatingSearchBar.ets');
  assert.match(floating, /surfaceBlurStyle\('capsule'\)/);
  assert.doesNotMatch(floating, /systemMaterial/);
  assert.doesNotMatch(floating, /inactiveColor\s*:/);

  const bots = read('entry/src/main/ets/ui/BotConversationsPage.ets');
  assert.match(bots, /FloatingSearchBar\(/);
  assert.match(bots, /if \(this\.wide\)[\s\S]*?this\.searchBar\(\)/);

  const ws = read('entry/src/main/ets/ui/WorkspaceListPage.ets');
  assert.match(ws, /FloatingSearchBar\(/);
  assert.match(ws, /@Prop embedded: boolean = false;/);

  const composer = read('entry/src/main/ets/ui/ChatComposer.ets');
  assert.match(composer, /this\.permissionLabel/);
  assert.match(composer, /borderRadius\(this\.expanded\(\) \? RADIUS\.bubble : RADIUS\.floating\)/);
});

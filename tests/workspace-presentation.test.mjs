import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { distinctWorktreeBranch, worktreeTitle } from '../entry/src/main/ets/ui/models/RecentWorktrees.ets';
import {
  WorkspaceExpansion, projectGlyphColor, sameWorkspaceActivity, workspaceActivity, workspaceAgentsByTree
} from '../entry/src/main/ets/ui/models/WorkspacePresentation.ets';

const page = readFileSync(new URL('../entry/src/main/ets/ui/WorkspaceListPage.ets', import.meta.url), 'utf8');
const rowView = page.slice(page.indexOf('struct WorkspaceRowView'), page.indexOf('export struct WorkspaceListPage'));
const now = 1800000000000;
const tree = { id: 'main', displayName: 'main', branch: 'refs/heads/main', isMainWorktree: true,
  lastActivityAt: now - 3 * 3600000 };
const agent = (status, fields = {}) => ({ hostId: 'a', worktreeId: tree.id, status, unread: false,
  agentType: 'codex', time: now - 120000, ...fields });

test('main and refs/heads aliases never create duplicate branch or main-workspace subtitles', () => {
  assert.equal(worktreeTitle(tree), 'main');
  assert.equal(distinctWorktreeBranch(tree), '');
  assert.equal(distinctWorktreeBranch({ ...tree, displayName: ' refs/heads/main ' }), '');
  assert.equal(distinctWorktreeBranch({ ...tree, displayName: '', name: 'main' }), '');
  assert.equal(distinctWorktreeBranch({ ...tree, displayName: 'Preview' }), 'main');
  assert.match(page, /branch: this\.filters\.showBranch \? distinctWorktreeBranch\(tree\)/);
  assert.doesNotMatch(rowView.slice(0, rowView.indexOf('private rowLabel')), /ws_main/);
  assert.match(rowView, /row\.showBadges && row\.worktree\?\.isMainWorktree/);
});

test('workspace summaries isolate hosts and siblings and use only valid activity timestamps', () => {
  const rows = [agent('working', { hostId: 'b', time: now }), agent('waiting', { worktreeId: 'other' }),
    agent('idle', { time: NaN }), agent('done', { time: now - 4 * 3600000 })];
  const agents = workspaceAgentsByTree('a', rows).get(tree.id);
  assert.deepEqual(agents, rows.slice(2));
  assert.deepEqual(workspaceActivity(agents, now, tree), {
    status: 'idle', sleeping: false, unread: false, time: '3 小时', harnesses: ['codex']
  });
  assert.equal(workspaceActivity([agent('working')], now, tree).time, '2 分钟');
  assert.equal(workspaceActivity([agent('idle', { time: Infinity })], now, { createdAt: now }).time, '');
  assert.equal(workspaceActivity([], now, { lastActivityAt: NaN }).time, '');
});

test('a stale workspace flag cannot relight five read conversations', () => {
  const stale = { ...tree, isUnread: true };
  const rows = Array.from({ length: 5 }, () => agent('done'));
  const summary = workspaceActivity(rows, now, stale);
  assert.equal(summary.status, 'idle');
  assert.equal(summary.unread, false);
  assert.equal(workspaceActivity(rows, now, stale, true).unread, true);
  assert.equal(workspaceActivity([], now, stale).unread, true);
  assert.equal(workspaceActivity([agent('unverifiable', { previewPairing: 'cached' })], now, stale).unread, true);
  rows[4].unread = true;
  assert.equal(workspaceActivity(rows, now, tree).status, 'done');
  assert.equal(workspaceActivity(rows, now, tree).unread, true);
});

test('attention takes priority over running and unread while unknown rows stay neutral', () => {
  for (const state of ['working', 'monitoring']) {
    assert.equal(workspaceActivity([agent(state, { unread: true })], now).status, 'working');
  }
  for (const state of ['permission', 'blocked', 'waiting']) {
    assert.equal(workspaceActivity([agent('working'), agent(state)], now).status, 'question');
  }
  assert.equal(workspaceActivity([agent('done', { unread: true })], now).status, 'done');
  assert.equal(workspaceActivity([], now, { isUnread: true }).unread, true);
  assert.equal(workspaceActivity([agent('unverifiable')], now).status, 'idle');
});

test('workspace harnesses use the first three distinct recognized kinds in feed order', () => {
  const kinds = ['unknown', 'codex', 'openai', 'opencode2', 'claude', 'gemini'];
  const rows = kinds.map(agentType => agent('done', { agentType,
    model: agentType === 'opencode2' ? 'deveco/1214' : '' }));
  assert.deepEqual(workspaceActivity(rows, now, tree).harnesses, ['codex', 'deveco', 'claude']);
  const custom = ['custom', 'Pi', 'future', 'pi-cli'].map(agentType => agent('working', { agentType }));
  assert.deepEqual(workspaceActivity(custom, now, tree).harnesses, ['pi', 'generic']);
  assert.deepEqual(workspaceActivity([agent('done', { agentType: '' })], now, tree).harnesses, []);
  assert.deepEqual(workspaceActivity([], now, tree).harnesses, []);
});

test('retained lazy rows detect time-only, identity-only and status-only changes', () => {
  const initial = workspaceActivity([agent('working')], now, tree);
  assert.equal(sameWorkspaceActivity(initial, workspaceActivity([agent('working')], now, tree)), true);
  for (const change of [{ time: '' }, { harnesses: [] }, { harnesses: ['claude'] }, { sleeping: true },
    { status: 'question' }, { unread: true }]) {
    assert.equal(sameWorkspaceActivity(initial, { ...initial, ...change }), false);
  }
  assert.equal(sameWorkspaceActivity(undefined, initial), false);
  assert.match(page, /sameWorkspaceActivity\(left\.activity, right\.activity\)/);
});

test('search reveals matching children inside a closed group without changing the normal outline', () => {
  const expansion = new WorkspaceExpansion();
  expansion.begin('a', '');
  assert.equal(expansion.groupOpen('repo'), true);
  assert.equal(expansion.treeOpen('main', false), false);
  expansion.toggle('group', 'repo');
  expansion.toggle('tree', 'explicit');
  expansion.begin('a', 'child');
  assert.equal(expansion.groupOpen('repo'), true);
  assert.equal(expansion.treeOpen('main', true), true);
  assert.equal(expansion.treeOpen('other', false), false);
  expansion.toggle('tree', 'main');
  expansion.toggle('tree', 'explicit');
  expansion.begin('a', 'child');
  assert.equal(expansion.treeOpen('main', true), false);
  expansion.begin('a', 'child 2');
  assert.equal(expansion.treeOpen('main', true), true);
  expansion.begin('a', '');
  assert.equal(expansion.treeOpen('main', false), false);
  assert.equal(expansion.treeOpen('explicit', false), true);
  assert.equal(expansion.groupOpen('repo'), false);
  expansion.begin('b', '');
  assert.equal(expansion.groupOpen('repo'), true);
  assert.equal(expansion.treeOpen('explicit', false), false);
  assert.match(page, /agent\.title\.toLowerCase\(\)\.includes\(query\)/);
  assert.match(page, /treeOpen\(tree\.id, childMatches\.has\(tree\.id\)\)/);
});

test('project vectors keep readable colors and adapt near-black and near-white tints to the surface', () => {
  assert.equal(projectGlyphColor('#000', true), '#808080');
  assert.equal(projectGlyphColor('fff', false), '#808080');
  assert.equal(projectGlyphColor('#123', false), '#112233');
  assert.equal(projectGlyphColor(' #DEF ', true), '#DDEEFF');
  assert.equal(projectGlyphColor('bad-colour', false), '#737373');
  assert.notEqual(projectGlyphColor('#000080', true), '#000080');
  assert.equal(projectGlyphColor('#579AD2', true), '#579AD2');
});

test('project and monochrome icon colors reach 3:1 on normal and selected rows in both themes', () => {
  function luminance(hex) {
    const [r, g, b] = hex.slice(1).match(/../g).map(pair => parseInt(pair, 16) / 255)
      .map(c => c < 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }
  for (const mode of ['base', 'dark']) {
    const path = new URL('../entry/src/main/resources/' + mode + '/element/color.json', import.meta.url);
    const colors = Object.fromEntries(JSON.parse(readFileSync(path, 'utf8')).color.map(c => [c.name, c.value]));
    const dark = mode === 'dark';
    const tints = dark ? [colors.orca_secondary, colors.orca_ink, colors.orca_accent]
      : [colors.orca_muted, colors.orca_chat_ink, colors.orca_brand_accent];
    for (const color of ['#000', '#fff', '#333', '#036', '#737373', '#888', '#ff0', '#0000ff', '#dfd']) {
      tints.push(projectGlyphColor(color, dark));
    }
    for (const bg of [colors.orca_grouped, colors.orca_list_selected]) {
      for (const fg of tints) {
        const a = luminance(bg) + 0.05;
        const b = luminance(fg) + 0.05;
        assert.ok(Math.max(a, b) / Math.min(a, b) >= 3, mode + ' ' + fg + ' on ' + bg);
      }
    }
  }
});

test('the shared row owns selection and the disclosure never consumes the trailing edge', () => {
  assert.doesNotMatch(rowView, /orca_panel/);
  assert.equal(rowView.match(/ProjectMark\(/g).length, 1);
  assert.match(rowView, /onToggleWorktree\(this\.row\.value\.worktree!\)[\s\S]*?onOpen\(this\.row\.value\.worktree!\)[\s\S]*?LongPressGesture\([\s\S]*?borderRadius\(8\)\s*\.backgroundColor\(this\.isSelected\(\) \?.*orca_list_selected.*Color\.Transparent/);
  assert.match(rowView, /\.width\(24\)\.height\(22\)/);
  assert.match(rowView, /Row\(\{ space: 12 \}\)/);
  assert.match(rowView, /left: this\.row\.value\.childCount \? 8 : 16, right: 16/);
  assert.match(page, /depth: Math\.min\(2, row\.depth \+ 1\)/);
  assert.equal(page.match(/\.swipeAction\(/g).length, 2);
});

test('both docks keep the search capsule and create a workspace directly, existing trees launch separately', () => {
  const dock = page.slice(page.indexOf('app.media.ui_list_filter'), page.indexOf('Stack({ alignContent: Alignment.Bottom })'));
  assert.match(dock, /InlineSearchField\([\s\S]*?\.layoutWeight\(1\)[\s\S]*?ui_plus[\s\S]*?ws_new[\s\S]*?this\.openCreate\(\)/);
  assert.equal(dock.match(/\.width\(44\)\.height\(44\)/g).length, 2);
  assert.doesNotMatch(dock, /\.margin\(|Blank\(|newTabOpen|ws_new_tab/);
  assert.match(page, /FloatingSearchBar\(\{[^]*?addLabel: localized\(\$r\('app.string.ws_new'\)\)[^]*?onAdd: \(\) => this\.openCreate\(\)/);
  assert.match(page, /organizeSheet\(\)[^]*?ws_new_tab[^]*?this\.organizeTree[^]*?this\.onNewTab\(tree\)/);
  assert.doesNotMatch(page, /newTabSheet\(|newTabOpen/);
});

test('filter, create and organize sheets each mount on a separate ArkUI host node', () => {
  const build = page.slice(page.indexOf('  build() {'));
  assert.equal(build.match(/\.bindSheet\(/g)?.length, 3);
  assert.match(build, /\.bindSheet\(\$\$this\.filterOpen,/);
  assert.match(build, /\.bindSheet\(\$\$this\.createOpen,/);
  assert.match(build, /\.bindSheet\(\$\$this\.organizeOpen,/);
  assert.doesNotMatch(build, /\.bindSheet\([^]*?\}\)\s*\.bindSheet\(/);
});

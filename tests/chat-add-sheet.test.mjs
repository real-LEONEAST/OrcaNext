import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const root = new URL('../', import.meta.url);
const read = path => readFileSync(new URL(path, root), 'utf8').replaceAll('\r\n', '\n');

function section(text, start, end) {
  const from = text.indexOf(start);
  assert.notEqual(from, -1, `missing start: ${start}`);
  const to = text.indexOf(end, from + start.length);
  assert.ok(to > from, `missing end after start: ${start}`);
  return text.slice(from, to);
}

const pane = read('entry/src/main/ets/ui/ChatPane.ets');

test('nine optionSheet pages share one title, one height and disable the system drag bar', () => {
  assert.match(pane, /type ComposerPage = 'add' \| 'files' \| 'commands' \| 'skills' \| 'settings' \| 'model' \| 'effort' \| 'mcp' \| 'goal';/);
  const titles = section(pane, 'private optionTitle(): string {', 'private openOptionPage(');
  const pages = [
    ['add', 'option_add'],
    ['files', 'option_files'],
    ['commands', 'option_commands'],
    ['skills', 'option_skills'],
    ['model', 'option_model'],
    ['effort', 'option_effort'],
    ['mcp', 'agent22_mcp_title'],
    ['goal', 'agent22_goal_title']
  ];
  for (const [page, key] of pages) {
    assert.match(titles, new RegExp(`case '${page}': return localized\\(\\$r\\('app\\.string\\.${key}'\\)\\)`));
  }
  assert.match(titles, /default: return this\.agent === 'codex' \? 'Codex' : this\.agent === 'claude' \? 'Claude Code' : localized\(\$r\('app\.string\.option_session'\)\)/);

  const bind = section(pane, '.bindSheet($$this.optionOpen, this.optionSheet(), {', 'onDisappear: () => this.optionClosed()');
  assert.match(bind, /height: this\.optionKind === 'add' \? '57%' : this\.optionKind === 'settings' \? '51%' : '60%'/);
  assert.match(bind, /preferType: SheetType\.BOTTOM/);
  assert.match(bind, /showClose: false, dragBar: false/);
  assert.doesNotMatch(bind, /\btitle:\s*\{/);
  assert.doesNotMatch(bind, /detents:/);
  assert.match(pane, /onDisappear: \(\) => this\.optionClosed\(\)/);
  assert.equal((pane.match(/bindSheet\(\$\$this\.optionOpen/g) ?? []).length, 1);
});

test('the option sheet draws one centered drag bar outside the scroll area and keeps the 44 vp title row', () => {
  const sheet = section(pane, '@Builder\n  optionSheet() {', '@Builder\n  chatUsageSheet()');
  const drag = sheet.match(/Row\(\) \{\s*Column\(\)\.width\(36\)\.height\(4\)\.borderRadius\(2\)[\s\S]*?\}\.width\('100%'\)\.justifyContent\(FlexAlign\.Center\)\.margin\(\{ top: 8 \}\)\s*\.hitTestBehavior\(HitTestMode\.None\)\.accessibilityLevel\('no'\)/);
  assert.ok(drag, 'centered 36x4 drag bar with 8 vp top margin');
  assert.equal((sheet.match(/width\(36\)\.height\(4\)/g) ?? []).length, 1);
  assert.match(sheet, /Column\(\{ space: 10 \}\)/);
  assert.match(sheet, /Text\(this\.optionTitle\(\)\)\.fontSize\(19\)\.fontWeight\(FontWeight\.Medium\)\.fontColor\(\$r\('app\.color\.orca_ink'\)\)\s*\.textAlign\(this\.optionKind === 'add' \? TextAlign\.Center : TextAlign\.Start\)/);
  assert.equal((sheet.match(/Text\(this\.optionTitle\(\)\)/g) ?? []).length, 1);
  assert.match(sheet, /\}\.width\('100%'\)\.constraintSize\(\{ minHeight: 44 \}\)/);
  assert.match(sheet, /localized\(\$r\('app\.string\.action_back'\)\)/);
  assert.match(sheet, /localized\(\$r\('app\.string\.action_done'\)\)/);
  assert.match(sheet, /\['model', 'files', 'commands', 'skills'\]\.includes\(this\.optionKind\)/);
  assert.match(sheet, /padding\(\{ left: 16, right: 16, top: 0, bottom: 12 \}\)/);

  const dragAt = sheet.indexOf('width(36).height(4)');
  const titleAt = sheet.indexOf('Text(this.optionTitle())');
  const scrollAt = sheet.indexOf('Scroll() {');
  assert.ok(dragAt > 0 && dragAt < titleAt && titleAt < scrollAt, 'drag bar stays outside the scrolling content above the title');
});

test('group dividers sit only between rows and align with the text start of each group', () => {
  const row = section(pane, '@Builder\n  optionRow(', '@Builder\n  optionNote(');
  assert.doesNotMatch(row, /\.border\(/);
  assert.match(row, /\.constraintSize\(\{ minHeight: 44 \}\)/);
  assert.match(row, /SymbolGlyph\(glyph\)[\s\S]*?\.width\(22\)/);
  assert.match(row, /Row\(\{ space: 10 \}\)[\s\S]*?\.padding\(\{ left: 12, right: 12, top: 6, bottom: 6 \}\)/);

  const divider = section(pane, '@Builder\n  optionDivider(', '@Builder\n  optionRow(');
  assert.match(divider, /Divider\(\)\.strokeWidth\(0\.5\)\.color\(\$r\('app\.color\.orca_outline'\)\)\.margin\(\{ left: inset \}\)/);

  const add = section(pane, '@Builder\n  composerAddOptions()', '@Builder\n  composerSessionSettings()');
  assert.match(add, /attach_photo[\s\S]*?optionDivider\(44\)\s*\}\s*this\.optionRow\(localized\(\$r\('app\.string\.attach_file'\)\)/);
  assert.match(add, /workspace_files[\s\S]*?optionDivider\(44\)[\s\S]*?option_skills[\s\S]*?skillCountLabel\(\)[\s\S]*?optionDivider\(44\)[\s\S]*?option_command_list/);
  const settingsGroup = section(add, 'if (this.chatOptions || this.contextText) {', 'if (this.worktreeId) {');
  assert.doesNotMatch(settingsGroup, /optionDivider/);
  assert.match(settingsGroup, /composer_settings[\s\S]*?this\.models\(\)\.find\(model => model\.id === this\.chatOptions\?\.current\.model\)\?\.label[\s\S]*?openOptionPage\('settings'\)[\s\S]*?true\)/);
  assert.match(add, /chatOptions\?\.current\.interactionMode\)\s*\{[\s\S]*?Toggle\([\s\S]*?optionDivider\(44\)[\s\S]*?option_set_goal/);

  const settings = section(pane, '@Builder\n  composerSessionSettings()', '@Builder\n  goalSettings()');
  assert.match(settings, /this\.optionRow\(localized\(\$r\('app\.string\.option_model'\)\)[\s\S]*?this\.optionDivider\(12\)[\s\S]*?this\.optionRow\(localized\(\$r\('app\.string\.option_effort'\)\)/);
  assert.match(settings, /ForEach\(this\.permissionChoices\(\), \(choice: ChatPermissionChoice, index: number\) => \{\s*if \(index > 0\) \{\s*this\.optionDivider\(44\)/);
  const afterPermission = settings.slice(settings.indexOf('permissionChoices().length) {', settings.indexOf('ForEach(this.permissionChoices')));
  assert.doesNotMatch(afterPermission, /optionDivider/, 'standalone usage, MCP and goal rows are not a visual group');

  assert.equal((pane.match(/if \(index > 0\) \{\s*this\.optionDivider/g) ?? []).length, 4, 'effort, files, slash and permission lists keep dividers between rows');
  const sheet = section(pane, '@Builder\n  optionSheet() {', '@Builder\n  chatUsageSheet()');
  assert.match(sheet, /this\.modelPicker\(\)/);
  assert.match(pane, /ListItemGroup\(\{ header: this\.modelHeading[^]*?\.divider\([^]*?sticky\(StickyStyle.Header/);
  for (const list of ['effortChoices()', 'sheetFiles', 'slashChoices(']) {
    const at = sheet.indexOf(`ForEach(this.${list}`);
    assert.ok(at > 0, `missing list ${list}`);
    const next = sheet.slice(at, at + 260);
    assert.match(next, /index: number/, list);
    assert.match(next, /if \(index > 0\) \{\s*this\.optionDivider\(12\)/, list);
  }
});

test('loaded skill count reuses the deduplicated catalog before the slice limit', () => {
  const catalog = section(pane, 'private filteredSlashChoices(', 'private slashChoices(');
  assert.match(catalog, /const owned = \['model', 'effort', 'usage', 'clear', 'compact', 'new', 'plan', 'default', 'mcp'\];/);
  assert.match(catalog, /choices\.some\(entry => entry\.name === name\)/);
  assert.match(catalog, /return choices\.filter\(choice =>[\s\S]*?\);/);
  assert.doesNotMatch(catalog, /\.slice\(/);

  const slash = section(pane, 'private slashChoices(', 'private skillCount(');
  assert.match(slash, /return this\.filteredSlashChoices\(query, kind\)\.slice\(0, limit\);/);
  assert.doesNotMatch(slash, /const choices/);

  const count = section(pane, 'private skillCount(): number {', 'private skillCountLabel(');
  assert.match(count, /if \(this\.commandsLoading \|\| !this\.commands\.length\) \{\s*return 0;\s*\}/);
  assert.match(count, /return this\.filteredSlashChoices\('', 'skill'\)\.length;/);
  assert.doesNotMatch(count, /\bslashChoices\(/, 'count must happen before the slice in slashChoices');

  const label = section(pane, 'private skillCountLabel(): string {', 'private wantsCommands()');
  assert.match(label, /const count = this\.skillCount\(\);\s*return count > 0 \? count\.toString\(\) : '';/);

  const add = section(pane, '@Builder\n  composerAddOptions()', '@Builder\n  composerSessionSettings()');
  assert.match(add, /this\.optionRow\(localized\(\$r\('app\.string\.option_skills'\)\), this\.skillCountLabel\(\), this\.online,\s*\(\) => this\.openOptionPage\('skills'\), false, \$r\('sys\.symbol\.lightbulb'\), true\)/);
});

test('photo and file pickers still open only after the option sheet disappears', () => {
  const add = section(pane, '@Builder\n  composerAddOptions()', '@Builder\n  composerSessionSettings()');
  assert.match(add, /closeOptionFor\(\(\) => this\.pickAttachments\(true\)\)/);
  assert.match(add, /closeOptionFor\(\(\) => this\.pickAttachments\(false\)\)/);
  assert.equal((add.match(/this\.pickAttachments\(/g) ?? []).length, 2);

  const closeFor = section(pane, 'private closeOptionFor(action: () => void): void {', 'private cancelSheetSearch(');
  assert.match(closeFor, /this\.afterOptionClose = action;\s*this\.optionOpen = false;/);
  const closed = section(pane, 'private optionClosed(): void {', 'private closeOptionFor(');
  assert.match(closed, /const action = this\.afterOptionClose;\s*this\.afterOptionClose = undefined;\s*if \(this\.visible\) \{\s*action\?\.\(\);\s*\}/);
  assert.match(pane, /onDisappear: \(\) => this\.optionClosed\(\)/);
});

import ts from 'typescript';
import { CHAT_STATUS_FEED } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { attachmentTiming } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
test('add rows mount before history/options/status and repeated opens do not refetch commands', async () => {
  const handlers = ['openOptionPage', 'wantsCommands', 'loadCapabilities', 'attachmentHint'].map(name =>
    pane.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
  const js = ts.transpileModule('class Add {\n' + handlers.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { CHAT_STATUS_FEED, attachmentTiming, $r: String, localized: String };
  const ui = Function(...Object.keys(deps), js + 'return new Add();')(...Object.values(deps));
  const gate = Promise.withResolvers();
  const rpc = { status: () => gate.promise };
  Object.assign(ui, { visible: true, online: true, statusRead: 0, generation: 1, sessionId: 'chat',
    getUIContext: () => ({ getFocusController: () => ({ clearFocus() {} }) }), cancelSheetSearch() {},
    timelineReady: () => false, loadCommands: () => assert.fail('unrelated command RPC'),
    service: { rpcFor: () => rpc } });
  const pending = ui.loadCapabilities(1);
  const add = section(pane, '@Builder\n  composerAddOptions()', '@Builder\n  composerSessionSettings()');
  assert.doesNotMatch(add.slice(0, add.indexOf('attach_file')), /if \(this\.(phoneAttachments|capabilities|online)\)/);
  assert.match(add, /attach_photo[^]*?this\.attachmentEnabled\(AttachmentStage\.Photo\)[^]*?this\.pickAttachments\(true\)/);
  assert.match(add, /attach_file[^]*?this\.attachmentEnabled\(AttachmentStage\.File\)[^]*?this\.pickAttachments\(false\)/);
  assert.match(pane, /\.enabled\(stage \? this\.attachmentEnabled\(stage\) : enabled\)/);
  assert.match(pane, /private attachmentEnabled[^]*?this\.attachmentHint\(\)[^]*?AttachmentStage\.File \|\| this\.imagesAllowed\(\)/);
  assert.match(pane, /if \(this\.phoneAttachments && this\.online\) return ''/);
  for (const cached of [false, true]) {
    ui.chatOptions = cached ? { acceptsImages: true } : undefined;
    ui.optionOpen = false;
    ui.openOptionPage('add');
    assert.equal(ui.optionOpen, true);
    assert.equal(ui.optionKind, 'add');
    assert.equal(ui.attachmentHint(), 'app.string.loading');
  }
  gate.resolve({ capabilities: ['agent-session.attachments.phone.v1'] });
  await pending;
  assert.equal(ui.phoneAttachments, true);
  assert.equal(ui.attachmentHint(), '');
  const stale = ui.loadCapabilities(1);
  ui.generation++;
  ui.phoneAttachments = false;
  await stale;
  assert.equal(ui.phoneAttachments, false);
  assert.match(pane, /const tailRequest = rpc\.readChat[^]*?this\.loadCapabilities\(generation\)[^]*?await tailRequest/);
});

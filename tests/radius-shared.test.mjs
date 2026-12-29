import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const readUI = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');

function block(source, start, end) {
  const from = source.indexOf(start);
  assert.notEqual(from, -1, 'missing block start: ' + start);
  const to = end ? source.indexOf(end, from + start.length) : -1;
  return source.slice(from, to === -1 ? source.length : to);
}

function assertRadius(file, start, end, pattern) {
  const source = readUI(file);
  assert.match(block(source, start, end), pattern, file + ' block missing ' + pattern);
}

test('shared IconListRow button carries the control radius', () => {
  const source = readUI('IconControls');
  assert.match(source, /import \{ RADIUS \} from '\.\/theme\/Theme';/);
  assert.match(block(source, 'export struct IconListRow', null),
    /\.borderRadius\(RADIUS\.control\)[\s\S]*\.hoverEffect\(HoverEffect\.Highlight\)/);
  assert.match(block(source, 'export struct IconButton', 'export struct IconListRow'),
    /\.borderRadius\(22\)/);
});

test('Chrome action, notice and read-notice buttons are rounded', () => {
  const source = readUI('Chrome');
  assert.match(source, /import \{ RADIUS, SCREEN_INSET, SPACING \} from '\.\/theme\/Theme';/);
  assert.match(block(source, 'export struct ActionIcon', 'export struct ConnectionBadge'),
    /\.width\(48\)\.height\(48\)\.padding\(0\)\.borderRadius\(RADIUS\.floating\)/);
  assert.match(block(source, 'export struct ConnectionBanner', 'export struct CenteredLoadingState'),
    /Button\([\s\S]*\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(source, 'export struct SectionHeader', 'export struct Notice'),
    /Button\(this\.actionLabel[\s\S]*\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(source, 'export struct Notice', 'export struct ReadNotice'),
    /Button\(this\.action[\s\S]*\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(source, 'export struct ReadNotice', 'export struct ConnectionBanner'),
    /Button\(localized\(\$r\('app\.string\.action_retry'\)\)[\s\S]*\.borderRadius\(RADIUS\.control\)/);
});

test('DetailHeader refresh and more buttons use button-spec radii', () => {
  const source = readUI('DetailHeader');
  assert.match(source, /import \{ RADIUS \} from '\.\/theme\/Theme';/);
  assert.match(block(source, 'workspaceInfo()', 'build()'),
    /\.height\(36\)\.borderRadius\(RADIUS\.control\)/);
  const more = block(source, 'if (this.actions.length)', '} else if (!this.readOnly');
  assert.equal((more.match(/\.borderRadius\(22\)/g) ?? []).length, 2);
  assert.match(block(source, 'quickActionButton', 'workspaceInfo()'), /\.borderRadius\(10\)/);
});

test('BotGroupsPage completion shell clips, prompt selection and rows are rounded, group list uses the real button radius', () => {
  const source = readUI('BotGroupsPage');
  assert.match(block(source, 'contactCompletions()', 'private contacts()'),
    /\.borderRadius\(RADIUS\.surface\)\.clip\(true\)/);
  const editor = readUI('BotGroupEditor');
  assert.match(block(editor, 'private member(', 'private roster('),
    /\.constraintSize\(\{ minHeight: 56 \}\)[\s\S]*\.borderRadius\(RADIUS\.control\)/);
  assert.match(editor, /checkmark[\s\S]*\.width\(24\)\.height\(24\)\s*\}/);
  assert.doesNotMatch(block(editor, 'private member(', 'private roster('), /orca_list_selected|\.border\(/);
  assert.match(editor, /bg_selected[\s\S]*bg_not_selected/);
  assert.match(block(source, 'contactSheet()', 'promptSheet()'),
    /\.constraintSize\(\{ minHeight: 44 \}\)\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(source, 'promptSheet()', 'imageSheet()'),
    /\.constraintSize\(\{ minHeight: 44 \}\)\s*\.border\([^\n]+\s*\.borderRadius\(RADIUS\.control\)[\s\S]*bg_selected[\s\S]*backgroundColor\(prompt\.key === this\.promptKey/);
  assert.doesNotMatch(source, /\.borderRadius\(11\)/);
  assert.match(block(source, 'private groupRow(', 'private groupList('),
    /BotGroupFaces\([\s\S]*faceSize: 40[\s\S]*minHeight: 64[\s\S]*borderRadius\(RADIUS\.control\)[\s\S]*ResponseType\.LongPress/);
  assert.match(source, /GroupedCard\(\)[\s\S]*GroupedDivider\(\{ insetStart: DIVIDER_INSET_AVATAR \}\)/);
  assert.match(readUI('BotGroupTranscript'), /RADIUS\.bubble[\s\S]*orca_chat_user_surface/);
  assert.match(block(source, 'private composer()', 'private groupChat()'), /RADIUS\.floating/);
});

test('HomeBotList rows, HomePage rows and BotConversations rows are rounded without dropping long-press pinning', () => {
  const list = readUI('HomeBotList');
  assert.match(block(list, 'pinnedHeader()', 'collection('), /\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(list, 'collection(item', 'renderKey('),
    /\.borderRadius\(RADIUS\.control\)[\s\S]*\.bindContextMenu\(homePinMenu\(item\.key[\s\S]*ResponseType\.LongPress\)/);

  const home = readUI('HomePage');
  assert.match(home, /import \{ RADIUS, SCREEN_INSET \} from '\.\/theme\/Theme';/);
  assert.match(home, /HomeBotStrip/);
  assert.match(block(home, 'export struct HostRow', 'export struct HomePage'),
    /\.constraintSize\(\{ minHeight: 62 \}\)[\s\S]*\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(home, 'if (this.onOpenTasks)', 'if (this.activeRows.length)'),
    /\.constraintSize\(\{ minHeight: 62 \}\)[\s\S]*\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(home, 'home_pair_computer', 'if (!this.activeRows.length)'),
    /\.constraintSize\(\{ minHeight: 54 \}\)[\s\S]*\.borderRadius\(RADIUS\.control\)/);

  const bots = readUI('BotConversationsPage');
  const botRow = block(bots, 'botRow(bot: DesktopBot, row?: HomeBotRow)', 'botActions(');
  assert.match(botRow, /\.borderRadius\(RADIUS\.control\)/);
  assert.match(botRow, /\.borderRadius\(10\)/);
  const chatRow = block(bots, 'chatRow(bot: DesktopBot, chat: BotConversation)', 'conversations(');
  assert.match(chatRow, /\.borderRadius\(RADIUS\.control\)/);
  assert.doesNotMatch(chatRow, /\.borderRadius\(8\)/);
});

test('shared settings, activity, detail and management rows are rounded', () => {
  assertRadius('SettingsPage', 'externalLinkRow(', 'appearance()', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('ActivityPage', 'activityRow(row: AgentActivityRow)', 'build()', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('BotFilesPane', 'fileRow(row: DirectoryEntry)', 'searchRow(', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('BotFilesPane', 'searchRow(match: string)', 'build()', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('BotManagementSheet', 'navigation(title: string, page: string)', 'home()', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('BotMemoryHistoryPane', 'historyRow(row: BotMemoryHistoryRow)', 'content()', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('BotToolsPane', 'header()', 'toolRow(', /\.borderRadius\(RADIUS\.floating\)/);
  assertRadius('WorkspaceTools', 'row(title: string, subtitle: string, open: () => void)', 'filePreview()',
    /\.borderRadius\(RADIUS\.control\)[\s\S]*\.backgroundColor\(\$r\('app\.color\.orca_panel'\)\)/);
  assertRadius('WorkspaceCreateSheet', 'create_open_workspace', '}.width(\'100%\'\)\.padding\(20\)', /\.borderRadius\(RADIUS\.control\)/);
});

test('remaining list, run, task, artifact and tool buttons are rounded', () => {
  const automations = readUI('AutomationsPage');
  const runRow = block(automations, 'this.runRows, (run: AutomationRun', 'if (this.canPage)');
  const allRunRow = block(automations, 'this.allRuns, (run: AutomationRun', 'if (!this.selected)');
  assert.match(runRow, /\.borderRadius\(RADIUS\.control\)/);
  assert.match(allRunRow, /\.borderRadius\(RADIUS\.control\)/);

  const tasks = readUI('TasksPage');
  assert.match(block(tasks, "Button('复制链接'", "Button('在浏览器打开'"), /\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(tasks, "Button('在浏览器打开'", '}.width(\'100%\'\)\.padding'), /\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(tasks, 'taskRow(item: TaskItem)', 'build()'), /\.borderRadius\(RADIUS\.control\)/);

  const artifacts = readUI('ArtifactsPage');
  assert.match(block(artifacts, 'artifactRow(row: ArtifactEntry)', 'actions(link: string)'), /\.borderRadius\(RADIUS\.control\)/);
  assert.match(block(artifacts, 'actions(link: string)', 'detailView('), /\.borderRadius\(RADIUS\.control\)/);

  assertRadius('AccountUsageSheet', 'struct UsageProviderCard', 'export struct AccountUsageSheet', /\.borderRadius\(RADIUS\.control\)/);
  assertRadius('BrowserPane', 'tool(label: string', 'controls()', /\.borderRadius\(RADIUS\.tile\)/);
  assertRadius('ConnectionDiagnosticsSheet', 'host_reconnect', 'if (this.problem)', /\.borderRadius\(RADIUS\.control\)/);
  const pairing = readUI('PairingSheet');
  assert.match(pairing, /import \{ RADIUS \} from '\.\/theme\/Theme';/);
  assert.match(block(pairing, 'pairing_change_code', "}.width('100%')"), /\.borderRadius\(RADIUS\.control\)/);

  const terminal = readUI('TerminalPane');
  assert.equal((block(terminal, 'shortcut(title: string)', 'build()').match(/\.borderRadius\(RADIUS\.tile\)/g) ?? []).length, 1);
  const toolbar = block(terminal, 'Row({ space: 3 })', 'if (this.showWeb) {\n            Button(this.dimensions');
  assert.match(toolbar, /\.borderRadius\(RADIUS\.tile\)/);
});

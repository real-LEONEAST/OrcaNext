import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const readUI = name => readFileSync(new URL(`../entry/src/main/ets/ui/${name}.ets`, import.meta.url), 'utf8').replaceAll('\r', '');
const readColor = mode => {
  const parsed = JSON.parse(readFileSync(new URL(`../entry/src/main/resources/${mode}/element/color.json`, import.meta.url), 'utf8'));
  return new Map(parsed.color.map(item => [item.name, item.value]));
};

function luminance(hex) {
  const value = hex.replace('#', '');
  const rgb = value.length === 8 ? value.slice(2) : value;
  const channels = [0, 2, 4].map(index => parseInt(rgb.slice(index, index + 2), 16) / 255).map(channel =>
    channel <= 0.03928 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4));
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function contrast(foreground, background) {
  const high = Math.max(luminance(foreground), luminance(background));
  const low = Math.min(luminance(foreground), luminance(background));
  return (high + 0.05) / (low + 0.05);
}

test('WorkspaceTools replaces mode buttons with segmented control and independent refresh icon', () => {
  const tools = readUI('WorkspaceTools');
  assert.match(tools, /if \(this\.operation !== 'edit'\) \{\s*Flex/);
  assert.match(tools, /SegmentedControl\(\{\s*options: this\.modeOptions\(\),\s*selected: this\.mode,/);
  assert.match(tools, /IconButton\(\{\s*glyph: \$r\('app\.media\.ui_refresh_cw'\),\s*label: localized\(\$r\('app\.string\.tool_refresh'\)\)/);
  assert.doesNotMatch(tools, /Button\(localized\(\$r\('app\.string\.tool_tab_files'\)\)/);
  assert.doesNotMatch(tools, /Button\(localized\(\$r\('app\.string\.tool_refresh'\)\)/);
  assert.equal((tools.match(/\.scrollBar\(BarState\.Off\)/g) ?? []).length, (tools.match(/^\s*(?:Scroll|List)\(/gm) ?? []).length);
});

test('WorkspaceTools groups file explorer actions and keeps preview reference plus overflow menu', () => {
  const tools = readUI('WorkspaceTools');
  const fileList = tools.slice(tools.indexOf('fileList() {'), tools.indexOf('row(title: string'));
  assert.match(fileList, /this\.searchRow\(\)/);
  assert.match(fileList, /this\.crumbRow\(\)/);
  assert.match(fileList, /GroupedCard\(\)/);
  assert.match(fileList, /GroupedDivider\(\{ insetStart: DIVIDER_INSET_TEXT \}\)/);
  assert.match(fileList, /\.bindMenu\(this\.createMenu\(\)\)/);
  assert.match(fileList, /\.width\(44\)\.height\(44\)\.padding\(0\)\.borderRadius\(RADIUS\.control\)/);
  assert.match(tools, /private createMenu\(\): MenuElement\[\]/);
  assert.match(tools, /fileCapability\(this\.caps, 'file'\)/);
  assert.match(tools, /fileCapability\(this\.caps, 'upload'\)/);

  const preview = tools.slice(tools.indexOf('filePreview() {'), tools.indexOf('source(text: string)'));
  assert.match(preview, /app\.string\.tool_reference/);
  assert.match(preview, /\.bindMenu\(this\.fileMenu\(\)\)/);
  assert.match(preview, /\.width\(44\)\.height\(44\)\.padding\(0\)\.borderRadius\(RADIUS\.control\)/);
  assert.match(tools, /private fileMenu\(\): MenuElement\[\]/);

  const diff = tools.slice(tools.indexOf('diffPreview() {'), tools.indexOf('commitRow(commit: GitCommit)'));
  assert.match(diff, /SegmentedControl\(\{\s*options: \[\s*\{ value: 'before', label: localized\(\$r\('app\.string\.tool_before'\)\) \},\s*\{ value: 'after', label: localized\(\$r\('app\.string\.tool_after'\)\) \}/);
  assert.match(tools, /\.fontFamily\('monospace'\)/);
  assert.match(tools, /page_ui_jobs/);
  assert.match(tools, /page_ui_annotations/);
  assert.match(tools, /GroupedCard\(\{ contentPadding: 14 \}\)/);
});

test('WorkspaceFileAction puts destructive option last with semantic danger colors and keeps edit top bar', () => {
  const action = readUI('WorkspaceFileAction');
  assert.match(action, /kind === 'delete' \? \$r\('app\.color\.orca_danger_surface'\) : Color\.Transparent/);
  assert.match(action, /kind === 'delete' \? \$r\('app\.color\.orca_danger'\) : \$r\('app\.color\.orca_ink'\)/);
  assert.match(action, /GroupedCard\(\{ onSheet: true \}\)/);
  assert.match(action, /this\.option\('delete'\)/);
  assert.match(action, /this\.action === 'delete' \? \$r\('app\.color\.orca_danger_surface'\) : \$r\('app\.color\.orca_primary'\)/);
  assert.match(action, /this\.action === 'delete' \? \$r\('app\.color\.orca_danger'\) : \$r\('app\.color\.orca_on_primary'\)/);
  assert.match(action, /TextInput\(\{ text: this\.name[\s\S]*?\.borderRadius\(RADIUS\.control\)/);
});

test('SessionDetailPage rename and close sheet groups input, uses semantic danger surfaces and text actions', () => {
  const detail = readUI('SessionDetailPage');
  const sheet = detail.slice(detail.indexOf('manageTabSheet() {'), detail.indexOf('private historyReason()'));
  assert.match(sheet, /GroupedCard\(\)/);
  assert.match(sheet, /GroupedDivider\(\{ insetStart: 14 \}\)[\s\S]*?TextInput\(\{ text: this\.tabName/);
  assert.match(sheet, /\$r\('app\.color\.orca_danger_surface'\)/);
  assert.match(sheet, /\$r\('app\.color\.orca_danger'\)/);
  assert.doesNotMatch(sheet, /backgroundColor\(this\.tabAction === 'close' && !this\.tabActionCheck \?\s*\$r\('app\.color\.orca_danger'\)/);
  assert.match(sheet, /localized\(\$r\('app\.string\.session_restore_terminal_name'\)\), \{ type: ButtonType\.Normal \}\)[\s\S]*?backgroundColor\(Color\.Transparent\)/);
  assert.match(sheet, /localized\(\$r\('app\.string\.action_cancel'\)\), \{ type: ButtonType\.Normal \}\)[\s\S]*?backgroundColor\(Color\.Transparent\)/);
  assert.match(detail, /NewTabSheet\(\{/);
  for (const mode of ['base', 'dark']) {
    const colors = readColor(mode);
    const ratio = contrast(colors.get('orca_danger'), colors.get('orca_danger_surface'));
    assert.ok(ratio >= 4.5, `${mode} danger contrast ${ratio.toFixed(2)}`);
  }
});

test('workspace and agent sheets use grouped cards, 44 vp targets and overflow deletion', () => {
  const list = readUI('WorkspaceListPage');
  const organize = list.slice(list.indexOf('organizeSheet() {'), list.indexOf('createSheet() {'));
  assert.match(organize, /Scroll\(\)[\s\S]*?GroupedCard\(\)/);
  assert.match(organize, /\.scrollBar\(BarState\.Off\)/);
  assert.match(organize, /\$r\('app\.color\.orca_danger_surface'\)/);
  assert.match(organize, /Button\(\$r\('app\.string\.ws_new_tab'\), \{ type: ButtonType\.Normal \}\)/);
  const overviewStart = list.indexOf('filterOverview() {');
  const overview = list.slice(overviewStart, list.indexOf('\n  build() {', overviewStart));
  assert.match(overview, /GroupedCard\(\)/);
  assert.match(overview, /\.borderRadius\(RADIUS\.control\)/);
  assert.match(list, /this\.projectPickerOpen[\s\S]*?\.scrollBar\(BarState\.Off\)/);

  const history = readUI('AgentHistorySheet');
  assert.match(history, /\.bindMenu\(\[\{ value: localized\(\$r\('app\.string\.agent22_delete_action'\)\), action: \(\) => this\.confirmDelete\(row\) \}\]\)/);
  assert.match(history, /localized\(\$r\('app\.string\.action_refresh'\)\), \{ type: ButtonType\.Normal \}\)[\s\S]*?\.borderRadius\(RADIUS\.tile\)/);
  assert.match(history, /Button\(\$r\('app\.string\.agent22_restart_one'\), \{ type: ButtonType\.Normal \}\)[\s\S]*?\.borderRadius\(RADIUS\.tile\)/);
  assert.doesNotMatch(history, /List\(\{ space: 6 \}\)/);
  assert.match(history, /Scroll\(\)[\s\S]*?GroupedCard\(\)[\s\S]*?\.scrollBar\(BarState\.Off\)/);

  const create = readUI('WorkspaceCreateSheet');
  assert.ok((create.match(/GroupedCard\(\)/g) ?? []).length >= 4);
  assert.match(create, /\.padding\(20\)\.alignItems\(HorizontalAlign\.Start\)/);
  assert.match(create, /Button\(localized\(\$r\('app\.string\.create_open_workspace'\)\), \{ type: ButtonType\.Normal \}\)[\s\S]*?\.borderRadius\(RADIUS\.control\)/);

  const launch = readUI('AgentLaunchSheet');
  assert.match(launch, /GroupedCard\(\)/);
  assert.match(launch, /\.padding\(16\)\.alignItems\(HorizontalAlign\.Start\)/);
  assert.match(launch, /localized\(\$r\('app\.string\.aux_retry_read'\)\), \{ type: ButtonType\.Normal \}\)[\s\S]*?\.backgroundColor\(Color\.Transparent\)/);
  assert.match(launch, /\.borderRadius\(RADIUS\.control\)/);
  assert.match(launch, /Scroll\(\)[\s\S]*?\.scrollBar\(BarState\.Off\)/);
});

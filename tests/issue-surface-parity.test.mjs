import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const readUI = name => readFileSync(new URL(`../entry/src/main/ets/ui/${name}.ets`, import.meta.url), 'utf8').replaceAll('\r', '');

test('TasksPage expanded sections drop list indent, group layers and use light action rows', () => {
  const tasks = readUI('TasksPage');
  const expanded = tasks.slice(tasks.indexOf('expanded(item: TaskItem) {'), tasks.indexOf('taskRow(item: TaskItem) {'));
  assert.doesNotMatch(expanded, /padding\(\{ left: 38/);
  assert.match(expanded, /page_ui_checks_summary/);
  assert.match(expanded, /page_ui_branch/);
  assert.match(expanded, /page_ui_labels/);
  assert.match(expanded, /\.backgroundColor\(\$r\('app\.color\.orca_panel'\)\)\.borderRadius\(RADIUS\.control\)/);
  assert.match(expanded, /Button\('复制链接', \{ type: ButtonType\.Normal \}\)[\s\S]*?\.backgroundColor\(Color\.Transparent\)/);
  assert.match(expanded, /Button\('在浏览器打开', \{ type: ButtonType\.Normal \}\)[\s\S]*?\.backgroundColor\(Color\.Transparent\)/);
  assert.doesNotMatch(expanded, /backgroundColor\(\$r\('app\.color\.orca_primary'\)\)/);

  const check = tasks.slice(tasks.indexOf('checkRow(check: TaskCheckRow) {'), tasks.indexOf('expanded(item: TaskItem) {'));
  assert.match(check, /glyph: \$r\('app\.media\.ui_external_link'\)/);
  assert.match(check, /\.width\(44\)\s*\.height\(44\)[\s\S]*?\.borderRadius\(RADIUS\.control\)/);
  assert.match(check, /page_ui_open_check_details/);

  const filters = tasks.slice(tasks.indexOf('filtersSheet() {'), tasks.indexOf('searchBar() {'));
  assert.match(filters, /localized\(\$r\('app\.string\.tasks_filter_done'\)\), \{ type: ButtonType\.Normal \}\)/);
  assert.match(filters, /app\.string\.tasks_filter_done[\s\S]*?\.fontColor\(\$r\('app\.color\.orca_accent'\)\)/);
  assert.match(filters, /app\.string\.tasks_filter_done[\s\S]*?\.backgroundColor\(Color\.Transparent\)/);
  assert.doesNotMatch(filters, /tasks_filter_done[\s\S]{0,200}orca_primary/);
});

test('AutomationsPage run details separate summary, error and output while the editor groups its fields', () => {
  const auto = readUI('AutomationsPage');
  const runSheet = auto.slice(auto.indexOf('runSheet() {'), auto.indexOf('build() {'));
  assert.match(runSheet, /GroupedCard\(\)/);
  assert.match(runSheet, /page_ui_run_target/);
  assert.match(runSheet, /page_ui_run_error/);
  assert.match(runSheet, /page_ui_run_output/);
  assert.match(runSheet, /copyOption\(CopyOptions\.LocalDevice\)/);
  assert.match(runSheet, /auto_output_partial/);
  assert.match(runSheet, /runIndicator\(this\.runDetail\?\.status/);

  const form = auto.slice(auto.indexOf('form() {'), auto.indexOf('runSheet() {'));
  assert.ok((form.match(/GroupedCard\(\)/g) ?? []).length >= 4);
  assert.match(form, /auto_name_label[\s\S]*?auto_what_it_does/);
  assert.match(form, /this\.targetFields\(\)/);
  assert.match(form, /auto_run_timing[\s\S]*?auto_cadence/);
  assert.match(form, /auto_change_time[\s\S]*?auto_enable_label/);
  assert.match(form, /height\(44\)[\s\S]*?this\.save\(\)/);
  assert.match(form, /auto_retry_original/);
  assert.match(auto, /remembered_write_refused/);
  assert.match(auto, /remembered_write_unknown_run/);
  assert.match(auto, /nextAutomationSchedule/);
  assert.match(auto, /create\(request\)/);
  const pagination = auto.slice(auto.indexOf('if (this.canPage) {'), auto.indexOf('if (this.canPage) {') + 500);
  assert.match(pagination, /Button\(localized\(\$r\('app\.string\.auto_earlier'\)\), \{ type: ButtonType\.Normal \}\)/);
  assert.match(pagination, /\.backgroundColor\(Color\.Transparent\)/);
});

test('ArtifactsPage keeps one primary external link, read-only HTML and validated fallback', () => {
  const artifacts = readUI('ArtifactsPage');
  assert.match(artifacts, /private primaryLink\(row: ArtifactEntry\): string \{\s*const detail = safeHttpUrl\(this\.detailLink\);\s*return detail \? detail : safeHttpUrl\(row\.shareUrl\);/);
  assert.match(artifacts, /private secondaryLink\(row: ArtifactEntry\): string \{[\s\S]*?primary && shared && shared !== primary \? shared : ''/);
  const detail = artifacts.slice(artifacts.indexOf('detailView(row: ArtifactEntry) {'), artifacts.indexOf('listView() {'));
  assert.match(detail, /glyph: \$r\('app\.media\.ui_link'\)/);
  assert.match(detail, /glyph: \$r\('app\.media\.ui_external_link'\)/);
  assert.doesNotMatch(detail, /Button\('在浏览器打开'/);
  assert.doesNotMatch(detail, /this\.actions\(this\.detailLink\)/);
  assert.match(detail, /if \(this\.secondaryLink\(row\)\) \{\s*this\.actions\(this\.secondaryLink\(row\)\)/);
  assert.match(detail, /page_ui_html_readonly/);
  assert.match(detail, /copyOption\(CopyOptions\.LocalDevice\)/);
  assert.match(detail, /\.scrollBar\(BarState\.Off\)/);
  assert.match(artifacts, /ohos\.want\.action\.viewData/);
  assert.match(artifacts, /safeHttpUrl/);
});

test('all newly introduced page_ui keys keep explicit Chinese fallbacks for integration', () => {
  const files = ['WorkspaceTools', 'ArtifactsPage', 'TasksPage', 'AutomationsPage'];
  const found = new Set();
  for (const file of files) {
    const source = readUI(file);
    for (const match of source.matchAll(/\bt\('(page_ui_[a-z0-9_]+)',\s*'([^']+)'\)/g)) {
      assert.ok(match[2].trim().length > 0, match[1]);
      found.add(match[1]);
    }
  }
  assert.ok(found.has('page_ui_copy_link'));
  assert.ok(found.has('page_ui_open_in_browser'));
  assert.ok(found.has('page_ui_open_check_details'));
  assert.ok(found.has('page_ui_run_output'));
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { resolveSurfaceMaterialForPreference } from '../entry/src/main/ets/ui/theme/SurfaceMaterial.ets';

const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r\n', '\n');
const message = ui('ChatMessage');
const pane = ui('ChatPane');
const control = /\.borderRadius\(RADIUS\.control\)/;
const tile = /\.borderRadius\(RADIUS\.tile\)/;
const surfaceClip = /\.borderRadius\(RADIUS\.surface\)\s*\.clip\(true\)/;
const feedback = /pressed: \{ \.opacity\(PRESS_OPACITY\) \}, normal: \{ \.opacity\(1\) \}/;

function section(source, start, end) {
  const from = source.indexOf(start);
  const to = source.indexOf(end, from + start.length);
  assert.ok(from >= 0 && to > from, 'Missing section from ' + start + ' to ' + end);
  return source.slice(from, to);
}

// Stop at the matching indentation so radii on children and sibling panels cannot satisfy a button check.
function button(source, child) {
  const blocks = source.matchAll(/^( *)Button\(\{ type: ButtonType\.(?:Normal|Capsule).*\) \{([\s\S]*?)^\1\}([^\n]*(?:\n +\.[^\n]*)*)/gm);
  const block = [...blocks].find(([, , body]) => body.includes(child));
  assert.ok(block, 'Missing button containing ' + child);
  return block[3];
}

test('disclosure, activity and mail titles round the full hit area and restore press opacity', () => {
  for (const label of ['this.section.summary ?', 'suffix: this.attention()', 'this.sourceMark()']) {
    const props = button(message, label);
    assert.match(props, control, label);
    assert.match(props, /\.width\('100%'\)/);
    assert.match(props, /\.padding\(\{ left: SPACING\.sm, right: SPACING\.sm,/);
    assert.match(props, /\.hoverEffect\(HoverEffect\.Highlight\)/);
    assert.match(props, /\.focusBox\(actionFocus\(\)\)/);
    assert.match(props, feedback);
  }
});

test('message actions and body copy have their own corners while code stays clipped and text selectable', () => {
  for (const start of ['Button(section.media.kind', 'app.string.chat_view_changes',
    'Button(this.row.value.sections[index].title', 'SymbolGlyph(glyph)']) {
    assert.match(section(message, start, '.onClick('), /\.borderRadius\(RADIUS\.(tile|control)\)/);
  }
  assert.match(button(message, 'rectangle_on_rectangle'), tile);
  assert.match(button(message, 'ui_ellipsis'), tile);
  assert.match(message, /\.borderRadius\(RADIUS\.bubble\)/);
  assert.match(message, /\.textSelectable\(TextSelectableMode\.SELECTABLE_FOCUSABLE\)/);
  const markdown = ui('ChatMarkdown');
  const copy = button(section(markdown, 'struct CopyTextButton', 'struct DiffText'), 'rectangle_on_rectangle');
  assert.match(copy, /\.width\(36\)\.height\(36\)/);
  assert.match(copy, tile);
  assert.match(markdown, surfaceClip);
});

test('elapsed title and details use the same compact transparent layout at the tail and in the empty state', () => {
  const elapsed = section(pane, '  turnElapsedBar() {', '  runningSubtasksBar() {');
  const title = button(elapsed, 'chat_working_elapsed');
  const padding = /\.padding\(\{ left: SPACING\.xs, right: SPACING\.xs, top: SPACING\.xxs, bottom: SPACING\.xxs \}\)/;
  assert.match(title, /\.width\('100%'\)\.constraintSize\(\{ minHeight: COMPACT_STATUS_MIN_INTERACTIVE_HEIGHT \}\)/);
  assert.match(ui('primitives/CompactStatusRow'), /COMPACT_STATUS_MIN_INTERACTIVE_HEIGHT = 32/);
  assert.match(title, padding);
  assert.match(title, tile);
  assert.match(title, /backgroundColor\(Color\.Transparent\)/);
  assert.doesNotMatch(elapsed, /orca_code_block_surface|\.border\(|\.shadow\(/);
  assert.match(title, feedback);
  assert.match(title, /focusBox\(actionFocus\(\)\)/);
  assert.match(elapsed, /chat_turn_details[^]*?\.onClick\(\(\) => this\.turnDetailsOpen = !this\.turnDetailsOpen\)/);
  assert.match(elapsed, /WorkingSpinnerRing\(\{ ringSize: 14, paused: !this\.active \}\)[^]*?fontSize\(META\.fontSize\)[^]*?TABULAR_NUMS_FEATURE[^]*?\.maxLines\(1\)/);
  assert.match(elapsed, /\.layoutWeight\(1\)\s+DisclosureArrow\(\{ expanded: this\.turnDetailsOpen \}\)\s+\}\.width\('100%'\)/);
  const detail = section(elapsed, 'if (this.turnDetailsOpen)', 'maxWidth: 780');
  assert.match(detail, /\}\s*\.width\('100%'\)/);
  assert.match(detail, padding);
  assert.match(detail, /Text\(this\.contextText\)[^]*?this\.turnToolSummary\(\)/);
  assert.match(elapsed, /maxWidth: 780[^]*?\.padding\(\{ top: SPACING\.xxs, bottom: SPACING\.xxs \}\)/);
  assert.match(section(pane, '  transcript() {', '  turnElapsedBar() {'), /this\.turnElapsedBar\(\)/);
  assert.match(section(pane, 'LoadingSkeleton({', 'app.string.no_messages'), /this\.turnElapsedBar\(\)/);
});

test('subtasks grow with content, keep elapsed time and navigation, and share transcript insets', () => {
  const tasks = section(pane, '  runningSubtasksBar() {', '  deliveryNotices() {');
  const pill = button(tasks, 'Text(task.title)');
  assert.match(pill, /minHeight: 44/);
  assert.match(tasks, /Row\(\{ space: SPACING\.xs \}\) \{\s+HarnessIcon\(\{ .*iconSize: 16 \}\)/);
  assert.match(tasks, /Text\(task\.title\)\s+\.fontSize\(META\.fontSize\)\s+\.lineHeight\(lineHeightFp\(META\)\)/);
  assert.doesNotMatch(pill, /\.height\(/);
  assert.match(pill, /\.border\(surfaceBorder\('capsule'.*\s+\.borderRadius\(22\)\.clip\(true\)/);
  assert.doesNotMatch(pill, /RADIUS\.pill|999/);
  assert.match(tasks, /formatElapsedLabel\(task\.stateStartedAt\)[\s\S]*?\.flexShrink\(0\)/);
  assert.match(tasks, /this\.onOpenTask\(task\)/);
  assert.match(tasks, /maxWidth: 780/);
  const bottom = section(pane, '  composerDock() {', '.bindSheet($$this.optionOpen');
  for (const group of [tasks, bottom]) assert.match(group, /Column\(\{ space: SPACING\.sm \}\)/);
  assert.match(bottom, /\.alignItems\(HorizontalAlign\.Center\)/);
  assert.match(bottom, /left: SCREEN_INSET, right: SCREEN_INSET, bottom: this\.readOnly \? 0 : SPACING\.sm/);
  assert.match(section(pane, '  transcript() {', '  turnElapsedBar() {'), /left: SCREEN_INSET, right: SCREEN_INSET/);
});

test('messages scroll behind the transparent gaps around the task pills and composer', () => {
  const layout = section(pane, 'Stack({ alignContent: Alignment.BottomEnd })', '.bindSheet($$this.promptOpen');
  assert.match(layout, /this\.transcript\(\)[^]*?if \(!this\.readOnly \|\| this\.sendProblem\) \{\s+this\.composerDock\(\)\s+}\s+if \(this\.gestureInset > 0\) \{[^]*?\.height\(this\.gestureInset\)\.backgroundColor\(Color\.Transparent\)\s+\.hitTestBehavior\(HitTestMode\.Block\)\.accessibilityLevel\('no'\)\s+}\s+}\s+\.width\('100%'\)\.layoutWeight\(1\)/);
  assert.match(layout, /back_to_bottom[^]*?bottom: this\.transcriptEndInset\(\)/);
  assert.match(layout, /no_messages[^]*?bottom: this\.transcriptEndInset\(\)/);
  const list = section(pane, '  transcript() {', '  turnElapsedBar() {');
  assert.match(list, /\.height\('100%'\)\s+\.padding\(\{ left: SCREEN_INSET, right: SCREEN_INSET, top: SPACING\.md \}\)\s+\.contentEndOffset\(this\.transcriptEndInset\(\)\)/);
  assert.match(list, /\.onSizeChange\(\(\) => \{\s+this\.scheduleBottom\(\);\s+this\.alignReading\(\);\s+}\)/);
  const dock = section(pane, '  composerDock() {', '.bindSheet($$this.optionOpen');
  assert.match(dock, /this\.completions\(\)[^]*?this\.runningSubtasksBar\(\)[^]*?this\.queueCard\(\)[^]*?ChatComposer\(/);
  assert.doesNotMatch(dock, /\.backgroundColor|\.backgroundBlurStyle|\.border\(|\.shadow\(/);
  assert.match(dock, /this\.resizeDock\(size, true\)[^]*?maxHeight: 'calc\(100% - ' \+ \(64 \+ this\.gestureInset\)\.toString\(\) \+ 'vp\)'[^]*?\.margin\(\{ bottom: this\.gestureInset \}\)[^]*?this\.resizeDock\(size, false\)/);
  assert.match(dock, /this\.dockContentHeight > this\.dockHeight \? HitTestMode\.Default : HitTestMode\.None/);
  const tasks = section(pane, '  runningSubtasksBar() {', '  deliveryNotices() {');
  assert.equal(tasks.match(/\.backgroundColor\(/g).length, 1);
  assert.match(tasks, /maxWidth: 780 \}\)\s+\.hitTestBehavior\(HitTestMode\.None\)/);
  const composer = section(ui('ChatComposer'), '.constraintSize({ maxWidth: 780, minHeight:', '.bindSheet($$this.deliveryOpen');
  for (const surface of [button(tasks, 'Text(task.title)'), composer]) {
    assert.match(surface, /resolveSurfaceMaterialForPreference\('capsule', this\.theme === 'dark', this\.reducedEffects\)/);
    assert.match(surface, /surfaceBlurStyle\('capsule'\)[^]*?surfaceBorder\('capsule'[^]*?surfaceShadow\('capsule'/);
  }
  for (const dark of [true, false]) {
    for (const reduced of [true, false]) {
      const style = resolveSurfaceMaterialForPreference('capsule', dark, reduced);
      assert.equal(style.useBlur, !reduced);
      assert.ok(Number(style.backgroundColor.match(/([\d.]+)\)$/)[1]) >= (reduced ? .96 : .78));
    }
  }
});

test('queue, back to bottom, completions and menu round their own interactive layers', () => {
  const queue = section(pane, '  queuedRow(', '  completions() {');
  assert.match(queue, surfaceClip);
  assert.match(button(queue, 'queue_title'), control);
  assert.match(button(queue, 'ui_ellipsis'), /\.width\(44\)\.height\(44\).*\.borderRadius\(22\)/);
  const back = section(pane, 'app.string.back_to_bottom', '.shadow(');
  assert.match(back, /\.borderRadius\(RADIUS\.floating\)\.clip\(true\)\s*\}\.margin/);
  const completions = section(pane, '  completions() {', '  mentionHeading(');
  for (const height of [132, 205]) {
    const shell = section(completions, 'maxHeight: ' + height, '\n    }');
    assert.match(shell, surfaceClip);
  }
  assert.match(button(completions, 'command.name'), control);
  assert.match(button(pane, 'app.media.nav_bots'), control);
  assert.match(button(pane, 'selected || navigates'), control);
});

test('attachment chips clip their retry and remove buttons without clipping the composer shadow', () => {
  const composer = ui('ChatComposer');
  const chip = section(composer, 'struct AttachmentChip', 'struct ChatComposer');
  assert.match(button(chip, 'arrow_clockwise'), tile);
  assert.match(button(chip, 'ui_x'), tile);
  assert.match(chip, /\.height\(40\).*\.borderRadius\(RADIUS\.tile\)\.clip\(true\)/);
  const shell = section(composer, '.constraintSize({ maxWidth: 780, minHeight:', '.shadow(');
  assert.match(shell, /\.borderRadius\(this\.expanded\(\) \? RADIUS\.bubble : RADIUS\.floating\)/);
  assert.doesNotMatch(shell, /\.clip\(true\)/);
  assert.match(section(ui('ChatMediaSheet'), "Button(localized($r('app.string.action_retry'", '.onClick('), tile);
});

test('Bot item actions keep independent rounded targets and lightweight turn feedback', () => {
  const card = ui('BotItemChatCard');
  assert.match(button(card, 'this.statusGlyph()'), control);
  assert.match(button(card, 'ui_chevron_right'), control);
  assert.match(section(card, 'app.string.bot_ask_source', '.onClick('), control);
  assert.match(card, /BotItemDecisionCard\(\{/);
  const items = ui('BotItemsPage');
  for (const child of ['Text(title)', "item.status === 'done'", 'app.string.auto_new']) {
    assert.match(button(items, child), control);
  }
  assert.match(button(ui('BotItemAttachments'), 'fileGlyph(this.name)'), control);
  const effects = ui('BotTurnEffects');
  assert.match(button(effects, 'this.statusIcon(item.event ?? item.status)'), control);
  assert.match(button(effects, 'Text(this.label())'), feedback);
  assert.match(effects, /Button\(\{ type: ButtonType.Normal, stateEffect: false \}\)/);
});

test('measured dock and gesture area contribute once each, including read-only errors and a short IME window', () => {
  const body = section(pane, '  private resizeDock(', '  private tailIndex(');
  const code = ts.transpile('class Pane {\n' + body + '\n}', {target: ts.ScriptTarget.ES2022});
  const Pane = Function('SPACING', code + '\nreturn Pane;')({sm: 8});
  const offsets = [];
  const view = Object.assign(new Pane(), { gestureInset: 22, dockContentHeight: 0, scheduleBottom() {},
    dockScroller: { scrollTo: ({ yOffset }) => offsets.push(yOffset) } });
  view.resizeDock({ height: 64 }, false);
  assert.equal(view.transcriptEndInset(), 94);
  view.resizeDock({ height: 154 }, true);
  assert.deepEqual(offsets, [90]);
  view.readOnly = true;
  assert.equal(view.transcriptEndInset(), 30);
  view.sendProblem = 'error';
  assert.equal(view.transcriptEndInset(), 94);
  view.gestureInset = 0;
  assert.equal(view.transcriptEndInset(), 72);
});

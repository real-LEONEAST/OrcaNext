import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { chatSections, parseMarkdown } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { SPACING } from '../entry/src/main/ets/ui/theme/Theme.ets';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8')
  .replaceAll('\r\n', '\n');
const message = read('ui/ChatMessage.ets');
const markdown = read('ui/ChatMarkdown.ets');

function userRows(text) {
  const body = { kind: 'message', role: 'user', blocks: [{ type: 'text', text }] };
  const sections = chatSections(body);
  const rows = transcriptRows([{ item: { itemId: 'i1', sequence: 1, revision: 1, body }, sections }]);
  return { sections, rows };
}

test('user bubbles get one explicit 85% right-aligned content zone with an adaptive padded inner bubble', () => {
  assert.equal(message.match(/'85%'/g).length, 1);
  assert.doesNotMatch(message, /maxWidth:\s*this\.row\.value\.role === 'user' \? '85%'/);
  const userAt = message.indexOf("if (this.row.value.role === 'user') {");
  const userBranch = message.slice(userAt, message.indexOf('} else {', userAt));
  assert.match(userBranch, /Column\(\{ space: DISCLOSURE_GAP \}\)/);
  assert.match(userBranch, /\.constraintSize\(\{ maxWidth: '100%' \}\)/);
  assert.match(userBranch, /\.padding\(\{ left: 14, right: 14, top: 10, bottom: 10 \}\)/);
  assert.match(userBranch, /\.borderRadius\(RADIUS\.bubble\)/);
  assert.match(userBranch, /orca_chat_user_surface/);
  assert.match(userBranch, /orca_chat_user_border/);
  assert.match(userBranch, /\}\.width\('85%'\)\.alignItems\(HorizontalAlign\.End\)/);
  const bubble = userBranch.slice(0, userBranch.indexOf(".width('85%')"));
  assert.doesNotMatch(bubble, /\.width\(/);
  assert.doesNotMatch(bubble, /\.clip\(true\)/);
  assert.doesNotMatch(bubble, /\.maxLines\(/);
  assert.doesNotMatch(bubble, /textOverflow/);
  assert.match(message, /\.justifyContent\(this\.row\.value\.role === 'user' \? FlexAlign\.End : FlexAlign\.Start\)/);

  const assistantAt = message.indexOf('} else {', userAt);
  const assistantBranch = message.slice(assistantAt, message.indexOf('}.width(\'100%\')', assistantAt));
  assert.match(assistantBranch, /this\.assistantActionsBar\(\)/);
  assert.match(assistantBranch, /\.width\('100%'\)/);
  assert.match(message, /showAssistantActions\(\)[\s\S]*?this\.assistantActionsBar\(\)/);
});

test('only available actions sit under the colored bubble, with compact desktop and touch targets', () => {
  const branch = message.slice(message.indexOf('  message() {'), message.indexOf('  messageSections() {'));
  assert.match(branch, /this\.messageSections\(\)\s*\}\s*\.alignItems\(HorizontalAlign\.Start\)[^]*?\.borderRadius\(RADIUS\.bubble\)\s*\}\s*if \(this\.showUserActions\(\)\) \{\s*this\.userActionsBar\(\)\s*\}\s*\}\.width\('85%'\)\.alignItems\(HorizontalAlign\.End\)/);
  const target = message.slice(message.indexOf('  userAction('), message.indexOf('  userActionsBar() {'));
  assert.match(target, /SymbolGlyph\(glyph\)\.fontSize\(15\)/);
  assert.match(target, /\.width\(desktopTitleDevice\(deviceInfo.deviceType\) \? 34 : 42\)/);
  assert.match(target, /\.height\(desktopTitleDevice\(deviceInfo.deviceType\) \? 30 : 42\)/);
  assert.match(target, /Color\.Transparent[^]*?accessibilityText\(localized\(label\)\)[^]*?focusBox\(actionFocus\(\)\)/);
  const actions = message.slice(message.indexOf('userActionsBar() {'), message.indexOf('message() {'));
  assert.match(actions, /if \(this\.row\.value\.copyText\?\.trim\(\)\) \{\s*this\.userAction\(\$r\('sys\.symbol\.rectangle_on_rectangle'\)[^]*?chat_copy_message[^]*?copyChatText/);
  assert.match(actions, /if \(this\.canRewind && this\.row\.value\.rewindItemId\) \{\s*this\.userAction\([^]*?agent22_rewind_action[^]*?this\.onRewind\(this\.row\.value\.rewindItemId!\)/);
  assert.doesNotMatch(actions, /\.width\(|\.position\(|\.offset\(/);
  assert.match(message, /private showUserActions\(\): boolean \{\s*return !!this\.row\.value\.copyText\?\.trim\(\) \|\| \(this\.canRewind && !!this\.row\.value\.rewindItemId\);\s*\}/);
  assert.match(message, /if \(this\.showUserActions\(\)\) \{\s*this\.userActionsBar\(\)\s*\}/);
  assert.match(message, /messageCopy: this\.copyAt\(index\)/);
  assert.match(message, /compactWidth: this\.row\.value\.role === 'user'/);
  assert.match(markdown, /if \(!this\.compactWidth && index === this\.firstContent && this\.messageCopy\.trim\(\)\)/);
  const firstContent = markdown.slice(markdown.indexOf('if (!this.compactWidth && index === this.firstContent'),
    markdown.indexOf('}, (block: MarkdownBlock'));
  assert.match(firstContent, /Row\(\{ space: 4 \}\)/);
  assert.match(firstContent, /CopyTextButton/);
  assert.match(markdown, /struct CopyTextButton[\s\S]*?copyChatText\(this\.getUIContext\(\), this\.text\)/);
  assert.match(message, /if \(this\.row\.value\.copyText\?\.trim\(\)\) \{\s*this\.copyActions\(\)\s*\}\s*if \(this\.row\.value\.turnEffects\?\.length\)/);
  assert.match(message, /ChatImageThumbnail\(\{ media: this\.imageMedia\(index\)/);
});

test('hidden chat scrollbars preserve the three horizontal viewports, history position and nested scrolls', () => {
  const pane = read('ui/ChatPane.ets');
  for (const [source, count] of [[markdown, 3], [message, 2], [pane, 10]]) {
    assert.equal(source.match(/\.scrollBar\(BarState\.Off\)/g)?.length, count);
    assert.doesNotMatch(source, /\.scrollBar\(BarState\.(?:Auto|On)\)/);
  }
  assert.equal(markdown.match(/\.scrollable\(ScrollDirection\.Horizontal\)\s*\.scrollBar\(BarState\.Off\)/g)?.length, 3);
  assert.equal(message.match(/\.nestedScroll\(/g)?.length, 2);
  assert.match(pane, /\.scrollBar\(BarState\.Off\)\.maintainVisibleContentPosition\(true\)/);
});

test('only real sync status occupies height, gesture strip blocks hit-through without a recognizer', () => {
  const pane = read('ui/ChatPane.ets');
  assert.doesNotMatch(pane,/SYNC_NOTICE_HEIGHT/);
  assert.match(pane,/if \(this\.messageCount && !this\.canWrite && !this\.readOnly && !this\.problem\) \{\s*Text/);
  assert.match(pane,/if \(this\.problem && this\.online\) \{\s*Notice/);
  assert.match(pane,/height\(this\.gestureInset\)\.backgroundColor\(Color\.Transparent\)\s*\.hitTestBehavior\(HitTestMode\.Block\)/);
});

test('composer dock starts from the minimum composer estimate and still corrects to measured height', () => {
  const pane = read('ui/ChatPane.ets');
  assert.match(pane, /const COMPOSER_MIN_HEIGHT: number = 56;/);
  assert.match(pane, /@State private dockHeight: number = COMPOSER_MIN_HEIGHT \+ SPACING\.sm;/);
  const methods = pane.slice(pane.indexOf('  private resizeDock('), pane.indexOf('  private async transferAttachment('));
  const js = ts.transpileModule('class Pane {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const page = Function('SPACING', js + '\nreturn new Pane();')(SPACING);
  Object.assign(page, {
    dockHeight: 56 + SPACING.sm, dockContentHeight: 0, readOnly: false, sendProblem: '', visible: true,
    messageCount: 1, scroller: { scrollToIndex() {} }, dockScroller: { scrollTo() {} },
    tail: { schedule() {} }
  });
  assert.equal(page.transcriptEndInset(), 72);
  for(const bottom of [18,32,0,32]){
    page.gestureInset=bottom;
    assert.equal(page.transcriptEndInset(),72+bottom);
    page.readOnly=true;
    assert.equal(page.transcriptEndInset(),SPACING.sm+bottom);
    page.readOnly=false;
  }
  page.gestureInset=0;
  assert.equal(page.transcriptEndInset(), 56 + SPACING.sm + SPACING.sm);
});

test('preview rendering returns before cache writes, tail following or write gates', () => {
  const pane = read('ui/ChatPane.ets');
  const render = pane.slice(pane.indexOf('  private renderTimeline('), pane.indexOf('  private updateContext('));
  assert.ok(render.indexOf('if (preview) {') < render.indexOf('this.service!.chatTails.write'));
  assert.match(render.slice(render.indexOf('if (preview) {')), /this\.streamingKey = '';\s*return;/);
  assert.match(render, /this\.canWrite = !this\.readOnly && this\.timeline\.fence > 0;/);
  assert.match(pane, /if \(scroll\) \{\s*this\.scheduleBottom\(\);\s*\}/);
});

test('prose wraps at the bubble width without clipping while only code and tables scroll horizontally', () => {
  const prose = markdown.slice(markdown.indexOf('  prose(block: MarkdownBlock'), markdown.indexOf('  tableCell('));
  assert.match(prose, /\.width\(this\.compactWidth \? undefined : '100%'\)/);
  assert.match(prose, /\.constraintSize\(\{ maxWidth: '100%' \}\)/);
  assert.match(prose, /\.wordBreak\(WordBreak\.BREAK_WORD\)/);
  assert.match(prose, /\.copyOption\(CopyOptions\.LocalDevice\)/);
  assert.match(prose, /\.textSelectable\(TextSelectableMode\.SELECTABLE_FOCUSABLE\)/);
  assert.doesNotMatch(prose, /\.maxLines\(|textOverflow|\.clip\(true\)/);

  const markdownBuild = markdown.slice(markdown.indexOf('  build() {', markdown.indexOf('export struct MarkdownText')));
  assert.match(markdownBuild, /\.width\(this\.compactWidth \? undefined : '100%'\)\.constraintSize\(\{ maxWidth: '100%' \}\)\.alignItems\(HorizontalAlign\.Start\)/);

  const code = markdown.slice(markdown.indexOf('struct MarkdownCodeBlock'), markdown.indexOf('export struct MarkdownText'));
  assert.match(code, /Scroll\(\) \{\s*this\.codeContent\(\)\s*\}[\s\S]*?\.scrollable\(ScrollDirection\.Horizontal\)[\s\S]*?\.width\('100%'\)\s*\.constraintSize\(\{ maxWidth: '100%' \}\)/);

  const table = markdown.slice(markdown.indexOf('  table(table: MarkdownTable'), markdown.indexOf('  content(block: MarkdownBlock'));
  assert.match(table, /Scroll\(\) \{[\s\S]*?\.scrollable\(ScrollDirection\.Horizontal\)[\s\S]*?\.width\('100%'\)[\s\S]*?\.constraintSize\(\{ maxWidth: '100%' \}\)/);
  assert.doesNotMatch(table, /168|TABLE_CELL_WIDTH/);

  const content = markdown.slice(markdown.indexOf('  content(block: MarkdownBlock'),
    markdown.indexOf('  build() {', markdown.indexOf('export struct MarkdownText')));
  assert.match(content, /block\.kind === 'list'[\s\S]*?\.width\('100%'\)/);
  assert.match(content, /block\.kind === 'quote'[\s\S]*?\.width\('100%'\)/);
  assert.doesNotMatch(content, /\.clip\(true\)|\.maxLines\(|textOverflow/);
});

test('short, long Chinese, URL, list and table user messages keep trailing characters and full copy text', () => {
  const short = '收到';
  const shortSections = userRows(short);
  assert.equal(shortSections.sections.length, 1);
  assert.equal(shortSections.sections[0].detail, short);
  assert.equal(shortSections.rows[0].copyText, short);
  assert.deepEqual(parseMarkdown(short).map(block => block.kind), ['paragraph']);

  const chinese = '这是一条很长的中文消息，用来确认最后几个字不会被右侧裁掉，末尾保留。';
  const chineseSections = userRows(chinese);
  assert.equal(chineseSections.sections[0].detail, chinese);
  assert.equal(chineseSections.rows[0].copyText, chinese);
  const chineseBlocks = parseMarkdown(chinese);
  assert.equal(chineseBlocks.length, 1);
  assert.equal(chineseBlocks[0].text, chinese);
  assert.equal(chineseBlocks[0].spans.map(span => span.text).join(''), chinese);

  const url = 'https://example.com/' + 'segment'.repeat(20) + '?tail=保留末字';
  const urlSections = userRows(url);
  assert.equal(urlSections.sections[0].detail, url);
  assert.equal(urlSections.rows[0].copyText, url);
  const urlBlocks = parseMarkdown(url);
  assert.equal(urlBlocks[0].kind, 'paragraph');
  assert.equal(urlBlocks[0].text, url);
  assert.ok(urlBlocks[0].spans.map(span => span.text).join('').endsWith('保留末字'));

  const list = '- 第一项内容完整\n- 第二项内容末尾完整';
  const listSections = userRows(list);
  assert.equal(listSections.sections[0].detail, list);
  assert.equal(listSections.rows[0].copyText, list);
  const listBlocks = parseMarkdown(list);
  assert.deepEqual(listBlocks.map(block => block.kind), ['list', 'list']);
  assert.equal(listBlocks[1].text, '第二项内容末尾完整');
  assert.equal(listBlocks[1].marker, '•');

  const table = '| 名称 | 说明 |\n| --- | --- |\n| 第一列末尾 | 第二列表格内容完整 |';
  const tableSections = userRows(table);
  assert.equal(tableSections.sections[0].detail, table);
  assert.equal(tableSections.rows[0].copyText, table);
  const tableBlocks = parseMarkdown(table);
  assert.equal(tableBlocks[0].kind, 'table');
  assert.deepEqual(tableBlocks[0].table.header.map(cell => cell.text), ['名称', '说明']);
  assert.equal(tableBlocks[0].table.rows[0][1].text, '第二列表格内容完整');
});

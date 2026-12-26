import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { allowedTableCellImageSource, chatSections, markdownBlockHasText, parseMarkdown }
  from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';

const root = new URL('../', import.meta.url);
const read = path => readFileSync(new URL(path, root), 'utf8').replaceAll('\r\n', '\n');
const ATTACHMENT = '/home/me/agent-session-attachments/123e4567-e89b-12d3-a456-426614174000/photo.png';

const SAMPLE = ['| 项目 | 结果 |', '|---|---:|', '| 修复前自动测试 | 225 项 |'].join('\n');

test('a pipe table becomes a table block with header, alignment and rows', () => {
  const blocks = parseMarkdown(SAMPLE);
  assert.equal(blocks.length, 1);
  const table = blocks[0].table;
  assert.equal(blocks[0].kind, 'table');
  assert.deepEqual(table.header.map(cell => cell.text), ['项目', '结果']);
  assert.deepEqual(table.header.map(cell => cell.align), ['left', 'right']);
  assert.equal(table.rows.length, 1);
  assert.deepEqual(table.rows[0].map(cell => cell.text), ['修复前自动测试', '225 项']);
  assert.equal(blocks[0].text, SAMPLE);
});

test('tables accept outer pipes, padding, empty cells and escaped pipes', () => {
  const source = [
    '  | 名称 | 说明 | 值 |  ',
    '  | :--- | :---: | ---: |  ',
    '  | `x|y` | a \\| b | **bo** |',
    '  | | | 2 |'
  ].join('\n');
  const table = parseMarkdown(source)[0].table;
  assert.deepEqual(table.header.map(cell => cell.align), ['left', 'center', 'right']);
  assert.deepEqual(table.rows[0].map(cell => cell.text), ['`x|y`', 'a | b', '**bo**']);
  assert.equal(table.rows[0][0].spans.filter(span => span.code).map(span => span.text).join(''), 'x|y');
  assert.equal(table.rows[0][1].spans.map(span => span.text).join(''), 'a | b');
  assert.deepEqual(table.rows[0][2].spans.filter(span => span.bold).map(span => span.text), ['bo']);
  assert.deepEqual(table.rows[1].map(cell => cell.text), ['', '', '2']);
});

test('streaming partial tables keep their visible text', () => {
  const headerOnlyTable = parseMarkdown('| 项目 | 结果 |\n|---|---:|')[0];
  assert.equal(headerOnlyTable.kind, 'table');
  assert.equal(headerOnlyTable.table.rows.length, 0);
  assert.equal(markdownBlockHasText(headerOnlyTable), true);

  const partialRow = parseMarkdown('| A | B |\n|---|---|\n| 1 |')[0];
  assert.equal(partialRow.kind, 'table');
  assert.deepEqual(partialRow.table.rows[0].map(cell => cell.text), ['1', '']);

  const notYetTable = parseMarkdown('| A | B |')[0];
  assert.equal(notYetTable.kind, 'paragraph');
  assert.equal(notYetTable.text, '| A | B |');
});

test('a table never steals text from a fenced code block and flushes paragraphs first', () => {
  const fenced = parseMarkdown('```\n| A | B |\n|---|---|\n| 1 | 2 |\n```');
  assert.deepEqual(fenced.map(block => block.kind), ['code']);
  assert.equal(fenced[0].text, '| A | B |\n|---|---|\n| 1 | 2 |');

  const mixed = parseMarkdown('前言\n| A | B |\n|---|---|\n| 1 | 2 |');
  assert.deepEqual(mixed.map(block => block.kind), ['paragraph', 'table']);
  assert.equal(mixed[0].text, '前言');
});

test('extra fields and following headings with pipes remain readable', () => {
  const blocks = parseMarkdown(`${SAMPLE}\n| a | b | extra |\n\n${SAMPLE}\n## Next | Steps`);
  assert.deepEqual(blocks.map(b => b.kind), ['table', 'paragraph', 'table', 'heading']);
  assert.match(blocks[1].text, /extra/);
});

test('chat sections keep markdown tables visible', () => {
  const sections = chatSections({ kind: 'message', role: 'assistant', text: SAMPLE });
  assert.deepEqual(sections.map(section => section.kind), ['markdown']);
  assert.equal(sections[0].detail, SAMPLE);
});

test('a whole-cell table image is parsed for header and body while keeping raw Markdown copy text', () => {
  const source = [
    '| ![Header](assets/header.png) | 说明 |',
    '|---|---|',
    `| ![预览](${ATTACHMENT}) | 正文 |`,
    '| ![](assets/photo.png) | 第二行 |'
  ].join('\n');
  const block = parseMarkdown(source)[0];
  assert.equal(block.kind, 'table');
  assert.equal(block.text, source);
  const headerImage = block.table.header[0];
  assert.deepEqual(headerImage.image, { kind: 'image', source: 'assets/header.png', title: 'Header' });
  assert.equal(headerImage.text, '![Header](assets/header.png)');
  const attachment = block.table.rows[0][0];
  assert.deepEqual(attachment.image, { kind: 'image', source: ATTACHMENT, title: '预览' });
  assert.equal(attachment.text, `![预览](${ATTACHMENT})`);
  const untitled = block.table.rows[1][0];
  assert.deepEqual(untitled.image, { kind: 'image', source: 'assets/photo.png', title: 'photo.png' });
  assert.equal(untitled.text, '![](assets/photo.png)');
  assert.equal(markdownBlockHasText(block), true);
});

test('unsafe or non-single table images fall back to plain text without exposing raw sources', () => {
  for (const source of [
    'https://example.com/a.png',
    'http://example.com/a.png',
    'file:///etc/passwd',
    '/etc/passwd',
    '\\\\server\\share\\a.png',
    'C:\\Users\\me\\a.png',
    '../secret.png',
    'assets/../../secret.png',
    'data:image/png;base64,AAAA'
  ]) {
    assert.equal(allowedTableCellImageSource(source), false, source);
  }
  assert.equal(allowedTableCellImageSource('assets/photo.png'), true);
  assert.equal(allowedTableCellImageSource(ATTACHMENT), true);

  const source = [
    '| 链接 | 说明 |',
    '|---|---|',
    '| ![外链](https://example.com/a.png) | 混合 ![图](assets/a.png) 文本 |',
    '| ![越界](../secret.png) | `![代码](assets/code.png)` |',
    '| ![绝对](C:\\Users\\me\\a.png) | ![数据](data:image/png;base64,AAAA) |'
  ].join('\n');
  const table = parseMarkdown(source)[0].table;
  assert.equal(table.rows[0][0].image, undefined);
  assert.equal(table.rows[0][0].spans.map(span => span.text).join(''), '外链');
  assert.equal(table.rows[0][1].image, undefined);
  assert.equal(table.rows[0][1].spans.map(span => span.text).join(''), '混合 图 文本');
  assert.equal(table.rows[1][0].image, undefined);
  assert.equal(table.rows[1][0].spans.map(span => span.text).join(''), '越界');
  assert.equal(table.rows[1][1].image, undefined);
  assert.equal(table.rows[1][1].spans.filter(span => span.code).map(span => span.text).join(''), '![代码](assets/code.png)');
  assert.equal(table.rows[2][0].image, undefined);
  assert.equal(table.rows[2][1].image, undefined);
  const displayed = table.rows.flat().map(cell => cell.spans.map(span => span.text).join(''));
  for (const text of displayed) {
    assert.doesNotMatch(text, /https?:|\.\.\/|C:\\|\/etc\/passwd|base64/);
  }
  for (const row of table.rows) {
    assert.ok(row.every(cell => cell.image === undefined));
  }
});

test('escaped pipes, fenced code and streaming half cells keep image Markdown literal and safe', () => {
  const source = [
    '| 预览 | 说明 |',
    '|---|---|',
    '| ![图](assets/a.png) | a \\| b |'
  ].join('\n');
  const table = parseMarkdown(source)[0].table;
  assert.deepEqual(table.rows[0][0].image, { kind: 'image', source: 'assets/a.png', title: '图' });
  assert.equal(table.rows[0][1].text, 'a | b');

  const fenced = parseMarkdown('```\n| 图 | 说明 |\n|---|---|\n| ![图](assets/a.png) | x |\n```');
  assert.deepEqual(fenced.map(block => block.kind), ['code']);
  assert.equal(fenced[0].text, '| 图 | 说明 |\n|---|---|\n| ![图](assets/a.png) | x |');

  const streaming = parseMarkdown('| 预览 | 说明 |\n|---|---|\n| ![图](assets/a.png | x |');
  assert.equal(streaming[0].kind, 'table');
  assert.equal(streaming[0].table.rows[0][0].image, undefined);
  assert.equal(streaming[0].table.rows[0][0].spans.map(span => span.text).join(''), '图');
  assert.equal(markdownBlockHasText(streaming[0]), true);
});

test('table column widths include 144 vp for images and are computed once per table', () => {
  const markdown = read('entry/src/main/ets/ui/ChatMarkdown.ets');
  assert.match(markdown, /const TABLE_COL_IMAGE_MIN_WIDTH: number = 144;/);
  assert.match(markdown, /export function computeTableColumnWidths\(table: MarkdownTable\): number\[\] \{[\s\S]*?if \(cell\?\.image\) \{\s*hasImage = true;[\s\S]*?const minWidth = hasImage \? TABLE_COL_IMAGE_MIN_WIDTH : TABLE_COL_MIN_WIDTH;[\s\S]*?Math\.max\(minWidth, Math\.min\(TABLE_COL_MAX_WIDTH/);
  const parseBlock = markdown.slice(markdown.indexOf('private parse(): void {'), markdown.indexOf('private cellImageReady'));
  assert.match(parseBlock, /blocks\.map\(\(block: MarkdownBlock\): number\[\] =>\s*block\.table \? computeTableColumnWidths\(block\.table\) : \[\]\)/);
  const tableBlock = markdown.slice(markdown.indexOf('table(table: MarkdownTable, widths: number[])'), markdown.indexOf('content(block: MarkdownBlock'));
  assert.doesNotMatch(tableBlock, /computeTableColumnWidths/);
  assert.match(tableBlock, /this\.tableRow\(table\.header, true, widths\)/);
  assert.match(tableBlock, /this\.tableRow\(row, false, widths\)/);

  const widths = parseMarkdown('| ![图](assets/a.png) | B |\n|---|---|\n| 1 | 2 |')[0].table;
  assert.equal(widths.header[0].image?.kind, 'image');
  const source = read('entry/src/main/ets/ui/ChatMarkdown.ets');
  assert.match(source, /this\.table\(block\.table, this\.tableWidths\[index\] \?\? \[\]\)/);
});

test('MarkdownText receives image context and reuses ChatImageThumbnail without changing its parameters', () => {
  const markdown = read('entry/src/main/ets/ui/ChatMarkdown.ets');
  assert.match(markdown, /import \{ ChatImageThumbnail \} from '\.\/ChatMediaSheet';/);
  assert.match(markdown, /imageReads\?: ChatImageReads<image\.PixelMap> = undefined;/);
  for (const prop of ['hostId', 'sessionId', 'worktreeId', 'connectionEpoch', 'online', 'canOpenMedia']) {
    assert.match(markdown, new RegExp(`@Prop ${prop}:`), prop);
  }
  assert.match(markdown, /onMedia: \(media: ChatMediaRef\) => void = \(\) => \{\};/);
  assert.match(markdown, /private cellImageReady\(cell: MarkdownTableCell\): boolean \{\s*return cell\.image !== undefined && this\.imageReads !== undefined && this\.online;\s*\}/);
  assert.match(markdown, /ChatImageThumbnail\(\{\s*media: this\.cellImage\(cell\),\s*imageReads: this\.imageReads,\s*hostId: this\.hostId,\s*sessionId: this\.sessionId,\s*worktreeId: this\.worktreeId,\s*connectionEpoch: this\.connectionEpoch,\s*online: this\.online,\s*canOpenMedia: this\.canOpenMedia,\s*onMedia: this\.onMedia\s*\}\)/);

  const message = read('entry/src/main/ets/ui/ChatMessage.ets');
  const messageAt = message.indexOf("sections[index].kind === 'markdown'");
  const call = message.slice(messageAt, message.indexOf('else if', messageAt));
  for (const fragment of [
    'imageReads: this.imageReads',
    'hostId: this.hostId',
    'sessionId: this.sessionId',
    'worktreeId: this.worktreeId',
    'connectionEpoch: this.connectionEpoch',
    'online: this.online',
    'canOpenMedia: this.canOpenMedia',
    'onMedia: this.onMedia'
  ]) {
    assert.ok(call.includes(fragment), fragment);
  }
});

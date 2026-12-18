import assert from 'node:assert/strict';
import test from 'node:test';
import { chatSections, markdownBlockHasText, parseMarkdown } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';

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

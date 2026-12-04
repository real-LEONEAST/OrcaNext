import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { chatSections, parseInline, parseMarkdown } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { parseThemeMode, themeLabel } from '../entry/src/main/ets/ui/theme/Theme.ets';
import { widthClass } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

test('Markdown identifies title levels, lists, quotes and blank-line-separated paragraphs', () => {
  const blocks = parseMarkdown('# 大标题\r\n正文\r\n\r\n### 子标题 ###\r\n- 一\r\n  + 二\r\n3. 三\r\n> 甲\r\n> 乙');
  assert.deepEqual(blocks.map(({ kind, level, marker, text }) => [kind, level, marker, text]), [
    ['heading', 1, '', '大标题'],
    ['paragraph', 0, '', '正文'],
    ['heading', 3, '', '子标题'],
    ['list', 0, '•', '一'],
    ['list', 1, '•', '二'],
    ['list', 0, '3.', '三'],
    ['quote', 0, '', '甲\n乙']
  ]);
});

test('Markdown highlights emphasis and code without removing unmatched or escaped markers', () => {
  const spans = parseInline('**粗体** *a* *b* ***合用*** \\* 原样 foo_bar_baz `x_*` *尾巴');
  assert.deepEqual(spans.filter(span => span.bold).map(span => span.text), ['粗体', '合用']);
  assert.deepEqual(spans.filter(span => span.italic).map(span => span.text), ['a', 'b', '合用']);
  assert.deepEqual(spans.filter(span => span.code).map(span => span.text), ['x_*']);
  assert.equal(spans.map(span => span.text).join(''), '粗体 a b 合用 * 原样 foo_bar_baz x_* *尾巴');
});

test('fences preserve code and language, handle longer closing fences and streaming input', () => {
  const blocks = parseMarkdown('``` ts\r\n  x = "**";\r\n~~~\r\n````\r\n文字\n~~~sh\necho test');
  assert.deepEqual(blocks.map(({ kind, language, text }) => [kind, language, text]), [
    ['code', 'ts', '  x = "**";\n~~~'],
    ['paragraph', '', '文字'],
    ['code', 'sh', 'echo test']
  ]);
  assert.equal(parseMarkdown('```\n\n```')[0].text, '');
});

test('chat keeps journal tool calls, tool results and reasoning from both wire shapes', () => {
  const standalone = chatSections({
    kind: 'tool-call', name: 'Read', state: 'failed', endedAs: 'interrupted',
    input: { path: 'notes.md' }, output: { head: 'partial', truncated: true, byteLength: 42 }
  });
  assert.equal(standalone[0].summary, 'Read · 已中断');
  assert.match(standalone[0].detail, /notes\.md[\s\S]*partial[\s\S]*42/);
  const blocks = chatSections({
    kind: 'message', role: 'assistant', blocks: [
      { type: 'tool_call', name: 'Search', input: 'query' },
      { type: 'tool-result', output: 'hit' },
      { type: 'thinking', text: '预计下一步' },
      { type: 'text', text: '答复' }
    ]
  });
  assert.deepEqual(blocks.map(section => section.kind), ['tool', 'tool', 'reasoning', 'markdown']);
  assert.equal(blocks[1].detail, '输出\nhit');
  assert.equal(chatSections({ kind: 'message', role: 'reasoning', blocks: [
    { type: 'text', text: '思考' }
  ] })[0].kind, 'reasoning');
});

test('chat shows image and file metadata and a useful fallback for future block types', () => {
  const sections = chatSections({
    kind: 'message', blocks: [
      { type: 'image-ref', path: 'attachments/photo.png', alt: '示例图片' },
      { type: 'file_ref', path: 'attachments/log.txt' },
      { type: 'future-block', text: '新版内容' },
      { type: 'future-card', detail: 'plain JSON' },
      null
    ]
  });
  assert.deepEqual(sections.map(section => section.kind), ['attachment', 'attachment', 'other', 'other']);
  assert.equal(sections[0].summary, '示例图片');
  assert.equal(sections[1].summary, 'log.txt');
  assert.equal(sections[2].detail, '新版内容');
  assert.match(sections[3].detail, /plain JSON/);
  assert.deepEqual(chatSections({ kind: 'turn' }), []);
});

test('theme recognizes three modes and falls back to system for invalid saved values', () => {
  assert.deepEqual(['system', 'light', 'dark', 'invalid', ''].map(parseThemeMode),
    ['system', 'light', 'dark', 'system', 'system']);
  assert.deepEqual(['system', 'light', 'dark'].map(themeLabel), ['跟随系统', '浅色', '深色']);
});

test('the native light and dark palettes cover the same color resources', () => {
  const readColors = dir => new Map(JSON.parse(readFileSync(
    new URL('../entry/src/main/resources/' + dir + '/element/color.json', import.meta.url), 'utf8'
  )).color.map(color => [color.name, color.value]));
  const light = readColors('base');
  const dark = readColors('dark');
  assert.deepEqual([...dark.keys()].sort(), [...light.keys()].sort());
  for (const colors of [light, dark]) {
    assert.ok([...colors.values()].every(color => /^#(?:[0-9A-F]{6}|[0-9A-F]{8})$/i.test(color)));
  }
  assert.notEqual(light.get('orca_ink'), dark.get('orca_ink'));
  assert.notEqual(light.get('orca_background'), dark.get('orca_background'));
});

test('responsive layout uses the available width and short edge', () => {
  assert.equal(widthClass(390, 844), 'compact');
  assert.equal(widthClass(719, 720), 'compact');
  assert.equal(widthClass(720, 480), 'medium');
  assert.equal(widthClass(1039, 600), 'medium');
  assert.equal(widthClass(1040, 480), 'expanded');
  assert.equal(widthClass(1200, 479), 'compact');
});

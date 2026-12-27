import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { activityHeader, sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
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

test('chat collapses consecutive tool work into one row and retains both output and file changes', () => {
  const patch = 'diff --git a/demo.txt b/demo.txt\n--- a/demo.txt\n+++ b/demo.txt\n@@ -1 +1 @@\n-x\n+y';
  const rows = [
    { kind: 'message', role: 'user', text: '检查工作区' },
    ...Array.from({ length: 12 }, (_, index) => ({ kind: 'tool-call', callId: 'call-' + index,
      name: 'Read ' + index, input: 'demo.txt', state: 'running' })),
    { kind: 'status' },
    { kind: 'thinking', text: '核对结果' },
    { kind: 'tool-result', callId: 'call-0', output: patch, state: 'completed' },
    { kind: 'tool-result', callId: 'call-1', output: 'failed', isError: true },
    { kind: 'message', role: 'assistant', text: '正文仍然可读' }
  ].map((body, index) => ({
    item: { itemId: 'item-' + index, sequence: index, revision: 1, body },
    sections: chatSections(body)
  }));
  const display = transcriptRows(rows);
  assert.equal(display.length, 3);
  assert.equal(display[0].sections[0].detail, '检查工作区');
  assert.equal(display[1].activityTitle, '工具活动');
  assert.equal(display[1].activities.length, 13);
  assert.equal(display[1].activitySummary, '12 项 · 10 项运行中 · 1 项异常');
  assert.equal(activityHeader(display[1].activities[0]).summary, 'Read 0 · 已完成');
  assert.deepEqual(display[1].activities[0].sections.map(section => section.kind), ['tool', 'tool', 'diff']);
  assert.equal(display[1].activities[0].sections[2].summary, 'demo.txt');
  assert.equal(display[2].sections[0].detail, '正文仍然可读');
  assert.equal(transcriptRows(rows.slice(0, -3))[1].key, display[1].key);
});

const patchText = '@@ -1 +1 @@\n-old\n+new';
const completed = { kind: 'tool-call', state: 'completed', name: 'Read', output: 'done' };
const change = { kind: 'diff', path: 'src/change.ets', patch: patchText };
function projectWork(bodies) {
  return bodies.map((body, sequence) => ({
    item: { itemId: 'work-' + sequence, revision: 1, sequence, body, turnScope: { kind: 'turn', turnItemId: 'turn' } },
    sections: chatSections(body),
  }));
}

test('seven alternating activity groups become one ordered row, retaining paired calls and their own patches', () => {
  const bodies = [
    ...Array(6).fill(completed), { kind: 'message', role: 'assistant', text: '修改前' },
    { kind: 'tool-call', state: 'running', name: 'Edit', callId: 'edit', input: 'input' },
    { kind: 'tool-result', callId: 'edit', state: 'completed', path: 'src/tool.ets', patch: patchText, output: 'saved' },
    completed, change, ...Array(4).fill(completed), change, change, completed, change, change, change, completed,
  ];
  const entries = projectWork(bodies);
  const [prior, speech, group, ...extra] = transcriptRows(entries);
  assert.equal(extra.length, 0);
  assert.equal(prior.toolCount, 6);
  assert.equal(speech.copyText, '修改前');
  assert.deepEqual([group.toolCount, group.fileCount, group.activityCount], [8, 6, 14]);
  assert.equal(group.activitySummary, '8 项 · 文件变更 6 项');
  assert.deepEqual(group.activities.map(member => member.sections[0].kind[0]).join(''), 'ttdttttddtdddt');
  assert.deepEqual(group.activities[0].sections.map(section => section.kind), ['tool', 'tool', 'diff']);
  assert.match(group.activities[0].sections[1].detail, /saved/);
  assert.equal(group.activities[0].sections[2].summary, 'src/tool.ets');
  assert.deepEqual(group.activities.flatMap(row => row.sections.filter(s => s.kind === 'diff').map(s => s.detail)),
    Array(7).fill(patchText));
  assert.equal(group.key, transcriptRows(entries.slice(0, -3)).at(-1).key);
  assert.equal(sameTranscriptMessage(group, transcriptRows(entries).at(-1)), true);
  for (const name of ['activityCount', 'toolCount', 'fileCount', 'failedCount', 'runningCount', 'defaultExpanded']) {
    assert.equal(sameTranscriptMessage(group, { ...group, [name]: 32 }), false);
  }
  const [firstFile] = transcriptRows(projectWork([change, completed]));
  assert.equal(firstFile.activities[0].sections[0].detail, patchText);
  const [edited] = transcriptRows(projectWork([{ ...completed, editPatch: { filePath: 'demo.ets',
    hunks: [{ oldStart: 1, oldLines: 1, newStart: 1, newLines: 1, lines: ['-x', '+y'] }] } }, change]));
  assert.equal(edited.fileCount, 1);
  assert.equal(edited.activities[0].sections[1].toolDiff, true);
  assert.match(edited.activities[0].sections[1].detail, /-x\n\+y$/);
});

test('neither hidden boundaries nor uncertain work can join file and tool groups', () => {
  const separate = entries => assert.ok(!transcriptRows(entries).some(row => row.toolCount && row.fileCount));
  for (const body of [
    { kind: 'approval' }, { kind: 'question' }, { kind: 'turn' }, { kind: 'status', turnLifecycle: {} },
    { kind: 'bot-item-note' }, { kind: 'agent-start', worker: {} }, { kind: 'message', role: 'user', text: patchText },
    { kind: 'message', role: 'user', from: { kind: 'agent' }, text: '接手' },
    { kind: 'message', role: 'user', origin: 'automation-run', text: '检查' },
    { kind: 'message', blocks: [{ type: 'image-ref', path: '/tmp/a.png' }] },
    { kind: 'message', blocks: [{ type: 'mcp-app' }] },
  ]) separate(projectWork([completed, body, change]));
  for (const scope of [undefined, { kind: 'thread' }, { kind: 'unknown', turnItemId: 'turn' },
    { kind: 'turn', turnItemId: '' }, { kind: 'turn', turnItemId: 'other' }]) {
    const entries = projectWork([completed, change]);
    entries[1].item.turnScope = scope;
    separate(entries);
  }
  for (const flag of ['pageStart', 'preview']) {
    const entries = projectWork([completed, change]);
    entries[1][flag] = true;
    separate(entries);
  }
  for (const extra of [{ state: 'running' }, { state: 'failed' }, { state: undefined }, { state: 'new' },
    { endedAs: 'interrupted' }, { exitCode: 2 }, { error: {} }, { mcpApp: {} }, { approval: {} }, { question: '确认' }]) {
    separate(projectWork([{ ...completed, ...extra }, change]));
  }
  for (const patch of ['deleted file mode 100644\n' + patchText, 'rename from a\nrename to b\n' + patchText,
    '--- a/a\n+++ b/b\n' + patchText, '@@ -1 +1 @@\n-old', { head: patchText, truncated: true }]) {
    separate(projectWork([completed, { ...change, patch }]));
    const [single] = transcriptRows(projectWork([{ ...completed, patch }]));
    assert.equal(single.reviewPatch, true);
  }
  const [before, after] = transcriptRows(projectWork([completed, change, { kind: 'status' }, change, completed]));
  assert.deepEqual([before.fileCount, before.toolCount, after.fileCount, after.toolCount], [1, 1, 1, 1]);
  const split = transcriptRows(projectWork([{ kind: 'tool-call', callId: 'a', state: 'running' }, change,
    { kind: 'tool-result', callId: 'a', state: 'completed' }]));
  assert.equal(split.length, 3);
  const [mixed] = transcriptRows(projectWork([{ ...completed, state: 'running' }, { ...completed, exitCode: 1 }]));
  assert.deepEqual([mixed.runningCount, mixed.failedCount, mixed.defaultExpanded], [1, 1, true]);
});

test('chat keeps approval, standalone diffs, and tool work from different turns separate', () => {
  const raw = [
    { kind: 'tool-call', name: 'Read', callId: 'same' },
    { kind: 'approval-request', title: '批准', text: '需要确认' },
    { kind: 'tool-result', callId: 'same', output: 'later' },
    { kind: 'tool-call', name: 'Search' },
    { kind: 'diff', path: 'standalone.txt', text: '@@ -1 +1 @@\n-a\n+b' }
  ];
  const projected = transcriptRows(raw.map((body, index) => ({
    item: { itemId: 'item-' + index, sequence: index, revision: 1, body,
      turnScope: { kind: 'turn', turnItemId: index > 2 ? 'next' : 'current' } },
    sections: chatSections(body)
  })));
  assert.deepEqual(projected.map(row => row.activityTitle || row.sections[0].kind),
    ['工具活动', 'permission', '工具活动', '工具活动', 'diff']);
  assert.equal(projected[0].activities[0].sections.length, 1);
  assert.equal(projected[2].activities[0].sections[0].title, '工具结果');
});

test('chat folds adjacent standalone changes while preserving patches, turns and tool-owned diffs', () => {
  const patch = '@@ -1 +1 @@\n-a\n+b';
  const file = (path) => ({ type: 'diff', path, text: patch });
  const items = [
    ['first', { kind: 'message', role: 'assistant', blocks: [
      { type: 'text', text: '开始修改' }, file('src/a.txt'), file('src/b.txt')
    ] }],
    ['first', { kind: 'patch', path: 'src/a.txt', patch: '@@ -1 +1 @@\n-b\n+c' }],
    ['first', { kind: 'tool-call', name: 'Edit', callId: 'edit' }],
    ['first', { kind: 'tool-result', callId: 'edit', path: 'src/tool.txt', patch }],
    ['first', { kind: 'diff', path: 'src/c.txt', text: patch }],
    ['next', { kind: 'diff', path: 'src/d.txt', text: patch }],
    ['next', { kind: 'message', role: 'user', blocks: [{ type: 'text', text: '检查这段' }, file('notes.txt')] }]
  ].map(([turnItemId, body], index) => ({
    item: { itemId: 'item-' + index, sequence: index, revision: 1, body, turnScope: { kind: 'turn', turnItemId } },
    sections: chatSections(body)
  }));
  const rows = transcriptRows(items);
  assert.deepEqual(rows.map(row => row.activityTitle || row.sections[0].kind),
    ['markdown', '文件变更', '工具活动', 'diff', 'diff', 'markdown']);
  assert.equal(rows[1].activitySummary, '3 项');
  assert.deepEqual(rows[1].activities.map(entry => entry.sections[0].summary), ['src/a.txt', 'src/b.txt', 'src/a.txt']);
  assert.match(rows[1].activities[2].sections[0].detail, /\+c$/);
  assert.equal(transcriptRows(items.slice(0, 1))[1].key, rows[1].key);
  assert.deepEqual(rows[2].activities[0].sections.map(section => section.kind), ['tool', 'tool', 'diff']);
  assert.equal(rows[2].activities[0].sections[2].summary, 'src/tool.txt');
  assert.equal(rows[3].sections[0].summary, 'src/c.txt');
  assert.equal(rows[4].sections[0].summary, 'src/d.txt');
  assert.equal(rows[5].role, 'user');
  assert.deepEqual(rows[5].sections.map(section => section.kind), ['markdown', 'diff']);
});

test('chat shows image and file metadata and skips unsupported journal blocks', () => {
  const sections = chatSections({
    kind: 'message', blocks: [
      { type: 'image-ref', path: 'attachments/photo.png', alt: '示例图片' },
      { type: 'file_ref', path: 'attachments/log.txt' },
      { type: 'future-block', text: '新版内容' },
      { type: 'future-card', detail: 'plain JSON' },
      null
    ]
  });
  assert.deepEqual(sections.map(section => section.kind), ['attachment', 'attachment']);
  assert.equal(sections[0].summary, '示例图片');
  assert.equal(sections[1].summary, 'log.txt');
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

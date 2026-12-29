import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { settledTurnSeconds } from '../entry/src/main/ets/ui/models/ChatActions.ets';
import {
  CODE_HIGHLIGHT_MAX_CHARS,
  CODE_HIGHLIGHT_MAX_LINES,
  countCodeLines,
  highlightCode,
  normalizeCodeLanguage,
  shouldHighlightCode,
  syntaxColorName
} from '../entry/src/main/ets/ui/models/CodeHighlight.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('settled turn clocks use only valid host timing, including legacy lifecycle records and zero seconds', () => {
  const turn = { turnId: 't', state: 'completed', startedAt: 1000, requestedAt: 500, completedAt: 4799, durationMs: 8999 };
  for (const state of ['completed', 'interrupted']) {
    for (const legacy of [false, true]) {
      const seconds = (extra = {}) => {
        const record = { ...turn, state, ...extra };
        const body = legacy ? { kind: 'status', turnLifecycle: record } : { kind: 'turn', ...record };
        return settledTurnSeconds({ itemId: 'marker', body, observedAt: 999999 });
      };
      assert.equal(seconds(), 3);
      assert.equal(seconds({ completedAt: 1000 }), 0);
      assert.equal(seconds({ requestedAt: undefined, durationMs: 0 }), 0);
      assert.equal(seconds({ requestedAt: undefined, durationMs: undefined }), 3);
      for (const invalid of [undefined, null, -1, 0, NaN, Infinity, '1000']) {
        assert.equal(seconds({ startedAt: invalid }), undefined);
        assert.equal(seconds({ requestedAt: invalid }), 8);
        assert.equal(seconds({ completedAt: invalid }), 8);
      }
      for (const durationMs of [undefined, null, -1, NaN, Infinity, '1000']) {
        assert.equal(seconds({ requestedAt: undefined, durationMs }), 3);
        assert.equal(seconds({ completedAt: 999, durationMs }), undefined);
      }
      assert.equal(seconds({ completedAt: 999, durationMs: 599 }), 0);
      assert.equal(seconds({ completedAt: undefined, durationMs: undefined }), undefined);
    }
  }
  for (const state of ['running', 'pending', 'rejected', 'unverifiable', undefined]) {
    assert.equal(settledTurnSeconds({ body: { kind: 'turn', ...turn, state } }), undefined);
  }
  assert.equal(settledTurnSeconds({ body: { kind: 'turn', ...turn, outcome: 'rejected' } }), undefined);
  assert.equal(settledTurnSeconds({ body: { kind: 'message', role: 'user', ...turn, turnLifecycle: turn } }), undefined);
  assert.equal(settledTurnSeconds({ body: { kind: 'status', ...turn } }), undefined);
});

test('expanded working details count paired tools once since the latest user row, independent of group titles', () => {
  const pane = read('entry/src/main/ets/ui/ChatPane.ets');
  const method = pane.match(/^  private turnToolSummary\([^]*?^  }/m)[0];
  const js = ts.transpileModule('class Pane {\n' + method + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const ui = Function('localizedArgs', '$r', js + '\nreturn new Pane();')((key, n) => key + n, key => key);
  const tool = { sections: [{ kind: 'tool', toolType: 'tool-call' }, { kind: 'tool', toolType: 'tool-result' }] };
  ui.lastDisplayRows = [{ activities: [tool] }, { role: 'user' }, { role: 'assistant' }];
  assert.equal(ui.turnToolSummary(), '');
  ui.lastDisplayRows.push({ activities: [tool, tool, { sections: [{ kind: 'reasoning' }] }] });
  assert.equal(ui.turnToolSummary(), ' · app.string.agent22_mcp_tools2');
});

function kindsOf(result) {
  return new Set(result.tokens.map(token => token.kind));
}

function joinedText(result) {
  return result.tokens.map(token => token.text).join('');
}

test('CodeHighlight normalizes languages, maps all 9 syntax tokens, and preserves source verbatim', () => {
  assert.equal(normalizeCodeLanguage('ArkTS'), 'ts');
  assert.equal(normalizeCodeLanguage('ets'), 'ts');
  assert.equal(normalizeCodeLanguage('TypeScript'), 'ts');
  assert.equal(normalizeCodeLanguage('py'), 'python');
  assert.equal(normalizeCodeLanguage('JSONC'), 'json');
  assert.equal(normalizeCodeLanguage('pwsh'), 'bash');
  assert.equal(normalizeCodeLanguage('patch'), 'diff');
  assert.equal(normalizeCodeLanguage('SVG'), 'html');
  assert.equal(normalizeCodeLanguage('unknown-lang'), 'generic');

  for (const kind of ['comment', 'keyword', 'string', 'number', 'type', 'variable', 'function', 'tag', 'punct']) {
    assert.equal(syntaxColorName(kind), `orca_syntax_${kind}`);
  }
  assert.equal(syntaxColorName('plain'), 'orca_chat_ink');

  const tsCode = [
    '// ArkTS component',
    '@Component',
    'export struct Demo {',
    '  const count: number = 42;',
    '  const label = "hello";',
    '  run(count);',
    '}'
  ].join('\n');
  const tsRes = highlightCode(tsCode, 'arkts');
  assert.equal(tsRes.highlighted, true);
  assert.equal(joinedText(tsRes), tsCode);
  for (const kind of ['comment', 'keyword', 'type', 'number', 'string', 'function', 'punct']) {
    assert.ok(kindsOf(tsRes).has(kind), `TS missing token kind: ${kind}`);
  }

  const pyCode = [
    '# Python sample',
    '@dataclass',
    'def greet(name: str) -> int:',
    '    msg = f"hi {name}"',
    '    return 123'
  ].join('\n');
  const pyRes = highlightCode(pyCode, 'python');
  assert.equal(pyRes.highlighted, true);
  assert.equal(joinedText(pyRes), pyCode);
  for (const kind of ['comment', 'type', 'keyword', 'function', 'string', 'number']) {
    assert.ok(kindsOf(pyRes).has(kind), `Python missing token kind: ${kind}`);
  }

  const jsonCode = '{\n  "name": "OrcaNext",\n  "count": 3,\n  "ready": true\n}';
  const jsonRes = highlightCode(jsonCode, 'json');
  assert.equal(jsonRes.highlighted, true);
  assert.equal(joinedText(jsonRes), jsonCode);
  for (const kind of ['tag', 'string', 'number', 'keyword', 'punct']) {
    assert.ok(kindsOf(jsonRes).has(kind), `JSON missing token kind: ${kind}`);
  }

  const bashCode = '# run build\nexport MODE="debug"\ngit status --short && echo $MODE 42';
  const bashRes = highlightCode(bashCode, 'bash');
  assert.equal(bashRes.highlighted, true);
  assert.equal(joinedText(bashRes), bashCode);
  for (const kind of ['comment', 'keyword', 'string', 'type', 'variable', 'number']) {
    assert.ok(kindsOf(bashRes).has(kind), `Bash missing token kind: ${kind}`);
  }

  const diffCode = 'diff --git a/a.ts b/a.ts\n@@ -1,2 +1,2 @@\n-old\n+new\n ctx';
  const diffRes = highlightCode(diffCode, 'diff');
  assert.equal(diffRes.highlighted, true);
  assert.equal(joinedText(diffRes), diffCode);
  for (const kind of ['comment', 'function', 'keyword', 'tag', 'plain']) {
    assert.ok(kindsOf(diffRes).has(kind), `Diff missing token kind: ${kind}`);
  }

  const htmlCode = '<!-- banner -->\n<div class="card" data-id="1">Hello</div>';
  const htmlRes = highlightCode(htmlCode, 'html');
  assert.equal(htmlRes.highlighted, true);
  assert.equal(joinedText(htmlRes), htmlCode);
  for (const kind of ['comment', 'tag', 'variable', 'string', 'punct', 'plain']) {
    assert.ok(kindsOf(htmlRes).has(kind), `HTML missing token kind: ${kind}`);
  }
});

test('CodeHighlight safely falls back to plain text on oversized character count or line count', () => {
  assert.equal(countCodeLines(''), 0);
  assert.equal(countCodeLines('one'), 1);
  assert.equal(countCodeLines('a\nb\nc'), 3);

  const hugeChars = 'const a = 1; '.repeat(Math.ceil(CODE_HIGHLIGHT_MAX_CHARS / 10));
  assert.equal(shouldHighlightCode(hugeChars), false);
  const charFallback = highlightCode(hugeChars, 'ts');
  assert.equal(charFallback.highlighted, false);
  assert.equal(charFallback.tokens.length, 1);
  assert.equal(charFallback.tokens[0].kind, 'plain');
  assert.equal(charFallback.tokens[0].text, hugeChars);

  const tooManyLines = Array.from({ length: CODE_HIGHLIGHT_MAX_LINES + 5 }, (_, i) => `const x${i} = ${i};`).join('\n');
  assert.equal(shouldHighlightCode(tooManyLines), false);
  const lineFallback = highlightCode(tooManyLines, 'ts');
  assert.equal(lineFallback.highlighted, false);
  assert.equal(lineFallback.tokens.length, 1);
  assert.equal(lineFallback.tokens[0].kind, 'plain');
});

test('ChatMarkdown removes blue inline code, gray blockquote cards, blue bullets, and fixed 168vp tables', () => {
  const md = read('entry/src/main/ets/ui/ChatMarkdown.ets');

  // Editorial typography & ink
  assert.match(md, /CHAT_BODY/);
  assert.match(md, /CHAT_H1/);
  assert.match(md, /CHAT_H2/);
  assert.match(md, /CHAT_H3/);
  assert.match(md, /orca_chat_ink/);

  // No blue inline code or blue list bullets
  assert.doesNotMatch(md, /orca_code_ink/);
  assert.doesNotMatch(md, /orca_code_surface/);
  assert.doesNotMatch(md, /orca_accent/);
  assert.match(md, /@Prop isDocumentPreview: boolean = false;/);
  assert.match(md, /orca_code_inline_surface/);

  // Blockquote uses neutral 3vp rule without gray card background
  assert.match(md, /padding\(\{ left: 14, right: 0, top: 2, bottom: 2 \}\)/);
  assert.match(md, /width: \{ left: 3 \}, color: \$r\('app\.color\.orca_markdown_rule'\)/);
  assert.doesNotMatch(md, /orca_raised/);

  // Borderless adaptive table (no 168vp fixed width, no outer border)
  assert.doesNotMatch(md, /TABLE_CELL_WIDTH/);
  assert.doesNotMatch(md, /168/);
  assert.match(md, /computeTableColumnWidths/);
  assert.match(md, /right: last \? 0 : 20/);
  assert.match(md, /orca_markdown_rule/);
  assert.match(md, /orca_border_subtle/);

  // Upgraded code block with syntax highlight, wrap toggle, RADIUS.surface, no header divider
  assert.match(md, /highlightCode\(/);
  assert.match(md, /orca_code_block_surface/);
  assert.match(md, /RADIUS\.surface/);
  assert.match(md, /wrapLines/);
  assert.match(md, /orca_syntax_keyword/);
});

test('ChatMessage and ChatPane fix user bubble symmetry, inline turn status, and subtask HarnessIcon pill', () => {
  const msg = read('entry/src/main/ets/ui/ChatMessage.ets');
  assert.match(msg, /\.width\('85%'\)\.alignItems\(HorizontalAlign\.End\)/);
  assert.equal(msg.match(/85%/g).length, 1);
  assert.match(msg, /\.constraintSize\(\{ maxWidth: '100%' \}\)\s*\.padding\(\{ left: 14, right: 14, top: 10, bottom: 10 \}\)/);
  assert.match(msg, /\{ left: 14, right: 14, top: 10, bottom: 10 \}/);
  assert.doesNotMatch(msg, /top: 10, bottom: 2/);
  assert.match(msg, /RADIUS\.bubble/);
  assert.match(msg, /orca_chat_user_surface/);
  assert.match(msg, /orca_chat_user_border/);
  assert.doesNotMatch(msg, /backgroundColor\(\$r\('app\.color\.orca_chat_composer'\)\)/);
  const actions = msg.slice(msg.indexOf('userActionsBar() {'), msg.indexOf('message() {'));
  assert.match(actions, /rectangle_on_rectangle[^]*?copyChatText\(this.getUIContext\(\), this.row.value.copyText \?\? ''/);
  assert.match(actions, /agent22_rewind_action/);
  const markdown = read('entry/src/main/ets/ui/ChatMarkdown.ets');
  assert.match(markdown, /if \(!this\.compactWidth && index === this\.firstContent && this\.messageCopy\.trim\(\)\)/);

  const pane = read('entry/src/main/ets/ui/ChatPane.ets');
  // turnElapsedBar moved inside transcript tail ListItem (not pinned at top above Stack)
  const buildBody = pane.slice(pane.indexOf('  build() {'));
  const beforeStack = buildBody.slice(0, buildBody.indexOf('Stack({ alignContent: Alignment.BottomEnd })'));
  assert.doesNotMatch(beforeStack, /this\.turnElapsedBar\(\)/);
  const transcriptBody = pane.slice(pane.indexOf('  transcript() {'), pane.indexOf('  @Builder\n  turnElapsedBar()'));
  assert.match(transcriptBody, /this\.turnElapsedBar\(\)/);
  assert.match(pane, /WorkingSpinnerRing\(\{ ringSize: 14, paused: !this\.active \}\)/);

  // A 44 vp minimum hit area uses a 22 vp radius after the material border.
  const subtasksBody = pane.slice(pane.indexOf('  runningSubtasksBar() {'), pane.indexOf('  build() {'));
  assert.match(subtasksBody, /HarnessIcon\(\{/);
  assert.match(subtasksBody, /TABULAR_NUMS_FEATURE/);
  assert.match(subtasksBody, /\.borderRadius\(22\)\.clip\(true\)/);
});

test('ChatComposer and ChatRichInput align to 38px controls, 56vp pill, shield icon, Motion, and MESSAGE_INPUT', () => {
  const composer = read('entry/src/main/ets/ui/ChatComposer.ets');
  assert.match(composer, /COMPOSER_BUTTON_SIZE: number = 38/);
  assert.match(composer, /COMPOSER_PILL_PADDING: number = 8/);
  assert.match(composer, /COMPOSER_IDLE_HEIGHT: number = 56/);
  assert.match(composer, /app\.media\.ui_shield_alert/);
  assert.doesNotMatch(composer, /sys\.symbol\.lock/);
  assert.match(composer, /this\.getUIContext\(\)\.animateTo\(/);
  assert.match(composer, /resolveMotionDuration\(SEGMENT_MS, this\.reducedEffects\)/);

  const input = read('entry/src/main/ets/ui/ChatRichInput.ets');
  assert.match(input, /MESSAGE_INPUT/);
  assert.match(input, /top: 8, bottom: 8/);
  assert.doesNotMatch(input, /top: 10, bottom: 6/);
});

test('ChatPromptCard and BotItemsPage align with AnswerCard, drop Text("?"), add inline Other reply and overflow menu', () => {
  const prompt = read('entry/src/main/ets/ui/ChatPromptCard.ets');
  assert.match(prompt, /orca_answer_surface/);
  assert.match(prompt, /orca_answer_border/);
  assert.match(prompt, /orca_answer_row/);
  assert.match(prompt, /orca_answer_destructive/);
  assert.match(prompt, /orca_create_action/);
  assert.match(prompt, /canSideBySide\(/);

  const items = read('entry/src/main/ets/ui/BotItemsPage.ets');
  assert.doesNotMatch(items, /Text\('\?'\)/);
  assert.match(items, /app\.media\.ui_help_circle/);
  assert.match(items, /orca_status_question/);
  assert.match(items, /orca_answer_surface/);
  assert.match(items, /orca_answer_border/);
  assert.match(items, /orca_answer_row/);
  assert.match(items, /orca_answer_destructive/);
  assert.match(items, /inlineReplyUid/);
  assert.match(items, /submitInlineReply\(/);
  assert.match(items, /toggleInlineReply\(/);
  assert.match(items, /itemsOverflowMenu\(/);
});

test('Batch 2 modified files obey API 13 compatibility and never call bare animateTo', () => {
  const files = [
    'entry/src/main/ets/ui/ChatMarkdown.ets',
    'entry/src/main/ets/ui/models/CodeHighlight.ets',
    'entry/src/main/ets/ui/ChatMessage.ets',
    'entry/src/main/ets/ui/ChatPane.ets',
    'entry/src/main/ets/ui/ChatComposer.ets',
    'entry/src/main/ets/ui/ChatRichInput.ets',
    'entry/src/main/ets/ui/BotItemsPage.ets',
    'entry/src/main/ets/ui/ChatPromptCard.ets'
  ];
  for (const file of files) {
    const code = read(file);
    assert.doesNotMatch(code, /(?<![.\w])animateTo\s*\(/, `bare animateTo in ${file}`);
    assert.doesNotMatch(code, /systemMaterial/, file);
    assert.doesNotMatch(code, /inactiveColor\s*:/, file);
    assert.doesNotMatch(code, /BlurStyleActivePolicy/, file);
  }
});

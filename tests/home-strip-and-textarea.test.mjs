import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const K = ts.SyntaxKind;
const controlHeads = new Set([K.IfKeyword, K.WhileKeyword, K.ForKeyword, K.WithKeyword]);
const expressionEnds = new Set([
  K.Identifier, K.StringLiteral, K.NumericLiteral, K.BigIntLiteral, K.RegularExpressionLiteral,
  K.NoSubstitutionTemplateLiteral, K.TemplateTail, K.ThisKeyword, K.TrueKeyword, K.FalseKeyword,
  K.NullKeyword, K.PlusPlusToken, K.MinusMinusToken, K.CloseParenToken, K.CloseBracketToken, K.CloseBraceToken
]);

function tokenize(text) {
  const scanner = ts.createScanner(ts.ScriptTarget.Latest, true, ts.LanguageVariant.Standard, text);
  const tokens = [];
  const templates = [];
  const parens = [];
  let previous;
  let canDivide = false;
  let depth = 0;
  for (let kind = scanner.scan(); kind !== K.EndOfFileToken; kind = scanner.scan()) {
    if ((kind === K.SlashToken || kind === K.SlashEqualsToken) && !canDivide) {
      kind = scanner.tryScan(() => {
        const regex = scanner.reScanSlashToken();
        return !scanner.isUnterminated() && regex;
      }) || kind;
    }
    if (kind === K.TemplateHead) templates.push(depth);
    if (kind === K.OpenBraceToken) depth++;
    if (kind === K.CloseBraceToken) {
      if (templates.at(-1) === depth) {
        kind = scanner.reScanTemplateToken(false);
        if (kind === K.TemplateTail) templates.pop();
      } else {
        depth--;
      }
    }
    if (kind === K.OpenParenToken) parens.push(previous);
    const afterControl = kind === K.CloseParenToken && controlHeads.has(parens.pop());
    const memberOrType = previous === K.DotToken || previous === K.QuestionDotToken || previous === K.AsKeyword;
    canDivide = !afterControl && (expressionEnds.has(kind) || memberOrType);
    previous = kind;
    if (!templates.length) tokens.push({ text: scanner.getTokenText(), pos: scanner.getTokenStart() });
  }
  return tokens;
}

const closers = new Map([['(', ')'], ['{', '}'], ['[', ']']]);

function afterGroup(tokens, start, location) {
  const stack = [];
  for (let i = start; i < tokens.length; i++) {
    const { text } = tokens[i];
    if (closers.has(text)) {
      stack.push(closers.get(text));
    } else if (text === ')' || text === '}' || text === ']') {
      assert.equal(text, stack.pop(), location + ': mismatched delimiter');
      if (!stack.length) return i + 1;
    }
  }
  assert.fail(location + ': unclosed ' + tokens[start].text);
}

function scan(text, file = 'sample.ets', component = 'TextArea') {
  const tokens = tokenize(text);
  const source = { text };
  const results = [];
  for (let i = 0; i < tokens.length; i++) {
    const { text: name, pos } = tokens[i];
    if (name !== component || tokens[i + 1]?.text !== '(' ||
        tokens[i - 1]?.text === '.' || tokens[i - 1]?.text === '?.') continue;
    const line = ts.getLineAndCharacterOfPosition(source, pos).line + 1;
    const location = `${file}:${line}: ${name}`;
    let next = afterGroup(tokens, i + 1, location);
    if (tokens[next]?.text === '{') next = afterGroup(tokens, next, location);
    const bars = [];
    while (tokens[next]?.text === '.') {
      const modifier = tokens[next + 1]?.text;
      const open = next + 2;
      assert.equal(tokens[open]?.text, '(', location + ': cannot parse .' + modifier);
      next = afterGroup(tokens, open, location);
      if (modifier === 'barState') {
        bars.push(tokens.slice(open + 1, next - 1).map(t => t.text));
      }
    }
    assert.notEqual(tokens[next]?.text, '?.', location + ': optional modifier chain');
    const valid = bars.length === 1 && bars[0].length === 3 && bars[0].join('') === 'BarState.Off';
    const error = valid ? null : `${location} needs exactly one .barState(BarState.Off) on its own chain, ` +
      (bars.length ? 'found ' + bars.map(args => `.barState(${args.join('')})`).join(', ') : 'found none');
    results.push({ name, line, error });
  }
  return results;
}

const exempt = new Set(['ChatPane.ets', 'BotItemsPage.ets']);

test('every non-exempt ArkUI TextArea hides its own scrollbar once', t => {
  const root = fileURLToPath(new URL('../entry/src/main/ets/', import.meta.url));
  const files = readdirSync(root, { recursive: true }).filter(file => file.endsWith('.ets')).sort();
  const counts = { enforced: 0, exempt: 0 };
  const errors = [];
  for (const file of files) {
    const path = file.replaceAll('\\', '/');
    const base = path.split('/').at(-1);
    const results = scan(readFileSync(join(root, file), 'utf8'), 'entry/src/main/ets/' + path);
    for (const { error } of results) {
      if (exempt.has(base)) {
        counts.exempt++;
      } else {
        counts.enforced++;
        if (error) errors.push(error);
      }
    }
  }
  t.diagnostic(`${files.length} ETS files, ${counts.enforced} enforced TextArea, ${counts.exempt} cross-track TextArea`);
  assert.ok(counts.enforced >= 8, 'expected the standalone TextArea surfaces');
  assert.equal(errors.length, 0, errors.join('\n'));
});

test('the chat composer RichEditor hides its own scrollbar', () => {
  const file = 'ui/ChatRichInput.ets';
  const source = readFileSync(new URL('../entry/src/main/ets/' + file, import.meta.url), 'utf8');
  const editors = scan(source, file, 'RichEditor');
  assert.equal(editors.length, 1);
  assert.equal(editors[0].error, null);
});

test('scanner balances nested TextArea arguments and rejects missing, duplicate or visible barState', () => {
  const [valid] = scan(`TextArea({ text: f(({ a: ')' })), controller: this.input })
    .id('x').barState(
      BarState /* comment */ . Off
    ).height(48)`);
  assert.equal(valid.error, null);
  for (const value of ['BarState.On', 'BarState.Auto', 'this.state', 'flag ? BarState.Off : BarState.On',
    'BarState.Off, other', '']) {
    assert.ok(scan(`TextArea({ text: '' }).barState(${value})`)[0].error, value);
  }
  assert.ok(scan('TextArea({ text: \'\' }).barState(BarState.Off).barState(BarState.Auto)')[0].error);
  assert.ok(scan('TextArea({ text: \'\' })')[0].error);
  assert.deepEqual(scan('// TextArea({ text: \'\' })\nconst s = "TextArea({})";').map(r => r.line), []);
});

test('home strip Bot cells never clip their labels at the rounded bottom corner', () => {
  const strip = readFileSync(new URL('../entry/src/main/ets/ui/HomeBotStrip.ets', import.meta.url), 'utf8');
  const cell = strip.slice(strip.indexOf('struct StripButton'), strip.indexOf('export struct HomeBotStrip'));
  assert.doesNotMatch(cell, /\.borderRadius\(RADIUS\.surface\)\.clip\(true\)/);
  assert.match(cell, /Text\(this\.item\.value\.name\)[\s\S]*?\.width\('100%'\)/);
  assert.match(strip, /\.width\(this\.cellWidth\)\.padding\(\{ left: 4, right: 4 \}\)\.borderRadius\(RADIUS\.surface\)/);
  assert.match(strip, /\.width\('100%'\)\.height\(this\.withSource \? 'calc\(69vp \+ 30fp\)' : 'calc\(69vp \+ 16fp\)'\)/);
});

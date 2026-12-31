import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';
import { tokenize, afterGroup } from './arkui-scanner.mjs';

function scan(text, file = 'sample.ets') {
  const tokens = tokenize(text);
  const source = { text };
  const results = [];
  // Visit every call, including those nested in a subtree or a modifier callback.
  for (let i = 0; i < tokens.length; i++) {
    const { text: name, pos } = tokens[i];
    if ((name !== 'Scroll' && name !== 'List') || tokens[i + 1]?.text !== '(' ||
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
      if (modifier === 'scrollBar') {
        bars.push(tokens.slice(open + 1, next - 1).map(t => t.text));
      }
    }
    assert.notEqual(tokens[next]?.text, '?.', location + ': optional modifier chain');
    const valid = bars.length === 1 && bars[0].length === 3 && bars[0].join('') === 'BarState.Off';
    const error = valid ? null : `${location} needs exactly one .scrollBar(BarState.Off) on its own chain, ` +
      (bars.length ? 'found ' + bars.map(args => `.scrollBar(${args.join('')})`).join(', ') : 'found none');
    results.push({ name, line, error });
  }
  return results;
}

test('every ArkUI Scroll and List explicitly hides its own scrollbar once', t => {
  const root = fileURLToPath(new URL('../entry/src/main/ets/', import.meta.url));
  const files = readdirSync(root, { recursive: true }).filter(file => file.endsWith('.ets')).sort();
  const counts = { Scroll: 0, List: 0 };
  const errors = [];
  for (const file of files) {
    const path = file.replaceAll('\\', '/');
    const results = scan(readFileSync(join(root, file), 'utf8'), 'entry/src/main/ets/' + path);
    for (const { name, error } of results) {
      counts[name]++;
      if (error) errors.push(error);
    }
  }
  const total = counts.Scroll + counts.List;
  const off = total - errors.length;
  t.diagnostic(`${files.length} ETS files, ${counts.Scroll} Scroll, ${counts.List} List, ${off}/${total} Off`);
  assert.ok(counts.Scroll && counts.List, 'expected both kinds of ArkUI component');
  assert.equal(errors.length, 0, errors.join('\n'));
});

test('children, parents, callbacks and adjacent components cannot supply a missing modifier', () => {
  const results = scan(`Scroll() {
    List() {}.scrollBar(BarState.Off)
  }.onClick(() => this.other.scrollBar(BarState.Off))
  List() { Scroll() {} }.scrollBar(BarState.Off)
  Scroll() {} List() {}.scrollBar(BarState.Off)`, 'ui/Example.ets');
  assert.deepEqual(results.map(r => [r.name, r.line, !r.error]), [
    ['Scroll', 1, false], ['List', 2, true], ['List', 4, true],
    ['Scroll', 4, false], ['Scroll', 5, false], ['List', 5, true]
  ]);
  assert.match(results[0].error, /^ui\/Example\.ets:1: Scroll .*found none/);
});

test('balances multiline arguments, nested objects and callbacks before continuing the chain', () => {
  const [result] = scan(`List({ scroller: choose(items[0], () => ({ key: ')' })) }) {
    ForEach(items, item => { ListItem() { Text(item) } })
  }
  .onWillScroll(() => { return { offsetRemain: f([1, 2]) } })
  // The modifier may span several lines.
  .scrollBar(
    BarState /* comment */ . Off
  ).width('100%')`);
  assert.equal(result.error, null);
});

test('ignores pseudo-code and delimiters in comments, strings, templates and regex literals', () => {
  const results = scan([
    '// Scroll() {}',
    '/* List() {} */ const s = "Scroll() { }";',
    "const msg = 'List() { }';",
    'const tpl = `Scroll() { ${fn({ a: `List() ${x}` })} ${/}/.test(s)} }`;',
    'const pattern = /Scroll() { [}/] List()/g;',
    'Scroll() { Text(width / 2) }.onClick(() => /List() [}]/.test(s))',
    '  /* .scrollBar(BarState.On) */ .scrollBar(BarState.Off)'
  ].join('\n'));
  assert.deepEqual(results, [{ name: 'Scroll', line: 6, error: null }]);
});

test('distinguishes a regex after a condition from division before a real component', () => {
  const results = scan(`if (ready()) /List() {}/.test(text);
    const half = this.default / 2; Scroll() {}
    const ratio = width as number / 2; List() {}.scrollBar(BarState.Off)`);
  assert.deepEqual(results.map(r => [r.name, r.line, !r.error]), [['Scroll', 2, false], ['List', 3, true]]);
});

test('rejects dynamic, visible and duplicate states even when a later call overrides them', () => {
  for (const value of ['BarState.On', 'BarState.Auto', 'this.state', 'flag ? BarState.Off : BarState.On',
    'BarState.Off, other', '']) {
    assert.ok(scan(`List() {}.scrollBar(${value})`)[0].error, value);
  }
  for (const state of ['Off', 'Auto', 'On']) {
    const chain = `.scrollBar(BarState.${state}).width(100).scrollBar(BarState.Off)`;
    assert.ok(scan('Scroll() {}' + chain)[0].error, chain);
  }
  assert.ok(scan('Scroll() {}.scrollBar(BarState.Off).scrollBar(BarState.Auto)')[0].error);
});

test('reports unbalanced groups and unsupported modifier chains at the call site', () => {
  for (const code of ['List({ a: [1) }', 'List() { Text(1)', 'List() {}.width(', 'List() {}.scrollBar',
    'List() {}.scrollBar(BarState.Off)?.scrollBar(BarState.On)']) {
    assert.throws(() => scan('\n' + code), /sample\.ets:2: List/);
  }
});

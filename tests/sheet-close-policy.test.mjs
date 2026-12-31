import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';
import { tokenize, afterGroup } from './arkui-scanner.mjs';

const root = fileURLToPath(new URL('../entry/src/main/ets/', import.meta.url));
const read = file => readFileSync(join(root, file + '.ets'), 'utf8');
const parse = source => ts.createSourceFile('sheet.ts', source, ts.ScriptTarget.Latest, true);
const K = ts.SyntaxKind;

// ArkUI builders aren't TypeScript statements. Only parse isolated calls, constants and factory bodies.
function resolver(source, tokens, location) {
  const cache = new Map();
  function lookup(name, factory) {
    const key = (factory ? 'fn:' : 'const:') + name;
    if (cache.has(key)) return cache.get(key);
    const matches = [];
    for (let i = 1; i < tokens.length; i++) {
      if (tokens[i].text !== name) continue;
      if (tokens[i - 1].text === 'const') {
        let j = i + 1;
        while (j < tokens.length && ![';', '}'].includes(tokens[j].text)) {
          if (['(', '[', '{'].includes(tokens[j].text)) j = afterGroup(tokens, j, location);
          else j++;
        }
        const stmt = parse(source.slice(tokens[i - 1].pos, tokens[j]?.pos)).statements[0];
        const init = stmt?.declarationList?.declarations[0]?.initializer;
        if (init) matches.push(factory && ts.isArrowFunction(init) ? init.body : init);
      } else if (factory && tokens[i + 1]?.text === '(' && !['.', '?.'].includes(tokens[i - 1].text)) {
        let j = afterGroup(tokens, i + 1, location);
        if (tokens[j]?.text === ':') j += 2; // Simple annotated returns, e.g. : SheetOptions
        if (tokens[j]?.text !== '{') continue;
        const end = afterGroup(tokens, j, location);
        const body = source.slice(tokens[j].pos, tokens[end - 1].pos + 1);
        matches.push(parse('function factory() ' + body).statements[0].body);
      }
    }
    // Ambiguous or external declarations require explicit options at the call site.
    const value = matches.length === 1 ? matches[0] : undefined;
    cache.set(key, value);
    return value;
  }

  function all(node, predicate, depth = 0) {
    if (!node || depth > 16) return false;
    const check = expr => all(expr, predicate, depth + 1);
    if (ts.isParenthesizedExpression(node) || ts.isAsExpression(node) || ts.isSatisfiesExpression(node)) {
      return check(node.expression);
    }
    if (ts.isConditionalExpression(node)) return check(node.whenTrue) && check(node.whenFalse);
    if (ts.isIdentifier(node)) return check(lookup(node.text, false));
    if (ts.isCallExpression(node)) {
      const fn = node.expression.getText();
      if (['$r', 'localized', 't'].includes(fn)) return predicate(node);
      if (!/^(this\.)?\w+$/.test(fn)) return false;
      const body = lookup(fn.replace(/^this\./, ''), true);
      if (!body) return false;
      if (!ts.isBlock(body)) return check(body);
      // Ignore returns in callbacks. Fail closed for fallthrough and unsupported control flow.
      function returns(stmt) {
        if (ts.isReturnStatement(stmt)) return check(stmt.expression);
        if (ts.isIfStatement(stmt)) {
          return returns(stmt.thenStatement) && (!stmt.elseStatement || returns(stmt.elseStatement));
        }
        if (ts.isBlock(stmt)) {
          const last = stmt.statements.at(-1);
          return !!last && (ts.isReturnStatement(last) || (ts.isIfStatement(last) && !!last.elseStatement)) &&
            stmt.statements.every(s => ts.isVariableStatement(s) || returns(s));
        }
        return false;
      }
      return returns(body);
    }
    return predicate(node);
  }

  function field(obj, key) {
    if (!ts.isObjectLiteralExpression(obj) ||
        obj.properties.some(p => ts.isSpreadAssignment(p) || ts.isComputedPropertyName(p.name))) return;
    const fields = obj.properties.filter(p => p.name.text === key);
    if (fields.length === 1) return ts.isShorthandPropertyAssignment(fields[0]) ? fields[0].name : fields[0].initializer;
  }

  function trimmed(node) {
    if (ts.isParenthesizedExpression(node)) return trimmed(node.expression);
    if (ts.isConditionalExpression(node)) return trimmed(node.whenTrue) && trimmed(node.whenFalse);
    if (ts.isStringLiteralLike(node)) return node.text === node.text.trim();
    return ts.isCallExpression(node) && ts.isPropertyAccessExpression(node.expression) &&
      node.expression.name.text === 'trim' && !node.arguments.length;
  }

  function nonempty(node, depth = 0) {
    if (depth > 16) return false;
    return all(node, n => {
      if (ts.isStringLiteralLike(n)) return !!n.text.trim();
      if (ts.isCallExpression(n)) {
        const fn = n.expression.getText();
        if (fn === '$r') return /^['"]app\.string\.\w+['"]$/.test(n.arguments[0]?.getText() ?? '');
        if (fn === 'localized') return nonempty(n.arguments[0], depth + 1);
        if (fn === 't') return nonempty(n.arguments[1], depth + 1);
      }
      // A nullish fallback alone still permits ''. Require a trimmed dynamic label or a known title.
      return ts.isBinaryExpression(n) && n.operatorToken.kind === K.BarBarToken &&
        trimmed(n.left) && nonempty(n.right, depth + 1);
    });
  }
  return options => all(options, obj =>
    all(field(obj, 'showClose'), close => close.kind === K.FalseKeyword) ||
    all(field(obj, 'title'), title => nonempty(field(title, 'title'))));
}

function scan(source, file = 'example.ets') {
  const tokens = tokenize(source);
  const results = [];
  const valid = resolver(source, tokens, file);
  for (let i = 0; i < tokens.length; i++) {
    const { text: name, pos } = tokens[i];
    if (name !== 'bindSheet' && name !== 'openBindSheet') continue;
    if (name === 'bindSheet' && !['.', '?.'].includes(tokens[i - 1]?.text)) continue;
    const line = ts.getLineAndCharacterOfPosition({ text: source }, pos).line + 1;
    const location = file + ':' + line + ' ' + name;
    let open = i + 1;
    if (tokens[open]?.text === '<') {
      while (open < tokens.length && tokens[open].text !== '(') open++;
    }
    if (tokens[open]?.text === '?.') open++;
    if (tokens[open]?.text !== '(') continue;
    const end = afterGroup(tokens, open, location);
    const call = parse('sheet' + source.slice(tokens[open].pos, tokens[end - 1].pos + 1));
    const options = call.statements[0].expression.arguments[name === 'bindSheet' ? 2 : 1];
    const ok = !call.parseDiagnostics.length && valid(options);
    results.push({ location, ok });
  }
  return results;
}

test('every sheet with a possible system close button has a nonempty system title', t => {
  const results = readdirSync(root, { recursive: true }).filter(f => /\.(ets|ts|js)$/.test(f))
    .flatMap(f => scan(readFileSync(join(root, f), 'utf8'), f));
  assert.ok(results.length);
  t.diagnostic(results.length + ' sheet calls inspected');
  assert.deepEqual(results.filter(r => !r.ok).map(r => r.location), []);
});

const states = source => scan(source).map(r => r.ok);
const sheet = options => 'target.bindSheet(open, content(), ' + options + ')';

test('the title belongs to this call, not a sibling or a callback', () => {
  assert.deepEqual(states(`
    // .bindSheet(a, b)
    const str = "ui.openBindSheet(x)";
    const tpl = \`a.bindSheet(b, c) \${foo()}\`;
    if (ok) /a.bindSheet(x)/.test(s);
    /* example.bindSheet(x) */
    target.bindSheet(open, content(), { onDisappear: () => ({ title: {title:'bad'} }) })
      .bindSheet(other, build(), {showClose: false})
      .bindSheet(third, build(), {showClose: true, title: {title:'third'}})
  `), [false, true, true]);
  assert.deepEqual(states('ctx.openBindSheet(c); ctx.openBindSheet<T>(c, {showClose:false}, id)'), [false, true]);
});

test('default close, uncertain visibility, empty or unresolved titles are unsafe', () => {
  for (const options of ['{}', '{showClose: this.visible}', '{showClose: flag ? true : false}',
    "{title:{title:'  '}}", '{title:{title:this.name}}', "{title:{title:this.name ?? 'fallback'}}",
    "{title:{title:ok ? 'info' : ''}}", "{title:{mainTitle:'bad'}}", 'this.unknown()',
    "{title:{title:'ok'}, ...other}", "{showClose:false, showClose:true}"]) {
    assert.deepEqual(states(sheet(options)), [false], options);
  }
  assert.deepEqual(states(sheet("{title:{title: this.name.trim() || 'fallback'}}")), [true]);
});

test('all factory returns and options branches are checked, including omitted showClose', () => {
  const code = `class Page {
    private options(n: number): SheetOptions {
      if (n) return { title: { title: 'info' } };
      return { onDisappear: () => { return {showClose:false}; } };
    }
    build() { target.bindSheet(x, y(), this.options(0)); }
  }`;
  assert.deepEqual(states(code), [false]);
  assert.deepEqual(states(code.replace('return { onDisappear', 'return { showClose:false, onDisappear')), [true]);
  const prefix = "const a = {showClose:false}; const b = {title:{title:'ok'}}; ";
  assert.deepEqual(states(prefix + sheet('flag ? a : b')), [true]);
  assert.deepEqual(states(prefix + sheet('flag ? a : {}')), [false]);
  assert.deepEqual(states('const opts = () => ({showClose:false}); ui.openBindSheet(c, opts())'), [true]);
  assert.deepEqual(states("const title = {title:'info'}; " + sheet('{title}')), [true]);
  assert.deepEqual(states("const title = {title:dynamic}; " + sheet('{title}')), [false]);
  assert.deepEqual(states('const opts = () => flag ? {} : {showClose:false}; ui.openBindSheet(c, opts())'), [false]);
});

test('diagnostics and workspace filters delegate titles while embedded diagnostics keep their heading', () => {
  const index = read('pages/Index'), diag = read('ui/ConnectionDiagnosticsSheet');
  assert.match(index, /diagnosticsContent\(\), \{\s*title: .*aux_diagnostics_title[^]*?showClose: true[^]*?pairAfterDiagnostics/);
  assert.match(index, /ConnectionDiagnosticsSheet\(\{[^}]*hostProvidesTitle: true/);
  assert.match(diag, /hostProvidesTitle: boolean = false/);
  assert.match(diag, /if \(!this.hostProvidesTitle\) \{\s*Text\(.*aux_diagnostics_title/);
  assert.match(diag, /if \(this.host\) \{\s*IconButton\(\{[^]*?aux_copy_diagnostics[^]*?this.details\(\)[^]*?Scroll\(\)/);
  const filters = read('ui/WorkspaceListPage');
  assert.match(filters, /filtersSheet\(\), \{\s*title: .*projectPickerOpen.*ws_search_projects.*ws_filter_title/);
  assert.doesNotMatch(filters, /\bText\(.*ws_(filter_title|search_projects)/);
  assert.match(filters, /ws_back_filters[^]*?this.projectPickerOpen = false/);
});

test('creation, retry, consent and new tabs each keep one set of top controls', () => {
  const home = read('ui/HomePage');
  assert.match(home, /this.createBotSheet\(\), \{\s*height: [^,]+, showClose: false/);
  assert.match(home, /this.startSheet\(\), \{\s*title: .*home_start[^]*?showClose: true[^]*?onDisappear:[^]*?this.creatingBot = true/);
  assert.match(read('ui/AutomationsPage'), /Button\(this.pendingCreate .*action_retry[^]*?accessibilityText\(.*auto_retry_original/);
  assert.match(read('pages/Index'), /topSafeArea: Math.max\(this.metrics.top, this.metrics.desktopTitle\?\.height/);
  assert.match(read('ui/PrivacyConsentPage'), /top: Math.max\(32, this.topSafeArea\)/);
  const tabs = read('ui/NewTabSheet');
  assert.doesNotMatch(tabs, /app.string.action_close/);
  assert.match(tabs, /this.onClose\(\)/);
});

test('only matching single-item labels are suppressed, never gallery metadata or HD controls', () => {
  const media = read('ui/ChatMediaSheet');
  const method = media.match(/private showMediaTitle\(\): boolean \{([^]*?)\n  }/)[1];
  const show = Function(method);
  const view = { hostTitle: 'a', mediaTitle: () => 'a' };
  assert.equal(show.call(view), false);
  assert.equal(show.call({ ...view, hostTitle: '' }), true);
  assert.equal(show.call({ ...view, gallery: { images: [1, 2] } }), true);
  assert.match(media, /this.showMediaTitle\(\) \|\| \(this.preview && !this.picture\)[^]*?this.loadFullImage\(\)/);
  for (const file of ['ChatPane', 'BotItemsPage', 'ChatMediaSheet']) {
    assert.match(read('ui/' + file), /ChatMediaSheet\(\{[^}]*hostTitle: this\.(mediaSheetTitle|previewTitle)\(\)/);
  }
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const header = readFileSync(new URL('../entry/src/main/ets/ui/DetailHeader.ets', import.meta.url), 'utf8')
  .replace(/\r\n/g, '\n');

const builderStart = header.indexOf('@Builder\n  tabCountButton()');
const builderEnd = header.indexOf('@Builder\n  workspaceInfo()', builderStart);
assert.notEqual(builderStart, -1, 'missing parameterless tabCountButton builder');
assert.notEqual(builderEnd, -1, 'missing workspaceInfo builder boundary');
const builder = header.slice(builderStart, builderEnd);

function captured(pattern, name) {
  const match = builder.match(pattern);
  assert.ok(match, 'missing direct tabAction expression: ' + name);
  return match[1];
}

const textExpr = captured(/Text\((this\.tabAction\?\.badgeText \?\? '')\)/, 'badge text');
const fontExpr = captured(/\.fontSize\((this\.tabAction\?\.badgeText === '99\+' \? 10 : 11)\)/, 'font size');
const spacingExpr = captured(/\.letterSpacing\((this\.tabAction\?\.badgeText === '99\+' \? -0\.3 : 0)\)/, 'letter spacing');
const a11yExpr = captured(/\.accessibilityText\((this\.tabAction\?\.label \?\? '')\)/, 'accessibility label');
const enabledExpr = captured(/\.enabled\((this\.tabAction\?\.enabled !== false)\)/, 'enabled');
const opacityExpr = captured(/\.opacity\((this\.tabAction\?\.enabled === false \? DISABLED_OPACITY : 1)\)/, 'opacity');
const clickBody = captured(/\.onClick\(\(\) => \{([\s\S]*?)\}\)\n  \}/, 'click handler');

const DISABLED_OPACITY = 0.4;

function evaluate(expr, ctx) {
  const fn = Function('DISABLED_OPACITY', 'return function () { return (' + expr + '); };')(DISABLED_OPACITY);
  return fn.call(ctx);
}

function click(headerInstance) {
  Function('return function () {' + clickBody + '; };')().call(headerInstance);
}

function render(headerInstance) {
  return {
    text: evaluate(textExpr, headerInstance),
    fontSize: evaluate(fontExpr, headerInstance),
    letterSpacing: evaluate(spacingExpr, headerInstance),
    accessibilityText: evaluate(a11yExpr, headerInstance),
    enabled: evaluate(enabledExpr, headerInstance),
    opacity: evaluate(opacityExpr, headerInstance)
  };
}

test('tabCountButton is parameterless, never receives tabAction by value and stays bound in build()', () => {
  assert.match(header, /@Builder\n  tabCountButton\(\) \{/);
  assert.doesNotMatch(builder, /\bitem\b|quickActionButton/);
  assert.match(header, /if \(this\.tabAction\) \{\s+this\.tabCountButton\(\)\s+\}/);
  assert.doesNotMatch(header, /quickActionButton\(this\.tabAction\)/);
  assert.doesNotMatch(header, /quickActionButton\(this\.quickActions\[0\]\)/);
  assert.match(header, /ForEach\(this\.quickActions\.slice\(0, 1\)[\s\S]*?\(item\.badgeCount \?\? 0\)/);
  assert.match(builder, /\.width\(44\)\.height\(44\)/);
  assert.match(builder, /\.constraintSize\(\{ minWidth: 22 \}\)\.height\(22\)\.padding\(\{ left: 3, right: 3 \}\)/);
  assert.match(builder, /\.border\(\{ width: 2, color: \$r\('app\.color\.orca_ink'\) \}\)/);
});

test('one DetailHeader instance rerenders Bot, agent and 99+ tab counts directly from this.tabAction', () => {
  const headerInstance = { tabAction: undefined };
  const calls = [];
  const assign = (badgeText, label, tag, enabled = true) => {
    headerInstance.tabAction = {
      label,
      badgeText,
      enabled,
      action: () => calls.push(tag)
    };
  };

  assign('1', '1 tab', 'bot-1');
  let view = render(headerInstance);
  assert.deepEqual(view, { text: '1', fontSize: 11, letterSpacing: 0, accessibilityText: '1 tab',
    enabled: true, opacity: 1 });
  click(headerInstance);
  assert.deepEqual(calls, ['bot-1']);

  assign('5', '5 tabs', 'bot-5');
  view = render(headerInstance);
  assert.equal(view.text, '5');
  assert.equal(view.accessibilityText, '5 tabs');
  click(headerInstance);

  assign('6', '6 tabs', 'bot-6');
  view = render(headerInstance);
  assert.equal(view.text, '6');
  assert.equal(view.accessibilityText, '6 tabs');
  click(headerInstance);

  assign('5', '5 tabs', 'bot-5-again');
  view = render(headerInstance);
  assert.equal(view.text, '5');
  assert.equal(view.accessibilityText, '5 tabs');
  click(headerInstance);
  assert.deepEqual(calls, ['bot-1', 'bot-5', 'bot-6', 'bot-5-again']);

  assign('0', '0 tabs', 'agent-0');
  assert.equal(render(headerInstance).accessibilityText, '0 tabs');
  assign('3', '3 tabs', 'agent-3');
  view = render(headerInstance);
  assert.equal(view.text, '3');
  assert.equal(view.accessibilityText, '3 tabs');
  click(headerInstance);
  assign('1', '1 tab', 'agent-1');
  view = render(headerInstance);
  assert.equal(view.text, '1');
  assert.equal(view.accessibilityText, '1 tab');
  click(headerInstance);
  assert.deepEqual(calls.slice(-2), ['agent-3', 'agent-1']);

  assign('99', '99 tabs', 'full-99');
  view = render(headerInstance);
  assert.equal(view.text, '99');
  assert.equal(view.fontSize, 11);
  assert.equal(view.letterSpacing, 0);
  assert.equal(view.accessibilityText, '99 tabs');

  assign('99+', '100 tabs', 'full-100');
  view = render(headerInstance);
  assert.equal(view.text, '99+');
  assert.equal(view.fontSize, 10);
  assert.equal(view.letterSpacing, -0.3);
  assert.equal(view.accessibilityText, '100 tabs');
  click(headerInstance);

  assign('99+', '101 tabs', 'full-101');
  view = render(headerInstance);
  assert.equal(view.text, '99+');
  assert.equal(view.fontSize, 10);
  assert.equal(view.letterSpacing, -0.3);
  assert.equal(view.accessibilityText, '101 tabs');
  click(headerInstance);
  assert.deepEqual(calls.slice(-2), ['full-100', 'full-101']);

  assign('5', '5 tabs', 'disabled', false);
  view = render(headerInstance);
  assert.equal(view.enabled, false);
  assert.notEqual(view.opacity, 1);
  assert.equal(view.accessibilityText, '5 tabs');
  click(headerInstance);
  assert.equal(calls.at(-1), 'disabled');

  headerInstance.tabAction = undefined;
  view = render(headerInstance);
  assert.equal(view.text, '');
  assert.equal(view.accessibilityText, '');
  assert.equal(view.enabled, true);
  assert.equal(view.opacity, 1);
  click(headerInstance);
  assert.equal(calls.at(-1), 'disabled');
});

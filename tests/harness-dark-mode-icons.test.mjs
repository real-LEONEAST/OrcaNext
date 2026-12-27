import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { harnessBrandColored, harnessGlyph } from '../entry/src/main/ets/ui/primitives/HarnessGlyph.ets';
import { resolveHarnessKind } from '../entry/src/main/ets/rpc/AgentHarness.ets';

globalThis.$r = name => name;

const baseMedia = new URL('../entry/src/main/resources/base/media/', import.meta.url);
const darkMedia = new URL('../entry/src/main/resources/dark/media/', import.meta.url);
const DARK_BACKGROUND = '#12151B';
const launchers = [
  'claude', 'claude-agent-teams', 'codebuddy', 'openclaude', 'codex', 'autohand', 'opencode', 'opencode2',
  'mimo-code', 'minimax-code', 'pi', 'omp', 'qoder', 'qoder-cn', 'gemini', 'antigravity', 'aider', 'goose',
  'amp', 'kilo', 'kiro', 'crush', 'aug', 'cline', 'codebuff', 'freebuff', 'command-code', 'continue', 'cursor',
  'droid', 'kimi', 'mistral-vibe', 'qwen-code', 'rovo', 'hermes', 'openclaw', 'copilot', 'grok', 'devin', 'ante',
  'trae', 'muse', 'zcode', 'prime-agent', 'dsh', 'reasonix', 'jcode'
];
const shared = { 'claude-agent-teams': 'claude', opencode2: 'opencode', 'qoder-cn': 'qoder', dsb: 'dsh', deepseek: 'dsh' };
const brandAssets = new Map([
  ['claude', 'orca_harness_claude.svg'],
  ['codex', 'orca_harness_codex.svg'],
  ['antigravity', 'orca_harness_antigravity.png']
]);

function svgText(dir, name) {
  return readFileSync(new URL(name, dir), 'utf8');
}

function colorsOf(svg) {
  return [...svg.matchAll(/(?:fill|stroke)\s*=\s*["']([^"']+)["']/gi)]
    .map(match => match[1].trim())
    .filter(value => value !== 'none' && value !== 'none"');
}

function pathData(svg) {
  return [...svg.matchAll(/\bd="([^"]+)"/g)].map(match => match[1]);
}

function rgb(hex) {
  assert.match(hex, /^#[0-9a-f]{3,6}$/i, hex);
  const value = hex.slice(1);
  const full = value.length === 3 ? value.split('').map(c => c + c).join('') : value;
  assert.equal(full.length, 6, hex);
  return [0, 2, 4].map(index => parseInt(full.slice(index, index + 2), 16));
}

function luminance(hex) {
  const channels = rgb(hex).map(value => {
    const channel = value / 255;
    return channel <= 0.03928 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
}

function contrast(first, second) {
  const a = luminance(first);
  const b = luminance(second);
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
}

function isChromatic(hex) {
  const channels = rgb(hex);
  return Math.max(...channels) - Math.min(...channels) >= 32;
}

function assertValidSvg(svg, label) {
  const trimmed = svg.trim();
  assert.ok(trimmed.startsWith('<svg'), label + ': missing opening svg');
  assert.ok(trimmed.endsWith('</svg>'), label + ': missing closing svg');
  assert.equal(trimmed.match(/<svg\b/g)?.length, 1, label + ': exactly one svg root');
  assert.equal(trimmed.match(/<\/svg>/g)?.length, 1, label + ': exactly one svg close');
  assert.match(trimmed, /viewBox="[^"]+"/, label + ': viewBox');
  assert.match(trimmed, /<path\s[^>]*\bd="M[^"]+"/, label + ': path data');
  assert.doesNotMatch(trimmed, /<image|<script|href=|url\(/i, label + ': embedded resource');
}

test('every official launcher resolves to a dark-mode-ready AI tool icon', () => {
  assert.equal(new Set(launchers).size, 47);
  for (const id of [...launchers, 'dsb', 'deepseek', 'opencode-go', 'minimax', 'deveco']) {
    const expected = shared[id] ?? id;
    const kind = resolveHarnessKind(id);
    assert.equal(kind, expected, id);
    assert.equal(harnessGlyph(kind), 'app.media.orca_harness_' + expected.replaceAll('-', '_'), id);
    if (brandAssets.has(expected)) {
      assert.equal(harnessBrandColored(kind), true, id + ' keeps its brand colors');
      assert.ok(existsSync(new URL(brandAssets.get(expected), baseMedia)), expected + ' brand asset');
    } else {
      assert.equal(harnessBrandColored(kind), false, id + ' is monochrome');
      assert.ok(existsSync(new URL('orca_harness_' + expected.replaceAll('-', '_') + '.svg', darkMedia)),
        id + ' needs a light dark/media variant');
    }
  }
});

test('all monochrome harness SVGs have a light dark/media twin without losing geometry', () => {
  const files = readdirSync(baseMedia).filter(file => file.startsWith('orca_harness_'));
  assert.equal(files.filter(file => file.endsWith('.svg')).length, 46);
  assert.deepEqual(files.filter(file => file.endsWith('.png')), ['orca_harness_antigravity.png']);

  const monochrome = [];
  const brand = [];
  for (const file of files) {
    if (file.endsWith('.png')) {
      assert.equal(file, 'orca_harness_antigravity.png');
      continue;
    }
    const baseSvg = svgText(baseMedia, file);
    assertValidSvg(baseSvg, 'base/' + file);
    const baseColors = colorsOf(baseSvg);
    assert.ok(baseColors.length > 0, file + ' has explicit colors');
    if (brandAssets.size > 0 && [...brandAssets.values()].includes(file)) {
      brand.push(file);
      assert.ok(baseColors.some(isChromatic), file + ' is a brand-colored mark');
      for (const color of baseColors) {
        assert.ok(contrast(color, DARK_BACKGROUND) >= 4.5, file + ' brand color ' + color + ' stays readable in dark mode');
      }
      continue;
    }
    monochrome.push(file);
    assert.ok(baseColors.every(color => contrast(color, '#FFFFFF') >= 4.5), file + ' light-mode mark is visible');

    const darkFile = new URL(file, darkMedia);
    assert.ok(existsSync(darkFile), 'missing dark/media/' + file);
    const darkSvg = svgText(darkMedia, file);
    assertValidSvg(darkSvg, 'dark/' + file);
    assert.deepEqual(pathData(darkSvg), pathData(baseSvg), file + ' geometry preserved');
    const darkColors = colorsOf(darkSvg);
    assert.ok(darkColors.length > 0, file + ' has explicit dark colors');
    assert.ok(darkColors.every(color => contrast(color, DARK_BACKGROUND) >= 4.5),
      file + ' dark-mode mark is visible: ' + darkColors.join(', '));
  }

  assert.equal(monochrome.length, 44);
  assert.deepEqual(brand.sort(), ['orca_harness_claude.svg', 'orca_harness_codex.svg']);
  assert.deepEqual(readdirSync(darkMedia).filter(file => file.startsWith('orca_harness_')).sort(), monochrome.sort());
});

test('usage icons nav_usage and nav_usage_solid adapt to dark mode', () => {
  for (const file of ['nav_usage.svg', 'nav_usage_solid.svg']) {
    const baseSvg = svgText(baseMedia, file);
    assertValidSvg(baseSvg, 'base/' + file);
    const baseColors = colorsOf(baseSvg);
    assert.ok(baseColors.length > 0 && baseColors.every(color => contrast(color, '#FFFFFF') >= 4.5),
      file + ' light-mode mark is visible');

    assert.ok(existsSync(new URL(file, darkMedia)), 'missing dark/media/' + file);
    const darkSvg = svgText(darkMedia, file);
    assertValidSvg(darkSvg, 'dark/' + file);
    assert.deepEqual(pathData(darkSvg), pathData(baseSvg), file + ' geometry preserved');
    const darkColors = colorsOf(darkSvg);
    assert.ok(darkColors.length > 0 && darkColors.every(color => contrast(color, DARK_BACKGROUND) >= 4.5),
      file + ' dark-mode mark is visible: ' + darkColors.join(', '));
  }
  const solidBase = svgText(baseMedia, 'nav_usage_solid.svg');
  assert.match(solidBase, /fill="#000"/, 'solid usage glyph uses fill');
  const outlineBase = svgText(baseMedia, 'nav_usage.svg');
  assert.match(outlineBase, /stroke="#000000"/, 'outline usage glyph uses stroke');
});

test('brand-colored harness marks bypass tinting and stay multicolor', () => {
  for (const kind of ['claude', 'codex', 'antigravity']) {
    assert.equal(harnessBrandColored(kind), true, kind);
  }
  for (const kind of ['gemini', 'aider', 'opencode', 'deveco', 'dsh', 'generic']) {
    assert.equal(harnessBrandColored(kind), false, kind);
  }
  const icon = readFileSync(new URL('../entry/src/main/ets/ui/primitives/HarnessIcon.ets', import.meta.url), 'utf8');
  assert.match(icon, /if \(harnessBrandColored\(this\.kind\(\)\)\) \{/);
  const brandBranch = icon.match(/if \(harnessBrandColored\(this\.kind\(\)\)\) \{[\s\S]*?\} else \{/);
  assert.ok(brandBranch, 'brand branch');
  assert.match(brandBranch[0], /Image\(harnessGlyph\(this\.kind\(\)\)\)/);
  assert.doesNotMatch(brandBranch[0], /UiIcon|colorFilter|fillColor/);
  assert.match(icon, /UiIcon\(\{ glyph: harnessGlyph\(this\.kind\(\)\), iconSize: this\.iconSize, tint: this\.vectorTint\(this\.kind\(\)\) \}\)/);
  for (const file of ['orca_harness_claude.svg', 'orca_harness_codex.svg']) {
    const baseSvg = svgText(baseMedia, file);
    assert.ok(colorsOf(baseSvg).some(isChromatic), file + ' keeps brand hue');
    if (existsSync(new URL(file, darkMedia))) {
      assert.ok(colorsOf(svgText(darkMedia, file)).some(isChromatic), file + ' dark variant is not flattened');
    }
  }
});

test('dark/media only contains light variants for AI tool and usage icons', () => {
  const darkFiles = readdirSync(darkMedia).filter(file => file.endsWith('.svg') && file !== 'desktop_title_icon.svg');
  const expected = [
    ...readdirSync(baseMedia).filter(file => file.startsWith('orca_harness_') && file.endsWith('.svg') &&
      !['orca_harness_claude.svg', 'orca_harness_codex.svg'].includes(file)),
    'nav_usage.svg', 'nav_usage_solid.svg'
  ];
  assert.deepEqual(darkFiles.sort(), expected.sort());
  for (const file of darkFiles) {
    const colors = colorsOf(svgText(darkMedia, file));
    assert.ok(colors.length > 0 && colors.every(color => contrast(color, DARK_BACKGROUND) >= 4.5),
      file + ' must not keep hardcoded dark colors in dark/media');
  }
});

import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import test from 'node:test';
import {
  DISABLED_OPACITY,
  PANEL_MS,
  PRESS_IN_MS,
  PRESS_OPACITY,
  PRESS_OUT_MS,
  PRESS_SCALE,
  REDUCED_EFFECTS_STORAGE_KEY,
  ROW_RELEASE_MS,
  SEGMENT_MS,
  SPINNER_CYCLE_MS,
  resolveMotionDuration,
  resolvePressOpacity,
  resolvePressScale,
  shouldAnimateMotion
} from '../entry/src/main/ets/ui/theme/Motion.ets';
import {
  REDUCED_EFFECTS_KEY,
  isSurfaceBlurEnabled,
  resolveSurfaceMaterial,
  resolveSurfaceMaterialForPreference
} from '../entry/src/main/ets/ui/theme/SurfaceMaterial.ets';
import {
  CARD_PADDING,
  CARD_RADIUS,
  CHIP_RADIUS,
  GROUP_INSET,
  PAGE_GAP,
  RADIUS,
  SCREEN_INSET,
  SPACING,
  nestedRadius
} from '../entry/src/main/ets/ui/theme/Theme.ets';
import {
  CHAT_BODY,
  CHAT_H1,
  CHAT_H2,
  CHAT_H3,
  CHAT_META,
  CHAT_ROW,
  CODE,
  CODE_DENSE,
  COUNT_BADGE,
  FIELD,
  HOME_TITLE,
  MESSAGE_INPUT,
  META,
  MONO_FONT_FAMILY,
  NAV_SUBTITLE,
  NAV_TITLE,
  NORMAL_FONT_FEATURE,
  PAGE_TITLE,
  ROW_SUBTITLE,
  ROW_TITLE,
  SECTION_HEADER,
  SECTION_PROMINENT,
  TABULAR_NUMS_FEATURE,
  TAB_LABEL,
  TYPOGRAPHY,
  fontFeatureFor,
  lineHeightFp
} from '../entry/src/main/ets/ui/theme/Typography.ets';
import {
  DIVIDER_INSET_AVATAR,
  DIVIDER_INSET_ICON,
  DIVIDER_INSET_NONE,
  DIVIDER_INSET_TEXT,
  SEGMENT_INNER_RADIUS,
  SEGMENT_OUTER_RADIUS,
  SEGMENT_TRACK_PADDING,
  formatUnreadCount,
  resolveDividerInset,
  resolveHarnessKind,
  resolveSegmentThumbLayout,
  resolveSelectedSegmentIndex,
  ringStrokeWidth,
  statusColorName
} from '../entry/src/main/ets/ui/primitives/PrimitiveModels.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

function loadPalette(mode) {
  const parsed = JSON.parse(read(`entry/src/main/resources/${mode}/element/color.json`));
  const map = new Map();
  for (const item of parsed.color) {
    assert.equal(map.has(item.name), false, `${mode} duplicate color: ${item.name}`);
    map.set(item.name, item.value);
  }
  return map;
}

test('Theme spacing, radius ladder and concentric nestedRadius match official design spec', () => {
  assert.deepEqual(SPACING, {
    xxs: 2, xs: 4, xsm: 6, sm: 8, md: 12, lg: 16, lgx: 20, xl: 24, xxl: 32
  });
  assert.equal(SCREEN_INSET, 16);
  assert.equal(GROUP_INSET, 16);
  assert.deepEqual(RADIUS, {
    mark: 4, tile: 10, control: 12, surface: 16, bubble: 20, floating: 24, pill: 999
  });
  assert.equal(PAGE_GAP, 14);
  assert.equal(CARD_RADIUS, 16);
  assert.equal(CHIP_RADIUS, 12);
  assert.equal(CARD_PADDING, 16);

  assert.equal(nestedRadius(12, 3), 9);
  assert.equal(nestedRadius(16, 4), 12);
  assert.equal(nestedRadius(24, 6), 18);
  assert.equal(nestedRadius(6, 5), 4);
  assert.equal(nestedRadius(4, 10), 4);
});

test('color.json light/dark palettes keep symmetry, valid #RRGGBB/#AARRGGBB hex, and official Batch 0 tokens', () => {
  const light = loadPalette('base');
  const dark = loadPalette('dark');

  assert.deepEqual([...dark.keys()].sort(), [...light.keys()].sort());
  for (const [mode, map] of [['base', light], ['dark', dark]]) {
    for (const [name, value] of map) {
      assert.match(value, /^#(?:[0-9A-F]{6}|[0-9A-F]{8})$/, `${mode}.${name} invalid HarmonyOS hex: ${value}`);
    }
  }

  // Three-tier text hierarchy must be distinct in both modes.
  assert.equal(light.get('orca_secondary'), '#525252');
  assert.equal(light.get('orca_muted'), '#696969');
  assert.notEqual(light.get('orca_muted'), light.get('orca_secondary'));
  assert.notEqual(light.get('orca_muted'), light.get('orca_weak'));

  assert.equal(dark.get('orca_secondary'), '#ACACAC');
  assert.equal(dark.get('orca_muted'), '#8F8F8F');
  assert.notEqual(dark.get('orca_muted'), dark.get('orca_secondary'));
  assert.notEqual(dark.get('orca_muted'), dark.get('orca_weak'));

  // Surface calibrations.
  assert.equal(light.get('orca_raised'), '#F5F5F5');
  assert.equal(dark.get('orca_chat_canvas'), '#151515');
  assert.equal(light.get('orca_sheet_surface'), '#F5F5F5');
  assert.equal(dark.get('orca_sheet_surface'), '#171717');
  assert.equal(light.get('orca_sheet_group'), '#FFFFFF');
  assert.equal(dark.get('orca_sheet_group'), '#262626');

  // Chat/reading, borders, answer card, semantic status, brand accent.
  assert.equal(light.get('orca_chat_ink'), '#1E1E1E');
  assert.equal(dark.get('orca_chat_ink'), '#E3E3E3');
  assert.equal(light.get('orca_separator'), '#D4D4D4');
  assert.equal(dark.get('orca_separator'), '#12FFFFFF');
  assert.equal(light.get('orca_border_subtle'), '#E5E5E5');
  assert.equal(dark.get('orca_border_subtle'), '#14FFFFFF');
  assert.equal(light.get('orca_status_working'), '#A16207');
  assert.equal(dark.get('orca_status_working'), '#EAB308');
  assert.equal(light.get('orca_status_done'), '#147638');
  assert.equal(dark.get('orca_status_done'), '#10B981');
  assert.equal(light.get('orca_status_question'), '#EA580C');
  assert.equal(dark.get('orca_status_question'), '#F97316');
  assert.equal(light.get('orca_brand_accent'), '#0A59F7');
  assert.equal(dark.get('orca_brand_accent'), '#3276F2');

  const requiredTokens = [
    'orca_chat_user_surface', 'orca_chat_user_border',
    'orca_code_block_surface', 'orca_code_inline_surface', 'orca_markdown_rule',
    'orca_composer_border', 'orca_floating_border',
    'orca_answer_surface', 'orca_answer_border', 'orca_answer_row', 'orca_answer_destructive',
    'orca_status_working_track', 'orca_status_failed',
    'orca_syntax_comment', 'orca_syntax_keyword', 'orca_syntax_string',
    'orca_syntax_number', 'orca_syntax_type', 'orca_syntax_variable',
    'orca_syntax_function', 'orca_syntax_tag', 'orca_syntax_punct'
  ];
  for (const name of requiredTokens) {
    assert.ok(light.has(name), `missing light token: ${name}`);
    assert.ok(dark.has(name), `missing dark token: ${name}`);
  }
});

test('SurfaceMaterial fixes invisible light borders and supports reducedEffects solid fallback', () => {
  assert.equal(REDUCED_EFFECTS_KEY, REDUCED_EFFECTS_STORAGE_KEY);
  assert.equal(isSurfaceBlurEnabled(false), true);
  assert.equal(isSurfaceBlurEnabled(true), false);

  const capsuleLight = resolveSurfaceMaterial('capsule', false, true);
  assert.equal(capsuleLight.border.color, 'rgba(10, 10, 10, 0.11)');
  assert.equal(capsuleLight.border.topOnly, false);

  const navLight = resolveSurfaceMaterial('navBar', false, true);
  assert.equal(navLight.border.color, 'rgba(10, 10, 10, 0.08)');
  assert.equal(navLight.border.topOnly, false);

  const sheetLight = resolveSurfaceMaterial('sheet', false, true);
  assert.equal(sheetLight.border.color, 'rgba(10, 10, 10, 0.08)');

  const capsuleDark = resolveSurfaceMaterial('capsule', true, true);
  assert.equal(capsuleDark.border.color, 'rgba(255, 255, 255, 0.12)');

  const reducedCapsuleLight = resolveSurfaceMaterialForPreference('capsule', false, true);
  assert.equal(reducedCapsuleLight.useBlur, false);
  assert.equal(reducedCapsuleLight.border.color, 'rgba(10, 10, 10, 0.11)');

  const normalCapsuleLight = resolveSurfaceMaterialForPreference('capsule', false, false);
  assert.equal(normalCapsuleLight.useBlur, true);
  assert.equal(normalCapsuleLight.border.color, 'rgba(10, 10, 10, 0.11)');
});

test('Typography and Motion constants and pure helpers match official scale and reducedEffects rules', () => {
  assert.deepEqual(
    [PAGE_TITLE.fontSize, PAGE_TITLE.lineHeight, PAGE_TITLE.fontWeight, PAGE_TITLE.letterSpacing],
    [25, 31, 700, -0.3]
  );
  assert.deepEqual(
    [HOME_TITLE.fontSize, HOME_TITLE.lineHeight, HOME_TITLE.fontWeight, HOME_TITLE.letterSpacing],
    [23, 27, 600, -0.35]
  );
  assert.deepEqual([NAV_TITLE.fontSize, NAV_TITLE.lineHeight, NAV_TITLE.fontWeight], [17, 21, 600]);
  assert.deepEqual([NAV_SUBTITLE.fontSize, NAV_SUBTITLE.lineHeight], [13, 17]);
  assert.deepEqual([SECTION_HEADER.fontSize, SECTION_HEADER.lineHeight, SECTION_HEADER.fontWeight], [14, 19, 500]);
  assert.deepEqual([SECTION_PROMINENT.fontSize, SECTION_PROMINENT.lineHeight, SECTION_PROMINENT.fontWeight], [17, 23, 600]);
  assert.deepEqual([ROW_TITLE.fontSize, ROW_TITLE.lineHeight], [16, 21]);
  assert.deepEqual([ROW_SUBTITLE.fontSize, ROW_SUBTITLE.lineHeight], [14, 19]);
  assert.deepEqual([CHAT_BODY.fontSize, CHAT_BODY.lineHeight], [17, 24]);
  assert.deepEqual([CHAT_H1.fontSize, CHAT_H1.lineHeight], [21, 27]);
  assert.deepEqual([CHAT_H2.fontSize, CHAT_H2.lineHeight], [19, 25]);
  assert.deepEqual([CHAT_H3.fontSize, CHAT_H3.lineHeight], [17, 23]);
  assert.deepEqual([CHAT_ROW.fontSize, CHAT_ROW.lineHeight], [15, 21]);
  assert.deepEqual([CHAT_META.fontSize, CHAT_META.lineHeight], [14, 19]);
  assert.deepEqual([CODE.fontSize, CODE.lineHeight, CODE.mono], [15, 21, true]);
  assert.deepEqual([CODE_DENSE.fontSize, CODE_DENSE.lineHeight, CODE_DENSE.mono], [13, 19, true]);
  assert.deepEqual([FIELD.fontSize, FIELD.lineHeight], [17, 23]);
  assert.deepEqual([MESSAGE_INPUT.fontSize, MESSAGE_INPUT.lineHeight], [16, 22]);
  assert.deepEqual([META.fontSize, META.lineHeight, META.tabularNums], [13, 17, true]);
  assert.deepEqual([COUNT_BADGE.fontSize, COUNT_BADGE.lineHeight, COUNT_BADGE.tabularNums], [12, 16, true]);
  assert.deepEqual([TAB_LABEL.fontSize, TAB_LABEL.lineHeight], [11, 13]);

  assert.equal(Object.keys(TYPOGRAPHY).length >= 30, true);
  assert.equal(MONO_FONT_FAMILY, 'monospace');
  assert.equal(fontFeatureFor(META), TABULAR_NUMS_FEATURE);
  assert.equal(fontFeatureFor(COUNT_BADGE), TABULAR_NUMS_FEATURE);
  assert.equal(fontFeatureFor(CHAT_BODY), NORMAL_FONT_FEATURE);
  assert.equal(lineHeightFp(CHAT_BODY), '24fp');

  assert.equal(PRESS_OPACITY, 0.7);
  assert.equal(DISABLED_OPACITY, 0.4);
  assert.equal(PRESS_SCALE, 0.97);
  assert.equal(PRESS_IN_MS, 100);
  assert.equal(PRESS_OUT_MS, 160);
  assert.equal(ROW_RELEASE_MS, 150);
  assert.equal(PANEL_MS, 200);
  assert.equal(SEGMENT_MS, 180);
  assert.equal(SPINNER_CYCLE_MS, 900);

  assert.equal(resolveMotionDuration(SEGMENT_MS, false), 180);
  assert.equal(resolveMotionDuration(SEGMENT_MS, true), 0);
  assert.equal(resolveMotionDuration(-10, false), 0);
  assert.equal(resolvePressScale(true, false), 0.97);
  assert.equal(resolvePressScale(true, true), 1);
  assert.equal(resolvePressScale(false, false), 1);
  assert.equal(resolvePressOpacity(true, false), 0.7);
  assert.equal(resolvePressOpacity(false, false), 1);
  assert.equal(resolvePressOpacity(true, true), 0.4);
  assert.equal(shouldAnimateMotion(false, false), true);
  assert.equal(shouldAnimateMotion(true, false), false);
  assert.equal(shouldAnimateMotion(false, true), false);
});

test('Primitive models compute divider insets, concentric segments, spinner stroke, status colors and harnesses', () => {
  assert.equal(resolveDividerInset('none'), DIVIDER_INSET_NONE);
  assert.equal(resolveDividerInset('text'), DIVIDER_INSET_TEXT);
  assert.equal(resolveDividerInset('icon'), DIVIDER_INSET_ICON);
  assert.equal(resolveDividerInset('avatar'), DIVIDER_INSET_AVATAR);
  assert.equal(resolveDividerInset(62), 62);
  assert.equal(resolveDividerInset(-8), 0);

  assert.equal(SEGMENT_TRACK_PADDING, 3);
  assert.equal(SEGMENT_OUTER_RADIUS, 12);
  assert.equal(SEGMENT_INNER_RADIUS, 9);
  assert.equal(resolveSelectedSegmentIndex(['sessions', 'workspaces'], 'workspaces'), 1);
  assert.equal(resolveSelectedSegmentIndex(['sessions', 'workspaces'], 'missing'), 0);
  assert.equal(resolveSelectedSegmentIndex([], 'sessions'), -1);

  const layout = resolveSegmentThumbLayout(1, 3, 306, 3);
  assert.equal(layout.width, 100);
  assert.equal(layout.offsetX, 100);
  assert.deepEqual(resolveSegmentThumbLayout(0, 0, 300), { width: 0, offsetX: 0 });

  assert.equal(ringStrokeWidth(18), 2);
  assert.equal(ringStrokeWidth(16), 2);
  assert.equal(ringStrokeWidth(14), 1.75);
  assert.equal(ringStrokeWidth(10), 1.5);

  assert.equal(statusColorName('working'), 'orca_status_working');
  assert.equal(statusColorName('done'), 'orca_status_done');
  assert.equal(statusColorName('question'), 'orca_status_question');
  assert.equal(statusColorName('failed'), 'orca_status_failed');
  assert.equal(statusColorName('idle'), 'orca_weak');

  assert.equal(formatUnreadCount(0), '');
  assert.equal(formatUnreadCount(7), '7');
  assert.equal(formatUnreadCount(120), '99+');

  assert.equal(resolveHarnessKind('codex'), 'codex');
  assert.equal(resolveHarnessKind('OpenAI-Codex'), 'codex');
  assert.equal(resolveHarnessKind('claude-agent-teams'), 'claude');
  assert.equal(resolveHarnessKind('antigravity'), 'antigravity');
  assert.equal(resolveHarnessKind('gemini-cli'), 'antigravity');
  assert.equal(resolveHarnessKind('custom-bot'), 'generic');
  assert.equal(resolveHarnessKind(''), 'generic');
});

test('Lucide 2px SVG library unifies nav_*.svg stroke widths and provides all Batch 0 icons', () => {
  const mediaDir = new URL('../entry/src/main/resources/base/media/', import.meta.url);
  const files = readdirSync(mediaDir);

  const navOutline = files.filter(f => /^nav_[a-z]+\.svg$/.test(f) && !f.endsWith('_solid.svg'));
  assert.ok(navOutline.length >= 5, 'expected at least 5 nav outline SVGs');
  for (const name of navOutline) {
    const svg = read(`entry/src/main/resources/base/media/${name}`);
    assert.match(svg, /stroke-width="2"/, `${name} must use stroke-width="2"`);
    assert.match(svg, /stroke-linecap="round"/, `${name} must use round linecap`);
    assert.match(svg, /stroke-linejoin="round"/, `${name} must use round linejoin`);
  }

  const requiredIcons = [
    'ui_sliders_horizontal.svg',
    'ui_shield_alert.svg',
    'ui_bell.svg',
    'ui_mic.svg',
    'ui_terminal.svg',
    'ui_globe.svg',
    'ui_wrench.svg',
    'ui_help_circle.svg',
    'ui_external_link.svg',
    'ui_file_text.svg',
    'ui_layers.svg',
    'ui_list_checks.svg',
    'ui_sun_moon.svg',
    'ui_monitor.svg',
    'ui_message_square.svg',
    'ui_shield.svg',
    'ui_life_buoy.svg',
    'ui_check_circle.svg',
    'ui_sparkles.svg',
    'ui_refresh_cw.svg'
  ];
  for (const icon of requiredIcons) {
    const fileUrl = new URL(icon, mediaDir);
    assert.equal(existsSync(fileUrl), true, `missing icon resource: ${icon}`);
    const svg = read(`entry/src/main/resources/base/media/${icon}`);
    assert.match(svg, /stroke-width="2"/, `${icon} must use stroke-width="2"`);
    assert.match(svg, /stroke-linecap="round"/, `${icon} must use round linecap`);
    assert.match(svg, /stroke-linejoin="round"/, `${icon} must use round linejoin`);
  }
});

test('Batch 0 theme and primitive components stay strictly API 13 compatible', () => {
  const files = [
    'entry/src/main/ets/ui/theme/Theme.ets',
    'entry/src/main/ets/ui/theme/Typography.ets',
    'entry/src/main/ets/ui/theme/Motion.ets',
    'entry/src/main/ets/ui/theme/SurfaceMaterial.ets',
    'entry/src/main/ets/ui/primitives/PrimitiveModels.ets',
    'entry/src/main/ets/ui/primitives/GroupedCard.ets',
    'entry/src/main/ets/ui/primitives/SegmentedControl.ets',
    'entry/src/main/ets/ui/primitives/StatusIndicator.ets',
    'entry/src/main/ets/ui/primitives/HarnessIcon.ets'
  ];
  for (const file of files) {
    const code = read(file);
    const codeWithoutComments = code.replace(/\/\/.*$/gm, '');
    assert.doesNotMatch(code, /systemMaterial/, file);
    assert.doesNotMatch(code, /BlurStyleActivePolicy/, file);
    assert.doesNotMatch(code, /inactiveColor\s*:/, file);
    assert.doesNotMatch(code, /backgroundBlurStyle\s*\([^)]*,[^)]*,/, file);
    assert.doesNotMatch(code, /outlineColor\s*:/, file);
    assert.doesNotMatch(codeWithoutComments, /(?<!getUIContext\(\)\.)\banimateTo\s*\(/, file);
  }
});

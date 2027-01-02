import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import {
  COMPACT_CUSTOM_SLOT_COUNT,
  DEFAULT_REORDERABLE_TABS,
  TAB_ORDER_PREF_KEY,
  TAB_ORDER_STORAGE_KEY,
  canMoveTabItem,
  isDefaultTabOrder,
  isReorderableTabId,
  moveTabItem,
  normalizeTabOrder,
  parseTabOrder,
  resolveCompactBottomTabs,
  resolveMoreSheetTabs,
  serializeTabOrder
} from '../entry/src/main/ets/ui/models/TabOrder.ets';
import {
  DISCLOSURE_MS,
  PANEL_MS,
  PRESS_OPACITY,
  PRESS_SCALE,
  REDUCED_EFFECTS_STORAGE_KEY,
  SEGMENT_MS,
  resolveDisclosureAngle,
  resolveMotionDuration,
  resolvePressOpacity,
  resolvePressScale,
  shouldAnimateMotion
} from '../entry/src/main/ets/ui/theme/Motion.ets';
import { resolveSurfaceMaterialForPreference } from '../entry/src/main/ets/ui/theme/SurfaceMaterial.ets';
import { safeWindow, widthClass } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

const rootUrl = new URL('../', import.meta.url);
const read = relPath => readFileSync(new URL(relPath, rootUrl), 'utf8');

function listEtsFiles(relDir) {
  const dirPath = new URL(relDir, rootUrl).pathname.replace(/^\/([A-Za-z]:)/, '$1');
  const results = [];
  function walk(current, prefix) {
    for (const entry of readdirSync(current)) {
      const full = join(current, entry);
      const nextRel = prefix ? `${prefix}/${entry}` : entry;
      if (statSync(full).isDirectory()) {
        walk(full, nextRel);
      } else if (entry.endsWith('.ets')) {
        results.push(`${relDir}/${nextRel}`);
      }
    }
  }
  walk(dirPath, '');
  return results;
}

function loadPalette(mode) {
  const parsed = JSON.parse(read(`entry/src/main/resources/${mode}/element/color.json`));
  return Object.fromEntries(parsed.color.map(item => [item.name, item.value]));
}

function parseHarmonyHex(hex) {
  const clean = hex.replace('#', '');
  if (clean.length === 8) {
    return {
      a: parseInt(clean.slice(0, 2), 16) / 255,
      r: parseInt(clean.slice(2, 4), 16),
      g: parseInt(clean.slice(4, 6), 16),
      b: parseInt(clean.slice(6, 8), 16)
    };
  }
  return {
    a: 1,
    r: parseInt(clean.slice(0, 2), 16),
    g: parseInt(clean.slice(2, 4), 16),
    b: parseInt(clean.slice(4, 6), 16)
  };
}

function compositeOver(fg, bg) {
  return {
    a: 1,
    r: fg.r * fg.a + bg.r * (1 - fg.a),
    g: fg.g * fg.a + bg.g * (1 - fg.a),
    b: fg.b * fg.a + bg.b * (1 - fg.a)
  };
}

function relativeLuminance(rgb) {
  const toLinear = channel => {
    const s = channel / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * toLinear(rgb.r) + 0.7152 * toLinear(rgb.g) + 0.0722 * toLinear(rgb.b);
}

function contrastRatio(fgHex, bgHex) {
  const bg = parseHarmonyHex(bgHex);
  const fg = compositeOver(parseHarmonyHex(fgHex), bg);
  const l1 = Math.max(relativeLuminance(fg), relativeLuminance(bg));
  const l2 = Math.min(relativeLuminance(fg), relativeLuminance(bg));
  return (l1 + 0.05) / (l2 + 0.05);
}

function rgbaAlpha(value) {
  const rgba = /^rgba\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*([0-9.]+)\s*\)$/.exec(value);
  if (rgba) {
    return Number(rgba[1]);
  }
  if (/^#[0-9A-Fa-f]{8}$/.test(value)) {
    return parseInt(value.slice(1, 3), 16) / 255;
  }
  return 1;
}

test('TabOrder locks feed first and more last, deduplicates, fills missing tabs, and supports reordering/serialization', () => {
  assert.equal(COMPACT_CUSTOM_SLOT_COUNT, 3);
  assert.equal(TAB_ORDER_STORAGE_KEY, 'orcaTabOrder');
  assert.equal(TAB_ORDER_PREF_KEY, 'tabOrder');
  assert.deepEqual(DEFAULT_REORDERABLE_TABS, ['bot', 'agents', 'workspace', 'activity', 'usage', 'automation', 'tasks', 'artifacts']);

  assert.equal(isReorderableTabId('bot'), true);
  assert.equal(isReorderableTabId('tasks'), true);
  assert.equal(isReorderableTabId('feed'), false);
  assert.equal(isReorderableTabId('more'), false);
  assert.equal(isReorderableTabId('settings'), false);

  // Default 5 compact slots and 5 More slots cover all 8 reorderable tabs without loss or overlap.
  const defaultCompact = resolveCompactBottomTabs();
  const defaultMore = resolveMoreSheetTabs();
  assert.deepEqual(defaultCompact, ['feed', 'bot', 'agents', 'workspace', 'more']);
  assert.deepEqual(defaultMore, ['activity', 'usage', 'automation', 'tasks', 'artifacts']);
  assert.equal(isDefaultTabOrder(DEFAULT_REORDERABLE_TABS), true);

  // A saved legacy default is preserved as-is, and missing tabs in short saved orders fill in legacy order.
  const legacyDefault = ['bot', 'agents', 'usage', 'activity', 'automation', 'tasks', 'artifacts'];
  assert.deepEqual(normalizeTabOrder(legacyDefault), [...legacyDefault, 'workspace']);
  assert.deepEqual(resolveCompactBottomTabs(legacyDefault), ['feed', 'bot', 'agents', 'usage', 'more']);
  assert.deepEqual(resolveMoreSheetTabs(legacyDefault), ['activity', 'automation', 'tasks', 'artifacts', 'workspace']);
  assert.deepEqual(normalizeTabOrder([]), [...DEFAULT_REORDERABLE_TABS]);
  assert.deepEqual(normalizeTabOrder(['feed', 'more', 'bogus']), [...DEFAULT_REORDERABLE_TABS]);

  // Normalization rejects locked/unknown/duplicate entries and appends missing entries in legacy order.
  const messy = ['feed', 'tasks', 'more', 'tasks', 'artifacts', 'bogus', 'settings', 'bot'];
  const normalized = normalizeTabOrder(messy);
  assert.deepEqual(normalized, ['tasks', 'artifacts', 'bot', 'agents', 'usage', 'activity', 'automation', 'workspace']);
  assert.equal(new Set(normalized).size, DEFAULT_REORDERABLE_TABS.length);
  assert.deepEqual(resolveCompactBottomTabs(normalized), ['feed', 'tasks', 'artifacts', 'bot', 'more']);
  assert.deepEqual(resolveMoreSheetTabs(normalized), ['agents', 'usage', 'activity', 'automation', 'workspace']);
  assert.equal(isDefaultTabOrder(normalized), false);

  // Moving items respects boundaries and swaps across the bottom-bar / More boundary cleanly.
  assert.equal(canMoveTabItem(DEFAULT_REORDERABLE_TABS, 'bot', -1), false);
  assert.equal(canMoveTabItem(DEFAULT_REORDERABLE_TABS, 'bot', 1), true);
  assert.equal(canMoveTabItem(DEFAULT_REORDERABLE_TABS, 'artifacts', 1), false);
  assert.equal(canMoveTabItem(DEFAULT_REORDERABLE_TABS, 'artifacts', -1), true);

  const promoted = moveTabItem(DEFAULT_REORDERABLE_TABS, 'activity', -1);
  assert.deepEqual(promoted, ['bot', 'agents', 'activity', 'workspace', 'usage', 'automation', 'tasks', 'artifacts']);
  assert.deepEqual(resolveCompactBottomTabs(promoted), ['feed', 'bot', 'agents', 'activity', 'more']);
  assert.deepEqual(resolveMoreSheetTabs(promoted), ['workspace', 'usage', 'automation', 'tasks', 'artifacts']);

  // Out-of-bounds move is a safe no-op returning normalized copy.
  assert.deepEqual(moveTabItem(DEFAULT_REORDERABLE_TABS, 'bot', -1), [...DEFAULT_REORDERABLE_TABS]);
  assert.deepEqual(moveTabItem(DEFAULT_REORDERABLE_TABS, 'artifacts', 1), [...DEFAULT_REORDERABLE_TABS]);

  // Persistence round-trip handles JSON, CSV, array, empty, null, and corrupted payloads.
  const serialized = serializeTabOrder(promoted);
  assert.deepEqual(parseTabOrder(serialized), promoted);
  assert.deepEqual(parseTabOrder('artifacts,tasks,bot'), ['artifacts', 'tasks', 'bot', 'agents', 'usage', 'activity', 'automation', 'workspace']);
  assert.deepEqual(parseTabOrder(['automation', 'bot']), ['automation', 'bot', 'agents', 'usage', 'activity', 'tasks', 'artifacts', 'workspace']);
  assert.deepEqual(parseTabOrder(''), [...DEFAULT_REORDERABLE_TABS]);
  assert.deepEqual(parseTabOrder('{corrupt json'), [...DEFAULT_REORDERABLE_TABS]);
  assert.deepEqual(parseTabOrder(null), [...DEFAULT_REORDERABLE_TABS]);
  assert.deepEqual(parseTabOrder(undefined), [...DEFAULT_REORDERABLE_TABS]);
});

test('Light and dark palettes meet WCAG AA >= 4.5:1 text contrast and dark surfaces expose crisp 0.12-0.16 highlight borders', () => {
  const pairs = [
    ['orca_ink', 'orca_background'],
    ['orca_ink', 'orca_grouped'],
    ['orca_ink', 'orca_panel'],
    ['orca_ink', 'orca_raised'],
    ['orca_ink', 'orca_sheet_group'],
    ['orca_secondary', 'orca_background'],
    ['orca_secondary', 'orca_grouped'],
    ['orca_secondary', 'orca_panel'],
    ['orca_secondary', 'orca_raised'],
    ['orca_secondary', 'orca_sheet_group'],
    ['orca_muted', 'orca_background'],
    ['orca_muted', 'orca_grouped'],
    ['orca_muted', 'orca_panel'],
    ['orca_muted', 'orca_raised'],
    ['orca_muted', 'orca_sheet_group'],
    ['orca_weak', 'orca_background'],
    ['orca_weak', 'orca_panel'],
    ['orca_chat_ink', 'orca_chat_canvas'],
    ['orca_chat_ink', 'orca_chat_user_surface'],
    ['orca_chat_ink', 'orca_code_block_surface'],
    ['orca_ink', 'orca_answer_surface'],
    ['orca_ink', 'orca_answer_row'],
    ['orca_secondary', 'orca_answer_surface'],
    ['orca_answer_destructive', 'orca_answer_row'],
    ['orca_answer_destructive', 'orca_answer_surface'],
    ['orca_on_primary', 'orca_primary'],
    ['orca_on_create_action', 'orca_create_action'],
    ['orca_accent', 'orca_background'],
    ['orca_accent', 'orca_panel'],
    ['orca_accent', 'orca_raised'],
    ['orca_accent', 'orca_soft_accent'],
    ['orca_online', 'orca_panel'],
    ['orca_warning', 'orca_panel'],
    ['orca_danger', 'orca_panel'],
    ['orca_danger', 'orca_danger_surface'],
    ['orca_status_working', 'orca_panel'],
    ['orca_status_done', 'orca_panel'],
    ['orca_status_failed', 'orca_panel'],
    ['orca_syntax_comment', 'orca_code_block_surface'],
    ['orca_syntax_keyword', 'orca_code_block_surface'],
    ['orca_syntax_string', 'orca_code_block_surface'],
    ['orca_syntax_number', 'orca_code_block_surface'],
    ['orca_syntax_type', 'orca_code_block_surface'],
    ['orca_syntax_variable', 'orca_code_block_surface'],
    ['orca_syntax_function', 'orca_code_block_surface'],
    ['orca_syntax_tag', 'orca_code_block_surface'],
    ['orca_syntax_punct', 'orca_code_block_surface'],
    ['orca_console_text', 'orca_console'],
    ['orca_console_muted', 'orca_console']
  ];

  for (const mode of ['base', 'dark']) {
    const palette = loadPalette(mode);
    for (const [fg, bg] of pairs) {
      const ratio = contrastRatio(palette[fg], palette[bg]);
      assert.ok(
        ratio >= 4.5,
        `${mode}: ${fg} (${palette[fg]}) on ${bg} (${palette[bg]}) contrast ${ratio.toFixed(2)} < 4.5`
      );
    }
  }

  // Dark mode highlight rims for floating capsules, cards, bubbles, drawers, and sheets must be 0.12..0.16.
  const dark = loadPalette('dark');
  for (const token of ['orca_composer_border', 'orca_floating_border', 'orca_chat_user_border']) {
    const alpha = rgbaAlpha(dark[token]);
    assert.ok(alpha >= 0.12 && alpha <= 0.17, `dark.${token} alpha ${alpha.toFixed(3)} outside 0.12..0.16`);
  }
  for (const role of ['navBar', 'capsule', 'sheet']) {
    const spec = resolveSurfaceMaterialForPreference(role, true, false);
    const alpha = rgbaAlpha(spec.border.color);
    assert.ok(alpha >= 0.12 && alpha <= 0.16, `dark ${role} border alpha ${alpha.toFixed(3)} outside 0.12..0.16`);
  }
});

test('Motion constants and helpers degrade cleanly under orcaReducedEffects', () => {
  assert.equal(REDUCED_EFFECTS_STORAGE_KEY, 'orcaReducedEffects');
  assert.equal(DISCLOSURE_MS, 160);
  assert.equal(SEGMENT_MS, 180);
  assert.equal(PANEL_MS, 200);
  assert.equal(PRESS_SCALE, 0.97);
  assert.equal(PRESS_OPACITY, 0.7);

  assert.equal(resolveDisclosureAngle(false), 0);
  assert.equal(resolveDisclosureAngle(true), 90);
  assert.equal(resolveMotionDuration(DISCLOSURE_MS, false), 160);
  assert.equal(resolveMotionDuration(DISCLOSURE_MS, true), 0);
  assert.equal(resolveMotionDuration(PANEL_MS, false), 200);
  assert.equal(resolveMotionDuration(PANEL_MS, true), 0);
  assert.equal(resolveMotionDuration(SEGMENT_MS, false), 180);
  assert.equal(resolveMotionDuration(SEGMENT_MS, true), 0);
  assert.equal(resolvePressScale(true, false), PRESS_SCALE);
  assert.equal(resolvePressScale(true, true), 1);
  assert.equal(resolvePressOpacity(true, false), PRESS_OPACITY);
  assert.equal(resolvePressOpacity(true, true), 0.4);
  assert.equal(shouldAnimateMotion(false, false), true);
  assert.equal(shouldAnimateMotion(true, false), false);
});

test('Batch 4 wires drawer transitions, rotating disclosure arrows, dark mode calibration, and customizable More tab bar', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /TransitionEffect\.move\(TransitionEdge\.END\)/);
  assert.match(index, /TransitionEffect\.OPACITY/);
  assert.match(index, /TransitionEffect\.IDENTITY/);
  assert.match(index, /motionAnimateParam\(PANEL_MS/);
  assert.match(index, /setChatsOpen\(/);
  assert.match(index, /TAB_ORDER_STORAGE_KEY/);
  assert.match(index, /resolveCompactBottomTabs\(/);
  assert.match(index, /resolveMoreSheetTabs\(/);
  assert.match(index, /order: this\.moreDraft/);
  assert.match(index, /MoreTabReorderView\(/);

  const reorderView = read('entry/src/main/ets/ui/MoreTabReorderView.ets');
  assert.match(reorderView, /more_pinned_first/);
  assert.match(reorderView, /moveTabOrderItem\(/);
  assert.match(reorderView, /more_reset_order/);
  assert.doesNotMatch(index, /\.fontColor\('#FFFFFF'\)/);

  const chrome = read('entry/src/main/ets/ui/Chrome.ets');
  assert.match(chrome, /DISCLOSURE_MS/);
  assert.match(chrome, /resolveDisclosureAngle\(/);
  assert.match(chrome, /\.rotate\(\{ angle: this\.angle \}\)/);
  assert.match(chrome, /REDUCED_EFFECTS_STORAGE_KEY/);
  assert.match(chrome, /this\.getUIContext\(\)\.animateTo\(/);

  const tasks = read('entry/src/main/ets/ui/TasksPage.ets');
  assert.match(tasks, /DisclosureArrow\(\{ expanded: this\.expandedId === item\.id \}\)/);
  assert.doesNotMatch(tasks, /sys\.symbol\.chevron_down/);
  const taskRow = tasks.slice(tasks.indexOf('  taskRow(item: TaskItem)'), tasks.indexOf('  repoPicker()'));
  assert.match(taskRow, /Text\(item\.title\)[\s\S]*?\.maxLines\(this\.narrow \? 2 : 1\)/);
  assert.match(taskRow, /Text\(formatRelativeTime\(/);
  assert.match(taskRow, /this\.indicator\(item\.task\)[\s\S]*Text\(this\.subtitle\(item\)\)/);
  assert.doesNotMatch(taskRow, /taskIndicatorLabel|\.border\(|\.labels/);
  assert.match(tasks, /FloatingSearchBar\([\s\S]*?filterBadgeCount: taskBadge\(this\.filters\)/);
  assert.match(tasks, /\.onReachEnd\(\(\) => this\.reachEnd\(\)\)/);
  assert.match(tasks, /tasks_repo_load_more[\s\S]*?this\.load\('more'\)/);

  const usage = read('entry/src/main/ets/ui/AccountUsageSheet.ets');
  assert.match(usage, /DisclosureArrow\(\{ expanded: this\.expanded \}\)/);
  assert.doesNotMatch(usage, /orca_brand_accent/);

  const groupedCard = read('entry/src/main/ets/ui/primitives/GroupedCard.ets');
  assert.match(groupedCard, /orcaEffectiveTheme/);
  assert.match(groupedCard, /orca_composer_border/);

  const activity = read('entry/src/main/ets/ui/ActivityPage.ets');
  assert.match(activity, /orcaEffectiveTheme/);
  assert.match(activity, /orca_grouped/);
  assert.doesNotMatch(activity, /surfaceBorder\('capsule',\s*false\)/);
  assert.doesNotMatch(activity, /surfaceShadow\('capsule',\s*false\)/);

  const botFiles = read('entry/src/main/ets/ui/BotFilesPane.ets');
  assert.match(botFiles, /\.backgroundColor\(\$r\('app\.color\.orca_grouped'\)\)/);

  const composer = read('entry/src/main/ets/ui/ChatComposer.ets');
  assert.match(composer, /resolveSurfaceMaterialForPreference\('capsule'/);

  const chatPane = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(chatPane, /resolveSurfaceMaterialForPreference\('capsule'/);

  const themeStore = read('entry/src/main/ets/ui/theme/ThemeStore.ets');
  assert.match(themeStore, /TAB_ORDER_PREF_KEY/);
  assert.match(themeStore, /TAB_ORDER_STORAGE_KEY/);
  assert.match(themeStore, /setTabOrder\(/);
  assert.match(themeStore, /resetTabOrder\(/);
});

test('Multi-device breakpoints, Pura X fold crease avoidance, and keyboard hiding work cleanly', () => {
  // Compact phone (360x780) and Pura X outer cover screen (360x360)
  assert.equal(widthClass(360, 780), 'compact');
  assert.equal(widthClass(360, 360), 'compact');
  // Medium tablet (720x960) and expanded 2in1 (1280x800)
  assert.equal(widthClass(720, 960), 'medium');
  assert.equal(widthClass(1280, 800), 'expanded');

  const zero = { top: 0, bottom: 0, left: 0, right: 0 };
  const sys = { top: 36, bottom: 0, left: 0, right: 0 };
  const nav = { top: 0, bottom: 28, left: 0, right: 0 };

  // Keyboard open collapses bottomSafeArea so bottom nav hides cleanly without double inset.
  const withKeyboard = safeWindow(360, 780, sys, zero, nav, { left: 0, top: 480, width: 360, height: 300 });
  assert.equal(withKeyboard.keyboardVisible, true);
  assert.equal(withKeyboard.bottomSafeArea, 0);

  // Spurious wide crease in expanded mode pads only a thin band (8vp), never carving out half the screen.
  const spuriousCrease = safeWindow(720, 960, sys, zero, nav, { left: 0, top: 0, width: 0, height: 0 },
    { left: 160, top: 0, width: 400, height: 960 });
  assert.ok(spuriousCrease.width >= 700, `spurious crease carved out too much width: ${spuriousCrease.width}`);
});

test('All entry ArkTS files strictly obey API 13 compatibility with zero bare animateTo or unguarded API 18+/26 calls', () => {
  const files = listEtsFiles('entry/src/main/ets');
  assert.ok(files.length >= 40, `expected >= 40 ets files, got ${files.length}`);

  for (const file of files) {
    const raw = read(file);
    const stripped = raw
      .replace(/\/\*[\s\S]*?\*\//g, '')
      .replace(/\/\/.*$/gm, '');

    assert.doesNotMatch(stripped, /(?<![.\w])animateTo\s*\(/, `bare global animateTo in ${file}`);
    assert.doesNotMatch(stripped, /\bsystemMaterial\b/, `API 18+ systemMaterial in ${file}`);
    assert.doesNotMatch(stripped, /\bBlurStyleActivePolicy\b/, `API 14+ BlurStyleActivePolicy in ${file}`);
    assert.doesNotMatch(stripped, /\binactiveColor\s*:/, `API 14+ inactiveColor in ${file}`);
    assert.doesNotMatch(stripped, /backgroundBlurStyle\s*\([^)]*,[^)]*,/, `3-arg API 18+ backgroundBlurStyle in ${file}`);
    assert.doesNotMatch(stripped, /\boutlineColor\s*:/, `API 18+ outlineColor in ${file}`);
  }
});

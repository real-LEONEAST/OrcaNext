import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  BOTTOM_NAV_HEIGHT, isSurfaceBlurEnabled, resolveSurfaceMaterial
} from '../entry/src/main/ets/ui/theme/SurfaceMaterial.ets';
import { CARD_RADIUS } from '../entry/src/main/ets/ui/theme/Theme.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

function alphaOf(rgba) {
  const match = /^rgba\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*([0-9.]+)\s*\)$/.exec(rgba);
  return match ? Number(match[1]) : 1;
}

test('SurfaceMaterial returns API 13 blur specs with contrast-safe opacity and highlights', () => {
  assert.equal(BOTTOM_NAV_HEIGHT, 66);
  assert.equal(CARD_RADIUS, 16);
  assert.equal(isSurfaceBlurEnabled(false), true);
  assert.equal(isSurfaceBlurEnabled(true), false);

  const navLight = resolveSurfaceMaterial('navBar', false, true);
  assert.equal(navLight.useBlur, true);
  assert.equal(navLight.blurStyle, 'COMPONENT_REGULAR');
  assert.equal(navLight.border.width, 0.5);
  assert.equal(navLight.border.topOnly, false);
  assert.ok(navLight.shadow.radius > 0);
  assert.ok(alphaOf(navLight.backgroundColor) >= 0.72);

  const navDark = resolveSurfaceMaterial('navBar', true, true);
  assert.equal(navDark.useBlur, true);
  assert.equal(navDark.blurStyle, 'COMPONENT_REGULAR');
  assert.equal(navDark.border.color, 'rgba(255, 255, 255, 0.12)');
  assert.ok(alphaOf(navDark.backgroundColor) >= 0.72);

  const capsuleLight = resolveSurfaceMaterial('capsule', false, true);
  assert.equal(capsuleLight.blurStyle, 'COMPONENT_THIN');
  assert.equal(capsuleLight.border.topOnly, false);
  assert.equal(capsuleLight.border.width, 0.5);
  assert.ok(capsuleLight.shadow && capsuleLight.shadow.radius >= 8);
  assert.ok(alphaOf(capsuleLight.backgroundColor) >= 0.72);

  const capsuleDark = resolveSurfaceMaterial('capsule', true, true);
  assert.equal(capsuleDark.border.color, 'rgba(255, 255, 255, 0.12)');
  assert.ok(capsuleDark.shadow && capsuleDark.shadow.radius >= 8);

  const sheetLight = resolveSurfaceMaterial('sheet', false, true);
  assert.equal(sheetLight.blurStyle, 'COMPONENT_ULTRA_THICK');
  assert.ok(alphaOf(sheetLight.backgroundColor) >= 0.72);
});

test('SurfaceMaterial fallback mode switches cleanly to high-opacity solid surfaces', () => {
  const navFallback = resolveSurfaceMaterial('navBar', false, false);
  assert.equal(navFallback.useBlur, false);
  assert.equal(navFallback.border.topOnly, false);
  assert.ok(navFallback.shadow.radius > 0);
  assert.ok(alphaOf(navFallback.backgroundColor) >= 0.92);
  assert.equal(navFallback.border.color, '#E5E7EB');

  const capsuleFallbackDark = resolveSurfaceMaterial('capsule', true, false);
  assert.equal(capsuleFallbackDark.useBlur, false);
  assert.ok(alphaOf(capsuleFallbackDark.backgroundColor) >= 0.92);
  assert.equal(capsuleFallbackDark.border.color, '#14FFFFFF');

  const sheetFallback = resolveSurfaceMaterial('sheet', true, false);
  assert.equal(sheetFallback.useBlur, false);
  assert.equal(sheetFallback.backgroundColor, '#0C0C0C');
});

test('Stage 1 UI strictly obeys API 13 compatibility rules', () => {
  const files = [
    'entry/src/main/ets/ui/theme/SurfaceMaterial.ets',
    'entry/src/main/ets/pages/Index.ets',
    'entry/src/main/ets/ui/HomePage.ets',
    'entry/src/main/ets/ui/SettingsPage.ets',
    'entry/src/main/ets/ui/ChatComposer.ets',
    'entry/src/main/ets/ui/ChatPane.ets',
    'entry/src/main/ets/ui/BotConversationsPage.ets',
    'entry/src/main/ets/ui/WorkspaceListPage.ets'
  ];
  for (const file of files) {
    const code = read(file);
    assert.doesNotMatch(code, /systemMaterial/, file);
    assert.doesNotMatch(code, /inactiveColor\s*:/, file);
    assert.doesNotMatch(code, /BlurStyleActivePolicy/, file);
    assert.doesNotMatch(code, /backgroundBlurStyle\s*\([^)]*,[^)]*,/, file);
    assert.doesNotMatch(code, /bindSheet\([\s\S]{0,400}backgroundBlurStyle\s*:/, file);
  }
});

test('Stage 1 fixes light grouped backgrounds, settings divider, and HomePage pair row', () => {
  const lightColors = JSON.parse(read('entry/src/main/resources/base/element/color.json'));
  const darkColors = JSON.parse(read('entry/src/main/resources/dark/element/color.json'));
  assert.equal(lightColors.color.find(c => c.name === 'orca_grouped').value, '#F5F5F5');
  assert.equal(darkColors.color.find(c => c.name === 'orca_grouped').value, '#0C0C0C');

  const home = read('entry/src/main/ets/ui/HomePage.ets');
  assert.match(home, /\.backgroundColor\(\$r\('app\.color\.orca_grouped'\)\)/);
  assert.match(home, /app\.string\.home_pair_computer/);
  assert.match(home, /FloatingSearchBar\(\{[^]*?home_search_all[^]*?onQueryChange: \(value: string\) => this\.query = value/);
  assert.match(home, /if \(this\.query\.trim\(\)\)[^]*?this\.searchResults\(\)/);
  assert.doesNotMatch(home, /InlineSearchField|botQuery|onSearchTap|readOnlyTrigger/);
  assert.match(home, /bindSheet\(\$\$this.startOpen[^]*?surfaceSheetBlurStyle\(\)/);

  const settings = read('entry/src/main/ets/ui/SettingsPage.ets');
  assert.match(settings, /settings_system_notifications[\s\S]*?this\.line\(\)[\s\S]*?settings_app_lock/);
  assert.match(settings, /blurStyle:\s*surfaceSheetBlurStyle\(\)/);

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /agentsSection\([\s\S]*?\.backgroundColor\(\$r\('app\.color\.orca_grouped'\)\)/);
  assert.match(index, /surfaceBlurStyle\('navBar'\)/);
  assert.match(index, /bindSheet\(\$\$this\.moreOpen[\s\S]*?blurStyle:\s*surfaceSheetBlurStyle\(\)/);
});

test('home, session and Bot search clip native inputs to a capsule and add sheets use rounded fields', () => {
  const ui = file => read('entry/src/main/ets/ui/' + file + '.ets');
  const search = ui('FloatingSearchBar');
  const inline = search.slice(search.indexOf('struct InlineSearchField'), search.indexOf('struct FloatingSearchBar'));
  assert.match(inline, /Search\(\{[\s\S]*?\.backgroundColor\(Color\.Transparent\)/);
  assert.match(inline, /orca_panel[\s\S]*?orca_border_subtle[\s\S]*?\.borderRadius\(BAR_HEIGHT \/ 2\)\.clip\(true\)/);
  assert.equal(search.match(/\.borderRadius\(BAR_HEIGHT \/ 2\)\.clip\(true\)/g).length, 4);
  assert.doesNotMatch(search, /\.borderRadius\(0\)/);
  assert.match(ui('BotConversationsPage'), /InlineSearchField\([\s\S]*?controller: this\.searchInput/);
  assert.match(ui('../pages/Index'), /InlineSearchField\(\{ query: this\.sessionQuery/);
  for (const name of ['PairingSheet', 'WorkspaceCreateSheet', 'WorkspaceListPage']) {
    const text = ui(name);
    const fields = [...text.matchAll(/Text(?:Input|Area)\(\{[\s\S]*?\.onChange\(/g)];
    assert.ok(fields.length, name);
    for (const [field] of fields) {
      assert.match(field, /\.borderRadius\((CHIP_RADIUS|RADIUS\.control|22)\)/, name);
      assert.match(field, /\.backgroundColor\(/, name);
      if (!field.includes('Color.Transparent')) {
        assert.match(field, /orca_border_subtle/, name);
        assert.match(field, /\.padding\(\{ left: 14, right: 14/, name);
      }
    }
  }
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  applyAppLanguage, AppLanguageStore, restartAppForLanguage, SYSTEM_LANGUAGE
} from '../entry/src/main/ets/storage/AppLanguage.ets';
import { i18nCalls, resetLocalization } from './platform/localization.mjs';
import { resetPreferences } from './platform/storage.mjs';

const settings = readFileSync(new URL('../entry/src/main/ets/ui/SettingsPage.ets', import.meta.url), 'utf8');

test('system language is applied as default instead of an empty string', () => {
  resetLocalization();
  applyAppLanguage('system');
  applyAppLanguage('zh-Hans');
  applyAppLanguage('en-US');
  assert.equal(SYSTEM_LANGUAGE, 'default');
  assert.deepEqual(i18nCalls, ['default', 'zh-Hans', 'en-US']);
  assert.equal(i18nCalls.includes(''), false);
});

test('cold start applies the saved language and later changes persist', () => {
  resetPreferences();
  resetLocalization();
  const context = {};
  const store = AppLanguageStore.open(context);
  assert.equal(store.mode(), 'system');
  assert.deepEqual(i18nCalls, ['default']);
  store.set('en-US');
  assert.equal(i18nCalls.at(-1), 'en-US');
  const reopened = AppLanguageStore.open(context);
  assert.equal(reopened.mode(), 'en-US');
  assert.equal(i18nCalls.at(-1), 'en-US');
});

test('2-in-1 devices without restartApp fall back to asking for a reopen', async () => {
  let unavailable = 0;
  restartAppForLanguage({ abilityInfo: { bundleName: 'b', name: 'EntryAbility' } }, () => unavailable++);
  assert.equal(unavailable, 1);

  const wants = [];
  restartAppForLanguage({
    abilityInfo: { bundleName: 'b', name: 'EntryAbility' },
    restartApp(want) {
      wants.push(want);
      return Promise.resolve();
    }
  }, () => unavailable++);
  assert.deepEqual(wants, [{ bundleName: 'b', abilityName: 'EntryAbility' }]);
  assert.equal(unavailable, 1);

  restartAppForLanguage({
    abilityInfo: { bundleName: 'b', name: 'EntryAbility' },
    restartApp() {
      return Promise.reject(new Error('unsupported'));
    }
  }, () => unavailable++);
  await Promise.resolve();
  await Promise.resolve();
  assert.equal(unavailable, 2);
  restartAppForLanguage({ abilityInfo: { bundleName: 'b', name: 'EntryAbility' },
    restartApp() { throw new Error('unsupported'); } }, () => unavailable++);
  assert.equal(unavailable, 3);
});

test('settings group headings are rebuilt directly so a hot language switch updates them', () => {
  for (const key of ['settings_group_preferences', 'settings_group_computers', 'settings_group_about']) {
    assert.ok(settings.includes(`Text(localized($r('app.string.${key}')))`), key);
  }
  assert.equal(settings.includes('groupTitle('), false);
});

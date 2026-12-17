import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

function strings(locale) {
  const path = new URL(`../entry/src/main/resources/${locale}/element/string.json`, import.meta.url);
  const parsed = JSON.parse(readFileSync(path, 'utf8'));
  const map = new Map();
  for (const entry of parsed.string) {
    assert.equal(map.has(entry.name), false, `duplicate string name: ${entry.name}`);
    assert.equal(typeof entry.value, 'string');
    assert.notEqual(entry.value.trim(), '', `empty value: ${entry.name}`);
    map.set(entry.name, entry.value);
  }
  return map;
}

test('base and en_US string resources expose the same keys', () => {
  const base = strings('base');
  const english = strings('en_US');
  assert.deepEqual([...english.keys()].sort(), [...base.keys()].sort());
});

test('English strings are actually translated for navigation and settings', () => {
  const english = strings('en_US');
  for (const key of ['nav_home', 'nav_workspace', 'settings_title', 'settings_app_lock', 'settings_system_notifications']) {
    assert.match(english.get(key), /[A-Za-z]/);
  }
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  chatContextDetails,
  emptyContextDetails,
  formatComposerModelDisplay,
  formatContextClock,
  formatExactTokens,
  formatTokenCount
} from '../entry/src/main/ets/ui/models/ChatComposerDisplay.ets';

const root = new URL('../', import.meta.url);
const read = path => readFileSync(new URL(path, root), 'utf8').replaceAll('\r\n', '\n');

test('formatComposerModelDisplay shortens Gemini labels for Antigravity and preserves effort cleanly', () => {
  assert.deepEqual(
    formatComposerModelDisplay('Gemini Helium', 'gemini-helium', 'antigravity', 'High', 'Model'),
    { name: 'Helium', effort: 'High' }
  );
  assert.deepEqual(
    formatComposerModelDisplay('Gemini Helium (Medium)', 'gemini-helium-medium', 'antigravity', '', 'Model'),
    { name: 'Helium', effort: 'Medium' }
  );
  assert.deepEqual(
    formatComposerModelDisplay('Gemini Helium (High)', 'gemini-helium-high', 'antigravity', 'High', 'Model'),
    { name: 'Helium', effort: 'High' }
  );
  assert.deepEqual(
    formatComposerModelDisplay('', 'gemini-helium', 'antigravity', 'Low', 'Model'),
    { name: 'helium', effort: 'Low' }
  );
  assert.deepEqual(
    formatComposerModelDisplay('Gemini 2.5 Pro', 'google/gemini-2.5-pro', 'gemini', '', 'Model'),
    { name: '2.5 Pro', effort: '' }
  );
  assert.deepEqual(
    formatComposerModelDisplay('Claude Sonnet 4.5', 'claude-sonnet-4-5', 'claude', 'High', 'Model'),
    { name: 'Claude Sonnet 4.5', effort: 'High' }
  );
  assert.deepEqual(
    formatComposerModelDisplay('', '', 'antigravity', '', 'Model'),
    { name: 'Model', effort: '' }
  );
});

test('chatContextDetails handles empty, window-only, estimate, report, and warning/danger thresholds', () => {
  const empty = emptyContextDetails();
  assert.equal(empty.hasData, false);
  assert.equal(empty.percent, 0);
  assert.equal(empty.tone, 'empty');

  const windowOnly = chatContextDetails({ window: { tokens: 1000000, capturedAt: 10 } });
  assert.equal(windowOnly.hasData, false);
  assert.equal(windowOnly.hasWindow, true);
  assert.equal(windowOnly.windowTokens, 1000000);
  assert.equal(windowOnly.windowLabel, '1M');
  assert.equal(windowOnly.tone, 'empty');

  const estimate = chatContextDetails({
    window: { tokens: 10000, capturedAt: 1 },
    used: {
      kind: 'estimate',
      capturedAt: 2000,
      usage: { inputTokens: 1000, cacheCreationInputTokens: 250, cacheReadInputTokens: 500 }
    }
  });
  assert.equal(estimate.hasData, true);
  assert.equal(estimate.hasWindow, true);
  assert.equal(estimate.isEstimate, true);
  assert.equal(estimate.usedTokens, 1750);
  assert.equal(estimate.remainingTokens, 8250);
  assert.equal(estimate.percent, 18);
  assert.equal(estimate.rawPercent, 18);
  assert.equal(estimate.tone, 'normal');
  assert.equal(estimate.inputTokens, 1000);
  assert.equal(estimate.cacheCreationInputTokens, 250);
  assert.equal(estimate.cacheReadInputTokens, 500);
  assert.equal(estimate.summaryLabel, '1.8k / 10k');

  const warning = chatContextDetails({
    used: { kind: 'report', capturedAt: 3000, usedTokens: 80000, windowTokens: 100000, percentage: 80 }
  });
  assert.equal(warning.tone, 'warning');
  assert.equal(warning.percent, 80);
  assert.equal(warning.isEstimate, false);

  const danger = chatContextDetails({
    used: { kind: 'report', capturedAt: 4000, usedTokens: 96000, windowTokens: 100000, percentage: 96 }
  });
  assert.equal(danger.tone, 'danger');
  assert.equal(danger.percent, 96);

  const noWindow = chatContextDetails({
    used: { kind: 'report', capturedAt: 5000, usedTokens: 12500 }
  });
  assert.equal(noWindow.hasData, true);
  assert.equal(noWindow.hasWindow, false);
  assert.equal(noWindow.rawPercent, undefined);
  assert.equal(noWindow.percent, 0);
  assert.equal(noWindow.tone, 'empty');
  assert.equal(noWindow.summaryLabel, '12.5k tokens');
});

test('token formatting helpers format compact and exact token counts', () => {
  assert.equal(formatTokenCount(0), '0');
  assert.equal(formatTokenCount(850), '850');
  assert.equal(formatTokenCount(1500), '1.5k');
  assert.equal(formatTokenCount(200000), '200k');
  assert.equal(formatTokenCount(1000000), '1M');
  assert.equal(formatTokenCount(1250000), '1.3M');
  assert.equal(formatExactTokens(0), '0');
  assert.equal(formatExactTokens(12500), '12,500');
  assert.equal(formatExactTokens(1000000), '1,000,000');
  assert.equal(formatContextClock(0), '');
  assert.match(formatContextClock(1700000000000), /^\d{2}:\d{2}:\d{2}$/);
});

test('ChatComposer shows HarnessIcon, effort, permission-warning shield, and context ring instead of mic', () => {
  const composer = read('entry/src/main/ets/ui/ChatComposer.ets');
  assert.match(composer, /HarnessIcon\(\{\s*harness: this\.harness,\s*model: this\.modelId,\s*iconSize: 16\s*\}\)/);
  assert.match(composer, /this\.modelDisplay\(\)\.effort/);
  assert.match(composer, /glyph:\s*this\.permissionWarning\s*\?\s*\$r\('app\.media\.ui_shield_alert'\)\s*:\s*\$r\('app\.media\.ui_shield'\)/);
  assert.match(composer, /SHOW_COMPOSER_PERMISSION_BUTTON_KEY/);
  assert.match(composer, /ProgressType\.Ring/);
  assert.match(composer, /this\.contextRingControl\(\)/);
  assert.doesNotMatch(composer, /this\.microphone\(\)/);
  assert.doesNotMatch(composer, /app\.media\.ui_mic/);
  assert.doesNotMatch(composer, /inactiveColor\s*:/);
  assert.doesNotMatch(composer, /(?<![.\w])animateTo\s*\(/);

  const pane = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(pane, /harness: this\.agent/);
  assert.match(pane, /effortLabel: this\.currentEffortLabel\(\)/);
  assert.match(pane, /permissionWarning: this\.chatOptions\?\.current\.permissionMode === 'full-access'/);
  assert.match(pane, /contextPercent: this\.contextDetails\.percent/);
  assert.match(pane, /contextTone: this\.contextDetails\.tone/);
  assert.match(pane, /this\.contextOpen = true;/);
  assert.match(pane, /\.bindSheet\(\$\$this\.contextOpen, this\.contextDetailSheet\(\)/);
  assert.match(pane, /context_detail_title/);
  assert.equal((pane.match(/\.bindSheet\(\$\$/g) ?? []).length, 6);
  const build = pane.slice(pane.indexOf('  build() {'));
  // Every bindSheet in build() must sit on its own host node (never chained right after another bindSheet).
  let idx = build.indexOf('.bindSheet(');
  while (idx !== -1) {
    let depth = 0;
    let end = -1;
    for (let i = build.indexOf('(', idx); i < build.length; i++) {
      if (build[i] === '(') depth++;
      else if (build[i] === ')') {
        depth--;
        if (depth === 0) { end = i + 1; break; }
      }
    }
    assert.ok(end > idx);
    const tail = build.slice(end).trimStart();
    assert.equal(tail.startsWith('.bindSheet('), false, 'chained bindSheet detected');
    idx = build.indexOf('.bindSheet(', end);
  }
});

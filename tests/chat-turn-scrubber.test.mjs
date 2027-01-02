import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  MIN_TURNS_FOR_SCRUBBER,
  SCRUBBER_TICK_STEP,
  buildAnchoredArcMarks,
  cleanTurnTitle,
  extractChatTurnAnchors,
  sampleScrubberArcMarks,
  sampleScrubberTicks,
  scrubberActiveTurnFromRow,
  scrubberAnchoredArcPoint,
  scrubberArcHalfSpan,
  scrubberArcPoint,
  scrubberIndexForRatio,
  scrubberRatioForIndex,
  scrubberTickStep,
  shouldShowTurnScrubber
} from '../entry/src/main/ets/ui/models/ChatTurnScrubber.ets';

function userRow(key, itemId, text, extra = {}) {
  return {
    key,
    itemId,
    role: 'user',
    gap: 0,
    sections: text === null ? [] : [{ kind: 'markdown', title: '', summary: '', detail: text }],
    ...extra
  };
}

function assistantRow(key, text) {
  return {
    key,
    itemId: key,
    role: 'assistant',
    gap: 0,
    sections: [{ kind: 'markdown', title: '', summary: '', detail: text }]
  };
}

test('cleanTurnTitle skips leading quotes, strips markdown prefixes, and truncates long lines', () => {
  assert.equal(cleanTurnTitle('> quoted text\n\n## **修复** `登录` 问题'), '修复 登录 问题');
  assert.equal(cleanTurnTitle('> only quoted line\n> second line'), 'only quoted line');
  assert.equal(cleanTurnTitle('- 列表第一项\n第二行'), '列表第一项');
  assert.equal(cleanTurnTitle('1. 编号事项'), '编号事项');
  assert.equal(cleanTurnTitle('一二三四五六七八九十', 6), '一二三四五六…');
  assert.equal(cleanTurnTitle('   \n  '), '');
});

test('extractChatTurnAnchors keeps unique user turns, skips automation, and provides media fallbacks', () => {
  const rows = [
    userRow('u1', 'item-1', '第一轮提问'),
    userRow('u1-part2', 'item-1', '同一条消息的第二段'),
    assistantRow('a1', '回答一'),
    { ...userRow('auto-1', 'item-auto', '定时任务'), automation: { runId: 'r1' } },
    {
      key: 'u2',
      itemId: 'item-2',
      role: 'user',
      gap: 0,
      sections: [{ kind: 'markdown', title: '', summary: '', detail: '', image: 'img://1' }]
    },
    {
      key: 'u3',
      itemId: 'item-3',
      role: 'user',
      gap: 0,
      sections: [{ kind: 'attachment', title: 'report.pdf', summary: '', detail: '' }]
    },
    {
      key: 'u4',
      itemId: 'item-4',
      role: 'user',
      gap: 0,
      sections: [{ kind: 'tool', title: '', summary: '', detail: 'ignored' }]
    }
  ];
  const anchors = extractChatTurnAnchors(rows, {
    image: 'Image message',
    attachment: 'Attachment message',
    fallback: 'Turn'
  });
  assert.deepEqual(anchors, [
    { index: 0, turnNumber: 1, key: 'u1', title: '第一轮提问' },
    { index: 4, turnNumber: 2, key: 'u2', title: 'Image message' },
    { index: 5, turnNumber: 3, key: 'u3', title: 'Attachment message' },
    { index: 6, turnNumber: 4, key: 'u4', title: 'Turn' }
  ]);
});

test('shouldShowTurnScrubber respects threshold and ratio/index helpers clamp safely', () => {
  assert.equal(MIN_TURNS_FOR_SCRUBBER, 2);
  assert.equal(shouldShowTurnScrubber(0), false);
  assert.equal(shouldShowTurnScrubber(1), false);
  assert.equal(shouldShowTurnScrubber(2), true);
  assert.equal(shouldShowTurnScrubber(4), true);

  assert.equal(scrubberRatioForIndex(0, 1), 0);
  assert.equal(scrubberRatioForIndex(-2, 5), 0);
  assert.equal(scrubberRatioForIndex(2, 5), 0.5);
  assert.equal(scrubberRatioForIndex(99, 5), 1);

  assert.equal(scrubberIndexForRatio(0, 1), 0);
  assert.equal(scrubberIndexForRatio(-1, 5), 0);
  assert.equal(scrubberIndexForRatio(0.5, 5), 2);
  assert.equal(scrubberIndexForRatio(2, 5), 4);
  assert.equal(scrubberIndexForRatio(Number.NaN, 5), 0);
});

test('scrubberActiveTurnFromRow and sampleScrubberTicks track scroll position and cap ticks', () => {
  const rows = Array.from({ length: 20 }, (_, i) => userRow(`u${i + 1}`, `item-${i + 1}`, `第 ${i + 1} 轮`));
  const spaced = rows.flatMap((row, i) => [row, assistantRow(`a${i + 1}`, 'ok')]);
  const anchors = extractChatTurnAnchors(spaced);

  assert.equal(scrubberActiveTurnFromRow([], 5), 0);
  assert.equal(scrubberActiveTurnFromRow(anchors, 0), 0);
  assert.equal(scrubberActiveTurnFromRow(anchors, 1), 0);
  assert.equal(scrubberActiveTurnFromRow(anchors, 2), 1);
  assert.equal(scrubberActiveTurnFromRow(anchors, 100), 19);

  const ticks = sampleScrubberTicks(anchors, 8);
  assert.equal(ticks.length, 8);
  assert.equal(ticks[0].turnNumber, 1);
  assert.equal(ticks[ticks.length - 1].turnNumber, 20);
  assert.equal(ticks[0].ratio, 0);
  assert.equal(ticks[ticks.length - 1].ratio, 1);

  const small = sampleScrubberTicks(anchors.slice(0, 4), 8);
  assert.deepEqual(small.map(t => t.turnNumber), [1, 2, 3, 4]);
});

test('scrubber arc geometry curves subtly around the midpoint with one tick per turn', () => {
  const halfSpan = scrubberArcHalfSpan(8, 500);
  assert.equal(halfSpan, 112);
  assert.equal(scrubberArcHalfSpan(2, 500), 56);
  assert.equal(scrubberArcHalfSpan(3, 500), 76);
  assert.equal(scrubberArcHalfSpan(5, 500), 96);
  assert.ok(scrubberArcHalfSpan(10, 180) <= 62);

  const top = scrubberArcPoint(0, halfSpan, 18);
  const mid = scrubberArcPoint(0.5, halfSpan, 18);
  const bottom = scrubberArcPoint(1, halfSpan, 18);
  assert.ok(Math.abs(top.bowX) < 0.01);
  assert.ok(Math.abs(bottom.bowX) < 0.01);
  assert.ok(Math.abs(mid.bowX - 18) < 0.01);
  assert.ok(Math.abs(top.dy + halfSpan) < 0.01);
  assert.ok(Math.abs(mid.dy) < 0.01);
  assert.ok(Math.abs(bottom.dy - halfSpan) < 0.01);
  assert.ok(top.angleDeg < 0 && bottom.angleDeg > 0);
  assert.ok(Math.abs(top.angleDeg + bottom.angleDeg) < 0.01);

  assert.equal(sampleScrubberArcMarks(2, 56, 18).length, 2);
  assert.equal(sampleScrubberArcMarks(5, 96, 18).length, 5);
  assert.equal(sampleScrubberArcMarks(10, halfSpan, 18).length, 10);
  assert.equal(sampleScrubberArcMarks(30, halfSpan, 18, 24).length, 24);
  assert.ok(sampleScrubberArcMarks(4, 96, 18).every(mark => mark.isTurn === true));
  assert.equal(sampleScrubberArcMarks(1, halfSpan).length, 0);
});

test('anchored arc layout expands upward/downward from the current turn with compact spacing', () => {
  assert.equal(SCRUBBER_TICK_STEP, 12);
  // First turn: all others expand downward from dy = 0.
  const fromFirst = buildAnchoredArcMarks(4, 0, 12, 14);
  assert.deepEqual(fromFirst.map(m => m.dy), [0, 12, 24, 36]);
  assert.ok(Math.abs(fromFirst[0].bowX) < 0.001);
  assert.ok(fromFirst[3].bowX < 0);

  // Last turn: all others expand upward from dy = 0.
  const fromLast = buildAnchoredArcMarks(4, 3, 12, 14);
  assert.deepEqual(fromLast.map(m => m.dy), [-36, -24, -12, 0]);
  assert.ok(Math.abs(fromLast[3].bowX) < 0.001);
  assert.ok(fromLast[0].bowX < 0);

  // Middle turn: stays anchored at dy = 0 with neighbors on both sides.
  const fromMid = buildAnchoredArcMarks(5, 2, 12, 14);
  assert.deepEqual(fromMid.map(m => m.dy), [-24, -12, 0, 12, 24]);
  assert.ok(Math.abs(fromMid[2].bowX) < 0.001);
  assert.ok(Math.abs(fromMid[0].bowX - fromMid[4].bowX) < 0.01);
  assert.ok(Math.abs(fromMid[0].angleDeg + fromMid[4].angleDeg) < 0.01);

  // Step stays compact normally and compresses only when room is tight.
  assert.equal(scrubberTickStep(5, 0, 200, 200), 12);
  assert.equal(scrubberTickStep(5, 0, 200, 40), 10);
  assert.ok(Math.abs(scrubberAnchoredArcPoint(0, 56, 14).bowX) < 0.001);
});

test('ChatTurnScrubber and ChatPane wire fixed touch anchor, arc ticks, haptics, and release jump', () => {
  const scrubber = readFileSync(new URL('../entry/src/main/ets/ui/ChatTurnScrubber.ets', import.meta.url), 'utf8');
  const pane = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
  const moduleJson = readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8');

  assert.match(scrubber, /@kit\.SensorServiceKit/);
  assert.match(scrubber, /vibrator\.startVibration/);
  assert.match(scrubber, /HapticFeedback\.EFFECT_SOFT/);
  assert.match(scrubber, /buildAnchoredArcMarks/);
  assert.match(scrubber, /\.translate\(\{ x: this\.thumbTranslateX\(\), y: this\.thumbTranslateY\(\) \}\)/);
  assert.match(scrubber, /\.margin\(\{ top: this\.anchorHitTop\(\) \}\)/);
  assert.match(scrubber, /\.priorityGesture\([\s\S]*?PanGesture\(\{ fingers: 1, direction: PanDirection\.Vertical, distance: 1 \}\)/);
  assert.match(scrubber, /\.onActionUpdate\([\s\S]*?this\.updateDrag\(event\.offsetY\)/);
  assert.match(scrubber, /\.onActionEnd\([\s\S]*?this\.finishDrag\(true\)/);
  assert.match(scrubber, /\.onActionCancel\([\s\S]*?this\.finishDrag\(false\)/);
  assert.match(scrubber, /HitTestMode\.None/);
  assert.match(scrubber, /HitTestMode\.Block/);
  assert.match(scrubber, /app\.string\.chat_scrubber_turn_progress/);
  assert.doesNotMatch(scrubber, /Vertical track line/);
  assert.match(moduleJson, /ohos\.permission\.VIBRATE/);

  assert.match(pane, /if \(shouldShowTurnScrubber\(this\.turnAnchors\.length\)\)/);
  assert.match(pane, /onJump: \(anchor: ChatTurnAnchor\) => this\.jumpToTurn\(anchor\)/);
  assert.match(pane, /this\.scroller\.scrollToIndex\(targetListIndex, false, ScrollAlign\.START/);
  assert.match(pane, /scrubberBottomInset\(\)/);
  assert.match(pane, /this\.currentTurnIndex = \(this\.follow \|\| atEnd\) \?/);
});

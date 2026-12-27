import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import {
  automationDisclosureKey, automationTime, readAutomationMessage,
} from '../entry/src/main/ets/ui/models/AutomationMessage.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import {
  automationRowKey, sameTranscriptMessage, transcriptRows,
} from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { DisclosureState, detailKey } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';

const at = new Date(2026, 11, 27, 6, 3).getTime();
const instructions = '  运行 🕘\n检查任务  ';
const suffix = '\nprivate-context';
const run = {
  runId: 'run:1', automation: { id: 'a1', name: '定时检查' },
  trigger: 'scheduled', instructionsLength: instructions.length, scheduledFor: at - 3600000,
};
const message = (body = {}, props = {}) => ({
  itemId: 'u', sequence: 2, revision: 1, observedAt: at,
  body: { kind: 'message', role: 'user', origin: 'automation-run', automationRun: run,
    blocks: [{ type: 'text', text: '  运行 🕘' }, { type: 'text', text: '检查任务  ' + suffix }], ...body },
  ...props,
});
const project = (items, bot = true) =>
  transcriptRows(items.map(item => ({ item, sections: chatSections(item.body) })), bot);
const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8');
const ui = read('ets/ui/AutomationRunRow.ets');

test('host fields alone identify scheduled user messages, preserving the UTF-16 prefix and received text', () => {
  const input = message();
  const original = structuredClone(input);
  const [row] = project([input]);
  assert.deepEqual(row.automation, { runId: 'run:1', name: '定时检查', automationId: 'a1',
    instructionsLength: instructions.length, instructions, text: instructions + suffix, observedAt: at });
  assert.equal(row.itemId, 'u');
  assert.equal(row.copyText, undefined);
  assert.deepEqual(row.sections, []);
  assert.deepEqual(input, original);
  for (const length of [0, 1, instructions.length, 400]) {
    const entry = message({ automationRun: { ...run, instructionsLength: length, sharesTurn: true } });
    assert.equal(readAutomationMessage(entry).instructions, (instructions + suffix).slice(0, length));
  }
  const envelope = '──── From: orca:items ────\nSubject: test\n[Agent mail]';
  assert.equal(project([message({ blocks: undefined, text: envelope })])[0].automation.text, envelope);
  for (const blocks of [[], [{ type: 'file', path: 'log.txt' }]]) {
    assert.equal(project([message({ blocks, text: instructions })])[0].automation.text, instructions);
  }
  const ordinary = project([input], false)[0];
  assert.equal(ordinary.automation, undefined);
  assert.equal(ordinary.itemId, undefined);
  assert.ok(ordinary.copyText.includes('运行'));
  const [pasted] = project([message({ origin: undefined, automationRun: undefined })]);
  assert.equal(pasted.itemId, 'u');
  assert.equal(pasted.copyText, ordinary.copyText);
  assert.equal(pasted.automation, undefined);
});

test('missing, contradictory, queued, delegated and interactive messages keep their original entry', () => {
  for (const data of [
    undefined, null, [], {}, 'bad', { ...run, trigger: undefined },
    ...['manual', 'event', 'wait', 'Scheduled'].map(trigger => ({ ...run, trigger })),
    ...['', '  ', null, 9].map(runId => ({ ...run, runId })),
    ...[undefined, null, {}, { id: '', name: 'a' }, { id: 'a', name: '  ' }, { id: 1, name: 'ok' },
      { id: 'a', name: [] }].map(automation => ({ ...run, automation })),
    ...[undefined, null, NaN, -1, Infinity, 1.5, '2', Number.MAX_SAFE_INTEGER + 1]
      .map(instructionsLength => ({ ...run, instructionsLength })),
    ...[{ wait: { kind: 'deadline' } }, { home: 'delegate' }, { event: {} }, { toConversation: true },
      { sharesTurn: 1 }, { scheduledFor: 'x' }, { state: 'not_started' }, { status: 'queued' }]
      .map(extra => ({ ...run, ...extra })),
  ]) {
    const input = message({ automationRun: data });
    const [row] = project([input]);
    assert.equal(readAutomationMessage(input), undefined);
    assert.equal(row.automation, undefined);
    assert.equal(row.itemId, undefined, 'automation origin cannot rewind even on fallback');
    assert.ok(row.copyText.includes(suffix));
  }
  for (const body of [
    { origin: '' }, { origin: 'connector' }, { kind: 'queued' }, { role: 'assistant' }, { role: 'system' },
    { typedBy: { by: 'device' } }, { from: { kind: 'agent' } }, { asker: {} }, { itemOwner: {} },
    { carriedAskers: [] }, { actsFor: [] }, { triggeredBy: {} }, { botItems: [] }, { state: 'pending' },
    { dispatchState: 'pending' }, { questionId: 'pending' },
    { queued: true }, { queuedMessageId: 'q1' }, { automationRunNotStarted: {} }, { approval: {} },
    { resolution: {} }, { options: [] }, { question: 'ask' }, { blocks: [null] }, { blocks: [{ type: 'question' }] },
  ]) {
    assert.equal(readAutomationMessage(message(body)), undefined, JSON.stringify(body));
  }
  assert.equal(readAutomationMessage(message({}, { automationRunNotStarted: {} })), undefined);
  const [conflict] = project([message({ from: { kind: 'agent' },
    blocks: [...message().body.blocks, { type: 'file-ref', path: 'result.txt' }] })]);
  assert.equal(conflict.automation, undefined);
  assert.equal(conflict.sections.at(-1).detail, 'result.txt');
  assert.ok(conflict.copyText.includes(suffix));
});

test('time is available to details and accessibility, never a separate row even across minutes or days', () => {
  const label = (time, now = new Date(at)) => automationTime(time, '今天', '昨天', now);
  assert.equal(label(at), '今天 6:03');
  assert.equal(label(at, new Date(2026, 11, 28, 0, 1)), '昨天 6:03');
  const older = new Date(2025, 11, 31, 23, 59);
  assert.equal(label(older.getTime(), new Date(2026, 0, 1)), '昨天 23:59');
  assert.equal(label(older.getTime()), older.toLocaleDateString() + ' 23:59');
  const second = message({ automationRun: { ...run, runId: 'run:2' } }, { itemId: 'v', observedAt: at + 59000 });
  const third = message({ automationRun: { ...run, runId: 'run:3' } }, { itemId: 'w', observedAt: at + 3600000 });
  const rows = project([message(), second, third]);
  assert.ok(rows.every(row => !('showTime' in row)));
  assert.deepEqual(rows.map(row => row.automation.observedAt), [at, at + 59000, at + 3600000]);
  assert.deepEqual(rows.slice(1).map(row => row.gap), [3, 3]);
  assert.equal(new Set(rows.map(row => row.key)).size, 3);
  assert.equal(label(rows.at(-1).automation.observedAt), '今天 7:03');
  const reply = message({ role: 'assistant', origin: undefined, automationRun: undefined }, { itemId: 'reply' });
  assert.equal(project([message(), reply, second]).at(-1).automation.observedAt, at + 59000);
  for (const observedAt of [undefined, 0, -1, Infinity, NaN, 9e15, 'bad']) {
    const [row] = project([message({}, { observedAt })]);
    assert.ok(!('showTime' in row));
    assert.equal(row.automation.observedAt, undefined);
    assert.equal(label(row.automation.observedAt), '');
  }
});

test('a redacted header-only preview is replaced in place by live history, edits, pagination and removal', async () => {
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  const input = message({ automationRun: { ...run, automation: { ...run.automation,
    name: '任务 token=private-value', prompt: 'private-prompt' }, extras: 'private-run' },
    blocks: [...message().body.blocks, { type: 'image-ref', path: '/private-path', alt: '图片' }] });
  cache.write('host', 'chat', 'e', [input]);
  await cache.flush();
  assert.doesNotMatch(saved, /private-|运行|检查任务|scheduledFor|extras|prompt/);
  const restored = new ChatTailCache(saved).read('host', 'chat');
  const preview = restored.items[0];
  assert.match(preview.body.automationRun.automation.name, /凭证已省略/);
  assert.deepEqual(preview.body.blocks, [{ type: 'image-ref', name: '图片' }]);
  const timeline = new ChatTimeline();
  timeline.restorePreview('e', restored.items);
  const list = new KeyedDataSource(row => row.key, sameTranscriptMessage);
  const render = () => list.replace(project(timeline.ordered()));
  render();
  const first = list.getData(0);
  assert.equal(first.value.automation.text, '');
  const cursor = sequence => ({ epoch: 'e', sequence });
  const page = items => ({ epoch: 'e', sessionId: 'chat', items, hasOlder: true,
    window: { oldest: cursor(items[0].sequence), nextCursor: cursor(2) } });
  timeline.refreshTail(page([input]));
  render();
  assert.equal(list.getData(0), first);
  assert.equal(first.value.automation.instructions, instructions);
  assert.equal(first.value.sections[0].media.source, '/private-path');
  const before = first.value;
  for (const patch of [{ name: '修订' }, { runId: 'r2' }, { automationId: 'a2' }, { instructionsLength: 2 }, { instructions: 'changed' },
    { text: instructions }, { observedAt: at + 1000 }]) {
    assert.equal(sameTranscriptMessage(before, { ...before, automation: { ...before.automation, ...patch } }), false);
  }
  const older = message({ automationRun: { ...run, runId: 'older' } }, { sequence: 1, itemId: 'earlier' });
  assert.ok(timeline.prepend(page([older])));
  render();
  assert.equal(list.getData(1), first);
  assert.equal(first.value.gap, 3);
  assert.equal(sameTranscriptMessage(before, first.value), false);
  const edit = message({ automationRun: { ...run, automation: { ...run.automation, name: '修订' } } }, { revision: 2 });
  const apply = (sequence, items, removedItemIds = []) => timeline.apply({ items, cursor: cursor(sequence), removedItemIds });
  assert.ok(apply(3, [edit], ['earlier']));
  assert.equal(apply(2, [input]), false);
  render();
  assert.equal(list.getData(0), first);
  assert.equal(first.value.automation.name, '修订');
  assert.equal(first.value.gap, before.gap);
  assert.ok(apply(4, [], ['u']));
  render();
  assert.equal(list.totalCount(), 0);
  assert.ok(apply(5, [input]));
  render();
  assert.equal(list.getData(0).value.automation.instructions, instructions);
});

test('unsupported deliveries retain only sanitized fallback text, never event data, unsafe IDs or appended context', async () => {
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  const prefix = 'hello password=private-password';
  const bodies = [{ trigger: 'event', event: { text: 'private-event' } }, { trigger: 'manual' },
    { runId: 'private-id/path' }, { wait: { kind: 'deadline' } }, { home: 'private-delegate' }];
  const items = bodies.map((extra, i) => message({
    automationRun: { ...run, ...extra, instructionsLength: prefix.length },
    blocks: [{ type: 'text', text: prefix + suffix }],
  }, { itemId: String(i) }));
  items.push(message({ automationRun: { ...run, instructionsLength: -1 },
    blocks: [{ type: 'text', text: suffix }, { type: 'file_ref', path: 'private-file', filename: 'a.txt' }] }));
  cache.write('host', 'chat', 'e', items);
  await cache.flush();
  assert.doesNotMatch(saved, /private-|automationRun/);
  let restored = new ChatTailCache(saved).read('host', 'chat').items;
  cache.write('host', 'chat', 'e', restored);
  await cache.flush();
  restored = new ChatTailCache(saved).read('host', 'chat').items;
  const result = project(restored);
  assert.equal(result.length, items.length);
  assert.ok(result.slice(0, -1).every(row => !row.automation && row.copyText === 'hello password=[凭证已省略]'));
  assert.equal(result.at(-1).sections[0].summary, 'a.txt');
});

test('the actual disclosure toggles and copy source stay isolated by conversation and run across remounts', () => {
  const start = ui.indexOf('  private disclosureKey(');
  const methods = ui.slice(start, ui.indexOf('  @Builder', start));
  const js = ts.transpileModule('class Row {' + methods + '}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 },
  }).outputText;
  const Row = Function('automationDisclosureKey', js + '\nreturn Row;')(automationDisclosureKey);
  const disclosures = new DisclosureState();
  const mount = (session, runId) => {
    const value = project([message({ automationRun: { ...run, runId } })])[0];
    const component = Object.assign(new Row(), { row: { value }, conversation: detailKey('host', session),
      disclosures, full: false });
    component.aboutToAppear();
    return component;
  };
  const first = mount('one', 'run1');
  first.toggle();
  assert.equal(first.content(), instructions);
  first.full = true;
  assert.equal(first.content(), instructions + suffix);
  assert.equal(mount('one', 'run1').expanded, true);
  assert.equal(mount('two', 'run1').expanded, false);
  assert.equal(mount('one', 'run2').expanded, false);
  first.toggle();
  assert.equal(first.full, false);
  assert.equal(mount('one', 'run1').expanded, false);
  assert.equal(new Set([['one', 'a'], ['one', 'b'], ['two', 'a']].map(([s, i]) =>
    automationRowKey(s, i, 'run1'))).size, 3);
});

test('a compact native button keeps the bilingual suffix on one line and grows with font size', () => {
  const header = ui.slice(ui.indexOf('  header() {'), ui.indexOf('  details() {'));
  assert.match(header, /CompactStatusRow\(\{[\s\S]*chat_auto_ran_scheduled[\s\S]*chat_compact_scheduled_short/);
  assert.doesNotMatch(ui, /FlexWrap|flexBasis|\.height\(|showTime|TextAlign.Center|ui_check_circle/);
  assert.match(ui, /onSizeChange[\s\S]*px2fp/);
  assert.match(ui, /private label\(\)[\s\S]*this.timeLabel\(\)[\s\S]*chat_auto_collapse/);
  assert.match(ui, /details\(\) \{[\s\S]*Text\(this.timeLabel\(\)\)[\s\S]*if \(this.content\(\)\)/);
  const shared = read('ets/ui/primitives/CompactStatusRow.ets');
  assert.match(shared, /Text\(this.title\)[\s\S]*\.layoutWeight\(1\)[\s\S]*\.maxLines\(this.allowTwoLines \? 2 : 1\)/);
  assert.match(shared, /Text\(this.suffix\)[\s\S]*\.flexShrink\(0\)[\s\S]*\.maxLines\(1\)/);
  assert.match(ui, /Button\(\{ type: ButtonType.Normal \}\) \{\s*this.header\(\)[\s\S]*focusable\(true\)[\s\S]*accessibilityText[\s\S]*onClick\(\(\) => this.toggle\(\)\)/);
  assert.match(ui, /CopyTextButton\(\{ text: this.content\(\)/);
  assert.match(ui, /chat_auto_view_full/);
  assert.match(ui, /ui_calendar_clock/);
  assert.match(read('resources/base/media/ui_calendar_clock.svg'), /<svg/);
  assert.doesNotMatch(ui + read('ets/ui/models/AutomationMessage.ets'), /RuntimeRpc\.|AutomationRpc|onRewind|onQuote|runNow|\.send\(/);
});

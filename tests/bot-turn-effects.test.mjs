import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { canRouteBotItem } from '../entry/src/main/ets/ui/models/BotTurnEffects.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8');
const done = { uid: 'A', number: 27, title: '交付安装包', event: 'status', from: 'working', to: 'done', status: 'done' };
const other = { ...done, uid: 'B', number: 28, title: '复核版本' };
const made = { uid: 'A', number: 27, title: '准备构建', event: 'made', status: 'planned' };
const comment = { uid: 'A', number: 27, title: '交付安装包', event: 'commented', text: '构建完成' };
const owner = { botId: 'build', name: '构建 Bot' };
const item = (itemId, body, turn = 't') => ({
  itemId, body, turnScope: turn ? { kind: 'turn', turnItemId: turn } : { kind: 'thread' },
});
const note = (id, entries, turn, extra) => item(id, { kind: 'bot-item-note', by: 'bot', noteId: 'w42', entries, ...extra }, turn);
const reply = (id = 'reply', turn, extra) => item(id, { kind: 'message', role: 'assistant', text: '已处理', ...extra }, turn);
const user = (id, turn, extra) => item(id, { kind: 'message', role: 'user', text: '检查版本', ...extra }, turn);
const prepare = item => ({ item, sections: chatSections(item.body) });
const rows = (items, working = false, liveTurn = '', bot = true) => transcriptRows(items.map(prepare), bot, working, liveTurn);
const cards = rows => rows.flatMap(row => row.mail?.items ?? []);
const effects = rows => rows.flatMap(row => row.turnEffects ?? []);
const counts = rows => effects(rows).map(effect => [effect.kind, effect.items.length]);

const scheduled = (id = 'u', turn = 't') => user(id, turn, { origin: 'automation-run',
  automationRun: { runId: id, trigger: 'scheduled', sharesTurn: true, instructionsLength: 4,
    automation: { id: 'check', name: '检查版本' } } });
const tool = (extra = {}, turn = 't') =>
  item('tool', { kind: 'tool-call', name: 'Read', callId: 'call', state: 'completed', output: 'done', ...extra }, turn);

test('only a uniquely scoped completed tool moves under the trigger, including a thread opener linked by the host', () => {
  const trigger = scheduled();
  const turn = item('t', { kind: 'turn', state: 'completed', outcome: 'success', userItemId: 'u' }, '');
  const answer = reply('reply', 't', { text: '**完成**' });
  const original = [trigger, turn, tool(), answer];
  const before = structuredClone(original);
  for (const input of [original, [scheduled('u', ''), turn, tool(), answer], [trigger, tool(), answer]]) {
    const result = rows(input);
    assert.deepEqual(result.map(row => row.itemId), ['u', 'reply']);
    assert.equal(result[0].activities.length, 1);
    assert.equal(result[0].activities[0].sections[0].detail, '输出\ndone');
    assert.equal(result[1].sections[0].kind, 'markdown');
    assert.equal(result[1].copyText, '**完成**');
    assert.equal(sameTranscriptMessage(result[0], rows([trigger, tool({ output: 'new' }), answer])[0]), false);
  }
  assert.deepEqual(original, before);
  const both = rows([trigger, scheduled('u2'), turn, tool(), note('change', [done]), answer]);
  assert.equal(both.filter(row => row.automation).length, 2);
  assert.ok(both.some(row => row.activityTitle === '工具活动'));
  assert.deepEqual(both.flatMap(row => row.copyText || []), ['**完成**']);
  assert.deepEqual(counts(both), [['done', 1]]);
});

test('unsafe or uncertain automation activity remains visible, including silent and still-working turns', () => {
  const trigger = scheduled();
  const silent = reply('reply', 't', { text: 'NO_REPLY' });
  const visible = result => assert.ok(result.some(row => row.activityTitle === '工具活动' && row.activities?.length));
  for (const candidate of [
    tool({}, ''), tool({}, 'other'), tool({ state: undefined }), tool({ state: 'running' }), tool({ state: 'failed' }),
    tool({ isError: true }), tool({ endedAs: 'interrupted' }), tool({ exitCode: 1 }), tool({ editPatch: {} }),
    tool({ patch: '@@ -1 +1 @@\n-a\n+b' }), tool({ outputImagePaths: ['file.png'] }), tool({ question: '继续吗？' }),
    { ...tool(), turnScope: { kind: 'unknown', turnItemId: 't' } },
  ]) {
    visible(rows([trigger, candidate, silent]));
  }
  for (const extra of [user('human'), item('ask', { kind: 'question' }), item('approval', { kind: 'approval' }),
    item('t', { kind: 'turn', state: 'running' }, ''), item('t', { kind: 'turn', state: 'interrupted' }, ''),
    item('t', { kind: 'turn', state: 'completed', outcome: 'failed' }, ''),
    item('t', { kind: 'turn', state: 'completed', userItemId: 'another' }, ''),
    item('diff', { kind: 'diff', path: 'a.txt', patch: '@@ -1 +1 @@\n-a\n+b' })]) {
    visible(rows([trigger, extra, tool(), silent]));
  }
  visible(rows([scheduled('u', ''), tool(), silent]));
  visible(rows([trigger, tool(), reply()], true, 't'));
  visible(rows([trigger, tool(), reply()], true));
  visible(rows([user('legacy', 't', { origin: 'automation-run' }), tool({ state: 'failed' }), silent]));
});

test('a comment and an ownerless w note produce one completion without inventing delivery or question IDs', () => {
  const result = rows([note('comment', [comment]), note('status', [done]), reply()]);
  assert.deepEqual(counts(result), [['done', 1]]);
  assert.equal(cards(result).length, 0);
  assert.deepEqual(effects(result)[0].items[0], {
    uid: 'A', number: 27, title: '交付安装包', status: 'done', added: false, ownerBotId: undefined, itemEventId: undefined,
    history: ['Bot 评论了\n构建完成'],
  });
  assert.equal(result.at(-1).itemId, 'reply');
  assert.equal(result.at(-1).copyText, '已处理');
});

test('multiple done items use first-seen UID order and the latest title, status and route', () => {
  const result = rows([note('start', [{ ...done, status: 'working', to: 'working', title: '初稿' }, other]),
    reply(), note('end', [{ ...done, title: '终稿', number: 29 }], 't', { noteId: 'm900' })]);
  assert.equal(result.length, 1);
  assert.deepEqual(counts(result), [['done', 2]]);
  assert.deepEqual(effects(result)[0].items.map(i => [i.uid, i.number, i.title, i.itemEventId]),
    [['A', 29, '终稿', 'e900'], ['B', 28, '复核版本', undefined]]);
});

test('mixed and nonterminal statuses are updates, including a late change to the same UID', () => {
  for (const status of ['canceled', 'working', 'waiting', 'needs_you', 'planned']) {
    const change = { ...other, to: status, status };
    assert.deepEqual(counts(rows([note('n', [done, change]), reply()])), [['updated', 2]]);
    assert.deepEqual(counts(rows([note('n', [other]), reply(), note('late', [change])])), [['updated', 1]]);
  }
});

test('made takes priority for an item completed in the same turn, including across notes', () => {
  assert.deepEqual(counts(rows([note('new', [made, done]), reply()])), [['added', 1]]);
  const result = rows([note('new', [made]), reply(), note('late', [done])]);
  assert.deepEqual(counts(result), [['added', 1]]);
  assert.equal(effects(result)[0].items[0].status, 'done');
  assert.deepEqual(counts(rows([note('new', [made, done, other]), reply()])), [['done', 2]]);
  assert.deepEqual(counts(rows([note('new', [made, other]), reply()])), [['updated', 2]]);
});

test('owner/worker/run updates, missing UID or by, and cached summaries stay standalone', () => {
  const cached = note('cache', undefined, 't', { by: undefined });
  cached.previewMail = { sender: '任务项', icon: 'items', subject: '更新', detail: '缓存', items: [done] };
  const input = [note('owner', [done], 't', { by: 'owner' }), note('agent', [done], 't', { by: { title: 'worker' } }),
    note('run', [done], 't', { run: { id: 'automation' } }), note('unknown', [done], 't', { by: undefined }),
    note('number', [{ ...done, uid: undefined }]), cached];
  for (const bot of [true, false]) {
    const result = rows([...input, reply()], false, '', bot);
    assert.equal(cards(result).length, input.length);
    assert.deepEqual(effects(result), []);
  }
});

test('file and image comments stay visible beside completion of the same UID and inside mixed notes', () => {
  for (const attachment of [{ text: '@"/tmp/agent-session-attachments/abc/测试 产物.hap"' },
    { text: '@D:\\Orca\\agent-session-attachments\\abc\\debug.hap' }, { text: '', images: [{ path: 'photo.png' }] }]) {
    const media = { ...comment, ...attachment };
    for (const notes of [[note('file', [media]), note('move', [done])], [note('mixed', [media, done])]]) {
      const result = rows([...notes, reply()]);
      assert.deepEqual(counts(result), [['done', 1]]);
      assert.equal(cards(result).length, 1);
      assert.equal(cards(result)[0].entries[0].event, 'commented');
      if (attachment.text) assert.ok(cards(result)[0].detail.includes(attachment.text));
    }
    const siblings = rows([note('mixed', [other, media]), reply()]);
    assert.deepEqual(cards(siblings).map(i => i.uid), ['A']);
    assert.deepEqual(effects(siblings)[0].items.map(i => i.uid), ['B']);
    const protectedStatus = rows([note('media', [{ ...done, ...attachment }]), reply()]);
    assert.equal(cards(protectedStatus).length, 1);
    assert.deepEqual(effects(protectedStatus), []);
  }
});

test('questions survive a sibling update and never count as changes on their own', () => {
  const asking = { ...done, to: 'needs_you', status: 'needs_you' };
  const question = { ...comment, question: { id: 'e99', text: '可以发布吗？' } };
  for (const entries of [[question], [asking, question], [comment, asking], [{ ...asking, questionId: 'e99' }]]) {
    const only = rows([note('ask', entries), reply()]);
    assert.deepEqual(effects(only), []);
    assert.equal(cards(only).length, 1);
    const mixed = rows([note('mixed', [other, ...entries]), reply()]);
    assert.deepEqual(cards(mixed).map(i => i.uid), ['A']);
    assert.deepEqual(counts(mixed), [['done', 1]]);
    assert.equal(effects(mixed)[0].items[0].uid, 'B');
  }
  const [card] = cards(rows([note('mixed', [other, asking, question], 't', { owner }), reply()]));
  assert.equal(card.questionId, 'e99');
  assert.equal(card.questionText, '可以发布吗？');
  assert.equal(card.ownerBotId, owner.botId);
});

test('splitting a delivered note keeps its event only on the original first item', () => {
  const ask = { ...comment, question: { id: 'e86', text: '要继续吗？' } };
  for (const [entries, cardEvent, changeEvent] of [
    [[ask, other], 'e42', undefined], [[other, ask], undefined, 'e42'],
  ]) {
    const result = rows([note('mixed', entries, 't', { noteId: 'm42' }), reply()]);
    assert.equal(result[0].mail.itemEventId, cardEvent);
    assert.equal(cards(result)[0].questionId, 'e86');
    assert.equal(effects(result)[0].items[0].itemEventId, changeEvent);
  }
});

test('working suppresses the unfinished tail and live turn without losing earlier completed replies', () => {
  const before = [note('n0', [done], 'old'), reply('r0', 'old')];
  const now = [user('u'), note('n1', [other]), reply('r1')];
  const live = rows([...before, ...now], true);
  assert.deepEqual(live.filter(row => row.turnEffects).map(row => row.itemId), ['r0']);
  assert.deepEqual(cards(live).map(i => i.uid), ['B']);
  assert.deepEqual(counts(rows([...before, ...now])), [['done', 1], ['done', 1]]);
  assert.deepEqual(counts(rows([...before, ...now], true, 'old')), []);
  const quiet = reply('quiet', 'quiet', { text: 'NO_REPLY' });
  assert.equal(cards(rows([...before, quiet], true)).length, 1, 'a hidden sentinel cannot displace the visible tail');
  for (const record of [{ kind: 'turn', state: 'running' },
    { kind: 'status', turnLifecycle: { turnId: 'live', state: 'running' } }]) {
    assert.equal(cards(rows([item('t', record, ''), ...now])).length, 1);
  }
});

test('only the last reply in the same turn and real user segment receives the change', () => {
  const result = rows([note('n', [done]), reply('first'), reply('other', 'another'), reply('last')]);
  assert.deepEqual(result.filter(row => row.turnEffects).map(row => row.itemId), ['last']);
  const unmatched = [note('n', [done]), reply('other', 'another')];
  assert.equal(cards(rows(unmatched)).length, 1);
  assert.equal(cards(rows([note('n', [done]), user('new'), reply()])).length, 1);
  assert.equal(cards(rows([reply(), user('new'), note('late', [done])])).length, 1);
  for (const auto of [{ from: { kind: 'agent' } }, { origin: 'automation-run' }, { automationRun: {} }]) {
    assert.deepEqual(counts(rows([note('n', [done]), user('auto', 'other', auto), reply()])), [['done', 1]]);
  }
  assert.equal(cards(rows([note('n', [done])])).length, 1);
});

test('unscoped notes require an immediately preceding reply or contiguous change chain', () => {
  const one = note('one', [done], '');
  const two = note('two', [other], '');
  for (const turn of ['t', '']) {
    const answer = reply('r', turn);
    assert.deepEqual(counts(rows([answer, one, two])), [['done', 2]]);
    assert.equal(cards(rows([answer, one, reply('later', turn)])).length, 1);
    assert.equal(cards(rows([one, answer])).length, 1);
    assert.equal(cards(rows([answer, user('later', ''), one])).length, 1);
    assert.equal(cards(rows([answer, item('tool', { kind: 'tool-call', name: 'Read' }, ''), one])).length, 1);
    assert.equal(cards(rows([answer, note('comment', [comment], ''), one])).length, 2);
  }
});

test('owner groups are independent, including in ordinary sessions with a known owner', () => {
  const input = [note('a', [done], 't', { owner }), note('b', [made], 't', { owner: { botId: 'other' } }),
    note('c', [done]), reply()];
  for (const bot of [true, false]) {
    const result = rows(input, false, '', bot);
    assert.deepEqual(counts(result), [['done', 1], ['added', 1], ['done', 1]]);
    assert.deepEqual(effects(result).map(e => e.items[0].ownerBotId), ['build', 'other', undefined]);
    assert.equal(result.length, 1);
  }
});

test('silent, receipt, running, special-image and non-final replies cannot hide status cards', () => {
  const changes = note('n', [done]);
  for (const extra of [{ text: 'NO_REPLY' }, { state: 'running' }, { resolution: { state: 'accepted' } },
    { blocks: [{ type: 'text', text: '结果', presentation: 'generated-image' }] },
    { blocks: [{ type: 'text', text: '结果', presentation: 'image-operation' }] },
    { text: '', blocks: [{ type: 'file', path: 'package.hap' }] }]) {
    const result = rows([changes, reply('final', 't', extra)]);
    assert.equal(cards(result).length, 1);
    assert.deepEqual(effects(result), []);
  }
  const followed = rows([reply(), changes, item('tool', { kind: 'tool-call', name: 'Read' })]);
  assert.deepEqual(counts(followed), [['done', 1]]);
  assert.equal(followed.at(-1).activityTitle, '工具活动');
});

test('a split assistant row attaches exactly once to the last image without copy text', () => {
  const result = rows([note('n', [done]), reply('r', 't', { blocks: [
    { type: 'text', text: '前文' }, { type: 'tool-call', name: 'Read' }, { type: 'image', path: '/tmp/a.jpg' },
  ] })]);
  assert.deepEqual(counts(result), [['done', 1]]);
  assert.equal(result.at(-1).sections[0].image, true);
  assert.equal(result.at(-1).copyText, undefined);
  assert.equal(result.at(-1).turnEffects.length, 1);
  assert.equal(result[0].turnEffects, undefined);
});

test('a late note, replacement and removal redraw the same reply, identical projection does not', () => {
  const answer = prepare(reply());
  const project = entries => transcriptRows([answer, ...entries.map(prepare)], true);
  const data = new KeyedDataSource(row => row.key, sameTranscriptMessage);
  const changed = [];
  data.registerDataChangeListener({ onDataAdd() {}, onDataChange: i => changed.push(i) });
  data.replace(project([]));
  const original = data.getData(0);
  data.replace(project([note('n', [done])]));
  data.replace(project([note('n', [done])]));
  assert.deepEqual(changed, [0]);
  data.replace(project([note('n', [{ ...done, title: '新版' }])]));
  assert.equal(original.value.turnEffects[0].items[0].title, '新版');
  data.replace(project([]));
  assert.deepEqual(changed, [0, 0, 0]);
  assert.equal(data.getData(0), original);
  assert.equal(original.value.turnEffects, undefined);
});

// Exercise the actual component's label and sheet callbacks with in-memory resources, without ArkUI.
const ui = read('ets/ui/BotTurnEffects.ets');
function sheetFor(locale) {
  const strings = JSON.parse(read('resources/' + locale + '/element/string.json')).string;
  const lookup = new Map(strings.map(({ name, value }) => ['app.string.' + name, value]));
  const source = [
    ui.slice(ui.indexOf('function effectLabel'), ui.indexOf('@Component')),
    'class Sheet {', ui.slice(ui.indexOf('  private label('), ui.indexOf('  @Builder')), '}',
  ].join('\n');
  const js = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const Sheet = Function('$r', 'localized', 'localizedArgs', 'canRouteBotItem', js + '\nreturn Sheet;')(
    key => lookup.get(key), value => value, (format, count) => format.replace('%d', count), canRouteBotItem);
  return new Sheet();
}

test('localized footer labels follow the summary kind and count distinct items in both languages', () => {
  const zh = sheetFor('base');
  const en = sheetFor('en_US');
  for (const [kind, prefix] of [['added', '已添加'], ['done', '已完成'], ['updated', '已更新']]) {
    for (const count of [1, 2]) {
      zh.effects = en.effects = [{ kind, items: [done, other].slice(0, count) }];
      assert.equal(zh.sheetTitle(), prefix + ' ' + count + ' 个事项');
      assert.equal(en.sheetTitle(), count + (count === 1 ? ' item ' : ' items ') + kind);
    }
  }
  en.effects = [{ kind: 'added', items: [made] }, { kind: 'done', items: [other] }];
  assert.equal(en.sheetTitle(), '1 item added, 1 item done');
  assert.deepEqual(en.items(), [made, other]);
  assert.equal(en.label(), '2 items updated');
  assert.equal(en.action(), '');
  zh.effects = [{ kind: 'done', items: [done] }];
  assert.equal(zh.label(), done.title);
  assert.equal(zh.action(), '已完成');
  zh.effects = [{ kind: 'added', items: [{ ...made, added: true }] }];
  assert.equal(zh.action(), '已添加');
  zh.effects = [{ kind: 'updated', items: [comment] }];
  assert.equal(zh.action(), 'Bot 评论了');
});

test('even one change opens the sheet first, then navigates once after closing, if still authorized', () => {
  assert.match(ui, /\.onClick\(\(\) => \{ this\.sheetOpen = true; \}\)\s*\.bindSheet/);
  assert.match(ui, /onDisappear: \(\) => this\.sheetClosed\(\)/);
  assert.match(ui, /\.onClick\(\(\) => this\.selectItem\(item\)\)/);
  assert.match(ui, /preferType: SheetType\.BOTTOM/);
  assert.match(ui, /accessibilityText\(this\.label\(\) .*this\.sheetTitle\(\)\)/);
  const footer = ui.slice(ui.indexOf('  build()'));
  assert.match(footer, /minHeight: 30 \}\)\.padding\(0\)/);
  assert.doesNotMatch(footer, /minHeight: 44|top: 12|bottom: 12/);
  assert.match(ui, /ui_chevron_right'\), iconSize: 12, tint: \$r\('app\.color\.orca_muted'\)/);
  const calls = [];
  const sheet = Object.assign(sheetFor('base'), {
    canOpenItem: true, botChat: false, sheetOpen: true, onOpenItem: (...params) => calls.push(params),
  });
  const [item] = effects(rows([note('n', [done], 't', { owner }), reply()]))[0].items;
  sheet.selectItem({ ...item, ownerBotId: undefined });
  assert.equal(sheet.sheetOpen, true);
  sheet.selectItem(item);
  assert.equal(sheet.sheetOpen, false);
  assert.equal(calls.length, 0);
  sheet.sheetClosed();
  sheet.sheetClosed();
  assert.deepEqual(calls, [[27, undefined, 'A', 'build', undefined]]);
  sheet.sheetOpen = true;
  sheet.botChat = true;
  sheet.selectItem({ ...item, ownerBotId: undefined });
  assert.equal(sheet.sheetOpen, false);
  sheet.canOpenItem = false;
  sheet.sheetClosed();
  assert.equal(calls.length, 1);
});

test('same-turn links and repeated comments share one update across worker mail, tools and streaming', () => {
  const change = { ...comment, number: 149, status: 'working' };
  const input = [
    note('linked', [{ ...change, event: 'linked', text: '' }], 't', { owner }),
    item('worker', { kind: 'agent-start', worker: { name: 'Pi' }, task: '验证' }),
    note('c1', [change], 't', { owner }),
    item('tool', { kind: 'tool-call', name: 'Read' }),
    note('c2', [change], 't', { owner }),
    note('c3', [{ ...change, text: '回归通过' }], 't', { owner }),
    reply()
  ];
  const original = structuredClone(input);
  for (const active of [rows(input, true, 't'), rows(input.slice(0, -1)), rows(input, true)]) {
    assert.deepEqual(effects(active), []);
    const notices = cards(active);
    assert.equal(notices.length, 1);
    assert.match(notices[0].action, /添加了关联.*评论了/);
    assert.equal(notices[0].detail.match(/构建完成/g).length, 1);
    assert.match(notices[0].detail, /回归通过/);
  }
  const result = rows(input);
  assert.deepEqual(counts(result), [['updated', 1]]);
  const [summary] = effects(result)[0].items;
  assert.equal(summary.ownerBotId, owner.botId);
  assert.equal(summary.number, 149);
  assert.equal(summary.event, 'commented');
  assert.deepEqual(summary.history, ['构建 Bot 添加了关联', '构建 Bot 评论了\n构建完成', '构建 Bot 评论了\n回归通过']);
  assert.equal(cards(result).length, 0);
  assert.ok(result.some(row => row.activityTitle === '工具活动'));
  assert.ok(result.some(row => row.mail?.sender === 'Pi'));
  assert.equal(result.at(-1).copyText, '已处理');
  assert.deepEqual(input, original);
});

test('ordinary updates never swallow owner answers, another turn, attachments, asks or identical UIDs on other Bots', () => {
  const differentOwner = { ...owner, botId: 'other' };
  const withFile = { ...comment, text: '@"/tmp/agent-session-attachments/abc/release.hap"' };
  const question = { ...comment, question: { id: 'e40', text: '确认吗？' } };
  const input = [
    note('a', [comment], 't', { owner }), note('b', [comment], 't', { owner: differentOwner }),
    note('old', [comment], 'old', { owner }), note('owner', [comment], 't', { by: 'owner', owner }),
    note('file', [withFile], 't', { owner }), note('ask', [question], 't', { owner }),
    note('edit', [{ ...comment, event: 'edited' }], 't', { owner }), reply()
  ];
  assert.equal(cards(rows(input, true)).length, 6);
  const result = rows(input);
  assert.equal(cards(result).length, 4);
  assert.ok(cards(result).some(item => item.questionId === 'e40'));
  assert.ok(cards(result).some(item => item.entries?.[0].text?.includes('release.hap')));
  assert.deepEqual(effects(result).map(group => group.items[0].ownerBotId), ['build', 'other']);
  assert.equal(effects(result)[0].items[0].event, 'edited');
  assert.equal(cards(rows([note('before', [comment]), user('human'), note('after', [comment])])).length, 2);
});

test('thread notes without a turn key combine locally across tools but never cross speech or a turn boundary', () => {
  const first = note('link', [{ ...comment, event: 'linked' }], '');
  const next = note('comment', [comment], '');
  const tool = item('tool', { kind: 'tool-call', name: 'Read' }, '');
  const result = rows([first, tool, next, reply()]);
  assert.equal(cards(result).length, 1);
  assert.match(cards(result)[0].action, /关联.*评论/);
  assert.deepEqual(effects(result), []);
  for (const boundary of [user('user', ''), reply('r', ''), item('t2', { kind: 'turn', state: 'running' }, '')]) {
    assert.equal(cards(rows([first, boundary, next])).length, 2);
  }
});

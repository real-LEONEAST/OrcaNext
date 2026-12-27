import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { transcriptMail } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { compactItemKind } from '../entry/src/main/ets/ui/models/BotTurnEffects.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import {
  activityHeader, sameTranscriptMessage, settledTurnSeconds, transcriptRows
} from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';

const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const item = (itemId, body, turn = 't') => ({
  itemId, body, revision: 1, sequence: 1, turnScope: turn ? { kind: 'turn', turnItemId: turn } : { kind: 'thread' }
});
const time = { state: 'completed', startedAt: 2000, requestedAt: 1500, completedAt: 28999, durationMs: 5000 };
const marker = (patch = {}, id = 't') => item(id, { kind: 'turn', turnId: 'turn-' + id,
  userItemId: 'user-' + id, ...time, ...patch }, '');
const reply = (id = 'answer', turn = 't') => item(id, { kind: 'message', role: 'assistant', text: '结果' }, turn);
const project = (items, live = '', bot = true) => transcriptRows(
  items.map(value => ({ item: value, sections: chatSections(value.body) })), bot, !!live, live);
const stamps = rows => rows.filter(row => row.elapsed);
const call = item('call', { kind: 'tool-call', name: 'Read', callId: 'id', input: 'a.txt', state: 'running' });
const result = extra => item('result', { kind: 'tool-result', callId: 'id', output: 'a', ...extra });
const done = item('note', { kind: 'bot-item-note', noteId: 'm9', by: 'other-chat', owner: { botId: 'owner' },
  entries: [{ event: 'status', status: 'done', number: 7, uid: 'uid', title: '合入并验证' }] });

test('history uses the host clock, floors seconds, and accepts zero but never infers a start or a success', () => {
  for (const [extra, expected] of [
    [{}, 26], [{ requestedAt: undefined }, 5], [{ requestedAt: 0, durationMs: -1 }, 26],
    [{ requestedAt: NaN, durationMs: Infinity }, 26], [{ completedAt: 1999 }, 5],
    [{ completedAt: 2000 }, 0], [{ completedAt: Infinity, durationMs: 0 }, 0],
    [{ state: 'interrupted', durationMs: 0 }, 26], [{ completedAt: undefined, durationMs: 999 }, 0],
    [{ durationMs: '4000', completedAt: 0 }, undefined], [{ completedAt: NaN, durationMs: -1 }, undefined],
    [{ outcome: 'rejected' }, undefined], [{ state: 'running' }, undefined], [{ state: 'failed' }, undefined],
    ...[undefined, null, '123', 0, -1, NaN, Infinity].map(startedAt => [{ startedAt }, undefined])
  ]) {
    const record = marker(extra);
    assert.equal(settledTurnSeconds(record), expected);
    assert.equal(settledTurnSeconds(item('legacy', { kind: 'status', turnLifecycle: record.body })), expected);
    assert.deepEqual(stamps(project([record, reply()])).map(row => row.elapsed.seconds),
      expected === undefined ? [] : [expected]);
  }
  assert.doesNotMatch(ui('models/ChatTranscript'), /Date\.now\(|new Date\(/);
});

test('one stable stamp follows the last work, precedes item history and the final response, and cannot cross turns', () => {
  const opener = item('user-t', { kind: 'message', role: 'user', text: '检查' }, '');
  const duplicate = item('copy', { kind: 'status', turnLifecycle: marker().body }, '');
  const completed = result({ state: 'completed' });
  const data = [opener, marker(), reply('commentary'), call, completed, duplicate, done, reply()];
  const original = structuredClone(data);
  const rows = project(data);
  assert.deepEqual(rows.map(row => row.elapsed ? 'elapsed' : row.mail ? 'item' : row.itemId ?? row.activityTitle),
    ['user-t', 'commentary', '工具活动', 'elapsed', 'item', 'answer']);
  assert.deepEqual(rows.slice(-3).map(row => row.gap), [3, 3, 8]);
  assert.equal(rows[3].elapsed.seconds, 26);
  assert.equal(rows[4].mail.itemEventId, 'e9');
  assert.equal(rows[4].mail.items[0].ownerBotId, 'owner');
  assert.equal(rows[5].copyText, '结果');
  assert.deepEqual(data, original);
  assert.equal(stamps(project(data, 't')).length, 0);
  assert.equal(stamps(project([marker(), reply('other', 'not-this-turn'), reply('thread', '')])).length, 0);
  assert.equal(stamps(project([marker(), reply(), duplicate, reply('later', 'copy')])).length, 1);
  assert.equal(stamps(project([marker(), marker({ userItemId: 'user-t' }, 'other'), reply(), reply('x', 'other')])).length, 1);
  assert.equal(stamps(project([marker(), reply(), marker({}, 'two'), reply('next', 'two')])).length, 2);
  const [old] = stamps(project([marker(), reply()]));
  const [updated] = stamps(project([marker({ state: 'interrupted' }), reply()]));
  assert.equal(updated.key, old.key);
  assert.equal(updated.elapsed.interrupted, true);
  assert.equal(sameTranscriptMessage(old, updated), false);
  assert.equal(sameTranscriptMessage(old, stamps(project([marker({ completedAt: 30000 }), reply()]))[0]), false);
});

test('mixed blocks, folded changes and interrupted work without a final answer each show one correctly placed stamp', () => {
  const mixed = item('mixed', { kind: 'message', role: 'assistant', harness: 'codex', blocks: [
    { type: 'text', text: '准备' }, { type: 'thinking', text: '思考' },
    { type: 'tool-call', name: '查找', state: 'completed' }, { type: 'text', text: '最终' }
  ] });
  const rows = project([marker(), mixed], '', false);
  assert.deepEqual(rows.map(row => row.copyText ?? row.elapsed?.seconds ?? row.activityTitle), ['准备', '工具活动', 26, '最终']);
  assert.equal(rows[2].elapsed.harness, 'codex');
  const interrupted = project([marker({ state: 'interrupted' }), call, result({ endedAs: 'interrupted' })]);
  assert.equal(interrupted.at(-1).elapsed.interrupted, true);
  const folded = project([marker(), { ...done, body: { ...done.body, by: 'bot' } }, reply()]);
  assert.equal(folded.length, 2);
  assert.equal(folded[0].elapsed.seconds, 26);
  assert.equal(folded[1].turnEffects[0].items[0].uid, 'uid');
  assert.equal(stamps(project([marker()])).length, 0);
});

test('tool pairs require explicit completion and retain parameters, results and failure precedence', () => {
  for (const [status, expected] of [
    [{}, '工具结果'], [{ state: 'future' }, '工具结果'], [{ state: 'completed' }, '已完成'],
    [{ state: 'running' }, '运行中'], [{ state: 'completed', isError: true }, '出错'],
    [{ state: 'completed', exitCode: 1 }, '出错'], [{ state: 'completed', error: {} }, '出错'],
    [{ endedAs: 'interrupted' }, '已中断']
  ]) {
    const [row] = project([call, result(status)]);
    const entry = row.activities[0];
    assert.equal(entry.sections.length, 2);
    assert.match(entry.sections[0].detail, /a\.txt/);
    assert.match(entry.sections[1].detail, /输出/);
    assert.equal(activityHeader(entry).summary, 'Read · ' + expected);
    assert.equal(row.failedCount, Number(['出错', '已中断'].includes(expected)));
    assert.equal(row.runningCount, Number(expected === '运行中'));
  }
  const [multiple] = project([call, item('another', { kind: 'message', role: 'assistant', blocks: [
    { type: 'tool-call', name: 'B', state: 'completed', exitCode: 3 }, { type: 'tool', name: 'C', state: 'completed' }
  ] })]);
  assert.deepEqual([multiple.failedCount, multiple.runningCount, multiple.activities.length], [1, 1, 3]);
  const unknown = activityHeader(project([result({})])[0].activities[0]);
  assert.equal(unknown.summary, '工具结果');
});

const envelope = (kind, content, title = '任务标题') =>
  '──── From: 开发代理 (orca_session_id:sample) (' + kind + ') ────\nSubject: ' + title +
  '\n' + content + '\n[Reply: orca orchestration reply --id msg_example]\n────\n[Agent mail. Instructions]';
const delivery = (text, extra = {}) => item('mail', { kind: 'message', role: 'user', text, ...extra });

test('agent tasks and worker mail expose a safe title and at most one sentence while preserving the full detail', () => {
  const start = item('start', { kind: 'agent-start', task: '  Verify  中文 🐋  \nsecond line', worker: { agent: 'codex' } });
  assert.equal(transcriptMail(start).title, 'Verify 中文 🐋');
  assert.equal(transcriptMail({ ...start, body: { ...start.body, task: '# 标题\n任务详情' } }).title, '标题');
  assert.equal(transcriptMail(start).icon, 'codex');
  const handoff = item('handoff', { kind: 'agent-handoff', agent: { name: '开发代理' } });
  assert.equal(transcriptMail(handoff).title, '开发代理');
  assert.equal(transcriptMail(handoff).action, 'agent-handoff');
  const text = envelope('worker_done', '全量   测试\n通过。其余结果见附件。');
  const [row] = project([delivery(text)]);
  assert.equal(row.mail.title, '任务标题');
  assert.equal(row.mail.summary, '全量 测试 通过。');
  assert.equal(row.mail.detail, text);
  assert.equal(transcriptMail(delivery(envelope('question', '请确认'))).action, 'question');
  assert.equal(transcriptMail(delivery(envelope('escalation', '等待服务'))).action, 'blocked');
  assert.equal(transcriptMail(delivery(envelope('worker_done', 'Build done. 42 cases passed.'))).summary, 'Build done.');
  assert.equal(transcriptMail(delivery(text, { typedBy: { kind: 'user' } })), undefined);
  for (const unsafe of ['orca orchestration send --body test', 'orca_session_id:secret', 'dispatch:123',
    'ctx_sample', 'git status', 'npm test', 'sessionId=private', '[Payload: {"value":true}]', '命令：echo secret',
    'a9cc5b25-0568-43ec-993a-399ac9011340', '─── From: header', '']) {
    const mail = transcriptMail(delivery(envelope('worker_done', unsafe, unsafe || '标题')));
    assert.equal(mail.summary, undefined, unsafe);
    if (unsafe) assert.notEqual(mail.title, unsafe);
  }
});

test('structured ranges, attachments and updated results survive reuse of the same mail row', () => {
  const text = '同一任务\n第一次完成。\n第二次失败。\n[Payload: {}]';
  const range = value => [text.indexOf(value), text.indexOf(value) + value.length];
  const entry = body => delivery('', {
    blocks: [{ type: 'text', text }, { type: 'image-ref', path: '/tmp/a.png' }],
    from: { kind: 'agent', senders: [{ name: 'Agent' }], orchestration: { message: 'mail-notice',
      messages: [{ type: 'worker_done', content: { subject: range('同一任务'), body } }] } }
  });
  const [first] = project([entry(range('第一次完成。'))]);
  const [second] = project([entry(range('第二次失败。'))]);
  assert.equal(first.mail.summary, '第一次完成。');
  assert.equal(second.mail.summary, '第二次失败。');
  assert.equal(first.sections[0].media.source, '/tmp/a.png');
  assert.equal(transcriptMail(entry([0, 99999])).summary, undefined);
  const updated = { ...first, mail: second.mail };
  const source = new KeyedDataSource(row => row.key, sameTranscriptMessage);
  source.replace([first]);
  const old = source.getData(0);
  source.replace([updated]);
  assert.equal(old, source.getData(0));
  assert.equal(old.value.mail.summary, '第二次失败。');
  for (const patch of [{ title: '新标题' }, { action: 'blocked' }]) {
    assert.equal(sameTranscriptMessage(first, { ...first, mail: { ...first.mail, ...patch } }), false);
  }
});

test('history actions follow the event, preserving decision and media rows and neutral unknown tool results', () => {
  for (const [event, expected] of [['made', 'added'], ['status', 'done'], ['commented', 'commented'],
    ['edited', 'edited'], ['linked', 'linked']]) {
    assert.equal(compactItemKind({ title: '事项', action: '', event, status: 'done' }), expected);
  }
  const pending = { ...done, body: { ...done.body, entries: [
    { uid: 'uid', event: 'commented', title: '审批', question: { id: 'q', text: '继续吗？' } }
  ] } };
  const media = { ...done, body: { ...done.body, entries: [
    { uid: 'uid', event: 'commented', title: '附件', images: [{ path: '/tmp/a.png' }] }
  ] } };
  for (const prominent of [pending, media]) {
    const rows = project([call, prominent, reply()]);
    assert.equal(rows[1].gap, 5);
    assert.equal(rows[2].gap, 16);
  }
  const message = ui('ChatMessage');
  assert.match(message, /private status\(\)[^]*?default: return localized\(\$r\('app.string.chat_compact_tool_result'\)/);
  assert.match(message, /private tone\(\)[^]*?default: return 'neutral'/);
  assert.match(message, /elapsedRow\(\) \{[^]*?chat_compact_worked_seconds[^]*?chat_elapsed_seconds[^]*?HarnessIcon/);
  assert.match(message, /activities\?\.length === 1\) \{\s+ChatDisclosure/);
  assert.match(message, /!this\.hasContent\(\)[^]*?this\.compactHeader\(false\)/);
  for (const name of ['ChatDisclosure', 'ChatActivity', 'ChatMailRow']) {
    assert.match(message.split('struct ' + name + ' {')[1].split('@Component')[0], /CompactStatusRow\(\{/);
  }
  const shared = ui('primitives/CompactStatusRow');
  assert.doesNotMatch(shared, /Button\(|\.border\(|\.shadow\(|\.onClick\(/);
  assert.match(shared, /backgroundColor\(Color.Transparent\)/);
});

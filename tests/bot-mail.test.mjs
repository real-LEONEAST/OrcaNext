import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { agentMail } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';

const address = 'orca_session_id:1edf7b1d-d5f7-4dc2-9fd7-28244690d588';
const observedAt = 1796465560891;
const scope = id => ({ kind: 'turn', turnItemId: id });
const item = (itemId, role, content, turnScope) => ({
  itemId, sequence: 1, revision: 1, observedAt, turnScope, body: {
    kind: 'message', role, blocks: typeof content === 'string' ? [{ type: 'text', text: content }] : content,
  },
});
const envelope = (from, subject = '检查 HarmonyOS 兼容性') =>
  '──── From: ' + from + ' (question) ────\nSubject: ' + subject + '\n请检查构建结果。';
const transcript = (items, bot = true) =>
  transcriptRows(items.map(value => ({ item: value, sections: chatSections(value.body) })), bot);
const prose = rows => rows.flatMap(row => row.sections.filter(section => section.kind === 'markdown').map(section => section.detail));

test('Agent Mail prefers the Bot request sender, falls back to readable header names and keeps raw details', () => {
  const raw = envelope(address.toUpperCase() + ' (' + address + ')') +
    '\n[Payload: {"botRequest":{"from":{"name":"OrcaNext 开发协调"}}}]\n[Agent mail. Reply to answer.]';
  assert.deepEqual(agentMail(item('request', 'user', raw)), {
    sender: 'OrcaNext 开发协调', subject: '检查 HarmonyOS 兼容性', detail: raw, time: observedAt,
  });
  const readable = envelope('鸿蒙开发总监 (' + address + ')');
  assert.equal(agentMail(item('named', 'user', readable)).sender, '鸿蒙开发总监');
  const unlabeled = agentMail(item('unlabeled', 'user', envelope(address)));
  assert.equal(unlabeled.sender, '协作代理');
  assert.ok(!unlabeled.sender.includes(address));
  assert.equal(agentMail(item('invalid', 'user', envelope('Someone') + '\n[Payload: {not valid JSON}]')), undefined);
  assert.equal(agentMail(item('quote', 'user', '这个邮件样例是做什么的？\n' + raw)), undefined);
});

test('structured journal source resolves the matched sender and the stored subject range', () => {
  const text = '请求主题\n详细协作请求';
  const value = item('structured', 'user', text, scope('turn'));
  value.body.from = {
    kind: 'agent',
    senders: [{ name: '无关 Bot', party: { address: 'dispatch:other' } }, { name: '协调员', party: { address } }],
    orchestration: { message: 'mail-notice', messages: [{ from: address, content: { subject: [0, 4] } }] },
  };
  assert.deepEqual(agentMail(value), { sender: '协调员', subject: '请求主题', detail: text, time: observedAt });
  value.body.from.orchestration.messages[0].content.subject = [0, 50000];
  assert.equal(agentMail(value).subject, '请求主题');
});

test('Bot chat folds only activity belonging to a quiet mail turn and preserves human messages and normal replies', () => {
  const quiet = scope('quiet');
  const user = scope('user');
  const mail = item('mail', 'user', envelope('可读代理 (' + address + ')'), quiet);
  const patch = item('file', 'assistant', '--- /tmp/fixture-scratch\n+++ /tmp/fixture-scratch\n@@ -1 +1 @@\n-old\n+new',
    quiet);
  const tool = item('tool', 'assistant', [{ type: 'tool-call', name: 'Edit', callId: 'a' }], quiet);
  const result = item('tool-result', 'user', [{ type: 'tool-result', callId: 'a', output: 'done' }], quiet);
  const marker = item('hidden-sentinel', 'assistant', ' \nNO_REPLY  ', quiet);
  const human = item('human', 'user', '请整理实机反馈，正文可以引用 NO_REPLY。', user);
  const realTool = item('human-tool', 'assistant', [{ type: 'tool-call', name: 'Read', callId: 'b' }], user);
  const answer = item('answer', 'assistant', '已整理，NO_REPLY 是协议标记。', user);
  const rows = transcript([mail, patch, tool, result, marker, human, realTool, answer]);
  assert.equal(rows[0].mail.sender, '可读代理');
  assert.equal(rows[0].activities.length, 2);
  assert.equal(rows[0].activities.find(entry => entry.sections[0].kind === 'tool').sections.length, 2);
  assert.equal(rows.filter(row => row.activityTitle === '工具活动').length, 1);
  assert.deepEqual(prose(rows), [human.body.blocks[0].text, answer.body.blocks[0].text]);
  assert.ok(transcript([marker], false).length);
  assert.equal(transcript([marker]).length, 0);
  assert.deepEqual(prose(transcript([item('literal', 'user', 'NO_REPLY')])), ['NO_REPLY']);

  const original = transcript([mail, tool])[0];
  assert.equal(original.key, rows[0].key);
  assert.equal(sameTranscriptMessage(original, rows[0]), false);
});

test('ordinary messages and unrelated tool scopes do not get folded into mail', () => {
  const text = envelope(address);
  const human = item('typed', 'user', text);
  human.body.typedBy = { kind: 'user' };
  const withImage = item('answer-with-image', 'assistant', [
    { type: 'text', text: 'NO_REPLY' }, { type: 'image-ref', path: '/tmp/screenshot.jpg' },
  ]);
  assert.deepEqual(prose(transcript([human])), [text]);
  assert.equal(transcript([withImage])[0].sections[0].kind, 'attachment');

  const mail = item('mail', 'user', text, scope('a'));
  const unrelatedTool = item('tool', 'assistant', [{ type: 'tool-call', name: 'Read' }], scope('b'));
  const marker = item('silent', 'assistant', 'NO_REPLY', scope('b'));
  const rows = transcript([mail, unrelatedTool, marker]);
  assert.equal(rows[0].activities, undefined);
  assert.equal(rows[1].activityTitle, '工具活动');
  const audible = transcript([mail, item('reply', 'assistant', '收到，已经完成。', scope('a')),
    item('tool-a', 'assistant', [{ type: 'tool-call', name: 'Read' }], scope('a')),
    item('marker-a', 'assistant', 'NO_REPLY', scope('a'))]);
  assert.equal(audible[0].activities, undefined);
  assert.deepEqual(prose(audible), ['收到，已经完成。']);
  const humanPatch = item('human-patch', 'user', '--- a/file\n+++ b/file\n@@ -1 +1 @@\n-before\n+after', scope('a'));
  const withHumanPatch = transcript([mail, humanPatch, unrelatedTool, marker]);
  assert.ok(withHumanPatch.some(row => row.role === 'user' && row.sections[0]?.kind === 'diff'));
});

test('cached mail keeps the sender, subject and clock while omitting the agent payload', async () => {
  const raw = envelope(address) + '\n[Payload: {"botRequest":{"from":"鸿蒙开发","extra":"fixture-private"}}]';
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'bot-chat', 'epoch', [item('mail', 'user', raw)]);
  await cache.flush();
  assert.ok(!saved.includes('fixture-private'));
  const preview = new ChatTailCache(saved).read('host', 'bot-chat');
  const rows = transcript(preview.items);
  assert.equal(rows[0].mail.sender, '鸿蒙开发');
  assert.equal(rows[0].mail.subject, '检查 HarmonyOS 兼容性');
  assert.equal(rows[0].mail.time, observedAt);
  assert.match(rows[0].mail.detail, /协作载荷已省略/);

  const index = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  assert.match(index, /DetailHeader\(\{ title: conversationTitle\(this\.chat\), state: this\.state, status: this\.route!\.bot\.name/);
});

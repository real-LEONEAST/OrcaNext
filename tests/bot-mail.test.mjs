import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { agentMail } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { agentActivityRows, copyAgentRow } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { resolveHarnessKind } from '../entry/src/main/ets/ui/primitives/PrimitiveModels.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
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

test('dispatches stay on the left through cache, partial worker refresh and same-revision history', async () => {
  const preamble = 'You are working inside Orca, a multi-agent IDE.\nYour task ID is: task_123\n=== TASK ===\n修复';
  const dispatch = item('dispatch', 'user', [{ type: 'text', text: preamble }, { type: 'image-ref', path: 'a.png' }]);
  dispatch.body.from = { kind: 'agent', senders: [{ relation: 'coordinator', party: { address }, bot: true }],
    orchestration: { message: 'task', dispatchId: 'private-dispatch', taskId: 'private-id' } };
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'worker', 'e', [dispatch]);
  await cache.flush();
  assert.doesNotMatch(saved, /private-dispatch|private-id|orca_session_id|senders|party/);
  const [preview] = new ChatTailCache(saved).read('host', 'worker').items;
  const timeline = new ChatTimeline();
  const check = () => {
    for (const bot of [true, false]) {
      const [row] = transcript(timeline.ordered(), bot);
      assert.equal(row.role, '');
      assert.equal(row.itemId, undefined);
      assert.equal(row.mail.title, '协调者 · 派发任务');
      assert.equal(row.mail.summary, undefined);
      assert.equal(row.mail.detail, preamble);
      assert.equal(row.sections[0].kind, 'attachment');
    }
  };
  timeline.restorePreview('e', [preview]);
  check();
  const page = items => ({ sessionId: 'worker', epoch: 'e', items, hasOlder: true,
    window: { oldest: { epoch: 'e', sequence: items[0].sequence } } });
  timeline.refreshTail(page([{ ...item('later', 'assistant', '回复'), sequence: 5 }]));
  assert.equal(timeline.isPreview('dispatch'), true);
  check();
  timeline.prepend(page([dispatch]));
  assert.equal(timeline.isPreview('dispatch'), false);
  check();
  assert.equal(transcript(timeline.ordered(), false)[0].sections[0].media.source, 'a.png');
  const old = structuredClone(preview);
  delete old.previewMail.category;
  old.previewMail.subject = preamble;
  assert.equal(transcript([old], false)[0].mail.title, '协作消息');
  const pasted = item('me', 'user', preamble);
  for (const typedBy of [undefined, { by: 'host' }, { by: 'device', own: true }]) {
    pasted.body.typedBy = typedBy;
    assert.equal(transcript([pasted], false)[0].role, 'user');
  }
});

test('mail-notice validates sender index and party together, without trusting a protocol title', () => {
  const msg = item('m', 'user', 'task_critical');
  const senders = [
    { relation: 'coordinator', name: '调度', party: { address: 'a' } },
    { relation: 'worker', name: '执行', party: { address: 'b' } },
  ];
  for (const [messages, title] of [
    [[{ from: 'a' }], '协调者消息'], [[{ from: 'b', senderIndex: 1 }], 'Worker 汇报'],
    [[{ from: 'a', senderIndex: 1 }], '协作消息'], [[{ senderIndex: 4 }], '协作消息'],
    [[{ from: 'a' }, { from: 'b' }], '协作消息'], [[], '协作消息'],
  ]) {
    msg.body.from = { kind: 'agent', senders, orchestration: { message: 'mail-notice', messages } };
    assert.equal(transcript([msg], false)[0].mail.title, title);
  }
  msg.body.from = { kind: 'agent', orchestration: { message: 'task' } };
  msg.body.blocks = [{ type: 'approval', text: '确认' }, { type: 'image-ref', path: 'photo.png' }];
  const [row] = transcript([msg], false);
  assert.equal(row.mail.title, '协调者 · 派发任务');
  assert.deepEqual(row.sections.map(section => section.kind), ['permission', 'attachment']);
});

test('delegated input stays labeled through redacted previews, without inheriting the user role', async () => {
  const cases = [
    [{ typedBy: { by: 'agent', deviceId: 'private-device' } }, 'agent'],
    [{ origin: 'connector', asker: { address: 'private-connector' } }, 'connector'],
    [{ sentAs: 'private-sender' }, 'delegated'], [{ command: { name: 'private-command' } }, 'command'],
    [{ typedBy: { by: 'device', own: false } }, 'delegated'], [{ origin: 'automation-run' }, 'automation'],
  ];
  const inputs = cases.map(([extra], i) => {
    const value = item('i' + i, 'user', '示例正文');
    Object.assign(value.body, extra);
    return value;
  });
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'chat', 'e', inputs);
  await cache.flush();
  assert.doesNotMatch(saved, /private-/);
  for (const items of [inputs, new ChatTailCache(saved).read('host', 'chat').items]) {
    const rows = transcript(items, false);
    assert.deepEqual(rows.map(row => row.inputSource), cases.map(([, source]) => source));
    assert.ok(rows.every(row => row.role !== 'user' && !row.rewindItemId && row.copyText === '示例正文'));
  }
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

test('Bot journals draw no fallback card or copy action for internal rows and empty answers', () => {
  const hidden = [
    { kind: 'turn', blocks: [{ type: 'text', text: 'turn bookkeeping' }] },
    { kind: 'status', blocks: [{ type: 'text', text: 'progress' }] },
    { kind: 'new-system-event', text: 'control', blocks: [{ type: 'text', text: 'internal' }] },
    { kind: 'message', role: 'system', blocks: [{ type: 'text', text: 'orca · reply-boundary' }] },
    { kind: 'message', role: 'assistant', blocks: [{ type: 'provider-frame', text: 'internal' }] },
    { kind: 'bot-item-note', entries: [{ event: 'unrecognized' }] },
    { kind: 'message', role: 'reasoning', blocks: [{ type: 'text', text: ' \n' }] },
    { kind: 'message', role: 'user', origin: 'card-answer', text: 'internal action' },
    { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: ' \n\n' }] },
    { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: '\u200b\u200d' }] },
    { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: '\x60\x60\x60ts\n\x60\x60\x60' }] },
    { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: ' **NO_REPLY**! ' }] },
  ].map((body, index) => ({ itemId: 'hidden-' + index, sequence: index, revision: 1, body }));
  assert.deepEqual(transcript(hidden), []);
  const result = transcript([...hidden, item('answer', 'assistant', '保留可见正文')]);
  assert.deepEqual(result.map(row => row.copyText), ['保留可见正文']);
  const chat = readFileSync(new URL('../entry/src/main/ets/ui/ChatMessage.ets', import.meta.url), 'utf8');
  const markdown = readFileSync(new URL('../entry/src/main/ets/ui/ChatMarkdown.ets', import.meta.url), 'utf8');
  assert.match(chat, /messageCopy: this\.copyAt\(index\)/);
  assert.match(markdown, /index === this\.firstContent && this\.messageCopy\.trim\(\)/);
});

test('collaboration badges use the matched sender harness, preserve snapshots and have a generic fallback', async () => {
  const structured = item('worker', 'user', '协作进展');
  structured.body.from = {
    kind: 'agent',
    senders: [{ name: '另一位代理', agent: 'claude', party: { address: 'dispatch:other' } },
      { name: '开发代理', agent: 'Codex', party: { address } }],
    orchestration: { message: 'mail-notice', messages: [{ from: address }] },
  };
  assert.equal(agentMail(structured).icon, 'codex');
  structured.body.from.senders[1].agent = 'claude-agent-teams';
  assert.equal(agentMail(structured).icon, 'claude');
  structured.body.from.senders[1].agent = 'unrecognized';
  assert.equal(agentMail(structured).icon, 'generic');
  structured.body.from.senders[1].harness = 'Antigravity';
  assert.equal(agentMail(structured).icon, 'antigravity');

  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'bot-chat', 'epoch', [structured]);
  await cache.flush();
  assert.equal(transcript(new ChatTailCache(saved).read('host', 'bot-chat').items)[0].mail.icon, 'antigravity');
  const component = readFileSync(new URL('../entry/src/main/ets/ui/ChatMessage.ets', import.meta.url), 'utf8');
  assert.match(component, /HarnessIcon\(\{ harness: this\.row\.value\.mail\.icon, iconSize: 17/);
  for (const resource of ['ui_clipboard_list', 'ui_message_circle']) {
    assert.ok(component.includes('app.media.' + resource));
  }
  const pi = structuredClone(structured);
  pi.body.from.senders[1].agent = 'Pi';
  pi.revision++;
  cache.write('host', 'bot-chat', 'epoch', [pi]);
  await cache.flush();
  assert.equal(transcript(new ChatTailCache(saved).read('host', 'bot-chat').items)[0].mail.icon, 'pi');
});

test('OpenCode and DevEco resolve on agent start, handoff, mail, cached previews and running subtasks', async () => {
  for (const [raw, expected] of [['OpenCode', 'opencode'], [' opencode2 ', 'opencode'],
    ['DevEco', 'deveco'], ['DEVECO/1214', 'deveco']]) {
    assert.equal(resolveHarnessKind(raw), expected);
    assert.equal(agentMail({ body: { kind: 'agent-start', worker: { agent: raw } } }).icon, expected);
    assert.equal(agentMail({ body: { kind: 'agent-handoff', agent: { harness: raw } } }).icon, expected);
  }
  const worker = { name: 'Week 1 P0-3 (C)', agent: 'opencode2', model: 'deveco/1214' };
  const start = { ...item('start', 'user', ''), body: { kind: 'agent-start', worker, task: 'Test the tab bar' } };
  assert.equal(agentMail(start).icon, 'deveco');
  const message = item('sender', 'user', 'Done');
  message.body.from = { kind: 'agent', senders: [worker] };
  assert.equal(agentMail(message).icon, 'deveco');
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'bot-chat', 'epoch', [start]);
  await cache.flush();
  assert.equal(transcript(new ChatTailCache(saved).read('host', 'bot-chat').items)[0].mail.icon, 'deveco');
  const [task] = agentActivityRows('host', 'desktop', { worktrees: [{ worktreeId: 'tree',
    agents: [{ paneKey: 'pane', state: 'working', agentType: worker.agent, model: worker.model }] }] });
  const row = copyAgentRow(task, 'done', true);
  assert.equal(resolveHarnessKind(row.agentType, row.model), 'deveco');
  assert.equal(resolveHarnessKind('custom', 'notdeveco/1214'), 'generic');
});

function itemAnswer() {
  const subject = 'Your owner updated (item 11 "发布安排")';
  const body = [
    'Your owner changed item 11 "发布安排":',
    '- item 11 "发布安排": answered your question e199 (event e201):',
    '<<<', '先合入 main 再打签名包', '>>>',
    '- item 11 "发布安排": moved it to In progress (event e202)',
    'Your owner answered your question, and the item is In progress again: carry on with that answer.',
  ].join('\n');
  const payload = '{"botItems":[{"number":11,"eventId":"e201","kind":"commented"},{"number":11,"eventId":"e202","kind":"status"}]}';
  const text = ['──── From: ORCA:ITEMS (status) ────', 'Subject: ' + subject, body,
    '[Payload: ' + payload + ']'].join('\n');
  const range = value => [text.indexOf(value), text.indexOf(value) + value.length];
  const mail = item('item-mail', 'user', text, { kind: 'thread' });
  mail.body.from = {
    kind: 'agent', senders: [{ party: { address: 'orca:items' } }],
    orchestration: {
      message: 'mail-notice', messages: [{
        from: 'orca:items', messageId: 'msg_item_e201',
        content: { subject: range(subject), body: range(body), payload: range(payload) },
      }],
    },
  };
  return mail;
}

test('task item mail localizes owner choices, bot comments and status and merges its matching note', () => {
  const mail = itemAnswer();
  const answer = agentMail(mail);
  assert.equal(answer.icon, 'items');
  assert.equal(answer.subject, '你回答了 · 先合入 main 再打签名包');
  assert.match(answer.detail, /任务项 #11 · 发布安排\n你回答了\n先合入 main 再打签名包/);
  assert.match(answer.detail, /你变更了状态\n进行中/);
  assert.doesNotMatch(answer.detail, /Your owner|Payload|<</);

  const note = { ...item('owner-note', '', ''), body: {
    kind: 'bot-item-note', by: 'owner', noteId: 'm201',
    entries: [{ event: 'commented', number: 11, title: '发布安排', text: '先合入 main 再打签名包' }],
  } };
  const comment = { ...note, itemId: 'bot-note', body: {
    kind: 'bot-item-note', by: 'bot', noteId: 'w203',
    entries: [
      { event: 'commented', number: 11, title: '发布安排', text: '验收通过。\n可安排下个版本。' },
      { event: 'status', number: 11, title: '发布安排', from: 'working', to: 'done' },
    ],
  } };
  const rows = transcript([note, mail, comment]);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].key, JSON.stringify(['mail', 'owner-note']));
  assert.equal(rows[0].mail.subject, answer.subject);
  assert.equal(rows[0].mail.items[0].action, '你回答了');
  assert.equal(rows[0].mail.items[0].status, 'working');
  assert.equal(rows[1].mail.subject, 'Bot 变更了状态 · 进行中 → 已完成');
  assert.equal(rows[1].mail.items[0].action, '进行中 → 已完成');
  assert.match(rows[1].mail.detail, /验收通过。\n可安排下个版本。/);
  assert.match(rows[1].mail.detail, /进行中 → 已完成/);

  const legacy = item('legacy-item-mail', 'user', [
    '──── From: ORCA:ITEMS (status) ────',
    'Subject: 构建 Bot commented (item 11 "发布安排")',
    '构建 Bot, which added item 11 for you, commented on it:',
    '<<<<', '还需核对证书。\n>>>\n保留第二行。', '>>>>',
  ].join('\n'));
  assert.equal(agentMail(legacy).subject, '构建 Bot 评论了 · 还需核对证书。 >>> 保留第二行。');
  assert.match(agentMail(legacy).detail, /构建 Bot 评论了\n还需核对证书。\n>>>\n保留第二行。/);

  const multiple = item('answer-set', 'user', [
    '──── From: ORCA:ITEMS (status) ────',
    'Subject: Your owner answered your question e54 (item 12 "两项确认")',
    '- item 12 "两项确认": answered your question e54 (event e55):',
    '<<<', '何时合入 → 今天', '采用哪种包 → 调试包', '>>>',
  ].join('\n'));
  assert.equal(agentMail(multiple).subject, '你回答了 · 今天、调试包');
  assert.match(agentMail(multiple).detail, /何时合入 → 今天\n采用哪种包 → 调试包/);
});

test('Bot tail and live updates fold a settled thread-opened silent turn and keep the next reply intact', async () => {
  const mail = itemAnswer();
  const note = { ...item('owner-note', '', ''), sequence: 0, body: {
    kind: 'bot-item-note', noteId: 'm201', by: 'owner',
    entries: [{ event: 'commented', number: 11, title: '发布安排', text: '先合入 main 再打签名包' }],
  } };
  const quiet = scope('quiet');
  const turn = { ...item('quiet', '', ''), sequence: 2, turnScope: { kind: 'thread' }, body: {
    kind: 'turn', state: 'running', userItemId: mail.itemId,
  } };
  const think = { ...item('thinking', 'reasoning', '读取上下文', quiet), sequence: 3 };
  const tool = { ...item('call', 'assistant', [{ type: 'tool-call', name: 'Read', callId: 'a' }], quiet), sequence: 4 };
  const scratch = { ...item('scratch', '', '', quiet), sequence: 5, body: {
    kind: 'diff', path: '/tmp/notes.txt', patch: { head: '', truncated: true, byteLength: 70 },
  } };
  const started = { ...item('started', '', '', { kind: 'thread' }), sequence: 6, body: {
    kind: 'agent-start', worker: { name: '开发代理', agent: 'codex' }, task: '确认发布安排',
  } };
  const marker = { ...item('marker', 'assistant', '\x60NO_REPLY\x60!', quiet), sequence: 7 };
  const result = { ...item('result', 'user', [{ type: 'tool-result', callId: 'a', output: '内部检查完成' }], quiet), sequence: 8 };
  const next = scope('next');
  const nextTool = { ...item('next-call', 'assistant', [{ type: 'tool-call', name: 'Read' }], next), sequence: 9 };
  const botNote = { ...note, itemId: 'bot-note', sequence: 10, turnScope: next, body: {
    kind: 'bot-item-note', noteId: 'w203', by: 'bot',
    entries: [{ event: 'commented', number: 11, title: '发布安排', text: '已复核。' }],
  } };
  const nextTool2 = { ...item('next-call-2', 'assistant', [{ type: 'tool-call', name: 'List' }], next), sequence: 11 };
  const answer = { ...item('answer', 'assistant', '任务已完成。', next), sequence: 12 };
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'bot-chat', 'epoch', [note, mail]);
  await cache.flush();
  const timeline = new ChatTimeline();
  timeline.restorePreview('epoch', new ChatTailCache(saved).read('host', 'bot-chat').items);
  assert.equal(transcript(timeline.ordered())[0].mail.subject, '你回答了 · 先合入 main 再打签名包');

  const cursor = sequence => ({ epoch: 'epoch', sequence });
  timeline.refreshTail({
    sessionId: 'bot-chat', epoch: 'epoch', items: [note, mail, turn, think, tool, scratch, started, marker], hasOlder: false,
    hasNewer: false, window: { oldest: cursor(0), newest: cursor(7), nextCursor: cursor(7) },
  });
  assert.ok(transcript(timeline.ordered()).some(row => row.activityTitle === '工具活动'));
  assert.ok(!transcript(timeline.ordered()).some(row => row.copyText));

  const settled = { ...turn, revision: 2, body: { ...turn.body, state: 'completed', outcome: 'success' } };
  assert.ok(timeline.apply({
    cursor: cursor(12), items: [settled, result, nextTool, botNote, nextTool2, answer], removedItemIds: [],
  }));
  const rows = transcript(timeline.ordered());
  assert.equal(rows[0].key, JSON.stringify(['mail', 'owner-note']));
  assert.ok(rows[0].activities.some(activity => activity.sections.some(section => section.detail.includes('内部检查完成'))));
  assert.deepEqual(rows.filter(row => row.activityTitle === '工具活动').map(row => row.activitySummary), ['2 项']);
  assert.equal(rows[1].mail.icon, 'codex');
  assert.equal(rows.find(row => row.mail?.subject.includes('Bot 评论了')).mail.subject, 'Bot 评论了 · 已复核。');
  assert.deepEqual(rows.flatMap(row => row.copyText ? [row.copyText] : []), ['任务已完成。']);

  const realDiff = { ...scratch, body: { kind: 'diff', path: 'src/file.ets', patch: '@@ -1 +1 @@\n-old\n+new' } };
  const explicit = [mail, settled, tool, realDiff, marker];
  assert.ok(transcript(explicit).some(row => row.sections[0]?.kind === 'diff'));
  const interrupted = { ...settled, body: { ...settled.body, state: 'interrupted' } };
  assert.ok(transcript([mail, interrupted, tool, marker]).some(row => row.activityTitle === '工具活动'));
});

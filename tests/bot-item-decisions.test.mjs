import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import {
  groupBotItems, ITEM_COMMENT_ID, ITEM_COMMENT_SKIPPED, ITEM_QUESTION_ID
} from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import {
  answeredCount, BotDecisionSender, botItemDecisions, canSendDecision, decisionDraft, decisionDraftKey, decisionSnapshot, decisionSubmission,
  decisionPreview, isRiskyReply, needsDecisionHistory, pickDecision, readDecisionPage, typeDecision
} from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';

const caps = [ITEM_QUESTION_ID, ITEM_COMMENT_ID, ITEM_COMMENT_SKIPPED];
const host = 'host:A';
const decision = { question: '哪个版本？', replies: [{ label: 'A' }, { label: 'B', recommended: true }] };
const item = (overrides = {}) => ({
  uid: 'u:1', number: 38, owner: { botId: 'bot' }, status: 'needs_you',
  question: { eventId: 'e10', text: '', decisions: [decision] }, ...overrides
});
const questions = [
  { prompt: '哪个版本？', options: [{ label: 'A' }, { label: 'B', detail: '新版本' }], recommended: 1 },
  { prompt: '## **部署位置**\n选择环境', options: [{ label: '预览' }, { label: '测试' }], multi: true },
  { prompt: '[备注](https://example.org)', options: [] }
];
const event = (id, data, actor = 'owner', kind = 'commented') => ({ id, data, actor: { kind: actor }, kind });
const ask = (id = 'e10', prompts = questions) => event(id, { ask: { questions: prompts, context: '发布前确认' } }, 'bot');
const answer = data => event('e11', { answers: 'e10', ...data });
const status = (to, cause) => event('e12', { to, cause }, 'owner', 'status');
const working = item({ status: 'working', waitingAsk: 'e10', question: null });
const draft = (set, index) => decisionDraft(host, set, index, []);
const pick = (set, index, label) => pickDecision(draft(set, index), set.decisions[index], label);
const skip = (set, index) => ({ ...draft(set, index), skipped: true });

test('empty text still yields choices, an event takes precedence and a covered summary never revives a question', () => {
  const fallback = botItemDecisions(item());
  assert.equal(fallback.decisions[0].question, '哪个版本？');
  assert.equal(fallback.decisions[0].replies[1].recommended, true);
  const set = botItemDecisions(item(), [ask()]);
  assert.equal(set.context, '发布前确认');
  assert.deepEqual(set.open, [0, 1, 2]);
  assert.deepEqual(set.decisions[0].replies[1], { label: 'B', detail: '新版本', recommended: true });
  assert.equal(set.decisions[1].multi, true);
  assert.deepEqual(set.decisions[2].replies, []);
  assert.equal(botItemDecisions(item(), [event('e10', { text: 'A/B?' }, 'bot')]), undefined);
  assert.equal(botItemDecisions(item({ status: 'working' })), undefined);
  assert.equal(botItemDecisions(item({ waitingAsk: 'e20' }), [ask()]), undefined);
  assert.equal(botItemDecisions(item(), [ask('e10', [])]), undefined);
});

test('a malformed summary requests history, never becomes a free text form, and can recover from an event', () => {
  for (const changes of [
    { decisions: [null] }, { decisions: [{ question: 'no replies' }] }, { decisions: [] }, { decisions: 'oops' },
    { decisions: [decision, decision] }, { decisions: [{ ...decision, question: ' ' }] },
    { decisions: [{ ...decision, replies: [null] }] }, { decisions: [{ ...decision, multi: 1 }] },
    { decisions: [{ ...decision, replies: [{ label: 'A' }, { label: ' A ' }] }] },
    { decisions: [{ ...decision, replies: [{ label: 2 }] }] },
    { decisions: [{ ...decision, replies: [{ label: 'A', recommended: 0 }] }] },
    { decisions: [{ ...decision, replies: [{ label: 'A', detail: false }] }] },
    { decisions: [{ ...decision, replies: Array.from({ length: 9 }, (_, i) => ({ label: String(i) })) }] },
    { text: {} }, { gist: [] }, { partiallyAnswered: 'false' }
  ]) {
    const bad = item({ question: { ...item().question, text: 'read only', ...changes } });
    assert.equal(needsDecisionHistory(bad), true);
    assert.equal(botItemDecisions(bad), undefined);
    assert.equal(botItemDecisions(bad, [ask()]).eventId, 'e10');
  }
  for (const changes of [{ multi: 1 }, { recommended: '0' }, { recommended: -1 }, { recommended: 2 },
    { recommended: 0.1 }, { options: [null] }, { options: [{ label: 'A', detail: 0 }] }]) {
    assert.equal(botItemDecisions(working, [ask('e10', [{ ...questions[0], ...changes }])]), undefined);
  }
});

test('snapshots own every nested field, and invalid identity, questions or open slots cannot submit', () => {
  const original = structuredClone(botItemDecisions(item(), [ask()]));
  original.images = [{ path: '/picture', name: 'photo' }];
  original.files = [{ path: '/file', name: 'doc', isPasteText: false }];
  const snapshot = decisionSnapshot(original);
  assert.deepEqual(snapshot, original);
  for (const get of [x => x.open, x => x.decisions, x => x.decisions[0], x => x.decisions[0].replies,
    x => x.decisions[0].replies[0], x => x.files[0], x => x.images[0]]) {
    assert.notEqual(get(snapshot), get(original));
  }
  original.open.pop();
  original.decisions[0].replies[0].label = 'replaced';
  original.files[0].path = 'wrong';
  original.images[0].name = 'new';
  assert.deepEqual(snapshot.open, [0, 1, 2]);
  assert.equal(snapshot.decisions[0].replies[0].label, 'A');
  assert.equal(snapshot.files[0].path, '/file');
  assert.equal(snapshot.images[0].name, 'photo');
  for (const invalid of [undefined, null, { ...snapshot, context: 123 }, { ...snapshot, decisions: [null] },
    ...['', ' ', ' uid', 'e1\n', 2, null].flatMap(value => [{ ...snapshot, uid: value }, { ...snapshot, eventId: value }]),
    ...[null, [], [0, 0], [0, 3], [-1], [0.5], ['0'], new Array(1)].map(open => ({ ...snapshot, open }))]) {
    assert.equal(decisionSnapshot(invalid), undefined);
    assert.deepEqual(decisionSubmission(host, invalid, []), { text: '', skipped: [], answered: 0 });
    assert.equal(canSendDecision(invalid, { text: 'x', answered: 1, skipped: [] }, caps), false);
  }
});

test('plain text only offers a text field and single custom answers have no heading', () => {
  const text = 'A 还是 B？1. 是 2. 否';
  const plain = item({ question: { text, eventId: 'e10' } });
  const set = botItemDecisions(plain, [event('e10', { text }, 'bot')]);
  assert.deepEqual(set.decisions, [{ question: text, replies: [] }]);
  const custom = typeDecision(draft(set, 0), set.decisions[0], '  换个时间\n再看  ');
  assert.equal(decisionSubmission(host, set, [custom]).text, '换个时间\n再看');
  assert.equal(botItemDecisions(plain, [answer({ text: '好的' })]), undefined);
});

test('single choice replaces a selection or Other, multiple choices combine with Other using comma-space', () => {
  const set = botItemDecisions(item());
  const first = pick(set, 0, 'A');
  const second = pickDecision(first, set.decisions[0], 'B');
  assert.deepEqual(second.labels, ['B']);
  assert.equal(decisionSubmission(host, set, [second]).text, 'B');
  const custom = typeDecision(first, set.decisions[0], '其他版本');
  assert.deepEqual(custom.labels, []);
  assert.equal(pickDecision(custom, set.decisions[0], 'B').other, undefined);
  const multi = botItemDecisions(item(), [ask('e10', [questions[1]])]);
  const both = pickDecision(pick(multi, 0, '预览'), multi.decisions[0], '测试');
  const extra = typeDecision(both, multi.decisions[0], '生产');
  assert.equal(decisionSubmission(host, multi, [extra]).text, '预览, 测试, 生产');
  assert.deepEqual(pickDecision(extra, multi.decisions[0], '测试').labels, ['预览']);
});

test('multiple answers follow original order, sanitizing headings and folding multiline custom answers', () => {
  const set = botItemDecisions(item(), [ask()]);
  const drafts = [typeDecision(draft(set, 2), set.decisions[2], '合并\n 后发'), pick(set, 0, 'A'), pick(set, 1, '预览')];
  const result = decisionSubmission(host, set, drafts);
  assert.equal(result.text, '哪个版本？ → A\n部署位置 → 预览\n备注 → 合并 后发');
  assert.equal(canSendDecision(set, result, caps), true);
  assert.equal(canSendDecision(set, decisionSubmission(host, set, drafts.slice(1)), caps), false);
});

test('identical first lines and answers containing arrows round-trip to the correct original slot', () => {
  const event = ask('e10', [
    { prompt: '是否发布？\n预览版', options: [] },
    { prompt: '是否发布？\n正式版', options: [] },
    { prompt: '是否发布？ → 确认', options: [] }
  ]);
  const set = botItemDecisions(item(), [event]);
  const selected = typeDecision(draft(set, 1), set.decisions[1], '确认 → 明天');
  const result = decisionSubmission(host, set, [selected, skip(set, 0), skip(set, 2)]);
  assert.equal(result.text, '是否发布？ →\n是否发布？ →  确认 → 明天');
  assert.equal(result.answered, 1);
  assert.deepEqual(result.skipped, [0, 2]);
  assert.deepEqual(botItemDecisions(working, [event, answer({ text: result.text })]).open, [0, 2]);
});

test('working can still wait for an ask. Ignore plain notes and mismatched replies, use original decisions slots', () => {
  const events = [
    ask(), answer({ plain: true, text: '留言', decisions: [{}] }),
    answer({ answers: 'e2', text: '另一个问题' }), answer({ decisions: [null, { picks: [0] }, null] }),
    status('working', 'answer')
  ];
  const partial = botItemDecisions(working, events);
  assert.deepEqual(partial.open, [0, 2]);
  assert.equal(needsDecisionHistory(working), true);
  assert.deepEqual(groupBotItems([working]).needsYou, [working]);
  const oneLeft = botItemDecisions(working, [...events, event('e13', { text: '哪个版本？ → B' })]);
  assert.deepEqual(oneLeft.open, [2]);
  const custom = typeDecision(draft(oneLeft, 2), oneLeft.decisions[2], '确认');
  assert.equal(decisionSubmission(host, oneLeft, [custom]).text, '备注 → 确认');
  assert.equal(botItemDecisions(working, [ask(), answer({ text: '哪个版本？ → B\n部署位置 → 预览\n备注 → 好' })]), undefined);
  assert.deepEqual(botItemDecisions(item({ status: 'working', question: null }),
    [ask(), event('e11', { text: '顺序回答' }), status('working', 'answer')]).open, [1, 2]);
});

test('a new ask supersedes the old one. Old headed lines, closures, status changes and explicit skip are respected', () => {
  const replacement = ask('e20', [questions[2]]);
  const events = [ask(), replacement, event('e21', { text: '哪个版本？ → A' })];
  const set = botItemDecisions(working, events);
  assert.equal(set.eventId, 'e20');
  assert.deepEqual(set.open, [0]);
  for (const end of [status('done'), status('canceled'), status('working'), answer({ skipped: [1, 2] }),
    answer({ text: '哪个版本？ → A', skipped: ['部署位置', '备注'] })]) {
    assert.equal(botItemDecisions(item(), [ask(), end]), undefined);
  }
  assert.equal(botItemDecisions(item({ status: 'done' }), [ask()]), undefined);
  assert.equal(botItemDecisions(item({ status: 'canceled' })), undefined);
});

test('draft identity includes host, item UID, question event and original index even after partial answers', () => {
  const set = botItemDecisions(item(), [ask()]);
  const chosen = pick(set, 1, '预览');
  const partial = botItemDecisions(working, [ask(), answer({ decisions: [{}] })]);
  assert.equal(decisionDraft(host, partial, 1, [chosen]), chosen);
  for (const key of [
    decisionDraftKey('host:B', set, 1), decisionDraftKey(host, { ...set, uid: 'u:2' }, 1),
    decisionDraftKey(host, { ...set, eventId: 'e50' }, 1), decisionDraftKey(host, set, 0)
  ]) {
    assert.notEqual(key, chosen.key);
  }
  assert.equal(decisionSubmission(host, botItemDecisions(item(), [ask('e50')]), [chosen]).text, '');
});

test('only a complete decision with at least one answer can submit. Skips need both capabilities', () => {
  const set = botItemDecisions(working, [ask(), answer({ decisions: [null, {}] })]);
  const skipped = [skip(set, 0), skip(set, 2)];
  assert.equal(canSendDecision(set, decisionSubmission(host, set, skipped), caps), false);
  const result = decisionSubmission(host, set, [pick(set, 0, 'A'), skip(set, 2)]);
  assert.deepEqual(result, { text: '哪个版本？ → A', skipped: [2], answered: 1 });
  assert.equal(answeredCount(set, result), 2);
  assert.equal(canSendDecision(set, result, [ITEM_COMMENT_SKIPPED]), false);
  assert.equal(canSendDecision(set, result, [ITEM_QUESTION_ID]), false);
  assert.equal(canSendDecision(set, result, caps), true);
});

test('show reads earlier pages until waitingAsk, merges overlaps chronologically, keeps latest item and cursor', async () => {
  const calls = [];
  const pages = [
    { item: working, events: [status('working', 'answer')], earlierCursor: 'e12' },
    { item: item(), events: [answer({ text: '哪个版本？ → B' }), status('canceled')], earlierCursor: 'e11' },
    { item: item(), events: [ask(), answer({ text: 'stale' })], earlierCursor: 'e10' }
  ];
  const runtime = new RuntimeRpc({ call: async (method, params) => {
    assert.equal(method, 'bots.items.owner.show');
    assert.equal(params.item, working.uid);
    assert.equal(params.newest, true);
    calls.push(params.before);
    return pages.shift();
  } }, {});
  const page = await readDecisionPage(working.uid, 'bot', before => runtime.readBotItem(working.uid, before), () => true);
  assert.deepEqual(calls, [undefined, 'e12', 'e11']);
  assert.equal(page.earlierCursor, 'e10');
  assert.equal(page.item, working);
  assert.deepEqual(page.events.map(entry => entry.id), ['e10', 'e11', 'e12']);
  assert.deepEqual(botItemDecisions(page.item, page.events).open, [1, 2]);
});

test('show refuses a different owner or UID, stops on stale loads and repeated cursors, and opens old closed UIDs', async () => {
  let count = 0;
  const read = async () => {
    count++;
    return { item: working, events: [], earlierCursor: 'e77' };
  };
  const page = await readDecisionPage(working.uid, 'bot', read, () => true);
  assert.equal(count, 2);
  assert.equal(page.earlierCursor, undefined);
  assert.equal(await readDecisionPage(working.uid, 'another', read, () => true), undefined);
  assert.equal(await readDecisionPage('wrong', 'bot', read, () => true), undefined);
  assert.equal(await readDecisionPage(working.uid, 'bot', read, () => false), undefined);
  const closed = { item: item({ status: 'done' }), events: [], earlierCursor: 'e30' };
  assert.equal(await readDecisionPage(working.uid, 'bot', async () => closed, () => true), closed);
});

test('real owner.comment serialization keeps skipped indices, debounce and stable requestId after disconnect', async () => {
  const set = botItemDecisions(working, [ask(), answer({ decisions: [null, {}] })]);
  const drafts = [pick(set, 0, 'B'), skip(set, 2)];
  const requests = [];
  let ids = 0;
  const rpc = new RuntimeRpc({ call: async (method, params) => {
    assert.equal(method, 'bots.items.owner.comment');
    requests.push(JSON.parse(JSON.stringify(params)));
    if (requests.length === 1) throw new Error('disconnected');
    return { eventId: 'e40' };
  } }, { bytes: n => new Uint8Array(n).fill(++ids) });
  const sender = new BotDecisionSender();
  const send = () => sender.send(host, set, drafts, caps, async () => set, rpc);
  const first = send();
  const second = send();
  await assert.rejects(first, /disconnected/);
  assert.equal(await second, 'ignored');
  assert.equal(drafts[0].labels[0], 'B');
  assert.equal(await send(), 'sent');
  assert.equal(await send(), 'ignored');
  assert.equal(requests.length, 2);
  assert.ok(requests[0].requestId);
  assert.equal(ids, 1);
  assert.deepEqual(requests[1], requests[0]);
  assert.deepEqual(requests[0], { item: 'u:1', questionId: 'e10', requestId: requests[0].requestId,
    text: '哪个版本？ → B', skipped: [2] });
});

test('a preflight read blocks stale drafts on replacement, closure or another client answering. Legacy payload omits unsupported fields', async () => {
  const set = botItemDecisions(item());
  const sender = new BotDecisionSender();
  const requests = [];
  const rpc = new RuntimeRpc({ call: async (method, params) => {
    requests.push(JSON.parse(JSON.stringify(params)));
    return { eventId: 'e30' };
  } }, {});
  for (const current of [undefined, { ...set, eventId: 'e20' }, { ...set, open: [] }, { ...set, uid: 'other' },
    { ...set, decisions: [{ ...decision, question: '另一个问题' }] },
    { ...set, decisions: [{ ...decision, multi: true }] },
    { ...set, decisions: [{ ...decision, replies: decision.replies.toReversed() }] },
    { ...set, decisions: [{ ...decision, replies: [{ label: 'A', detail: 'changed' }, decision.replies[1]] }] },
    { ...set, decisions: [{ ...decision, replies: [decision.replies[0], { label: 'B' }] }] }]) {
    assert.equal(await sender.send(host, set, [pick(set, 0, 'B')], [], async () => current, rpc), 'changed');
  }
  assert.equal(requests.length, 0);
  assert.equal(await sender.send(host, set, [pick(set, 0, 'A')], [], async () => set, rpc), 'sent');
  assert.deepEqual(requests, [{ item: 'u:1', text: 'A' }]);
});

test('an unconfirmed retry respects current host capabilities and never sends before the final epoch check', async () => {
  const set = botItemDecisions(item());
  const sender = new BotDecisionSender();
  const requests = [];
  const rpc = new RuntimeRpc({ call: async (_, params) => {
    requests.push(params);
    return { eventId: requests.length === 3 ? 'e20' : '' };
  } }, { bytes: size => new Uint8Array(size).fill(1) });
  const send = (capabilities, current) =>
    sender.send(host, set, [pick(set, 0, 'A')], capabilities, async () => set, rpc, current);
  assert.equal(await send(caps, () => false), 'changed');
  assert.equal(requests.length, 0);
  assert.equal(await send(caps), 'unconfirmed');
  assert.equal(await send([ITEM_QUESTION_ID]), 'unconfirmed');
  assert.equal(await send(caps), 'sent');
  assert.ok(requests[0].requestId);
  assert.equal(requests[1].requestId, undefined);
  assert.ok(requests[2].requestId);
});

test('risk labels use Chinese prefixes and English word boundaries, independent of recommendation', () => {
  for (const label of ['删除', '删除文件', '拒绝', '拒绝请求', '取消', '取消任务', 'delete', 'REMOVE files', 'cancel', ' Cancel now ']) {
    assert.equal(isRiskyReply(label), true, label);
  }
  for (const label of ['不取消', '保留', 'deleted', 'remover', 'cancellation', 'undo delete']) {
    assert.equal(isRiskyReply(label), false, label);
  }
  const set = botItemDecisions(item(), [ask('e10', [{ prompt: '清理？', options: [{ label: '删除' }], recommended: 0 }])]);
  assert.equal(set.decisions[0].replies[0].recommended, true);
  assert.equal(decisionSubmission(host, set, []).text, '');
});

test('page checks linked question, reads UID before list and notifies the parent after refreshing writes', () => {
  const page = readFileSync(new URL('../entry/src/main/ets/ui/BotItemsPage.ets', import.meta.url), 'utf8');
  assert.match(page, /this\.uid = this\.initialItemUid\?\.trim\(\)/);
  assert.match(page, /this\.targetQuestion = this\.initialQuestionId\?\.trim\(\)/);
  // ArkUI dropped the handwritten getter in Release while leaving its reads in place.
  assert.match(page, /private detailAsk\(\): BotDecisionSet \| undefined/);
  assert.doesNotMatch(page, /this\.detailAsk\b(?!\()/);
  assert.match(page, /this\.detailAsk\(\)\?\.eventId !== this\.targetQuestion/);
  assert.match(page, /await this\.readItem\(this\.uid, token\)[\s\S]*?await rpc\.readBotItems/);
  assert.match(page, /await this\.refresh\(\);\s*if \(current\(\)\) this\.onItemsChanged\?\.\(\)/);
});

test('summary strips only the exact host suffix and preserves authored recommendation markers', () => {
  const body = '正文提到 recommended 和 (recommended)。\n   - A (recommended): demo';
  const suffix = '哪个版本？\n   - A\n   - B (recommended)';
  const summary = text => item({ question: { ...item().question, text, gist: '简述' } });
  assert.equal(botItemDecisions(summary(body + '\n\n' + suffix)).context, body);
  assert.equal(botItemDecisions(summary(suffix)).context, '');
  assert.equal(botItemDecisions(summary(body)).context, body);
  assert.equal(botItemDecisions(summary(body + '\n\n' + suffix + ' edited')).context, '简述');
  const multi = item({ question: { eventId: 'e10',
    decisions: [decision, { question: '环境', replies: [{ label: 'A', detail: '仅演示', recommended: true }], multi: true }],
    text: body + '\n\n1. ' + suffix + '\n\n2. 环境\n   - A (recommended): 仅演示' } });
  assert.equal(botItemDecisions(multi).context, body);
  assert.equal(botItemDecisions(multi, [ask()]).context, '发布前确认');
});

test('a covered summary is a separate, read-only preview and never beats a reply, skip, closure or replacement', () => {
  const damaged = event('e10', { text: 'backup' }, 'bot');
  const broken = event('e10', { ask: { context: 'context', questions: [] } }, 'bot');
  assert.equal(botItemDecisions(item(), [damaged]), undefined);
  assert.equal(decisionPreview(item(), [damaged]).decisions[0].replies[1].recommended, true);
  assert.equal(decisionPreview(item(), [broken]).context, 'context');
  assert.equal(decisionPreview(item(), [ask()]), undefined);
  assert.equal(decisionPreview(item(), [event('e10', {}, 'owner')]), undefined);
  assert.equal(decisionPreview(item(), [event('e10', {}, 'bot', 'status')]), undefined);
  assert.ok(decisionPreview(item(), [broken, event('e11', { plain: true, text: 'note' }), status('needs_you')]));
  for (const later of [answer({ text: 'x' }), answer({ skipped: [0] }), answer({ decisions: [{}] }),
    event('e11', { text: 'legacy' }), ask('e20'), ask('e20', []), status('working', 'answer'), status('done')]) {
    assert.equal(decisionPreview(item(), [damaged, later]), undefined);
  }
  for (const bad of [item({ status: 'done' }), item({ status: 'canceled' }), item({ waitingAsk: 'e99' }),
    item({ question: { ...item().question, partiallyAnswered: true } }),
    item({ question: { ...item().question, decisions: [{ question: 'bad', replies: [null] }] } })]) {
    assert.equal(decisionPreview(bad, [damaged]), undefined);
  }
});

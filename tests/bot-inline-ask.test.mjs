import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { botItemNoteUpdate } from '../entry/src/main/ets/rpc/BotItemMail.ets';
import { BOTS_ITEMS, ITEM_COMMENT_ID, ITEM_COMMENT_SKIPPED, ITEM_QUESTION_ID } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import {
  beginAskRead, BotAskSession, botAskSession, canReadInlineAsk, openAskSource
} from '../entry/src/main/ets/ui/models/BotAskSession.ets';
import {
  answeredCount, canSendDecision, decisionDraft, decisionSubmission, pickDecision, typeDecision
} from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';

const caps = [BOTS_ITEMS, ITEM_COMMENT_ID, ITEM_QUESTION_ID, ITEM_COMMENT_SKIPPED];
const current = () => true;
const questions = [
  { prompt: '版本', options: [{ label: 'A' }, { label: 'B' }] },
  { prompt: '备注', options: [] },
  { prompt: '部署位置', options: [{ label: '预览' }, { label: '生产' }], multi: true }
];
const note = { uid: 'uid', title: '发布', event: 'commented', question: { id: 'e10', text: '版本' } };
const update = botItemNoteUpdate([note], 'bot', 'm99', 'Bot', 'bot');
const summary = update.items[0];
const item = { uid: note.uid, number: 7, owner: { botId: 'bot' }, lastEventId: 'e10', chat: { id: 'source' },
  status: 'needs_you', waitingAsk: 'e10', question: null };
const event = (id = 'e10', prompts = questions) => ({
  id, kind: 'commented', actor: { kind: 'bot' }, data: { ask: { questions: prompts } }
});
const page = { item, events: [event()] };
const fresh = () => new BotAskSession('host', 'bot');
const read = (session, data = page) => session.accept(beginAskRead(), data.item, data.events);
const draft = (state, index) => decisionDraft(state.hostId, state.ask, index, state.drafts);
function edit(state, index, text) {
  const question = state.ask.decisions[index];
  state.update(state.ask, question.replies.length ? pickDecision(draft(state, index), question, text) :
    typeDecision(draft(state, index), question, text));
}
function fill(state) {
  edit(state, 0, 'B');
  edit(state, 1, '明天');
  state.update(state.ask, { ...draft(state, 2), skipped: true });
}
function fixture(show = () => page, comment = () => ({ eventId: 'e12' })) {
  const reads = [], writes = [];
  let ids = 0;
  const rpc = new RuntimeRpc({ call: async (method, params) => {
    if (method === 'bots.items.owner.show') {
      reads.push(params);
      return show(params, reads.length);
    }
    assert.equal(method, 'bots.items.owner.comment');
    writes.push(JSON.parse(JSON.stringify(params)));
    return comment(writes.length);
  } }, { bytes: n => new Uint8Array(n).fill(++ids) });
  return { rpc, reads, writes };
}

test('only a live explicit note for this host, Bot, timeline and connection permits inline reads', () => {
  const snapshot = { profile: { hostId: 'host' }, state: 'connected', connectionEpoch: 5 };
  const allowed = (changes = {}, host = snapshot, props = {}) =>
    canReadInlineAsk({ ...summary, ...changes }, 'host', 'bot', props.session ?? 'timeline', 5,
      props.caps ?? caps, props.canAnswer ?? true, { getHostSnapshot: () => host });
  assert.equal(update.itemEventId, 'e99');
  assert.equal(summary.questionId, 'e10');
  assert.equal(allowed(), true);
  for (const changes of [{ uid: '' }, { ownerBotId: 'other' }, { ownerBotId: undefined }, { answered: true },
    { entries: undefined }, { entries: [{ ...note, uid: 'another' }] }, { questionId: undefined },
    { questionId: update.itemEventId }, { entries: [{ ...note, question: { text: note.title } }] }]) {
    assert.equal(allowed(changes), false);
  }
  for (const changes of [{ state: 'reconnecting' }, { connectionEpoch: 6 }, { profile: { hostId: 'other' } }]) {
    assert.equal(allowed({}, { ...snapshot, ...changes }), false);
  }
  for (const props of [{ canAnswer: false }, { session: '' }, { caps: [ITEM_QUESTION_ID] }]) {
    assert.equal(allowed({}, snapshot, props), false);
  }
});

test('scrolling out and back and switching between chat, list and detail preserve edits only within one host and Bot', async () => {
  const chat = botAskSession('host-A', 'bot');
  const { rpc, reads } = fixture();
  await chat.read(note.uid, rpc, current);
  edit(chat.state(note.uid), 1, '还在输入');
  const list = botAskSession('host-A', 'bot');
  assert.equal(list.accept(beginAskRead(), item), undefined, 'waitingAsk requires history');
  read(list);
  assert.equal(draft(list.state(note.uid), 1).other, '还在输入');
  edit(list.state(note.uid), 2, '预览');
  const remount = botAskSession('host-A', 'bot');
  await remount.read(note.uid, rpc, current);
  assert.deepEqual(draft(remount.state(note.uid), 2).labels, ['预览']);
  assert.deepEqual(reads.map(call => [call.item, call.botId, call.newest]), [['uid', 'bot', true], ['uid', 'bot', true]]);
  assert.deepEqual(botAskSession('host-B', 'bot').state(note.uid).drafts, []);
  assert.deepEqual(botAskSession('host-A', 'other').state(note.uid).drafts, []);
  assert.deepEqual(remount.state('another').drafts, []);
});

test('another device answers a slot while editing, remaining slots retain their original indices and progress', async () => {
  const session = fresh();
  const original = read(session);
  const state = session.state(note.uid);
  fill(state);
  const partial = { item: { ...item, status: 'working', lastEventId: 'e11' },
    events: [{ id: 'e11', kind: 'commented', actor: { kind: 'owner' },
      data: { answers: 'e10', decisions: [{ picks: [0] }, null, null] } }], earlierCursor: 'e11' };
  const { rpc, reads, writes } = fixture(params => params.before ? page : partial);
  assert.equal(await session.send(original, caps, rpc, current), 'changed');
  assert.deepEqual(reads.map(call => call.before), [undefined, 'e11']);
  assert.equal(writes.length, 0);
  assert.deepEqual(state.ask.open, [1, 2]);
  assert.deepEqual(draft(state, 0).labels, []);
  const submission = decisionSubmission('host', state.ask, state.drafts);
  assert.equal(answeredCount(state.ask, submission), 2);
  assert.deepEqual(submission.skipped, [2]);
  assert.equal(submission.text, '备注 → 明天');
  assert.equal(await session.send(state.ask, caps, rpc, current), 'sent');
  assert.equal(writes[0].questionId, 'e10');
  assert.deepEqual(writes[0].skipped, [2]);
  assert.equal(writes[0].text, submission.text);
  assert.deepEqual(state.drafts, []);
});

test('double taps, another card and retries across views share one pending request until confirmation', async () => {
  const chat = botAskSession('host-retry', 'bot');
  const detail = botAskSession('host-retry', 'bot');
  const ask = read(chat);
  const state = chat.state(note.uid);
  fill(state);
  const { rpc, reads, writes } = fixture(undefined, attempt => {
    if (attempt === 1) throw new Error('timeout');
    return { eventId: attempt === 2 ? null : 'e12' };
  });
  const first = chat.send(ask, caps, rpc, current);
  assert.equal(state.busy, true);
  assert.equal(await chat.send(ask, caps, rpc, current), 'ignored');
  assert.equal(await detail.send(ask, caps, rpc, current), 'ignored');
  await assert.rejects(first, /timeout/);
  assert.equal(reads.length, 1);
  assert.equal(state.busy, false);
  assert.equal(state.drafts.length, 3);
  assert.equal(await detail.send(read(detail), caps, rpc, current), 'unconfirmed');
  assert.equal(draft(state, 1).other, '明天');
  assert.equal(await chat.send(ask, caps, rpc, current), 'sent');
  assert.equal(await detail.send(ask, caps, rpc, current), 'ignored');
  assert.ok(writes[0].requestId);
  assert.deepEqual(writes, [writes[0], writes[0], writes[0]]);
  assert.equal(read(detail), undefined, 'a stale host snapshot cannot revive the confirmed ask');
  assert.deepEqual(state.drafts, []);
});

test('blank answers are never skipped implicitly and explicit skips require both host capabilities', async () => {
  const session = fresh();
  const ask = read(session);
  const state = session.state(note.uid);
  const { rpc, reads, writes } = fixture();
  edit(state, 0, 'A');
  edit(state, 1, '  \n ');
  edit(state, 2, '预览');
  const submission = decisionSubmission('host', ask, state.drafts);
  assert.deepEqual(submission.skipped, []);
  assert.equal(canSendDecision(ask, submission, caps), false);
  assert.equal(await session.send(ask, caps, rpc, current), 'ignored');
  state.update(ask, { ...draft(state, 1), skipped: true });
  for (const missing of [ITEM_COMMENT_SKIPPED, ITEM_QUESTION_ID, BOTS_ITEMS]) {
    assert.equal(await session.send(ask, caps.filter(cap => cap !== missing), rpc, current), 'ignored');
  }
  assert.equal(reads.length + writes.length, 0);
});

test('the preflight refuses stale questions, missing history, a different owner, wrong UID and a changed connection', async () => {
  for (const rejected of [
    { item: { ...item, waitingAsk: 'e20' }, events: [event('e20')] },
    { item: { ...item, status: 'done' }, events: [event()] },
    { item: { ...item, owner: { botId: 'other' } }, events: [event()] },
    { item: { ...item, uid: 'other' }, events: [event()] },
    { item, events: [event('e9')] },
    { item, events: [{ ...event(), actor: { kind: 'owner' } }] },
    { item, events: [event(), event('e20')] },
    { item, events: [event('e10', [{ ...questions[0], multi: true }, ...questions.slice(1)])] },
    { item, events: [event('e10', [{ ...questions[0], options: [{ label: 'C' }] }, ...questions.slice(1)])] },
    { item, events: [event('e10', [{ ...questions[0], prompt: '新题' }, ...questions.slice(1)])] }
  ]) {
    const session = fresh();
    const ask = read(session);
    fill(session.state(note.uid));
    const { rpc, writes } = fixture(() => rejected);
    assert.equal(await session.send(ask, caps, rpc, current), 'changed');
    assert.equal(writes.length, 0);
  }
  const session = fresh();
  const ask = read(session);
  const state = session.state(note.uid);
  fill(state);
  let epoch = 2;
  const { rpc, writes } = fixture(() => { epoch++; return page; });
  assert.equal(await session.send(ask, caps, rpc, () => epoch === 2), 'changed');
  assert.equal(writes.length, 0);
  assert.equal(state.drafts.length, 3);
});

test('late list and chat reads cannot discard newer input, reopen an answered question or clear a replacement draft', async () => {
  const session = fresh();
  const old = read(session);
  const state = session.state(note.uid);
  const earlier = beginAskRead();
  const closed = { ...item, status: 'done', lastEventId: 'e11' };
  const delayed = Promise.withResolvers();
  const inflight = session.read(note.uid, fixture(() => delayed.promise).rpc, current);
  edit(state, 1, '刚打好的字');
  session.accept(earlier, closed);
  delayed.resolve({ item: closed, events: [] });
  await inflight;
  assert.equal(draft(state, 1).other, '刚打好的字');
  const stale = beginAskRead();
  const replacement = { item: { ...item, waitingAsk: 'e20', lastEventId: 'e20' }, events: [event('e20')] };
  read(session, replacement);
  assert.deepEqual(state.drafts, []);
  edit(state, 1, '新问题草稿');
  session.accept(stale, item, page.events);
  read(session);
  assert.equal(state.ask.eventId, 'e20');
  assert.equal(draft(state, 1).other, '新问题草稿');
  const { rpc, writes } = fixture();
  assert.equal(await session.send(old, caps, rpc, current), 'ignored');
  assert.equal(writes.length, 0);
  session.accept(beginAskRead(), { ...closed, lastEventId: 'e21' });
  assert.equal(state.ask, undefined);
  assert.deepEqual(state.drafts, []);
});

test('missing or malformed history is not a confirmation and leaves the original draft recoverable', async () => {
  const session = fresh();
  const ask = read(session);
  const state = session.state(note.uid);
  fill(state);
  for (const events of [[], [event('e10', [])], [{ ...event(), data: { text: 'incomplete' } }]]) {
    const { rpc, writes } = fixture(() => ({ item, events }));
    assert.equal(await session.send(ask, caps, rpc, current), 'changed');
    assert.equal(writes.length, 0);
    assert.equal(draft(state, 1).other, '明天');
  }
  assert.equal(read(session).eventId, ask.eventId);
  assert.equal(state.drafts.length, 3);
  read(session, { item, events: [event(), { id: 'e11', kind: 'commented', actor: { kind: 'owner' },
    data: { answers: 'e10', decisions: [{}, {}, {}] } }] });
  assert.equal(state.ask, undefined);
  assert.deepEqual(state.drafts, []);
});

test('a source click uses the latest owned item chat id, falling back to details if the callback or target is missing', async () => {
  const session = fresh();
  const { rpc } = fixture((_, count) => count === 1 ? page :
    { item: { ...item, chat: { id: 'new-source' } }, events: page.events });
  const routes = [];
  const details = () => routes.push('details');
  const onSourceChat = id => routes.push(id);
  await session.read(note.uid, rpc, current);
  const latest = await session.read(note.uid, rpc, current);
  openAskSource(latest.item, onSourceChat, details);
  openAskSource(latest.item, undefined, details);
  openAskSource(undefined, onSourceChat, details);
  assert.deepEqual(routes, ['new-source', 'details', 'details']);
});

const code = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');

test('chat and task cards share the same draft model, lazy reads, refresh hook and separate route buttons', () => {
  const chat = code('BotItemChatCard');
  const tasks = code('BotItemsPage');
  for (const surface of [chat, tasks]) {
    assert.match(surface, /botAskSession\(this\.hostId,/);
    assert.match(surface, /BotItemDecisionCard\(\{/);
    assert.match(surface, /session\.send\(/);
    assert.doesNotMatch(surface, /new BotDecisionSender|\$drafts/);
  }
  assert.match(chat, /\.onVisibleAreaChange\(\[0\][\s\S]*?this\.loadAsk\(\)/);
  assert.match(chat, /if \(this\.expanded\) this\.loadAsk\(\)/);
  assert.match(chat, /result\?\.ask\?\.eventId === this\.summary\.questionId/);
  assert.match(chat, /if \(result === 'sent'\) \{\s*changed\?\.\(\);\s*if \(current\(\)\) await this\.loadAsk\(\)/);
  assert.match(chat, /openAskSource\(result\?\.item, this\.onSourceChat,/);
  assert.ok(chat.indexOf('BotItemDecisionCard({') > chat.indexOf('ForEach(this.attachments()'));
  assert.match(code('BotItemDecisionCard'), /@ObjectLink answers: BotAskState/);
});

test('the complete bot_ask string set is referenced and translated with matching format arguments', () => {
  const source = ['BotItemChatCard', 'BotItemsPage', 'BotItemDecisionCard'].map(code).join('\n');
  const refs = new Set([...source.matchAll(/app\.string\.(bot_ask_\w+)/g)].map(match => match[1]));
  const resources = lang => {
    const url = new URL('../entry/src/main/resources/' + lang + '/element/string.json', import.meta.url);
    const entries = JSON.parse(readFileSync(url, 'utf8')).string.filter(entry => entry.name.startsWith('bot_ask_'));
    const map = new Map(entries.map(entry => [entry.name, entry.value]));
    assert.equal(map.size, entries.length);
    assert.deepEqual(new Set(map.keys()), refs);
    return map;
  };
  const base = resources('base');
  const english = resources('en_US');
  for (const [key, value] of base) {
    assert.deepEqual(english.get(key).match(/%[ds]/g), value.match(/%[ds]/g), key);
    assert.doesNotMatch(english.get(key), /\p{Script=Han}/u, key);
  }
});

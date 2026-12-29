import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import test from 'node:test';
import ts from 'typescript';
import * as decisions from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';
import { projectItemActivity } from '../entry/src/main/ets/ui/models/BotItemActivity.ets';
import { extractBotItemAttachments } from '../entry/src/main/ets/rpc/BotItemAttachments.ets';
import { botItemNoteUpdate } from '../entry/src/main/ets/rpc/BotItemMail.ets';
import { BOTS_ITEMS, ITEM_COMMENT_ID, ITEM_COMMENT_SKIPPED, ITEM_QUESTION_ID, itemEventNumber } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import {
  askCards, beginAskRead, BotAskSession, botAskSession, canReadInlineAsk, openAskSource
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
  for (const changes of [{ uid: '' }, { ownerBotId: 'other' }, { ownerBotId: '' }, { answered: true },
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

// Optional standalone SDK outputs from ets-loader (partial update) and es2abc --module.
// The plain TypeScript harness below cannot detect a dropped ArkUI getter or a wrong update owner.
const askBuildDir = process.env.ORCANEXT_ASK_BUILD_DIR;
if (askBuildDir) {
  test('compiled detailAsk is callable and BotListAsk owns both creation and updates of the list card', () => {
    const js = readFileSync(join(askBuildDir, 'BotItemsPage.js'), 'utf8');
    const abc = readFileSync(join(askBuildDir, 'BotItemsPage.abc'));
    assert.ok(abc.includes('#detailAsk'));
    assert.match(js, /\bdetailAsk\(\) \{/);
    assert.doesNotMatch(js, /get detailAsk|this\.detailAsk\b(?!\()/);
    assert.equal(js.match(/this\.detailAsk\(\)/g)?.length, 7);
    const [page, list] = js.split('class BotListAsk extends ViewPU');
    assert.match(page, /new BotListAsk\(this,[^]*?this\.updateStateVarsOfChildByElmtId\(elmtId, \{[^}]*available: this\.canReply\(\)/);
    assert.match(list, /new BotItemDecisionCard\(this,[^]*?this\.updateStateVarsOfChildByElmtId\(elmtId, \{[^}]*caps: this\.caps[^}]*available: this\.available/);
  });
}

// Execute the card's real non-DSL methods, including the progress call from the device stack.
function component(name, methods, deps, fields) {
  const text = code(name);
  const body = methods.map(method => {
    const match = text.match(new RegExp('^  (?:private )?(?:async |get )?' + method + '\\([^]*?^  }', 'm'));
    assert.ok(match, method);
    return match[0];
  });
  const { outputText } = ts.transpileModule('class View {\n' + body.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  });
  return Object.assign(Function(...Object.keys(deps), outputText + ';return new View()')(...Object.values(deps)), fields);
}

function cardFor(state, onSubmit = () => assert.fail('stale submit')) {
  return component('BotItemDecisionCard', ['aboutToDisappear', 'currentAsk', 'step', 'questions', 'displayQuestion',
    'editable', 'draft', 'update', 'move', 'skip', 'progress', 'tooLong', 'canSubmit', 'submit'],
  { ...decisions, extractBotItemAttachments, localizedArgs: (_, ...values) => values.join('/'), $r: name => name },
  { ...askCards(state, state.hostId, state.botId, state.uid)[0], hostId: state.hostId, caps, mounted: true,
    available: true, isCurrent: current, stepKey: '', onSubmit });
}

function checkRetired(card, staleDraft) {
  assert.deepEqual(card.questions(), []);
  assert.equal(card.progress(), '');
  assert.equal(card.tooLong(), false);
  assert.equal(card.canSubmit(0), false);
  assert.deepEqual(card.draft(0).labels, []);
  card.move(0, 1);
  card.update(0, staleDraft);
  card.skip(0);
  card.submit(0);
}

test('the last dirty card redraw after a recommended 0 or ordinary choice, receipt or preflight close is inert', async () => {
  for (const label of ['A', 'B']) {
    for (const closed of [false, true]) {
      const session = fresh();
      const data = { item, events: [event('e10', [{ ...questions[0], recommended: 0 }])] };
      read(session, data);
      const state = session.state(item.uid);
      const { rpc, reads, writes } = fixture(() => closed ? { item: { ...item, status: 'done' }, events: [] } : data);
      const calls = [];
      const card = cardFor(state, ask => calls.push(session.send(ask, caps, rpc, current)));
      assert.equal(card.progress(), '0/1');
      assert.equal(card.questions()[0].decision.replies[0].recommended, true);
      assert.equal(card.canSubmit(0), false);
      const draft = pickDecision(card.draft(0), card.questions()[0].decision, label);
      card.update(0, draft);
      assert.equal(card.progress(), '1/1');
      assert.equal(card.canSubmit(0), true);
      card.submit(0);
      card.submit(0);
      assert.deepEqual(await Promise.all(calls), [closed ? 'changed' : 'sent']);
      assert.equal(reads.length, 1);
      assert.deepEqual(writes.map(request => request.text), closed ? [] : [label]);
      assert.equal(state.ask, undefined);
      assert.deepEqual(askCards(state, 'host', 'bot', item.uid), []);
      checkRetired(card, draft);
      card.ask = undefined;
      checkRetired(card, draft);
      assert.equal(calls.length, 1);
      assert.deepEqual(state.drafts, []);
    }
  }
});

test('step changes reject old callbacks, drafts do not rekey a card, and replacement invalidates its entire tree', () => {
  const session = fresh();
  const ask = read(session);
  const state = session.state(item.uid);
  const card = cardFor(state);
  const key = () => askCards(state, 'host', 'bot', item.uid)[0].key;
  const old = key();
  for (const args of [['other', 'bot', item.uid], ['host', 'other', item.uid], ['host', 'bot', 'other']]) {
    assert.deepEqual(askCards(state, ...args), []);
  }
  const first = pickDecision(card.draft(0), ask.decisions[0], 'A');
  card.update(0, first);
  card.move(0, 1);
  card.skip(0);
  card.update(0, { ...first, labels: ['B'] });
  assert.deepEqual(draft(state, 0), first);
  card.skip(1);
  assert.equal(card.questions()[0].index, 2);
  for (const label of ['生产', '预览']) card.update(2, pickDecision(card.draft(2), ask.decisions[2], label));
  card.update(2, typeDecision(card.draft(2), ask.decisions[2], '本地'));
  assert.match(decisionSubmission('host', ask, state.drafts).text, /生产, 预览, 本地/);
  assert.equal(card.canSubmit(2), true);
  assert.equal(card.canSubmit(1), false);
  state.busy = true;
  assert.equal(key(), old);
  assert.equal(card.canSubmit(2), false);
  state.busy = false;
  card.isCurrent = () => false;
  card.skip(2);
  assert.equal(card.canSubmit(2), false);
  assert.equal(card.draft(2).other, '本地');
  card.isCurrent = current;
  assert.equal(read(session), ask);
  for (const decisions of [[null], [{ question: 'missing' }]]) {
    assert.equal(session.accept(beginAskRead(), { ...item, question: { eventId: 'e10', decisions } }), undefined);
    assert.equal(key(), old);
    assert.equal(state.drafts.length, 3);
  }
  const replacement = event();
  replacement.data.images = [{ path: '/other', name: 'new' }];
  read(session, { item, events: [replacement] });
  assert.notEqual(key(), old);
  checkRetired(card, first);
  const other = cardFor(state);
  const previous = key();
  read(session, { item, events: [replacement, { id: 'e11', kind: 'commented', actor: { kind: 'owner' },
    data: { answers: 'e10', decisions: [{}] } }] });
  assert.notEqual(key(), previous);
  checkRetired(other, first);
  const last = cardFor(state);
  last.aboutToDisappear();
  checkRetired(last, first);
  assert.deepEqual(state.ask.open, [1, 2]);
  assert.equal(draft(state, 2).other, '本地');
});

test('rapid A to B to A changes retire the first card without putting prompt bodies or attachment paths in keys', () => {
  const session = fresh();
  const first = read(session);
  const state = session.state(item.uid);
  const get = () => askCards(state, 'host', 'bot', item.uid)[0];
  const original = get();
  assert.deepEqual(JSON.parse(original.key), ['host', 'bot', item.uid, first.eventId, state.questionVersion, first.open]);
  const card = cardFor(state);
  const updated = event();
  updated.data.images = [{ path: '/private/photo.png', name: 'photo.png' }];
  read(session, { item, events: [updated] });
  const changed = get();
  assert.notEqual(changed.key, original.key);
  assert.doesNotMatch(changed.key, /private|photo|部署位置/);
  read(session);
  assert.deepEqual(get().ask, original.ask);
  assert.notEqual(get().key, original.key);
  checkRetired(card, decisionDraft('host', first, 0, []));
  assert.deepEqual(state.drafts, []);
});

test('a receipt after chat retirement closes the shared ask without calling the detached parent', async () => {
  const session = fresh();
  const ask = read(session);
  const answers = session.state(item.uid);
  fill(answers);
  const waiting = Promise.withResolvers();
  const sent = Promise.withResolvers();
  const { rpc, writes } = fixture(undefined, () => { sent.resolve(); return waiting.promise; });
  const callbacks = [];
  const view = component('BotItemChatCard', ['submit', 'aboutToDisappear'], {
    botAskSession: () => session, inlineAskMatches: () => true
  }, { hostId: 'host', botId: 'bot', canRead: current, answers, caps, generation: 5,
    service: { rpcFor: () => rpc }, onItemsChanged: () => callbacks.push('changed'), loadAsk: () => callbacks.push('load') });
  const sending = view.submit(ask);
  await sent.promise;
  view.aboutToDisappear();
  waiting.resolve({ eventId: 'e12' });
  await sending;
  assert.deepEqual(callbacks, []);
  assert.equal(answers.ask, undefined);
  assert.equal(answers.busy, false);
  assert.equal(writes.length, 1);
});

test('a synchronous disconnect, a retired refresh and a throwing parent callback release page busy', async () => {
  for (const action of ['disconnect', 'retire', 'hide', 'throw', 'refresh']) {
    const session = fresh();
    read(session);
    const card = askCards(session.state(item.uid), 'host', 'bot', item.uid)[0];
    let notified = 0;
    const view = component('BotItemsPage', ['submitDecisionReply', 'write', 'online'], {
      ConnectionState: { Connected: 'connected' }, $r: x => x, localized: x => x,
      sendError: e => e.message, friendlyError: e => e.message
    }, { visible: true, hostId: 'host', bot: { id: 'bot' }, state: 'connected', epoch: 2, token: 1, caps,
      currentCard: current, askSession: () => session, service: { getHostSnapshot: () => ({ connectionEpoch: 2 }),
        rpcFor: () => { throw Error('disconnect'); } },
      refresh: async () => {
        if (action === 'retire') view.hostId = 'elsewhere';
        if (action === 'hide') view.visible = false;
        if (action === 'refresh') throw Error('refresh');
      },
      onItemsChanged: () => { notified++; if (action === 'throw') throw Error('callback'); } });
    view.submitDecisionReply(card, true);
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(view.busy, false);
    assert.equal(notified, ['disconnect', 'throw'].includes(action) ? 1 : 0);
    assert.equal(view.problem, action === 'throw' ? 'callback' : action === 'refresh' ? 'refresh' : 'disconnect');
  }
});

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
  assert.match(chat, /inlineAskMatches\(this\.summary, result\?\.ask\)/);
  assert.match(chat, /await session\.send\([^]*?if \(!current\(\)\) return;\s*if \(result === 'sent'\) \{\s*changed\?\.\(\);\s*if \(current\(\)\) await this\.loadAsk\(\)/);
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

function detailView(session, fetchItem, overrides = {}) {
  const statusRpc = { status: async () => ({ capabilities: caps, runtimeId: 'rt' }) };
  return component('BotItemsPage', ['readItem', 'publishItem', 'confirmVisibleItemRead', 'detailAsk', 'select', 'resetDetail', 'cancelPosition', 'online',
    'currentCard', 'currentDetail', 'canReply', 'mediaAvailable', 'submitDecisionReply',
    'aboutToAppear', 'requestRefresh', 'refresh', 'verifyCapabilities', 'currentRead', 'loadPartialAsks'], {
    BOTS_ITEMS, ConnectionState: { Connected: 'connected' },
    itemEventNumber, needsDecisionHistory: decisions.needsDecisionHistory, snapshots: { write() {} },
    pairingScope: profile => profile.hostId, snapshotKind: () => 'items', friendlyError: e => e.message,
    beginAskRead, projectItemActivity, retainEarlierEvents: decisions.retainEarlierEvents,
    $r: key => key, localized: key => key
  }, { uid: item.uid, bot: { id: 'bot' }, hostId: 'host', scope: 'items', epoch: 2, token: 7, visible: true,
    caps, capsEpoch: 0, state: 'connected', mediaHost: 'host', mediaEpoch: 2, needsYouOpen: true,
    itemScroll: { currentOffset: () => ({ yOffset: 0 }) },
    service: {
      getHostSnapshot: () => ({ state: 'connected', profile: { hostId: 'host' }, connectionEpoch: 2 }),
      rpcFor: () => statusRpc
    },
    write: () => assert.fail('unexpected write'),
    askSession: () => session, fetchItem, positionAfterLayout() {}, ...overrides });
}

// Evaluate the two actual ArkUI argument objects. For a retained key only @Prop values
// change, while the captured card, callbacks and paging state stay on the same instance.
function listCardFor(view) {
  const [parent, list] = code('BotItemsPage').split('struct BotListAsk');
  assert.match(list, /@ObjectLink answers: BotAskState/);
  assert.match(list, /@Prop available: boolean/);
  assert.match(list, /@Prop caps: string\[\]/);
  assert.match(list, /ForEach\(askCards\([^]*?this\.attachments\(card\)[^]*?BotItemDecisionCard\(\{[^]*?=> card\.key\)/);
  assert.doesNotMatch(parent, /\blistAnswer\b/);
  function bindings(source, child, param) {
    const props = source.match(new RegExp(child + '\\((\\{[^]*?\\n\\s*\\})\\)'))[1];
    const { outputText } = ts.transpileModule('return (' + props + ')', {
      compilerOptions: { target: ts.ScriptTarget.ES2022 }
    });
    return Function(param, outputText);
  }
  const containerProps = bindings(parent, 'BotListAsk', 'state');
  const childProps = bindings(list, 'BotItemDecisionCard', 'card');
  const [state] = view.listAsks;
  const container = containerProps.call(view, state);
  const currentCard = () => askCards(container.answers, container.hostId, container.botId, item.uid)[0];
  const original = currentCard();
  const card = Object.assign(cardFor(state), childProps.call(container, original));
  function updateProps(target, props) {
    target.available = props.available;
    target.caps = props.caps;
  }
  function render(available) {
    assert.equal(view.listAsks[0], state);
    assert.equal(currentCard().key, original.key);
    updateProps(container, containerProps.call(view, state));
    updateProps(card, childProps.call(container, original));
    assert.equal(card.available, available);
    assert.deepEqual(card.caps, view.caps);
    assert.equal(card.editable(card.questions()[0].index), available);
  }
  return { card, render };
}

function twoQuestions() {
  const path = '@/agent-session-attachments/00000000-0000-0000-0000-000000000001/';
  const context = '资料\n' + path + 'one.pdf\n' + path + 'two.pdf';
  const prompts = ['版本', '日期'].map((prompt, i) => ({
    prompt, options: (i ? ['今天', '明天'] : ['A', 'B']).map(label => ({ label })), recommended: 0
  }));
  const question = { eventId: 'e10', text: context, decisions: decisions.fromAsk({ questions: prompts }) };
  const ask = event('e10', prompts);
  ask.data.ask.context = context;
  return { item: { ...item, question }, events: [ask] };
}

test('a retained list card tracks queued refresh, back from detail, disconnect and reconnect', async () => {
  const data = twoQuestions(), session = fresh();
  const host = { profile: { hostId: 'host' }, state: 'connected', connectionEpoch: 2 };
  const gates = Array.from({ length: 4 }, () => Promise.withResolvers());
  let notify, reads = 0;
  const rpc = {
    status: async () => ({ capabilities: reads === 1 ? [BOTS_ITEMS] : caps }),
    readBotItems: async () => { await gates[reads++].promise; return { items: [data.item] }; }
  };
  const view = detailView(session, async () => data, {
    active: true, scope: 'items', epoch: 0, items: [], selected: [], seen: 0,
    service: { observeHosts: callback => { notify = callback; }, getHostSnapshot: () => host, rpcFor: () => rpc }
  });
  const settle = () => new Promise(resolve => setImmediate(resolve));
  view.aboutToAppear();
  notify();
  view.requestRefresh();
  gates[0].resolve();
  await settle();
  assert.equal(reads, 2);
  const { card, render } = listCardFor(view);
  assert.equal(card.available, false);
  render(false);
  gates[1].resolve();
  await settle();
  render(true);
  await view.select(item.uid);
  assert.equal(card.isCurrent(), false);
  assert.equal(view.detailAsk(), card.ask);
  await view.select('');
  render(false);
  gates[2].resolve();
  await settle();
  render(true);
  host.state = 'disconnected';
  notify();
  render(false);
  host.state = 'connected';
  host.connectionEpoch++;
  notify();
  render(false);
  gates[3].resolve();
  await settle();
  render(true);
  host.connectionEpoch++;
  assert.equal(card.editable(0), false);
  card.onSubmit(card.ask);
  host.connectionEpoch--;
  read(session, { item: { ...item, waitingAsk: 'e20', lastEventId: 'e20' }, events: [event('e20')] });
  assert.equal(card.isCurrent(), false);
  card.onSubmit(card.ask);
  checkRetired(card, decisionDraft('host', card.ask, 0, []));
});

test('two PDFs and two recommended index-zero choices allow edits at every step and one verified submit', async () => {
  const data = twoQuestions(), session = fresh();
  const state = session.state(item.uid);
  session.accept(beginAskRead(), data.item);
  const { rpc, reads, writes } = fixture(() => data);
  const sending = [];
  const view = detailView(session, async () => data, {
    uid: '', listAsks: [state], write: action => sending.push(action()),
    service: { getHostSnapshot: () => ({ profile: { hostId: 'host' }, state: 'connected', connectionEpoch: 2 }),
      rpcFor: () => rpc }
  });
  const { card, render } = listCardFor(view);
  assert.deepEqual(card.ask.files.map(file => file.name), ['one.pdf', 'two.pdf']);
  for (const index of [0, 1]) {
    render(true);
    const question = card.questions()[0];
    assert.equal(question.index, index);
    assert.equal(question.decision.replies[0].recommended, true);
    assert.equal(card.progress(), index + '/2');
    assert.equal(card.canSubmit(index), false);
    card.submit(index);
    assert.equal(sending.length, 0);
    card.update(index, pickDecision(card.draft(index), question.decision, question.decision.replies[0].label));
    if (!index) card.move(0, 1);
  }
  assert.equal(read(session, data), card.ask);
  render(true);
  assert.equal(card.progress(), '2/2');
  assert.equal(card.canSubmit(1), true);
  assert.deepEqual(card.draft(1).labels, ['今天']);
  card.move(1, -1);
  assert.deepEqual(card.draft(0).labels, ['A']);
  card.submit(0);
  card.submit(0);
  await Promise.all(sending);
  assert.equal(sending.length, 1);
  assert.equal(reads.length, 1);
  assert.deepEqual(writes.map(w => [w.questionId, w.text]), [['e10', '版本 → A\n日期 → 今天']]);
  assert.equal(state.ask, undefined);
});

test('detail gates the live card and rejects a stale submit even after an otherwise matching read', async () => {
  const view = detailView(fresh(), async () => page);
  await view.select(item.uid);
  const [card] = askCards(view.detailAnswers, 'host', 'bot', item.uid);
  assert.equal(view.detailAsk(), card.ask);
  assert.equal(view.currentCard(card, true), true);
  for (const [field, value] of [['hostId', 'other'], ['bot', { id: 'other' }], ['uid', 'other'],
    ['detailVersion', view.detailVersion + 1], ['detailKind', 'stale'], ['detailAnswers', undefined]]) {
    const saved = view[field];
    view[field] = value;
    assert.equal(view.detailAsk(), undefined, field);
    assert.equal(view.currentCard(card, true), false, field);
    view.submitDecisionReply(card, true);
    view[field] = saved;
    assert.equal(view.currentCard(card, true), true, field);
  }
  for (const [field, value] of [['targetQuestion', 'e20'], ['epoch', 3], ['inlineReplyUid', item.uid],
    ['stale', true], ['loading', true], ['visible', false]]) {
    const saved = view[field];
    view[field] = value;
    assert.equal(view.currentCard(card, true), false, field);
    view.submitDecisionReply(card, true);
    view[field] = saved;
  }
});

test('list, detail, back and reread preserve the draft without sending and retire replaced or closed cards', async () => {
  const session = fresh();
  read(session);
  const state = session.state(item.uid);
  const [card] = askCards(state, 'host', 'bot', item.uid);
  let data = page;
  const listRpc = {
    status: async () => ({ capabilities: caps, runtimeId: 'rt' }),
    readBotItems: async () => ({ items: [data.item], seenEventId: 'e10' })
  };
  const view = detailView(session, async () => data, {
    uid: '', listAsks: [state], items: [], selected: [], seen: 0, active: true,
    service: {
      getHostSnapshot: () => ({ state: 'connected', profile: { hostId: 'host' }, connectionEpoch: 2 }),
      rpcFor: () => listRpc
    }
  });
  assert.equal(view.currentCard(card, false), true);
  edit(state, 0, 'B');
  await view.select(item.uid);
  assert.equal(view.currentCard(card, false), false);
  assert.equal(view.currentCard(card, true), true);
  await view.select('');
  await new Promise(resolve => setImmediate(resolve));
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(view.detailAsk(), undefined);
  assert.equal(view.currentCard(card, true), false);
  assert.equal(view.currentCard(card, false), true);
  await view.select(item.uid);
  await view.select(item.uid);
  assert.equal(view.currentCard(card, true), true);
  assert.deepEqual(draft(state, 0).labels, ['B']);
  data = { item: { ...item, waitingAsk: 'e20', lastEventId: 'e20' }, events: [event('e20')] };
  await view.select(item.uid);
  const [next] = askCards(state, 'host', 'bot', item.uid);
  assert.equal(view.currentCard(card, true), false);
  view.submitDecisionReply(card, true);
  assert.equal(view.currentCard(next, true), true);
  data = { item: { ...item, waitingAsk: undefined, lastEventId: 'e21', status: 'done' }, events: [] };
  await view.select(item.uid);
  assert.equal(view.detailKind, 'closed');
  assert.equal(view.detailAsk(), undefined);
  assert.equal(view.currentCard(next, true), false);
  view.submitDecisionReply(next, true);
  assert.deepEqual(askCards(state, 'host', 'bot', item.uid), []);
});

test('detail reads begun before a newer chat read or draft edit reuse exactly the matching live snapshot', async () => {
  for (const byNumber of [true, false]) {
    for (const editAfter of [true, false]) {
      const session = fresh();
      const pending = Promise.withResolvers();
      const reads = [];
      const view = detailView(session, id => { reads.push(id); return pending.promise; }, byNumber ?
        { uid: '', initialItemNumber: item.number, pendingInitialItem: true } : {});
      if (editAfter) read(session);
      const request = view.readItem(byNumber ? String(item.number) : item.uid, 7);
      if (editAfter) edit(session.state(item.uid), 1, '保留我的草稿');
      else await session.read(item.uid, fixture().rpc, current);
      const original = session.state(item.uid).ask;
      pending.resolve(page);
      await request;
      assert.equal(view.uid, item.uid);
      assert.equal(view.detailKind, 'ready');
      assert.equal(view.detailAsk(), original);
      assert.equal(view.detailAnswers, session.state(item.uid));
      assert.equal(reads.length, 1);
      if (editAfter) assert.equal(draft(view.detailAnswers, 1).other, '保留我的草稿');
      read(session, { item: { ...item, waitingAsk: 'e20', lastEventId: 'e20' }, events: [event('e20')] });
      assert.equal(view.detailAsk(), undefined, 'a live shared replacement cannot silently change this detail target');
    }
  }
});

test('conflicting closures, replacements and open slots trigger at most one reread, pinned to resolved UID', async () => {
  for (const newer of [
    { item: { ...item, question: null, waitingAsk: undefined, status: 'done', lastEventId: 'e11' }, events: [] },
    { item: { ...item, waitingAsk: 'e20', lastEventId: 'e20' }, events: [event('e20')] },
    { item: { ...item, lastEventId: 'e11' }, events: [event(), { id: 'e11', kind: 'commented',
      actor: { kind: 'owner' }, data: { answers: 'e10', decisions: [{}] } }] }
  ]) {
    const session = fresh();
    const pending = Promise.withResolvers(), ids = [];
    const view = detailView(session, id => { ids.push(id); return pending.promise; },
      { uid: '', initialItemNumber: 7, pendingInitialItem: true });
    const request = view.readItem('7', 7);
    read(session, newer);
    pending.resolve(page);
    await request;
    assert.deepEqual(ids, ['7', item.uid]);
    assert.equal(view.detailKind, 'stale');
    assert.equal(view.detailAsk(), undefined);
    assert.equal(view.detailPreview, undefined);
    view.fetchItem = async () => newer;
    await view.readItem(item.uid, 7);
    assert.equal(view.detailKind, newer.item.status === 'done' ? 'closed' : 'ready');
    assert.deepEqual(view.detailAsk()?.open, session.state(item.uid).ask?.open);
  }
});

test('same event with different prompts, context, choices or open slots is not a safe reuse', () => {
  for (const changed of [
    event('e10', [{ ...questions[0], prompt: '新题' }, ...questions.slice(1)]),
    event('e10', [{ ...questions[0], recommended: 1 }, ...questions.slice(1)]),
    event('e10', [{ ...questions[0], options: [{ label: 'C' }] }, ...questions.slice(1)]),
    { ...event(), data: { ask: { context: '不同的上下文', questions } } }
  ]) {
    const session = fresh();
    const stamp = beginAskRead();
    const latest = read(session, { item, events: [changed] });
    assert.equal(session.resolve(stamp, item, page.events).kind, 'stale');
    assert.equal(session.state(item.uid).ask, latest);
  }
});

test('host, epoch, Bot, uid, token and disappearance fence an in-flight read before publishing anything', async () => {
  for (const overrides of [{ hostId: 'other' }, { epoch: 3 }, { bot: { id: 'other' } }, { uid: 'other' },
    { token: 8 }, { visible: false }]) {
    const session = fresh();
    const view = detailView(session, async () => page);
    const read = view.readItem(item.uid, 7);
    Object.assign(view, overrides);
    await read;
    assert.equal(view.page, undefined);
    assert.equal(session.state(item.uid).ask, undefined);
  }
});

test('covered preview is not a send authority, cannot resurrect a receipt and incomplete pages stay recoverable', async () => {
  const session = fresh();
  const question = { eventId: 'e10', text: '版本', decisions: [{ question: '版本',
    replies: [{ label: 'A' }, { label: 'B' }] }] };
  const summary = { ...item, question };
  const damaged = { item: summary, events: [{ ...event(), data: { text: 'backup' } }] };
  assert.equal(session.resolve(beginAskRead(), { ...item, owner: { botId: 'other' } }).kind, 'invalid');
  assert.equal(session.resolve(beginAskRead(), item).kind, 'pending');
  let calls = 0;
  const view = detailView(session, async () => { calls++; return damaged; });
  await view.readItem(item.uid, 7);
  assert.equal(calls, 2);
  assert.equal(view.detailKind, 'pending');
  assert.equal(view.detailPreview.decisions[0].replies.length, 2);
  assert.equal(view.detailAsk(), undefined);
  assert.equal(session.state(item.uid).ask, undefined);
  const live = session.accept(beginAskRead(), summary);
  edit(session.state(item.uid), 0, 'B');
  for (const incomplete of [damaged, { item: summary, events: [] }, { item: summary, events: [event('e10', [])] }]) {
    const { rpc, writes } = fixture(() => incomplete);
    assert.equal(await session.send(live, caps, rpc, current), 'changed');
    assert.equal(writes.length, 0);
    assert.deepEqual(draft(session.state(item.uid), 0).labels, ['B']);
  }
  const { rpc, writes } = fixture(() => ({ item: summary, events: [event('e10', [questions[0]])] }));
  assert.equal(await session.send(live, caps, rpc, current), 'sent');
  assert.equal(writes.length, 1);
  const after = session.resolve(beginAskRead(), summary, damaged.events);
  assert.equal(after.kind, 'stale');
  assert.equal(after.preview, undefined);
});

test('loading earlier history rechecks the old head stamp and retains overlapping earlier events after retry', async () => {
  const session = fresh();
  const initial = { ...page, earlierCursor: 'e10' };
  const older = { id: 'e7', actor: { kind: 'bot' }, kind: 'commented', data: { text: 'older' } };
  const loaded = { item, events: [older, event()], earlierCursor: 'e7' };
  const replacement = { item: { ...item, waitingAsk: 'e20', lastEventId: 'e20' },
    events: [event(), event('e20')], earlierCursor: 'e10' };
  const pending = [initial, loaded, replacement];
  const view = detailView(session, async () => pending.shift());
  await view.readItem(item.uid, 7);
  read(session, replacement);
  await view.readItem(item.uid, 7, 'e10');
  assert.equal(view.detailAsk().eventId, 'e20');
  assert.equal(view.activity.earlier, 0);
  assert.deepEqual(view.page.events.map(e => e.id), ['e7', 'e10', 'e20']);
  assert.equal(view.page.earlierCursor, 'e7');
  assert.equal(decisions.retainEarlierEvents({ ...replacement, events: [event('e20')] }, loaded).events.length, 1);
});

test('malformed targets and partial summaries stay read-only, while an explicit free-form ask remains editable', () => {
  const s = fresh();
  const question = { eventId: 'e10', text: 'plain' };
  const legacy = { ...item, question, waitingAsk: undefined };
  const textOnly = [{ ...event(), data: { text: 'plain' } }];
  assert.equal(s.resolve(beginAskRead(), legacy, textOnly).kind, 'invalid');
  assert.equal(s.resolve(beginAskRead(), legacy).kind, 'pending');
  assert.equal(s.resolve(beginAskRead(), { ...item, question: { ...question, eventId: 'e20' } }, page.events).kind,
    'invalid');
  assert.equal(s.resolve(beginAskRead(), { ...item, question: { ...question, partiallyAnswered: true } },
    page.events).kind, 'pending');
  assert.equal(s.resolve(beginAskRead(), { ...item, question: { ...question,
    decisions: [{ question: 'other', replies: [] }] } }, page.events).kind, 'invalid');
  assert.equal(s.resolve(beginAskRead(), item, [event('e10', [questions[1]])]).kind, 'ready');
});

test('a late preflight cannot use the safe display shortcut to authorize a write', async () => {
  const s = fresh(), ask = read(s);
  fill(s.state(item.uid));
  const delayed = Promise.withResolvers();
  const { rpc, writes } = fixture(() => delayed.promise);
  const sending = s.send(ask, caps, rpc, current);
  read(s);
  delayed.resolve(page);
  assert.equal(await sending, 'changed');
  assert.deepEqual(writes, []);
  assert.equal(s.state(item.uid).drafts.length, 3);
});

test('read reports five distinct outcomes, with no authority for invalid or expired reads', async () => {
  const s = fresh();
  const { rpc, reads } = fixture();
  assert.deepEqual(await s.read(item.uid, rpc, () => false), { kind: 'stale' });
  assert.equal(reads.length, 0);
  const wrong = fixture(() => ({ item: { ...item, owner: { botId: 'other' } }, events: page.events }));
  assert.deepEqual(await s.read(item.uid, wrong.rpc, current), { kind: 'invalid' });
  const absent = fixture(() => ({ item, events: [] }));
  assert.equal((await s.read(item.uid, absent.rpc, current)).kind, 'pending');
  assert.equal((await s.read(item.uid, rpc, current)).kind, 'ready');
  const end = fixture(() => ({ item: { ...item, status: 'done' }, events: page.events }));
  assert.equal((await s.read(item.uid, end.rpc, current)).kind, 'closed');
  assert.equal((await s.read(item.uid, rpc, current)).kind, 'stale');
  assert.equal(s.state(item.uid).ask, undefined);
});

test('an unchanged list summary cannot replace live context or authorize a detached preview', async () => {
  const s = fresh();
  const question = { eventId: 'e10', text: '版本', decisions: [{ question: '版本',
    replies: [{ label: 'A' }, { label: 'B' }] }] };
  const info = { ...item, question };
  const full = { ...event(), data: { ask: { context: 'live context', questions: [questions[0]] } } };
  const live = s.accept(beginAskRead(), info, [full]);
  assert.equal(s.accept(beginAskRead(), info), live);
  edit(s.state(item.uid), 0, 'B');
  const preview = s.resolve(beginAskRead(), info, [{ ...full, data: { text: 'backup' } }]).preview;
  assert.equal(preview.context, '');
  const { rpc, reads } = fixture();
  assert.equal(await s.send(preview, caps, rpc, current), 'ignored');
  assert.deepEqual(reads, []);
  assert.equal(s.state(item.uid).ask, live);
});

test('a slow partial history cannot starve a newer request and failure does not leave the list spinning', async () => {
  const data = twoQuestions();
  const session = fresh();
  const host = { profile: { hostId: 'host' }, state: 'connected', connectionEpoch: 2 };
  let n = 0;
  const history = Promise.withResolvers();
  const rpc = {
    status: async () => ({ capabilities: caps }),
    readBotItems: async () => {
      if (++n === 2) throw Error('timeout');
      return { items: [data.item, { ...data.item, uid: 'other', owner: { botId: 'other' } }] };
    }
  };
  const view = detailView(session, async () => data, {
    active: true, scope: 'items', epoch: 2, items: [], selected: [], seen: 0, uid: '',
    service: { getHostSnapshot: () => host, rpcFor: () => rpc },
    loadPartialAsks: () => history.promise
  });
  await view.refresh();
  assert.equal(view.items.length, 1);
  view.requestRefresh();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(view.loading, false);
  assert.equal(view.stale, true);
  assert.equal(view.problem, 'timeout');
  assert.equal(view.items.length, 1);
  view.requestRefresh();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(view.stale, false);
  assert.equal(view.problem, '');
  assert.equal(n, 3);
  history.resolve();
});

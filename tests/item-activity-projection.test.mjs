import assert from 'node:assert/strict';
import test from 'node:test';
import { beginAskRead, BotAskSession } from '../entry/src/main/ets/ui/models/BotAskSession.ets';
import { projectItemActivity, chatItemBody, activityFileKey } from '../entry/src/main/ets/ui/models/BotItemActivity.ets';
import { decisionDraft, pickDecision, decisionSubmission, canSendDecision }
  from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';
import { botItemNoteUpdate } from '../entry/src/main/ets/rpc/BotItemMail.ets';

// Synthetic E:1–4 and E:1–8. No host, item number, user text or path from the live incident.
const path = n => '/fixture/agent-session-attachments/00000000-0000-0000-0000-00000000000' + n + '/sample.hap';
const bot = { kind: 'bot', name: 'Demo' }, owner = { kind: 'owner' };
const context = '以下是示例安排，正文里保留 (recommended) 这个词。';
const prompt = '请选择下次演示的时间。';
const options = ['周一上午，安排第一轮样例讲解', '周二下午，留出额外的准备时间',
  '周三上午，和下一场演示合并进行', '稍后再安排，等参与者都确认时间'].map(label => ({ label }));
const ask = { context, questions: [{ prompt, options, recommended: 0 }] };
const text = context + '\n\n' + prompt + '\n   - ' + options.map((o, i) => o.label +
  (i === 0 ? ' (recommended)' : '')).join('\n   - ');
const question = { eventId: 'e3', text, gist: '示例安排', decisions: [{ question: prompt,
  replies: options.map((o, i) => ({ ...o, recommended: i === 0 })) }] };
const item = { uid: 'sample', number: 31, owner: { botId: 'demo' }, title: '演示', status: 'needs_you',
  lastEventId: 'e4', question };
const event = (id, kind, data, at, actor = bot) => ({ id, kind, data, at, actor });
const events = [
  event('e1', 'made', { title: item.title }, 1),
  event('e2', 'commented', { text: '样例文件\n@' + path(1) + '\n@' + path(2) }, 2),
  event('e3', 'commented', { ask, text }, 3),
  event('e4', 'status', { to: 'needs_you' }, 3),
  event('e5', 'commented', { text: options[3].label, answers: 'e3', decisions: [{ picks: [3] }] }, 5, owner),
  event('e6', 'status', { to: 'working', cause: 'answer' }, 5, owner),
  event('e7', 'commented', { text: '已记录' }, 7),
  event('e8', 'status', { to: 'waiting', note: '等参与者确认' }, 8)
];
const pending = { item, events: events.slice(0, 4) };
const closed = { item: { ...item, status: 'waiting', question: null, lastEventId: 'e8',
  wait: { text: events[7].data.note, at: 8 } }, events };
const ids = view => view.rows.map(row => row.event.id);
const session = () => new BotAskSession('test-host', 'demo');

test('E:1–4 keeps one question and two reachable files before and after expanding earlier activity', () => {
  const source = structuredClone(pending);
  for (const waitingAsk of [undefined, 'e3']) {
    const s = session();
    const result = s.resolve(beginAskRead(), { ...item, waitingAsk }, pending.events);
    assert.equal(result.kind, 'ready');
    const card = result.ask;
    assert.equal(card.context, context);
    assert.equal(card.decisions.length, 1);
    assert.equal(card.decisions[0].replies.length, 4);
    assert.deepEqual(card.decisions[0].replies.filter(x => x.recommended).map(x => x.label), [options[0].label]);
    assert.equal(canSendDecision(card, decisionSubmission('test-host', card, []), []), false);
    const fourth = pickDecision(decisionDraft('test-host', card, 0, []), card.decisions[0], options[3].label);
    const submission = decisionSubmission('test-host', card, [fourth]);
    assert.equal(canSendDecision(card, submission, []), true);
    assert.equal(submission.text, options[3].label);
    const view = projectItemActivity(pending, card);
    assert.equal(view.earlier, 2);
    assert.deepEqual(ids(view), ['e1', 'e2', 'e3']);
    assert.equal(view.rows[0].kind, 'made');
    assert.equal(view.rows[0].body, '');
    assert.equal(view.rows[1].body, '样例文件');
    assert.equal(view.rows[2].kind, 'current');
    assert.equal(view.rows[2].body, '');
    assert.deepEqual(view.files.map(x => x.path), [path(1), path(2)]);
  }
  assert.deepEqual(pending, source);
});

test('E:1–8 preserves the recorded answer and historical question without reopening or repeating the wait', () => {
  const s = session();
  s.resolve(beginAskRead(), item, pending.events);
  assert.equal(s.resolve(beginAskRead(), closed.item, events).kind, 'closed');
  assert.equal(s.state(item.uid).ask, undefined);
  const view = projectItemActivity(closed);
  assert.deepEqual(ids(view), ['e1', 'e2', 'e3', 'e5', 'e7']);
  assert.equal(view.earlier, 0);
  assert.equal(view.rows[2].kind, 'history');
  assert.equal(view.rows[2].body, context);
  assert.equal(view.rows[3].body, options[3].label);
  assert.equal(view.rows[4].body, '已记录');
  assert.deepEqual(view.files.map(x => x.path), [path(1), path(2)]);
});

test('merge only adjacent, same author, same time and unannotated statuses with a known target', () => {
  for (const i of [3, 5]) {
    for (const change of [
      e => { e.at++; }, e => { e.actor.name = 'other'; }, e => { e.actor.kind = 'other'; },
      e => { e.data.note = '保留说明'; }, e => { e.data.reason = '原因'; }, e => { e.at = undefined; },
      e => { e.data.text = '重要备注'; }
    ]) {
      const copy = structuredClone(closed);
      // Give the status its own actor object before editing the fixture.
      copy.events[i].actor = { ...copy.events[i].actor };
      change(copy.events[i]);
      assert.ok(ids(projectItemActivity(copy)).includes(events[i].id));
    }
    const copy = structuredClone(closed);
    copy.events.splice(i, 0, event('e91', 'edited', {}, events[i].at));
    assert.ok(ids(projectItemActivity(copy)).includes(events[i].id));
  }
  const view = changes => ids(projectItemActivity({ item: closed.item, events: changes }));
  assert.ok(view(events.slice(4)).includes('e6'));
  assert.ok(view([events[2], { ...events[3], data: { to: 'working' } }]).includes('e4'));
  assert.ok(view([events[2], events[4], { ...events[5], data: { to: 'working' } }]).includes('e6'));
  assert.ok(view([events[2], { ...events[4], data: { answers: 'e99' } }, events[5]]).includes('e6'));
  assert.ok(view([events[2], { ...events[4], data: { answers: 'e3', plain: true } }, events[5]]).includes('e6'));
  assert.ok(view([events[1], events[3]]).includes('e4'));
  assert.ok(view([{ ...events[7], at: 6 }]).includes('e8'));
  assert.ok(view([{ ...events[7], data: { to: 'waiting', note: '另一说明' } }]).includes('e8'));
});

test('files deduplicate by host and original path only, comments and pictures remain event-local', () => {
  const pic = { path: path(3).replace('.hap', '.png'), name: 'demo.png' };
  const payload = { text: '同一条说明 @' + path(1), images: [pic] };
  const page = { item, events: [event('e0', 'commented', payload, 1), ...pending.events,
    event('e9', 'commented', payload, 9)] };
  const card = session().resolve(beginAskRead(), item, page.events).ask;
  const result = projectItemActivity(page, { ...card, files: [{ name: 'sample.hap', path: path(2) }] });
  assert.equal(result.files.length, 2);
  const [a,b] = result.files;
  assert.equal(a.name, b.name);
  assert.notEqual(activityFileKey('h', a), activityFileKey('h', b));
  assert.notEqual(activityFileKey('h', a), activityFileKey('other', a));
  const comments = result.rows.filter(row => row.body === '同一条说明');
  assert.equal(comments.length, 2);
  assert.deepEqual(comments.map(row => row.images[0].path), [pic.path, pic.path]);
});

test('chat expansion removes just the matching uid + questionId, not equal independent comments', () => {
  const entry = { uid: item.uid, event: 'commented', text, question: { id: 'e3', text: prompt } };
  const summary = botItemNoteUpdate([entry, { uid: item.uid, event: 'commented', text: prompt },
    { uid: item.uid, event: 'commented', text: '附件 @' + path(2) }], 'bot', 'm71', 'Demo', 'demo').items[0];
  assert.equal(chatItemBody(summary, text), prompt + '\n\n附件');
  const entries = [entry, { ...entry, uid: 'other', text: 'other item' },
    { ...entry, text: 'other ask', question: { id: 'e1' } }];
  assert.equal(chatItemBody({ ...summary, entries }, text), 'other item\n\nother ask');
  assert.equal(chatItemBody({ ...summary, entries: undefined }, text), '');
  assert.equal(chatItemBody({ title: '', detail: 'ordinary note' }, ''), 'ordinary note');
  assert.equal(chatItemBody({ uid: item.uid, questionText: prompt,
    entries: [{ uid: item.uid, event: 'commented', text: prompt }] }, text), '');
});

test('question images from event and summary appear once, with only previously answered slots in history', () => {
  const picture = n => ({ path: path(n).replace('.hap', '.png'), name: 'demo.png' });
  const more = { prompt: '还需要补充什么？', options: [] };
  const data = { ...events[2].data, ask: { context, questions: [...ask.questions, more] },
    images: [picture(1), picture(2)] };
  const partial = {
    item: { ...item, question: { ...question, partiallyAnswered: true, images: [picture(2), picture(3)] } },
    events: [{ ...events[2], data }, events[3], events[4]]
  };
  const card = session().resolve(beginAskRead(), partial.item, partial.events).ask;
  assert.deepEqual(card.open, [1]);
  const projection = projectItemActivity(partial, card);
  assert.deepEqual(projection.questionImages.map(i => i.path).sort(), [1, 2, 3].map(i => picture(i).path));
  const row = projection.rows[0];
  assert.equal(row.kind, 'history');
  assert.deepEqual(row.images, []);
  assert.equal(row.body, '');
  assert.deepEqual(row.decisions.map(q => q.question), [prompt]);
  assert.equal(projection.rows[1].body, options[3].label);
});

test('a missing structure cannot leak the backup into the activity while waiting for verification', () => {
  const incomplete = { item, events: [...events.slice(0, 2), { ...events[2], data: { text } }, events[3]] };
  const view = projectItemActivity(incomplete);
  assert.doesNotMatch(view.rows.map(row => row.body).join(''), /recommended/);
  assert.equal(view.rows[2].kind, 'current');
  assert.equal(view.earlier, 0);
  const preview = session().resolve(beginAskRead(), item, incomplete.events).preview;
  assert.equal(preview.context, context);
  assert.deepEqual(ids(projectItemActivity(incomplete, preview)), ['e1', 'e2', 'e3']);
});

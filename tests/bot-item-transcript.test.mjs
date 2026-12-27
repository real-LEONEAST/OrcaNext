import assert from 'node:assert/strict';
import { itemUpdateKind, pendingItemQuestion } from '../entry/src/main/ets/rpc/BotItemMail.ets';
import { botItemGlyph, botItemTint } from '../entry/src/main/ets/ui/BotItemIcon.ets';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { agentMail } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';

const owner = { botId: 'bot-A', name: '构建 Bot' };
const first = { uid: 'item-A', number: 38, title: '检查构建' };
const second = { uid: 'item-B', number: 39, title: '发布安排' };
const made = { ...first, event: 'made', status: 'planned' };
const move = { ...second, event: 'status', status: 'needs_you', from: 'working', to: 'needs_you', note: '等待确认' };
const comment = { ...second, event: 'commented', status: 'needs_you', text: '补充背景' };
const ask = { ...comment, question: { id: 'e907', text: '哪天发布？' } };
const note = (entries, noteId = 'w203', by = 'bot') => ({
  itemId: 'note', sequence: 1, revision: 1,
  body: { kind: 'bot-item-note', by, owner, noteId, entries },
});
const rows = (items, botChat = false) =>
  transcriptRows(items.map(item => ({ item, sections: chatSections(item.body) })), botChat);

test('scheduled triggers keep files, images, approvals and pending Bot questions outside collapsed instructions', () => {
  const turnScope = { kind: 'turn', turnItemId: 't' };
  const trigger = { itemId: 'trigger', turnScope, body: {
    kind: 'message', role: 'user', origin: 'automation-run',
    automationRun: { runId: 'r1', trigger: 'scheduled', automation: { id: 'a1', name: '检查构建' }, instructionsLength: 2 },
    blocks: [{ type: 'text', text: '检查' }, { type: 'image-ref', path: 'image.jpg' }, { type: 'file', path: 'log.txt' }],
  } };
  const permission = { itemId: 'approval', turnScope, body: { kind: 'approval', title: '需要批准' } };
  const question = { ...note([move, ask]), turnScope };
  const reply = { itemId: 'reply', turnScope, body: { kind: 'message', role: 'assistant', text: '**等你决定**' } };
  const result = rows([trigger, permission, question, reply], true);
  assert.equal(result.length, 4);
  assert.equal(result[0].automation.instructions, '检查');
  assert.deepEqual(result[0].sections.map(section => section.kind), ['attachment', 'attachment']);
  assert.equal(result[0].sections[0].media.source, 'image.jpg');
  assert.equal(result[0].sections[1].detail, 'log.txt');
  assert.equal(result[1].sections[0].kind, 'permission');
  assert.equal(result[2].mail.items[0].questionId, 'e907');
  assert.equal(result[3].copyText, '**等你决定**');
  const mixed = { ...trigger, body: { ...trigger.body, blocks: [
    ...trigger.body.blocks, { type: 'approval-request', text: '需要批准' },
  ] } };
  const [fallback] = rows([mixed], true);
  assert.equal(fallback.automation, undefined);
  assert.equal(fallback.itemId, undefined);
  assert.deepEqual(fallback.sections.map(s => s.kind), ['markdown', 'attachment', 'attachment', 'permission']);
});

test('ordinary sessions project real item notes without enabling Bot-only mail or silent-turn rules', () => {
  const record = note([made, move, ask]);
  const literal = { itemId: 'user', body: { kind: 'message', role: 'user', text: 'bot-item-note' } };
  const reply = { itemId: 'assistant', body: { kind: 'message', role: 'assistant', text: 'NO_REPLY' } };
  const result = rows([literal, record, reply], false);
  assert.equal(result.length, 3);
  assert.equal(result[0].copyText, 'bot-item-note');
  assert.equal(result[2].copyText, 'NO_REPLY');
  assert.deepEqual(result[1].mail, rows([record], true)[0].mail);
  assert.deepEqual(rows([note([{ event: 'unknown' }, null])]), []);
});

test('w/m are transport prefixes only, explicit questions keep their own identity and text', () => {
  for (const prefix of ['w', 'm']) {
    const id = prefix + '203';
    const mail = agentMail(note([move, ask, comment], id));
    assert.equal(mail.itemEventId, prefix === 'm' ? 'e203' : undefined);
    assert.equal(mail.items.length, 1);
    const [item] = mail.items;
    assert.equal(item.ownerBotId, 'bot-A');
    assert.equal(item.uid, second.uid);
    assert.equal(item.number, 39);
    assert.equal(item.status, 'needs_you');
    assert.equal(item.questionId, 'e907');
    assert.equal(item.questionText, '哪天发布？');
    assert.equal(item.action, '需要你决定');
    assert.deepEqual(item.entries[1].question, ask.question);
    assert.equal(item.entries[0].from, 'working');
    assert.equal(item.entries[0].to, 'needs_you');
    assert.equal(item.entries[0].note, '等待确认');
    assert.match(item.detail, /进行中 → 待你处理\n等待确认/);
    assert.match(item.detail, /哪天发布？\n补充背景/);
    assert.equal(agentMail(note([move], id)).items[0].questionId, undefined);
    assert.equal(agentMail(note([ask], id)).items[0].questionId, 'e907');
  }
});

test('legacy asks use the adjacent same-item comment only for a final needs_you move or creation', () => {
  for (const entries of [[move, comment], [comment, move], [{ ...second, event: 'made', status: 'needs_you' }, comment]]) {
    const [item] = agentMail(note(entries, 'm203', 'other-chat')).items;
    assert.equal(item.action, '需要你决定');
    assert.equal(item.questionText, '补充背景');
    assert.equal(item.questionId, undefined);
  }
  for (const record of [
    note([comment]), note([move, comment], 'w203', 'owner'), note([comment, { ...second, event: 'linked' }, move]),
    note([move, comment, { ...move, to: 'done', status: 'done' }]), note([move, { ...comment, ...first }]),
  ]) {
    for (const item of agentMail(record).items) {
      assert.equal(item.questionText, undefined);
      assert.equal(item.questionId, undefined);
    }
  }
});

test('interleaved changes stay in first-seen UID order, with independent actions and number fallback', () => {
  const change = { ...first, event: 'status', from: 'planned', to: 'working' };
  const [a, b] = agentMail(note([made, move, change, ask])).items;
  assert.equal(a.action, '待办 → 进行中');
  assert.equal(a.status, 'working');
  assert.equal(a.uid, first.uid);
  assert.equal(a.event, 'status');
  assert.equal(a.entries[0].status, 'planned');
  assert.doesNotMatch(a.detail, /发布安排/);
  assert.equal(b.questionId, 'e907');
  assert.doesNotMatch(b.detail, /检查构建/);
  const byUid = agentMail(note([made, { ...made, uid: second.uid }])).items;
  assert.deepEqual(byUid.map(item => item.uid), [first.uid, second.uid]);
  assert.equal(byUid[0].action, '已添加');
  const legacy = agentMail(note([{ ...made, uid: undefined }, { ...change, uid: undefined }])).items;
  assert.equal(legacy.length, 1);
  assert.equal(legacy[0].uid, undefined);
  assert.equal(legacy[0].number, 38);
  assert.equal(legacy[0].status, 'working');
});

test('delivery envelopes enrich the corresponding item without replacing the other item or its question', () => {
  const record = note([made, move, ask], 'm203');
  const transport = { itemId: 'envelope', sequence: 2, revision: 1, body: {
    kind: 'message', role: 'user', from: { kind: 'agent' },
    text: '- item 38 "检查构建": commented (event e203):\n<<< 构建完成 >>>\n- item 39 "发布安排": commented (event e204):',
    botItems: [{ ...first, eventId: 'e203', kind: 'commented' }, { ...second, eventId: 'e204', kind: 'commented' }],
  } };
  const result = rows([transport, record], true);
  assert.equal(result.length, 1);
  assert.deepEqual(result[0].mail.items.map(item => [item.uid, item.itemEventId, item.questionId]),
    [['item-A', 'e203', undefined], ['item-B', 'e204', 'e907']]);
  assert.equal(result[0].mail.items[1].ownerBotId, 'bot-A');
  assert.equal(rows([note([made], 'w203'), transport], true).length, 2);
});

test('reference-only envelopes retain each distinct target, including identical numbers and no body lines', () => {
  const record = { itemId: 'refs', body: { kind: 'message', role: 'user', from: { kind: 'agent' },
    title: 'Items updated', botItems: [
      { uid: 'a', number: 38, eventId: 'e31', kind: 'made' },
      { uid: 'b', number: 38, eventId: 'e32', kind: 'commented' },
      { uid: 'a', number: 38, eventId: 'e33', kind: 'status' },
    ] } };
  const [row] = rows([record], true);
  assert.deepEqual(row.mail.items.map(item => [item.uid, item.number, item.event, item.itemEventId]),
    [['a', 38, 'made', 'e31'], ['b', 38, 'commented', 'e32']]);
});

test('one answered item in a delivery cannot override the sibling status or detail', () => {
  const transport = { itemId: 'answer', body: { kind: 'message', role: 'user', from: { kind: 'agent' },
    text: '- item 38 "检查构建": answered your question e40 (event e41):\n<<< 通过 >>>\n- item 39 "发布安排": commented (event e42):',
    botItems: [{ ...first, eventId: 'e41' }, { ...second, eventId: 'e42' }] } };
  const record = note([{ ...first, event: 'commented', text: '通过' }, move], 'm41', 'owner');
  const [row] = rows([record, transport], true);
  assert.equal(row.mail.items[0].answered, true);
  assert.equal(row.mail.items[1].action, '进行中 → 待你处理');
  assert.match(row.mail.items[1].detail, /等待确认/);
});

test('sameTranscriptMessage detects replacement IDs even for an identical prompt on a non-leading item', () => {
  const [before] = rows([note([made, move, ask])]);
  const [after] = rows([note([made, move, { ...ask, question: { ...ask.question, id: 'e908' } }])]);
  assert.equal(before.mail.detail, after.mail.detail);
  assert.equal(sameTranscriptMessage(before, after), false);
  assert.equal(sameTranscriptMessage(before, rows([note([made, move, ask])])[0]), true);
  for (const property of ['questionId', 'questionText', 'uid', 'ownerBotId', 'itemEventId', 'status', 'event', 'action']) {
    const changed = structuredClone(before);
    changed.mail.items[1][property] = 'changed';
    assert.equal(sameTranscriptMessage(before, changed), false, property);
  }
  const reordered = structuredClone(before);
  reordered.mail.items.reverse();
  assert.equal(sameTranscriptMessage(before, reordered), false);
});

test('offline tail restores both cards without raw note entries, images, credentials or an active fence', async () => {
  const record = note([
    { ...made, title: '检查构建 token=hidden-token' },
    { ...move, note: '等待确认 Bearer hidden-secret' },
    { ...ask, images: ['image-payload'], question: { ...ask.question, text: '哪天发布？\norca://pair?code=hidden-code' } },
  ], 'm203');
  record.body.blocks = [{ type: 'text', text: 'internal-note-payload' }];
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'chat', 'epoch', [record], undefined, owner.botId);
  await cache.flush();
  assert.doesNotMatch(saved, /hidden-|image-payload|internal-note-payload|"entries"/);
  const restored = new ChatTailCache(saved).botHome('host', owner.botId);
  const timeline = new ChatTimeline();
  timeline.restorePreview(restored.epoch, restored.items);
  assert.equal(timeline.fence, 0);
  for (const botChat of [true, false]) {
    const [row] = rows(timeline.ordered(), botChat);
    assert.equal(row.mail.itemEventId, 'e203');
    assert.deepEqual(row.mail.items.map(x => [x.uid, x.number, x.ownerBotId, x.status, x.event, x.questionId]),
      [['item-A', 38, 'bot-A', 'planned', 'made', undefined], ['item-B', 39, 'bot-A', 'needs_you', 'status', 'e907']]);
    assert.match(row.mail.items[1].questionText, /^哪天发布？/);
    assert.match(row.mail.items[1].detail, /等待确认/);
    assert.equal(row.mail.items[1].action, '需要你决定');
  }
});

test('old single-item snapshots still produce a card with a number and a local detail', () => {
  const old = note([]);
  old.previewMail = { sender: '任务项', icon: 'items', subject: '更新', detail: '旧版详情',
    item: { number: 38, title: '检查构建', action: '已添加' } };
  const saved = JSON.stringify([{ hostId: 'host', sessionId: 'chat', epoch: 'epoch', items: [old] }]);
  const [row] = rows(new ChatTailCache(saved).read('host', 'chat').items);
  assert.equal(row.mail.items[0].number, 38);
  assert.equal(row.mail.detail, '旧版详情');
});

test('long batch previews budget their display text without losing the last target', async () => {
  const entries = Array.from({ length: 12 }, (_, i) => ({
    ...ask, uid: 'item-' + i, number: i + 1, question: { id: 'e' + (100 + i), text: '待确认。'.repeat(1000) },
  }));
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'chat', 'epoch', [note(entries)]);
  await cache.flush();
  const [row] = rows(new ChatTailCache(saved).read('host', 'chat').items);
  assert.equal(row.mail.items.length, entries.length);
  assert.equal(row.mail.items.at(-1).questionId, 'e111');
  assert.match(row.mail.items.at(-1).questionText, /^待确认。.*…$/);
});

test('item card uses separate disclosure and route actions and high-contrast Batch 0 tokens in both modes', () => {
  const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8');
  const card = read('ets/ui/BotItemChatCard.ets');
  assert.match(card, /iconSize: 20/);
  assert.match(card, /ui_chevron_right'\), iconSize: 16/);
  assert.match(card, /minHeight: this\.prominent\(\) \? 48 : 32/);
  assert.match(card, /maxLines\(2\)/);
  assert.match(card, /CompactStatusRow\(\{[^]*?title: this.summary.title[^]*?suffix: this.compactAction/);
  assert.match(card, /this\.prominent\(\) && this\.canNavigate\(\)[^]*?\.width\(44\)\.height\(48\)/);
  assert.match(card, /if \(this\.expanded\) \{[^]*?!this\.prominent\(\) && this\.canNavigate\(\)[^]*?this\.openDetails\(\)/);
  assert.match(card, /ui_plus/);
  assert.match(card, /this\.disclosures\.setExpanded/);
  assert.match(card, /if \(this\.canNavigate\(\)\) \{\s*this\.onOpenItem/);
  assert.doesNotMatch(card, /commentBotItem|respondToPrompt|#[\da-f]{6}/i);
  const luminance = hex => hex.slice(1).match(/../g).map(pair => parseInt(pair, 16) / 255)
    .map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4)
    .reduce((sum, c, i) => sum + c * [0.2126, 0.7152, 0.0722][i], 0);
  for (const mode of ['base', 'dark']) {
    const colors = JSON.parse(read('resources/' + mode + '/element/color.json')).color;
    const palette = Object.fromEntries(colors.map(({ name, value }) => [name, value]));
    for (const [, token] of card.matchAll(/app\.color\.(\w+)/g)) {
      if (token === 'orca_raised') continue; // Container background, not foreground text.
      const fg = luminance(palette[token]);
      for (const surface of [palette.orca_raised, palette.orca_chat_canvas]) {
        const bg = luminance(surface);
        assert.ok((Math.max(bg, fg) + 0.05) / (Math.min(bg, fg) + 0.05) >= 4.5, mode + ' ' + token);
      }
    }
  }
});

test('event icons take priority over stale working status and matched mail only has one disclosure', () => {
  const original = globalThis.$r;
  globalThis.$r = name => name.split('.').pop();
  try {
    for (const [summary, glyph] of [
      [{ event: 'linked' }, 'ui_link'],
      [{ event: 'commented' }, 'ui_message_circle'],
      [{ event: 'status', answered: true }, 'ui_message_circle'],
      [{ event: 'status' }, 'ui_progress_ring'],
      [{ status: 'done' }, 'ui_check_circle'],
      [{ status: 'planned' }, 'ui_circle'],
      [{ status: 'canceled' }, 'ui_x_circle'],
      [{ status: 'needs_you', questionText: '要继续吗？', event: 'commented' }, 'ui_help_circle']
    ]) {
      const item = { status: 'working', ...summary };
      assert.equal(botItemGlyph(itemUpdateKind(item)), glyph);
      assert.equal(pendingItemQuestion(item), !!summary.questionText);
    }
    assert.equal(botItemTint('done'), 'orca_status_done');
    assert.equal(botItemTint('needs_you'), 'orca_status_question');
    assert.equal(pendingItemQuestion({ questionId: 'e9', answered: true }), false);
    assert.equal(pendingItemQuestion({ questionId: 'e9', status: 'done' }), false);
  } finally {
    if (original === undefined) delete globalThis.$r;
    else globalThis.$r = original;
  }
  const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
  const mail = ui('ChatMessage').split('struct ChatMailRow {')[1].split('export struct ChatMessage')[0];
  assert.match(mail, /if \(this\.summaries\(\)\.length\) \{\s+this\.itemCards\(\)\s+} else \{\s+Button/);
  assert.match(mail, /if \(index === 0\) \{\s+this\.mailActivity\(\)/);
  assert.doesNotMatch(mail.slice(mail.indexOf('  itemCards()'), mail.indexOf('  build()')), /\.border\(|orca_raised/);
  const card = ui('BotItemChatCard');
  assert.match(card, /this\.hasMedia \|\| \(pendingItemQuestion/);
  assert.match(card, /if \(this\.expanded\) \{[^]*?this\.foldedActivity\(\)/);
  assert.match(card, /this\.prominent\(\) \? \$r\('app\.color\.orca_raised'\) : Color\.Transparent/);
  assert.doesNotMatch(card + ui('BotItemIcon'), /ui_activity/);
});

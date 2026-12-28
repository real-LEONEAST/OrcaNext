import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { BOTS_ITEMS, ITEM_WAITING, ITEM_CANCEL_NO_REASON, botItemStatusLabel } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { isRiskyReply, readDecisionPage, botItemDecisions } from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';
import { botItemGlyph, botItemTint } from '../entry/src/main/ets/ui/BotItemIcon.ets';
import { itemStatusText } from '../entry/src/main/ets/ui/models/BotItemActivity.ets';
import { BODY, BUTTON_COMPACT, COUNT_BADGE, DETAIL_TITLE, FOOTNOTE, META, ROW_SUBTITLE, lineHeightFp }
  from '../entry/src/main/ets/ui/theme/Typography.ets';

const read = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const page = read('BotItemsPage');
const card = read('BotItemDecisionCard');
const section = (text, start, end) => {
  const from = text.indexOf(start);
  const to = text.indexOf(end, from + 1);
  assert.ok(from >= 0 && to > from, start);
  return text.slice(from, to);
};

function view(source, methods, fields) {
  const code = methods.map(name => {
    const match = source.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  });
  const { outputText } = ts.transpileModule('class View {\n' + code.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  });
  const deps = { BUTTON_COMPACT, COUNT_BADGE, ROW_SUBTITLE, lineHeightFp, WordBreak: { BREAK_WORD: 2 },
    isRiskyReply, $r: key => key, localized: key => key, ConnectionState: { Connected: 'connected' },
    BOTS_ITEMS, ITEM_WAITING, ITEM_CANCEL_NO_REASON, botItemStatusLabel, itemStatusText };
  return Object.assign(Function(...Object.keys(deps), outputText + ';return new View()')(...Object.values(deps)), fields);
}

// Feed known pixel measurements to the actual ArkUI layout decisions. Different density, same vp budget.
function metrics(widths, scale = 1, density = 2, lines = 4) {
  return {
    fp2px: fp => fp * scale * density, px2vp: px => px / density,
    getMeasureUtils: () => ({
      measureText({ textContent, fontSize, fontWeight }) {
        const badge = textContent === 'app.string.bot_reply_recommended';
        assert.equal(fontSize, badge ? '12fp' : '14fp');
        assert.equal(fontWeight, badge ? 500 : 600);
        return (widths[textContent] ?? 30) * density * scale;
      },
      measureTextSize: () => ({ height: lines * 19 * density * scale })
    })
  };
}

function options() {
  return view(card, ['measure', 'measureArea', 'textWidth', 'split', 'inlineBadge', 'optionLabel'],
    { contentWidth: 0, fontScale: 0, draft: () => ({ labels: [] }) });
}

test('both measured titles must fit after the permanent marker, two borders, padding and column gap', () => {
  const ui = options();
  const two = { replies: [{ label: '同意' }, { label: '版本👩‍💻' }] };
  for (const width of [280, 320, 359, 360, 420, 600, 780]) {
    const budget = Math.floor((width - 8) / 2) - 24 - 20 - 8 - 2;
    for (const scale of [1, 1.3, 1.75, 2]) {
      for (const measured of [budget, budget + 0.1]) {
        ui.getUIContext = () => metrics({ '版本👩‍💻': measured }, scale, 3);
        ui.measureArea(width);
        assert.equal(ui.textWidth((width - 8) / 2), budget);
        const fits = width >= 360 && scale === 1 && measured === budget;
        for (const labels of [[], ['同意'], ['版本👩‍💻'], ['同意', '版本👩‍💻']]) {
          ui.draft = () => ({ labels });
          assert.equal(ui.split(two), fits, [width, scale, measured, labels].join('/'));
        }
      }
    }
  }
  ui.getUIContext = () => metrics({});
  ui.measureArea(780);
  for (const extra of [{ detail: 'description' }, { recommended: true }, { label: '删除文件' },
    { label: 'a\nb' }, { label: 'a\rb' }]) {
    assert.equal(ui.split({ replies: [two.replies[0], { ...two.replies[1], ...extra }] }), false);
  }
  assert.equal(ui.split({ replies: two.replies.slice(0, 1) }), false);
  assert.equal(ui.split({ replies: two.replies.concat({ label: '另外' }) }), false);
  for (const bad of [0, -1, NaN, Infinity]) {
    ui.getUIContext = () => metrics({ '同意': bad });
    assert.equal(ui.split(two), false);
  }
  ui.getUIContext = () => { throw Error('no metrics'); };
  assert.equal(ui.split(two), false);
  ui.measureArea(780);
  assert.equal(ui.split(two), false);
});

test('the fixed selection slot stays in the row, titles wrap, and normal controls keep rounded targets', () => {
  const option = section(card, '  option(decision:', '  question(decision:');
  assert.match(option, /Row\(\{ space: 8 \}\) \{\s*Stack\([^]*?if \(this\.draft\(index\)[^]*?\.width\(20\)\.height\(20\)\.flexShrink\(0\)/);
  assert.match(option, /borderRadius\(decision\.multi \? RADIUS\.mark : 10\)/);
  assert.match(option, /layoutWeight\(1\)\.constraintSize\(\{ minWidth: 0 \}\)/);
  assert.match(option, /alignItems\(VerticalAlign\.Top\)/);
  assert.match(option, /minHeight: 48[^]*?left: 12, right: 12, top: 10, bottom: 10/);
  assert.match(option, /border\(\{ width: 1, color:/);
  assert.doesNotMatch(card, /TextOverflow\.Ellipsis|\.maxLines\(|reply\.label\.length/);
  assert.match(card, /Text\(reply\.label\)[^]*?BUTTON_COMPACT\.fontWeight[^]*?wordBreak\(WordBreak\.BREAK_WORD\)/);
  assert.match(option, /Text\(reply\.detail\)[^]*?lineHeight\(lineHeightFp\(META\)\)/);
  assert.deepEqual([BUTTON_COMPACT.fontSize, BUTTON_COMPACT.lineHeight, BUTTON_COMPACT.fontWeight], [14, 19, 600]);
  assert.deepEqual([META.fontSize, META.lineHeight], [13, 17]);
  for (const button of card.split(/\bButton\(/).slice(1)) {
    assert.match(button, /type: ButtonType\.Normal/);
    assert.match(button, /borderRadius\(RADIUS\.control\)/);
  }
});

test('recommendation has its own measured label, independent of the risk warning and selection state', () => {
  const ui = options();
  const reply = { label: '删除', recommended: true, detail: '无法撤销' };
  for (const [width, scale, title, inline] of [[280, 1, 20, false], [360, 1, 250, true],
    [360, 1, 260, false], [600, 1.75, 20, false]]) {
    ui.getUIContext = () => metrics({ '删除': title }, scale);
    ui.measureArea(width);
    assert.equal(ui.inlineBadge(reply), inline);
  }
  for (const multi of [false, true]) {
    for (const selected of [false, true]) {
      ui.draft = () => ({ labels: selected ? ['删除'] : [] });
      const label = ui.optionLabel({ multi }, 0, reply);
      for (const expected of ['删除', '无法撤销', 'bot_reply_recommended', 'bot_ask_risk',
        multi ? 'bot_ask_multi' : 'bot_ask_single', selected ? 'bg_selected' : 'bg_not_selected']) {
        assert.ok(label.includes(expected), expected);
      }
    }
  }
  assert.match(card, /if \(this\.inlineBadge\(reply\)\)[^]*?this\.optionTitle\(reply\)\s*this\.recommendation\(\)[^]*?else \{\s*this\.optionTitle\(reply\)[^]*?this\.recommendation\(\)/);
  assert.match(card, /if \(isRiskyReply\(reply\.label\)\) \{\s*Text\(\$r\('app\.string\.bot_ask_risk'\)/);
});

test('detail has one navigation row, a merged status menu, grouped content and no wrapping capsule actions', () => {
  const header = section(page, '  build() {', '      Scroll(this.itemScroll) {');
  const back = section(header, '} else if (this.uid) {', '      if (!this.uid) {');
  assert.match(back, /chevron_left[^]*?bot_items[^]*?Blank\(\)[^]*?Text\(this\.detailNumber\(\)\)/);
  assert.doesNotMatch(back, /sliders_horizontal|filterMenu|ws_projects/);
  assert.equal((page.match(/\.bindMenu\(this\.filterMenu\(\)\)/g) ?? []).length, 1);
  assert.match(header, /if \(!this\.uid\) \{[^]*?ws_all[^]*?bot_item_filter_label[^]*?\.bindMenu\(this\.filterMenu\(\)\)/);
  assert.doesNotMatch(header, /ws_projects/);
  const detail = section(page, '  statusRow(item:', '  build() {');
  assert.doesNotMatch(detail, /this\.page!|this\.statusControls\(\)|IconButton\(|FlexWrap|orca_create_action|pairActions/);
  assert.match(detail, /bot_item_status_label[^]*?botItemGlyph\(item\.status\)[^]*?botItemTint\(item\.status\)[^]*?ui_chevron_down[^]*?bindMenu\(this\.statusMenu\(item\.uid\)\)/);
  const summary = section(page, '  summaryCard(item:', '  doneCard(');
  assert.equal(summary.match(/GroupedCard\(/g).length, 2);
  assert.match(summary, /Text\(item\.title\)[^]*?DETAIL_TITLE[^]*?this\.description\(item\.description\)[^]*?GroupedCard\([^]*?this\.statusRow\(item\)[^]*?item\.chat\.title/);
  assert.match(summary, /item\.status !== 'done' && item\.status !== 'canceled' && this\.snoozeLabel[^]*?bot_snooze_cancel/);
  assert.doesNotMatch(summary, /bot_snooze_hour/);
  for (const block of [section(page, '  statusRow(item:', '  detailAction('), section(page, '  detailAction(', '  summaryCard(')]) {
    assert.match(block, /minHeight: 48[^]*?left: 16, right: 16[^]*?backgroundColor\(Color\.Transparent\)/);
  }
  assert.match(page, /Column\(\{ space: this\.uid \? 8 : 12 \}\)/);
  assert.match(page, /maxWidth: 780 \}\)\.padding\(16\)/);
  assert.match(page, /this\.statusControls\(\)/, 'batch status remains in the list');
  assert.deepEqual([DETAIL_TITLE.fontSize, DETAIL_TITLE.lineHeight, DETAIL_TITLE.fontWeight], [19, 25, 600]);
  assert.match(page, /this\.descriptionLong && !this\.descriptionExpanded[^]*?\.maxLines\(3\)[^]*?chat_expand/);
  const done = section(page, '  doneCard(text:', '  private questionText');
  assert.match(done, /GroupedCard\([^]*?space: 2[^]*?bot_item_done_means_label[^]*?FOOTNOTE[^]*?orca_muted[^]*?Text\(text\)[^]*?BODY[^]*?orca_ink[^]*?copyOption\(CopyOptions\.LocalDevice\)/);
  assert.doesNotMatch(done, /\.trim\(|\.split\(|\.replace\(|maxLines|Ellipsis/);
  assert.deepEqual([FOOTNOTE.fontSize, FOOTNOTE.lineHeight, BODY.fontSize, BODY.lineHeight], [14, 19, 16, 23]);
  assert.match(detail, /fileGroup\(uid:[^]*?GroupedCard\([^]*?height\(48\)[^]*?GroupedDivider[^]*?this\.attachments/);
  const group = section(page, '  activityGroup(uid:', '  questionRecovery(');
  assert.doesNotMatch(group, /GroupedCard|\.page\?\.events/);
  assert.match(group, /bot_item_activity_heading[^]*?bot_earlier_activity[^]*?item_ui_earlier[^]*?row\.event\.id, row\.kind/);
  assert.match(detail, /row\.kind === 'comment'[^]*?GroupedCard\(\{ onSheet: true, cardRadius: RADIUS\.surface/);
  const editor = section(page, '  noteEditor(item:', '  needsYouCard(');
  assert.match(editor, /TextArea\([^]*?maxLength\(8000\)[^]*?maxHeight: 150[^]*?backgroundColor\(Color\.Transparent\)/);
  assert.match(editor, /ui_arrow_up[^]*?width\(38\)\.height\(38\)[^]*?width\(44\)\.height\(44\)[^]*?bot_post_note/);
  assert.match(editor, /bot_retry_note[^]*?bot_end_confirm[^]*?orca_composer_border[^]*?borderRadius\(RADIUS\.floating\)/);
  assert.match(page, /Scroll\(this\.itemScroll\)[^]*?\.scrollBar\(BarState\.Off\)[^]*?this\.detailComposer\(item\)/);
  assert.doesNotMatch(section(page, '  itemDetail() {', '  detailComposer('), /noteEditor|commentBody|card\.ask\.files/);
  assert.match(detail, /item_ui_checking[^]*?action_retry[^]*?BotQuestionPreview[^]*?item_ui_original[^]*?if \(this\.rawOpen\)[^]*?Text\(this\.questionText/);
});

test('descriptions respond to real dimensions, with neutral pause and cancel icons', () => {
  const item = { uid: 'one', number: 42, description: '说明' };
  const ui = view(page, ['measureDetail', 'detailNumber'], { page: { item } });
  assert.equal(ui.detailNumber(), '#42');
  for (const [width, scale, lines] of [[250, 1, 2], [360, 1, 4], [600, 2, 7]]) {
    ui.getUIContext = () => metrics({}, scale, 3, lines);
    ui.measureDetail(item, width);
    assert.equal(ui.descriptionLong, lines > 3);
  }
  ui.getUIContext = () => { throw Error('unavailable'); };
  ui.measureDetail(item, 780);
  assert.equal(ui.descriptionLong, true);
  const before = globalThis.$r;
  globalThis.$r = key => key;
  try {
    for (const [status, icon, tint] of [['waiting', 'pause', 'muted'], ['canceled', 'x_circle', 'muted'],
      ['done', 'check_circle', 'status_done'], ['needs_you', 'help_circle', 'status_question']]) {
      assert.equal(botItemGlyph(status), 'app.media.ui_' + icon);
      assert.equal(botItemTint(status), 'app.color.orca_' + tint);
    }
  } finally {
    if (before === undefined) delete globalThis.$r;
    else globalThis.$r = before;
  }
});

function fixture() {
  const item = { uid: 'one', owner: { botId: 'bot' }, status: 'working', othersLastEventId: 'e9', chat: { id: 'chat' } };
  const writes = [];
  const rpc = { setBotItemsStatus: params => writes.push(params), snoozeBotItems: (targets, until) => writes.push({ targets, until }) };
  const host = { profile: { hostId: 'host' }, connectionEpoch: 1, state: 'connected' };
  const ui = view(page, ['currentDetail', 'canChangeStatus', 'setStatus', 'snooze', 'statusMenu', 'online',
    'mediaAvailable', 'canReply', 'openChat'], { uid: item.uid, bot: { id: 'bot' }, page: { item }, visible: true,
    hostId: 'host', mediaHost: 'host', mediaEpoch: 1, epoch: 1, token: 1, state: 'connected', nextStatus: '', note: '',
    caps: [BOTS_ITEMS, ITEM_WAITING], service: { getHostSnapshot: () => host, rpcFor: () => rpc },
    write: action => action(), onChat: target => writes.push(target) });
  return { ui, item, writes, rpc, host };
}

test('late status, snooze and linked-chat callbacks cannot target another item, Bot or connection', async () => {
  for (const retire of [
    ({ ui }) => { ui.uid = 'two'; }, ({ ui }) => { ui.page = undefined; },
    ({ item }) => { item.uid = 'two'; }, ({ ui }) => { ui.visible = false; },
    ({ ui }) => { ui.state = 'reconnecting'; }, ({ host }) => { host.connectionEpoch++; },
    ({ host }) => { host.profile.hostId = 'elsewhere'; }, ({ item }) => { item.owner.botId = 'other'; }
  ]) {
    const data = fixture();
    const { ui, writes, rpc } = data;
    const entry = ui.statusMenu('one')[0];
    const waiting = Promise.withResolvers();
    rpc.readBotChatTree = () => waiting.promise;
    const chat = ui.openChat();
    retire(data);
    waiting.resolve({ chats: [{ chatId: 'chat' }] });
    await chat;
    assert.equal(ui.busy, false);
    entry.action();
    assert.equal(ui.nextStatus, '');
    ui.nextStatus = 'done';
    ui.setStatus('one');
    ui.snooze('one');
    assert.deepEqual(writes, []);
  }
});

test('waiting needs a note and capability, batch updates and cancellation compatibility survive, closed items cannot snooze', () => {
  const { ui, item, writes } = fixture();
  const waiting = ui.statusMenu('one').find(entry => entry.value === botItemStatusLabel('waiting'));
  waiting.action();
  ui.note = '   ';
  ui.setStatus('one');
  assert.equal(writes.length, 0);
  ui.note = ' 确认发布 ';
  ui.setStatus('one');
  assert.deepEqual(writes.shift(), { items: ['one'], status: 'waiting', note: '确认发布' });
  ui.caps = [BOTS_ITEMS];
  assert.equal(ui.statusMenu('one').some(entry => entry.value === botItemStatusLabel('waiting')), false);
  waiting.action();
  assert.equal(ui.nextStatus, '');
  ui.nextStatus = 'canceled';
  ui.setStatus('one');
  assert.ok(writes.shift().reason);
  ui.snooze('one');
  const snooze = writes.shift();
  assert.deepEqual(snooze.targets, [{ item: 'one', othersLastEventId: 'e9' }]);
  assert.ok(Math.abs(snooze.until - Date.now() - 3600000) < 1000);
  item.snoozedUntil = Date.now() + 60000;
  ui.snooze('one');
  assert.equal(writes.shift().until, null);
  for (const status of ['done', 'canceled']) {
    item.status = status;
    ui.snooze('one');
  }
  assert.equal(writes.length, 0);
  Object.assign(ui, { uid: '', selectMode: true, selected: ['one', 'two'], nextStatus: 'canceled' });
  ui.caps.push(ITEM_CANCEL_NO_REASON);
  ui.setStatus('');
  assert.deepEqual(writes.shift(), { items: ['one', 'two'], status: 'canceled', reason: undefined });
});

test('activity deduplicates both first-page and overlapping older events before resolving answer slots', async () => {
  const item = { uid: 'one', owner: { botId: 'bot' }, status: 'needs_you', waitingAsk: 'e1' };
  const ask = { id: 'e1', actor: { kind: 'bot' }, kind: 'commented', data: { ask: {
    questions: [{ prompt: 'Q1', options: [] }, { prompt: 'Q2', options: [] }]
  } } };
  const reply = { id: 'e2', actor: { kind: 'owner' }, kind: 'commented', data: { text: 'first' } };
  const result = await readDecisionPage('one', 'bot', async before => before ?
    { item, events: [ask, ask, { ...reply, data: { text: 'old' } }], earlierCursor: 'older' } :
    { item, events: [reply, reply], earlierCursor: 'e2' }, () => true);
  assert.deepEqual(result.events, [ask, reply]);
  assert.equal(result.earlierCursor, 'older');
  assert.deepEqual(botItemDecisions(item, result.events).open, [1]);
  const first = await readDecisionPage('one', 'bot', async () => ({ item, events: [ask, ask, reply, reply] }), () => true);
  assert.deepEqual(first.events, [ask, reply]);
});

test('filter menus mark exactly the active choice including the externally scoped Needs you filter', () => {
  const ui = view(page, ['filterMenu', 'changeFilter'], { filterMode: 'all', onNeedsOnly() {} });
  for (const [index, name] of ['all', 'needs', 'unread', 'closed'].entries()) {
    ui.filterMenu()[index].action();
    assert.equal(ui.filterMode, name);
    assert.deepEqual(ui.filterMenu().map(entry => entry.value.startsWith('✓ ')), [0,1,2,3].map(i => i === index));
  }
  ui.needsOnly = true;
  assert.match(ui.filterMenu()[1].value, /^✓ /);
});

test('snooze is scoped to live unsnoozed details and stale menu actions never cancel a fresh snooze', () => {
  const { ui, item, writes } = fixture();
  const find = id => ui.statusMenu(id).find(entry => entry.value === 'app.string.bot_snooze_hour');
  const action = find('one');
  assert.ok(action);
  assert.equal(find(''), undefined);
  assert.equal(find('two'), undefined);
  action.action();
  assert.equal(writes.length, 1);
  item.snoozedUntil = Date.now() + 60000;
  assert.equal(find('one'), undefined);
  action.action();
  item.snoozedUntil = null;
  item.status = 'done';
  assert.equal(find('one'), undefined);
  action.action();
  assert.equal(writes.length, 1);
});

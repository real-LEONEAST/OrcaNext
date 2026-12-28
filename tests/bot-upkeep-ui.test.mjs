import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate } from 'node:timers/promises';
import test from 'node:test';
import ts from 'typescript';
import { BOTS_MOBILE, BOTS_TIDY_UP_TIME } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { classifyBotFactsError } from '../entry/src/main/ets/rpc/BotFactsToolsRpc.ets';
import * as facts from '../entry/src/main/ets/ui/models/BotMemoryFacts.ets';
import { BotToolsController } from '../entry/src/main/ets/ui/models/BotToolList.ets';
import * as model from '../entry/src/main/ets/ui/models/BotUpkeep.ets';
import { t } from '../entry/src/main/ets/ui/models/Localizer.ets';

const row = (extra = {}) => ({
  id: 'history-1', at: new Date(2026, 11, 31, 23, 59).getTime(), by: { kind: 'owner' }, chat: null, undoable: true,
  change: { removed: [{ line: 'first', after: null }], added: [{ line: 'second', after: 'hidden anchor' }] }, ...extra
});
const last = {
  at: 1000, rowId: 'last-1', chats: 2, tookMs: 12345, learned: ['a'], replaced: ['b'], moved: 2, merged: 1,
  filed: [{ topic: 'topic', count: 2 }, { topic: 'other', count: 3 }], skipped: ['skip'], undone: false
};
const view = (extra = {}) => ({
  setting: { on: true, every: 'night', at: '03:06' }, running: false, last, turnedOff: null, error: null, ...extra
});
const bot = { id: 'b', name: 'A', agent: 'agent' };
const caps = [BOTS_MOBILE, BOTS_TIDY_UP_TIME];

test('history uses local calendar days across midnight and New Year, preserving host order', () => {
  const now = new Date(2027, 0, 1, 15).getTime();
  const rows = [row({ at: now }), row({ at: new Date(2027, 0, 1).getTime() }), row(),
    row({ at: new Date(2026, 11, 30).getTime() })];
  const days = model.memoryDays(rows, now);
  assert.deepEqual(days.map(day => day.title), ['今天', '昨天', '12月30日']);
  assert.deepEqual(days.map(day => day.rows.length), [2, 1, 1]);
  assert.deepEqual(days.flatMap(day => day.rows), rows);
  assert.deepEqual(model.memoryDays([], now), []);
  assert.equal(model.upkeepClock(rows[1].at), '00:00');
  assert.equal(model.upkeepStamp(rows[2].at), '2026-12-31 23:59');
});

test('six history authors, null chat/after and redacted change handling do not interpolate raw metadata', () => {
  const authors = [
    { kind: 'chat', sessionId: 's', source: null }, { kind: 'kept', sessionId: 's' }, { kind: 'owner', via: 'cli' },
    { kind: 'bot', sessionId: 's' }, { kind: 'undo', of: 'hidden' }, { kind: 'tidy-up' }
  ];
  assert.deepEqual(authors.map(by => model.memoryAuthor(row({ by }))),
    ['来自聊天', '保留的记忆', '本人', 'Bot 写入', '撤销操作', '整批整理']);
  assert.deepEqual(model.memoryDiff(row()), [{ removed: true, text: '− first' }, { removed: false, text: '+ second' }]);
  assert.equal(model.canUndoMemory(row()), true);
  for (const change of [{ undoable: false }, { undoable: undefined }, { id: ' ' }]) {
    assert.equal(model.canUndoMemory(row(change)), false);
  }
  assert.match(model.undoResult(false), /原行已变化/);
  assert.match(model.undoResult(true), /仍可恢复的部分/);
  assert.match(model.undoResult(undefined), /尚未确认/);
});

test('all 18 tidy failures are localized without using arbitrary detail, unknown code or raw host text', () => {
  const failures = ['Unfinished', 'TimedOut', 'CouldNotStart', 'Asleep', 'UnreadChats', 'NoDraft', 'NoOps',
    'AllSkipped', 'NotListLines', 'MovedOnly', 'BadTopic', 'TooLong', 'TooManyRemoved', 'TooManyAdded',
    'NotCopied', 'TooManyFiled', 'Changed', 'NotApplied'];
  const texts = failures.map(name => model.tidyFailure({ code: 'tidyUp' + name, params: { detail: 'sensitive' } }));
  assert.equal(new Set(texts).size, 18);
  for (const text of texts) {
    assert.match(text, /\p{Script=Han}/u);
    assert.doesNotMatch(text, /sensitive/);
    assert.notEqual(text, model.tidyFailure());
  }
  assert.equal(model.tidyFailure({ code: 'sensitive' }), model.tidyFailure());
  const off = view({ setting: { on: false, every: 'night' } });
  assert.equal(model.tidyStatus(off), '未启用');
  const stopped = model.tidyStatus({ ...off, turnedOff: 'sensitive', turnedOffFailure: { code: 'tidyUpTimedOut' } });
  assert.match(stopped, /自动停用.*超时/);
  assert.doesNotMatch(stopped, /sensitive/);
  assert.match(model.tidyStatus(view({ running: true })), /整理中/);
  assert.match(model.tidyStatus(view(), true), /整理中/);
  assert.match(model.tidyCounts(last), /学习 1.*替换 1.*归入主题 5.*归档 2.*合并 1/);
});

test('48 half-hour options, exact HH:mm, nonstandard existing time and legacy views missing at/rowId', () => {
  const times = model.tidyTimes();
  assert.equal(times.length, 48);
  assert.deepEqual(times.slice(0, 2), ['00:00', '00:30']);
  assert.equal(times.at(-1), '23:30');
  assert.deepEqual(model.tidyTimes('03:30'), times);
  assert.equal(model.tidyTimes('03:06').length, 49);
  assert.equal(model.tidyTimes('03:06')[7], '03:06');
  assert.equal(model.validTidyTime('23:59'), true);
  for (const invalid of [null, undefined, '0:00', '12:60', '00:0', '24:00', '12:00 ', '02:10:00']) {
    assert.equal(model.validTidyTime(invalid), false);
    assert.deepEqual(model.tidyTimes(invalid), times);
  }
  assert.equal(model.supportsTidyTime([BOTS_MOBILE]), false);
  assert.equal(model.supportsTidyTime(caps), true);
  const legacy = view({ setting: { on: true, every: 'week' }, last: { ...last, rowId: undefined } });
  assert.equal(model.validTidyView(legacy), true);
  assert.equal(model.tidyStatus(legacy), '每 7 天');
  assert.equal(model.tidyUndoId(view()), 'last-1');
  for (const unavailable of [legacy, undefined, view({ running: true }), view({ last: null }),
    view({ last: { ...last, rowId: null } }), view({ last: { ...last, undone: true } })]) {
    assert.equal(model.tidyUndoId(unavailable), '');
  }
  assert.equal(model.validTidyView({}), false);
  assert.equal(model.validTidyView(view({ last: { ...last, filed: null } })), false);
});

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8');
const source = name => read('ets/ui/' + name + '.ets').replaceAll('\r\n', '\n');
const index = source('../pages/Index');
const detail = index.slice(index.indexOf('struct BotDetailPage {'), index.indexOf('struct HomeBotCatalogPage {'));

test('Bot enable and tidy switches keep the native aspect ratio and reserve 48 vp on the row', () => {
  for (const name of ['BotManagementSheet', 'BotTidyUpPane']) {
    const text = source(name);
    const start = text.indexOf('Toggle({ type: ToggleType.Switch');
    assert.ok(start > 0, name);
    const control = text.slice(start, text.indexOf('.onChange', start));
    assert.match(control, /\.flexShrink\(0\).*\.accessibilityText\(/);
    assert.match(control, /\.responseRegion\(\{ x: -6, y: -14, width: 48, height: 48 \}\)/);
    assert.doesNotMatch(control, /\.(width|height|layoutWeight|constraintSize)\(/);
    const row = text.slice(text.lastIndexOf('Row(', start), start + 500);
    assert.match(row, /\.layoutWeight\(1\)\s+Toggle\(/);
    assert.match(row, /}\.width\('100%'\)\.constraintSize\(\{ minHeight: 48 \}\)\.alignItems\(VerticalAlign.Center\)/);
  }
});

// Run the actual lifecycle, dialog and write callbacks without evaluating ArkUI builders.
function component(name, extras = {}) {
  const text = name === 'BotDetailPage' ? detail : source(name);
  const marker = 'struct ' + name + ' {';
  const body = text.slice(text.indexOf(marker) + marker.length, text.indexOf('  @Builder'));
  const constants = text.match(/^const [A-Z_]+ = \d+;/gm) ?? [];
  const code = constants.join('\n') + '\nclass Component {' + body.replace(/@\w+(?:\([^)]*\))? /g, '') + '\n}';
  const js = ts.transpileModule(code, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const inputs = { ...model, t, BOTS_MOBILE, ConnectionState: { Idle: 0, Connected: 1 }, DismissReason: { PRESS_BACK: 'back' },
    $r: key => key, localized: key => key, ...extras };
  const instance = Function(...Object.keys(inputs), js + '\nreturn new Component();')(...Object.values(inputs));
  if (name === 'BotDetailPage' || name === 'BotManagementSheet') instance.active = true;
  instance.getUIContext = () => ({ showAlertDialog: dialog => { instance.dialog = dialog; } });
  return instance;
}

function target(rpc) {
  const state = { hostId: 'h', botId: 'b', epoch: 1, open: true };
  const scope = new model.BotUpkeepScope('h', 'b', 1, rpc,
    s => state.open && s.matches(state.hostId, state.botId, state.epoch));
  return { scope, state };
}

function pane(name, rpc, values = {}) {
  const { scope, state } = target(rpc);
  const ui = Object.assign(component(name), {
    scope, botName: bot.name, visible: true, capabilities: caps,
    beginWrite: () => scope.beginWrite(0),
    endWrite: changed => { if (scope.endWrite() && changed) scope.revision++; },
    ...values
  });
  return { ui, state };
}

function detailPage() {
  const host = { state: 1, connectionEpoch: 1 };
  const rpc = {
    status: () => ({ capabilities: caps }), listBots: () => ({ bots: [bot] }),
    getBotTidyUp: () => ({ tidyUp: view() })
  };
  let notify;
  const page = Object.assign(component('BotDetailPage'), {
    route: { hostId: 'h', bot: { ...bot } }, loadMeta() {},
    service: {
      observeHosts(fn) { notify = fn; fn(); return () => { notify = undefined; }; },
      getHostSnapshot: () => host, rpcFor: () => rpc
    }
  });
  page.aboutToAppear();
  const dismiss = (reason = 'back') => page.dismissSettings({ reason, dismiss() { page.botSettingsOpen = false; } });
  const open = async () => {
    page.settingsActions()[0].action();
    const sheet = Object.assign(component('BotManagementSheet'), {
      scope: page.settingsScope, onSaved: (scope, updated) => page.settingsSaved(scope, updated)
    });
    Object.defineProperties(sheet, {
      draft: { get: () => page.settingsDraft },
      page: { get: () => page.settingsPage, set: value => page.settingsPage = value },
      readOnlyReason: { get: () => page.settingsProblem }
    });
    sheet.aboutToAppear();
    await setImmediate();
    return sheet;
  };
  return { page, host, rpc, open, dismiss, notify };
}

test('settings handles synchronous rpcFor failure, closure and a new presentation of the same bot', () => {
  const { page, host, rpc, dismiss } = detailPage();
  page.service.rpcFor = () => { throw { code: 'disconnected', message: 'private' }; };
  page.openBotSettings();
  assert.match(page.settingsProblem, /尚未确认/);
  assert.equal(page.botSettingsOpen, true);
  assert.equal(page.settingsScope, undefined);
  dismiss();
  page.service.rpcFor = () => rpc;
  page.openBotSettings();
  const old = page.settingsScope;
  assert.equal(old.current(), true);
  dismiss();
  page.openBotSettings();
  assert.equal(old.current(), false);
  assert.equal(page.settingsScope.current(), true);
  host.connectionEpoch++;
  assert.equal(page.settingsScope.current(), false);
  page.aboutToDisappear();
});

test('one gear on all three tabs opens read-only settings offline without acquiring an RPC client', async () => {
  const { page, host, notify, open, dismiss } = detailPage();
  host.state = 0;
  notify();
  let attempts = 0;
  page.service.rpcFor = () => { attempts++; };
  for (const tab of ['items', 'chat', 'files']) {
    page.activeTab = tab;
    const actions = page.settingsActions();
    assert.equal(actions.length, 1);
    assert.equal(actions[0].glyph, 'app.media.ui_settings');
    assert.equal(actions[0].label, 'Bot 设置');
    assert.notEqual(actions[0].enabled, false);
    const sheet = await open();
    assert.equal(page.botSettingsOpen, true);
    assert.equal(sheet.readOnlyReason, 'app.string.bot_wait_connection');
    assert.equal(sheet.scope, undefined);
    await sheet.verify();
    assert.equal(sheet.beginWrite(), false);
    dismiss();
    sheet.aboutToDisappear();
  }
  assert.equal(attempts, 0);
  page.aboutToDisappear();
});

test('detail keeps one draft across back, dismissal, a tab change and failure, then clears it on confirmed save', async () => {
  const { page, rpc, open, dismiss } = detailPage();
  rpc.listBots = () => ({ bots: [{ ...bot, paused: true }] });
  const first = await open();
  first.editName('Draft');
  first.editPaused(false);
  first.editAgent('Temporary');
  first.editAgent(bot.agent);
  first.page = 'history';
  dismiss();
  assert.equal(first.page, 'home');
  assert.equal(page.botSettingsOpen, true);
  dismiss();
  first.aboutToDisappear();
  assert.equal(page.botSettingsOpen, false);
  page.activeTab = 'files';
  const draft = page.settingsDraft;
  rpc.listBots = () => ({ bots: [{ ...bot, name: 'Remote', agent: 'Fresh', paused: true }] });
  const second = await open();
  assert.equal(second.draft, draft);
  assert.equal(second.bot.agent, 'Fresh');
  assert.deepEqual(second.identityChanges(), { name: 'Draft', paused: false });
  second.editAgent('New');
  rpc.updateBot = () => { throw { code: 'timeout' }; };
  await second.saveIdentity();
  assert.equal(page.bot.name, bot.name);
  assert.equal(page.botSettingsOpen, true);
  assert.equal(page.settingsDraft, draft);
  dismiss('swipe');
  second.aboutToDisappear();
  const third = await open();
  const calls = [];
  rpc.updateBot = (id, patch) => { calls.push([id, patch]); return { ...bot, ...patch }; };
  await third.saveIdentity();
  assert.deepEqual(calls, [['b', { name: 'Draft', agent: 'New', paused: false }]]);
  assert.equal(page.bot.name, 'Draft');
  assert.equal(page.route.bot.agent, 'New');
  assert.equal(page.bot.paused, false);
  assert.deepEqual(page.settingsDraft, { hostId: 'h', botId: 'b' });
  assert.equal(page.botSettingsOpen, false);
  assert.equal(third.scope.writing, false);
  third.aboutToDisappear();
  page.aboutToDisappear();
});

test('disconnect locks dismissal until the pending write settles and rejects stale saves and verification', async () => {
  const { page, host, rpc, notify, open, dismiss } = detailPage();
  const late = Promise.withResolvers();
  rpc.updateBot = () => late.promise;
  const sheet = await open();
  sheet.editName('Keep me');
  const saving = sheet.saveIdentity();
  dismiss('swipe');
  assert.equal(page.botSettingsOpen, true);
  host.state = 0;
  notify();
  host.connectionEpoch++;
  host.state = 1;
  notify();
  dismiss();
  assert.equal(page.botSettingsOpen, true);
  assert.match(sheet.readOnlyReason, /尚未确认/);
  late.resolve({ ...bot, name: 'Stale' });
  await saving;
  assert.equal(page.bot.name, bot.name);
  assert.equal(page.settingsDraft.name, 'Keep me');
  dismiss();
  sheet.aboutToDisappear();
  const oldRead = Promise.withResolvers();
  rpc.listBots = () => oldRead.promise;
  const previous = await open();
  dismiss();
  previous.aboutToDisappear();
  rpc.listBots = () => ({ bots: [bot] });
  const next = await open();
  oldRead.resolve({ bots: [{ ...bot, name: 'Stale' }] });
  await setImmediate();
  assert.equal(previous.bot, undefined);
  assert.deepEqual(next.identityChanges(), { name: 'Keep me' });
  page.aboutToDisappear();
  assert.equal(next.scope.current(), false);
  assert.deepEqual(page.settingsDraft, { hostId: '', botId: '' });
  next.aboutToDisappear();
});

test('changing host or bot isolates unsaved fields and invalidates the old presentation', async () => {
  for (const [hostId, botId] of [['other', 'b'], ['h', 'other']]) {
    const { page, rpc, open, dismiss } = detailPage();
    const original = page.route.bot;
    const sheet = await open();
    sheet.editName('Private');
    page.route = { hostId, bot: { ...bot, id: botId } };
    assert.equal(sheet.scope.current(), false);
    dismiss();
    sheet.aboutToDisappear();
    rpc.listBots = () => ({ bots: [page.route.bot] });
    rpc.updateBot = (id, patch) => ({ id, ...patch });
    const next = await open();
    assert.deepEqual(page.settingsDraft, { hostId, botId });
    next.editName('New title');
    await next.saveIdentity();
    assert.equal(original.name, bot.name);
    assert.equal(page.route.bot.name, 'New title');
    assert.equal(page.bot.name, 'New title');
    next.aboutToDisappear();
    page.aboutToDisappear();
  }
});

test('a late history read cannot repopulate a closed pane, another host, bot or epoch, or a newer snapshot', async () => {
  for (const change of [{ hostId: 'h2' }, { botId: 'b2' }, { epoch: 2 }, { open: false }, { disappear: true }]) {
    const late = Promise.withResolvers();
    const { ui, state } = pane('BotMemoryHistoryPane', { readBotMemoryHistory: () => late.promise });
    const pending = ui.load();
    Object.assign(state, change);
    if (change.disappear) ui.aboutToDisappear();
    late.resolve({ rows: [row()] });
    await pending;
    assert.deepEqual(ui.rows, []);
  }
  const late = Promise.withResolvers();
  const { ui } = pane('BotMemoryHistoryPane', { readBotMemoryHistory: () => late.promise });
  const pending = ui.load();
  ui.scope.rpc.readBotMemoryHistory = () => ({ rows: [row({ id: 'new' })] });
  await ui.load();
  late.resolve({ rows: [row()] });
  await pending;
  assert.equal(ui.rows[0].id, 'new');
});

test('history confirmation defaults to cancel, checks the exact revision and locks double clicks on partial undo', async () => {
  for (const undone of [true, false]) {
    const pending = Promise.withResolvers();
    const calls = [];
    const item = row({ by: { kind: 'tidy-up' } });
    const { ui } = pane('BotMemoryHistoryPane', {
      undoBotMemory(...args) { calls.push(args); return pending.promise; }
    }, { rows: [item], expanded: item.id });
    ui.confirmUndo(row({ undoable: false }));
    assert.equal(ui.dialog, undefined);
    ui.confirmUndo(item);
    assert.equal(ui.dialog.primaryButton.defaultFocus, true);
    assert.match(ui.dialog.message, /整批整理.*删除 1 行，新增 1 行[\s\S]*仅尝试恢复.*未被覆盖/);
    assert.doesNotMatch(ui.dialog.message, /first|second|hidden/);
    ui.dialog.primaryButton.action();
    ui.request++;
    await ui.dialog.secondaryButton.action();
    assert.equal(calls.length, 0);
    assert.match(ui.notice, /重新确认/);
    ui.confirmUndo(item);
    const first = ui.dialog.secondaryButton.action();
    await ui.dialog.secondaryButton.action();
    assert.equal(ui.scope.writing, true);
    assert.deepEqual(calls, [['b', item.id]]);
    pending.resolve({ undone });
    await first;
    assert.equal(ui.scope.writing, false);
    assert.equal(ui.scope.revision, 1);
    assert.match(ui.notice, undone ? /仍可恢复的部分/ : /原行已变化/);
  }
});

test('schedule, immediate run and undo stay separate, honor pause/lock, and check latest row before sending', async () => {
  const calls = [];
  const updated = view({ last: { ...last, undone: true } });
  const { ui } = pane('BotTidyUpPane', {
    updateBot(...args) { calls.push(args); return bot; }
  }, { view: view() });
  ui.setEnabled(false);
  ui.setEnabled(true);
  ui.setTime('03:06');
  assert.equal(ui.dirty(), false);
  ui.setPeriod(1);
  assert.equal(ui.canStart(), false);
  await ui.write('save', 0);
  assert.deepEqual(calls, [['b', { tidyUp: { every: 'week' } }]]);
  const undo = pane('BotTidyUpPane', {
    undoBotTidyUp(...args) { calls.push(args); return { undone: false, tidyUp: updated }; }
  }, { view: view() }).ui;
  for (const key of ['locked', 'reading', 'paused', 'pending']) {
    undo[key] = true;
    assert.equal(undo.canStart(), false);
    undo[key] = false;
  }
  undo.view = view({ running: true });
  assert.equal(undo.canStart(), false);
  undo.confirmUndo();
  assert.equal(undo.dialog, undefined);
  undo.view = view();
  undo.confirmUndo();
  assert.equal(undo.dialog.primaryButton.defaultFocus, true);
  assert.match(undo.dialog.message, /归档.*合并[\s\S]*不会回退/);
  undo.view = view({ last: { ...last, rowId: 'last-2' } });
  await undo.dialog.secondaryButton.action();
  assert.match(undo.notice, /重新确认/);
  assert.equal(calls.length, 1);
  undo.onUndo = result => { undo.view = result; };
  undo.confirmUndo();
  await undo.dialog.secondaryButton.action();
  assert.equal(undo.view, updated);
  assert.match(undo.notice, /原行已变化/);
  assert.deepEqual(calls[1], ['b', 'last-2']);
});

test('stale undo is not retried with a replacement ID, transport failures never replay, late writes cannot publish', async () => {
  for (const error of [{ code: 'invalid_argument', message: 'tidy_up_stale' }, { code: 'timeout', message: 'private' }]) {
    const calls = [];
    const { ui } = pane('BotTidyUpPane', {
      undoBotTidyUp(...args) { calls.push(args); throw error; }
    }, { view: view() });
    ui.confirmUndo();
    await ui.dialog.secondaryButton.action();
    assert.match(ui.notice, error.code === 'timeout' ? /尚未确认/ : /重新确认/);
    assert.equal(ui.scope.revision, 1);
    assert.deepEqual(calls, [['b', 'last-1']]);
  }
  const late = Promise.withResolvers();
  const { ui, state } = pane('BotTidyUpPane', { startBotTidyUp: () => late.promise }, { view: view() });
  ui.onStarted = () => assert.fail('published after reconnection');
  ui.confirmStart();
  assert.equal(ui.dialog.primaryButton.defaultFocus, true);
  assert.match(ui.dialog.message, /读取.*聊天.*主记忆文件.*主题文件和归档/);
  const write = ui.dialog.secondaryButton.action();
  state.epoch++;
  late.resolve({ started: true });
  await write;
  assert.equal(ui.scope.revision, 0);
});

async function manager() {
  const timers = new Map();
  let sequence = 0;
  const sheet = component('BotManagementSheet', {
    setTimeout(fn) { timers.set(++sequence, fn); return sequence; },
    clearTimeout(id) { timers.delete(id); }
  });
  const rpc = {
    getCount: 0, closed: false, result: view(),
    status: () => ({ capabilities: caps }),
    listBots: () => ({ bots: [bot] }),
    subscribeClientEvents(listener) {
      this.event = listener;
      return { unsubscribe: async () => { this.closed = true; } };
    },
    getBotTidyUp() { this.getCount++; return { tidyUp: this.result }; }
  };
  const { scope, state } = target(rpc);
  sheet.scope = scope;
  sheet.page = 'home';
  sheet.draft = { hostId: scope.hostId, botId: scope.botId };
  sheet.aboutToAppear();
  await setImmediate();
  const tick = async () => {
    const [id, fn] = timers.entries().next().value;
    timers.delete(id);
    fn();
    await setImmediate();
  };
  return { sheet, rpc, scope, state, timers, tick };
}

// Evaluate the actual pane arguments and closures from the sheet without rendering ArkUI.
function openPane(sheet, page, name) {
  sheet.page = page;
  const sourceText = source('BotManagementSheet');
  const start = sourceText.indexOf(name + '({');
  assert.ok(start >= 0, name);
  const args = sourceText.slice(start + name.length + 1, sourceText.indexOf('})', start) + 1);
  const js = ts.transpileModule('function props() { return ' + args + '; }',
    { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  const props = Function('BOTS_MOBILE', js + '\nreturn props.call(this);').call(sheet, BOTS_MOBILE);
  const ui = Object.assign(component(name, { ...facts, classifyBotFactsError, BotToolsController }), props);
  ui.aboutToAppear();
  return ui;
}

test('management pages use the current session, bot and presentation, and opening tools only lists tools', async () => {
  const code = source('BotManagementSheet');
  const runtime = read('ets/rpc/RuntimeRpc.ets');
  assert.doesNotMatch(code + runtime, /TODO\(C-mem2\)/);
  assert.match(runtime, /readonly botFactsTools: BotFactsToolsRpc/);
  assert.match(runtime, /private readonly session: HostSession/);
  for (const page of ['facts', 'history', 'tidy', 'tools']) {
    assert.ok(code.split('\n').some(line => line.includes('this.navigation(') && line.includes("'" + page + "'")));
    assert.ok(code.includes("this.page === '" + page + "'"));
  }
  const { sheet, rpc, scope, state } = await manager();
  const calls = [];
  rpc.botFactsTools = new RuntimeRpc({ async call(method, args) {
    calls.push([method, args]);
    return { own: [], inherited: [] };
  } }, {}).botFactsTools;
  const ui = openPane(sheet, 'tools', 'BotToolsPane');
  await setImmediate();
  assert.equal(ui.rpc, rpc.botFactsTools);
  assert.deepEqual([ui.hostId, ui.botId, ui.epoch, ui.botName, ui.capabilities, ui.online, ui.locked, ui.revision],
    [scope.hostId, scope.botId, scope.epoch, bot.name, caps, true, false, scope.revision]);
  assert.equal(ui.loaded, true);
  ui.confirmCheck();
  state.epoch++;
  ui.dialog.secondaryButton.action();
  ui.revisionChanged();
  ui.aboutToDisappear();
  sheet.aboutToDisappear();
  assert.deepEqual(calls, [['bots.tools.list', { botId: 'b' }]]);
  const routes = read('ets/rpc/BotFactsToolsRpc.ets').match(/bots\.tools\.\w+/g);
  assert.deepEqual(routes.sort(), ['bots.tools.cancelProblems', 'bots.tools.list', 'bots.tools.problems']);
});

test('facts share one lock and revision with history and tidy-up, and back is blocked until the write finishes', async () => {
  const { sheet, rpc, scope } = await manager();
  const calls = [];
  sheet.bot = { ...bot, folderWorkspaceId: 'folder-b' };
  rpc.botFactsTools = {
    readFacts(folder) { calls.push(folder); return { content: '', truncated: false }; },
    addFact(...args) { calls.push(args); return { alreadyInMemory: false }; }
  };
  const ui = openPane(sheet, 'facts', 'BotMemoryFactsPane');
  await setImmediate();
  const before = sheet.revision;
  ui.adding = 'fact';
  const pending = ui.saveAdd();
  assert.equal(scope.writing, true);
  assert.equal(sheet.locked, true);
  assert.equal(ui.beginWrite(), false);
  ui.onBack();
  assert.equal(sheet.page, 'facts');
  await pending;
  assert.equal(sheet.locked || scope.writing, false);
  assert.equal(scope.revision, before + 1);
  assert.equal(sheet.revision, scope.revision);
  ui.revision = sheet.revision;
  ui.revisionChanged();
  await setImmediate();
  assert.deepEqual(calls, ['folder-b', 'folder-b', ['b', 'fact'], 'folder-b']);
  ui.onBack();
  assert.equal(sheet.page, 'home');
  ui.aboutToDisappear();
  rpc.readBotMemoryHistory = () => ({ rows: [row()] });
  rpc.undoBotMemory = () => ({ undone: true });
  const history = openPane(sheet, 'history', 'BotMemoryHistoryPane');
  await setImmediate();
  history.expanded = row().id;
  history.confirmUndo(history.rows[0]);
  await history.dialog.secondaryButton.action();
  assert.equal(sheet.revision, before + 2);
  history.aboutToDisappear();
  rpc.undoBotTidyUp = () => ({ undone: true, tidyUp: view({ last: { ...last, undone: true } }) });
  const tidy = openPane(sheet, 'tidy', 'BotTidyUpPane');
  tidy.confirmUndo();
  await tidy.dialog.secondaryButton.action();
  assert.equal(sheet.revision, before + 3);
  assert.equal(sheet.locked || scope.writing, false);
  tidy.aboutToDisappear();
  sheet.aboutToDisappear();
});

test('closing or reconnecting during a facts reread blocks the pending write and releases only its own lock', async () => {
  for (const change of [{ epoch: 2 }, { open: false }, { hostId: 'other' }, { botId: 'other' }]) {
    const { sheet, rpc, state, scope } = await manager();
    const fresh = Promise.withResolvers();
    sheet.bot = { ...bot, folderWorkspaceId: 'folder-b' };
    let writes = 0;
    rpc.botFactsTools = { readFacts: () => ({ content: '' }), addFact: () => { writes++; } };
    const ui = openPane(sheet, 'facts', 'BotMemoryFactsPane');
    await setImmediate();
    const previous = scope.revision;
    rpc.botFactsTools.readFacts = () => fresh.promise;
    ui.adding = 'fact';
    const pending = ui.saveAdd();
    assert.equal(scope.writing, true);
    Object.assign(state, change);
    if (change.open === false) sheet.aboutToDisappear();
    const next = await manager();
    assert.equal(next.sheet.beginWrite(), true);
    fresh.resolve({ content: '' });
    await pending;
    assert.equal(writes, 0);
    assert.equal(scope.revision, previous);
    assert.equal(scope.writing || sheet.locked, false);
    assert.equal(next.scope.writing, true);
    ui.aboutToDisappear();
    if (change.open !== false) sheet.aboutToDisappear();
    next.sheet.aboutToDisappear();
  }
});

test('only matching botsChanged events coalesce, refresh does not save identity, late events and reads are discarded', async () => {
  const { sheet, rpc, scope, state, timers, tick } = await manager();
  assert.equal(rpc.getCount, 1);
  sheet.editName('Draft');
  sheet.page = 'history';
  rpc.event({ type: 'botsChanged', botIds: ['other'] });
  rpc.event({ type: 'other' });
  assert.equal(timers.size, 0);
  rpc.event({ type: 'botsChanged', botIds: ['b'], kinds: ['lookAround'] });
  rpc.event({ type: 'botsChanged' });
  assert.equal(sheet.beginWrite(), false);
  assert.equal(timers.size, 1);
  await tick();
  sheet.page = 'home';
  assert.equal(sheet.draft.name, 'Draft');
  assert.equal(rpc.getCount, 2);
  assert.equal(sheet.revision, 2);
  const late = Promise.withResolvers();
  rpc.getBotTidyUp = () => late.promise;
  const pending = sheet.readTidy();
  rpc.getBotTidyUp = () => ({ tidyUp: view({ last: null }) });
  await sheet.readTidy();
  late.resolve({ tidyUp: view() });
  await pending;
  assert.equal(sheet.view.last, null);
  assert.equal(sheet.beginWrite(), true);
  assert.equal(sheet.beginWrite(), false);
  assert.equal(scope.beginWrite(scope.revision), false);
  state.epoch++;
  sheet.endWrite(true);
  assert.equal(sheet.revision, 2);
  sheet.aboutToDisappear();
  assert.equal(rpc.closed, true);
  assert.equal(sheet.draft.name, 'Draft');
  rpc.event({ type: 'botsChanged' });
  assert.equal(timers.size, 0);
});

test('accepted tidy-up waits through unchanged reads, stops at its bound, and permits a late completion event', async () => {
  const { sheet, rpc, timers, tick } = await manager();
  let starts = 0;
  const { ui } = pane('BotTidyUpPane', {
    startBotTidyUp() { starts++; return { started: true }; }
  }, {
    view: sheet.view, beginWrite: () => sheet.beginWrite(), endWrite: changed => sheet.endWrite(changed),
    onStarted: () => { sheet.pendingStart = true; }
  });
  ui.confirmStart();
  await ui.dialog.secondaryButton.action();
  assert.equal(starts, 1);
  assert.match(sheet.summary(), /整理中/);
  assert.doesNotMatch(ui.notice, /完成|成功/);
  assert.equal(timers.size, 1);
  for (let i = 0; i < 12 && timers.size; i++) await tick();
  assert.equal(starts, 1);
  assert.equal(timers.size, 0);
  assert.equal(rpc.getCount, 10);
  assert.match(sheet.tidyProblem, /尚未确认/);
  rpc.result = view({ last: { ...last, at: 2222, rowId: 'late' } });
  rpc.event({ type: 'botsChanged', kinds: ['lookAround'] });
  await tick();
  assert.equal(sheet.view.last.rowId, 'late');
  assert.equal(sheet.tidyProblem, '');
  sheet.aboutToDisappear();
});

test('a fast tidy-up may replace the summary without a running event and must still invalidate history', async () => {
  const { sheet, rpc, timers, tick } = await manager();
  sheet.view = view({ error: 'previous failure' });
  sheet.pendingStart = true;
  await sheet.readTidy();
  assert.equal(sheet.pendingStart, true);
  const previous = sheet.revision;
  rpc.result = view({ last: { ...last, rowId: 'fast', at: 1010 } });
  await tick();
  assert.equal(sheet.pendingStart, false);
  assert.equal(sheet.revision, previous + 1);
  assert.equal(timers.size, 0);
  sheet.aboutToDisappear();
});

test('missing mobile capability, disabled bots and missing targets block management writes independently of time support', async () => {
  const { sheet, rpc } = await manager();
  sheet.page = 'tidy';
  sheet.capabilities = [BOTS_TIDY_UP_TIME];
  assert.equal(sheet.beginWrite(), false);
  sheet.capabilities = [BOTS_MOBILE];
  assert.equal(sheet.beginWrite(), true);
  sheet.endWrite(false);
  sheet.bot = undefined;
  rpc.listBots = () => ({ botsEnabled: false, bots: [bot] });
  await sheet.verify();
  assert.equal(sheet.beginWrite(), false);
  assert.match(sheet.problem, /禁用/);
  rpc.listBots = () => ({ bots: [{ id: 'other' }] });
  await sheet.verify();
  assert.equal(sheet.beginWrite(), false);
  assert.match(sheet.problem, /找不到/);
  sheet.aboutToDisappear();
});

test('failed schedule update rolls the switch back and suppresses an unavailable time even when injected', async () => {
  const calls = [];
  const { ui } = pane('BotTidyUpPane', {
    updateBot(...args) { calls.push(args); throw { code: 'timeout', message: 'private' }; }
  }, { view: view(), capabilities: [BOTS_MOBILE] });
  ui.setTime('11:18');
  ui.setEnabled(false);
  await ui.write('save', 0);
  assert.deepEqual(calls, [['b', { tidyUp: { on: false } }]]);
  assert.equal(ui.dirty(), false);
  assert.equal(ui.view.setting.on, true);
  assert.match(ui.notice, /尚未确认/);
});

test('running completion advances the history revision, read errors and closing stop bounded polls', async () => {
  const { sheet, rpc, timers, tick } = await manager();
  rpc.result = view({ running: true });
  await sheet.readTidy();
  assert.equal(timers.size, 1);
  const previous = sheet.revision;
  rpc.result = view();
  await tick();
  assert.equal(sheet.revision, previous + 1);
  assert.equal(timers.size, 0);
  rpc.result = view({ running: true });
  await sheet.readTidy();
  const old = rpc.getBotTidyUp;
  rpc.getBotTidyUp = () => { throw { code: 'forbidden', message: 'private' }; };
  await tick();
  assert.equal(timers.size, 0);
  assert.match(sheet.tidyProblem, /权限/);
  rpc.getBotTidyUp = old;
  await sheet.readTidy();
  sheet.aboutToDisappear();
  assert.equal(timers.size, 0);
});

test('identity save requires the original epoch, retains drafts across errors and cannot release another sheet lock', async () => {
  const { sheet, rpc, state } = await manager();
  const late = Promise.withResolvers();
  const calls = [];
  rpc.updateBot = (...args) => { calls.push(args); return late.promise; };
  sheet.editName('Changed');
  sheet.onSaved = () => assert.fail('stale identity write');
  const pending = sheet.saveIdentity();
  await sheet.saveIdentity();
  assert.deepEqual(calls, [['b', { name: 'Changed' }]]);
  state.epoch++;
  late.resolve({ ...bot, name: 'Changed' });
  await pending;
  sheet.aboutToDisappear();
  const next = await manager();
  next.sheet.editName('Draft');
  next.rpc.updateBot = () => { throw { code: 'timeout', message: 'private' }; };
  await next.sheet.saveIdentity();
  assert.match(next.sheet.problem, /尚未确认/);
  assert.equal(next.sheet.draft.name, 'Draft');
  assert.equal(next.sheet.locked, false);
  next.sheet.aboutToDisappear();
});

test('sheet wiring, accessible diff colors and local-only failure text', () => {
  const items = source('BotItemsPage');
  assert.doesNotMatch(items, /ui_settings|bot_mgmt_|BotManagementSheet|settingsScope|botSettingsOpen/);
  assert.doesNotMatch(items, /\.bindSheet\((?!\$\$this\.previewOpen, this\.attachmentPreview\(\))/);
  assert.match(items, /ui_sliders_horizontal[\s\S]*\.bindMenu\(this\.filterMenu\(\)\)/);
  assert.match(items, /if \(!this\.caps\.includes\(BOTS_ITEMS\)\)[\s\S]*?bot_items_unavailable[\s\S]*?return;/);
  assert.equal(index.match(/BotManagementSheet\(\{/g).length, 1);
  const quickActions = index.slice(index.indexOf('  private headerQuickActions('), index.indexOf('  private setChatsOpen('));
  assert.doesNotMatch(quickActions, /ui_settings/);
  assert.match(quickActions, /this\.supportsItems[\s\S]*?'items'\)[\s\S]*?else \{[\s\S]*?ui_info[\s\S]*?'chat'\)/);
  assert.equal(detail.match(/\.bindSheet\(/g).length, 1);
  assert.match(detail, /DetailHeader\(\{[\s\S]*quickActions: this\.settingsActions\(\)[\s\S]*this\.botSegmentBar\(\)/);
  assert.match(detail, /botSettingsSheet\(\)[\s\S]*BotManagementSheet\(\{[\s\S]*draft: \$settingsDraft/);
  assert.match(detail, /SheetSize\.LARGE/);
  assert.match(detail, /onWillDismiss: .*this\.dismissSettings\(action\)/);
  assert.match(source('BotManagementSheet'), /@Link draft: BotSettingsDraft/);
  assert.match(source('BotManagementSheet'), /if \(this\.readOnlyReason\)[\s\S]*detail_read_only/);
  const history = source('BotMemoryHistoryPane');
  assert.match(history, /fontFamily\('monospace'\)/);
  assert.match(history, /orca_diff_remove.*orca_diff_add/);
  assert.match(history, /row\.undoable === false[\s\S]*?bot_memory_history_private[\s\S]*?else if \(canUndoMemory/);
  assert.match(source('BotTidyUpPane'), /if \(supportsTidyTime\(this\.capabilities\)\)/);
  for (const name of ['BotManagementSheet', 'BotMemoryHistoryPane', 'BotTidyUpPane']) {
    const code = source(name);
    assert.match(code, /Scroll\(\)/);
    assert.match(code, /minHeight: 48/);
    assert.doesNotMatch(code, /console\.|hilog\.|showToast|AppStorage|PersistentStorage|\.message\b|JSON\.stringify|\.after\b/);
  }
  for (const mode of ['base', 'dark']) {
    const colors = new Map(JSON.parse(read('resources/' + mode + '/element/color.json')).color.map(c => [c.name, c.value]));
    const luminance = key => colors.get('orca_' + key).slice(1).match(/../g).map(x => parseInt(x, 16) / 255)
      .map(x => x < 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4)
      .reduce((sum, x, i) => sum + x * [0.2126, 0.7152, 0.0722][i], 0);
    for (const pair of [['ink', 'diff_add'], ['ink', 'diff_remove'], ['secondary', 'sheet_group'],
      ['danger', 'danger_surface'], ['on_create_action', 'create_action']]) {
      const [a, b] = pair.map(luminance);
      assert.ok((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) >= 4.5, mode + ' ' + pair);
    }
  }
});

test('D6 retained settings pause timers and invalidate queued events, reads and detached client streams', async()=>{
  const {sheet,rpc,timers}=await manager();
  rpc.result=view({running:true});
  await sheet.readTidy();
  const previous=rpc.event;
  previous({type:'botsChanged'});
  assert.equal(timers.size,2);
  const callbacks=[...timers.values()];
  const count=rpc.getCount;
  sheet.active=false;
  sheet.presenceChanged();
  assert.equal(timers.size,0);
  assert.equal(rpc.closed,true);
  await sheet.readTidy();
  previous({type:'botsChanged'});
  assert.equal(rpc.getCount,count);
  assert.equal(timers.size,0);
  const gate=Promise.withResolvers();
  const read=rpc.getBotTidyUp;
  rpc.getBotTidyUp=()=>{rpc.getCount++;return gate.promise;};
  sheet.active=true;
  sheet.presenceChanged();
  sheet.presenceChanged();
  previous({type:'botsChanged'});
  for(const fn of callbacks)fn();
  assert.equal(rpc.getCount,count+1);
  assert.equal(timers.size,0);
  sheet.active=false;
  sheet.presenceChanged();
  rpc.getBotTidyUp=read;
  sheet.active=true;
  sheet.presenceChanged();
  await setImmediate();
  gate.resolve({tidyUp:view({running:false})});
  await setImmediate();
  assert.equal(sheet.view.running,true);
  assert.equal(timers.size,1);
  assert.equal(rpc.getCount,count+2);
  sheet.aboutToDisappear();
  assert.equal(timers.size,0);
});
test('D6 a hidden retained settings owner cannot authorize a poll, and idle resumption does not poll',async()=>{
  const {page,open,notify}=detailPage();
  await open();
  const scope=page.settingsScope;
  assert.equal(scope.current(),true);
  page.active=false;
  page.metaChanged();
  notify();
  assert.equal(scope.current(),false);
  assert.equal(page.settingsProblem,'');
  page.active=true;
  page.metaChanged();
  assert.equal(scope.current(),true);
  const {sheet,rpc,timers}=await manager();
  sheet.active=false; sheet.presenceChanged();
  sheet.active=true; sheet.presenceChanged();
  await setImmediate();
  assert.equal(rpc.getCount,1);
  assert.equal(timers.size,0);
});

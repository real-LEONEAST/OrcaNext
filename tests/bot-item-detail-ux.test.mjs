import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { ACTIVITY_BATCH, projectItemActivity } from '../entry/src/main/ets/ui/models/BotItemActivity.ets';
import { BotAskSession, beginAskRead } from '../entry/src/main/ets/ui/models/BotAskSession.ets';
import { readDecisionPage, retainEarlierEvents } from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';
import { attachmentRpc, AttachmentDelivery } from '../entry/src/main/ets/ui/models/AttachmentDelivery.ets';
import { botAttachmentFile } from '../entry/src/main/ets/rpc/BotItemAttachments.ets';
import { ATTACHMENT_READ } from '../entry/src/main/ets/rpc/ChatMedia.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { readUtf8 } from '../entry/src/main/ets/protocol/Bytes.ets';

const read = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const page = read('BotItemsPage');
const row = read('BotItemAttachments').split('export struct BotItemAttachments {')[1];
const root = '/host/agent-session-attachments/00000000-0000-0000-0000-000000000001/';
const deps = { ACTIVITY_BATCH, projectItemActivity, beginAskRead, retainEarlierEvents, attachmentRpc,
  ATTACHMENT_READ, ConnectionState, readUtf8, localized: String, friendlyError: e => e.message, $r: String };

// Exercise the actual component methods with a manually advanced ArkUI layout pass.
function component(source, methods, fields) {
  const body = methods.map(name => {
    const match = source.match(new RegExp('^  private (?:async |get )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  }).join('\n');
  const code = ts.transpile('class View {\n' + body + '\n}', { target: ts.ScriptTarget.ES2022 });
  return Object.assign(Function(...Object.keys(deps), code + ';return new View()')(...Object.values(deps)), fields);
}

const entry = n => ({ id: 'e' + n, at: n, actor: { kind: 'bot' }, kind: 'commented', data: { text: 'row ' + n } });
const events = Array.from({ length: 120 }, (_, i) => entry(i + 1));
const item = { uid: 'one', owner: { botId: 'bot' }, status: 'working', lastEventId: 'e120' };
const visible = ui => ui.activity.rows.slice(ui.activity.earlier).map(r => r.event.id);
const ids = list => list.map(e => e.id);
function detail() {
  const session = new BotAskSession('host', 'bot');
  const callbacks = new Set();
  const observer = {
    on(event, cb) { assert.equal(event, 'didLayout'); callbacks.add(cb); },
    off(event, cb) { assert.equal(event, 'didLayout'); assert.ok(callbacks.delete(cb)); }
  };
  const moves = [];
  const ui = component(page, ['publishItem', 'confirmVisibleItemRead', 'readItem', 'showEarlier', 'trackPosition', 'positionAfterLayout',
    'cancelPosition', 'detailAsk', 'select', 'resetDetail'], {
    visible: true, uid: item.uid, bot: { id: 'bot' }, hostId: 'host', epoch: 3, token: 1,
    askSession: () => session, getUIContext: () => ({ getUIObserver: () => observer }),
    viewportHeight: 500, contentHeight: 0, offset: 0, moves,
    itemScroll: {
      currentOffset: () => ({ yOffset: ui.offset }),
      scrollTo: ({ yOffset }) => { moves.push(['to', yOffset]); ui.offset = yOffset; },
      scrollBy: (x, y) => { moves.push(['by', y]); ui.offset += y; }
    },
    layout(height) {
      this.contentHeight = height;
      for (const callback of [...callbacks]) callback();
      assert.equal(callbacks.size, 0);
    },
    publish(data, older = false) {
      const stamp = beginAskRead();
      this.publishItem(data, stamp, session.resolve(stamp, data.item, data.events), session, older);
    }
  });
  return ui;
}

test('120 events render the latest 25, then reveal ordered batches while anchoring variable-height rows', () => {
  const ui = detail();
  ui.publish({ item, events });
  assert.deepEqual(visible(ui), ids(events.slice(-25)));
  assert.deepEqual(ui.moves, []);
  ui.layout(2100);
  assert.deepEqual(ui.moves, [['to', 1600]]);
  ui.offset = 200;
  ui.trackPosition();
  for (const [count, delta] of [[50, 1893], [75, 1170], [100, 2131], [120, 807]]) {
    ui.showEarlier('one');
    ui.showEarlier('one'); // second tap before layout
    ui.layout(ui.contentHeight + delta);
    assert.deepEqual(ui.moves.at(-1), ['by', delta]);
    assert.deepEqual(visible(ui), ids(events.slice(-count)));
  }
  assert.equal(ui.activity.earlier, 0);
  assert.match(page, /ForEach\(this\.activity\.rows\.slice\(this\.activity\.earlier\)/);
  assert.match(page, /if \(!this\.activity\.earlier && this\.page\?\.earlierCursor\)[^]*?this\.select\(uid, true\)/);
});

test('overlapping host pages reveal just one earlier batch and preserve the anchor on a live refresh', async () => {
  const ui = detail();
  const calls = [];
  ui.fetchItem = (uid, token, previous) => readDecisionPage(uid, 'bot', async before => {
    calls.push(before);
    if (before) return { item, events: events.slice(0, 98) };
    if (previous || calls.length === 1) return { item, events: events.slice(-25), earlierCursor: 'e96' };
    return { item: { ...item, lastEventId: 'e121' }, events: [...events.slice(-24), entry(121)], earlierCursor: 'e97' };
  }, () => true, previous);
  await ui.readItem('one', 1);
  ui.layout(2000);
  ui.offset = 220;
  ui.trackPosition();
  await ui.readItem('one', 1, 'e96');
  ui.layout(3500);
  assert.deepEqual(visible(ui), ids(events.slice(-50)));
  assert.deepEqual(ui.moves.at(-1), ['by', 1500]);
  await ui.readItem('one', 1);
  ui.layout(3620);
  assert.deepEqual(calls, [undefined, 'e96', undefined]);
  assert.deepEqual(visible(ui), [...ids(events.slice(-50)), 'e121']);
  assert.equal(ui.moves.length, 2);
});

test('a pending question outside the tail stays actionable after the latest event, with its image and files', () => {
  const ui = detail();
  const question = entry(1);
  question.data = { text: 'check @' + root + 'build.hap', images: [{ path: root + 'proof.png' }],
    ask: { questions: [{ prompt: 'Ship?', options: [{ label: 'Yes' }, { label: 'No' }] }] } };
  ui.publish({ item: { ...item, status: 'needs_you', waitingAsk: 'e1' }, events: [question, ...events.slice(1)] });
  ui.layout(2500);
  assert.deepEqual(visible(ui), ids(events.slice(-25)));
  assert.deepEqual(ui.detailAsk().open, [0]);
  assert.equal(ui.detailAsk().eventId, 'e1');
  assert.equal(ui.activity.files[0].name, 'build.hap');
  assert.equal(ui.activity.questionImages[0].name, 'proof.png');
  const detailBody = page.slice(page.indexOf('  itemDetail() {'), page.indexOf('  detailComposer('));
  assert.match(detailBody, /summaryCard\(item\)[^]*?fileGroup\(this.uid\)[^]*?activityGroup\(this.uid\)[^]*?questionImages[^]*?BotItemDecisionCard\([^]*?submitDecisionReply\(card, true\)/);
});

test('opening and switching UIDs jump to the end, same-height updates follow only a reader near the tail', () => {
  const ui = detail();
  ui.publish({ item, events });
  ui.layout(2400);
  ui.offset -= 24;
  ui.trackPosition();
  const next = { item: { ...item, lastEventId: 'e121' }, events: events.concat(entry(121)) };
  ui.publish(next);
  ui.layout(2400);
  assert.deepEqual(visible(ui), ids(next.events.slice(-25)));
  assert.deepEqual(ui.moves, [['to', 1900], ['to', 1900]]);
  ui.offset = 700;
  ui.trackPosition();
  ui.publish({ item: { ...item, lastEventId: 'e122' }, events: next.events.concat(entry(122)) });
  ui.layout(2600);
  assert.equal(visible(ui)[0], 'e97');
  assert.equal(ui.offset, 700);
  ui.publish({ item: { ...item, uid: 'two' }, events });
  ui.layout(2800);
  assert.deepEqual(ui.moves.at(-1), ['to', 2300]);
  assert.equal(visible(ui).length, 25);
  ui.publish({ item, events });
  ui.uid = '';
  ui.layout(3300);
  assert.equal(ui.moves.length, 3);
});

function attachment(name) {
  const file = botAttachmentFile(root + name);
  const host = { profile: { hostId: 'host' }, state: ConnectionState.Connected, connectionEpoch: 2 };
  const rpc = {};
  const service = { getHostSnapshot: () => host, rpcFor: () => rpc };
  const ui = component(page, ['previewAttachment', 'readTextPreview', 'mediaAvailable', 'online'], {
    visible: true, previewRequest: 0, service, mediaHost: 'host', hostId: 'host', mediaRpc: rpc,
    mediaEpoch: 2, epoch: 2, state: host.state, runtimeId: 'runtime', caps: [ATTACHMENT_READ]
  });
  const actions = [];
  const card = component(row, ['openFile', 'fileMenu', 'source'], { visible: true, file, online: true,
    supported: true, hostId: 'host', runtimeId: 'runtime', connectionEpoch: 2, menuOpen: false,
    onPreview: file => ui.previewAttachment(file), start: share => actions.push(share) });
  card.delivery = new AttachmentDelivery(service, card.source(), rpc);
  return { ui, card, actions, host, rpc };
}

test('returning to the list restores its own position instead of carrying over the detail offset', async () => {
  const ui = Object.assign(detail(), { uid: '', offset: 380, online: () => true, refresh() {},
    caps: ['bots.items.v1'], capsEpoch: 3, mediaHost: 'host', mediaRpc: null,
    service: { getHostSnapshot: () => ({ state: ConnectionState.Connected, profile: { hostId: 'host' }, connectionEpoch: 3 }),
      rpcFor: () => null },
    currentRead: () => true, currentDetail: () => ({ uid: item.uid }),
    verifyCapabilities: async () => true,
    fetchItem: async () => ({ item, events }) });
  await ui.select(item.uid);
  ui.layout(2500);
  assert.equal(ui.offset, 2000);
  await ui.select('');
  ui.layout(1800);
  assert.equal(ui.offset, 380);
});

test('activity and grouped file rows share image previews and binary save/share actions with the ellipsis', () => {
  assert.match(page, /activityMedia\(row: ItemActivityRow\) \{\s*this.attachments\(row.files, row.images\)/);
  assert.match(page, /BotItemAttachments\(\{ file,[^]*?onPreview:[^]*?this.previewAttachment\(entry\)/);
  assert.match(page, /previewMedia\?\.kind === 'image'[^]*?ChatMediaSheet\(\{ media: this.previewMedia/);
  assert.match(row, /\.onClick\(\(\) => this.openFile\(\)\)[^]*?bindMenu\(this.menuOpen, this.fileMenu\(\)[^]*?ui_ellipsis[^]*?bindMenu\(this.fileMenu\(\)\)/);
  const image = attachment('report.PNG');
  image.card.openFile();
  assert.deepEqual(image.ui.previewMedia, { kind: 'image', source: root + 'report.PNG', title: 'report.PNG' });
  assert.equal(image.card.menuOpen, false);
  for (const name of ['build.hap', 'package.ZIP', 'doc.pdf']) {
    const { card, ui, actions } = attachment(name);
    card.openFile();
    assert.equal(card.menuOpen, true);
    assert.equal(ui.previewMedia, undefined);
    assert.deepEqual(actions, []);
    card.fileMenu().forEach(a => a.action());
    assert.deepEqual(actions, [false, true]);
  }
});

test('text, Markdown and code use bounded read-only UTF-8 previews and ignore stale replies', async () => {
  for (const name of ['note.txt', 'report.md', 'Main.ets']) {
    const { card, ui, rpc } = attachment(name);
    rpc.downloadAttachment = async (path, runtime, epoch, active, write, progress) => {
      assert.deepEqual([path, runtime, epoch, active()], [root + name, 'runtime', 2, true]);
      const size = await write(new TextEncoder().encode('# 进展'));
      progress(size, size);
    };
    card.openFile();
    await settle();
    assert.equal(ui.previewText, '# 进展');
    assert.equal(card.menuOpen, false);
  }
  for (const reason of ['too large', 'disconnected', 'read error']) {
    const { card, ui, host, rpc } = attachment('note.md');
    rpc.downloadAttachment = async (path, runtime, epoch, active, write, progress) => {
      await write(new TextEncoder().encode('partial'));
      if (reason === 'disconnected') host.connectionEpoch++;
      if (reason === 'read error') throw Error('read failed');
      progress(7, 900000);
    };
    card.openFile();
    await settle();
    assert.equal(ui.previewText, reason === 'disconnected' ? 'app.string.tool_loading' : 'app.string.tool_no_preview');
  }
});

test('disabled rows do not open files, and wrapped comments have padding with the scrollbar off', () => {
  for (const field of [{ online: false }, { supported: false }, { busy: true }, { visible: false },
    { connectionEpoch: 5 }, { delivery: undefined }]) {
    const { card, ui } = attachment('test.png');
    Object.assign(card, field);
    card.openFile();
    assert.equal(ui.previewMedia, undefined);
    assert.equal(card.menuOpen, false);
  }
  const editor = page.slice(page.indexOf('TextArea({ text: this.comment'), page.indexOf('.onChange(value => this.comment'));
  assert.match(editor, /\.barState\(BarState.Off\)[^]*?\.padding\(\{ left: 10, right: 12,/);
});

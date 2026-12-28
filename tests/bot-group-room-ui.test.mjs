import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { matchesGroupPost } from '../entry/src/main/ets/rpc/BotGroupsRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { InitialGroup } from '../entry/src/main/ets/ui/models/HomeBotList.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';
import { groupFaces } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';
import { BotGroupPrompts } from '../entry/src/main/ets/ui/models/BotGroupPrompts.ets';
import * as presentation from '../entry/src/main/ets/ui/models/BotGroupPresentation.ets';
import { createUnconfirmed } from '../entry/src/main/ets/ui/models/BotCreateTargets.ets';
import { ClosedGroupThreadsStore } from '../entry/src/main/ets/storage/ClosedGroupThreadsStore.ets';
import * as room from '../entry/src/main/ets/ui/models/BotGroupRoom.ets';

const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const source = ui('BotGroupsPage');
const transcript = ui('BotGroupTranscript');
const editor = ui('BotGroupEditor');
const bots = ['a', 'b', 'c'].map(id => ({ id, name: id.toUpperCase() }));
const group = (id = 'g', revision = 1, members = ['a', 'b']) => ({
  id, revision, name: id, members: members.map(botId => ({ botId, sessionId: 's-' + botId }))
});
const message = sequence => ({ id: 'm' + sequence, groupId: 'g', sequence, author: { kind: 'owner' },
  text: 'row ' + sequence, turns: [] });
const page = (seq, roster = group(), hasEarlier = true) => ({ messages: seq.map(message), group: roster, hasEarlier });

const sessionDrafts = new WeakMap();

// Execute the actual async component methods against controllable host replies.
function controller(overrides = {}) {
  const methods = source.slice(source.indexOf('  aboutToAppear()'), source.indexOf('  @Builder')) +
    source.slice(source.indexOf('  private contacts()'), source.indexOf('  @Builder', source.indexOf('  private back()')));
  const js = ts.transpileModule('class Page { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { createUnconfirmed, ClosedGroupThreadsStore, ...presentation, ...room, BotGroupPrompts, InitialGroup, ConnectionState, RpcError, matchesGroupPost,
    uploadPickedChatAttachment: (rpc, sessionId) => rpc.upload(sessionId),
    sessionDrafts, watchHomePins: () => () => {}, setInterval: () => -1, clearInterval() {}, SheetSize: { LARGE: 1 },
    $r: id => id, localized: id => id, friendlyError: (_error, fallback) => fallback };
  const Page = Function(...Object.keys(deps), js + ';return Page')(...Object.values(deps));
  return Object.assign(new Page(), {
    active: true, hostId: 'host', boundHost: 'host', connection: 1, request: 0, editRequest: 0, rosterRequest: 0, preview: 0,
    workFeed: new room.GroupWorkFeed(), closedIds: [], roomGeneration: 1, alive: true, online: true, initialGroup: new InitialGroup(), group: group(),
    messages: [], bots, botsReady: true, roomReady: true, thread: '', busy: false, drafts: new Map(), revisions: new Map(),
    draft: '', attachments: [], capabilities: [], deferred: [], statusRequest: 0, sheetBatch: 0,
    getUIContext: () => ({}), sheetTitle: () => '', onSelection() {}, ...overrides
  });
}

test('direct read bypasses list, consumes the exact target once and returns directly', async () => {
  const calls = [];
  const c = controller({ group: undefined, entryMode: 'room', initialGroupId: 'g', directId: 'g',
    rpc: () => ({ read: async (id, thread) => { calls.push([id, thread]); return page([1]); } }),
    onSelection: id => calls.push(id), onBack: () => calls.push('back') });
  await c.load();
  assert.equal(c.initialGroup.take([group()], 'g'), undefined);
  assert.equal(c.group.id, 'g');
  c.back();
  assert.deepEqual(calls, [['g', undefined], 'g', 'back']);
  const create = controller({ group: undefined, entryMode: 'create', editorOpen: true, onBack: c.onBack });
  create.back();
  assert.equal(create.editorOpen, false);
  create.back();
  assert.equal(calls.length, 3);
  create.editorDismissed();
  create.editorDismissed();
  create.back();
  assert.equal(calls.at(-1), 'back');
  assert.equal(calls.length, 4);
});

test('create waits for the sheet host and reads the roster once in either connection order', async () => {
  const appear = source.slice(source.indexOf('  aboutToAppear()'), source.indexOf('  aboutToDisappear()'));
  assert.doesNotMatch(appear, /beginEdit\(|editorOpen\s*=\s*true/);
  assert.match(source, /\.onAppear\(\(\) => this\.editorHostReady\(\)\)\s*\.bindSheet\(\$\$this\.editorOpen,[^]*?onWillDismiss: .*this\.cancelEdit\(action\),\s*onDisappear: .*this\.editorDismissed\(\)/);
  assert.match(source, /this\.createPending = false;\s*this\.beginEdit\(\);/);
  for (const connectedFirst of [false, true]) {
    const reads = [], exits = [];
    let connected = connectedFirst, sync;
    const service = {
      observeHosts(cb) { sync = cb; sync(); return () => {}; },
      getHostSnapshot: () => ({ profile: { name: 'Host' }, connectionEpoch: 3,
        state: connected ? ConnectionState.Connected : ConnectionState.Idle }),
      rpcFor: () => ({
        listBots: async () => { reads.push('bots'); return { bots }; },
        status: async () => { reads.push('status'); return { capabilities: [] }; },
        groups: { list: async () => { reads.push('groups'); return []; }, save: async () => reads.push('write') }
      })
    };
    const c = controller({ service, group: undefined, online: false, entryMode: 'create', editorOpen: false,
      botsReady: false, initialGroupId: '', restoredGroup: page([1]), onBack: () => exits.push('back') });
    c.aboutToAppear();
    c.refresh();
    await c.load();
    assert.equal(c.createPending, true);
    assert.equal(c.editorOpen, false);
    assert.deepEqual(reads, connectedFirst ? ['status'] : []);
    c.editorHostReady();
    assert.equal(c.editorOpen, true);
    assert.equal(c.createPending, false);
    assert.equal(c.online, connectedFirst);
    c.editName = 'preserve';
    c.editorHostReady();
    c.beginEdit();
    connected = true;
    sync();
    sync();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(c.editName, 'preserve');
    assert.equal(c.botsReady, true);
    assert.deepEqual([...reads].sort(), ['bots', 'status']);
    const action = { dismiss() { exits.push('dismiss'); } };
    c.busy = true;
    c.cancelEdit(action);
    assert.deepEqual(exits, []);
    c.busy = false;
    c.cancelEdit(action);
    c.cancelEdit(action);
    c.back();
    assert.deepEqual(exits, ['dismiss']);
    c.editorDismissed();
    c.editorDismissed();
    c.editorHostReady();
    c.back();
    assert.deepEqual(exits, ['dismiss', 'back']);
    assert.equal(c.editorOpen, false);
    assert.deepEqual([...reads].sort(), ['bots', 'status']);
    c.aboutToDisappear();
  }
});

test('late editor mounts cannot consume a stale host, room or torn down create route', () => {
  for (const invalid of [{ hostId: 'other' }, { group: group() }, { directId: 'other' }, { exiting: true },
    { alive: false }, { routeInvalidated: true }]) {
    const c = controller({ group: undefined, createPending: true, editorOpen: false, ...invalid });
    c.editorHostReady();
    assert.equal(c.editorOpen, false);
  }
  const restored = controller({ entryMode: 'create', group: undefined, initialGroupId: 'saved',
    editorOpen: false, service: { observeHosts() { return () => {}; } } });
  restored.aboutToAppear();
  restored.editorHostReady();
  assert.equal(restored.directId, 'saved');
  assert.equal(restored.entryMode, 'room');
  assert.equal(restored.editorOpen, false);
  restored.aboutToDisappear();
});

test('an invalid direct route falls back to the list without looping into a namesake', async () => {
  const c = controller({ group: undefined, entryMode: 'room', initialGroupId: 'g', directId: 'g',
    rpc: () => ({ read: async () => { throw new RpcError('not_found', 'deleted'); }, list: async () => [group('g2')] }) });
  await c.load();
  assert.equal(c.group, undefined);
  assert.equal(c.listed, true);
  assert.deepEqual(c.groups.map(row => row.id), ['g2']);
});

test('editor validates resolved ids, suggestions and unchanged membership irrespective of checkbox order', () => {
  const { groupEditIssue, groupNameSuggestion, toggleGroupMember } = presentation;
  assert.equal(groupEditIssue('g', ['b', 'a'], bots, group()), 'unchanged');
  assert.equal(groupEditIssue('g', ['a'], bots, group()), '');
  assert.equal(groupEditIssue('g', ['a'], bots), 'minimum');
  assert.equal(groupEditIssue('g', ['a', 'b'], bots), '');
  assert.equal(groupEditIssue('changed', ['a'], bots.slice(0, 1), group()), 'identity');
  assert.equal(groupEditIssue('changed', ['a'], [bots[0], ...bots], group()), 'identity');
  assert.equal(groupNameSuggestion('', ['c', 'a'], bots, [], names => names.join(' & ')), 'C & A');
  assert.deepEqual(toggleGroupMember(['b', 'c'], 'a', group().members), ['a', 'b', 'c']);
  assert.equal(toggleGroupMember(Array(32).fill('a'), 'b', []).length, 32);
  assert.equal(groupEditIssue('g', [], bots, { ...group(), remoteMembers: [{ botId: 'a' }] }), 'minimum');
});

test('revision conflict keeps draft, fetches authoritative roster and requires explicit review before another write', async () => {
  const writes = [], changes = [];
  const remote = { botId: 'a', name: 'remote', environmentId: 'peer' };
  const latest = { ...group('g', 2, ['c']), remoteMembers: [remote] };
  const groups = { list: async () => [latest], save: async (name, ids, base) => {
    writes.push([name, ids, base.revision]);
    if (base.revision === 1) throw new RpcError('conflict', 'stale');
    return { ...latest, name, revision: 3 };
  } };
  const c = controller({ editorOpen: true, editing: group(), members: ['b'], editName: 'my draft',
    service: { rpcFor: () => ({ groups, listBots: async () => ({ bots }) }) }, load() {},
    onGroupChanged: (...args) => changes.push(args) });
  await c.save();
  assert.equal(c.editing.remoteMembers[0], remote);
  assert.equal(c.review, true);
  assert.equal(c.editorOpen, true);
  assert.equal(c.editName, 'my draft');
  assert.deepEqual(c.members, ['b']);
  await c.save();
  assert.equal(writes.length, 1);
  c.review = false;
  await c.save();
  assert.deepEqual(writes, [['my draft', ['b'], 1], ['my draft', ['b'], 2]]);
  assert.deepEqual(changes, [['host', 'g']]);
  assert.equal(c.editorOpen, false);
  assert.equal(c.group.revision, 3);
});

test('creating once enters the returned room and notifies only the selected host', async () => {
  const events = [];
  const c = controller({ entryMode: 'create', group: undefined, editorOpen: true, members: ['a', 'b'], editName: 'New',
    rpc: () => ({ createResult: async () => ({ status: 'confirmed', value: group('created') }) }), load() {},
    onGroupChanged: (...args) => events.push(args), onBack: () => events.push('back') });
  await Promise.all([c.save(), c.save()]);
  assert.equal(c.group.id, 'created');
  assert.equal(c.entryMode, 'room');
  c.editorDismissed();
  c.editorHostReady();
  assert.equal(c.editorOpen, false);
  c.back();
  assert.deepEqual(events, [['host', 'created'], 'back']);
});

test('host, group and thread have independent text, attachments, contact and held post', () => {
  const post = { messageId: 'held' };
  const c = controller({ draft: 'main', attachments: [{ uri: 'x' }], contact: { key: 'contact' }, held: post, load() {} });
  const old = c.roomCurrent();
  c.pick(group(), 'side');
  assert.equal(c.draft, '');
  assert.equal(c.held, undefined);
  c.draft = 'side';
  c.pick(group('other'));
  assert.equal(c.draft, '');
  c.pick(group());
  c.roomReady = true;
  assert.equal(old(), false);
  assert.equal(c.held, post);
  assert.equal(c.attachments[0].uri, 'x');
  assert.equal(c.contact.key, 'contact');
  assert.equal(c.draft, 'main');
  c.hostId = 'second';
  c.syncHost = () => {};
  c.hostChanged();
  c.pick(group());
  assert.equal(c.held, undefined);
  assert.equal(c.draft, '');
  c.hostId = 'host';
  c.hostChanged();
  c.pick(group(), 'side');
  assert.equal(c.draft, 'side');
});

test('a superseded catalog read cannot unlock a new editor before group review', async () => {
  const roster = Promise.withResolvers();
  const listing = Promise.withResolvers();
  let reads = 0;
  const c = controller({ service: { rpcFor: () => ({
    listBots: () => ++reads === 1 ? roster.promise : Promise.resolve({ bots }),
    groups: { list: () => listing.promise }
  }) } });
  const old = c.loadBots();
  c.beginEdit(group());
  roster.resolve({ bots: [bots[2]] });
  await old;
  assert.equal(c.botsReady, false);
  listing.resolve([group('g', 2)]);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(c.botsReady, true);
  assert.equal(c.review, true);
  assert.deepEqual(c.bots, bots);
});

test('checks only release an unconfirmed post when an owner row carries the original id', async () => {
  const result = page([1]);
  result.messages[0].author.kind = 'bot';
  const c = controller({ draft: 'original', held: { messageId: 'm1', groupId: 'g', text: 'row 1' }, rpc: () => ({ read: async () => result }) });
  await c.load();
  assert.equal(c.draft, 'original');
  result.messages = [message(1)];
  await c.load();
  assert.equal(c.draft, '');
  assert.equal(c.held, undefined);
});

test('draft limits guard the combined upload and final text before any send', async () => {
  const caps = ['bots.group-attachments.v1', 'agent-session.attachments.phone.v1'];
  const item = { image: true };
  const path = '/agent-session-attachments/11111111-1111-4111-8111-111111111111/photo.png';
  const upload = items => room.uploadGroupAttachments({}, group(), caps, items, () => true,
    async () => ({ path, byteLength: 32 * 1024 * 1024 }));
  assert.equal(room.MAX_GROUP_DRAFT_ATTACHMENTS, 20);
  assert.equal((await upload([item, item])).images.length, 2);
  await assert.rejects(upload([item, item, item]), { code: 'group_images_too_large' });
  await assert.rejects(upload(Array(21).fill(item)), { code: 'group_attachments_unavailable' });
  let sends = 0;
  const c = controller({ draft: 'x'.repeat(100001), load() {}, service: { rpcFor: () => ({ groups: {
    send: async () => sends++, preparePost: () => ({ text: 'x'.repeat(100001) })
  } }) } });
  await c.send();
  assert.equal(c.problem, 'app.string.bg_too_long');
  c.draft = 'valid';
  await c.send();
  assert.equal(c.problem, 'app.string.bg_attach_too_long');
  assert.equal(sends, 0);
});

test('a late history reply or stale rejection never clears a new room or connection', async () => {
  const delayed = Promise.withResolvers();
  const c = controller({ messages: [message(2)], rpc: () => ({ read: () => delayed.promise }) });
  const read = c.load(true);
  c.load = () => {};
  c.pick(group('new'));
  delayed.resolve(page([1]));
  await read;
  assert.equal(c.group.id, 'new');
  assert.deepEqual(c.messages, []);
  const pending = Promise.withResolvers();
  c.roomReady = true;
  c.held = { messageId: 'old' };
  c.service = { rpcFor: () => ({ groups: { send: () => pending.promise } }) };
  const sending = c.send();
  c.connection++;
  c.held = { messageId: 'different' };
  pending.reject(new RpcError('conflict', 'old'));
  await sending;
  assert.equal(c.held.messageId, 'different');
  assert.equal(c.busy, true);
});

test('lost receipts lock the exact post until confirmed, with no second prepare or upload', async () => {
  const attempts = [];
  let prepared = 0;
  const groups = {
    preparePost: (g, threadId, text) => ({ groupId: g.id, threadId, text, messageId: 'id-' + ++prepared }),
    send: async post => {
      attempts.push(post);
      if (attempts.length === 1) throw new RpcError('disconnected', 'lost');
      if (attempts.length === 2) throw new RpcError('permission_denied', 'retry refused');
      return true;
    }
  };
  const c = controller({ draft: 'original', service: { rpcFor: () => ({ groups }) }, load() {} });
  await c.send();
  assert.equal(c.composerReady(), false);
  assert.equal(c.draft, 'original');
  assert.equal(c.held, attempts[0]);
  await c.send();
  assert.equal(c.held, attempts[0]);
  assert.equal(c.draft, 'original');
  await c.send();
  assert.deepEqual(attempts.map(post => post.messageId), ['id-1', 'id-1', 'id-1']);
  assert.equal(attempts[0], attempts[1]);
  assert.equal(attempts[0], attempts[2]);
  assert.equal(prepared, 1);
  assert.equal(c.held, undefined);
  assert.equal(c.draft, '');
});

test('window retains only matching overlaps and rebuilds on membership, session, gap or earlier boundary changes', () => {
  const merge = (next, before) => presentation.mergeGroupWindow(group(), [3, 4, 5].map(message), true, next, before);
  const seq = result => result.messages.map(row => row.sequence);
  assert.deepEqual(seq(merge(page([6, 4, 5]))), [3, 4, 5, 6]);
  assert.deepEqual(seq(merge(page([6, 7]))), [3, 4, 5, 6, 7]);
  assert.deepEqual(seq(merge(page([8, 9]))), [8, 9]);
  assert.deepEqual(seq(merge(page([4, 5], group('g', 2, ['a'])))), [4, 5]);
  const different = group();
  different.members[1].sessionId = 'replaced';
  assert.deepEqual(seq(merge(page([5, 6], different))), [5, 6]);
  assert.deepEqual(seq(merge(page([5, 6], { ...group(), remoteMembers: [{ botId: 'c' }] }))), [5, 6]);
  assert.deepEqual(seq(merge(page([4, 5], group(), false))), [4, 5]);
  const earlier = merge(page([2, 1], group(), false), 3);
  assert.deepEqual(seq(earlier), [1, 2, 3, 4, 5]);
  assert.equal(earlier.hasEarlier, false);
  assert.deepEqual(seq(merge(page([1]), 3)), [1, 3, 4, 5]);
  assert.equal(merge(page([1, 3]), 3).reload, true);
  assert.equal(merge(page([]), 3).reload, true);
  assert.equal(merge({ ...page([1]), messages: [{ ...message(1), id: 'm5' }] }, 3).reload, true);
  assert.equal(merge(page([2]), 4).reload, true);
  assert.equal(merge(page([2], different), 3).reload, true);
});

test('same-id edits notify an existing observable row and unchanged polls leave it alone', () => {
  const data = new KeyedDataSource(row => row.id, presentation.sameGroupMessage);
  const first = { ...message(1), turns: [{ botName: 'A' }] };
  data.replace([first]);
  const row = data.getData(0);
  data.replace([structuredClone(first)]);
  assert.equal(data.getData(0).value, first);
  for (const edit of [{ text: 'edited' }, { turns: [{ botName: 'A', revoked: true }] },
    { images: [{ path: 'p', name: 'image' }] }, { remoteAsks: [{ state: 'unknown' }] }]) {
    const next = { ...data.getData(0).value, ...edit };
    data.replace([next]);
    assert.equal(data.getData(0), row);
    assert.equal(row.value, next);
  }
});

test('topics pin the main room and disambiguate duplicate and untitled rows, faces reuse strip geometry', () => {
  const topics = presentation.topicChoices({ ...group(), threads: [
    { id: 't1', title: 'Main' }, { id: 't2' }, { id: 't3' }
  ] }, 'Main', 'New');
  assert.deepEqual(topics.map(topic => topic.id), ['', 't1', 't2', 't3']);
  assert.deepEqual(topics.map(topic => topic.suffix), ['', '#1', '#2', '#3']);
  assert.deepEqual([1, 2, 3, 4].map(n => groupFaces(Array(n).fill(bots[0])).length), [1, 2, 3, 3]);
  assert.equal(groupFaces(Array(7).fill(bots[0]))[2].extra, 5);
  assert.match(ui('BotGroupFaces'), /groupFaces\(this\.members\)[\s\S]*face\.size \+ 2 \* face\.outline/);
  assert.match(editor, /this\.header\(\)[\s\S]*Scroll\(\)[\s\S]*faceSize: 96/);
  assert.match(source, /faceSize: 24[\s\S]*bot_working_count[\s\S]*this\.memberCount\(this\.group\)/);
});

test('quiet offline failure retains history, disables writes and recovers without a blank room', async () => {
  let failed = true;
  const c = controller({ messages: [message(2)], draft: 'test', rpc: () => ({
    read: async () => { if (failed) throw new Error('offline'); return page([2, 3]); }
  }) });
  await c.load(false, true);
  assert.equal(c.messages.length, 1);
  assert.equal(c.canSend(), false);
  assert.ok(c.syncProblem);
  failed = false;
  await c.load(false, true);
  assert.equal(c.syncProblem, '');
  assert.equal(c.messages.length, 2);
  assert.equal(c.canSend(), true);
});

test('room surfaces keep author identity, manual image reads, approval and follow-tail controls', () => {
  assert.match(transcript, /author\.kind === 'owner'[\s\S]*FlexAlign\.End/);
  assert.doesNotMatch(transcript, /author\.name \|\| localized\(\$r\('app\.string\.bg_me|\.readImage\(/);
  assert.match(transcript, /groupRemoteReplyText\(/);
  assert.match(transcript, /this\.preview\(image\)/);
  assert.match(transcript, /maintainVisibleContentPosition\(true\)/);
  assert.match(transcript, /this\.tail\.userScroll\(\)/);
  assert.match(transcript, /this\.tail\.scrollStopped\(this\.scroller\.isAtEnd\(\) \|\| near\)/);
  assert.match(transcript, /getItemRect\(first\)\.y[\s\S]*scrollToIndex\(target[\s\S]*LengthMetrics\.vp\(-top\)/);
  assert.match(transcript, /row: DataRow<GroupMessage>\) => row\.key/);
  assert.doesNotMatch(source + transcript, /JSON\.stringify\(message\.(turns|images|remoteAsks)\)|keyboardHeight|bottomInset/);
  assert.match(source, /new BotGroupPrompts\([\s\S]*sync\(this\.group\.members\)/);
  assert.match(source, /showAlertDialog\([\s\S]*bg_delete_all[\s\S]*rpc\(\)\.remove\(group\.id\)/);
  assert.match(source, /bg_stop_room[\s\S]*this\.stop\(\)/);
  assert.match(source, /LoadingSkeleton\(\{ chat: true/);
  assert.match(source, /this\.listed && this\.online && !this\.syncProblem/);
  assert.doesNotMatch(source + transcript + editor, /replyMode|turnRows|closeThread|remoteBots/);
});

// A2 consumes this JSON array when merging the two resource catalogs.
const groupResources = [
  {"key":"bg_attachment","zh":"附件","en":"Attachment","placeholders":[]},
  {"key":"bg_check","zh":"核对","en":"Check","placeholders":[]},
  {"key":"bg_conflict","zh":"电脑上的群聊已更新。请核对以下最新群名和名单，再决定是否保存草稿。","en":"The group changed on the computer. Review the latest name and members before saving your draft.","placeholders":[]},
  {"key":"bg_create","zh":"创建","en":"Create","placeholders":[]},
  {"key":"bg_create_limit","zh":"新建请选择 2–32 个本机 Bot。","en":"Choose 2–32 local Bots to create a group.","placeholders":[]},
  {"key":"bg_delete_all","zh":"删除整个群组","en":"Delete entire group","placeholders":[]},
  {"key":"bg_delivery_failed","zh":"发送失败","en":"Delivery failed","placeholders":[]},
  {"key":"bg_delivery_unknown","zh":"送达待确认","en":"Delivery unconfirmed","placeholders":[]},
  {"key":"bg_edit_limit","zh":"请保留 1–32 个本机 Bot。","en":"Keep 1–32 local Bots.","placeholders":[]},
  {"key":"bg_first_message","zh":"还没有消息，发一句话开始群聊吧。","en":"No messages yet. Send the first message.","placeholders":[]},
  {"key":"bg_identity","zh":"部分本机成员无法识别，请核对电脑上的名单。","en":"Some local members could not be identified. Check the roster on the computer.","placeholders":[]},
  {"key":"bg_invalid_name","zh":"请输入群名，最多 64 个 UTF-16 码元，不能包含控制字符。","en":"Enter a name of up to 64 UTF-16 code units without control characters.","placeholders":[]},
  {"key":"bg_keep_pending","zh":"保留待核对消息，继续输入","en":"Keep pending and write another message","placeholders":[]},
  {"key":"bg_latest","zh":"查看新消息","en":"View new messages","placeholders":[]},
  {"key":"bg_local","zh":"本机 · %s","en":"Local · %s","placeholders":["%s"]},
  {"key":"bg_manage","zh":"管理成员","en":"Manage members","placeholders":[]},
  {"key":"bg_maximum","zh":"最多选择 32 个本机 Bot。","en":"You can select up to 32 local Bots.","placeholders":[]},
  {"key":"bg_member_count","zh":"成员 %s 人","en":"Members · %s","placeholders":["%s"]},
  {"key":"bg_new_thread","zh":"新线程","en":"New thread","placeholders":[]},
  {"key":"bg_no_reply","zh":"暂无回复","en":"No reply","placeholders":[]},
  {"key":"bg_offline","zh":"当前离线，无法同步群聊。","en":"Offline. Group chats cannot sync.","placeholders":[]},
  {"key":"bg_open_count","zh":"已打开 %s 个房间","en":"Open rooms · %s","placeholders":["%s"]},
  {"key":"bg_remote","zh":"远端 · %s","en":"Remote · %s","placeholders":["%s"]},
  {"key":"bg_remote_readonly","zh":"远端成员（只读）","en":"Remote members (read-only)","placeholders":[]},
  {"key":"bg_request","zh":"Bot 请求","en":"Bot request","placeholders":[]},
  {"key":"bg_reviewed","zh":"已核对，继续编辑","en":"Reviewed, continue editing","placeholders":[]},
  {"key":"bg_revoked","zh":"已撤回","en":"Revoked","placeholders":[]},
  {"key":"bg_stop_room","zh":"停止当前房间","en":"Stop current room","placeholders":[]},
  {"key":"bg_suggestion","zh":"采用建议名称「%s」","en":"Use suggested name “%s”","placeholders":["%s"]},
  {"key":"bg_topics","zh":"切换房间","en":"Switch rooms","placeholders":[]},
  {"key":"bg_unchanged","zh":"尚未修改群名或成员。","en":"No changes to the name or members.","placeholders":[]},
  {"key":"bg_unnamed","zh":"未命名 Bot","en":"Unnamed Bot","placeholders":[]},
  {"key":"bg_wait_reply","zh":"等待回复","en":"Waiting for a reply","placeholders":[]},
  {"key":"bg_wait_stopped","zh":"群聊已停止等待","en":"The group stopped waiting","placeholders":[]}
];

test('C-track resource contract covers every new key with the same ordered placeholders', () => {
  const refs = new Set([...(source + transcript + editor + ui('HomeBotList') + ui('BotGroupFaces'))
    .matchAll(/app\.string\.(bg_\w+)/g)].map(match => match[1]));
  const catalogs = ['base', 'en_US'].map(locale => new Map(JSON.parse(readFileSync(new URL(
    '../entry/src/main/resources/' + locale + '/element/string.json', import.meta.url), 'utf8'))
    .string.map(row => [row.name, row.value])));
  assert.equal(new Set(groupResources.map(row => row.key)).size, groupResources.length);
  for (const { key, zh, en, placeholders } of groupResources) {
    assert.ok(refs.delete(key), key);
    for (const value of [zh, en]) {
      assert.ok(value.trim());
      assert.deepEqual(value.match(/%[sd]/g) ?? [], placeholders, key);
    }
    if (catalogs.some(map => map.has(key))) {
      for (const map of catalogs) {
        assert.ok(map.has(key), key);
        assert.deepEqual(map.get(key).match(/%[sd]/g) ?? [], placeholders, key);
      }
    }
  }
  for (const key of refs) assert.ok(catalogs.every(map => map.has(key)), key);
});

test('same-id owner echo with a different file reference or image never clears the draft', async () => {
  const post = { messageId: 'm1', groupId: 'g', text: 'body\n@file', images: ['photo'] };
  let row = { ...message(1), text: post.text, images: [{ path: 'other' }] };
  const c = controller({ held: post, draft: 'body', attachments: [{ uri: 'attachment' }],
    rpc: () => ({ read: async () => ({ ...page([]), messages: [row] }) }) });
  await c.load();
  assert.equal(c.held, post);
  row = { ...row, text: 'body', images: [{ path: 'photo' }] };
  await c.load();
  assert.equal(c.held, post);
  assert.equal(c.attachments.length, 1);
  row = { ...row, text: post.text };
  await c.load();
  assert.equal(c.held, undefined);
  assert.deepEqual(c.attachments, []);
});

test('earlier pages cannot downgrade the revision, renew a failed write gate or discard rows separated by another thread', async () => {
  const latest = group('g', 5);
  let reads = 0;
  const c = controller({ group: latest, messages: [message(4), message(5)], hasEarlier: true, rpc: () => ({
    async read(_id, _thread, before) {
      reads++;
      if (before) return page([before - 1], group('g', 3));
      throw new Error('tail unavailable');
    }
  }) });
  await c.load(true);
  assert.equal(c.group, latest);
  assert.deepEqual(c.messages.map(row => row.sequence), [3, 4, 5]);
  await c.load();
  assert.equal(c.roomReady, false);
  await c.load(true);
  assert.equal(reads, 2);
  assert.equal(c.group.revision, 5);
  assert.equal(c.roomReady, false);
  assert.ok(c.syncProblem);
  c.rpc = () => ({ read: async () => page([5], group('g', 4)) });
  await c.load();
  assert.equal(c.group.revision, 5);
  assert.equal(c.roomReady, false);
  const merge = (current, incoming, before) =>
    presentation.mergeGroupWindow(latest, current.map(message), true, page(incoming, latest), before);
  // Sequence 2 belongs to a side thread. Preserve 1 through initial read, paging and tail refresh.
  for (const result of [merge([], [1, 3, 4, 5]), merge([4, 5], [1, 3], 4), merge([1, 3, 4], [4, 5])]) {
    assert.equal(result.reload, false);
    assert.deepEqual(result.messages.map(row => row.sequence), [1, 3, 4, 5]);
  }
  assert.deepEqual(merge([1], [2, 4, 5]).messages.map(row => row.sequence), [1, 2, 4, 5]);
  assert.deepEqual(merge([1, 3, 4], [3, 5]).messages.map(row => row.sequence), [3, 5]);
});

test('client session restores drafts on direct and restored entry, without another host or client seeing them', async () => {
  const service = { observeHosts: () => () => {} };
  const enter = async (options = {}) => {
    const c = controller({ service, group: undefined, initialGroupId: 'g', entryMode: 'room',
      rpc: () => ({ read: async () => page([2]) }), onBack() {}, ...options });
    c.aboutToAppear();
    await c.load();
    return c;
  };
  const original = await enter();
  original.draft = 'original';
  original.attachments = [{ uri: 'photo' }];
  original.contact = { key: 'member' };
  original.held = { groupId: 'g', messageId: 'id-1', text: 'original' };
  original.back();
  original.aboutToDisappear();
  const restored = await enter({ restoredGroup: page([2]) });
  assert.equal(restored.draft, 'original');
  assert.equal(restored.contact.key, 'member');
  assert.equal(restored.attachments[0].uri, 'photo');
  assert.equal(restored.held.messageId, 'id-1');
  restored.pick(group(), 'side');
  restored.draft = 'side';
  restored.aboutToDisappear();
  const direct = await enter();
  assert.equal(direct.held.messageId, 'id-1');
  direct.pick(group(), 'side');
  assert.equal(direct.draft, 'side');
  assert.equal(direct.held, undefined);
  assert.equal((await enter({ hostId: 'other' })).draft, '');
  assert.equal((await enter({ service: { ...service } })).draft, '');
});

test('exit is single-shot and immediately invalidates pending room, listing, catalog and status callbacks', async () => {
  for (const direct of [true, false]) {
    const wait = Promise.withResolvers();
    const events = [];
    const c = controller({ group: undefined, entryMode: direct ? 'room' : 'list', initialGroupId: 'g',
      directId: direct ? 'g' : '', bots: [], service: { rpcFor: () => ({
        listBots: async () => { await wait.promise; return { bots }; },
        status: async () => { await wait.promise; return { capabilities: ['late'] }; }
      }) }, rpc: () => ({ read: async () => { await wait.promise; return page([2]); },
        list: async () => { await wait.promise; return [group()]; } }),
      onSelection: id => events.push(id), onBack: () => events.push('exit') });
    const pending = [c.load(), c.loadBots(), c.loadCapabilities()];
    c.back();
    c.back();
    wait.resolve();
    await Promise.all(pending);
    assert.deepEqual(events, ['exit']);
    assert.deepEqual(c.bots, []);
    assert.deepEqual(c.capabilities, []);
    assert.equal(c.group, undefined);
    c.draft = 'late';
    assert.equal(c.canSend(), false);
  }
});

test('send-time catalog wins over a late listBots, status is fenced by both generation and room scope', async () => {
  const old = Promise.withResolvers();
  const oldStatus = Promise.withResolvers();
  let lists = 0;
  const fresh = [...bots, { id: 'new', name: 'New' }];
  const c = controller({ draft: 'hello', contact: room.groupContacts(group(), bots)[0], load() {},
    service: { rpcFor: () => ({ listBots: () => ++lists === 1 ? old.promise : Promise.resolve({ bots: fresh }),
      status: () => oldStatus.promise, groups: { preparePost: () => ({ text: 'hello' }), send: async () => true } }) } });
  const listing = c.loadBots();
  await c.send();
  old.resolve({ bots });
  await listing;
  assert.deepEqual(c.bots, fresh);
  const status = c.loadCapabilities();
  c.thread = 'other';
  oldStatus.resolve({ capabilities: ['stale'] });
  await status;
  assert.deepEqual(c.capabilities, []);
  const previous = Promise.withResolvers();
  let reads = 0;
  c.service = { rpcFor: () => ({ status: () => ++reads === 1 ? previous.promise : Promise.resolve({ capabilities: ['new'] }) }) };
  const late = c.loadCapabilities();
  await c.loadCapabilities();
  previous.resolve({ capabilities: ['stale'] });
  await late;
  assert.deepEqual(c.capabilities, ['new']);
});

test('unsupported attachments can be removed and pending uploads keep their original request apart from new text', async () => {
  const post = { messageId: 'held', groupId: 'g', text: 'original', images: ['uploaded'] };
  const calls = [];
  const c = controller({ draft: 'hello', attachments: [{ uri: 'file' }], load() {},
    rpc: () => ({ send: async request => { calls.push(request); return true; } }) });
  assert.equal(c.canSend(), false);
  c.removeAttachment('file');
  assert.equal(c.canSend(), true);
  c.held = post;
  c.attachments = [{ uri: 'photo' }];
  c.removeAttachment('photo');
  assert.equal(c.composerReady(), true);
  assert.equal(c.draft, '');
  assert.deepEqual(c.deferred, [post]);
  c.draft = 'new text';
  assert.equal(c.canSend(), true);
  await c.retryDeferred(post);
  assert.deepEqual(calls, []);
  c.capabilities = ['bots.group-attachments.v1', 'agent-session.attachments.phone.v1'];
  await c.retryDeferred(post);
  assert.deepEqual(calls, [post]);
  assert.deepEqual(c.deferred, []);
  assert.equal(c.draft, 'new text');
});

test('an old sheet dismissal cannot blank the next photo or invalidate its preview request', async () => {
  const c = controller({ capabilities: ['agent-session.attachments.phone.v1'],
    rpc: () => ({ readImage: async image => image.name }) });
  await c.previewImage({ name: 'first' });
  const old = c.sheetOptions(c.sheetBatch);
  await c.previewImage({ name: 'second' });
  const current = c.sheetOptions(c.sheetBatch);
  const preview = c.preview;
  old.onDisappear();
  assert.equal(c.imageSource, 'second');
  assert.equal(c.preview, preview);
  current.onDisappear();
  assert.equal(c.imageSource, '');
});

test('two to three members changes the keys for both existing face slots', () => {
  const expr = ui('BotGroupFaces').match(/\(face: StripFace, index: number\) => (JSON\.stringify\(\[[\s\S]*?\]\))/)[1];
  const key = Function('face', 'index', 'return ' + expr);
  const keys = members => groupFaces(members).map((face, index) => key.call({ members, faceSize: 40, hostId: 'host' }, face, index));
  const two = keys(bots.slice(0, 2));
  const three = keys(bots);
  for (let i = 0; i < 2; i++) assert.notEqual(two[i], three[i]);
});

test('membership mismatch invalidates approvals and uploads before the replacement tail returns', async () => {
  const tail = Promise.withResolvers();
  const a = group('g', 1, ['a']), b = group('g', 2, ['b']);
  const writes = [], reads = [];
  const card = { key: 'old', sessionId: 's-a' };
  let closed = 0;
  const c = controller({ group: a, messages: [message(3)], hasEarlier: true, prompts: [card], promptKey: card.key,
    promptFeed: { close() { closed++; }, respond() { writes.push('answer'); } },
    capabilities: ['bots.group-attachments.v1', 'agent-session.attachments.phone.v1'],
    draft: 'old draft', attachments: [{ uri: 'photo', image: true }],
    service: { rpcFor: () => ({ upload() { writes.push('upload'); }, listBots: async () => ({ bots }),
      status: async () => ({ capabilities: ['bots.group-attachments.v1', 'agent-session.attachments.phone.v1'] }) }) },
    rpc: () => ({ async read(_id, _thread, before) {
      reads.push(before);
      return before ? page([1], b) : tail.promise;
    }, stop() { writes.push('stop'); }, newThread() { writes.push('thread'); } }) });
  const old = c.roomCurrent();
  const loading = c.load(true);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(reads, [3, undefined]);
  assert.equal(old(), false);
  assert.equal(c.roomReady, false);
  assert.equal(closed, 1);
  assert.equal(c.promptKey, '');
  assert.deepEqual(c.prompts, []);
  const request = c.request;
  c.answer(card, 'ok');
  await c.send();
  await c.pickAttachments(true);
  c.stop();
  c.newThread();
  c.beginEdit(a);
  assert.equal(c.request, request);
  assert.deepEqual(writes, []);
  tail.resolve(page([4], b));
  await loading;
  assert.equal(c.group, b);
  assert.equal(c.roomReady, true);
  assert.equal(old(), false);
  assert.deepEqual(c.messages.map(row => row.sequence), [4]);
});

test('A to B to failed read to A never reuses an approval feed identity', async () => {
  const a = group('g', 1, ['a']), b = group('g', 2, ['b']);
  const item = { itemId: 'approval', sequence: 1, revision: 1, body: {
    kind: 'approval', options: [{ id: 'ok', label: 'OK' }], resolution: { state: 'pending' }
  } };
  const sent = [];
  let fence = 0, roster = a;
  const rpc = {
    async readChat({ sessionId }) {
      return { ok: true, page: { sessionId, fence: ++fence, epoch: 'e', items: [item],
        liveCursor: { epoch: 'e', sequence: 1 } } };
    },
    subscribeChat() { return { async unsubscribe() {} }; },
    async respondToPrompt(...args) {
      sent.push(args);
      return { ok: true, value: { itemId: item.itemId, revision: 2, resolution: { state: 'resolved' } } };
    }
  };
  const c = controller({ group: a, capabilities: ['agent-session.structured.v1'], service: { rpcFor: () => rpc },
    rpc: () => ({ async read() { if (!roster) throw Error('offline'); return page([], roster, false); } }) });
  await c.load();
  const old = c.prompts[0];
  roster = b;
  await c.load();
  assert.equal(c.prompts[0].botId, 'b');
  roster = undefined;
  await c.load();
  assert.deepEqual(c.prompts, []);
  roster = group('g', 3, ['a']);
  await c.load();
  assert.equal(c.prompts[0].botId, 'a');
  assert.notEqual(c.prompts[0].key, old.key);
  await assert.rejects(c.promptFeed.respond(old, 'ok'), { code: 'group_prompt_changed' });
  assert.deepEqual(sent, []);
  await c.promptFeed.respond(c.prompts[0], 'ok');
  assert.deepEqual(sent.map(args => args.slice(0, 2)), [['s-a', 3]]);
  c.closePrompts();
});

test('unconfirmed text can be parked after a conflict and retried unchanged independently of a fresh draft', async () => {
  const attempts = [];
  let next = 0, dialog;
  const groups = {
    preparePost: (g, threadId, text) => ({ groupId: g.id, threadId, text, messageId: 'id' + ++next, revision: g.revision }),
    async send(post) {
      attempts.push(post);
      if (attempts.length === 1) throw new Error('timeout');
      if (post.revision === 1) throw new RpcError('conflict', 'stale revision');
      return true;
    },
    async read() { return page([], group('g', 2), false); }
  };
  const c = controller({ draft: 'first', rpc: () => groups, service: { rpcFor: () => ({ groups }) },
    getUIContext: () => ({ showAlertDialog(options) { dialog = options; } }) });
  await c.send();
  assert.equal(c.group.revision, 2);
  const original = c.held;
  await c.send();
  assert.equal(c.held, original);
  c.deferHeld();
  assert.deepEqual(c.deferred, [original]);
  assert.equal(c.composerReady(), true);
  assert.equal(c.draft, '');
  c.draft = 'second';
  await c.retryDeferred(original);
  assert.equal(c.draft, 'second');
  assert.equal(c.canSend(), true);
  await c.send();
  assert.deepEqual(attempts.map(p => [p.messageId, p.revision, p.text]),
    [...Array(3).fill(['id1', 1, 'first']), ['id2', 2, 'second']]);
  assert.equal(c.draft, '');
  assert.deepEqual(c.deferred, [original]);
  c.confirmDiscard(original, 0);
  dialog.primaryButton.action();
  assert.deepEqual(c.deferred, [original]);
  dialog.secondaryButton.action();
  assert.deepEqual(c.deferred, []);
  assert.match(source, /bg_keep_pending[\s\S]*?\.onClick\(\(\) => this\.deferHeld\(\)\)/);
});

test('late exit of an overlapping room instance cannot overwrite or resurrect pending messages', async () => {
  const service = { observeHosts: () => () => {} };
  const enter = async () => {
    const c = controller({ service, entryMode: 'room', initialGroupId: 'g', restoredGroup: page([1]),
      rpc: () => ({ read: async () => page([1]) }) });
    c.aboutToAppear();
    await c.load();
    return c;
  };
  const older = await enter();
  older.draft = 'stale';
  older.held = { messageId: 'stale' };
  const latest = await enter();
  latest.draft = 'newer';
  latest.held = { messageId: 'current' };
  latest.deferred = [{ messageId: 'parked' }];
  latest.aboutToDisappear();
  older.aboutToDisappear();
  const restored = await enter();
  assert.equal(restored.draft, 'newer');
  assert.equal(restored.held.messageId, 'current');
  assert.equal(restored.deferred[0].messageId, 'parked');
  const sent = await enter();
  sent.clearDraft();
  sent.deferred = [];
  sent.aboutToDisappear();
  restored.aboutToDisappear();
  const empty = await enter();
  assert.equal(empty.draft, '');
  assert.equal(empty.held, undefined);
  assert.deepEqual(empty.deferred, []);
  empty.aboutToDisappear();
});

test('image decoder callbacks require both the preview generation and path, even when names repeat', async () => {
  const c = controller({ capabilities: ['agent-session.attachments.phone.v1'],
    rpc: () => ({ readImage: async image => image.path }) });
  const open = path => c.previewImage({ path, name: 'photo.png' });
  await open('p1');
  const stale = c.imageDecodeError(c.preview, c.imagePath);
  await open('p2');
  stale();
  c.imageDecodeError(c.preview, 'p1')();
  assert.equal(c.imageProblem, '');
  await open('p1');
  stale();
  assert.equal(c.imageProblem, '');
  c.imageDecodeError(c.preview, c.imagePath)();
  assert.equal(c.imageProblem, 'app.string.bg_image_failed');
  assert.match(source, /\.onError\(this\.imageDecodeError\(this\.preview, this\.imagePath\)\)/);
});

test('image-only pending posts show a distinct position, count and basename without host directories', () => {
  const c = controller();
  const post = { text: '', images: ['/host/private/cat.png', '/host/private/dog.png'] };
  const first = c.pendingSummary(post, 0);
  assert.match(first, /^#1 .*× 2 .*cat\.png$/);
  assert.doesNotMatch(first, /private/);
  assert.match(c.pendingSummary(post, 1), /^#2 /);
  assert.match(c.pendingSummary({ text: '', images: ['D:\\private\\dog.png'] }, 2), /^#3 .*× 1 .*dog\.png$/);
});

test('direct and restored takeovers inherit M1 before old exit and revoke all old writes', async () => {
  for (const restored of [false, true]) {
    const attempts = [], writes = [];
    let prepared = 0;
    const pending = Promise.withResolvers();
    const groups = {
      read: async () => page([], group(), false),
      preparePost: (g, threadId, text) => ({ groupId: g.id, revision: g.revision, threadId, text,
        messageId: 'M' + ++prepared }),
      async send(post) {
        attempts.push(post.messageId);
        if (attempts.length === 1) return pending.promise;
        return attempts.length > 2;
      },
      async stop() { writes.push('stop'); },
      async newThread() { writes.push('thread'); },
      async save() { writes.push('edit'); }
    };
    const service = { observeHosts: () => () => {}, rpcFor: () => ({ groups }) };
    const enter = async () => {
      const c = controller({ service, group: undefined, roomReady: false, entryMode: 'room', initialGroupId: 'g',
        restoredGroup: restored ? page([]) : undefined });
      c.aboutToAppear();
      await c.load();
      return c;
    };
    const old = await enter();
    old.draft = 'X';
    if (restored) old.saveDraft(old.hostId); // Previously cached as plain text.
    const active = old.roomCurrent();
    const sending = old.send();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(old.drafts.get(old.roomKey()).post.messageId, 'M1');
    pending.reject(new Error('timeout'));
    await sending;
    const next = await enter();
    assert.equal(next.draft, 'X');
    assert.equal(next.held.messageId, 'M1');
    assert.equal(active(), false);
    assert.equal(old.canSend(), false);
    await old.send();
    old.stop();
    old.newThread();
    old.promptFeed = { respond() { writes.push('approval'); }, close() {} };
    old.answer({}, 'ok');
    old.editorOpen = true;
    old.editing = group();
    old.editName = 'renamed';
    old.members = ['a'];
    await old.save();
    assert.deepEqual(writes, []);
    await next.send();
    assert.deepEqual(attempts, ['M1', 'M1']);
    next.deferHeld();
    const parked = await enter();
    assert.equal(parked.draft, '');
    assert.equal(parked.held, undefined);
    assert.deepEqual(parked.deferred.map(p => p.messageId), ['M1']);
    await next.retryDeferred(next.deferred[0]);
    assert.deepEqual(attempts, ['M1', 'M1']);
    await parked.retryDeferred(parked.deferred[0]);
    assert.deepEqual(attempts, ['M1', 'M1', 'M1']);
    assert.equal(prepared, 1);
    assert.equal(parked.drafts.has(parked.roomKey()), false);
    old.aboutToDisappear();
    next.aboutToDisappear();
    const empty = await enter();
    assert.equal(empty.held, undefined);
    assert.deepEqual(empty.deferred, []);
    parked.aboutToDisappear();
    empty.aboutToDisappear();
  }
});

test('earlier B revision 6 fences stale A revision 5 tails until a fresh read permits B approvals and uploads', async () => {
  const a = group('g', 5, ['a']), b = group('g', 6, ['b']);
  const retry = Promise.withResolvers();
  const reads = [], approvals = [], uploads = [];
  const capabilities = ['agent-session.structured.v1', 'bots.group-attachments.v1', 'agent-session.attachments.phone.v1'];
  let roster = a;
  const groups = {
    async read(_id, _thread, before) {
      reads.push(before);
      if (before) return page([1], b);
      if (reads.length === 3) return retry.promise;
      return page([4], roster);
    },
    preparePost: () => ({ text: 'photo', messageId: 'M1' }), send: async () => true
  };
  const rpc = { groups, listBots: async () => ({ bots }), status: async () => ({ capabilities }),
    async readChat({ sessionId }) { approvals.push(sessionId); return {}; },
    async upload(sessionId) {
      uploads.push(sessionId);
      return { path: '/agent-session-attachments/11111111-1111-4111-8111-111111111111/p.png', byteLength: 1 };
    }
  };
  const c = controller({ group: a, messages: [message(3)], hasEarlier: true, capabilities,
    draft: 'photo', attachments: [{ uri: 'photo', image: true }], service: { rpcFor: () => rpc } });
  const loading = c.load(true);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(reads, [3, undefined, undefined]);
  assert.equal(c.roomReady, false);
  assert.equal(c.promptFeed, undefined);
  await c.send();
  assert.deepEqual(uploads, []);
  retry.resolve(page([4], a));
  await loading;
  assert.equal(reads.length, 3);
  assert.equal(c.roomReady, false);
  assert.ok(c.syncProblem);
  assert.deepEqual(approvals, []);
  assert.equal(c.canSend(), false);
  roster = b;
  await c.load(false, true);
  assert.equal(c.roomReady, true);
  assert.equal(c.group.revision, 6);
  assert.deepEqual(approvals, ['s-b']);
  await c.send();
  assert.deepEqual(uploads, ['s-b']);
  c.closePrompts();
});

for (const staleFirst of [false, true]) {
  test('cancel after editor observes B6 ' + (staleFirst ? 'rejects A5 and rereads' : 'waits for the delayed B6 tail'), async () => {
    const a = group('g', 5, ['a']), b = group('g', 6, ['b']);
    const tail = Promise.withResolvers();
    const capabilities = ['agent-session.structured.v1', 'bots.group-attachments.v1', 'agent-session.attachments.phone.v1'];
    const uploads = [], approvals = [];
    let reads = 0, closed = 0;
    const groups = {
      list: async () => [b],
      async read() {
        reads++;
        return staleFirst && reads === 1 ? page([5], a) : tail.promise;
      },
      preparePost: () => ({ text: 'photo', messageId: 'M1' }), send: async () => true
    };
    const rpc = { groups, status: async () => ({ capabilities }), listBots: async () => ({ bots }),
      async readChat({ sessionId }) { approvals.push(sessionId); return {}; },
      async upload(sessionId) {
        uploads.push(sessionId);
        return { path: '/agent-session-attachments/11111111-1111-4111-8111-111111111111/p.png', byteLength: 1 };
      }
    };
    const old = { key: 'old', sessionId: 's-a' };
    const c = controller({ group: a, messages: [message(3)], capabilities, service: { rpcFor: () => rpc },
      prompts: [old], promptKey: old.key, promptFeed: { close() { closed++; }, respond() { approvals.push('s-a'); } },
      draft: 'photo', attachments: [{ uri: 'photo', image: true }], focusDraft() {} });
    c.observeRevision(5);
    c.beginEdit(a);
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(c.editing, b);
    assert.equal(c.revisions.get(c.roomKey()), 6);
    assert.equal(c.roomReady, false);
    assert.equal(closed, 1);
    assert.deepEqual(c.prompts, []);
    c.cancelEdit();
    c.editorDismissed();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(reads, staleFirst ? 2 : 1);
    assert.equal(c.roomReady, false);
    assert.equal(c.promptFeed, undefined);
    assert.deepEqual(c.messages.map(row => row.sequence), [3]);
    c.answer(old, 'ok');
    await c.send();
    assert.deepEqual(approvals, []);
    assert.deepEqual(uploads, []);
    tail.resolve(page([6], b));
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(c.roomReady, true);
    assert.equal(c.group, b);
    assert.deepEqual(approvals, ['s-b']);
    await c.send();
    assert.deepEqual(uploads, ['s-b']);
    c.closePrompts();
  });
}

test('membership reload automatically replaces invalidated status and Bot reads and rejects their late replies', async () => {
  const staleStatus = Promise.withResolvers(), staleBots = Promise.withResolvers();
  const a = group('g', 5, ['a']), b = group('g', 6, ['b']);
  const caps = ['bots.group-attachments.v1', 'agent-session.attachments.phone.v1'];
  let status = 0, list = 0;
  const rpc = {
    async status() { return ++status === 1 ? staleStatus.promise : { capabilities: caps }; },
    async listBots() { return ++list === 1 ? staleBots.promise : { bots: [bots[1]] }; },
    groups: { read: async (_id, _thread, before) => page([before ? 1 : 4], b) }
  };
  const c = controller({ group: a, messages: [message(3)], hasEarlier: true, service: { rpcFor: () => rpc },
    bots: [], botsReady: false, capabilities: [] });
  const first = Promise.all([c.loadCapabilities(), c.loadBots()]);
  await c.load(true);
  assert.deepEqual([status, list], [2, 2]);
  assert.equal(c.botsReady, true);
  assert.deepEqual(c.bots, [bots[1]]);
  assert.deepEqual(c.capabilities, caps);
  staleStatus.resolve({ capabilities: ['obsolete'] });
  staleBots.resolve({ bots: [bots[0]] });
  await first;
  await c.load(false, true);
  assert.deepEqual(c.bots, [bots[1]]);
  assert.deepEqual(c.capabilities, caps);
  assert.deepEqual([status, list], [2, 2]);
});

test('local thread close parks its draft and reopens it through the existing guarded picker', () => {
  const c = controller({ group: { ...group(), threads: [{ id: 'a' }, { id: 'b' }] },
    closedStore: new ClosedGroupThreadsStore({}), sheetOpen: true, sheet: 'topics',
    thread: 'a', draft: 'child draft', load() {} });
  c.setThreadClosed('', true);
  assert.equal(c.thread, 'a');
  c.setThreadClosed('a', true);
  assert.equal(c.thread, '');
  assert.deepEqual(c.closedIds, ['a']);
  assert.equal(c.draft, '');
  c.draft = 'main';
  c.sheetOpen = true;
  c.setThreadClosed('b', true);
  assert.deepEqual(c.closedIds, ['a', 'b']);
  c.busy = true;
  c.setThreadClosed('a', false);
  assert.equal(c.thread, '');
  c.busy = false;
  c.setThreadClosed('a', false);
  assert.equal(c.thread, 'a');
  assert.equal(c.draft, 'child draft');
  assert.deepEqual(c.closedIds, ['b']);
});

test('optional group purposes match by id, and a previous roster cannot replace a newer one', async () => {
  const pending = Promise.withResolvers();
  const c = controller({ editorOpen: true });
  const slow = c.loadPurposes({ readBotRoster: () => pending.promise }, 0, c.roomScope());
  c.rosterRequest++;
  await c.loadPurposes({ readBotRoster: async () => ({ bots: [{ id: 'b', specialty: ' Review ' }] }) },
    1, c.roomScope());
  pending.resolve({ bots: [{ id: 'b', specialty: 'stale' }] });
  await slow;
  assert.deepEqual(c.bots.map(bot => bot.purpose), [undefined, 'Review', undefined]);
});

test('group creation respects explicit refusal and never replays after an unknown answer', async () => {
  let calls = 0;
  const c = controller({ group: undefined, editorOpen: true, members: ['a', 'b'], editName: 'A',
    rpc: () => ({ createResult: async () => ({ status: ++calls === 1 ? 'refused' : 'unknown' }) }) });
  await c.save();
  assert.equal(c.editProblem, 'app.string.remembered_write_refused');
  await c.save();
  assert.equal(c.editProblem, 'app.string.remembered_write_unknown_roster');
  await c.save();
  assert.equal(calls, 2);
});

test('group creation keeps rejected drafts editable and blocks replay after a missing receipt', async () => {
  let calls = 0;
  const c = controller({ group: undefined, editorOpen: true, members: ['a', 'b'], editName: 'A',
    rpc: () => ({ createResult: async () => {
      if (++calls === 1) throw new RpcError('invalid_argument', 'refused', undefined, true);
      throw new RpcError('timeout', 'lost');
    } }) });
  await c.save();
  assert.ok(!c.createUnknown);
  c.editName = 'B';
  await c.save();
  assert.equal(c.createUnknown, true);
  await c.save();
  assert.equal(calls, 2);
  assert.equal(c.editName, 'B');
});

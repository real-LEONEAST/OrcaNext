import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { InitialGroup } from '../entry/src/main/ets/ui/models/HomeBotList.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';
import { groupFaces } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';
import * as presentation from '../entry/src/main/ets/ui/models/BotGroupPresentation.ets';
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

// Execute the actual async component methods against controllable host replies.
function controller(overrides = {}) {
  const methods = source.slice(source.indexOf('  private hostChanged()'), source.indexOf('  @Builder')) +
    source.slice(source.indexOf('  private contacts()'), source.indexOf('  @Builder', source.indexOf('  private back()')));
  const js = ts.transpileModule('class Page { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { ...presentation, ...room, InitialGroup, ConnectionState, RpcError,
    $r: id => id, localized: id => id, friendlyError: (_error, fallback) => fallback };
  const Page = Function(...Object.keys(deps), js + ';return Page')(...Object.values(deps));
  return Object.assign(new Page(), {
    hostId: 'host', boundHost: 'host', connection: 1, request: 0, editRequest: 0, rosterRequest: 0, preview: 0,
    roomGeneration: 1, alive: true, online: true, initialGroup: new InitialGroup(), group: group(),
    messages: [], bots, botsReady: true, roomReady: true, thread: '', busy: false, drafts: new Map(),
    draft: '', attachments: [], capabilities: [], onSelection() {}, ...overrides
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
  c.group = undefined;
  c.entryMode = 'create';
  c.editorOpen = true;
  c.back();
  assert.equal(c.editorOpen, false);
  assert.equal(calls.at(-1), 'back');
  assert.equal(calls.length, 4);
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
  assert.equal(groupNameSuggestion(['c', 'a'], bots), 'C · A');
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
    rpc: () => ({ save: async () => group('created') }), load() {},
    onGroupChanged: (...args) => events.push(args), onBack: () => events.push('back') });
  await Promise.all([c.save(), c.save()]);
  assert.equal(c.group.id, 'created');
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
  const c = controller({ draft: 'original', held: { messageId: 'm1' }, rpc: () => ({ read: async () => result }) });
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
    }
  };
  const c = controller({ draft: 'original', service: { rpcFor: () => ({ groups }) }, load() {} });
  await c.send();
  assert.equal(c.composerReady(), false);
  assert.equal(c.draft, 'original');
  assert.equal(c.held, attempts[0]);
  await c.send();
  assert.equal(attempts.length, 2);
  assert.equal(attempts[0], attempts[1]);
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
  assert.equal(merge(page([1]), 3).reload, true);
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
  assert.match(editor, /this\.header\(\)[\s\S]*Scroll\(\)[\s\S]*size: 96/);
  assert.match(source, /size: 32[\s\S]*this\.memberCount\(this\.group\)/);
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

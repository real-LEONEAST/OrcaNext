import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import test from 'node:test';
import { CHAT_STATUS_FEED } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { ClosedGroupThreadsStore } from '../entry/src/main/ets/storage/ClosedGroupThreadsStore.ets';
import { BOT_MASCOTS, botCreateInput, randomBotAvatar } from '../entry/src/main/ets/ui/models/BotCreateTargets.ets';
import { botAvatarAppearance } from '../entry/src/main/ets/ui/models/BotAvatar.ets';
import { groupEditIssue, groupNameSuggestion, groupPostTime, removesDefaultReplier, sameGroupMessage }
  from '../entry/src/main/ets/ui/models/BotGroupPresentation.ets';
import { GroupWorkFeed } from '../entry/src/main/ets/ui/models/BotGroupRoom.ets';

const main = new URL('../entry/src/main/', import.meta.url);
const ui = name => readFileSync(new URL('ets/ui/' + name + '.ets', main), 'utf8').replaceAll('\r', '');
const sheet = ui('BotCreateSheet'), editor = ui('BotGroupEditor'), faces = ui('BotGroupFaces');
const page = ui('BotGroupsPage'), posts = ui('BotGroupTranscript');
const bots = ['a', 'b', 'c'].map(id => ({ id, name: id.toUpperCase() }));
const group = { id: 'g', revision: 1, name: 'G', members: [
  { botId: 'a', sessionId: 's1' }, { botId: 'b', sessionId: 's2' }
] };

test('every shuffled mascot is a local preview and an allowed create identifier', () => {
  assert.ok(BOT_MASCOTS.length > 1);
  for (const avatar of BOT_MASCOTS) {
    const face = botAvatarAppearance({ id: 'draft', name: 'new', avatar }, '');
    assert.equal('mascot:' + face.mascot, avatar);
    assert.ok(existsSync(new URL('resources/rawfile/bot-avatars/' + face.mascot + '.webp', main)));
    assert.deepEqual(botCreateInput('new', 'pi', ['pi'], avatar, ''), { name: 'new', agent: 'pi', avatar });
    assert.notEqual(randomBotAvatar(avatar), avatar);
  }
  assert.equal(botCreateInput('new', 'pi', ['pi'], 'mascot:../fake', ''), undefined);
  assert.match(sheet, /width\(72\)\.height\(72\)\.borderRadius\(18\)/);
  assert.match(sheet, /maxLength\(64\).*defaultFocus.*EnterKeyType.Done[\s\S]*onSubmit\(\(\) => this.submit/);
  assert.match(sheet, /this.picture\(\)[\s\S]*GroupedCard[\s\S]*this.form\(\)/);
  assert.match(sheet, /TextInput\([\s\S]*TextArea\([\s\S]*this.computerRows\(\)[\s\S]*bot_mgmt_agent/);
  for (const form of [sheet, editor]) {
    assert.match(form, /LoadingProgress\(\)/);
    assert.match(form, /\.maxLength\(64\)/);
  }
});

test('suggestions require an empty draft and at least two members, stay ordered and UTF-16 safe', () => {
  const remote = [{ name: 'R', botId: 'a' }, { name: 'S', botId: 's' }];
  const format = names => names.length > 3 ? names.slice(0, 2).join(',') + ' +' + (names.length - 2) : names.join('&');
  const suggest = (name, ids, extra = []) => groupNameSuggestion(name, ids, bots, extra, format);
  assert.equal(suggest('', ['a']), '');
  assert.equal(suggest('typed', ['a', 'b']), '');
  assert.equal(suggest(' ', ['b', 'a']), 'B&A');
  assert.equal(suggest('', ['c'], remote), 'C&R&S');
  assert.equal(suggest('', ['b', 'c'], remote), 'B,C +2');
  assert.equal(suggest('', ['missing', 'a']), '');
  for (const n of [62, 63, 64]) {
    const value = groupNameSuggestion('', ['a', 'b'], bots, [], () => 'a'.repeat(n) + '🐳!');
    assert.ok(value.isWellFormed() && value.length <= 64);
    assert.equal(value, 'a'.repeat(n) + (n === 62 ? '🐳' : ''));
  }
  assert.equal(groupEditIssue('', ['a'], bots), 'minimum');
  assert.equal(groupEditIssue('', [], bots, group), 'minimum');
  assert.equal(groupEditIssue('', ['a'], bots, group), 'name');
  assert.equal(removesDefaultReplier({ ...group, replyMode: { kind: 'bot', botId: 'a' } }, ['b']), true);
  assert.equal(removesDefaultReplier({ ...group, replyMode: { kind: 'bot', botId: 'b' } }, ['b']), false);
  assert.equal(removesDefaultReplier(group, ['b']), false);
  assert.match(faces, /iconSize: 28[\s\S]*width\(68\)\.height\(68\)[\s\S]*BorderStyle.Dashed/);
  assert.match(faces, /reducedEffects[\s\S]*TransitionEffect.scale/);
  assert.match(editor, /sdkApiVersion >= 18[\s\S]*accessibilityRole\(AccessibilityRoleType.CHECKBOX\)/);
  assert.match(editor, /avatarSize: 32[\s\S]*attributeModifier\(this.memberRole\)\.accessibilityChecked/);
});

test('closed thread preferences survive reopening, isolate host/group and never close the main room', () => {
  const one = new ClosedGroupThreadsStore({});
  const two = new ClosedGroupThreadsStore({});
  one.setClosed('a:b', 'c', 't', true, assert.fail);
  two.setClosed('a:b', 'c', 't2', true, assert.fail);
  one.setClosed('a:b', 'c', '', true, assert.fail);
  assert.deepEqual(new ClosedGroupThreadsStore({}).read('a:b', 'c'), ['t', 't2']);
  assert.deepEqual(one.read('a', 'b:c'), []);
  assert.deepEqual(one.read('a:b', 'd'), []);
  assert.deepEqual(two.read('other', 'c'), []);
  two.setClosed('a:b', 'c', 't', false, assert.fail);
  assert.deepEqual(one.read('a:b', 'c'), ['t2']);
  assert.match(page, /if \(this.visibleTopics\(\).length > 1\) \{\s*this.topicBar/);
  assert.match(page, /private groupMenu\(\)[\s\S]*parity_bot_new_thread[\s\S]*this.newThread\(\)/);
  assert.match(posts, /this.threadTitle \|\| this.group.name/);
});

test('working counts require complete current session coverage and reset on room change or disconnect', () => {
  const feed = new GroupWorkFeed(), callbacks = [], counts = [];
  let removed = 0;
  const rpc = { observeChatStatus(id, callback) {
    callbacks.push(status => callback({ sessionId: id, status }));
    return () => removed++;
  } };
  const sync = (scope, caps = [CHAT_STATUS_FEED]) => feed.sync(rpc, group, caps, scope, n => counts.push(n));
  sync('main', []);
  assert.equal(callbacks.length, 0);
  sync('main');
  sync('main');
  assert.equal(callbacks.length, 2);
  callbacks[0]('working');
  assert.equal(counts.at(-1), undefined);
  callbacks[1]('done');
  assert.equal(counts.at(-1), 1);
  callbacks[0]('idle');
  assert.equal(counts.at(-1), 0);
  callbacks[1]('unknown');
  assert.equal(counts.at(-1), undefined);
  sync('child');
  assert.equal(removed, 2);
  callbacks[1]('working');
  assert.equal(counts.at(-1), undefined);
  callbacks[2]('working');
  callbacks[3]('working');
  assert.equal(counts.at(-1), 2);
  sync('child', []);
  assert.equal(removed, 4);
  callbacks[3]('done');
  assert.equal(counts.at(-1), undefined);
  assert.match(page, /if \(this.workingCount !== 0\)[\s\S]*bg_stop_room/);
});

test('post time is host supplied, local to the reader and invalidates a reused row', () => {
  const message = { id: 'm', text: 'message', author: { kind: 'owner' }, turns: [] };
  const timed = { ...message, createdAt: new Date(2026, 2, 4, 5, 9).getTime() };
  assert.equal(groupPostTime(message), '');
  assert.equal(groupPostTime({ ...message, createdAt: NaN }), '');
  assert.equal(groupPostTime(timed), '05:09');
  assert.equal(sameGroupMessage(message, timed), false);
  assert.match(posts, /author.kind === 'owner'[\s\S]*this.post\(\)[\s\S]*groupPostTime/);
});

// Keep the integrated catalogs aligned with the agreed copy.
const parityResources = [
  {"key":"parity_bot_runs_on","zh":"运行在 %s","en":"Runs on %s","placeholders":["%s"]},
  {"key":"parity_bot_shuffle","zh":"随机更换 Bot 头像","en":"Shuffle Bot avatar","placeholders":[]},
  {"key":"parity_bot_refused","zh":"未能创建 Bot，请检查表单后重试。","en":"Couldn’t create the Bot. Check the form and try again.","placeholders":[]},
  {"key":"parity_bot_pair","zh":"%s 和 %s","en":"%s & %s","placeholders":["%s","%s"]},
  {"key":"parity_bot_trio","zh":"%s、%s 和 %s","en":"%s, %s & %s","placeholders":["%s","%s","%s"]},
  {"key":"parity_bot_more","zh":"%s、%s 和另外 %d 位","en":"%s, %s & %d more","placeholders":["%s","%s","%d"]},
  {"key":"parity_bot_replier","zh":"移除默认回复者后，成员将仅在被 @ 时回复。","en":"Removing the default responder changes replies to Only when mentioned.","placeholders":[]},
  {"key":"parity_bot_group_unknown","zh":"创建结果未确认，请先返回并刷新群组列表核对。","en":"Group creation is unconfirmed. Go back and refresh the group list to check.","placeholders":[]},
  {"key":"parity_bot_new_thread","zh":"新建线程","en":"New thread","placeholders":[]},
  {"key":"parity_bot_close","zh":"关闭","en":"Close","placeholders":[]},
  {"key":"parity_bot_closed","zh":"已关闭的线程","en":"Closed threads","placeholders":[]},
  {"key":"parity_bot_reopen","zh":"重开","en":"Reopen","placeholders":[]},
  {"key":"parity_bot_thread_error","zh":"无法保存此设备上的线程显示偏好。","en":"Couldn’t save thread visibility on this device.","placeholders":[]}
];

test('parity resource handoff covers the UI exactly and preserves placeholder order', () => {
  const catalogs = ['base', 'en_US'].map(locale => new Map(JSON.parse(readFileSync(
    new URL('resources/' + locale + '/element/string.json', main), 'utf8')).string.map(row => [row.name, row.value])));
  const refs = new Set([...(page + posts + editor + faces + sheet).matchAll(/app\.string\.(parity_bot_\w+)/g)]
    .map(match => match[1]));
  for (const { key, zh, en, placeholders } of parityResources) {
    assert.ok(refs.delete(key), key);
    assert.deepEqual(catalogs.map(catalog => catalog.get(key)), [zh, en], key);
    for (const value of [zh, en]) assert.deepEqual(value.match(/%[sd]/g) ?? [], placeholders, key);
  }
  assert.equal(refs.size, 0, [...refs].join(', '));
});

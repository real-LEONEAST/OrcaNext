import assert from 'node:assert/strict';
import test from 'node:test';
import {
  botMentionProjection, botMentionRank, botMentionToken, chatMentionAt, editBotMentions, fileMentionLabel,
  rawMentionCaret, replaceChatMention, visibleBotMentions, visibleMentionCaret,
} from '../entry/src/main/ets/ui/models/ChatMentions.ets';

test('Bot references keep the desktop ID on the wire and show the Chinese name', () => {
  const token = botMentionToken('17a-uuid', String.raw`鸿蒙[开发]\总监`);
  assert.equal(token, String.raw`[Bot: 鸿蒙\[开发\]\\总监](bot:17a-uuid)`);
  assert.equal(visibleBotMentions(token), String.raw`@鸿蒙[开发]\总监`);
  assert.equal(visibleBotMentions('[Bot: 设计顾问](bot-chat:bot-id/chat-id@client:relay-id)'), '@设计顾问 › 对话');
  assert.equal(botMentionToken('invalid/id', '名称'), undefined);
  assert.equal(botMentionToken('id', '  '), undefined);
});

test('can complete an @ mention in a sentence without replacing what follows', () => {
  const text = '请 @鸿蒙开 看一下这个补丁';
  const caret = '请 @鸿蒙'.length;
  const mention = chatMentionAt(text, caret);
  assert.deepEqual(mention, { start: 2, end: 6, query: '鸿蒙' });
  const wire = botMentionToken('codex-id', '鸿蒙开发');
  const result = replaceChatMention(text, mention, wire);
  assert.equal(result.raw, '请 ' + wire + ' 看一下这个补丁');
  const view = botMentionProjection(result.raw);
  assert.equal(view.text, '请 @鸿蒙开发 看一下这个补丁');
  assert.equal(visibleMentionCaret(view, result.caret), '请 @鸿蒙开发 '.length);
  assert.equal(rawMentionCaret(view, '请 @鸿蒙'.length), ('请 ' + wire).length);
  assert.equal(chatMentionAt(result.raw, result.caret, ['鸿蒙开发']), undefined);
});

test('editing adjacent text keeps IDs; editing the name removes its old reference', () => {
  const a = botMentionToken('a1', '鸿蒙开发');
  const b = botMentionToken('b2', '设计顾问');
  const draft = a + ' 和 ' + b + ' 请查';
  assert.equal(editBotMentions(draft, '请 @鸿蒙开发 和 @设计顾问 请查').raw, '请 ' + draft);
  assert.equal(editBotMentions(draft, '@鸿蒙开发 以及 @设计顾问 请查').raw, a + ' 以及 ' + b + ' 请查');
  assert.equal(editBotMentions(draft, '@鸿蒙测试 和 @设计顾问 请查').raw, '@鸿蒙测试 和 ' + b + ' 请查');
  assert.equal(editBotMentions(draft, '@设计顾问 请查').raw, b + ' 请查');
  assert.equal(editBotMentions(a, '').raw, '');
});

test('suggestions accept full-width @, CJK, spaces in names and filename queries', () => {
  assert.equal(chatMentionAt('看一下，＠开发', '看一下，＠开发'.length)?.query, '开发');
  assert.equal(chatMentionAt('@Astra 开', 8, ['Astra 开发规划'])?.query, 'Astra 开');
  assert.equal(chatMentionAt('用 @build.yml 查', 14), undefined);
  assert.equal(chatMentionAt('test@orca.local', 15), undefined);
  assert.equal(chatMentionAt('@file\n下一行', 9), undefined);
  assert.equal(chatMentionAt('@src/main', -1), undefined);
  assert.equal(botMentionRank('Astra 开发规划', 'astra'), 1);
  assert.equal(botMentionRank('Astra 开发规划', '开发'), 2);
  assert.equal(botMentionRank('Astra 开发规划', 'Codex'), -1);
  assert.deepEqual(fileMentionLabel('entry/src/main/README.md'), { name: 'README.md', folder: 'entry/src/main' });
  assert.deepEqual(fileMentionLabel('README.md'), { name: 'README.md', folder: '' });
});

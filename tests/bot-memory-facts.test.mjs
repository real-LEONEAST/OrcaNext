import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { BotFactsToolsRpc, classifyBotFactsError, isMissingFileError } from '../entry/src/main/ets/rpc/BotFactsToolsRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import {
  analyzeBotMemory, botMemoryErrorText, canAddFact, canSaveFactEdit, countFactMatches, countTextMatches,
  factSourceDisplay, memoryLineCount, memoryProgress, normalizeFactText, parseMemoryFacts, shortFactPreview,
  verifyFactWrite, writeBlockText
} from '../entry/src/main/ets/ui/models/BotMemoryFacts.ets';

const KEY_LINE = '- 2026-12-01 喜欢蓝色 · from: 示例';

test('parses dated, sourced, bullet, star and plain fact lines while preserving rawLine and zero-based index', () => {
  const content = [
    '# Memory',
    '',
    '- 2026-12-01 喜欢蓝色 · from: 示例 <https://example.com/a?b=1>',
    '*  无来源的星号事实',
    '普通文本事实 · from: 甲 · from: 乙',
    '- **加粗**  折叠   空白',
    '- 2026-12-02',
    '- 没有日期 · from: 仅来源'
  ].join('\n');
  const facts = parseMemoryFacts(content);
  assert.equal(facts.length, 5);
  assert.deepEqual(facts[0], {
    rawLine: '- 2026-12-01 喜欢蓝色 · from: 示例 <https://example.com/a?b=1>',
    lineIndex: 2,
    date: '2026-12-01',
    text: '喜欢蓝色',
    source: '示例',
    normalized: '喜欢蓝色'
  });
  assert.equal(facts[1].rawLine, '*  无来源的星号事实');
  assert.equal(facts[1].text, '无来源的星号事实');
  assert.equal(facts[1].date, '');
  assert.equal(facts[1].source, '');
  assert.equal(facts[2].text, '普通文本事实 · from: 甲');
  assert.equal(facts[2].source, '乙');
  assert.equal(facts[3].text, '**加粗**  折叠   空白');
  assert.equal(facts[3].normalized, '加粗 折叠 空白');
  assert.equal(facts[4].text, '没有日期');
  assert.equal(facts[4].source, '仅来源');
  assert.equal(parseMemoryFacts('- 仅日期 2026-12-01').length, 1);
  assert.equal(parseMemoryFacts('- 2026-12-01')[0], undefined);
});

test('CRLF, fenced code, headings, tables, comments, template notes, rules and blanks are skipped', () => {
  const content = [
    '<!-- 模板说明',
    '- 注释里的事实不算',
    '-->',
    '> 模板说明',
    '## 标题',
    '| 列 | 值 |',
    '| --- | --- |',
    '---',
    '```md',
    '- 围栏中的事实不算',
    '```',
    '~~~',
    '* 波浪围栏中的事实也不算',
    '~~~',
    '',
    '- 2026-12-01 第一条',
    '- 第二条 · from: 来源',
    '  '
  ].join('\r\n');
  const facts = parseMemoryFacts(content);
  assert.deepEqual(facts.map(f => f.text), ['第一条', '第二条']);
  assert.equal(facts[0].rawLine, '- 2026-12-01 第一条');
  assert.equal(facts[0].lineIndex, 15);
  assert.equal(facts[1].lineIndex, 16);
  assert.equal(facts[1].source, '来源');
});

test('line count trims trailing whitespace, progress caps at 100 and counts physical lines', () => {
  assert.equal(memoryLineCount(''), 0);
  assert.equal(memoryLineCount('a\nb\n\n  \n'), 2);
  assert.equal(memoryLineCount('a\r\nb\r\n'), 2);
  assert.equal(memoryLineCount(Array(200).fill('x').join('\n')), 200);
  assert.equal(memoryProgress(0), 0);
  assert.equal(memoryProgress(100), 50);
  assert.equal(memoryProgress(200), 100);
  assert.equal(memoryProgress(400), 100);
  const analysis = analyzeBotMemory(KEY_LINE + '\n', false);
  assert.equal(analysis.lineCount, 1);
  assert.equal(analysis.facts.length, 1);
  assert.equal(analysis.truncated, false);
  assert.equal(analyzeBotMemory(KEY_LINE, true).truncated, true);
});

test('source formatting strips trailing links only and text normalization folds whitespace and markup', () => {
  assert.equal(factSourceDisplay('示例 <https://example.com/x>'), '示例');
  assert.equal(factSourceDisplay('<https://example.com/x>'), '');
  assert.equal(factSourceDisplay('示例 <https://example.com/x> 额外'), '示例 <https://example.com/x> 额外');
  assert.equal(normalizeFactText('**喜欢**  `蓝色`'), '喜欢 蓝色');
  assert.equal(normalizeFactText('[链接](https://example.com)'), '链接');
});

test('readFacts calls files.read on MEMORY.md and returns content, truncation and byte length', async () => {
  const calls = [];
  const session = {
    async call(method, params) {
      calls.push({ method, params });
      return { worktree: 'id:folder:folder-1', relativePath: 'MEMORY.md', content: KEY_LINE, truncated: true, byteLength: 128 };
    }
  };
  const rpc = new BotFactsToolsRpc(session);
  const doc = await rpc.readFacts('folder-1');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, 'files.read');
  assert.deepEqual(calls[0].params, { worktree: 'id:folder:folder-1', relativePath: 'MEMORY.md' });
  assert.deepEqual(doc, { content: KEY_LINE, truncated: true, byteLength: 128 });
  const prefixed = await rpc.readFacts('id:folder:already');
  assert.equal(calls[1].params.worktree, 'id:folder:already');
  assert.equal(prefixed.truncated, true);
  await assert.rejects(rpc.readFacts('   '), error => {
    assert.equal(error.code, 'invalid_argument');
    return true;
  });
  assert.equal(calls.length, 2);
});

test('readFacts treats only explicit missing-file errors as empty and rethrows other failures without replay', async () => {
  for (const error of [new RpcError('ENOENT', 'no such file'), new Error('ENOENT: missing MEMORY.md'),
    new RpcError('file_not_found', 'file not found')]) {
    let count = 0;
    const rpc = new BotFactsToolsRpc({ async call() { count++; throw error; } });
    assert.deepEqual(await rpc.readFacts('folder-1'), { content: '', truncated: false, missing: true });
    assert.equal(count, 1);
    assert.equal(isMissingFileError(error), true);
  }
  const denied = new RpcError('forbidden', 'secret path /home/alice');
  let deniedCalls = 0;
  const deniedRpc = new BotFactsToolsRpc({ async call() { deniedCalls++; throw denied; } });
  await assert.rejects(deniedRpc.readFacts('folder-1'), error => {
    assert.equal(error, denied);
    assert.equal(classifyBotFactsError(error), 'permission');
    assert.equal(botMemoryErrorText(error).includes('/home/alice'), false);
    return true;
  });
  assert.equal(deniedCalls, 1);
  const timeout = new RpcError('timeout', 'RPC request timed out. Delivery is unknown.');
  let timeoutCalls = 0;
  const timeoutRpc = new BotFactsToolsRpc({ async call() { timeoutCalls++; throw timeout; } });
  await assert.rejects(timeoutRpc.readFacts('folder-1'), error => {
    assert.equal(classifyBotFactsError(error), 'timeout');
    assert.match(botMemoryErrorText(error), /尚未确认/);
    return true;
  });
  assert.equal(timeoutCalls, 1);
});

test('addFact omits fact, reports alreadyInMemory and blocks blank text without calling the host', async () => {
  const calls = [];
  const session = {
    async call(method, params) {
      calls.push({ method, params });
      return { alreadyInMemory: true };
    }
  };
  const rpc = new BotFactsToolsRpc(session);
  assert.deepEqual(await rpc.addFact('bot-1', '喜欢蓝色'), { alreadyInMemory: true });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, 'bots.memory.edit');
  assert.deepEqual(calls[0].params, { botId: 'bot-1', text: '喜欢蓝色' });
  assert.equal(Object.prototype.hasOwnProperty.call(calls[0].params, 'fact'), false);
  await assert.rejects(rpc.addFact('bot-1', '   \n\t '), error => {
    assert.equal(classifyBotFactsError(error), 'no_fact');
    return true;
  });
  assert.equal(calls.length, 1);
  const fresh = new BotFactsToolsRpc({ async call() { return { alreadyInMemory: false }; } });
  assert.deepEqual(await fresh.addFact('bot-1', '新事实'), { alreadyInMemory: false });
  const empty = new BotFactsToolsRpc({ async call() { return {}; } });
  assert.deepEqual(await empty.addFact('bot-1', '新事实'), { alreadyInMemory: false });
  const bogus = new BotFactsToolsRpc({ async call() { return undefined; } });
  await assert.rejects(bogus.addFact('bot-1', '新事实'), error => {
    assert.equal(error.code, 'protocol');
    return true;
  });
});

test('editFact sends parsed body as fact, rejects empty old or blank new text and validates success', async () => {
  const calls = [];
  const session = {
    async call(method, params) {
      calls.push({ method, params });
      return {};
    }
  };
  const rpc = new BotFactsToolsRpc(session);
  await rpc.editFact('bot-1', '喜欢蓝色', '喜欢绿色');
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, 'bots.memory.edit');
  assert.deepEqual(calls[0].params, { botId: 'bot-1', text: '喜欢绿色', fact: '喜欢蓝色' });
  await assert.rejects(rpc.editFact('bot-1', '', '新正文'), error => {
    assert.equal(error.code, 'invalid_argument');
    return true;
  });
  await assert.rejects(rpc.editFact('bot-1', '旧正文', ' \n '), error => {
    assert.equal(classifyBotFactsError(error), 'no_fact');
    return true;
  });
  assert.equal(calls.length, 1);
  const broken = new BotFactsToolsRpc({ async call() { return undefined; } });
  await assert.rejects(broken.editFact('bot-1', '旧正文', '新正文'), error => {
    assert.equal(error.code, 'protocol');
    return true;
  });
});

test('forgetFact sends the original whole raw line and preserves forgot false', async () => {
  const calls = [];
  let reply = { forgot: true };
  const session = {
    async call(method, params) {
      calls.push({ method, params });
      return reply;
    }
  };
  const rpc = new BotFactsToolsRpc(session);
  const fact = parseMemoryFacts(KEY_LINE)[0];
  assert.deepEqual(await rpc.forgetFact('bot-1', fact.rawLine), { forgot: true });
  assert.equal(calls[0].method, 'bots.memory.forget');
  assert.deepEqual(calls[0].params, { botId: 'bot-1', fact: KEY_LINE });
  reply = { forgot: false };
  assert.deepEqual(await rpc.forgetFact('bot-1', fact.rawLine), { forgot: false });
  reply = {};
  assert.deepEqual(await rpc.forgetFact('bot-1', fact.rawLine), { forgot: false });
  await assert.rejects(rpc.forgetFact('bot-1', '  '), error => {
    assert.equal(error.code, 'invalid_argument');
    return true;
  });
  assert.equal(calls.length, 3);
});

test('fact write verification blocks missing, ambiguous, changed snapshots and truncated documents', () => {
  const target = parseMemoryFacts(KEY_LINE)[0];
  const before = { content: KEY_LINE, truncated: false };
  assert.equal(verifyFactWrite(before, target, before), 'ok');
  assert.equal(verifyFactWrite(before, target, { content: KEY_LINE + '\n- 其他事实', truncated: false }), 'stale');
  assert.equal(verifyFactWrite(before, target, {
    content: '- 2026-12-02 喜欢蓝色 · from: 示例', truncated: false
  }), 'stale');
  assert.equal(verifyFactWrite(before, target, { content: '- 完全不同的事实', truncated: false }), 'missing');
  assert.equal(verifyFactWrite(before, target, {
    content: '- **喜欢蓝色** · from: 别的来源\n- 喜欢蓝色',
    truncated: false
  }), 'ambiguous');
  assert.equal(verifyFactWrite({ content: KEY_LINE, truncated: true }, target, before), 'truncated');
  assert.equal(verifyFactWrite(before, target, { content: KEY_LINE, truncated: true }), 'truncated');
  assert.equal(verifyFactWrite(before, target, { content: '', truncated: false, missing: true }), 'missing');
  assert.equal(writeBlockText('missing').length > 0, true);
  assert.equal(writeBlockText('ok'), '');
});

test('equivalence matching counts duplicates and edit guards reject blank or unchanged text', () => {
  const content = '- 2026-12-01 喜欢蓝色 · from: 示例\n- **喜欢蓝色** · from: 其他';
  const facts = parseMemoryFacts(content);
  assert.equal(facts.length, 2);
  assert.equal(countFactMatches(facts, facts[0]), 2);
  assert.equal(countTextMatches(facts, '喜欢蓝色'), 2);
  assert.equal(countTextMatches(facts, '不存在'), 0);
  assert.equal(countTextMatches(facts, '   '), 0);
  assert.equal(canAddFact('   '), false);
  assert.equal(canAddFact(' 新事实 '), true);
  assert.equal(canSaveFactEdit('旧正文', '   '), false);
  assert.equal(canSaveFactEdit('旧正文', '旧正文'), false);
  assert.equal(canSaveFactEdit('旧正文', ' 旧正文 '), false);
  assert.equal(canSaveFactEdit('旧正文', '新正文'), true);
  assert.equal(canSaveFactEdit('', '新正文'), false);
  assert.equal(shortFactPreview('一二三四五六七八九十一二三四五六七八九十一二三四五六', 10), '一二三四五六七八九十…');
});

test('error classification separates legacy hosts, permissions, conflicts, missing facts, disconnects and timeouts', () => {
  for (const code of ['method_not_found', 'method_not_supported', 'unknown_method', 'capability_missing', 'unsupported']) {
    assert.equal(classifyBotFactsError(new RpcError(code, 'x')), 'legacy');
  }
  for (const code of ['forbidden', 'permission_denied']) {
    assert.equal(classifyBotFactsError(new RpcError(code, 'x')), 'permission');
  }
  assert.equal(classifyBotFactsError(new RpcError('invalid_argument', 'That memory changed meanwhile. Open it again to edit it.')), 'conflict');
  assert.equal(classifyBotFactsError(new RpcError('bot_memory_no_fact', 'x')), 'no_fact');
  assert.equal(classifyBotFactsError(new RpcError('invalid_argument', 'Missing text')), 'no_fact');
  assert.equal(classifyBotFactsError(new RpcError('disconnected', 'RPC connection is unavailable')), 'disconnected');
  assert.equal(classifyBotFactsError(new RpcError('connect', 'x')), 'disconnected');
  assert.equal(classifyBotFactsError(new RpcError('timeout', 'x')), 'timeout');
  assert.equal(classifyBotFactsError(new Error('连接失败')), 'other');
  for (const error of [
    new RpcError('method_not_found', 'x'), new RpcError('forbidden', 'x'),
    new RpcError('invalid_argument', 'That memory changed meanwhile.'), new RpcError('bot_memory_no_fact', 'x'),
    new RpcError('disconnected', 'x'), new RpcError('timeout', 'x'), new Error('secret token xyz')
  ]) {
    const text = botMemoryErrorText(error);
    assert.equal(text.includes('secret token xyz'), false);
    assert.ok(text.length > 0);
  }
});

test('facts pane keeps the agreed props, per-target request guards and never falls back to add when an edit target moves', () => {
  const source = readFileSync(new URL(
    '../entry/src/main/ets/ui/BotMemoryFactsPane.ets', import.meta.url), 'utf8');
  for (const needle of [
    '@Require @Prop rpc: BotFactsToolsRpc', '@Prop @Watch(\'onTargetChanged\') hostId: string = \'\'',
    '@Prop @Watch(\'onTargetChanged\') botId: string = \'\'', 'botName: string = \'\'',
    '@Prop @Watch(\'onTargetChanged\') epoch: number = 0', '@Prop @Watch(\'onlineChanged\') online: boolean = false',
    'locked: boolean = false', '@Prop @Watch(\'revisionChanged\') revision: number = 0',
    '@Prop @Watch(\'onTargetChanged\') folderWorkspaceId: string = \'\'',
    'onBack: () => void', 'beginWrite: () => boolean', 'endWrite: (changed: boolean) => void',
    'this.hostId === hostId && this.botId === botId', 'this.epoch === epoch',
    'verifyFactWrite(before, target, fresh)', 'forgetFact(botId, target.rawLine)', 'editFact(botId, this.editOriginal, nextText)',
    'beginWrite()', 'endWrite(', 'showAlertDialog', '从当前记忆移除，历史与其他文件可能仍保留', 'forgot',
    'botMemoryErrorText', 'this.truncated'
  ]) {
    assert.ok(source.includes(needle), needle);
  }
  const editStart = source.indexOf('private async saveEdit');
  const editEnd = source.indexOf('private askForget');
  assert.ok(editStart > 0 && editEnd > editStart);
  const editBody = source.slice(editStart, editEnd);
  assert.equal(editBody.includes('addFact'), false);
  assert.equal(source.includes('console.log'), false);
  assert.equal(source.includes('hilog'), false);
});

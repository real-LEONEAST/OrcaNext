import assert from 'node:assert/strict';
import test from 'node:test';
import { BOTS_TIDY_UP_TIME, botMethodUnavailable } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { identityPatch, tidyPatch, upkeepError } from '../entry/src/main/ets/ui/models/BotUpkeep.ets';

const botId = 'bot-a';
const tidyUp = {
  setting: { on: true, every: 'night', at: '04:23', since: 2, atSince: 7 },
  last: null, turnedOff: null, error: null, running: false
};
const bot = { id: botId, name: 'A', paused: false, agent: 'agent' };

function host(reply) {
  const calls = [];
  const rpc = new RuntimeRpc({
    async call(...args) {
      calls.push(args);
      return reply(...args);
    }
  }, {});
  return { rpc, calls };
}

test('management RPCs keep envelopes, exact Bot / history / tidy IDs and finite non-extending deadlines', async () => {
  const rows = [{
    id: 'change-a', at: 10, chat: null, by: { kind: 'chat', sessionId: 's', source: null },
    change: { added: [{ line: 'a', after: null }], removed: [] }, undoable: true
  }];
  const replies = [{ rows }, { undone: false }, { tidyUp }, { started: true }, { undone: false, tidyUp }, { tidyUp }];
  const { rpc, calls } = host(() => replies.shift());
  assert.deepEqual(await rpc.readBotMemoryHistory(botId), { rows });
  assert.deepEqual(await rpc.undoBotMemory(botId, 'change-a'), { undone: false });
  assert.deepEqual(await rpc.getBotTidyUp(botId), { tidyUp });
  assert.deepEqual(await rpc.startBotTidyUp(botId), { started: true });
  assert.deepEqual(await rpc.undoBotTidyUp(botId, 'latest'), { undone: false, tidyUp });
  assert.deepEqual(await rpc.readBotTidyUp(botId), { tidyUp });
  assert.deepEqual(calls, [
    ['bots.memory.history', { botId }, 20000, false],
    ['bots.memory.undo', { botId, id: 'change-a' }, 45000, false],
    ['bots.tidyUp.get', { botId }, 20000, false],
    ['bots.tidyUp.now', { botId }, 45000, false],
    ['bots.tidyUp.undo', { botId, rowId: 'latest' }, 45000, false],
    ['bots.tidyUp.get', { botId }, 20000, false]
  ]);
});

test('each schedule update sends just one changed field, never identity, run results or server timestamps', async () => {
  assert.equal(BOTS_TIDY_UP_TIME, 'bots.tidy-up-time.v1');
  const { rpc, calls } = host(() => ({ bot }));
  for (const change of [{ on: false }, { every: 'week' }, { at: '03:12' }]) {
    const draft = { ...bot, ...tidyUp.setting, last: {}, ...change };
    const patch = tidyPatch(tidyUp.setting, draft, [BOTS_TIDY_UP_TIME]);
    assert.deepEqual(await rpc.updateBot(botId, { tidyUp: patch }), bot);
    assert.deepEqual(calls.at(-1), ['bots.update', { botId, updates: { tidyUp: change } }, 45000, false]);
  }
  assert.deepEqual(tidyPatch(tidyUp.setting, { at: '01:12', on: false }, []), { on: false });
  assert.deepEqual(tidyPatch(tidyUp.setting, { ...tidyUp.setting }, [BOTS_TIDY_UP_TIME]), {});
  assert.deepEqual(tidyPatch(tidyUp.setting, { at: '24:00', every: 'month', on: 'yes' }, [BOTS_TIDY_UP_TIME]), {});
  assert.deepEqual(identityPatch(bot, ' A ', ' ', true), { paused: true });
  assert.deepEqual(identityPatch(bot, ' New ', 'agent', false), { name: 'New' });
  assert.deepEqual(identityPatch(bot, '', 'next', false), { agent: 'next' });
  assert.deepEqual(identityPatch(bot, '', '', false), {});
});

test('only the compatibility reader degrades missing methods or legacy permission_denied to undefined', async () => {
  const old = ['method_not_found', 'method_not_supported', 'unknown_method', 'capability_missing', 'unsupported'];
  for (const code of [...old, 'permission_denied', 'forbidden', 'disconnected', 'timeout', 'invalid_argument']) {
    const error = new RpcError(code, 'private');
    const { rpc } = host(() => { throw error; });
    assert.equal(botMethodUnavailable(code), old.includes(code));
    await assert.rejects(rpc.getBotTidyUp(botId), e => e === error);
    if (old.includes(code) || code === 'permission_denied') {
      assert.equal(await rpc.readBotTidyUp(botId), undefined);
    } else {
      await assert.rejects(rpc.readBotTidyUp(botId), e => e === error);
    }
    const text = upkeepError(error);
    assert.doesNotMatch(text, /private/);
    if (old.includes(code)) assert.match(text, /更新/);
    if (['permission_denied', 'forbidden'].includes(code)) assert.match(text, /权限/);
    if (['timeout', 'disconnected'].includes(code)) assert.match(text, /结果尚未确认，请刷新核对/);
  }
});

test('business messages require exact tokens, respect top-level permissions and never expose the remote error', () => {
  for (const [token, label] of [
    ['bot_not_found', /找不到/], ['tidy_now_not_found', /找不到/], ['bots_disabled', /已禁用/],
    ['tidy_up_stale', /重新确认/], ['tidy_now_running', /整理中/], ['tidy_now_busy', /正忙/],
    ['tidy_now_paused', /暂停/], ['tidy_now_unsupported', /Agent 不支持/]
  ]) {
    assert.match(upkeepError(new RpcError('invalid_argument', token)), label);
    assert.match(upkeepError(new RpcError(token, 'other')), label);
    assert.match(upkeepError(new RpcError('forbidden', token)), /权限/);
  }
  for (const code of ['runtime_error', 'invalid_argument', 'other']) {
    const message = upkeepError(new RpcError(code, 'tidy_up_stale private', { detail: 'private' }));
    assert.doesNotMatch(message, /private|重新确认|更新电脑端/);
  }
});

test('no mutation replays after lost delivery or a timeout', async () => {
  for (const code of ['disconnected', 'timeout']) {
    const { rpc, calls } = host(() => { throw new RpcError(code, 'private'); });
    for (const write of [
      () => rpc.updateBot(botId, { tidyUp: { on: false } }),
      () => rpc.undoBotMemory(botId, 'id'), () => rpc.startBotTidyUp(botId), () => rpc.undoBotTidyUp(botId, 'row')
    ]) {
      await assert.rejects(write(), { code });
    }
    assert.deepEqual(calls.map(call => call[0]), ['bots.update', 'bots.memory.undo', 'bots.tidyUp.now', 'bots.tidyUp.undo']);
  }
});

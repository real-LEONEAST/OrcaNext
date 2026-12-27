import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import { HostSession, ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RememberedWriteError, RememberedWriteQuery } from '../entry/src/main/ets/rpc/RememberedWrite.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';

const timeout = () => new RpcError('timeout', 'lost response');
const refused = data => new RpcError('runtime_error', 'remote details', data, true);

function fixture(handler) {
  // Exercise HostSession's epoch guard and inspect what reaches the socket, including the write ID.
  const session = new HostSession({}, () => assert.fail(), {}, {});
  const calls = [];
  session.authenticatedEpoch = 10;
  session.current = ConnectionState.Connected;
  session.connection = {
    isOpen: true,
    cancelProbe() {},
    close() {},
    async call(method, params, timeout, extend) {
      calls.push({ method, params: structuredClone(params), timeout, extend });
      return handler(method, params, session);
    }
  };
  return { session, calls, rpc: new RuntimeRpc(session, {}) };
}

const bot = { name: 'review', agent: 'pi', seed: 'purpose' };
const writes = [
  ['bots.create', rpc => rpc.createBotResult(bot), { bot: { id: 'bot', name: bot.name } }],
  ['bots.groups.create', rpc => rpc.groups.createResult('group', ['a', 'b']), { group: { id: 'group' } }],
  ['automation.runNow', rpc => rpc.automations.runResult('job'), { run: { id: 'run', automationId: 'job' } }]
];

for (const [method, submit, receipt] of writes) {
  test(method + ' reads a lost 1.4.324 receipt with exactly the original method and id, never the original input', async () => {
    const { calls, rpc } = fixture(name => {
      if (name === method) throw timeout();
      return receipt;
    });
    const result = await submit(rpc);
    assert.equal(result.status, 'confirmed');
    assert.deepEqual(result.value, receipt.group ?? receipt.run ?? receipt);
    assert.deepEqual(calls.map(call => call.method), [method, 'clientWrite.answer']);
    const { clientWriteId } = calls[0].params;
    assert.match(clientWriteId, /^[a-f0-9-]{36}$/);
    assert.deepEqual(calls[1].params, { method, clientWriteId });
    assert.ok(calls.every(call => call.extend === false));
    if (method === 'automation.runNow') assert.deepEqual(calls[0].params.expectedOwner, { selector: { kind: 'self' } });
    assert.ok(!Object.hasOwn(bot, 'clientWriteId'));
  });

  test(method + ' keeps a 1.4.323 miss, a restart and an invalid receipt unknown', async () => {
    for (const failure of [new RpcError('method_not_found', 'legacy', undefined, true),
      refused(undefined), refused({ clientWriteRefused: 1 }), refused({ clientWriteRefused: 'true' }),
      new RpcError('protocol', 'local', { clientWriteRefused: true }), { run: { id: 'run', automationId: 'other' } }]) {
      const { calls, rpc } = fixture(name => {
        if (name === method) throw timeout();
        if (failure instanceof Error) throw failure;
        return failure;
      });
      assert.equal((await submit(rpc)).status, 'unknown');
      assert.equal(calls.filter(call => call.method === method).length, 1);
    }
  });
}

test('only a remote answer bearing the exact refusal marker confirms rejection', async () => {
  const { rpc } = fixture(method => {
    if (method === 'clientWrite.answer') throw refused({ clientWriteRefused: true });
    throw timeout();
  });
  assert.equal((await rpc.createBotResult(bot)).status, 'refused');
  await assert.rejects(rpc.automations.run('job'), error => error instanceof RememberedWriteError &&
    error.status === 'refused' && error.method === 'automation.runNow' && !error.message.includes('remote details'));
  const original = refused({ clientWriteRefused: true });
  const explicit = fixture(() => { throw original; });
  await assert.rejects(explicit.rpc.createBot(bot), error => error === original);
  assert.equal(explicit.calls.length, 1);
});

test('three failed reads leave input untouched and the legacy signature throws a typed unknown, never replaying the write', async () => {
  const { calls, rpc } = fixture(() => { throw timeout(); });
  const ids = ['a', 'b'];
  await assert.rejects(rpc.groups.save('group', ids), { code: 'client_write_unknown', status: 'unknown' });
  assert.deepEqual(ids, ['a', 'b']);
  assert.deepEqual(calls.map(call => call.method), ['bots.groups.create', ...Array(3).fill('clientWrite.answer')]);
  assert.equal(new Set(calls.map(call => call.params.clientWriteId)).size, 1);
});

test('an automatic reconnect queries only the original host. A superseded read cannot confirm or refuse the new epoch', async () => {
  const other = fixture(() => assert.fail('switched host'));
  let active;
  const { session, calls, rpc } = fixture((method, params, host) => {
    if (method === 'automation.runNow') {
      host.setState(ConnectionState.Reconnecting);
      throw new RpcError('disconnected', 'lost connection');
    }
    if (host.connectionEpoch === 11) {
      host.authenticatedEpoch++;
      throw refused({ clientWriteRefused: true });
    }
    return { run: { id: 'original-run', automationId: 'job' } };
  });
  active = rpc;
  const pending = active.automations.runResult('job');
  active = other.rpc;
  await flush();
  assert.equal(calls.length, 1);
  session.authenticatedEpoch++;
  session.setState(ConnectionState.Connected);
  const result = await pending;
  assert.equal(result.status, 'confirmed');
  assert.equal(result.connectionEpoch, 12);
  assert.equal(result.value.id, 'original-run');
  assert.deepEqual(other.calls, []);
  assert.equal(active, other.rpc);
  assert.deepEqual(calls.map(call => call.method), ['automation.runNow', 'clientWrite.answer', 'clientWrite.answer']);
  assert.equal(session.listeners.size, 0);
});

test('a retired session cannot read from a re-paired host or resubmit an operation', async () => {
  const { session, calls, rpc } = fixture(() => {
    session.setState(ConnectionState.Reconnecting);
    throw new RpcError('disconnected', 'lost connection');
  });
  const result = rpc.createBotResult(bot);
  await flush();
  session.disconnect();
  assert.equal((await result).status, 'unknown');
  assert.equal(calls.length, 1);
  assert.equal(session.listeners.size, 0);
});

test('independent submissions get independent ids, and shared observers never restart a query', async () => {
  const { session, calls, rpc } = fixture(() => ({ bot: { ...bot, id: 'created' } }));
  await Promise.all([rpc.createBot(bot), rpc.createBot(bot)]);
  assert.equal(calls.length, 2);
  assert.notEqual(calls[0].params.clientWriteId, calls[1].params.clientWriteId);
  const query = new RememberedWriteQuery(session, 'bots.create', reply => reply.bot.id);
  assert.equal(query.answer(), query.answer());
  assert.equal((await query.answer()).value, 'created');
  assert.equal(calls.length, 3);
});

test('a write belongs to exactly one host, epoch and method, and never changes a shared request object', async () => {
  const { session, calls } = fixture(() => ({ bot: { id: 'ok' } }));
  const second = fixture(() => assert.fail('foreign host'));
  const write = new RememberedWriteQuery(session, 'bots.create', reply => reply.bot.id);
  const params = Object.freeze({ name: 'Review' });
  assert.throws(() => second.session.call('bots.create', params, 1000, false, write), { code: 'invalid_argument' });
  assert.throws(() => session.call('automation.runNow', params, 1000, false, write), { code: 'invalid_argument' });
  await session.call('bots.create', params, 1000, false, write);
  assert.throws(() => session.call('bots.create', params, 1000, false, write), { code: 'invalid_argument' });
  const next = new RememberedWriteQuery(session, 'bots.create', reply => reply.bot.id);
  session.authenticatedEpoch++;
  assert.throws(() => session.call('bots.create', params, 1000, false, next), { code: 'invalid_argument' });
  assert.deepEqual(params, { name: 'Review' });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].params.clientWriteId, write.clientWriteId);
});

test('readBotRoster is a narrow read with no chat fetch or write metadata', async () => {
  const roster = { bots: [{ id: 'bot', name: 'A' }] };
  const { calls, rpc } = fixture(() => roster);
  assert.deepEqual(await rpc.readBotRoster(), roster);
  assert.equal(calls[0].method, 'bots.roster');
  assert.deepEqual(calls[0].params, { withoutChats: true });
  roster.bots.push({ id: 'bot', name: 'B' });
  await assert.rejects(rpc.readBotRoster(), { code: 'protocol' });
});

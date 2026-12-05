import test from 'node:test';
import assert from 'node:assert/strict';
import { usageMeters, usageProviders } from '../entry/src/main/ets/rpc/ChatCommands.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

const window = { usedPercent: 73, windowMinutes: 300, resetsAt: null, resetDescription: 'later' };

test('desktop provider counters read direct Antigravity, legacy account buckets and all other provider slots', () => {
  const reading = { provider: 'antigravity', status: 'ok', session: window };
  const rows = usageProviders({ rateLimits: {
    antigravity: reading,
    antigravityAccounts: [{ accountId: 'other', rateLimits: {
      provider: 'antigravity', status: 'ok', buckets: [{ ...window, name: 'Gemini quota', windowName: '5h' }]
    } }],
    cursor: { provider: 'cursor', status: 'ok', monthly: window },
    opencodeGo: { provider: 'opencode-go', status: 'fetching' },
    grok: null,
    inactiveCodexAccounts: [{ accountId: 'pending', rateLimits: null, isFetching: true }]
  }, codex: { accounts: [{ id: 'pending', displayName: 'Work' }] } });

  const agy = rows.find(row => row.id === 'antigravity');
  assert.equal(agy.readings[0].rateLimits, reading);
  assert.equal(usageMeters(agy.readings[1].rateLimits)[0].label, 'Gemini quota · 5h · 5 小时');
  assert.equal(rows.find(row => row.id === 'cursor').readings[0].rateLimits.monthly, window);
  assert.equal(rows.find(row => row.id === 'opencode-go').readings[0].rateLimits.status, 'fetching');
  assert.equal(rows.find(row => row.id === 'codex').readings[0].label, 'Work');
  assert.equal(rows.find(row => row.id === 'codex').readings[0].fetching, true);
  assert.equal(rows.some(row => row.id === 'grok'), false);
});

test('legacy and unavailable Antigravity snapshots do not invent a reading', () => {
  assert.equal(usageProviders({ rateLimits: { antigravity: null, antigravityAccounts: [] } })
    .find(row => row.id === 'antigravity').readings[0].rateLimits, undefined);
  assert.equal(usageProviders({ rateLimits: { antigravityAccounts: [{ rateLimits: {
    provider: 'antigravity', status: 'ok', weekly: window
  } }] } }).find(row => row.id === 'antigravity').readings.length, 1);
  assert.equal(usageMeters({
    provider: 'antigravity', status: 'ok', session: window, buckets: [{ ...window, name: '', usedPercent: -1 }]
  })[0].percent, 73);
});

test('the usage stream closes with the server subscription id and ignores late updates after leaving', async () => {
  let emit;
  let unsubscribeParams;
  const session = {
    state: ConnectionState.Connected,
    connectionEpoch: 3,
    subscribe(name, input, unsubscribe, params, listener) {
      assert.equal(name, 'accounts.subscribe');
      assert.equal(input, undefined);
      assert.equal(unsubscribe, 'accounts.unsubscribe');
      emit = listener;
      return { async unsubscribe() { unsubscribeParams = params('client-only-id'); } };
    }
  };
  const seen = [];
  const rpc = new RuntimeRpc(session, {});
  const stream = rpc.subscribeUsage(value => seen.push(value));
  const snapshot = { rateLimits: { antigravity: null } };
  emit({ type: 'ready', subscriptionId: 'desktop-id', snapshot });
  emit({ type: 'snapshot', snapshot });
  await stream.unsubscribe();
  emit({ type: 'snapshot', snapshot });
  assert.deepEqual(unsubscribeParams, { subscriptionId: 'desktop-id' });
  assert.deepEqual(seen, [snapshot, snapshot]);
});

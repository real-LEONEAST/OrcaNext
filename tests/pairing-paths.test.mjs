import assert from 'node:assert/strict';
import test from 'node:test';
import { comparePairing } from './pairing-comparison.mjs';

test('explicit first-verified selection waits for encrypted status and keeps every pairing write on the winner', async () => {
  const result = await comparePairing('model', 1);
  const sample = (scenario, policy) => result.find(row => row.scenario === scenario && row.policy === policy);
  const sequential = 'lan-first';
  const racing = 'first-verified';
  assert.deepEqual(sample('good-lan', sequential).statusPaths, ['lan']);
  assert.deepEqual(new Set(sample('good-lan', racing).statusPaths), new Set(['lan', 'relay']));
  assert.equal(sample('good-lan', racing).writeLane, 'lan');
  assert.equal(sample('slow-lan', racing).writeLane, 'relay');
  assert.ok(sample('lan-relay-install-unavailable', racing).ok);
  assert.equal(sample('lan-relay-install-unavailable', racing).writeLane, 'lan');
  assert.equal(sample('lost-lan-status', racing).writeLane, 'relay');
  assert.equal(sample('lost-lan-status', sequential).elapsed - sample('lost-lan-status', racing).elapsed, 8000);
  assert.equal(sample('both-down', racing).error, 'relay/offline');
  assert.equal(sample('committed-then-cut', racing).recoveredFrom, 'rpc/disconnected');
  assert.ok(result.every(row => !row.duplicate && (row.scenario === 'both-down') === !row.ok));
});

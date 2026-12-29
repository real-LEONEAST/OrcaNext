import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { botChatAsks, resolveBotAskTarget } from '../entry/src/main/ets/app/BotConversations.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  classifyBotItemGroup,
  formatShowMoreLabel,
  mergeBotItems,
  partitionBotItems,
  shouldShowItemsSyncBanner,
  sliceGroupOverflow
} from '../entry/src/main/ets/ui/models/BotItemDisplay.ets';

function statusFixture() {
  const streams = [];
  const session = {
    state: ConnectionState.Connected,
    connectionEpoch: 1,
    subscribe(method, _params, _unsub, _release, emit) {
      assert.equal(method, 'agentSession.subscribeStatus');
      const entry = { emit, closed: false };
      streams.push(entry);
      return { async unsubscribe() { entry.closed = true; } };
    }
  };
  return { rpc: new RuntimeRpc(session, {}), streams, session };
}

test('RuntimeRpc distinguishes empty sessions [], malformed snapshot missing sessions, and timeout; retires bad stream and preserves readable data without old-stream pollution', async () => {
  const { rpc, streams } = statusFixture();
  const seen = [];
  let stopA = rpc.observeChatStatuses((statuses, ready, failed, generation) => {
    seen.push({ size: statuses.size, hasS1: statuses.has('s1'), ready, failed, generation });
  });
  assert.equal(streams.length, 1);

  // 1. Valid empty array [] is confirmed ready (NOT malformed!)
  streams[0].emit({ type: 'snapshot', sessions: [] });
  assert.equal(seen.at(-1).ready, true);
  assert.equal(seen.at(-1).failed, false);
  assert.equal(seen.at(-1).size, 0);
  assert.equal(rpc.lastChatStatusFailure, 'none');

  // Populate a readable session status
  streams[0].emit({ type: 'status', session: { sessionId: 's1', awaitsBlockingQuestion: { text: 'Need input' } } });
  assert.equal(seen.at(-1).hasS1, true);

  // 2. Malformed snapshot missing sessions closes bad stream immediately, preserves readable s1, marks failed & unconfirmed!
  streams[0].emit({ type: 'snapshot' });
  assert.equal(streams[0].closed, true, 'malformed snapshot must close and retire bad stream');
  assert.equal(rpc.lastChatStatusFailure, 'malformed');
  assert.equal(seen.at(-1).ready, false);
  assert.equal(seen.at(-1).failed, true);
  assert.equal(seen.at(-1).hasS1, true, 'readable content is preserved on malformed snapshot');

  // Late events from the retired bad stream must NEVER pollute state
  streams[0].emit({ type: 'status', session: { sessionId: 'poison', awaitsBlockingQuestion: { text: 'Old stream!' } } });
  assert.equal(seen.at(-1).hasS1, true);
  assert.equal(seen.at(-1).size, 1);

  // 3. Refresh / new observer opens a BRAND NEW stream instead of reusing the retired bad stream!
  const seenB = [];
  const stopB = rpc.observeChatStatuses((statuses, ready, failed, generation) => {
    seenB.push({ size: statuses.size, hasS2: statuses.has('s2'), hasPoison: statuses.has('poison'), ready, failed, generation });
  });
  assert.equal(streams.length, 2, 'refresh after malformed snapshot must open a new stream');
  streams[0].emit({ type: 'status', session: { sessionId: 'poison' } });
  streams[1].emit({ type: 'snapshot', sessions: [{ sessionId: 's2', awaitsBlockingQuestion: { text: 'Fresh' } }] });
  assert.equal(seenB.at(-1).ready, true);
  assert.equal(seenB.at(-1).failed, false);
  assert.equal(seenB.at(-1).hasS2, true);
  assert.equal(seenB.at(-1).hasPoison, false, 'old stream events cannot pollute new stream');

  // 4. Timeout replacement via retryChatStatuses retires timed-out stream and opens fresh stream
  stopA();
  stopB();
  const seenC = [];
  const stopC = rpc.observeChatStatuses((statuses, ready, failed, generation) => {
    seenC.push({ size: statuses.size, ready, failed, generation });
  });
  assert.equal(streams.length, 3);
  const timedOutGen = seenC.at(-1).generation;
  rpc.retryChatStatuses(timedOutGen);
  assert.equal(streams[2].closed, true);
  assert.equal(streams.length, 4);
  streams[2].emit({ type: 'snapshot', sessions: [{ sessionId: 'late-timeout' }] });
  assert.equal(seenC.at(-1).ready, false, 'late snapshot from timed-out stream is ignored');
  streams[3].emit({ type: 'snapshot', sessions: [{ sessionId: 'fresh-ok' }] });
  assert.equal(seenC.at(-1).ready, true);
  assert.equal(seenC.at(-1).size, 1);
  stopC();
});

test('BotItemDisplay partitions 5 groups, handles group moves without duplicates/drops, applies 5/6/7+ overflow and silent cache-first rules', () => {
  const mk = (uid, status, extra = {}) => ({
    uid, number: Number(uid.replace(/\D/g, '')) || 1, owner: { botId: 'b1' },
    title: 'Item ' + uid, status, lastEventId: 'e5', othersLastEventId: 'e5', ...extra
  });
  const items = [
    mk('i1', 'needs_you'),
    mk('i2', 'working', { waitingAsk: 'e5' }), // waitingAsk puts it in needsYou ONLY, never duplicated in working
    mk('i3', 'working'),
    mk('i4', 'waiting'),
    mk('i5', 'planned'),
    mk('i6', 'unknown_future_status'), // safely degrades to planned, NOT working
    mk('i7', 'done'),
    mk('i8', 'canceled')
  ];
  const buckets = partitionBotItems(items, 'all', () => true);
  assert.deepEqual(buckets.needsYou.map(i => i.uid), ['i1', 'i2']);
  assert.deepEqual(buckets.working.map(i => i.uid), ['i3']);
  assert.deepEqual(buckets.waiting.map(i => i.uid), ['i4']);
  assert.deepEqual(buckets.planned.map(i => i.uid), ['i5', 'i6']);
  assert.deepEqual(buckets.closed.map(i => i.uid), ['i7', 'i8']);
  assert.equal(classifyBotItemGroup(mk('x', 'mystery')), 'planned');

  // Moving i3 from working -> done on realtime refresh leaves zero duplicates and zero drops
  const moved = mergeBotItems(items, [
    mk('i1', 'needs_you'),
    mk('i3', 'done', { lastEventId: 'e9' }),
    mk('i4', 'waiting')
  ], false, 'b1');
  const afterMove = partitionBotItems(moved, 'all', () => false);
  assert.deepEqual(afterMove.working.map(i => i.uid), []);
  assert.deepEqual(afterMove.closed.map(i => i.uid), ['i3']);
  assert.deepEqual(afterMove.needsYou.map(i => i.uid), ['i1']);
  assert.deepEqual(afterMove.waiting.map(i => i.uid), ['i4']);

  // Overflow: 0, 5, 6 show all; 7 shows 5 + 2; 14 shows 5 + 9
  const seq = n => Array.from({ length: n }, (_, i) => i);
  assert.equal(sliceGroupOverflow(seq(0), false).hiddenCount, 0);
  assert.equal(sliceGroupOverflow(seq(5), false).hiddenCount, 0);
  assert.equal(sliceGroupOverflow(seq(6), false).visible.length, 6);
  assert.equal(sliceGroupOverflow(seq(6), false).hiddenCount, 0);
  assert.equal(sliceGroupOverflow(seq(7), false).visible.length, 5);
  assert.equal(sliceGroupOverflow(seq(7), false).hiddenCount, 2);
  assert.equal(formatShowMoreLabel(sliceGroupOverflow(seq(14), false).hiddenCount), '再显示 9 项');
  assert.equal(sliceGroupOverflow(seq(14), true).visible.length, 14);
  assert.equal(sliceGroupOverflow(seq(14), true).hiddenCount, 0);

  // Silent cache-first banner rules: never show syncing banner over existing cached items
  assert.equal(shouldShowItemsSyncBanner(3, true, true, ''), 'none');
  assert.equal(shouldShowItemsSyncBanner(0, true, true, ''), 'loading');
  assert.equal(shouldShowItemsSyncBanner(3, false, false, ''), 'offline');
  assert.equal(shouldShowItemsSyncBanner(3, false, true, 'Sync failed'), 'error');

  // Source check: BotItemsPage removes "cache_sync_updating" above existing items and keeps unverified write guard
  const src = readFileSync(new URL('../entry/src/main/ets/ui/BotItemsPage.ets', import.meta.url), 'utf8');
  assert.doesNotMatch(src, /cache_sync_updating/);
  assert.match(src, /!this\.stale && !this\.revalidating && this\.online\(\)/);
});

test('botChatAsks and resolveBotAskTarget preserve worker identity and land on direct worker chat when present', () => {
  const workerPane = chatPaneKey('worker-sess-1');
  const parentChat = {
    id: 'home-1', liveSessionId: 'home-1', title: 'Main', home: true, closed: false,
    ownNeedsYou: true,
    waitingWorkers: [
      { key: 'w1', title: 'Code Reviewer', state: 'needs-you', paneKey: workerPane, dispatchId: 'd-1' },
      { key: 'w2', title: 'Background Helper', state: 'needs-you', dispatchId: 'd-2' }
    ]
  };
  const workerChat = {
    id: 'worker-sess-1', liveSessionId: 'worker-sess-1', title: 'Code Reviewer', home: false, closed: false
  };
  const statuses = new Map([
    ['home-1', { sessionId: 'home-1', awaitsBlockingQuestion: { text: 'Parent Q' } }],
    ['worker-sess-1', { sessionId: 'worker-sess-1', awaitsBlockingQuestion: { text: 'Worker Q' } }]
  ]);
  const asks = botChatAsks([parentChat, workerChat], statuses);
  assert.equal(asks.length, 3);
  assert.equal(asks[0].isWorker, false);
  assert.equal(asks[0].question, 'Parent Q');
  assert.equal(asks[1].isWorker, true);
  assert.equal(asks[1].question, 'Worker Q');
  assert.equal(resolveBotAskTarget(asks[1], [parentChat, workerChat]).id, 'worker-sess-1',
    'worker ask with direct session in directory lands on the worker chat');
  assert.equal(resolveBotAskTarget(asks[2], [parentChat, workerChat]).id, 'home-1',
    'worker ask without standalone chat lands cleanly on parent chat');
});

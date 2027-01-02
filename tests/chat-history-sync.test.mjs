import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import {
  MAX_HISTORY_BACKFILL_PAGES,
  extractChatTurnAnchors,
  needsHistoryBackfill,
  scrubberActiveTurnFromRow,
  shouldShowTurnScrubber
} from '../entry/src/main/ets/ui/models/ChatTurnScrubber.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ReadingAnchor } from '../entry/src/main/ets/ui/models/ReadingAnchor.ets';
import { FollowTail } from '../entry/src/main/ets/ui/models/FollowTail.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RecoveryStage } from '../entry/src/main/ets/session/RecoveryMetrics.ets';

const paneSource = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
const extractedMethods = [
  'load',
  'receive',
  'renderTimeline',
  'scheduleHistoryBackfill',
  'backfillHistory',
  'timelineReady',
  'historyHeader',
  'rememberPromptEpoch'
].map(name => {
  const match = paneSource.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
  assert.ok(match, 'missing method ' + name);
  return match[0];
});
const paneJs = ts.transpileModule('class Pane {\n' + extractedMethods.join('\n') + '\n}', {
  compilerOptions: { target: ts.ScriptTarget.ES2022 }
}).outputText;

const noop = () => {};
const msg = (sequence, role, text, id = `${role}-${sequence}`) => ({
  itemId: id,
  sequence,
  revision: 1,
  body: { kind: 'message', role, text }
});
const tool = (sequence, id = `tool-${sequence}`) => ({
  itemId: id,
  sequence,
  revision: 1,
  body: { kind: 'tool-call', name: 'execute', state: 'completed' }
});
const page = (items, hasOlder, oldestSeq = items[0]?.sequence, newestSeq = items.at(-1)?.sequence, epoch = 'E') => ({
  sessionId: 's1',
  epoch,
  items,
  hasOlder,
  hasNewer: false,
  window: {
    oldest: oldestSeq !== undefined ? { epoch, sequence: oldestSeq } : null,
    newest: newestSeq !== undefined ? { epoch, sequence: newestSeq } : null,
    nextCursor: { epoch, sequence: newestSeq ?? 0 }
  },
  liveCursor: { epoch, sequence: newestSeq ?? 0 }
});

function createPane(rpc) {
  const live = { state: ConnectionState.Connected, connectionEpoch: 1, profile: { hostId: 'h1', publicKeyB64: 'k1' } };
  const pairing = pairingScope(live.profile);
  const cache = new ChatTailCache();
  const deps = {
    pairingScope,
    ConnectionState,
    RecoveryStage,
    CHAT_NETWORK_PAGE_SIZE: 50,
    MAX_HISTORY_BACKFILL_PAGES,
    needsHistoryBackfill,
    extractChatTurnAnchors,
    scrubberActiveTurnFromRow,
    chatSections: body => body.kind === 'message'
      ? [{ kind: 'markdown', title: '', summary: '', detail: body.text ?? '' }]
      : [{ kind: 'tool', title: '工具调用', summary: body.name ?? '', detail: '', toolType: 'tool-call', toolStatus: '已完成' }],
    transcriptRows: entries => entries
      .filter(({ item }) => item.body.kind === 'message')
      .map(({ item }) => ({
        key: item.itemId,
        itemId: item.itemId,
        role: item.body.role,
        gap: 0,
        sections: [{ kind: 'markdown', title: '', summary: '', detail: item.body.text ?? '' }]
      })),
    streamingAssistantKey: () => '',
    localized: key => String(key),
    friendlyError: (_e, fallback) => fallback,
    RpcError: Error,
    $r: key => key
  };
  const Pane = Function(...Object.keys(deps), paneJs + '\nreturn Pane;')(...Object.values(deps));
  const pane = Object.assign(new Pane(), {
    hostId: 'h1',
    sessionId: 's1',
    active: true,
    visible: true,
    online: true,
    activeEpoch: 1,
    connectionEpoch: 1,
    previewIdentity: pairing,
    draft: new ChatDraft(),
    generation: 1,
    windowVersion: 0,
    follow: true,
    firstVisible: 0,
    lastVisible: -1,
    hasOlder: false,
    loadingOlder: false,
    loading: false,
    problem: '',
    historyProblem: '',
    journalEpoch: '',
    messages: new Map(),
    settledPrompts: new Map(),
    timeline: new ChatTimeline(),
    rows: { replace: noop },
    lastDisplayRows: [],
    turnAnchors: [],
    currentTurnIndex: 0,
    reader: new ReadingAnchor(),
    tail: new FollowTail(),
    backfillTimer: -1,
    backfillPages: 0,
    backfillCursor: -1,
    service: {
      chatTails: cache,
      rpcFor: () => rpc,
      getHostSnapshot: () => live,
      chatRequested: noop,
      diagnosticsFor: () => ({ markRecovery: noop })
    },
    stopStream() {
      clearTimeout(this.backfillTimer);
      this.backfillTimer = -1;
      this.backfillPages = 0;
      this.backfillCursor = -1;
      this.generation++;
    },
    loadCapabilities: async () => {},
    loadChatOptions: async () => {},
    replaceWorkState: noop,
    replaceWorkflow: noop,
    resetWorkflow: noop,
    updateQueue: noop,
    updateWork: () => '',
    updateContext: noop,
    updateGoal: noop,
    rewindableIds: () => new Set(),
    canChangeOption: () => false,
    settlePublishedSend: noop,
    scheduleBottom: noop,
    schedulePhotoHistory: noop,
    remoteTailChanged: noop,
    invalidateTail: noop,
    onReady: noop,
    alignReading: noop,
    closeQueueEdit: noop
  });
  return { pane, cache, live };
}

const flushAsync = async (turns = 12) => {
  for (let i = 0; i < turns; i++) {
    await new Promise(resolve => setTimeout(resolve, 0));
  }
};

test('needsHistoryBackfill triggers for gaps, missing latest user opener, or fewer than two loaded turns', () => {
  assert.equal(needsHistoryBackfill(false, false, 0, 5), false);
  assert.equal(needsHistoryBackfill(false, true, 1, 5), false);
  assert.equal(needsHistoryBackfill(true, true, 4, 12), true);
  assert.equal(needsHistoryBackfill(true, false, 0, 5), true);
  assert.equal(needsHistoryBackfill(true, false, 1, 5), true);
  assert.equal(needsHistoryBackfill(true, false, 2, 5), false);
  assert.equal(needsHistoryBackfill(true, false, 0, 0), false);
});

test('ChatTimeline detects disjoint tail gaps for both preview and confirmed windows, updates olderCursor, and clears on bridge or discard', () => {
  // 1) Confirmed remote window reconnects after >50 items were added while offline.
  const confirmed = new ChatTimeline();
  confirmed.reset(page([msg(1, 'user', 'turn1'), msg(2, 'assistant', 'reply1')], false, 1, 2), 5);
  assert.equal(confirmed.olderCursor, undefined);
  assert.equal(confirmed.hasGap, false);

  confirmed.refreshTail(page([tool(31), msg(80, 'assistant', 'reply2')], true, 31, 80), 5);
  assert.equal(confirmed.hasGap, true);
  assert.deepEqual(confirmed.olderCursor, { epoch: 'E', sequence: 31 });

  // Bridging prepend fills the missing turn2 user message at seq 11 and clears the gap.
  assert.equal(confirmed.prepend(page([msg(11, 'user', 'turn2'), tool(12)], false, 1, 30)), true);
  assert.equal(confirmed.hasGap, false);
  assert.equal(confirmed.olderCursor, undefined);
  assert.deepEqual(
    confirmed.ordered().filter(item => item.body.kind === 'message').map(item => item.body.text),
    ['turn1', 'reply1', 'turn2', 'reply2']
  );

  // 2) Overlapping refreshTail keeps older items with no gap and no olderCursor churn.
  const overlapping = new ChatTimeline();
  overlapping.reset(page([msg(1, 'user', 't1'), msg(2, 'assistant', 'r1'), msg(3, 'user', 't2')], false, 1, 3), 5);
  overlapping.refreshTail(page([msg(3, 'user', 't2'), msg(4, 'assistant', 'r2')], true, 3, 4), 5);
  assert.equal(overlapping.hasGap, false);
  assert.equal(overlapping.olderCursor, undefined);
  assert.equal(overlapping.ordered().length, 4);

  // 3) Unbridgeable gap can discard stale disconnected items cleanly.
  const stale = new ChatTimeline();
  stale.restorePreview('E', [msg(1, 'user', 'old1'), msg(2, 'assistant', 'old2')]);
  stale.refreshTail(page([msg(501, 'assistant', 'fresh')], true, 501, 501), 6);
  assert.equal(stale.hasGap, true);
  assert.equal(stale.discardDisconnectedBeforeGap(), true);
  assert.equal(stale.hasGap, false);
  assert.deepEqual(stale.ordered().map(item => item.sequence), [501]);
});

test('ChatPane automatically backfills multi-page Turn 1 history so turn scrubber appears without manual load_earlier', async () => {
  const beforeCalls = [];
  const rpc = {
    async readChat(params) {
      if (params.direction === 'tail') {
        return {
          ok: true,
          fence: 3,
          page: page([msg(121, 'assistant', 'turn1 tail'), msg(122, 'user', 'turn2'), msg(130, 'assistant', 'turn2 reply')], true, 121, 130)
        };
      }
      beforeCalls.push(params.cursor.sequence);
      if (params.cursor.sequence === 121) {
        return { ok: true, page: page([tool(71), tool(120)], true, 71, 120) };
      }
      if (params.cursor.sequence === 71) {
        return { ok: true, page: page([msg(1, 'user', 'turn1'), tool(2)], false, 1, 70) };
      }
      throw new Error('unexpected cursor ' + params.cursor.sequence);
    },
    subscribeChat: () => ({ unsubscribe: async () => {} })
  };

  const { pane } = createPane(rpc);
  await pane.load();
  await flushAsync();

  assert.deepEqual(beforeCalls, [121, 71]);
  assert.equal(pane.hasOlder, false);
  assert.equal(pane.follow, true);
  assert.equal(pane.turnAnchors.length, 2);
  assert.equal(shouldShowTurnScrubber(pane.turnAnchors.length), true);
  assert.equal(pane.turnAnchors[0].title, 'turn1');
  assert.equal(pane.turnAnchors[1].title, 'turn2');
  assert.equal(pane.currentTurnIndex, 1);
});

test('ChatPane bridges disjoint cache-to-tail gap so the latest turn user message is restored before the agent reply', async () => {
  const beforeCalls = [];
  const rpc = {
    async readChat(params) {
      if (params.direction === 'tail') {
        // Turn 3 has >50 items so the tail starts mid-turn after the user message at seq 21.
        return {
          ok: true,
          fence: 7,
          page: page([tool(51), msg(90, 'assistant', 'turn3 reply')], true, 51, 90)
        };
      }
      beforeCalls.push(params.cursor.sequence);
      if (params.cursor.sequence === 51) {
        return {
          ok: true,
          page: page([msg(20, 'assistant', 'reply2'), msg(21, 'user', 'turn3 user prompt'), tool(22)], true, 20, 50)
        };
      }
      throw new Error('unexpected cursor ' + params.cursor.sequence);
    },
    subscribeChat: () => ({ unsubscribe: async () => {} })
  };

  const { pane } = createPane(rpc);
  // Cached preview already holds Turn 1 and Turn 2 (2 user turns).
  pane.timeline.restorePreview('E', [
    msg(1, 'user', 'turn1'),
    msg(2, 'assistant', 'reply1'),
    msg(10, 'user', 'turn2'),
    msg(20, 'assistant', 'reply2')
  ]);
  await pane.load();
  await flushAsync();

  assert.deepEqual(beforeCalls, [51]);
  assert.equal(pane.timeline.hasGap, false);
  assert.deepEqual(
    pane.turnAnchors.map(a => a.title),
    ['turn1', 'turn2', 'turn3 user prompt']
  );
  assert.deepEqual(
    pane.lastDisplayRows.map(row => row.sections[0].detail),
    ['turn1', 'reply1', 'turn2', 'reply2', 'turn3 user prompt', 'turn3 reply']
  );
});

test('ChatPane preserves already-loaded earlier turns across same-epoch snapshot and keeps scrolled turn index stable', async () => {
  let pushEvent;
  const rpc = {
    async readChat(params) {
      if (params.direction === 'tail') {
        return {
          ok: true,
          fence: 9,
          page: page([msg(1, 'user', 'turn1'), msg(2, 'assistant', 'r1'), msg(3, 'user', 'turn2'), msg(4, 'assistant', 'r2')], false, 1, 4)
        };
      }
      throw new Error('should not backfill when overlapping snapshot preserves earlier turns');
    },
    subscribeChat: (_session, cb) => {
      pushEvent = cb;
      return { unsubscribe: async () => {} };
    }
  };

  const { pane } = createPane(rpc);
  await pane.load();
  assert.equal(pane.turnAnchors.length, 2);

  // Live snapshot returns only the tail starting at seq 3 while follow === true.
  pushEvent({
    type: 'snapshot',
    sessionId: 's1',
    fence: 9,
    page: page([msg(3, 'user', 'turn2'), msg(4, 'assistant', 'r2'), msg(5, 'assistant', 'r2-more')], true, 3, 5)
  });
  await flushAsync();

  assert.equal(pane.turnAnchors.length, 2);
  assert.equal(pane.turnAnchors[0].title, 'turn1');
  assert.equal(pane.turnAnchors[1].title, 'turn2');

  // When scrolled up (!follow) and viewing Turn 2, prepending older messages keeps currentTurnIndex on Turn 2.
  pane.follow = false;
  pane.firstVisible = 2; // row index 2 -> 'turn2'
  pane.timeline.prepend(page([msg(0, 'user', 'turn0')], false, 0, 0));
  pane.renderTimeline(false);
  assert.equal(pane.turnAnchors.length, 3);
  assert.equal(pane.turnAnchors[pane.currentTurnIndex].title, 'turn2');
});

test('ChatPane discards disconnected stale preview items if an unbridgeable gap exceeds backfill budget', async () => {
  const beforeCalls = [];
  let nextCursor = 1000;
  const rpc = {
    async readChat(params) {
      if (params.direction === 'tail') {
        return { ok: true, fence: 4, page: page([tool(1000), msg(1050, 'assistant', 'latest')], true, 1000, 1050) };
      }
      beforeCalls.push(params.cursor.sequence);
      nextCursor -= 50;
      return { ok: true, page: page([tool(nextCursor)], true, nextCursor, nextCursor + 49) };
    },
    subscribeChat: () => ({ unsubscribe: async () => {} })
  };

  const { pane } = createPane(rpc);
  pane.timeline.restorePreview('E', [msg(1, 'user', 'ancient turn')]);
  await pane.load();
  await flushAsync(25);

  assert.equal(beforeCalls.length, MAX_HISTORY_BACKFILL_PAGES);
  assert.equal(pane.timeline.hasGap, false);
  assert.equal(pane.timeline.ordered().some(item => item.itemId === 'user-1'), false);
});

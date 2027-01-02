import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ReadingAnchor, capturePosition } from '../entry/src/main/ets/ui/models/ReadingAnchor.ets';
import { FollowTail } from '../entry/src/main/ets/ui/models/FollowTail.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RecoveryStage } from '../entry/src/main/ets/session/RecoveryMetrics.ets';

import { extractChatTurnAnchors, scrubberActiveTurnFromRow } from '../entry/src/main/ets/ui/models/ChatTurnScrubber.ets';

const source = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
const handlers = ['aboutToAppear', 'showPreview', 'load', 'renderTimeline', 'onOpenUnreadChanged', 'forceUnreadToTail'].map(name =>
  source.match(new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
const js = ts.transpile('class Page {\n' + handlers.join('\n') + '\n}', { target: ts.ScriptTarget.ES2022 });
const noop = () => {};
const deps = { pairingScope, ConnectionState, RecoveryStage, CHAT_NETWORK_PAGE_SIZE: 50,
  chatSections: () => [],
  transcriptRows: entries => entries.map(({ item }) => ({ key: item.itemId, itemId: item.itemId, role: item.body?.role, sections: [{ kind: 'markdown', title: '', summary: '', detail: item.body?.text ?? '' }] })),
  streamingAssistantKey: () => '',
  extractChatTurnAnchors,
  scrubberActiveTurnFromRow,
  localized: () => '',
  $r: key => key };
const Pane = Function(...Object.keys(deps), js + '\nreturn Page;')(...Object.values(deps));
const tick = () => new Promise(resolve => setImmediate(resolve));
const rows = text => [{ itemId: 'one', sequence: 1, revision: 1, body: { kind: 'message', role: 'user', text } }];
const position = capturePosition([{ key: 'one' }], 'E', 0, -14, false);
const remote = (fence = 5) => ({ ok: true, fence, page: { sessionId: 's', epoch: 'E', items: rows('live') } });

function fixture() {
  const disk = Promise.withResolvers(), network = Promise.withResolvers();
  const live = { state: ConnectionState.Connected, connectionEpoch: 1, profile: { hostId: 'h', publicKeyB64: 'key' } };
  const pairing = pairingScope(live.profile);
  const archive = { identity: () => pairingScope(live.profile), load: () => disk.promise,
    save: async () => true, touch: noop, remove: async () => {} };
  const cache = new ChatTailCache('', undefined, archive);
  const cached = { hostId: 'h', pairing, sessionId: 's', savedAt: Date.now(), epoch: 'E', position, items: rows('old') };
  const calls = [];
  const rpc = { readChat: () => network.promise, subscribeChat: () => calls.push('stream') };
  const page = Object.assign(new Pane(), {
    hostId: 'h', sessionId: 's', active: true, online: true, activeEpoch: 1, connectionEpoch: 1,
    draft: new ChatDraft(), generation: 1, windowVersion: 0, follow: true, imageReads: {},
    messages: new Map(), timeline: new ChatTimeline(), rows: { replace: () => calls.push('render') },
    turnAnchors: [], currentTurnIndex: 0, firstVisible: 0, historyHeader: () => 0,
    reader: new ReadingAnchor(), tail: new FollowTail(), alignReading: () => calls.push('align'),
    service: { chatTails: cache, rpcFor: () => rpc, getHostSnapshot: () => live, chatRequested: noop,
      diagnosticsFor: () => ({ markRecovery: noop }) },
    syncConnection() { this.loaded = this.load(); },
    stopStream: noop, loadCapabilities: async () => {}, replaceWorkState: noop, replaceWorkflow: noop, updateQueue: noop,
    rememberPromptEpoch(epoch) { this.journalEpoch = epoch; }, updateWork: noop, updateContext: noop, updateGoal: noop,
    rewindableIds: () => new Set(), canChangeOption: () => false, settlePublishedSend: noop, scheduleBottom: noop,
    remoteTailChanged: noop, onReady: () => calls.push('ready'), loadChatOptions: async () => calls.push('options'),
    receive: (_event, error) => assert.fail(error)
  });
  page.aboutToAppear();
  return { page, calls, cache, live, network, disk, cached };
}

for (const mode of ['same journal', 'user scrolled', 'different journal', 'no fence', 'newer snapshot', 'pair changed']) {
  test('remote rows and fence arrive without waiting for disk or a timer — ' + mode, async t => {
    t.mock.timers.enable({ apis: ['setTimeout'] });
    const { page, calls, cache, live, network, disk, cached } = fixture();
    const fence = mode === 'no fence' ? 0 : 5;
    network.resolve(remote(fence));
    // No virtual clock advance. A timeout race would still be blocked here.
    await tick();
    assert.deepEqual(calls, ['render', 'ready', 'options', 'stream']);
    assert.equal(page.timeline.ordered()[0].body.text, 'live');
    assert.equal(page.timeline.fence, fence);
    assert.equal(page.canWrite, fence > 0);
    if (mode === 'user scrolled') page.reader.begin();
    if (mode === 'different journal') cached.epoch = 'previous';
    if (mode === 'pair changed') live.profile.publicKeyB64 = 'other';
    if (mode === 'newer snapshot') {
      page.timeline.reset({ sessionId: 's', epoch: 'E', items: rows('newest') }, 8);
      page.renderTimeline(true);
    }
    disk.resolve(cached);
    await tick();
    const aligned = !['user scrolled', 'different journal', 'pair changed'].includes(mode);
    assert.equal(calls.includes('align'), aligned);
    assert.equal(page.follow, !aligned);
    if (aligned) assert.deepEqual(page.reader.point, position);
    const latest = mode === 'newer snapshot' ? 'newest' : 'live';
    assert.equal(page.timeline.ordered()[0].body.text, latest);
    assert.equal(page.timeline.fence, mode === 'newer snapshot' ? 8 : fence);
    assert.equal(page.canWrite, fence > 0);
    assert.equal(page.timeline.hasPreviews, false);
    if (mode !== 'pair changed') assert.match(JSON.stringify(cache.read('h', 's').items), new RegExp(latest));
    else assert.equal(cache.read('h', 's'), undefined);
    await cache.flush();
  });
}

test('a fast local preview stays read-only and a stale host cannot publish a delayed network tail', async () => {
  const { page, calls, cache, live, network, disk, cached } = fixture();
  disk.resolve(cached);
  await tick();
  assert.equal(page.timeline.hasPreviews, true);
  assert.equal(page.timeline.fence, 0);
  assert.equal(page.canWrite, false);
  live.connectionEpoch++;
  network.resolve(remote());
  await page.loaded;
  assert.equal(page.timeline.hasPreviews, true);
  assert.equal(page.canWrite, false);
  assert.equal(calls.includes('ready'), false);
  await cache.flush();
});

test('openUnread discards stale reading anchor, keeps follow=true, and refreshes currentTurnIndex to latest turn', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const twoTurns = [
    { itemId: 'u1', sequence: 1, revision: 1, body: { kind: 'message', role: 'user', text: 'first' } },
    { itemId: 'a1', sequence: 2, revision: 1, body: { kind: 'message', role: 'assistant', text: 'reply1' } },
    { itemId: 'u2', sequence: 3, revision: 1, body: { kind: 'message', role: 'user', text: 'second unread' } }
  ];
  const disk = Promise.withResolvers(), network = Promise.withResolvers();
  const live = { state: ConnectionState.Connected, connectionEpoch: 1, profile: { hostId: 'h', publicKeyB64: 'key' } };
  const pairing = pairingScope(live.profile);
  const cached = { hostId: 'h', pairing, sessionId: 's', savedAt: Date.now(), epoch: 'E',
    position: capturePosition([{ key: 'u1', itemId: 'u1' }], 'E', 0, -24, false), items: twoTurns.slice(0, 2) };
  const archive = { identity: () => pairingScope(live.profile), load: () => disk.promise,
    save: async () => true, touch: noop, remove: async () => {} };
  const cache = new ChatTailCache('', undefined, archive);
  const calls = [];
  const rpc = { readChat: () => network.promise, subscribeChat: () => calls.push('stream') };
  const page = Object.assign(new Pane(), {
    hostId: 'h', sessionId: 's', active: true, online: true, activeEpoch: 1, connectionEpoch: 1,
    openUnread: true,
    draft: new ChatDraft(), generation: 1, windowVersion: 0, follow: true, unreadBelow: true,
    imageReads: {}, messages: new Map(), timeline: new ChatTimeline(),
    rows: { replace: () => calls.push('render') },
    turnAnchors: [], currentTurnIndex: 0, firstVisible: 0, historyHeader: () => 0,
    reader: new ReadingAnchor(), tail: new FollowTail(), alignReading: () => calls.push('align'),
    service: { chatTails: cache, rpcFor: () => rpc, getHostSnapshot: () => live, chatRequested: noop,
      diagnosticsFor: () => ({ markRecovery: noop }) },
    syncConnection() { this.loaded = this.load(); },
    stopStream: noop, loadCapabilities: async () => {}, replaceWorkState: noop, replaceWorkflow: noop, updateQueue: noop,
    rememberPromptEpoch(epoch) { this.journalEpoch = epoch; }, updateWork: noop, updateContext: noop, updateGoal: noop,
    rewindableIds: () => new Set(), canChangeOption: () => false, settlePublishedSend: noop,
    scheduleBottom: () => calls.push('bottom'),
    remoteTailChanged: noop, onReady: () => calls.push('ready'), loadChatOptions: async () => {},
    receive: (_event, error) => assert.fail(error)
  });
  page.aboutToAppear();
  assert.equal(page.unreadBelow, false);
  disk.resolve(cached);
  await tick();
  assert.equal(page.reader.point, undefined);
  assert.equal(page.follow, true);
  assert.equal(calls.includes('align'), false);

  network.resolve({ ok: true, fence: 9, page: { sessionId: 's', epoch: 'E', items: twoTurns } });
  await tick();
  assert.equal(page.follow, true);
  assert.equal(page.reader.point, undefined);
  assert.equal(page.turnAnchors.length, 2);
  assert.equal(page.currentTurnIndex, 1);
  assert.ok(calls.includes('bottom'));
  await cache.flush();
});

test('onOpenUnreadChanged ignores late unread flag once the user has manually scrolled', () => {
  const calls = [];
  const page = Object.assign(new Pane(), {
    openUnread: false, follow: false, unreadBelow: false,
    turnAnchors: [{ index: 0, turnNumber: 1, key: 'u1', title: '1' }, { index: 2, turnNumber: 2, key: 'u2', title: '2' }],
    currentTurnIndex: 0, reader: new ReadingAnchor(), tail: new FollowTail(),
    scheduleBottom: () => calls.push('bottom')
  });
  page.tail.pause();
  page.reader.restore(capturePosition([{ key: 'u1' }], 'E', 0, 0, false));
  page.openUnread = true;
  page.onOpenUnreadChanged();
  assert.equal(page.follow, true);
  assert.equal(page.reader.point, undefined);
  assert.equal(page.currentTurnIndex, 1);
  assert.deepEqual(calls, ['bottom']);

  page.reader.begin();
  page.follow = false;
  page.currentTurnIndex = 0;
  calls.length = 0;
  page.onOpenUnreadChanged();
  assert.equal(page.follow, false);
  assert.equal(page.currentTurnIndex, 0);
  assert.deepEqual(calls, []);
});

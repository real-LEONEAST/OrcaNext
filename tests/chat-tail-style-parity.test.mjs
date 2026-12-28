import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';

const project = (items, botChat = false) =>
  transcriptRows(items.map(item => ({ item, sections: chatSections(item.body) })), botChat);

const shape = rows => rows.map(row => ({
  key: row.key,
  role: row.role,
  gap: row.gap,
  inputSource: row.inputSource ?? '',
  sectionKinds: row.sections.map(section => section.kind),
  activityTitle: row.activityTitle ?? '',
  activityCount: row.activityCount ?? 0,
  failedCount: row.failedCount ?? 0,
  runningCount: row.runningCount ?? 0,
  toolStatuses: (row.activities ?? []).map(entry => ({
    kind: entry.sections[0]?.kind ?? '',
    toolName: entry.sections[0]?.toolName ?? '',
    toolStatus: entry.sections[0]?.toolStatus ?? '',
  })),
  elapsedSeconds: row.elapsed?.seconds,
  elapsedInterrupted: row.elapsed?.interrupted,
  elapsedHarness: row.elapsed?.harness,
  mailIcon: row.mail?.icon,
  mailByBot: row.mail?.byBot,
  mailTitle: row.mail?.title,
  mailAction: row.mail?.action,
  automationName: row.automation?.name,
}));

test('cached preview preserves block order, keys, markdown boundaries and presentation parity with live', async () => {
  const scope = { kind: 'turn', turnItemId: 't1' };
  const liveItems = [
    {
      itemId: 'hidden-start', sequence: 1, revision: 1, turnScope: scope,
      body: {
        kind: 'message', role: 'user',
        blocks: [{ type: 'text', text: 'internal turn start marker', presentation: 'provider-turn-start' }],
      },
    },
    {
      itemId: 'user-msg', sequence: 2, revision: 1, turnScope: scope,
      body: {
        kind: 'message', role: 'user',
        blocks: [
          { type: 'text', text: '# Heading' },
          { type: 'image-ref', name: 'shot.png', path: '/secret/shot.png' },
          { type: 'text', text: 'Check this screenshot' },
        ],
      },
    },
    {
      itemId: 'mixed-assistant', sequence: 3, revision: 1, turnScope: scope,
      body: {
        kind: 'message', role: 'assistant',
        blocks: [
          { type: 'text', text: 'Let me inspect.' },
          { type: 'tool-call', name: 'Read', callId: 'c1', state: 'completed', input: { command: 'token=SUPER_SECRET_1' } },
          { type: 'tool-result', name: 'Read', callId: 'c1', state: 'completed', output: 'RESULT_SECRET_2' },
          { type: 'text', text: 'All good now.' },
        ],
      },
    },
    {
      itemId: 'standalone-call', sequence: 4, revision: 1, turnScope: scope,
      body: {
        kind: 'tool-call', name: 'Bash', callId: 'c2', state: 'completed',
        input: { command: 'curl -H "Authorization: Bearer SECRET_3"' },
      },
    },
    {
      itemId: 'standalone-result', sequence: 5, revision: 1, turnScope: scope,
      body: {
        kind: 'tool-result', name: 'Bash', callId: 'c2', state: 'completed', exitCode: 1,
        output: 'STDERR_SECRET_4',
      },
    },
    {
      itemId: 'sys-hidden', sequence: 6, revision: 1,
      body: { kind: 'message', role: 'system', blocks: [{ type: 'text', text: 'internal boundary' }] },
    },
    {
      itemId: 'sys-pr', sequence: 7, revision: 1,
      body: {
        kind: 'message', role: 'system',
        blocks: [{ type: 'text', text: 'PR #42 merged', presentation: 'pull-request-event' }],
      },
    },
    {
      itemId: 'turn-1', sequence: 8, revision: 1,
      body: {
        kind: 'turn', turnId: 'turn-1', state: 'completed', outcome: 'success',
        startedAt: 10000, completedAt: 18500, userItemId: 'user-msg', harness: 'codex',
        contextUsage: { used: 12345 },
      },
    },
    {
      itemId: 'bot-note', sequence: 9, revision: 1,
      body: {
        kind: 'bot-item-note', by: 'bot', noteId: 'w10',
        entries: [{ event: 'commented', number: 12, title: 'Fix flash', text: 'Checked cache' }],
      },
    },
  ];

  let saved = '';
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'chat', 'e1', liveItems);
  await cache.flush();

  // Security & privacy: zero raw tool payloads, paths, credentials, contextUsage or raw note entries.
  assert.doesNotMatch(saved, /SUPER_SECRET_1|RESULT_SECRET_2|SECRET_3|STDERR_SECRET_4|\/secret\/|internal turn start|internal boundary|contextUsage|"entries"|exitCode/);

  // Idempotence: round-tripping restored items through ChatTailCache preserves identical output.
  const firstRestore = new ChatTailCache(saved).read('host', 'chat').items;
  let resaved = '';
  const cache2 = new ChatTailCache('', async value => { resaved = value; });
  cache2.write('host', 'chat', 'e1', firstRestore);
  await cache2.flush();
  const secondRestore = new ChatTailCache(resaved).read('host', 'chat').items;
  assert.deepEqual(shape(project(secondRestore)), shape(project(firstRestore)));

  // Parity check: cached frame-0 rows match live rows 1:1 in key, role, gap, grouping, status, elapsed and mail metadata.
  const cachedRows = project(firstRestore);
  const liveRows = project(liveItems);
  assert.deepEqual(shape(cachedRows), shape(liveRows));

  // Replacing cached frame with live page in KeyedDataSource keeps EVERY row instance mounted (no delete+add teardown).
  const timeline = new ChatTimeline();
  timeline.restorePreview('e1', firstRestore);
  const dataSource = new KeyedDataSource(row => row.key, sameTranscriptMessage);
  dataSource.replace(project(timeline.ordered()));
  const mounted = Array.from({ length: dataSource.totalCount() }, (_, i) => dataSource.getData(i));
  const events = [];
  dataSource.registerDataChangeListener({
    onDataAdd: index => events.push(['add', index]),
    onDataDelete: index => events.push(['delete', index]),
    onDataMove: (from, to) => events.push(['move', from, to]),
    onDataChange: index => events.push(['change', index]),
    onDataReloaded: () => events.push(['reload']),
  });

  timeline.reset({
    sessionId: 'chat', epoch: 'e1', items: liveItems, hasOlder: false, hasNewer: false,
    window: { oldest: { epoch: 'e1', sequence: 1 }, newest: { epoch: 'e1', sequence: 9 }, nextCursor: { epoch: 'e1', sequence: 9 } },
  }, 1);
  dataSource.replace(project(timeline.ordered()));

  assert.equal(dataSource.totalCount(), mounted.length);
  for (let i = 0; i < mounted.length; i++) {
    assert.equal(dataSource.getData(i), mounted[i], `row ${i} (${mounted[i].key}) should stay mounted`);
  }
  assert.ok(events.every(([kind]) => kind === 'change'), `expected only in-place updates, got ${JSON.stringify(events)}`);
});

test('ChatPane TextAreas hide scrollbars with comfortable padding and non-interactive tool header matches live height', () => {
  const pane = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
  const matches = [...pane.matchAll(/TextArea\([\s\S]*?(?=\n\s*(?:Row\(|this\.optionRow\())/g)];
  assert.equal(matches.length, 2, 'expected both queue-edit and goal TextArea widgets in ChatPane.ets');
  for (const match of matches) {
    assert.match(match[0], /\.barState\(BarState\.Off\)/);
    assert.match(match[0], /\.padding\(\{\s*left:\s*12,\s*right:\s*12,\s*top:\s*8,\s*bottom:\s*8\s*\}\)/);
  }
  const message = readFileSync(new URL('../entry/src/main/ets/ui/ChatMessage.ets', import.meta.url), 'utf8');
  assert.match(message, /this\.compactHeader\(false\)\s*\}\.width\('100%'\)\.constraintSize\(\{ minHeight: 36 \}\)/);
});

test('status turnLifecycle items preserve elapsed rows without leaking status text or context payloads', async () => {
  const items = [
    {
      itemId: 'u1', sequence: 1, revision: 1,
      body: { kind: 'message', role: 'user', blocks: [{ type: 'text', text: 'Run check' }] },
    },
    {
      itemId: 'a1', sequence: 2, revision: 1, turnScope: { kind: 'turn', turnItemId: 's1' },
      body: { kind: 'message', role: 'assistant', blocks: [{ type: 'text', text: 'Done' }] },
    },
    {
      itemId: 's1', sequence: 3, revision: 1,
      body: {
        kind: 'status', text: 'SECRET_STATUS_TEXT', harness: 'claude',
        turnLifecycle: {
          turnId: 'tl-1', state: 'completed', outcome: 'success',
          startedAt: 2000, completedAt: 7000, userItemId: 'u1',
          contextUsage: { used: 999 },
        },
      },
    },
    {
      itemId: 's-running', sequence: 4, revision: 1,
      body: {
        kind: 'status',
        turnLifecycle: { turnId: 'tl-2', state: 'running', startedAt: 8000 },
      },
    },
  ];
  let saved = '';
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'chat', 'e1', items);
  await cache.flush();
  assert.doesNotMatch(saved, /SECRET_STATUS_TEXT|contextUsage|tl-2/);
  const cached = new ChatTailCache(saved).read('host', 'chat').items;
  assert.deepEqual(shape(project(cached)), shape(project(items)));
});

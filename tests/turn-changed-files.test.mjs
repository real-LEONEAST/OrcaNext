import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { chatSections, resolveWorkspaceDiffPath } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

function toEntries(items) {
  return items.map((item, sequence) => ({
    item: { revision: 1, sequence, ...item },
    sections: chatSections(item.body),
  }));
}

test('aggregates editPatch, tool diffs, and standalone diffs at the end of each turn', () => {
  const entries = toEntries([
    {
      itemId: 'u1',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: { kind: 'message', role: 'user', text: 'Fix scrubber' },
    },
    {
      itemId: 'c1',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: { kind: 'tool-call', callId: 'e1', name: 'edit_file', state: 'completed' },
    },
    {
      itemId: 'r1',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: {
        kind: 'tool-result',
        callId: 'e1',
        state: 'completed',
        editPatch: {
          filePath: '/D:/Project/OrcaNext/entry/src/main/ets/ui/models/ChatTurnScrubber.ets',
          hunks: [{ oldStart: 10, oldLines: 1, newStart: 10, newLines: 1, lines: ['-old', '+new'] }],
        },
      },
    },
    {
      itemId: 'r2',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: {
        kind: 'tool-result',
        state: 'completed',
        editPatch: {
          filePath: '/D:/Project/OrcaNext/entry/src/main/ets/ui/ChatTurnScrubber.ets',
          hunks: [{ oldStart: 20, oldLines: 1, newStart: 20, newLines: 1, lines: ['-a', '+b'] }],
        },
      },
    },
    {
      itemId: 'r3',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: {
        kind: 'diff',
        path: 'D:\\Project\\OrcaNext\\tests\\chat-turn-scrubber.test.mjs',
        patch: '@@ -1,3 +1,3 @@\n-x1\n-x2\n-x3\n+y1\n+y2\n+y3',
      },
    },
    {
      itemId: 'r4',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: {
        kind: 'diff',
        path: 'd:/Project/OrcaNext/tests/chat-turn-scrubber.test.mjs',
        patch: '@@ -10,2 +10,2 @@\n-z1\n-z2\n+w1\n+w2',
      },
    },
    {
      itemId: 'a1',
      turnScope: { kind: 'turn', turnItemId: 't1' },
      body: { kind: 'message', role: 'assistant', text: 'Done updating scrubber.' },
    },
  ]);

  const rows = transcriptRows(entries);
  const withChanges = rows.filter(row => row.changedFiles?.length);
  assert.equal(withChanges.length, 1);
  assert.equal(withChanges[0].itemId, 'a1');
  assert.deepEqual(
    withChanges[0].changedFiles.map(file => [file.fileName, file.dirPath, file.additions, file.deletions]),
    [
      ['ChatTurnScrubber.ets', '/D:/Project/OrcaNext/entry/src/main/ets/ui/models/', 1, 1],
      ['ChatTurnScrubber.ets', '/D:/Project/OrcaNext/entry/src/main/ets/ui/', 1, 1],
      ['chat-turn-scrubber.test.mjs', 'D:/Project/OrcaNext/tests/', 5, 5],
    ],
  );
  assert.match(withChanges[0].changedFiles[2].patch, /\+y3/);
  assert.match(withChanges[0].changedFiles[2].patch, /\+w2/);
});

test('keeps turns separate without turnScope and attaches to elapsed or activity row when no reply follows', () => {
  const entries = toEntries([
    { itemId: 'u1', body: { kind: 'message', role: 'user', text: 'First turn' } },
    {
      itemId: 'd1',
      body: { kind: 'diff', path: 'src/a.ets', patch: '@@ -1 +1 @@\n-a\n+b' },
    },
    { itemId: 'a1', body: { kind: 'message', role: 'assistant', text: 'First reply' } },
    { itemId: 'u2', body: { kind: 'message', role: 'user', text: 'Second turn' } },
    {
      itemId: 't2',
      body: { kind: 'turn', turnId: 't2', userItemId: 'u2', state: 'completed', startedAt: 1000, completedAt: 6000 },
    },
    {
      itemId: 'd2',
      turnScope: { kind: 'turn', turnItemId: 't2' },
      body: { kind: 'diff', path: 'src/b.ets', patch: '@@ -1,2 +1,1 @@\n-one\n-two\n+three' },
    },
  ]);

  const rows = transcriptRows(entries);
  const firstReply = rows.find(row => row.itemId === 'a1');
  assert.deepEqual(firstReply.changedFiles.map(f => f.path), ['src/a.ets']);

  const elapsed = rows.find(row => row.elapsed);
  assert.deepEqual(elapsed.changedFiles.map(f => [f.path, f.additions, f.deletions]), [['src/b.ets', 1, 2]]);
  assert.equal(rows.filter(row => row.changedFiles?.length).length, 2);
});

test('ignores user diffs and markdown fenced diff examples', () => {
  const entries = toEntries([
    {
      itemId: 'u1',
      body: { kind: 'message', role: 'user', text: '```diff\n--- a/x.ts\n+++ b/x.ts\n@@ -1 +1 @@\n-1\n+2\n```' },
    },
    {
      itemId: 'a1',
      body: {
        kind: 'message',
        role: 'assistant',
        text: 'Example:\n```diff\n--- a/demo.ts\n+++ b/demo.ts\n@@ -1 +1 @@\n-old\n+new\n```',
      },
    },
  ]);
  const rows = transcriptRows(entries);
  assert.equal(rows.some(row => row.changedFiles?.length), false);
});

test('counts editPatch falling back to raw path and detects changedFiles updates in sameTranscriptMessage', () => {
  const base = toEntries([
    {
      itemId: 't1',
      body: {
        kind: 'tool-result',
        state: 'completed',
        path: 'src/fallback.ets',
        editPatch: { hunks: [{ oldStart: 1, oldLines: 1, newStart: 1, newLines: 1, lines: ['-a', '+b'] }] },
      },
    },
    { itemId: 'a1', body: { kind: 'message', role: 'assistant', text: 'ok' } },
  ]);
  const rowsA = transcriptRows(base);
  const rowsB = transcriptRows(base);
  assert.equal(rowsA[1].changedFiles[0].path, 'src/fallback.ets');
  assert.equal(sameTranscriptMessage(rowsA[1], rowsB[1]), true);

  const mutated = {
    ...rowsB[1],
    changedFiles: [{ ...rowsB[1].changedFiles[0], additions: 2 }],
  };
  assert.equal(sameTranscriptMessage(rowsA[1], mutated), false);
});

test('resolveWorkspaceDiffPath normalizes relative and absolute worktree paths safely', () => {
  const root = 'D:\\Project\\OrcaNext';
  assert.equal(resolveWorkspaceDiffPath('entry/src/main/ets/ui/ChatPane.ets', root),
    'entry/src/main/ets/ui/ChatPane.ets');
  assert.equal(resolveWorkspaceDiffPath('/D:/Project/OrcaNext/entry/src/main/ets/ui/ChatPane.ets', root),
    'entry/src/main/ets/ui/ChatPane.ets');
  assert.equal(resolveWorkspaceDiffPath('D:\\Project\\OrcaNext\\tests\\a.test.mjs', root),
    'tests/a.test.mjs');
  assert.equal(resolveWorkspaceDiffPath('/D:/OtherRepo/secret.ts', root), '');
  assert.equal(resolveWorkspaceDiffPath('../outside.ts', root), '');
});

test('TurnChangedFilesCard and ChatMessage wire up the card cleanly', () => {
  const card = read('entry/src/main/ets/ui/TurnChangedFilesCard.ets');
  const message = read('entry/src/main/ets/ui/ChatMessage.ets');
  assert.match(card, /chat_turn_files_changed/);
  assert.match(card, /chat_turn_file_changed_one/);
  assert.match(card, /MAX_COLLAPSED_FILES = 5/);
  assert.match(card, /chat_turn_show_more_files/);
  assert.match(card, /chat_turn_show_more_file_one/);
  assert.match(card, /orca_status_done/);
  assert.match(card, /orca_status_failed/);
  assert.match(card, /showClose:\s*true/);
  assert.match(card, /\.scrollBar\(BarState\.Off\)/);
  assert.match(message, /TurnChangedFilesCard\(/);
  assert.match(message, /changedFiles\?\.length/);
});

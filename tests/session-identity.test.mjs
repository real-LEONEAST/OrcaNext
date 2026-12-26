import test from 'node:test';
import assert from 'node:assert/strict';
import { agentActivityRows, chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { resolveSessionBot } from '../entry/src/main/ets/ui/models/SessionIdentity.ets';

function session(hostId, worktreeId, parentPaneKey) {
  return agentActivityRows(hostId, 'Desktop', {
    worktrees: [{ worktreeId, repoId: 'project', displayName: 'Home', path: '/home',
      agents: [{ paneKey: chatPaneKey('session'), parentPaneKey, conversationName: 'Home',
        state: 'working', agentType: 'codex', model: 'same-model' }] }]
  })[0];
}

function entry(hostId, folderWorkspaceId, id = 'shared') {
  return { hostId, bot: { id, name: 'Home', agent: 'codex', folderWorkspaceId, avatar: 'upload:' + hostId } };
}

test('a folder session resolves only the unique matching Bot on its own desktop', () => {
  const a = entry('a', 'room');
  const b = entry('b', 'folder:room');
  const catalog = [b, entry('a', 'other', 'another'), a];
  assert.equal(resolveSessionBot(session('a', 'folder:room'), catalog), a.bot);
  assert.equal(resolveSessionBot(session('b', 'id:folder:room'), catalog), b.bot);
  assert.equal(resolveSessionBot(session('c', 'folder:room'), catalog), undefined);
  assert.equal(resolveSessionBot(session('a', 'folder:ROOM'), catalog), undefined);
});

test('only catalog ids can omit the folder prefix and all supported forms normalize', () => {
  for (const id of [' room ', 'folder:room', ' id:folder:room ']) {
    const candidate = entry('a', id);
    for (const target of ['folder:room', ' id:folder:room ']) {
      assert.equal(resolveSessionBot(session('a', target), [candidate]), candidate.bot);
    }
    for (const target of ['room', 'id:room', 'repo:room', 'folder:', 'id:folder:  ', 'folder: room']) {
      assert.equal(resolveSessionBot(session('a', target), [candidate]), undefined);
    }
  }
});

test('ambiguous, missing and invalid catalog matches fall back immediately', () => {
  const row = session('a', 'folder:room');
  const a = entry('a', 'room');
  const collision = entry('a', 'id:folder:room', 'different');
  assert.equal(resolveSessionBot(row, [a, collision]), undefined);
  assert.equal(resolveSessionBot(row, [collision, a]), undefined);
  assert.equal(resolveSessionBot(row, [entry('a', undefined), entry('a', ' ')]), undefined);
  assert.equal(resolveSessionBot(session('', 'folder:room'), [entry('', 'room')]), undefined);
  assert.equal(resolveSessionBot(row, []), undefined);
  assert.equal(resolveSessionBot(row, [a]), a.bot);
  assert.equal(resolveSessionBot(row, []), undefined);
});

test('Home, model and agent names cannot promote an ordinary checkout or a child pane to a Bot', () => {
  const catalog = [entry('a', 'room')];
  assert.equal(resolveSessionBot(session('a', 'room'), catalog), undefined);
  assert.equal(resolveSessionBot(session('a', 'folder:room', chatPaneKey('parent')), catalog), undefined);
  assert.equal(resolveSessionBot(session('a', 'folder:room', 'terminal-worker'), catalog), undefined);
  const row = session('a', 'folder:room');
  row.title = 'Other';
  row.agentType = 'claude';
  assert.equal(resolveSessionBot(row, catalog), catalog[0].bot);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { sidebarVisible, WorkspaceVisibility } from '../entry/src/main/ets/rpc/WorkspaceVisibility.ets';
import { workspaceActivity } from '../entry/src/main/ets/ui/models/WorkspacePresentation.ets';

const tree = { id: 'a', repoId: 'p', branch: 'feature' };
const sleep = { worktreeId: 'a', hasHostSidebarActivity: false, unread: true, agents: [{ state: 'done' }] };
const view = { hideSleepingWorkspaces: true };

test('the moon requires positive sleep evidence and never comes from age or a user-defined column', () => {
  const now = 1800000000000;
  const summary = (states, facts = {}) => workspaceActivity(
    states.map(status => ({ status, unread: false, time: 1 })), now, { ...tree, lastActivityAt: 1, ...facts });
  for (const states of [[], ['done'], ['idle'], ['unverifiable'], ['interrupted'], ['sleeping', 'idle']]) {
    assert.equal(summary(states, { workspaceStatus: 'sleeping', isArchived: true }).sleeping, false);
  }
  assert.equal(summary([], { hasHostSidebarActivity: false }).sleeping, true);
  assert.equal(summary([], { status: 'inactive' }).sleeping, true);
  assert.equal(summary(['sleeping'], { hasHostSidebarActivity: true }).sleeping, false);
  assert.equal(summary(['sleeping', 'asleep']).sleeping, true);
  assert.equal(summary(['monitoring'], { hasHostSidebarActivity: false }).sleeping, false);
  assert.equal(summary(['waiting', 'sleeping']).sleeping, false);
});

test('desktop sidebar activity overrides unread and stale agents, including active empty workspaces', () => {
  assert.equal(sidebarVisible(tree, sleep, view), false);
  assert.equal(sidebarVisible(tree, sleep, {}), true);
  assert.equal(sidebarVisible(tree, { worktreeId: 'a', hasHostSidebarActivity: true }, view), true);
  assert.equal(sidebarVisible(tree, { worktreeId: 'a', status: 'inactive' }, view), false);
  assert.equal(sidebarVisible(tree, { worktreeId: 'a', liveTerminalCount: 1 }, view), true);
  assert.equal(sidebarVisible(tree, undefined, view), true);
  // No session or agent is not evidence that the workspace was archived.
  assert.equal(sidebarVisible(tree, { worktreeId: 'a', agents: [] }, view), true);
  assert.equal(sidebarVisible(tree, { worktreeId: 'a', agents: [], isArchived: true }, view), false);
});

test('sleep exceptions never override explicit desktop filters', () => {
  const main = { ...tree, isMainWorktree: true };
  assert.equal(sidebarVisible(main, sleep, view), true);
  assert.equal(sidebarVisible(main, sleep, { ...view, alwaysShowDefaultBranchWorkspace: false }), false);
  assert.equal(sidebarVisible(main, sleep, { ...view, hideDefaultBranchWorkspace: true }), false);
  assert.equal(sidebarVisible(main, sleep, { ...view, filterRepoIds: ['other'] }), false);
  assert.equal(sidebarVisible(tree, { ...sleep, workspaceKind: 'folder-workspace' }, view), true);
});

test('worktree visibility isolates remote copies and reconnects and drops missing snapshot rows', () => {
  const cache = new WorkspaceVisibility();
  cache.setOptions(1, view);
  cache.setSnapshot(1, [sleep, { ...sleep, hostId: 'ssh:other', hasHostSidebarActivity: true }]);
  assert.equal(cache.visible(1, tree), false);
  assert.equal(cache.visible(2, tree), true);
  cache.setSnapshot(1, []);
  assert.equal(cache.visible(1, tree), true);
  cache.setSnapshot(2, [sleep]);
  assert.equal(cache.visible(2, tree), true);
});

test('a stale desktop selection of only hidden projects does not blank the workspace list', () => {
  const cache = new WorkspaceVisibility();
  const options = { filterRepoIds: ['hidden'] };
  cache.setOptions(1, options);
  cache.setProjects(1, [{ id: 'hidden', hiddenAt: 10 }]);
  assert.equal(cache.visible(1, tree), true);
  cache.setOptions(1, options);
  assert.equal(cache.visible(1, tree), true);
  cache.setProjects(1, [{ id: 'hidden', hiddenAt: 10 }, { id: 'hidden', executionHostId: 'ssh:other' }]);
  assert.equal(cache.visible(1, tree), false);
});

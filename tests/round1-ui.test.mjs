import assert from 'node:assert/strict';
import test from 'node:test';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';
import { PageRead } from '../entry/src/main/ets/ui/models/PageRead.ets';
import { recentWorktrees } from '../entry/src/main/ets/ui/models/RecentWorktrees.ets';
import { desktopTitleLayout, drawableInsets, fitsDesktopTitle, safeWindow, widthClass } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

function deferred() {
  const { promise, resolve, reject } = Promise.withResolvers();
  return { promise, resolve, reject };
}

test('catalog reads are scoped by computer, repository, connection epoch and request', async () => {
  const calls = [];
  const desktop = {
    state: 'connected', connectionEpoch: 1, activeTransport: 'lan',
    call(method, params, timeout) {
      const read = deferred();
      calls.push({ method, params, timeout, ...read });
      return read.promise;
    }
  };
  const rpc = new RuntimeRpc(desktop, {});
  const otherDesktop = new RuntimeRpc(desktop, {});
  const old = rpc.readWorktrees();
  const oldFailure = assert.rejects(old, /previous socket/);
  assert.equal(rpc.readWorktrees(), old);
  const scoped = rpc.readWorktrees('id:fixture-repo');
  const other = otherDesktop.readWorktrees();
  assert.notEqual(other, old);
  assert.equal(calls[0].timeout, 20_000);

  desktop.connectionEpoch++;
  desktop.activeTransport = 'relay';
  const current = rpc.readWorktrees();
  assert.notEqual(current, old);
  assert.equal(calls[3].timeout, 35_000);
  calls[0].reject(new Error('previous socket'));
  await oldFailure;
  assert.equal(rpc.readWorktrees(), current);
  const replaced = assert.rejects(current, /superseded/);
  const retry = rpc.readWorktrees(undefined, true);
  const value = { worktrees: [{ id: 'new' }], truncated: false };
  calls[4].resolve(value);
  assert.equal(await retry, value);
  calls[3].resolve({ worktrees: [{ id: 'old' }] });
  await replaced;
  calls[1].resolve({ worktrees: [] });
  calls[2].resolve({ worktrees: [] });
  await assert.rejects(scoped, /superseded/);
  await assert.rejects(other, /superseded/);
  assert.equal(rpc.cachedWorktrees(), value);
  assert.equal(rpc.cachedWorktrees('id:fixture-repo'), undefined);
  assert.equal(otherDesktop.cachedWorktrees(), undefined);
});

test('catalog controller commits worktrees before repo and keeps pending reads loading until failure', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const trees = new PageRead();
  const repos = new PageRead();
  const delayed = deferred();
  const phases = [];
  const results = [];
  const run = (read, operation, fetch, force = false) => read.ensure(1, operation, 7, true, force,
    fetch, value => results.push(value), state => phases.push([operation, state.phase]), () => 'retry');
  const repoTask = run(repos, 'repo.list', () => delayed.promise);
  await run(trees, 'worktree.list', async () => 'worktree');
  assert.deepEqual(results, ['worktree']);
  t.mock.timers.tick(3999);
  assert.equal(phases.at(-1)[1], 'ready');
  t.mock.timers.tick(1);
  assert.deepEqual(phases, [['repo.list', 'loading'], ['worktree.list', 'loading'], ['worktree.list', 'ready']]);

  const rejected = run(repos, 'repo.list', async () => { throw Error('fixture'); }, true);
  await rejected;
  assert.deepEqual(phases.at(-1), ['repo.list', 'failed']);
  await run(repos, 'repo.list', async () => 'repo', true);
  delayed.reject(Error('old attempt'));
  await repoTask;
  assert.deepEqual(results, ['worktree', 'repo']);
  assert.deepEqual(phases.at(-1), ['repo.list', 'ready']);
});

test('safe area combines edges and restores the bottom inset after a covering keyboard exits', () => {
  const system = { top: 30, bottom: 24, left: 2, right: 2 };
  const cutout = { top: 37, bottom: 0, left: 10, right: 3 };
  const navigation = { top: 0, bottom: 32, left: 0, right: 0 };
  const empty = { left: 0, top: 0, width: 0, height: 0 };
  const base = safeWindow(1060, 800, system, cutout, navigation, empty);
  assert.deepEqual(base, {
    top: 37, bottom: 32, left: 10, right: 3, width: 1047, height: 731, bottomSafeArea: 32, keyboardVisible: false
  });
  const keyboard = { left: 0, top: 500, width: 1060, height: 300 };
  assert.equal(safeWindow(1060, 800, system, cutout, navigation, keyboard).bottomSafeArea, 0);
  assert.equal(safeWindow(1060, 800, system, cutout, navigation, { ...keyboard, height: 200 }).bottomSafeArea, 32);
  assert.equal(safeWindow(1060, 800, system, cutout, navigation, empty).bottomSafeArea, 32);
  const fold = { left: 480, top: 0, width: 24, height: 800 };
  assert.equal(safeWindow(1060, 800, system, cutout, navigation, empty, fold).left, 504);
});

test('Pura X expanded window keeps full height without the fold crease', () => {
  const system = { top: 39, bottom: 0, left: 0, right: 0 };
  const cutout = { top: 39, bottom: 0, left: 0, right: 0 };
  const navigation = { top: 0, bottom: 28, left: 0, right: 0 };
  const empty = { left: 0, top: 0, width: 0, height: 0 };
  const metrics = safeWindow(440, 707, system, cutout, navigation, empty);
  assert.deepEqual(metrics, {
    top: 39, bottom: 28, left: 0, right: 0, width: 440, height: 640, bottomSafeArea: 28, keyboardVisible: false
  });
});

test('width classes use the full drawable height instead of a crease-shrunk one', () => {
  assert.equal(widthClass(939, 664), 'medium');
  assert.equal(widthClass(440, 707), 'compact');
});

test('a crease thicker than a third of the window collapses to a thin band', () => {
  const system = { top: 39, bottom: 0, left: 0, right: 0 };
  const cutout = { top: 39, bottom: 0, left: 0, right: 0 };
  const navigation = { top: 0, bottom: 28, left: 0, right: 0 };
  const empty = { left: 0, top: 0, width: 0, height: 0 };
  const huge = { left: 0, top: 150, width: 440, height: 400 };
  const metrics = safeWindow(440, 707, system, cutout, navigation, empty, huge);
  assert.ok(metrics.top - 39 <= 8);
  assert.ok(metrics.bottom - 28 <= 8);
  assert.ok(metrics.height >= 707 - 39 - 28 - 8);
});

test('native window decorations already outside the drawable area add no page padding', () => {
  const drawable = { left: 2, top: 40, width: 896, height: 660 };
  const empty = { left: 0, top: 0, width: 0, height: 0 };
  const top = { left: 0, top: 0, width: 900, height: 40 };
  const area = { top, left: empty, bottom: empty, right: empty };
  assert.deepEqual(drawableInsets(drawable, area), { top: 0, bottom: 0, left: 0, right: 0 });
  assert.equal(drawableInsets(drawable, { ...area, top: { ...top, height: 52 } }).top, 12);
});

test('desktop title reserves the native buttons only in its own row and falls back in narrow windows', () => {
  const buttons = { right: 12, top: 4, width: 120, height: 36 };
  const drawable = { left: 2, top: 2, width: 896, height: 698 };
  const insets = { top: 3, bottom: 0, left: 0, right: 6 };
  assert.deepEqual(desktopTitleLayout(900, drawable, insets, buttons), { height: 35, rightInset: 124 });
  assert.equal(desktopTitleLayout(900, { ...drawable, top: 40 }, insets, buttons), undefined);
  assert.equal(fitsDesktopTitle(720, buttons), true);
  assert.equal(fitsDesktopTitle(719, buttons), false);
  assert.equal(fitsDesktopTitle(900, { ...buttons, width: 0 }), false);
});

test('lazy list keeps row identity across inserts, removals, moves and content revisions', () => {
  const source = new KeyedDataSource(row => row.id);
  const a = { id: 'a', text: 'one' };
  const b = { id: 'b', text: 'two' };
  source.replace([a, b]);
  const stable = source.getData(0);
  const events = [];
  const listener = {
    onDataAdd: i => events.push(['add', i, source.getData(i).key]),
    onDataDelete: i => events.push(['delete', i, source.totalCount()]),
    onDataChange: i => events.push(['change', i, source.getData(i).value.text]),
    onDataMove: (from, to) => events.push(['move', from, to])
  };
  source.registerDataChangeListener(listener);
  source.registerDataChangeListener(listener);
  source.replace([b, { ...a, text: 'new' }, { id: 'c' }]);
  assert.equal(source.getData(1), stable);
  assert.deepEqual(events, [['move', 1, 0], ['change', 1, 'new'], ['add', 2, 'c']]);
  source.replace([stable.value]);
  assert.deepEqual(events.slice(3), [['delete', 2, 2], ['delete', 0, 1]]);
  assert.equal(source.getData(0), stable);
  source.unregisterDataChangeListener(listener);
  source.replace([]);
  assert.equal(events.length, 5);
});

test('Feed ranks connected worktrees across computers, deduplicates within one host and limits output', () => {
  const tree = (id, lastActivityAt, isArchived = false) => ({ id, lastActivityAt, isArchived });
  const recent = recentWorktrees([
    { hostId: 'fixture-a', online: true, worktrees: [tree('same', 8), tree('same', 12), tree('archived', 100, true),
      tree('other', 5), tree('old', 2), tree('oldest', 1)] },
    { hostId: 'fixture-b', online: true, worktrees: [tree('same', 15), tree('active', 10)] },
    { hostId: 'fixture-c', online: false, worktrees: [tree('offline', 99)] }
  ]);
  assert.deepEqual(recent.map(row => [row.hostId, row.worktree.id]), [
    ['fixture-b', 'same'], ['fixture-a', 'same'], ['fixture-b', 'active'], ['fixture-a', 'other'], ['fixture-a', 'old']
  ]);
});

test('Feed distinguishes same-named main worktrees with repository names from the matching host', () => {
  const main = (repoId, path) => ({
    id: `${repoId}::${path}`, repoId, path, isMainWorktree: true, displayName: 'main', branch: 'refs/heads/main'
  });
  const primary = {
    hostId: 'fixture-a', hostName: 'Fixture A', online: true,
    worktrees: [main('repo-a', '/fixtures/a'), main('repo-b', '/fixtures/b')],
    repos: [{ id: 'repo-a', displayName: 'Alpha' }]
  };
  const cached = { ...primary, repos: [...primary.repos, { id: 'repo-b', displayName: 'Beta' }] };
  assert.deepEqual(recentWorktrees([primary]).map(row => [row.title, row.repoName, row.subtitle]), [
    ['main', 'Alpha', 'Alpha'], ['main', 'b', 'b']
  ]);
  assert.deepEqual(recentWorktrees([cached]).map(row => row.subtitle), ['Alpha', 'Beta']);

  const other = { ...primary, hostId: 'fixture-b', worktrees: [main('repo-a', '/fixtures/c')],
    repos: [{ id: 'repo-a', displayName: 'Gamma' }] };
  assert.deepEqual(recentWorktrees([cached, other]).map(row => row.repoName), ['Alpha', 'Beta', 'Gamma']);
});

test('Feed formats branches and shows the desktop suffix only when at least two computers are paired', () => {
  const catalog = {
    hostId: 'fixture-a', hostName: 'Fixture A', online: true,
    worktrees: [
      { id: 'same', path: 'X:\\fixtures\\Alpha\\port-mapping\\', displayName: 'feat/port-mapping',
        branch: 'refs/heads/feat/port-mapping' },
      { id: 'different', path: '/fixtures/Beta/release/', name: 'Release fix', branch: 'refs/heads/fix/release' },
      { id: 'unbranched', path: '/fixtures/Gamma/scratch', displayName: 'Scratch' }
    ]
  };
  const subtitles = rows => rows.map(row => row.subtitle + row.hostSuffix);
  assert.deepEqual(subtitles(recentWorktrees([catalog])), ['Alpha', 'Beta · fix/release', 'Gamma']);

  const offline = { hostId: 'fixture-b', hostName: 'Fixture B', online: false, worktrees: [] };
  assert.deepEqual(subtitles(recentWorktrees([catalog, offline])), [
    'Alpha · Fixture A', 'Beta · fix/release · Fixture A', 'Gamma · Fixture A'
  ]);
});

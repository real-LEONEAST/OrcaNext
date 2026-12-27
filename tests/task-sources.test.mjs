import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as tick } from 'node:timers/promises';
import test from 'node:test';
import ts from 'typescript';
import { TasksRpc } from '../entry/src/main/ets/rpc/TasksRpc.ets';
import { parseWorkItemsReply, taskUiKey } from '../entry/src/main/ets/ui/models/Batch3Routes.ets';
import * as cache from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import * as model from '../entry/src/main/ets/ui/models/TaskSources.ets';
import * as filters from '../entry/src/main/ets/ui/models/TaskFilters.ets';

const { taskSources, taskLimit, selectTasks, TaskSources } = model;
const repo = (id, extra = {}) => ({ id, displayName: id, path: '/users/private/' + id, kind: 'git', ...extra });
const repos = n => Array.from({ length: n }, (_, i) => repo(String(i)));
const work = (number, extra = {}) => ({ number, type: 'pr', headSha: 'sha-' + number, ...extra });
const ok = (items, selector) => parseWorkItemsReply({ items }, selector);
const active = () => true;

test('catalog excludes non-Git and hidden rows, deduplicates sources and never labels by path or id', () => {
  const catalog = [
    repo('folder', { kind: 'folder' }), repo('hidden', { hiddenAt: 1 }), {}, null,
    repo('one', { displayName: '~' }), repo('one', { displayName: '~' }),
    repo('two', { displayName: 'same', path: '' }), repo('three', { displayName: 'same' }),
    repo('private', { displayName: 'D:\\users\\private' }), repo('unknown', { displayName: 'token=123' }),
    { id: ' ', path: ' ' }, { path: 'id:fake' }, { path: '/users/private/old' }
  ];
  const sources = taskSources('host', catalog);
  assert.deepEqual(sources.map(s => s.selector),
    ['id:one', 'id:two', 'id:three', 'id:private', 'id:unknown', '/users/private/old']);
  assert.ok(sources.every(s => s.available));
  assert.equal(sources[0].label, '~');
  assert.equal(new Set(sources.map(s => s.label)).size, sources.length);
  assert.doesNotMatch(sources.map(s => s.label).join(' '), /private|unknown|token|two|three|users/);
  assert.deepEqual(taskSources('host', catalog.toReversed()).map(s => s.label).sort(), sources.map(s => s.label).sort());
  assert.deepEqual(taskSources('host', catalog, '/users/private/one').map(s => s.selector), ['id:one']);
  assert.deepEqual(taskSources('host', catalog, 'id:three').map(s => s.selector), ['id:three']);
  assert.deepEqual(taskSources('host', catalog, 'id:absent'), []);
});

test('only unambiguous same-host paths and desktop-routable ids can be queried', () => {
  const catalog = [
    repo('local'), repo('ssh', { executionHostId: 'ssh:a' }), repo('connection', { connectionId: 'b' }),
    repo('local', { executionHostId: 'runtime:elsewhere' }), repo('different', { hostId: 'elsewhere' }),
    repo('bad', { executionHostId: 'ssh:x|y' }), repo('bad-escape', { executionHostId: 'ssh:%' }),
    repo('unknown', { executionHostId: 'other' }), repo('conflict', { executionHostId: 'ssh:a', connectionId: 'b' }),
    repo('', { path: '/remote', executionHostId: 'ssh:a' }),
    repo('', { path: 'C:/legacy' }), repo('other-id', { path: 'c:\\LEGACY', hiddenAt: 3 }),
    repo('collision'), repo('collision', { executionHostId: 'ssh:a' }),
    repo('', { path: '/old', hostId: 'pc' }), repo('', { path: '/old', hostId: 'pc' })
  ];
  const sources = taskSources('pc', catalog);
  const all = selectTasks(sources, '');
  assert.deepEqual(all.sources.map(s => s.selector), ['id:local', 'id:ssh', 'id:connection', '/old']);
  assert.equal(all.sources[2].executionHostId, 'ssh:b');
  assert.equal(sources.filter(s => !s.available).length, 10);
  assert.deepEqual(taskSources('pc', catalog, 'C:/legacy'), []);
  const twins = [repo('a', { hostId: 'elsewhere', path: '/foreign' }), repo('a', { path: '/here' })];
  assert.deepEqual(taskSources('pc', twins, '/foreign'), []);
  assert.deepEqual(taskSources('pc', twins, '/here').map(s => s.selector), ['id:a']);
  assert.deepEqual(selectTasks(sources, sources[1].key).sources, [sources[1]]);
  const lost = selectTasks(sources, taskSources('different-host', [repo('local')])[0].key);
  assert.equal(lost.reset, true);
  assert.equal(lost.key, '');
  assert.deepEqual(lost.sources, all.sources);
});

test('per-host budget is shared across page instances and never drops the 101st repository', async () => {
  assert.deepEqual([1, 2, 3, 4, 100, 101].map(taskLimit), [36, 36, 33, 25, 1, 1]);
  const starts = [];
  let running = 0;
  let peak = 0;
  const gate = Promise.withResolvers();
  const rpc = {
    async listWorkItems(selector, limit, query, page, refresh) {
      starts.push([selector, limit, query, page, refresh]);
      peak = Math.max(peak, ++running);
      await gate.promise;
      await tick();
      running--;
      return ok([work(1)], selector);
    }
  };
  const batches = [];
  const large = new TaskSources(taskSources('h', repos(101)), rpc);
  const small = new TaskSources(taskSources('h', repos(4)), rpc);
  const first = large.load('initial', active, snapshot => batches.push(snapshot));
  const second = small.load('refresh', active, () => {});
  assert.equal(starts.length, 4);
  assert.equal(await model.withTaskSlot('other', active, async () => 'independent'), 'independent');
  gate.resolve();
  await Promise.all([first, second]);
  assert.equal(peak, 4);
  assert.equal(starts.length, 105);
  assert.equal(starts.filter(([, limit, query, page, refresh]) => limit === 25 && !query && page === 1 && refresh).length, 4);
  assert.equal(starts.filter(([, limit, query, page, refresh]) => limit === 1 && !query && page === 1 && !refresh).length, 101);
  assert.ok(batches.length > 1 && batches.length < 101);
  assert.equal(batches[0].completed, 0);
  assert.equal(batches[1].rows.length, 1);
  assert.equal(batches.at(-1).completed, 101);
  assert.equal(batches.at(-1).rows.length, 101);
  assert.equal(batches.at(-1).hasMore, true);
});

test('stale workers and queued readers cannot dispatch more work or publish after invalidation', async () => {
  const gate = Promise.withResolvers();
  let calls = 0;
  let valid = true;
  const rpc = { async listWorkItems(selector) { calls++; await gate.promise; return ok([], selector); } };
  const pages = [];
  const launch = () => new TaskSources(taskSources('h', repos(12)), rpc)
    .load('initial', () => valid, snapshot => pages.push(snapshot));
  const a = launch();
  const b = launch();
  assert.equal(calls, 4);
  assert.deepEqual(pages.map(snapshot => snapshot.completed), [0, 0]);
  valid = false;
  gate.resolve();
  await Promise.all([a, b]);
  assert.equal(calls, 4);
  assert.equal(pages.length, 2);
  assert.equal(await model.withTaskSlot('h', active, async () => 'released'), 'released');
});

test('merge uses origin, kind and number, latest update wins, sort is independent of arrival order', async () => {
  const data = {
    'id:a': [work(7, { id: 'wire', updatedAt: 2, createdAt: 1 }), work(7, { updatedAt: 1, createdAt: 9 }),
      work(8, { createdAt: 2 }), work(7, { type: 'issue', createdAt: 1 })],
    'id:b': [work(7, { id: 'wire', createdAt: 1 }), work(2, { createdAt: 3 })]
  };
  async function read(delay, catalog = [repo('a'), repo('b')]) {
    let result;
    const feed = new TaskSources(taskSources('h', catalog), {
      async listWorkItems(selector) {
        if (selector === delay) await tick();
        return ok(data[selector], selector);
      }
    });
    await feed.load('initial', active, snapshot => { result = snapshot; });
    return result.rows;
  }
  const rows = await read('id:a');
  assert.deepEqual(rows, await read('id:b'));
  assert.deepEqual(rows.map(row => row.task.number), [2, 8, 7, 7, 7]);
  assert.equal(new Set(rows.map(row => row.id)).size, 5);
  assert.equal(rows.filter(row => row.task.id === 'wire').length, 2);
  assert.deepEqual(rows.slice(2).map(row => row.id), rows.slice(2).map(row => row.id).sort());
  const sample = rows.at(-1);
  assert.notEqual(sample.id, taskUiKey({ ...sample.source, hostId: 'b' }, sample.task));
  assert.notEqual(sample.id, taskUiKey({ ...sample.source, executionHostId: 'ssh:x' }, sample.task));
  assert.deepEqual((await read('', [repo('b')])).map(r => r.task.number), [7, 2]);
  delete data['id:b'][0].createdAt;
  assert.deepEqual((await read('')).map(r => r.task.number), [8, 7, 7, 7, 2]);
});

test('page cursors advance independently and retry only the failed page, retaining good halves and other sources', async () => {
  const calls = [];
  const feed = new TaskSources(taskSources('h', repos(3)), new TasksRpc({
    async call(method, params, timeout) {
      calls.push([method, params, timeout]);
      const { repo, page, limit, noCache } = params;
      if (repo === 'id:2') return { items: [work(2)] };
      if (repo === 'id:1') return noCache ? { items: [work(8, { type: 'issue' })] } :
        { items: [work(4)], errors: { issues: { message: 'secret' } } };
      if (page === 1) return { items: Array.from({ length: limit }, (_, i) => work(i + 1)) };
      if (!noCache) throw Object.assign(new Error('secret'), { code: 'timeout' });
      return { items: [work(1, { updatedAt: 123 }), work(34)] };
    }
  }));
  let result;
  const load = (kind, key) => feed.load(kind, active, snapshot => { result = snapshot; }, key);
  await load('initial');
  assert.equal(result.rows.length, 35);
  assert.equal(result.firstPage, true);
  assert.equal(result.hasMore, true);
  assert.equal(result.failures.length, 1);
  assert.doesNotMatch(JSON.stringify(result), /secret/);
  await load('retry', result.failures[0].source.key);
  assert.equal(result.rows.length, 36);
  assert.equal(result.failures.length, 0);
  await load('more');
  assert.equal(result.failures[0].page, 2);
  assert.equal(result.hasMore, false);
  assert.equal(result.rows.length, 36);
  await load('retry', result.failures[0].source.key);
  assert.equal(result.rows.length, 37);
  assert.equal(result.rows.find(r => r.task.number === 1).task.updatedAt, 123000);
  assert.equal(result.firstPage, false);
  assert.equal(result.hasMore, false);
  await load('more');
  assert.deepEqual(calls.map(([, p]) => [p.repo, p.page, p.noCache]), [
    ['id:0', 1, undefined], ['id:1', 1, undefined], ['id:2', 1, undefined],
    ['id:1', 1, true], ['id:0', 2, undefined], ['id:0', 2, true]
  ]);
  assert.ok(calls.every(([method, p, timeout]) =>
    method === 'github.listWorkItems' && timeout === 30000 && p.limit === 33 && !('wakeWslDistro' in p)));
});

// Execute the actual page lifecycle and event handlers without rendering ArkUI.
const pageCode = readFileSync(new URL('../entry/src/main/ets/ui/TasksPage.ets', import.meta.url), 'utf8');
const controller = pageCode.slice(pageCode.indexOf('export struct TasksPage'), pageCode.indexOf('  @Builder'))
  .replace('export struct', 'class').replace(/@Watch\('[^']+'\) |@(Prop|Require|State) /g, '') + '\n}';
const js = ts.transpileModule(controller, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
const bindings = { ...cache, ...model, ...filters, ConnectionState: { Connected: 'online' }, $r: key => key,
  localized: key => key, localizedArgs: (key, ...args) => [key, ...args].join(' ') };
const Page = Function(...Object.keys(bindings), js + '\nreturn TasksPage;')(...Object.values(bindings));

function host(catalog, read) {
  const calls = [];
  const rpc = {
    listRepos: async () => ({ repos: catalog }),
    tasks: new TasksRpc({ async call(method, params) { calls.push([method, params]); return read(method, params); } })
  };
  return { calls, rpc, state: 'online', connectionEpoch: 1 };
}

function mount(hosts, fixed = '') {
  const page = Object.assign(new Page(), {
    hostId: 'a', repo: fixed,
    service: {
      getHostSnapshot: id => hosts[id], rpcFor: id => hosts[id].rpc,
      observeHosts(fn) { fn(); return () => {}; }
    }
  });
  page.aboutToAppear();
  return page;
}

const visibleRows = page => page.groups.flatMap(group => group.rows);
function selectRepo(page, index) {
  page.openFilters();
  page.toggleRepo(page.catalog[index].key);
  page.applyFilters();
}

test('personal default, server-side tabs, same-number PR checks/cache, picker and fixed repository', async () => {
  const a = host([repo('folder', { kind: 'folder' }), ...repos(2)], (method, { repo, query }) => {
    if (method === 'github.prChecks') return [{ name: 'ci-' + repo }];
    if (query.includes('is:issue')) return { items: repo === 'id:1' ? [work(2, { type: 'issue' })] : [] };
    return { items: [work(7, { id: 'same' })] };
  });
  const page = mount({ a });
  await tick();
  assert.equal(page.repoLabel(), 'app.string.tasks_repo_all');
  assert.equal(page.filters.tab, 'forYou');
  assert.equal(page.catalog.length, 2);
  assert.equal(visibleRows(page).length, 3);
  assert.equal(a.calls.length, 6);
  assert.equal(page.groupTitle(page.groups[0]), 'app.string.tasks_filter_review_requested · 2');
  page.switchTab('issue');
  await tick();
  assert.deepEqual(visibleRows(page).map(row => row.task.repo), ['id:1']);
  page.switchTab('pr');
  await tick();
  const [first, second] = visibleRows(page);
  assert.notEqual(first.id, second.id);
  assert.equal(a.calls.length, 10);
  assert.deepEqual(a.calls.slice(6).map(([, p]) => p.query),
    ['is:issue is:open', 'is:issue is:open', 'is:pr is:open', 'is:pr is:open']);
  for (const row of [first, second, first]) {
    page.toggleItem(row);
    await tick();
    assert.equal(page.expandedId, row.id);
    assert.equal(page.checks[0].name, 'ci-' + row.task.repo);
  }
  assert.deepEqual(a.calls.slice(10).map(([, params]) => params.repo), ['id:0', 'id:1']);
  selectRepo(page, 1);
  await tick();
  assert.equal(page.filters.tab, 'pr');
  assert.equal(page.result.rows.length, 1);
  assert.ok(page.result.rows.every(row => row.task.repo === 'id:1'));
  assert.equal(page.checksCache.size, 0);
  assert.equal(a.calls.length, 13);
  a.rpc.listRepos = async () => ({ repos: repos(1) });
  await page.load('refresh');
  assert.equal(page.selectionReset, true);
  assert.deepEqual(page.filters.keys, []);
  assert.equal(a.calls.at(-1)[1].noCache, true);
  page.aboutToDisappear();
  const fixed = mount({ a }, '/users/private/0');
  await tick();
  fixed.openFilters();
  fixed.toggleRepo('foreign');
  fixed.resetDraft();
  fixed.applyFilters();
  assert.equal(fixed.repoLabel(), '0');
  assert.equal(fixed.result.rows.length, 1);
  assert.equal(a.calls.length, 17);
  fixed.aboutToDisappear();
});

test('selection during catalog refresh invalidates it, and stale checks cannot land on another host', async () => {
  const checks = Promise.withResolvers();
  const list = Promise.withResolvers();
  const prs = p => ({ items: p.query.includes('is:issue') ? [] : [work(7)] });
  const a = host(repos(2), (method, p) => method === 'github.prChecks' ? checks.promise : prs(p));
  const b = host(repos(1), (method, p) => method === 'github.prChecks' ? [{ name: 'new' }] : prs(p));
  const page = mount({ a, b });
  await tick();
  a.rpc.listRepos = () => list.promise;
  const old = page.load('refresh');
  assert.equal(page.refreshing, true);
  selectRepo(page, 0);
  await tick();
  list.resolve({ repos: [repo('wrong')] });
  await old;
  assert.equal(page.result.rows.length, 1);
  assert.equal(page.repoLabel(), '0');
  assert.equal(page.refreshing, false);
  const oldRow = visibleRows(page)[0];
  page.toggleItem(oldRow);
  assert.equal(page.checksLoading, true);
  page.hostId = 'b';
  page.hostChanged();
  assert.deepEqual(page.filters.keys, []);
  assert.equal(page.expandedId, '');
  assert.equal(page.checksLoading, false);
  await tick();
  page.toggleItem(oldRow);
  assert.equal(b.calls.length, 3);
  assert.equal(page.expandedId, '');
  page.toggleItem(visibleRows(page)[0]);
  await tick();
  checks.resolve([{ name: 'stale' }]);
  await tick();
  assert.deepEqual(page.checks.map(row => row.name), ['new']);
  assert.equal(page.checksCache.size, 1);
  page.aboutToDisappear();
  assert.equal(page.checksCache.size, 0);
});

test('reconnect, replaced RPC, offline and disappearing fence pending lists and reset loading flags', async () => {
  const pending = Promise.withResolvers();
  const a = host(repos(7), () => pending.promise);
  const page = mount({ a });
  await tick();
  assert.equal(a.calls.length, 4);
  a.connectionEpoch++;
  page.syncHost();
  const next = host([repo('next')], (_, p) => ({ items: p.query.includes('is:issue') ? [] : [work(3)] }));
  a.rpc = next.rpc;
  page.syncHost();
  pending.resolve({ items: [work(99)] });
  await tick();
  assert.equal(a.calls.length, 4);
  assert.equal(next.calls.length, 3);
  assert.equal(visibleRows(page)[0].task.repo, 'id:next');
  const late = Promise.withResolvers();
  a.rpc.listRepos = () => late.promise;
  const refresh = page.load('refresh');
  a.state = 'offline';
  page.syncHost();
  assert.equal(page.refreshing || page.loading || page.online, false);
  assert.equal(page.stale, true);
  assert.equal(visibleRows(page)[0].task.repo, 'id:next');
  page.toggleItem(visibleRows(page)[0]);
  assert.equal(page.expandedId, '');
  a.state = 'online';
  page.syncHost();
  page.aboutToDisappear();
  late.reject(new Error('C:/private'));
  await refresh;
  await tick();
  assert.equal(page.loading || page.refreshing, false);
  assert.equal(page.problem, '');
  assert.deepEqual(page.catalog, []);
});

test('manual refresh, failed source reads and offline remount retain a scoped read-only list', async () => {
  const pending = Promise.withResolvers();
  const a = host(repos(1), (_, p) => ({ items: p.query.includes('is:issue') ? [] :
    [work(5, { title: 'Known task', url: 'https://example.org/5' })] }));
  a.profile = { hostId: 'a', publicKeyB64: 'test-key' };
  const page = mount({ a });
  await tick();
  const before = page.groups;
  a.rpc.listRepos = () => pending.promise;
  const loading = page.load('refresh');
  assert.equal(page.groups, before);
  assert.equal(page.stale, true);
  pending.reject(Error('offline'));
  await loading;
  assert.equal(page.groups, before);
  a.state = 'offline';
  page.syncHost();
  assert.equal(page.groups, before);
  page.aboutToDisappear();
  const restored = mount({ a });
  await tick();
  assert.equal(visibleRows(restored)[0].task.title, 'Known task');
  assert.equal(visibleRows(restored)[0].task.url, '');
  assert.equal(restored.stale, true);
  restored.toggleItem(visibleRows(restored)[0]);
  assert.equal(restored.expandedId, '');
  a.profile.publicKeyB64 = 'replacement';
  restored.syncHost();
  await tick();
  assert.deepEqual(restored.groups, []);
  restored.aboutToDisappear();
  await cache.snapshots.clearAll();
});

test('distinguishes catalog errors, no queryable repos, unsupported, unauthorized, partial failure and empty pages', async () => {
  const a = host([], (_method, params) => {
    if (params.repo === 'id:empty') return { items: [] };
    throw Object.assign(new Error('private path'), { code: params.repo.slice(3) });
  });
  a.rpc.listRepos = async () => { throw new Error('C:/private'); };
  const page = mount({ a });
  await tick();
  assert.equal(page.problem, 'app.string.tasks_repo_list_failed');
  a.rpc.listRepos = async () => ({ repos: [repo('foreign', { executionHostId: 'runtime:x' })] });
  await page.load('refresh');
  assert.equal(page.unavailableCount(), 1);
  assert.equal(page.catalog[0].available, false);
  page.openFilters();
  page.toggleRepo(page.catalog[0].key);
  assert.deepEqual(page.draft.keys, []);
  page.switchTab('issue');
  await tick();
  assert.equal(page.result.total, 0);
  assert.equal(a.calls.length, 0);
  const failed = [repo('unauthorized'), repo('method_not_found'), repo('timeout')];
  a.rpc.listRepos = async () => ({ repos: failed });
  await page.load('refresh');
  assert.equal(page.result.successful, 0);
  assert.deepEqual(page.result.failures.map(f => page.failureLabel(f)), [
    'app.string.tasks_repo_unauthorized', 'app.string.tasks_repo_unsupported', 'app.string.tasks_repo_incomplete'
  ]);
  a.rpc.listRepos = async () => ({ repos: [...failed, repo('empty')] });
  await page.load('refresh');
  assert.equal(page.result.successful, 1);
  assert.equal(page.result.failures.length, 3);
  selectRepo(page, 3);
  await tick();
  assert.equal(page.result.successful, 1);
  assert.equal(page.result.failures.length, 0);
  assert.deepEqual(visibleRows(page), []);
  page.aboutToDisappear();
});

test('changes stay in a draft until Done, multi-repo selections and reset each dispatch just one generation', async () => {
  const a = host(repos(4), () => ({ items: [] }));
  const page = mount({ a });
  await tick();
  page.switchTab('pr');
  await tick();
  a.calls.length = 0;
  page.openFilters();
  assert.deepEqual(page.statuses().map(s => s.value), ['open', 'merged', 'closed']);
  page.toggleRepo(page.catalog[2].key);
  assert.equal(page.repoLabel(page.draft), '2');
  page.toggleRepo(page.catalog[0].key);
  assert.equal(page.repoLabel(page.draft), 'app.string.tasks_filter_selected_count 2');
  page.draft.sort = 'repository';
  page.draft.status = 'closed';
  assert.equal(page.repoLabel(), 'app.string.tasks_repo_all');
  assert.equal(page.filters.status, 'open');
  assert.equal(a.calls.length, 0);
  page.applyFilters();
  await tick();
  assert.equal(filters.taskBadge(page.filters), 3);
  assert.deepEqual(a.calls.map(([, p]) => [p.repo, p.limit, p.query]),
    [['id:0', 36, 'is:pr is:closed'], ['id:2', 36, 'is:pr is:closed']]);
  page.openFilters();
  page.draft.sort = 'newest';
  page.applyFilters();
  assert.equal(a.calls.length, 2);
  page.openFilters();
  page.resetDraft();
  page.openFilters(); // dismissed without applying
  assert.equal(page.draft.keys.length, 2);
  page.toggleRepo(page.catalog[1].key);
  page.toggleRepo(page.catalog[3].key);
  page.setAllTypes(true);
  assert.equal(page.repoLabel(page.draft), 'app.string.tasks_repo_all');
  assert.equal(a.calls.length, 2);
  page.applyFilters();
  await tick();
  assert.deepEqual(page.filters.keys, []);
  assert.equal(a.calls.length, 6);
  assert.ok(a.calls.slice(2).every(([, p]) => p.query === undefined && p.limit === 25));
  page.openFilters();
  page.resetDraft();
  assert.equal(a.calls.length, 6);
  page.applyFilters();
  await tick();
  assert.equal(page.filters.tab, 'pr');
  assert.equal(a.calls.length, 10);
  assert.ok(a.calls.slice(6).every(([, p]) => p.query === 'is:pr is:open'));
  page.switchTab('issue');
  page.openFilters();
  assert.deepEqual(page.statuses().map(s => s.value), ['open', 'closed']);
  page.aboutToDisappear();
});

test('300 ms debounce, immediate submit and clear, local personal search, length warning and stale search guard', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const slow = Promise.withResolvers();
  const a = host([repo('Web')], (_, { query }) => {
    if (query.endsWith('slow')) return slow.promise;
    if (query.includes('is:issue')) return { items: [work(9, { type: 'issue', title: 'Next',
      state: query.includes('is:closed') ? 'closed' : 'open' })] };
    return { items: [work(7, { title: 'Fix Bug' })] };
  });
  const page = mount({ a });
  await tick();
  assert.equal(a.calls.length, 3);
  page.editSearch('web BUG #7');
  t.mock.timers.tick(299);
  assert.equal(visibleRows(page).length, 2);
  t.mock.timers.tick(1);
  assert.deepEqual(visibleRows(page).map(row => row.task.number), [7]);
  page.editSearch('');
  assert.equal(visibleRows(page).length, 2);
  assert.equal(a.calls.length, 3);
  page.switchTab('issue');
  await tick();
  page.editSearch('s');
  t.mock.timers.tick(200);
  page.editSearch('slow');
  t.mock.timers.tick(299);
  assert.equal(a.calls.length, 4);
  t.mock.timers.tick(1);
  assert.equal(a.calls.at(-1)[1].query, 'is:issue is:open slow');
  page.editSearch('is:closed updated');
  page.submitSearch();
  assert.equal(a.calls.at(-1)[1].query, 'is:issue is:closed updated');
  await tick();
  slow.resolve({ items: [work(99, { type: 'issue' })] });
  await tick();
  t.mock.timers.tick(500);
  assert.equal(a.calls.length, 6);
  assert.equal(page.input, 'is:closed updated');
  assert.deepEqual(visibleRows(page).map(row => row.task.number), [9]);
  page.switchTab('pr');
  assert.equal(page.input, 'updated');
  assert.equal(a.calls.at(-1)[1].query, 'is:pr is:open updated');
  await tick();
  page.editSearch('y'.repeat(250));
  page.submitSearch();
  assert.equal(page.queryTooLong, true);
  assert.equal(a.calls.length, 7);
  page.editSearch('');
  assert.equal(page.queryTooLong, false);
  assert.equal(a.calls.at(-1)[1].query, 'is:pr is:open');
  await tick();
  assert.deepEqual(visibleRows(page).map(row => row.task.number), [7]);
  page.editSearch('after exit');
  page.aboutToDisappear();
  t.mock.timers.tick(500);
  assert.equal(a.calls.length, 8);
});

test('reach-end needs a user scroll and nonempty results, manual pagination remains available', async () => {
  const a = host(repos(1), (_, { query, page, limit }) => {
    if (!query.startsWith('review')) return { items: [] };
    return { items: Array.from({ length: limit }, (_, i) => work((page - 1) * limit + i + 1)) };
  });
  const page = mount({ a });
  await tick();
  page.reachEnd();
  assert.equal(a.calls.length, 3);
  page.scrolled = true;
  page.reachEnd();
  page.reachEnd();
  await tick();
  assert.equal(a.calls.length, 4);
  assert.equal(a.calls.at(-1)[1].page, 2);
  page.editSearch('nothing here');
  page.submitSearch();
  page.scrolled = true;
  page.reachEnd();
  assert.equal(a.calls.length, 4);
  assert.equal(page.result.hasMore, true);
  await page.load('more');
  assert.equal(a.calls.at(-1)[1].page, 3);
  assert.equal(a.calls.length, 5);
  page.aboutToDisappear();
});

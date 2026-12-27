import assert from 'node:assert/strict';
import { setImmediate as tick } from 'node:timers/promises';
import test from 'node:test';
import { TasksRpc } from '../entry/src/main/ets/rpc/TasksRpc.ets';
import {
  TaskFilters, taskBadge, taskGroups, taskLoadKey, taskQueries, taskQueryTooLong, withoutTaskPreset
} from '../entry/src/main/ets/ui/models/TaskFilters.ets';
import { TaskSources, selectTasks, taskSources } from '../entry/src/main/ets/ui/models/TaskSources.ets';

const filters = (tab = 'forYou', extra = {}) => Object.assign(new TaskFilters(), { tab }, extra);
const query = (tab, input, extra) => taskQueries(filters(tab, extra), input)[0].query;
const sources = (...ids) => taskSources('desktop', ids.map(id => ({ id, displayName: id })));
const pr = (number, extra = {}) => ({ number, type: 'pr', title: 'Build ' + number, state: 'open', ...extra });
const issue = (number, extra) => ({ ...pr(number, extra), type: 'issue' });
const items = (...items) => ({ items });

function listing(selected, config, read, search = '') {
  const calls = [];
  const snapshots = [];
  const rpc = new TasksRpc({ async call(method, params, timeout) {
    calls.push({ method, params, timeout });
    return read(params);
  } });
  const feed = new TaskSources(selected, rpc, taskQueries(config, search));
  return {
    calls, snapshots,
    async load(kind = 'initial', key = '') {
      await feed.load(kind, () => true, value => snapshots.push(value), key);
      return snapshots.at(-1);
    }
  };
}

test('preset scope, plain words, quoted qualifiers, apostrophes and advanced search respect user input', () => {
  assert.deepEqual(taskQueries(filters(), 'local only').map(q => q.query), [
    'review-requested:@me is:pr is:open', 'author:@me is:pr is:open', 'assignee:@me is:issue is:open'
  ]);
  assert.equal(query('issue', ''), 'is:issue is:open');
  assert.equal(query('issue', '   foo  bar  ', { status: 'closed' }), 'is:issue is:closed foo  bar');
  for (const status of ['open', 'closed', 'merged']) assert.equal(query('pr', '', { status }), 'is:pr is:' + status);
  assert.equal(query('pr', '', { allTypes: true }), '');
  assert.equal(query('forYou', 'plain text', { allTypes: true }), 'plain text');
  for (const text of ['"is:closed"', "'is:issue is:closed'", '"escaped \\" is:merged"', '12:30',
    'https://example.com/path', 'label:', '"is:closed no ending']) {
    assert.equal(query('issue', text), 'is:issue is:open ' + text);
  }
  assert.equal(query('issue', 'is:pr is:closed label:"needs fix"'), 'is:pr is:closed label:"needs fix"');
  assert.equal(query('pr', 'type:issue state:all'), 'type:issue state:all');
  assert.equal(query('pr', 'is:pr is:issue foo'), 'is:pr foo');
  assert.equal(query('pr', 'author:@me "is:closed"', { status: 'merged' }), 'is:pr author:@me "is:closed"');
  assert.equal(query('issue', "don't label:'is:pr here'"), "is:issue don't label:'is:pr here'");
  for (const advanced of ['review-requested:@me', 'reviewed-by:amy', 'is:draft', 'is:merged', 'state:merged']) {
    assert.equal(query('issue', advanced), 'is:pr ' + advanced);
  }
  assert.equal(query('issue', 'mentions:@me assignee:bob'), 'is:issue mentions:@me assignee:bob');
  assert.equal(withoutTaskPreset('type:issue label:"is:pr" "is:closed" is:open bug'), 'label:"is:pr" "is:closed" bug');
  const exact = 'x'.repeat(256 - 'is:issue is:open '.length);
  assert.equal(taskQueryTooLong(filters('issue'), exact), false);
  assert.equal(taskQueryTooLong(filters('issue'), exact + 'x'), true);
  assert.equal(taskQueryTooLong(filters('issue'), '😀'.repeat(120)), true);
});

test('repository scope normalizes empty/full selections, reports losses and counts dimensions once', () => {
  const catalog = sources('beta', 'alpha', 'gamma');
  const [b, a, g] = catalog.map(repo => repo.key);
  assert.deepEqual(selectTasks(catalog, []).keys, []);
  assert.deepEqual(selectTasks(catalog, [g, a, b, g]).keys, []);
  assert.deepEqual(selectTasks(catalog, [g, b]).keys, [b, g]);
  const lost = selectTasks(catalog, ['gone', a]);
  assert.equal(lost.lost, 1);
  assert.equal(lost.reset, false);
  assert.deepEqual(lost.sources, [catalog[1]]);
  assert.equal(selectTasks(catalog, ['gone']).reset, true);
  const config = filters('pr', { keys: [b, a], status: 'merged' });
  const draft = new TaskFilters(config);
  draft.keys.reverse();
  draft.sort = 'repository';
  assert.equal(taskBadge(config), 2);
  assert.equal(taskBadge(draft), 3);
  assert.deepEqual(config.keys, [b, a]);
  assert.equal(taskLoadKey(config, 'find'), taskLoadKey(draft, 'find'));
  assert.notEqual(taskLoadKey(config, 'find'), taskLoadKey(config, 'new'));
  assert.equal(taskLoadKey(filters(), 'foo'), taskLoadKey(filters(), 'bar'));
});

test('three streams share four slots and one budget per repo, priority and freshest content survive reordering', async () => {
  const selected = sources('Lib', 'Web', 'Net', 'Core');
  async function read(delayReview) {
    let peak = 0;
    let active = 0;
    const feed = listing(selected, filters(), async ({ repo, query }) => {
      peak = Math.max(peak, ++active);
      if (query.startsWith('review') === delayReview) await tick();
      active--;
      if (repo !== 'id:Lib') return items();
      if (query.startsWith('assignee')) return items(issue(1, { author: 'alex' }));
      if (query.startsWith('review')) return items(pr(1, { title: 'old', updatedAt: 1 }));
      return items(pr(1, { title: 'Latest patch', updatedAt: 2 }), pr(2, { createdAt: 600 }),
        pr(3, { mergeable: 'CONFLICTING', createdAt: 2 }), pr(4, { reviewDecision: 'CHANGES_REQUESTED', updatedAt: 3 }),
        pr(5, { checksSummary: { state: 'failure' }, createdAt: 4 }), pr(6, { state: 'draft', createdAt: 500 }));
    });
    const result = await feed.load();
    assert.equal(peak, 4);
    assert.equal(feed.calls.length, 12);
    assert.equal(result.total, 4);
    assert.equal(result.completed, 4);
    assert.ok(feed.calls.every(c => c.method === 'github.listWorkItems' && c.timeout === 30000 &&
      c.params.limit === 25 && c.params.page === 1 && !('sort' in c.params) && !('assignee' in c.params)));
    assert.equal(result.rows.length, 7);
    const groups = taskGroups(result.rows, filters(), '');
    assert.deepEqual(groups.map(g => g.stream), ['review', 'mine', 'assigned']);
    assert.equal(groups[0].rows[0].task.title, 'Latest patch');
    assert.deepEqual(groups[1].rows.map(row => row.task.number), [5, 4, 3, 2, 6]);
    assert.deepEqual(taskGroups(result.rows, filters(), 'LIB #1 Patch').map(g => g.stream), ['review']);
    assert.deepEqual(taskGroups(result.rows, filters(), 'alex'), []);
    return groups;
  }
  assert.deepEqual(await read(true), await read(false));
});

test('partial retries and duplicate-page exhaustion are scoped to the stream, not the displayed row', async () => {
  const feed = listing(sources('a'), filters(), ({ query, page, limit, noCache }) => {
    if (query.startsWith('assignee')) return items(issue(100));
    const full = Array.from({ length: limit }, (_, i) => pr(i + 1));
    if (query.startsWith('author') && !noCache && page === 1) {
      return { items: full, errors: { prs: { message: 'private' } } };
    }
    return { items: full };
  });
  let result = await feed.load();
  assert.equal(result.failures.length, 1);
  assert.equal(result.rows.length, 37);
  assert.equal(result.failures[0].stream, 'mine');
  assert.equal(result.failures[0].page, 1);
  assert.doesNotMatch(JSON.stringify(result), /private/);
  result = await feed.load('retry', result.failures[0].key);
  assert.equal(result.failures.length, 0);
  assert.equal(feed.calls.length, 4);
  assert.equal(feed.calls.at(-1).params.query, 'author:@me is:pr is:open');
  assert.equal(feed.calls.at(-1).params.noCache, true);
  const beforeMore = feed.snapshots.length;
  result = await feed.load('more');
  assert.ok(feed.snapshots.slice(beforeMore).every(s => s.rows.length === 37));
  assert.equal(feed.calls.length, 6);
  assert.ok(feed.calls.slice(4).every(c => c.params.page === 2 && c.params.limit === 36));
  assert.equal(result.rows.length, 37);
  assert.equal(result.hasMore, false);
});

test('cross-repo newest order holds older rows at full-page boundaries, repository order stays local', async () => {
  const config = filters('pr');
  const feed = listing(sources('Zulu', 'Alpha'), config, ({ repo, page, limit }) => {
    if (repo === 'id:Alpha') return items(pr(1, { createdAt: 10 }));
    if (page > 1) return items(pr(20, { createdAt: 20 }));
    return { items: Array.from({ length: limit }, (_, i) => pr(100 - i, { createdAt: 100 - i })) };
  });
  const first = await feed.load();
  assert.equal(first.newestBoundary, 65000);
  assert.equal(taskGroups(first.rows, config, '', first.newestBoundary)[0].rows.length, 36);
  config.sort = 'repository';
  assert.deepEqual(taskGroups(first.rows, config, '', first.newestBoundary).map(g => g.label), ['Alpha', 'Zulu']);
  const second = await feed.load('more');
  assert.equal(feed.calls.length, 3);
  assert.equal(second.newestBoundary, 0);
  assert.deepEqual(second.rows.slice(-2).map(r => r.task.number), [20, 1]);
});

test('old hosts never publish unscoped rows as personal, local fallback excludes merged but retains open drafts', async () => {
  const unfiltered = items(pr(1, { state: 'merged' }), pr(2, { state: 'closed', labels: ['bug'] }),
    pr(3, { state: 'draft' }), issue(4), pr(5));
  const mixed = listing(sources('old', 'new'), filters(), ({ repo, query }) => {
    if (repo === 'id:old') return items(pr(99));
    return query.startsWith('assignee') ? items(issue(100)) : items();
  });
  const result = await mixed.load();
  assert.ok(result.personalUnsupported);
  assert.deepEqual(result.rows.map(row => row.task.number), [100]);
  assert.ok(mixed.snapshots.every(snapshot => !snapshot.rows.some(row => row.task.number === 99)));
  assert.ok(mixed.calls.every(c => !!c.params.query));

  for (const [status, expected] of [['open', [5, 3]], ['merged', [1]], ['closed', [2]]]) {
    const feed = listing(sources('old'), filters('pr', { status }), () => unfiltered);
    const page = await feed.load();
    assert.equal(page.loadedOnly, true);
    assert.deepEqual(page.rows.map(row => row.task.number), expected);
    assert.deepEqual(feed.calls.map(c => c.params.query), ['is:pr is:' + status, undefined]);
  }
  const rejected = ({ query }) => {
    if (query) throw Object.assign(new Error("Unrecognized key 'query'"), { code: 'invalid_params' });
    return unfiltered;
  };
  const personal = listing(sources('old'), filters(), rejected);
  assert.ok((await personal.load()).personalUnsupported);
  assert.equal(personal.calls.length, 3);
  const viewer = listing(sources('old'), filters(), () => {
    throw Object.assign(new Error('@me is not supported'), { code: 'unsupported' });
  });
  assert.ok((await viewer.load()).personalUnsupported);
  assert.ok(viewer.calls.every(c => c.params.query));
  const rejectionInReply = listing(sources('old'), filters(), () =>
    ({ items: [], errors: { prs: { message: 'Unsupported query parameter' } } }));
  assert.ok((await rejectionInReply.load()).personalUnsupported);
  for (const [text, expected] of [['label:bug is:closed', [2]], ['old #5', [5]], ['author:@me', []]]) {
    const fallback = listing(sources('old'), filters('pr'), rejected, text);
    const page = await fallback.load();
    assert.equal(page.loadedOnly, true);
    assert.deepEqual(page.rows.map(row => row.task.number), expected);
  }
});

test('no broader read on method, auth, search syntax or network failure', async () => {
  for (const [code, expected] of [['method_not_found', 'unavailable'], ['unauthorized', 'unauthorized'],
    ['invalid_params', 'error'], ['timeout', 'error']]) {
    const feed = listing(sources('repo'), filters('pr'), () => {
      throw Object.assign(new Error('query syntax error'), { code });
    });
    const result = await feed.load();
    assert.equal(result.failures[0].status, expected);
    assert.equal(result.loadedOnly, false);
    assert.equal(feed.calls.length, 1);
  }
});

test('a single stream never reads or retains results beyond its 1000-item window', async () => {
  const feed = listing(sources('one'), filters('issue'), ({ limit, page }) =>
    ({ items: Array.from({ length: limit }, (_, i) => issue((page - 1) * limit + i + 1)) }));
  let page = await feed.load();
  while (page.hasMore && feed.calls.length < 30) page = await feed.load('more');
  assert.equal(feed.calls.length, 28);
  assert.equal(page.rows.length, 1000);
  assert.equal(page.hasMore, false);
});

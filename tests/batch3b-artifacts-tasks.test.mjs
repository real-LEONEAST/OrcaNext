import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { ArtifactsRpc } from '../entry/src/main/ets/rpc/ArtifactsRpc.ets';
import { TasksRpc } from '../entry/src/main/ets/rpc/TasksRpc.ets';
import {
  aggregateChecksState,
  artifactKind,
  artifactOpenMode,
  checkRunState,
  checkSummaryState,
  errorCodeOf,
  filterArtifacts,
  filterTasks,
  isDegradeCode,
  isUnauthorizedCode,
  parseArtifactAvailability,
  parseArtifactListReply,
  parsePublishedLink,
  parseTaskChecksReply,
  parseWorkItemsReply,
  safeHttpUrl,
  taskIndicatorLabel,
  taskIndicatorState,
  taskStateLabel,
  taskUiKey
} from '../entry/src/main/ets/ui/models/Batch3Routes.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

function rpcFailure(code, message = 'failed') {
  const error = new Error(message);
  error.code = code;
  return error;
}

function fakeSession(handler) {
  const calls = [];
  return {
    calls,
    async call(method, params, timeout, extend) {
      calls.push({ method, params, timeout, extend });
      return handler(method, params);
    }
  };
}

test('artifact availability/list/published link parsing degrades cleanly', () => {
  assert.deepEqual(parseArtifactAvailability(true), { status: 'available', message: '' });
  assert.equal(parseArtifactAvailability(false).status, 'disabled');
  assert.equal(parseArtifactAvailability(undefined).status, 'disabled');
  assert.equal(parseArtifactAvailability({ available: true }).status, 'available');

  const page = parseArtifactListReply({
    status: 'ok',
    value: {
      nextCursor: 'c2',
      artifacts: [
        {
          shareUrl: 'https://share.example/a',
          artifact: {
            slug: 'report', title: '周报', originalFileName: 'report.md',
            sourceContentType: 'text/markdown', updatedAt: 1700000000, expiresAt: '2027-01-01T00:00:00Z'
          }
        },
        { shareUrl: 'javascript:alert(1)', artifact: { slug: 'unsafe', title: 'Unsafe', sourceContentType: 'text/html' } },
        { shareUrl: 'https://share.example/x', artifact: { slug: '', title: 'missing slug' } }
      ]
    }
  });
  assert.equal(page.status, 'ok');
  assert.equal(page.nextCursor, 'c2');
  assert.equal(page.artifacts.length, 2);
  assert.equal(page.artifacts[0].slug, 'report');
  assert.equal(page.artifacts[0].updatedAt, 1700000000000);
  assert.equal(page.artifacts[0].shareUrl, 'https://share.example/a');
  assert.equal(page.artifacts[1].shareUrl, '');
  assert.equal(parseArtifactListReply({ status: 'disabled' }).status, 'disabled');
  assert.equal(parseArtifactListReply(undefined).status, 'unavailable');
  assert.equal(parseArtifactListReply({ status: 'upstream-error' }).status, 'unavailable');

  assert.equal(parsePublishedLink({ shareUrl: 'https://share.example/a' }), 'https://share.example/a');
  assert.equal(parsePublishedLink(null), '');
  assert.equal(parsePublishedLink({ shareUrl: 'file:///etc/passwd' }), '');

  assert.equal(artifactKind('text/markdown', 'x.md'), 'markdown');
  assert.equal(artifactKind('text/html', 'page.html'), 'html');
  assert.equal(artifactKind('text/plain', 'notes.txt'), 'text');
  assert.equal(artifactKind('application/pdf', 'a.pdf'), 'other');
  assert.equal(artifactOpenMode('markdown'), 'markdown');
  assert.equal(artifactOpenMode('html'), 'link');

  const rows = page.artifacts;
  assert.deepEqual(filterArtifacts(rows, '周报').map(row => row.slug), ['report']);
  assert.deepEqual(filterArtifacts(rows, 'REPORT').map(row => row.slug), ['report']);
  assert.deepEqual(filterArtifacts(rows, 'markdown').map(row => row.slug), ['report']);
  assert.equal(filterArtifacts(rows, 'nothing').length, 0);
});

test('artifact RPC wraps mobileAvailability/mobileList/getPublishedLink and old-host degrade', async () => {
  const session = fakeSession((method, params) => {
    if (method === 'artifacts.mobileAvailability') return true;
    if (method === 'artifacts.mobileList') {
      return {
        status: 'ok',
        value: {
          artifacts: [{
            shareUrl: 'https://share.example/a',
            artifact: { slug: 'a', title: 'A', originalFileName: 'a.md', sourceContentType: 'text/markdown', updatedAt: 100 }
          }]
        }
      };
    }
    if (method === 'artifacts.getPublishedLink') {
      assert.equal(params.sourceKey, 'src-1');
      return { shareUrl: 'https://share.example/published' };
    }
    return undefined;
  });
  const rpc = new ArtifactsRpc(session);
  assert.equal((await rpc.availability()).status, 'available');
  const list = await rpc.list();
  assert.equal(list.status, 'ok');
  assert.equal(list.artifacts[0].slug, 'a');
  assert.equal(await rpc.publishedLink('src-1'), 'https://share.example/published');
  assert.equal(await rpc.publishedLink('   '), '');
  assert.deepEqual(session.calls.map(call => call.method),
    ['artifacts.mobileAvailability', 'artifacts.mobileList', 'artifacts.getPublishedLink']);

  const old = new ArtifactsRpc(fakeSession(() => { throw rpcFailure('method_not_found'); }));
  assert.equal((await old.availability()).status, 'unavailable');
  assert.equal((await old.list()).status, 'unavailable');
  assert.equal(await old.publishedLink('src'), '');

  const denied = new ArtifactsRpc(fakeSession(() => { throw rpcFailure('unauthorized'); }));
  assert.equal((await denied.availability()).status, 'unavailable');
  const deniedList = await denied.list();
  assert.equal(deniedList.status, 'unavailable');
  assert.match(deniedList.message, /未授权/);

  const disabled = new ArtifactsRpc(fakeSession(() => ({ status: 'disabled' })));
  assert.equal(await disabled.publishedLink('src'), '');
});

test('work items and pr checks parsing handles malformed rows and degrade codes', async () => {
  const reply = {
    items: [
      {
        id: 'pr-1', type: 'pr', number: 12, title: 'Add tasks page', state: 'open',
        url: 'https://github.com/o/r/pull/12', updatedAt: '2026-01-01T00:00:00Z', createdAt: '2025-02-03T00:00:00Z',
        labels: ['ui', '', 'ship'], author: 'alice', headSha: 'abc123',
        prRepo: { owner: 'o', repo: 'r' },
        checksSummary: { state: 'success', total: 3, passed: 3, failed: 0, pending: 0, neutral: 0 }
      },
      { id: 7, type: 'issue', number: 4, title: 'Bug', state: 'closed', url: 'https://github.com/o/r/issues/4' },
      { type: 'pr', number: 0, title: 'bad number' },
      { type: 'pr', number: 9, title: 'bad url', url: 'javascript:x' }
    ],
    errors: { issues: { message: 'C:/private/path' } }
  };
  const page = parseWorkItemsReply(reply, 'C:/repo');
  assert.equal(page.status, 'ok');
  assert.equal(page.items.length, 3);
  assert.equal(page.items[0].type, 'pr');
  assert.equal(page.items[0].id, 'pr-1');
  assert.equal(page.items[0].createdAt, Date.UTC(2025, 1, 3));
  const source = { hostId: 'host', executionHostId: 'ssh:a', repoId: 'repo|one' };
  assert.deepEqual(JSON.parse(taskUiKey(source, page.items[0])), ['host', 'ssh:a', 'repo|one', 'pr', 12]);
  assert.equal(page.items[1].createdAt, 0);
  assert.equal(page.items[0].repo, 'C:/repo');
  assert.deepEqual(page.items[0].labels, ['ui', 'ship']);
  assert.equal(page.items[0].headSha, 'abc123');
  assert.equal(page.items[0].prRepo.owner, 'o');
  assert.equal(page.items[0].checksSummary.passed, 3);
  assert.equal(page.items[1].type, 'issue');
  assert.equal(page.items[1].id, '7');
  assert.equal(page.items[2].url, '');
  assert.equal(page.incomplete, true);
  assert.doesNotMatch(page.message, /private/);
  assert.equal(parseWorkItemsReply(undefined, 'x').status, 'unavailable');
  for (const malformed of [{}, { items: null }, { items: 'bad' }, { items: [{ number: 1.9 }] },
    { items: [], error: 'bad' }, { items: [], errors: { issues: {}, prs: {} } }]) {
    assert.equal(parseWorkItemsReply(malformed, 'x').status, 'error');
  }
  assert.deepEqual(parseWorkItemsReply({ items: [] }, 'x'), { status: 'ok', items: [], incomplete: false, message: '' });

  const checks = parseTaskChecksReply([
    { name: 'build', status: 'completed', conclusion: 'success', url: 'https://ci/1', checkRunId: 10 },
    { name: 'lint', status: 'in_progress', conclusion: null },
    { name: '', status: 'completed' }
  ]);
  assert.equal(checks.status, 'ok');
  assert.equal(checks.checks.length, 2);
  assert.equal(checks.checks[0].checkRunId, 10);
  assert.equal(parseTaskChecksReply(null).status, 'unavailable');
  assert.equal(parseTaskChecksReply({}).status, 'error');

  assert.equal(checkRunState('completed', 'success'), 'pass');
  assert.equal(checkRunState('completed', 'failure'), 'fail');
  assert.equal(checkRunState('queued', null), 'pending');
  assert.equal(checkRunState('in_progress', ''), 'pending');
  assert.equal(checkRunState('completed', 'skipped'), 'none');
  assert.equal(checkSummaryState('failure'), 'fail');
  assert.equal(checkSummaryState('none'), 'none');

  const pr = page.items[0];
  assert.equal(taskIndicatorState(pr, []), 'pass');
  assert.equal(taskIndicatorState({ ...pr, state: 'draft', checksSummary: undefined }, []), 'draft');
  assert.equal(taskIndicatorState({ ...pr, checksSummary: undefined }, [
    { name: 'a', status: 'completed', conclusion: 'success', url: '', checkRunId: 0, workflowRunId: 0 },
    { name: 'b', status: 'in_progress', conclusion: '', url: '', checkRunId: 0, workflowRunId: 0 }
  ]), 'pending');
  assert.equal(aggregateChecksState([
    { name: 'a', status: 'completed', conclusion: 'success', url: '', checkRunId: 0, workflowRunId: 0 },
    { name: 'b', status: 'completed', conclusion: 'timed_out', url: '', checkRunId: 0, workflowRunId: 0 }
  ]), 'fail');
  assert.equal(taskIndicatorLabel('pending'), '检查中');
  assert.equal(taskStateLabel('merged'), '已合并');

  assert.deepEqual(filterTasks(page.items, 'pr', '').map(item => item.number), [12, 9]);
  assert.deepEqual(filterTasks(page.items, 'issue', '').map(item => item.number), [4]);
  assert.deepEqual(filterTasks(page.items, 'all', 'alice').map(item => item.number), [12]);
  assert.deepEqual(filterTasks(page.items, 'all', '#4').map(item => item.number), [4]);
  assert.deepEqual(filterTasks(page.items, 'all', 'ship').map(item => item.number), [12]);

  assert.equal(isDegradeCode('unknown_method'), true);
  assert.equal(isDegradeCode('unauthorized'), false);
  assert.equal(isUnauthorizedCode('permission_denied'), true);
  assert.equal(isUnauthorizedCode('timeout'), false);
  assert.equal(errorCodeOf(rpcFailure('method_not_found')), 'method_not_found');
  assert.equal(safeHttpUrl('https://github.com/o/r'), 'https://github.com/o/r');
  assert.equal(safeHttpUrl('http://example.com/x'), 'http://example.com/x');
  assert.equal(safeHttpUrl('javascript:alert(1)'), '');
  assert.equal(safeHttpUrl('https://x.com/a b'), '');
});

test('tasks RPC calls github.listWorkItems/github.prChecks and degrades unauthorized/old hosts', async () => {
  const session = fakeSession((method, params) => {
    if (method === 'github.listWorkItems') {
      assert.equal(params.repo, 'C:/repo');
      assert.equal(params.limit, 30);
      assert.equal(params.query, undefined);
      assert.equal(params.noCache, true);
      return {
        items: [{ id: 'pr-1', type: 'pr', number: 5, title: 'PR', state: 'open', url: 'https://github.com/o/r/pull/5', headSha: 'sha' }]
      };
    }
    if (method === 'github.prChecks') {
      assert.equal(params.repo, 'C:/repo');
      assert.equal(params.prNumber, 5);
      assert.equal(params.headSha, 'sha');
      assert.equal(params.reason, 'visible');
      return [{ name: 'ci', status: 'completed', conclusion: 'success' }];
    }
    return undefined;
  });
  const rpc = new TasksRpc(session);
  const page = await rpc.listWorkItems('C:/repo', 30, '', 1, true);
  assert.equal(page.status, 'ok');
  assert.equal(page.items[0].headSha, 'sha');
  const checks = await rpc.prChecks('C:/repo', page.items[0], false);
  assert.equal(checks.status, 'ok');
  assert.equal(checks.checks[0].name, 'ci');
  assert.equal(checks.checks[0].conclusion, 'success');
  assert.deepEqual(session.calls.map(call => call.method), ['github.listWorkItems', 'github.prChecks']);

  assert.equal((await rpc.listWorkItems('  ')).status, 'unavailable');
  const issue = { ...page.items[0], type: 'issue' };
  assert.equal((await rpc.prChecks('C:/repo', issue)).status, 'unavailable');
  const noSha = { ...page.items[0], headSha: '' };
  assert.equal((await rpc.prChecks('C:/repo', noSha)).status, 'unavailable');

  const old = new TasksRpc(fakeSession(() => { throw rpcFailure('method_not_found'); }));
  const oldPage = await old.listWorkItems('C:/repo');
  assert.equal(oldPage.status, 'unavailable');
  const oldChecks = await old.prChecks('C:/repo', page.items[0]);
  assert.equal(oldChecks.status, 'unavailable');

  const denied = new TasksRpc(fakeSession(() => { throw rpcFailure('permission_denied'); }));
  const deniedPage = await denied.listWorkItems('C:/repo');
  assert.equal(deniedPage.status, 'unauthorized');
  assert.match(deniedPage.message, /未授权/);
  const deniedChecks = await denied.prChecks('C:/repo', page.items[0]);
  assert.equal(deniedChecks.status, 'error');

  const broken = new TasksRpc(fakeSession(() => { throw rpcFailure('timeout', 'private D:/secrets abc'); }));
  for (const result of [await broken.listWorkItems('C:/repo'), await broken.prChecks('C:/repo', page.items[0])]) {
    assert.equal(result.status, 'error');
    assert.doesNotMatch(result.message, /private|secrets|abc/);
  }
});

test('task RPC preserves full query tokens or rejects over-budget text before sending', async () => {
  const session = fakeSession(() => ({ items: [] }));
  const rpc = new TasksRpc(session);
  const text = 'is:pr label:"' + 'x'.repeat(242) + '"';
  assert.equal(text.length, 256);
  assert.equal((await rpc.listWorkItems('id:a', 36, ' ' + text + ' ', 2)).status, 'ok');
  assert.equal(session.calls[0].params.query, text);
  assert.equal(session.calls[0].params.page, 2);
  assert.equal((await rpc.listWorkItems('id:a', 36, text + 'x')).status, 'error');
  assert.equal(session.calls.length, 1);
});

test('PR checks follow the item selector, SHA and fork identity even with a stale caller selection', async () => {
  const session = fakeSession(() => []);
  const rpc = new TasksRpc(session);
  const prRepo = { owner: 'fork', repo: 'project', host: 'git.example' };
  const item = parseWorkItemsReply({ items: [{ type: 'pr', number: 7, headSha: 'abc', prRepo }] }, 'id:b').items[0];
  await rpc.prChecks('id:a', item);
  assert.deepEqual(session.calls, [{
    method: 'github.prChecks',
    params: { repo: 'id:b', prNumber: 7, headSha: 'abc', prRepo, reason: 'visible', noCache: undefined },
    timeout: 30000, extend: false
  }]);
});

test('Batch 3a scope untouched and new pages/RPC wiring is present', () => {
  const runtime = read('entry/src/main/ets/rpc/RuntimeRpc.ets');
  assert.match(runtime, /readonly artifacts: ArtifactsRpc;/);
  assert.match(runtime, /readonly tasks: TasksRpc;/);
  assert.match(runtime, /this\.artifacts = new ArtifactsRpc\(session\);/);
  assert.match(runtime, /this\.tasks = new TasksRpc\(session\);/);

  const artifactsPage = read('entry/src/main/ets/ui/ArtifactsPage.ets');
  assert.match(artifactsPage, /PageTitle\(\{ title: localized\(\$r\('app\.string\.nav_artifacts'\)\)/);
  assert.match(artifactsPage, /ui_refresh_cw/);
  assert.match(artifactsPage, /FloatingSearchBar\(/);
  assert.match(artifactsPage, /GroupedCard\(\)/);
  assert.match(artifactsPage, /GroupedDivider\(/);
  assert.match(artifactsPage, /ui_layers/);
  assert.match(artifactsPage, /ui_file_text/);
  assert.match(artifactsPage, /MarkdownText\(\{ source: this\.markdownContent\(\), isDocumentPreview: true \}\)/);
  assert.match(artifactsPage, /pasteboard\.getSystemPasteboard\(\)\.setData/);
  assert.match(artifactsPage, /ohos\.want\.action\.viewData/);
  assert.match(artifactsPage, /startAbility/);

  const tasksPage = read('entry/src/main/ets/ui/TasksPage.ets');
  assert.match(tasksPage, /PageTitle\(\{ title: '任务'/);
  assert.match(tasksPage, /SegmentedControl\(/);
  assert.match(tasksPage, /WorkingSpinnerRing\(/);
  assert.match(tasksPage, /SemanticStatusDot\(/);
  assert.match(tasksPage, /GroupedCard\(\)/);
  assert.match(tasksPage, /GroupedDivider\(/);
  assert.match(tasksPage, /prChecks\(/);
  assert.match(tasksPage, /ohos\.want\.action\.viewData/);

  const home = read('entry/src/main/ets/ui/HomePage.ets');
  assert.match(home, /onOpenTasks: \(\(\) => void\) \| undefined = undefined;/);
  assert.match(home, /if \(this\.onOpenTasks\) \{/);
  assert.match(home, /if \(this\.onOpenTasks\) \{\s*this\.onOpenTasks\(\);/);

  const botFiles = read('entry/src/main/ets/ui/BotFilesPane.ets');
  assert.match(botFiles, /FloatingSearchBar\(/);
  assert.match(botFiles, /GroupedCard\(\)/);
  assert.match(botFiles, /GroupedDivider\(\{ insetStart: DIVIDER_INSET_ICON \}\)/);
  assert.match(botFiles, /ui_file_text/);
  assert.match(botFiles, /\$r\('sys\.symbol\.folder'\)/);
  assert.match(botFiles, /id:folder:|botFolderWorktreeTarget/);
  assert.doesNotMatch(botFiles, /Search\(\{ value: this\.query/);
  assert.match(botFiles, /this\.wide \? 16 : 74 \+ Math\.max\(0, this\.bottomInset\)/);
});

test('artifact detail resolves one validated primary link, dedupes identical URLs and only lists a distinct second link', () => {
  const page = read('entry/src/main/ets/ui/ArtifactsPage.ets');
  const methods = ['primaryLink', 'secondaryLink', 'linkHost'].map(name => {
    const match = page.match(new RegExp('^  private ' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  });
  const js = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Page = Function('safeHttpUrl', js + '\nreturn Page')(safeHttpUrl);
  const sheet = (detailLink, shareUrl) => Object.assign(new Page(), { detailLink, selected: { shareUrl } });
  const row = shareUrl => ({ shareUrl });

  const distinct = sheet('https://detail.example/a', 'https://share.example/a');
  assert.equal(distinct.primaryLink(row('https://share.example/a')), 'https://detail.example/a');
  assert.equal(distinct.secondaryLink(row('https://share.example/a')), 'https://share.example/a');
  assert.equal(distinct.linkHost(distinct.primaryLink(row(''))), 'detail.example');

  const same = sheet('https://share.example/a', 'https://share.example/a');
  assert.equal(same.primaryLink(row('https://share.example/a')), 'https://share.example/a');
  assert.equal(same.secondaryLink(row('https://share.example/a')), '');

  const unsafeDetail = sheet('javascript:alert(1)', 'https://share.example/a');
  assert.equal(unsafeDetail.primaryLink(row('https://share.example/a')), 'https://share.example/a');
  assert.equal(unsafeDetail.secondaryLink(row('https://share.example/a')), '');

  const none = sheet('', 'file:///etc/passwd');
  assert.equal(none.primaryLink(row('file:///etc/passwd')), '');
  assert.equal(none.secondaryLink(row('file:///etc/passwd')), '');
  assert.equal(none.linkHost(''), '');

  assert.match(page, /IconButton\(\{\s*glyph: \$r\('app\.media\.ui_external_link'\)[\s\S]*?this\.openExternal\(this\.primaryLink\(row\)\)/);
  assert.match(page, /if \(this\.secondaryLink\(row\)\) \{\s*this\.actions\(this\.secondaryLink\(row\)\)/);
  assert.doesNotMatch(page, /this\.actions\(this\.detailLink\)/);
  assert.doesNotMatch(page, /Button\('在浏览器打开原始链接'/);
  assert.equal((page.match(/this\.openExternal\(/g) ?? []).length, 2);
  assert.match(page, /safeHttpUrl\(row\.shareUrl\)/);
  assert.match(page, /MarkdownText\(\{ source: this\.markdownContent\(\), isDocumentPreview: true \}\)/);
});

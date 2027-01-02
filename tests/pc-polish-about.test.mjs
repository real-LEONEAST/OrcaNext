import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import {
  DEFAULT_REORDERABLE_TABS as order, normalizeHiddenTabs, parseHiddenTabs, parseTabOrder,
  resolveCompactBottomTabs, resolveMoreSheetTabs, resolveRailTabs, serializeTabOrder, toggleTabVisibility
} from '../entry/src/main/ets/ui/models/TabOrder.ets';
import { selectedNavigationTab } from '../entry/src/main/ets/ui/models/WideNavigation.ets';
import { resolveDesktopTitleLayout, widthClass } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';
import { stripCellWidth, stripFadeStops } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';
import {
  APP_AUTHOR, APP_AUTHOR_NAME, APP_AUTHOR_URL, APP_QINGQI_STORE, APP_RELEASES, APP_REPOSITORY, APP_STORE,
  APP_UPSTREAM_REPO, LATEST_RELEASE_API, compareVersions, parseRelease
} from '../entry/src/main/ets/ui/models/AppRelease.ets';
import { parseInline, parseMarkdown } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { BOTS_ITEMS, ITEM_QUESTION_ID } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { botItemNoteUpdate, pendingItemQuestion } from '../entry/src/main/ets/rpc/BotItemMail.ets';
import {
  BotAskSession, canReadInlineAsk, inlineAskMatches
} from '../entry/src/main/ets/ui/models/BotAskSession.ets';
import { decisionDraft, pickDecision, typeDecision } from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8')
  .replaceAll('\r', '');
const index = read('pages/Index').split('struct Index {')[1];
const $r = key => key.split('.').at(-1);
const localized = key => key;

// Run production event handlers against fake UI and network bindings.
function component(source, names, dependencies = {}) {
  const methods = names.map(name => {
    const result = source.match(new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(result, name);
    return result[0];
  });
  const code = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Function(...Object.keys(dependencies), code + '\nreturn new Page();')(...Object.values(dependencies));
}

test('desktop roots and both Settings panes align with the first rail button and clear the banner', () => {
  const page = component(index, ['expanded', 'rootTitleInset', 'railMargin', 'feedbackTopOffset'], { widthClass });
  for (const bar of [36, 37, 38, 39, 40]) {
    const desktopTitle = resolveDesktopTitleLayout({ right: 8, width: 120, top: 0, height: bar }, 1040);
    page.metrics = { width: 1040, height: 480, desktopTitle, top: 24 };
    assert.equal(page.rootTitleInset(), 0);
    assert.equal(page.railMargin(), bar - 7.5);
    const firstCenter = page.railMargin() + .5 + 8 + 54 / 2;
    const titleCenter = bar + page.rootTitleInset() + 56 / 2;
    assert.equal(titleCenter, bar + 28);
    assert.ok(Math.abs(firstCenter - titleCenter) <= 1);
    assert.equal(page.feedbackTopOffset(), bar + 56 + 6);
  }
  assert.equal(index.match(/top: this\.rootTitleInset\(\)/g).length, 2);
  assert.match(index, /SettingsPage\(\{[^]*?titleInset: this\.rootTitleInset\(\)/);
  assert.equal(read('ui/SettingsPage').match(/top: this\.titleInset/g).length, 2);
  const detail = index.slice(index.indexOf('  detailBody('), index.indexOf('  desktopTitle() {'));
  assert.doesNotMatch(detail, /padding\(\{ top:|\.margin\(\{ top:/);
  assert.match(index, /moreSheet\(\) \{[^]*?\.height\(44\)\.alignItems\(VerticalAlign.Center\)[^]*?top: 16/);
});

test('only the expanded layout without desktop chrome keeps the original root inset', () => {
  const page = component(index, ['compact', 'expanded', 'expandedDesktop', 'rootTitleInset', 'railMargin',
    'showRail', 'feedbackTopOffset'], { widthClass });
  Object.assign(page, { clientReady: true, client: {} });
  for (const [width, height, expected] of [
    [719, 480, 'compact'], [720, 480, 'medium'], [1039, 480, 'medium'],
    [1040, 479, 'compact'], [1040, 480, 'expanded'], [1280, 800, 'expanded']
  ]) {
    for (const desktopTitle of [undefined, { height: 37, rightInset: 168 }]) {
      page.metrics = { width, height, top: 24, desktopTitle };
      const expanded = expected === 'expanded';
      assert.equal(page.compact(), expected === 'compact');
      assert.equal(page.showRail(), expanded);
      assert.equal(page.expandedDesktop(), expanded && !!desktopTitle);
      const inset = expanded && !desktopTitle ? 17.5 : 0;
      assert.equal(page.rootTitleInset(), inset);
      assert.equal(page.feedbackTopOffset(), (desktopTitle ? 37 : 24) + inset + 62);
      if (expanded && !desktopTitle) {
        assert.equal(page.railMargin(), 10);
        assert.equal(page.railMargin() + 35.5, inset + 28);
      }
    }
  }
});

test('every visibility combination preserves the locked entries, compact limit and hidden routing', () => {
  for (let bits = 0; bits < 127; bits++) {
    const hidden = order.filter((_, i) => bits & (1 << i));
    const raw = serializeTabOrder(order, [...hidden, 'feed', 'more', 'settings', ...hidden]);
    assert.deepEqual(parseTabOrder(raw), order);
    assert.deepEqual(parseHiddenTabs(raw), hidden);
    const visible = order.filter(id => !hidden.includes(id));
    assert.deepEqual(resolveRailTabs(order, hidden), ['feed', ...visible, 'more']);
    assert.deepEqual(resolveCompactBottomTabs(order, hidden), ['feed', ...visible.slice(0, 3), 'more']);
    for (const rail of [false, true]) {
      const more = resolveMoreSheetTabs(order, hidden, rail);
      for (const id of order) {
        const shown = visible.includes(id) && (rail || visible.indexOf(id) < 3);
        assert.equal(more.includes(id), !shown);
        assert.equal(selectedNavigationTab(id, '', more, false, rail), shown ? id : 'more');
        const next = toggleTabVisibility(order, hidden, id, rail);
        if (shown && visible.length === 1) assert.deepEqual(next.hidden, hidden);
        else assert.equal(resolveMoreSheetTabs(next.order, next.hidden, rail).includes(id), shown);
      }
    }
  }
  assert.deepEqual(normalizeHiddenTabs(order), []);
  for (const raw of ['tasks,bot', '["usage","activity"]', null, '{', '{"hidden":["bot"]}']) {
    assert.deepEqual(parseHiddenTabs(raw), []);
  }
});

test('More stages hidden rows, cancels on dismissal and commits before opening a hidden destination', () => {
  const page = component(index, ['tabOrder', 'handleBottomTabTap', 'moreOpenChanged', 'openMoreTab', 'finishMore'],
    { parseTabOrder, parseHiddenTabs, serializeTabOrder });
  const actions = [];
  Object.assign(page, { navigationRequest: 0, moreOpen: false, tabOrderRaw: serializeTabOrder(order, ['bot']),
    compact: () => false, syncVisibleChat() {}, changeSection(id) { actions.push(id); },
    themeStore: () => ({ async setTabOrder(next, hidden) { actions.push(serializeTabOrder(next, hidden)); } }) });
  page.handleBottomTabTap('more');
  assert.deepEqual(page.moreHidden, ['bot']);
  page.moreHidden = [];
  page.moreOpen = false;
  page.moreOpenChanged();
  page.handleBottomTabTap('more');
  assert.deepEqual(page.moreHidden, ['bot']);
  page.moreHidden = ['bot', 'usage'];
  page.openMoreTab('usage');
  assert.deepEqual(actions, [serializeTabOrder(order, ['bot', 'usage']), 'usage']);
});

test('one to four Bot cells center exactly, later cells start offscreen and fades follow both edges', () => {
  for (const width of [248, 256, 280, 319.5, 320, 340, 375, 430, 640]) {
    for (const count of [1, 2, 3, 4, 5, 15]) {
      const col = stripCellWidth(width, count, true);
      assert.equal(col * Math.min(count, 4), width);
      assert.equal(stripCellWidth(width, count, false) * 4, width);
      const start = stripFadeStops(width, count, 0);
      assert.equal(start[0], 0);
      if (count <= 4) assert.deepEqual(start, [0, 1]);
      else {
        assert.ok(start[1] < 1 && start[1] >= .94);
        const middle = stripFadeStops(width, count, col / 2);
        assert.ok(middle[0] > 0 && middle[1] < 1);
        const end = stripFadeStops(width, count, (count - 4) * col);
        assert.ok(end[0] > 0 && end[1] === 1);
      }
    }
  }
  assert.match(read('ui/HomeBotStrip'), /BlendMode\.DST_IN[^]*?HitTestMode\.None/);
});

test('a mouse drag scrolls to the next Bot and suppresses click-through, a fresh click opens it', () => {
  const page = component(read('ui/HomeBotStrip'), ['cellWidth', 'mouse', 'open'], {
    stripCellWidth, deviceInfo: { sdkApiVersion: 26 }, MouseAction: { Press: 1, Move: 2, Release: 3 }, MouseButton: { Left: 1 }
  });
  let x = 0;
  const clicked = [];
  Object.assign(page, { viewport: 320, items: Array(6), loaded: true, onOpen: key => clicked.push(key),
    scroller: { currentOffset: () => ({ xOffset: x }), scrollTo: ({ xOffset }) => { x = xOffset; } } });
  page.mouse({ action: 1, button: 1, windowX: 240 });
  page.mouse({ action: 2, windowX: 173 });
  assert.equal(x, 67);
  page.mouse({ action: 3, button: 1 });
  assert.equal(x, 80);
  page.open('old');
  page.mouse({ action: 1, button: 1, windowX: 240 });
  page.mouse({ action: 3, button: 1 });
  page.open('new');
  assert.deepEqual(clicked, ['new']);
});

test('release comparisons use SemVer including prerelease, build metadata and large numbers', () => {
  const versions = ['v0.3.0', '0.3.1', '0.10.0-alpha', '0.10.0-alpha.1', '0.10.0-alpha.beta',
    '0.10.0-beta.2', '0.10.0-beta.11', '0.10.0-rc.1', '0.10.0', '1.0.0', '9007199254740992.0.0', '9007199254740993.0.0'];
  versions.forEach((version, i) => versions.forEach((other, j) => {
    assert.equal(compareVersions(version, other), Math.sign(i - j));
  }));
  assert.equal(compareVersions('v0.3.0+1', '0.3.0+2'), 0);
  for (const value of ['1', '1.0', '01.2.3', '0.1.2-01', '1.0.0.', '1.0.0/#', 'foo', '', null]) {
    assert.equal(compareVersions(value, '0.3.0'), undefined);
  }
});

test('About links stay fixed, both READMEs use evergreen install links, and release notes stay bounded', () => {
  assert.equal(APP_AUTHOR, 'real-LEONEAST');
  assert.equal(APP_AUTHOR_NAME, 'LEONEAST');
  assert.equal(APP_AUTHOR_URL, 'https://github.com/real-LEONEAST');
  assert.equal(APP_REPOSITORY, 'https://github.com/real-LEONEAST/OrcaNext');
  assert.equal(APP_UPSTREAM_REPO, 'https://github.com/stablyai/orca');
  assert.equal(APP_QINGQI_STORE, 'qingqi-installer://app/690?preview=0');
  assert.match(read('ui/AboutSettings'), /Text\(APP_AUTHOR_NAME\)/);
  assert.equal(APP_STORE, 'https://www.sydxky.cn/detail.php?id=1432');
  const invite = '](https://appgallery.huawei.com/link/invite-test-wap?' +
    'taskId=68689fb18dd1665b5bc7d420bd17e22f&invitationCode=8xFkyN8GjfU)';
  for (const file of ['README.md', 'README.en.md']) {
    const readme = readFileSync(new URL('../' + file, import.meta.url), 'utf8');
    assert.ok(readme.includes(APP_REPOSITORY) && readme.includes(APP_UPSTREAM_REPO), file);
    const store = '](' + APP_STORE + ')';
    const latest = '](' + APP_RELEASES + '/latest)';
    assert.ok(readme.includes(store) && readme.includes(latest) && readme.includes(invite), file);
    assert.doesNotMatch(readme.replace(store, '').replace(latest, '').replace(invite, ''),
      /sydxky\.cn|releases\/(?:latest|tag\/|download\/)|OrcaNext-v\d|uninstall|invite-test-wap|invitationCode=/i, file);
    assert.ok(readme.includes('<unsigned.hap>') && readme.includes('SHA256SUMS.txt'), file);
  }
  assert.equal(LATEST_RELEASE_API, 'https://api.github.com/repos/real-LEONEAST/OrcaNext/releases/latest');
  const moduleJson = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8'));
  assert.deepEqual(moduleJson.module.querySchemes, ['qingqi-installer']);
  assert.equal('querySchemes' in moduleJson.module.abilities[0].skills[0], false);
  assert.doesNotMatch(JSON.stringify(moduleJson.module.abilities[0].skills), /qingqi-installer/);
  const about = read('ui/AboutSettings');
  for (const key of ['about_author', 'about_repository', 'about_upstream_repo', 'about_qingqi_store',
    'about_qingqi_fallback_hint', 'about_store_web', 'about_store_web_hint', 'about_author_github_hint']) {
    assert.ok(about.includes('app.string.' + key), key);
  }
  assert.equal((about.match(/GroupedCard\(\{ onSheet: this\.onSheet \}\)/g) || []).length, 2);
  assert.match(about, /this\.authorRow\(\)[^]*?GroupedDivider\(\{ insetStart: 16 \}\)[^]*?this\.link\(\$r\('app\.string\.about_repository'\), APP_REPOSITORY\)[^]*?GroupedDivider\(\{ insetStart: 16 \}\)[^]*?this\.link\(\$r\('app\.string\.about_upstream_repo'\), APP_UPSTREAM_REPO\)[^]*?GroupedDivider\(\{ insetStart: 16 \}\)[^]*?this\.qingqiLink\(\)[^]*?GroupedDivider\(\{ insetStart: 16 \}\)[^]*?this\.link\(\$r\('app\.string\.about_store_web'\), APP_STORE/);
  assert.match(about, /this\.action\(\$r\('app\.string\.about_go_store'\), APP_STORE\)/);
  const reply = JSON.stringify({ tag_name: 'v1.0.0', html_url: 'https://other.invalid/', body: '\u202E' + '🐳'.repeat(320) });
  const release = parseRelease('0.3.0', reply);
  assert.equal(release.newer, true);
  assert.equal(release.summary, '🐳'.repeat(300) + '…');
  assert.equal(release.url, APP_RELEASES + '/tag/v1.0.0');
  assert.equal(parseRelease('1.0.0', reply).newer, false);
  assert.equal(parseRelease('1.0.1', reply).newer, false);
  for (const value of ['{', '{}', 'null', '{"tag_name":"../bad"}', '{"tag_name":"1.0.0","draft":true}']) {
    assert.equal(parseRelease('0.3.0', value), undefined);
  }
});

function about(request) {
  const http = { RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'string' },
    createHttp: () => ({ request, destroy() { page.destroyed++; } }) };
  const page = component(read('ui/AboutSettings'), ['check', 'aboutToDisappear', 'open', 'copy'],
    { http, parseRelease, LATEST_RELEASE_API, $r, localized });
  return Object.assign(page, { version: '0.3.0', generation: 0, destroyed: 0 });
}

test('update requests send no host data, reject reentry and discard late results after teardown', async () => {
  const response = Promise.withResolvers();
  const calls = [];
  const page = about((url, options) => { calls.push({ url, options }); return response.promise; });
  const pending = page.check();
  await page.check();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, LATEST_RELEASE_API);
  assert.deepEqual(calls[0].options, { method: 'GET', header: { 'User-Agent': 'OrcaNext-HarmonyOS',
    Accept: 'application/vnd.github+json' }, usingCache: false, expectDataType: 'string',
    connectTimeout: 6000, readTimeout: 10000, maxLimit: 524288, maxRedirects: 0 });
  page.aboutToDisappear();
  response.resolve({ responseCode: 200, result: '{"tag_name":"v1.0.0"}' });
  await pending;
  assert.equal(page.destroyed, 1);
  assert.equal(page.release, undefined);
  assert.equal(page.problem, '');
});

test('offline, timeout, rate limit, invalid body and retry use safe feedback without exceptions', async () => {
  for (const status of [0, 403, 429, 500, 200]) {
    let attempts = 0;
    const page = about(async () => {
      if (attempts++) return { responseCode: 200, result: '{"tag_name":"v0.3.0"}' };
      if (status === 0) throw new Error('timeout');
      return { responseCode: status, result: 'offline' };
    });
    await page.check();
    assert.equal(page.problem, [403, 429].includes(status) ? 'about_rate_limit' : 'about_check_failed');
    assert.equal(page.checking, false);
    await page.check();
    assert.equal(page.problem, '');
    assert.equal(page.release.newer, false);
    assert.equal(page.destroyed, 2);
    await page.open(APP_STORE);
    assert.equal(page.feedback, 'about_open_failed');
    await page.copy(APP_STORE);
    assert.equal(page.feedback, 'md_clipboard_failed');
  }
  const page = read('ui/SettingsPage');
  assert.match(page, /bundleManager\.getBundleInfoForSelf[^]*?info\.versionName/);
  assert.match(page, /case 'about':\s+case 'privacy': return SheetSize\.LARGE/);
  assert.match(page, /this\.wide \|\| this\.detailKind === 'about'[^]*?Scroll\(\)/);
});

test('Bot item references preserve markup, tables and ordinary links, and use only the current local callback', () => {
  const label = 'UI 细节精修：封面全圆角、精简注释字与等高、侧栏防跳动、被控栏合并';
  const link = '[' + label + '](item:166)';
  const spans = parseInline('看 **' + link + '** 和 [另一个](item:7) [site](https://example.com)');
  assert.deepEqual(spans.filter(span => span.itemNumber).map(span => [span.text, span.itemNumber, span.bold]),
    [[label, 166, true], ['另一个', 7, false]]);
  assert.deepEqual({ text: spans.at(-1).text, link: spans.at(-1).link, itemNumber: spans.at(-1).itemNumber },
    { text: 'site', link: 'https://example.com', itemNumber: undefined });
  const table = parseMarkdown('| 标题 | 数值 |\n| --- | --- |\n| ' + link + ' | 1 |')[0].table;
  assert.equal(table.rows[0][0].spans[0].itemNumber, 166);
  const calls = [];
  const page = component(read('ui/ChatMarkdown'), ['itemAvailable', 'openItem']);
  Object.assign(page, { online: true, hostId: 'host', sessionId: 'session', canOpenItem: true,
    onItem: n => calls.push(n) });
  const item = spans.find(span => span.itemNumber);
  page.openItem(item);
  for (const [key, value] of Object.entries({ online: false, hostId: '', sessionId: '', canOpenItem: false,
    isDocumentPreview: true })) {
    const original = page[key];
    page[key] = value;
    page.openItem(item);
    page[key] = original;
  }
  assert.deepEqual(calls, [166]);
  assert.match(read('ui/ChatMessage'), /canOpenItem: this\.botChat && !!this\.botId && this\.canOpenItem,\s*onItem: \(number: number\) => this\.onOpenItem\(number\)/);
  assert.match(index, /this\.openBotItems\(\(param as BotRoute\)\.hostId, bot, itemNumber/);
});

test('no authority comes from item-like text inside code, images, other schemes, invalid or oversized numbers', () => {
  for (const text of ['[x](item:0)', '[x](item:-1)', '[x](item:01)', '[x](item:1.5)', '[x](item:1@host)',
    '[x](item:2?host=y)', '[x](item:10000000000)', '[x](item:9007199254740993)', '[ ](item:2)',
    '[x](https://example.com/item:2)', '![image](item:2)', '\\[escaped](item:2)', '\x60[x](item:2)\x60']) {
    assert.equal(parseInline(text).some(span => span.itemNumber !== undefined), false, text);
  }
  assert.deepEqual(parseMarkdown('~~~\n[x](item:2)\n~~~')[0].spans, []);
});

function liveQuestion(prompts, legacy = false, owner = 'bot') {
  const text = prompts.map(q => q.prompt).join('\n');
  const info = { title: '验收', uid: 'item-166', number: 166, status: 'needs_you' };
  const note = botItemNoteUpdate([{ ...info, event: 'status', to: 'needs_you' },
    { ...info, event: 'commented', text, question: legacy ? undefined : { text, id: 'e37' } }],
    'bot', 'm87', 'Bot', owner);
  const summary = note.items[0];
  const session = new BotAskSession('host', 'bot');
  const changes = [];
  const page = component(read('ui/BotItemChatCard'), ['canRead', 'loadAsk', 'showAnswer', 'submit', 'openDetails', 'canNavigate'],
    { $r, localized, botAskSession: () => session, canReadInlineAsk, inlineAskMatches,
      friendlyError: () => 'error', sendError: () => 'error' });
  const server = { item: { ...info, owner: { botId: 'bot' }, waitingAsk: 'e37', lastEventId: 'e37' },
    events: [{ id: 'e37', kind: 'commented', actor: { kind: 'bot' }, data: { ask: { questions: prompts } } }] };
  const rpc = {
    readBotItem: async () => server,
    prepareBotItemComment: (uid, answer, stable, questionId) => ({ uid, answer, questionId }),
    commentOnBotItem: async request => {
      changes.push(request);
      server.item.status = 'done';
      return { eventId: 'e39' };
    }
  };
  const service = { getHostSnapshot: () => ({ profile: { hostId: 'host' }, state: 'connected', connectionEpoch: 7 }),
    rpcFor: host => { assert.equal(host, 'host'); return rpc; } };
  Object.assign(page, { generation: 0, expanded: false, loading: false, resolved: false, summary, itemEventId: note.itemEventId,
    service, hostId: 'host', botId: 'bot',
    connectionEpoch: 7, caps: [BOTS_ITEMS, ITEM_QUESTION_ID], canOpenItem: true, canAnswer: true, sessionId: 'live',
    onOpenItem: (...args) => changes.push(args) });
  return { page, changes, rpc, server };
}

const first = { prompt: '本批验收如何？', options: [{ label: '通过' }, { label: '再改' }] };
const second = { prompt: '接下来做什么？', options: [] };

test('a live, collapsed Bot note shows a single answer card without requiring a detail toggle', async () => {
  const { page, changes } = liveQuestion([first]);
  await page.loadAsk();
  assert.equal(page.expanded, false);
  assert.equal(page.showAnswer(), true);
  page.openDetails();
  assert.deepEqual(changes[0], [166, 'e87', 'item-166', 'bot', 'e37']);
  const view = read('ui/BotItemChatCard');
  assert.match(view, /if \(this\.showAnswer\(\) \|\|[^]*?BotItemDecisionCard\(\{[^]*?onSubmit: \(ask: BotDecisionSet\) => this\.submit\(ask\)/);
  assert.match(view, /if \(this\.summary\.questionText && !this\.showAnswer\(\)\)/);
  assert.match(read('ui/BotItemDecisionCard'), /this\.option\([^]*?TextArea\([^]*?bot_ask_next[^]*?bot_submit_answer/);
});

test('legacy two-line preview resolves by exact prompt set, retains drafts and submits against the server question ID', async () => {
  const { page, changes } = liveQuestion([first, second], true);
  delete page.summary.ownerBotId;
  assert.equal(page.summary.questionId, undefined);
  assert.equal(pendingItemQuestion(page.summary), true);
  await page.loadAsk();
  assert.equal(page.showAnswer(), true);
  const state = page.answers, ask = state.ask;
  assert.deepEqual(ask.open, [0, 1]);
  const draft = index => decisionDraft('host', ask, index, state.drafts);
  state.update(ask, pickDecision(draft(0), ask.decisions[0], '通过'));
  await page.submit(ask);
  assert.equal(changes.length, 0);
  await page.loadAsk();
  assert.deepEqual(draft(0).labels, ['通过']);
  state.update(ask, typeDecision(draft(1), ask.decisions[1], '继续改进'));
  await page.submit(ask);
  assert.equal(changes.length, 1);
  assert.equal(changes[0].questionId, 'e37');
  assert.match(changes[0].answer, /通过[^]*继续改进/);
  assert.equal(page.showAnswer(), false);
});

test('cached, mismatched, stale, replaced or read-only notes never present a live answer form', async () => {
  for (const change of [
    ({ page }) => { page.summary.entries = undefined; },
    ({ page }) => { page.canAnswer = false; },
    ({ page }) => { page.connectionEpoch++; },
    ({ page }) => { page.summary.ownerBotId = 'other'; },
    ({ page }) => { page.summary.answered = true; },
    ({ server }) => { server.item.owner.botId = 'other'; },
    ({ server }) => { server.item.uid = 'other'; },
    ({ server }) => { server.item.status = 'done'; },
    ({ server }) => { server.item.waitingAsk = server.events[0].id = 'e99'; }
  ]) {
    const fixture = liveQuestion([first, second]);
    change(fixture);
    await fixture.page.loadAsk();
    assert.equal(fixture.page.showAnswer(), false);
    assert.deepEqual(fixture.changes, []);
  }
  const { page, server } = liveQuestion([first, second], true);
  server.events[0].data.ask.questions = [first];
  await page.loadAsk();
  assert.equal(page.showAnswer(), false);
});

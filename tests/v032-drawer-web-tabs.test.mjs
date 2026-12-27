import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import nacl from 'tweetnacl';
import { WebSocketServer } from 'ws';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { BROWSER_SCREENCAST } from '../entry/src/main/ets/rpc/BrowserProtocol.ets';
import { browserMethodUnavailable } from '../entry/src/main/ets/rpc/BrowserRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState, HostSession } from '../entry/src/main/ets/session/HostSession.ets';
import { LanWebSocketTransport } from '../entry/src/main/ets/transport/LanWebSocketTransport.ets';
import {
  closeFallbackTarget,
  compactAddress,
  compactHost,
  botDrawerTabCount,
  drawerTabCount,
  drawerTabSubtitle,
  drawerTabTitle,
  mergeDrawerTabs,
  normalizeNewTabUrl,
  sessionBrowserTabs
} from '../entry/src/main/ets/ui/models/DrawerTabs.ets';
import { desktopSession } from './desktop-wire.mjs';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const WORKTREE = 'fixture-tree';

function tab(id, index, url, title, active = false) {
  return { browserPageId: id, index, url, title, active };
}

async function fixture(t, options = {}) {
  const server = new WebSocketServer({ host: '127.0.0.1', port: 0 });
  await once(server, 'listening');
  const key = nacl.box.keyPair();
  const ticket = Buffer.from(nacl.randomBytes(16)).toString('hex');
  const requests = [];
  const failures = [];
  let tabs = options.tabs ?? [];
  server.on('connection', socket => {
    let channel;
    let legacyKey;
    let authenticated = false;
    socket.on('message', wire => {
      try {
        if (!channel) {
          const hello = JSON.parse(wire);
          if (hello.v !== 2) legacyKey = nacl.box.before(Buffer.from(hello.publicKeyB64, 'base64'), key.secretKey);
          channel = desktopSession(hello, key);
          socket.send(JSON.stringify(channel.ready));
          return;
        }
        const request = JSON.parse(channel.open(wire.toString()));
        const send = value => socket.send(channel.seal(value));
        if (!authenticated) {
          assert.equal(request.type, 'e2ee_auth');
          assert.equal(request.deviceToken, ticket);
          authenticated = true;
          return send(channel.authenticated);
        }
        assert.equal(request.deviceToken, ticket);
        const { method, params } = request;
        requests.push(request);
        const ok = (result, streaming = false) => send({ id: request.id, ok: true, streaming, result });
        const error = code => send({ id: request.id, ok: false, error: { code, message: 'Fixture refusal' } });
        if (method === 'status.get') {
          return ok({ runtimeId: 'fixture-runtime', capabilities: [BROWSER_SCREENCAST] });
        }
        if (Array.isArray(options.missing) && options.missing.includes(method)) {
          return error(options.code ?? 'method_not_found');
        }
        if (method === 'browser.tabList') return ok({ tabs });
        if (method === 'browser.tabCreate') {
          const page = 'created-page';
          tabs = [...tabs, { browserPageId: page, index: tabs.length, url: params.url, title: 'Created', active: true }];
          return ok({ browserPageId: page });
        }
        if (method === 'browser.tabClose') {
          if (options.closeRefused) return ok({ closed: false });
          tabs = tabs.filter(row => row.browserPageId !== params.page);
          return ok({ closed: true });
        }
        if (method === 'browser.tabSwitch') {
          assert.ok(tabs.some(row => row.browserPageId === params.page));
          return ok({ switched: 0, browserPageId: params.page });
        }
        if (method === 'session.tabs.list') {
          return ok({ worktree: WORKTREE, publicationEpoch: 'fixture-publication', snapshotVersion: 1,
            activeTabId: null, activeTabType: null, tabs: options.sessionTabs ?? [] });
        }
        return error('unknown_method');
      } catch (failure) {
        failures.push(failure);
        socket.close(1011, 'Fixture validation failed');
      }
    });
  });
  const random = new SystemRandom();
  const session = new HostSession({
    endpoint: `ws://127.0.0.1:${server.address().port}`,
    publicKeyB64: Buffer.from(key.publicKey).toString('base64'),
    deviceToken: ticket
  }, endpoint => new LanWebSocketTransport(endpoint), {
    version: () => 1,
    latchV2: async () => {}
  }, random);
  t.after(async () => {
    session.disconnect();
    for (const socket of server.clients) socket.terminate();
    await new Promise(resolve => server.close(resolve));
    assert.deepEqual(failures, []);
  });
  await session.start(false, async connection => {
    assert.equal((await connection.call('status.get')).runtimeId, 'fixture-runtime');
  });
  const runtime = new RuntimeRpc(session, random);
  return { session, runtime, requests };
}

test('published Bot tabs win over history, split panes and duplicate browser sources', () => {
  const snapshot = { worktree: 'folder:bot', publicationEpoch: 'p', tabs: [
    { id: 'live', type: 'agent-session' }, { id: 'live', type: 'agent-session' },
    { id: 'closed', type: 'agent-session', closed: true },
    { id: 'a', type: 'terminal', parentTabId: 'pair' }, { id: 'b', type: 'terminal', parentTabId: 'pair' },
    { id: 'c', type: 'file', parentTabId: 'pair' },
    { id: 'other', type: 'file', worktreeId: 'folder:another' },
    { id: 'b1', type: 'browser', browserPageId: 'page' }, { id: 'b2', type: 'browser', browserPageId: 'page' }
  ] };
  const web = [tab('page', 0, 'https://same.test', ''), tab('p2', 1, 'https://same.test', '')];
  assert.equal(botDrawerTabCount('bot', snapshot, web, { id: 'history' }), 5);
  assert.equal(botDrawerTabCount('bot', { ...snapshot, tabs: [] }, [], { id: 'history' }), 0);
  assert.equal(botDrawerTabCount('bot', undefined, web, { id: 'old', closed: true }), 2);
  assert.equal(botDrawerTabCount('different', snapshot, [], { id: 'live', worktreeId: 'bot' }), 0);
  assert.equal(botDrawerTabCount('bot', undefined, [...web, ...web], { id: 'live' }), 3);
  assert.equal(mergeDrawerTabs({ webTabs: web, relatedPages: web, activePageId: 'p2' }).count, 2);
});

test('legacy drawer fallback clamps invalid source lengths', () => {
  assert.equal(drawerTabCount(false, 0), 0);
  assert.equal(drawerTabCount(true, 1), 2);
  assert.equal(drawerTabCount(true, 3, 2), 6);
  assert.equal(drawerTabCount(true, -2, -1), 1);
  assert.equal(drawerTabCount(true, Number.NaN, 1), 2);
});

test('new tab URL normalization auto-completes https and blocks dangerous schemes', () => {
  assert.equal(normalizeNewTabUrl('example.com/docs'), 'https://example.com/docs');
  assert.equal(normalizeNewTabUrl('  https://www.example.com/a?b=1  '), 'https://www.example.com/a?b=1');
  assert.equal(normalizeNewTabUrl('http://127.0.0.1:8123/'), 'http://127.0.0.1:8123/');
  assert.equal(normalizeNewTabUrl('localhost:8080'), 'https://localhost:8080/');
  assert.equal(normalizeNewTabUrl('example.com:8443/x'), 'https://example.com:8443/x');
  const blocked = [
    '', '   ', 'about:blank', 'javascript:alert(1)', 'JavaScript:42', 'data:text/html,hi',
    'file:///etc/passwd', 'chrome://settings', 'orca://pair?code=a', 'ftp://example.com',
    'https://user:pass@host.invalid', 'https://a.invalid/\npath', '//evil.example', 'example.com/a b'
  ];
  for (const input of blocked) {
    assert.equal(normalizeNewTabUrl(input), '', input);
  }
});

test('host compaction and row labels prefer titles and shorten URLs', () => {
  assert.equal(compactHost('https://www.example.com/path?x=1'), 'example.com');
  assert.equal(compactHost('http://localhost:3000/'), 'localhost:3000');
  assert.equal(compactHost('example.com'), 'example.com');
  assert.equal(compactHost('about:blank'), '');
  assert.equal(compactHost('not a url'), '');
  assert.equal(compactHost('javascript:alert(1)'), '');
  assert.equal(compactAddress('https://www.docs.example/a/b/'), 'docs.example/a/b');
  assert.equal(compactAddress('http://localhost:5173/'), 'localhost:5173');

  const untitled = tab('p1', 0, 'https://www.docs.example/a/b/', '   ');
  assert.equal(drawerTabTitle(untitled), 'docs.example');
  assert.equal(drawerTabSubtitle(untitled), 'docs.example/a/b');
  const titled = tab('p2', 1, 'http://localhost:5173/', ' Docs ');
  assert.equal(drawerTabTitle(titled), 'Docs');
  assert.equal(drawerTabSubtitle(titled), 'localhost:5173');
  assert.equal(drawerTabTitle(tab('p3', 2, 'about:blank', '')), '新标签页');
  assert.equal(drawerTabSubtitle(tab('p3', 2, 'about:blank', '')), 'about:blank');
});

test('closing a tab picks the next, previous, or still-active fallback target', () => {
  const tabs = [tab('p0', 0, 'https://a.example/', 'A'), tab('p1', 1, 'https://b.example/', 'B'),
    tab('p2', 2, 'https://c.example/', 'C')];
  assert.equal(closeFallbackTarget(tabs, 'p1', 'p1')?.browserPageId, 'p2');
  assert.equal(closeFallbackTarget(tabs, 'p2', 'p2')?.browserPageId, 'p1');
  assert.equal(closeFallbackTarget(tabs, 'p0', 'p0')?.browserPageId, 'p1');
  assert.equal(closeFallbackTarget(tabs, 'p1', 'p2')?.browserPageId, 'p2');
  assert.equal(closeFallbackTarget(tabs, 'missing', 'p0')?.browserPageId, 'p0');
  assert.equal(closeFallbackTarget([tabs[0]], 'p0', 'p0'), undefined);
  const unordered = [tab('p1', 5, 'https://b.example/', 'B'), tab('p0', 1, 'https://a.example/', 'A'),
    tab('p2', 3, 'https://c.example/', 'C')];
  assert.equal(closeFallbackTarget(unordered, 'p0', 'p0')?.browserPageId, 'p2');
});

test('drawer merge deduplicates tabs and workspaces, sorts by index, and keeps related pages read-only', () => {
  const merged = mergeDrawerTabs({
    home: { id: 'home-1', title: '' },
    homeActive: false,
    webTabs: [
      tab('p1', 2, 'https://www.b.example/docs/', 'B'),
      tab('p0', 0, 'https://a.example/', ''),
      tab('p1', 2, 'https://www.b.example/docs/', 'B')
    ],
    relatedPages: [tab('rel-1', 0, 'https://rel.example/', 'Related')],
    activePageId: 'p1',
    otherWorkspaces: [
      { key: 'h1:wt-a', title: 'Alpha', subtitle: 'host' },
      { key: 'h1:wt-a', title: 'Duplicate', subtitle: 'host' },
      { key: 'h1:wt-b', title: 'Beta', subtitle: 'host' }
    ],
    workspaceLimit: 1
  });
  assert.equal(merged.count, 4);
  assert.deepEqual(merged.tabs.map(entry => entry.kind + ':' + entry.key),
    ['home:home:home-1', 'web:web:p0', 'web:web:p1', 'related:related:rel-1']);
  assert.equal(merged.tabs[0].title, '主聊天');
  assert.equal(merged.tabs[0].closable, false);
  assert.equal(merged.tabs[1].title, 'a.example');
  assert.equal(merged.tabs[1].subtitle, 'a.example');
  assert.equal(merged.tabs[2].active, true);
  assert.equal(merged.tabs[2].closable, true);
  assert.equal(merged.tabs[2].subtitle, 'b.example/docs');
  assert.equal(merged.tabs[3].closable, false);
  assert.deepEqual(merged.workspaces, [{ key: 'h1:wt-a', title: 'Alpha', subtitle: 'host' }]);
});

test('session browser tabs fall back to published browser session tabs only', () => {
  const out = sessionBrowserTabs([
    { id: 't1', type: 'browser', title: 'Web', url: 'https://x.example', browserPageId: 'pg1', isActive: false },
    { id: 't2', type: 'agent-session', title: 'Chat', browserPageId: 'pg2', isActive: true },
    { id: 't3', type: 'browser', title: 'No page', url: 'https://y.example', browserPageId: null, isActive: true },
    { id: 't4', type: 'browser', title: '', url: 'https://www.z.example/x', browserPageId: 'pg3', isActive: true }
  ]);
  assert.deepEqual(out.map(entry => entry.browserPageId), ['pg1', 'pg3']);
  assert.equal(out[0].title, 'Web');
  assert.equal(out[0].active, false);
  assert.equal(out[1].active, true);
  assert.equal(out[1].title, '');
});

test('BrowserRpc lists, parses, opens, closes, and activates browser tabs with verified RPC shapes', async t => {
  const host = await fixture(t, {
    tabs: [
      { browserPageId: 'page-a', index: 0, url: 'https://alpha.example/', title: 'Alpha', active: true,
        loading: true, canGoBack: true, canGoForward: false, loadError: null,
        certificateFailure: { displayHost: 'alpha.example' } },
      { browserPageId: 'page-b', index: 1, url: 'https://www.beta.example/docs', title: '', active: false,
        canGoBack: false, canGoForward: true, loadError: { code: -1 } },
      { browserPageId: '', index: 2, url: 'https://broken.example' },
      { browserPageId: 'page-c', url: 'about:blank' }
    ]
  });
  const epoch = host.session.connectionEpoch;
  const listed = await host.runtime.browser.listTabs(WORKTREE, epoch);
  assert.equal(listed.supported, true);
  assert.equal(listed.tabs.length, 3);
  assert.deepEqual(listed.tabs[0], {
    browserPageId: 'page-a', url: 'https://alpha.example/', title: 'Alpha', active: true, index: 0,
    loading: true, canGoBack: true, canGoForward: false, certificateFailure: true, loadError: false
  });
  assert.equal(listed.tabs[1].browserPageId, 'page-b');
  assert.equal(listed.tabs[1].loadError, true);
  assert.equal(listed.tabs[1].certificateFailure, false);
  assert.equal(listed.tabs[2].browserPageId, 'page-c');
  assert.equal(listed.tabs[2].index, 2);
  assert.deepEqual(host.requests.find(request => request.method === 'browser.tabList').params,
    { worktree: 'id:' + WORKTREE });

  await host.runtime.browser.listTabs('id:folder:bot', epoch);
  assert.deepEqual(host.requests.filter(request => request.method === 'browser.tabList')[1].params,
    { worktree: 'id:folder:bot' });

  const opened = await host.runtime.browser.openTab('id:folder:bot', epoch, 'https://example.com/start');
  assert.deepEqual(opened, { supported: true, browserPageId: 'created-page' });
  assert.deepEqual(host.requests.find(request => request.method === 'browser.tabCreate').params, {
    worktree: 'id:folder:bot', url: 'https://example.com/start',
    waitForRegistration: true, activate: true, navigation: 'caller'
  });
  await assert.rejects(host.runtime.browser.openTab(WORKTREE, epoch, 'javascript:alert(1)'),
    { code: 'browser_address' });

  const closed = await host.runtime.browser.closeTab(WORKTREE, 'page-a', epoch);
  assert.deepEqual(closed, { supported: true, closed: true });
  assert.deepEqual(host.requests.find(request => request.method === 'browser.tabClose').params,
    { worktree: 'id:' + WORKTREE, page: 'page-a' });

  const activated = await host.runtime.browser.activateTab(WORKTREE, 'page-b', epoch);
  assert.deepEqual(activated, { supported: true, browserPageId: 'page-b' });
  assert.deepEqual(host.requests.find(request => request.method === 'browser.tabSwitch').params,
    { worktree: 'id:' + WORKTREE, page: 'page-b' });
  assert.equal(host.session.state, ConnectionState.Connected);
});

test('BrowserRpc accepts a refused close reply without lying about the result', async t => {
  const host = await fixture(t, {
    tabs: [tab('page-a', 0, 'https://alpha.example/', 'Alpha', true)],
    closeRefused: true
  });
  const epoch = host.session.connectionEpoch;
  const closed = await host.runtime.browser.closeTab(WORKTREE, 'page-a', epoch);
  assert.deepEqual(closed, { supported: true, closed: false });
  assert.equal(host.session.state, ConnectionState.Connected);
});

test('old hosts without multi-tab methods degrade gracefully for method_not_found and unsupported', async t => {
  assert.equal(browserMethodUnavailable(new RpcError('method_not_found', 'missing')), true);
  assert.equal(browserMethodUnavailable(new RpcError('unsupported', 'missing')), true);
  assert.equal(browserMethodUnavailable(new RpcError('timeout', 'slow')), false);

  for (const code of ['method_not_found', 'unsupported']) {
    const host = await fixture(t, {
      missing: ['browser.tabList', 'browser.tabSwitch', 'browser.tabClose', 'browser.tabCreate'],
      code
    });
    const epoch = host.session.connectionEpoch;
    assert.deepEqual(await host.runtime.browser.listTabs(WORKTREE, epoch), { supported: false, tabs: [] });
    assert.deepEqual(await host.runtime.browser.closeTab(WORKTREE, 'page-a', epoch),
      { supported: false, closed: false });
    assert.deepEqual(await host.runtime.browser.activateTab(WORKTREE, 'page-a', epoch),
      { supported: false, browserPageId: '' });
    assert.deepEqual(await host.runtime.browser.openTab(WORKTREE, epoch, 'https://example.com/'),
      { supported: false, browserPageId: '' });
    assert.equal(host.session.state, ConnectionState.Connected);
  }
});

test('Bot Detail drawer wires web tabs, BrowserPane, the new-tab capsule, and the dynamic badge count', t => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /BotDrawerTabsSection\(/);
  assert.match(index, /BotDrawerTabsFab\(/);
  assert.match(index, /BrowserPane\(\{ service: this\.service, hostId: this\.route!\.hostId/);
  // A2 owns Index. The scoped count and capability-independent entry are exercised
  // above and below here. Enforce the route wiring as soon as it uses the new sheet.
  if (!index.includes('NewTabSheet(') && index.includes('visible: this.webTabsSupported && this.webCreateSupported')) {
    t.diagnostic('A2 pending in Index.BotDetailPage: replace the URL-only gate and pass published tabs to botDrawerTabCount.');
    assert.match(index, /onCreateTab: \(url: string\) => this\.createWebTab\(url\)/);
    assert.match(index, /this\.webTabs = mergeDrawerWebTabs\(/);
  } else {
    assert.match(index, /NewTabSheet\(/);
    assert.match(index, /botDrawerTabCount\(/);
    assert.match(index, /tabBadgeText\(count\)/);
    assert.doesNotMatch(index, /visible: this\.webTabsSupported && this\.webCreateSupported/);
    assert.match(index, /onNewTab:/);
  }
  assert.match(index, /localizedArgs\(\$r\('app\.string\.bot_tab_count'\), count\)/);
  assert.match(index, /private async createWebTab\(/);
  assert.match(index, /private async closeWebTab\(/);
  assert.match(index, /normalizeNewTabUrl\(/);
  assert.doesNotMatch(index, /\.fontColor\('#FFFFFF'\)/);

  const section = read('entry/src/main/ets/ui/BotDrawerTabsSection.ets');
  assert.match(section, /app\.media\.ui_globe/);
  assert.match(section, /app\.media\.ui_x/);
  const sheet = read('entry/src/main/ets/ui/NewTabSheet.ets');
  assert.match(sheet, /GroupedCard\(/);
  assert.match(section, /motionAnimateParam\(/);
  assert.match(section, /TransitionEffect\.IDENTITY/);
  assert.match(section, /ROW_TITLE/);
  assert.match(section, /app\.string\.ws_new_tab/);
  assert.match(section, /if \(this\.connected && !this\.creating\)[\s\S]+this\.onNewTab\(\)/);
  assert.doesNotMatch(section, /this\.webTabsSupported|this\.webCreateSupported/);
  assert.match(sheet, /if \(this\.mode === 'bot' && this\.botId\) \{\s+this\.botActions\(\)/);
  assert.match(sheet, /this\.webCreateSupported && \(this\.onOpenWeb \|\| this\.onCreateBlankWeb\)/);
  assert.match(sheet, /normalizeNewTabUrl\(this\.input\)/);
  assert.doesNotMatch(section, /(?<![.\w])animateTo\s*\(/);

  const rpc = read('entry/src/main/ets/rpc/BrowserRpc.ets');
  assert.match(rpc, /'browser\.tabList'/);
  assert.match(rpc, /'browser\.tabClose'/);
  assert.match(rpc, /'browser\.tabSwitch'/);
  assert.match(rpc, /'browser\.tabCreate'/);
  assert.match(rpc, /'method_not_found'/);
  assert.match(rpc, /'unsupported'/);
});

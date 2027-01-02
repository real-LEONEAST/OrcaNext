import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { shouldAnimateMotion } from '../entry/src/main/ets/ui/theme/Motion.ets';
import { activeConversationRows, agentActivityRows } from '../entry/src/main/ets/rpc/AgentActivity.ets';

const readUI = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const readPrimitive = name => readFileSync(new URL('../entry/src/main/ets/ui/primitives/' + name + '.ets', import.meta.url), 'utf8');

function ringHarness() {
  const body = readPrimitive('StatusIndicator').split('export struct WorkingSpinnerRing {')[1];
  const methods = body.slice(body.indexOf('  private resumeStateChanged'), body.indexOf('  build() {'));
  const js = ts.transpile('class Ring { ' + methods + ' }', { target: ts.ScriptTarget.ES2022 });
  const Ring = Function('shouldAnimateMotion', js + ';return Ring;')(shouldAnimateMotion);
  return Object.assign(new Ring(), { areaVisible: true, foreground: true, paused: false, forceStatic: false,
    reducedEffects: false });
}

function homeHarness(initial, timers) {
  const home = readUI('HomePage');
  const methods = home.slice(home.indexOf('  private finishPullRefresh()'), home.indexOf('  private rebuildStrip()'));
  const js = ts.transpileModule('class Page {\n' + methods + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Page = Function('setTimeout', 'clearTimeout', js + '\nreturn Page;')(timers.setTimeout, timers.clearTimeout);
  return Object.assign(new Page(), {
    pullRefreshing: false, pullTimer: -1, pullGeneration: 0, inactive: false, refreshPending: false,
    hosts: [], botCatalog: undefined, onGroupOpen: undefined, onRefresh: undefined, ...initial
  });
}

function fakeTimers() {
  const pending = new Map();
  let next = 0;
  return {
    pending,
    setTimeout(fn, ms) {
      const id = ++next;
      pending.set(id, { fn, ms });
      return id;
    },
    clearTimeout(id) {
      pending.delete(id);
    }
  };
}

test('multiple native rings keep their tracks and resume independently after scroll, tab or background changes', () => {
  const [dots, source] = readPrimitive('StatusIndicator').split('export struct SemanticStatusDot')[0]
    .split('export struct WorkingSpinnerRing');
  assert.match(dots, /WorkingDotGrid[^]*?PlayMode.Alternate/);
  assert.doesNotMatch(dots, /setTimeout|setInterval/);
  assert.match(source, /this.dots && this.spinning\(\)[^]*?WorkingDotGrid/);
  assert.match(source, /Row\(\)\.width\(this\.ringSize\)[^]*?\.opacity\(this\.spinning\(\) \? 0\.42 : 1\)[^]*?if \(this\.spinning\(\)\)[^]*?ProgressType\.Ring[^]*?ProgressStatus\.LOADING/);
  assert.doesNotMatch(source, /animateTo|iterations|\.rotate\(|\bBlank\(|setTimeout|setInterval/);
  assert.match(source, /onVisibleAreaChange\(\[0\].*this\.visibilityChanged\(visible\)/);
  const rings = Array.from({ length: 3 }, ringHarness);
  for (let i=0; i<3; i++) {
    const ring = rings[i];
    ring.visibilityChanged(false);
    assert.deepEqual(rings.map(r => r.spinning()), rings.map((_,j) => i !== j));
    ring.visibilityChanged(true);
    for (const [field,off] of [['foreground',false],['paused',true]]) {
      ring[field] = off; ring.resumeStateChanged();
      assert.equal(ring.spinning(),false);
      ring.visibilityChanged(false);
      ring[field] = !off; ring.resumeStateChanged();
      assert.ok(rings.every(r => r.spinning()), 'retained tab resumes even if area callback was skipped');
    }
    for (const flag of ['reducedEffects','forceStatic']) {
      ring[flag] = true; assert.equal(ring.spinning(),false);
      ring[flag] = false; assert.equal(ring.spinning(),true);
    }
  }
});

test('100 heartbeats can reorder or rename three working rows without a remount or duplicate visibility write', () => {
  const home = readUI('HomePage');
  for (const collection of ['this.activeRows','this.matchingAgents()']) {
    const loop = home.slice(home.indexOf('ForEach(' + collection + '.map(row => row.key)'));
    assert.match(loop, /^ForEach\([^\n]+, \(key: string\) => \{[^]*?ActiveConversationRow\(\{ row: this\.\w+\.find\(row => row.key === key\)![^]*?\}, \(key: string\) => key\)/);
  }
  const rings = new Map();
  for (let frame=0; frame<100; frame++) {
    const agents = [0,1,2].map(i => ({paneKey:'p'+i, state:'working', activity:{listed:true,
      status:['working',undefined,'','  '][frame%4], title:String(frame), unread:frame%2===0, sortAt:frame+(i+frame)%3}}));
    const rows = activeConversationRows(agentActivityRows('host','computer',{worktrees:[{worktreeId:'repo',agents}]}));
    assert.equal(rows.length,3);
    for (const row of rows) {
      if (!rings.has(row.key)) {
        const indicator = ringHarness();
        Object.defineProperty(indicator,'areaVisible',{value:true,writable:false});
        rings.set(row.key,indicator);
      }
      const ring = rings.get(row.key);
      ring.visibilityChanged(true);
      ring.resumeStateChanged();
      assert.equal(ring.spinning(),true);
      assert.equal(row.status,'working');
    }
  }
  assert.equal(rings.size,3);
  for (const status of ['done','monitoring','waiting']) {
    const [row] = agentActivityRows('h','pc',{worktrees:[{worktreeId:'w',agents:[{
      paneKey:'p',state:'working',activity:{listed:true,status}}]}]});
    assert.equal(row.status,status);
  }
});

test('AgentFeedSection pauses its working spinner through ActiveConversationRow like HomeBotStrip', () => {
  const feed = readUI('AgentFeedSection');
  const strip = readUI('HomeBotStrip');
  const home = readUI('HomePage');
  assert.match(strip, /WorkingSpinnerRing\(\{ ringSize: 64, strokeWidth: 2\.5, paused: !this\.visible \|\| this\.paused \}\)/);

  const row = feed.slice(feed.indexOf('export struct ActiveConversationRow'), feed.indexOf('export struct AgentFeedSection'));
  assert.match(row, /@Prop paused: boolean = false;/);
  assert.match(row, /WorkingSpinnerRing\(\{ dots: true, ringSize: 16, paused: this\.paused, label: this\.statusLabel\(\) \}\)/);

  const section = feed.slice(feed.indexOf('export struct AgentFeedSection'));
  assert.match(section, /@Prop paused: boolean = false;/);
  assert.match(section, /ActiveConversationRow\(\{ row: this\.rows\.find\(item => item\.key === row\.key\) \?\? row,\s*paused: this\.paused, onOpen: this\.onOpen \}\)/);

  assert.equal((home.match(/ActiveConversationRow\(\{ row[^]*?paused: this\.inactive/g) || []).length, 2);
});

test('HomePage wraps its main Scroll in Refresh, keeps BarState.Off and uses the keep-alive inactive state for feed rows', () => {
  const home = readUI('HomePage');
  assert.match(home, /@State private pullRefreshing: boolean = false;/);
  assert.match(home, /Refresh\(\{ refreshing: \$\$this\.pullRefreshing \}\) \{\s*Scroll\(\) \{/);
  assert.match(home, /\}\.width\('100%'\)\.height\('100%'\)\.align\(Alignment\.Top\)\.scrollBar\(BarState\.Off\)\s*\}\.width\('100%'\)\.height\('100%'\)\.onRefreshing\(\(\) => \{\s*this\.runPullRefresh\(\);\s*\}\)/);
  assert.match(home, /this\.pullTimer = setTimeout\(\(\) => \{[\s\S]*?this\.pullRefreshing = false;/);
  assert.match(home, /const reads: Promise<void>\[\] = \[\];[\s\S]*?await Promise\.all\(reads\);[\s\S]*?finally \{[\s\S]*?this\.finishPullRefresh\(\);/);
});

test('Index starts both shared refreshes even when one service or HomeBots fails', async () => {
  const index = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  const feed = index.slice(index.indexOf('  feed() {'), index.indexOf('  allActivity() {'));
  assert.match(feed, /HomePage\(\{[^]*?inactive: !this\.tabInteractive\('feed'\) \|\| !this\.isForeground \|\| !this\.pageVisible,/);
  assert.match(feed, /onRefresh: \(\) => this\.refreshHome\(\)/);
  const method = index.match(/^  private refreshHome\(\): void \{[^]*?^  }/m)[0];
  const js = ts.transpileModule('class Index {\n' + method + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const host = Function(js + '\nreturn new Index();')();
  for (const failure of ['bots', 'feed', 'counts']) {
    const calls = [];
    const start = name => () => {
      calls.push(name);
      if (name === failure) throw new Error(name);
    };
    host.agentFeed = { refresh: start('feed') };
    host.itemCounts = { refresh: start('counts') };
    const timers = fakeTimers();
    const page = homeHarness({ botCatalog: { sync: start('bots') }, onRefresh: () => host.refreshHome() }, timers);
    await page.runPullRefresh();
    assert.deepEqual(calls.sort(), ['bots', 'counts', 'feed']);
    assert.equal(page.pullRefreshing, false);
    assert.equal(timers.pending.size, 0);
  }
});

test('HomePage pull-to-refresh refreshes HomeBots and calls the AgentFeed/counts refresh hook, then clears the spinner on success or rejection', async () => {
  const calls = [];
  const reads = [];
  const timers = fakeTimers();
  const hosts = [{ profile: { hostId: 'a' } }, { profile: { hostId: 'b' } }];
  const botCatalog = {
    sync(...args) { calls.push(['sync', ...args]); },
    listingFor(id) {
      const read = Promise.withResolvers();
      reads.push({ id, read });
      return read.promise;
    }
  };
  let refreshed = 0;
  const page = homeHarness({
    hosts, botCatalog, onGroupOpen: () => {},
    onRefresh: () => {
      refreshed++;
      throw new Error('count refresh failed');
    }
  }, timers);
  const running = page.runPullRefresh();
  assert.equal(page.pullRefreshing, true);
  assert.equal(refreshed, 1, 'AgentFeed and BotItemCounts refresh hook is triggered');
  assert.equal(calls.length, 1);
  assert.equal(calls[0][0], 'sync');
  assert.equal(calls[0][1], hosts);
  assert.equal(calls[0][2], true);
  assert.equal(calls[0][3], true);
  assert.equal(calls[0][4], true);
  assert.deepEqual(reads.map(entry => entry.id), ['a', 'b']);
  reads[0].read.resolve({ bots: [] });
  reads[1].read.reject(new Error('offline'));
  await running;
  assert.equal(page.pullRefreshing, false);
  assert.equal(page.pullTimer, -1);
  assert.equal(timers.pending.size, 0);

  const offlineTimers = fakeTimers();
  let offlineRefreshed = 0;
  const offline = homeHarness({
    hosts: [], botCatalog,
    onRefresh: async () => {
      offlineRefreshed++;
      throw new Error('rpc failed');
    }
  }, offlineTimers);
  await offline.runPullRefresh();
  assert.equal(offlineRefreshed, 1);
  assert.equal(offline.pullRefreshing, false);
  assert.equal(offlineTimers.pending.size, 0);
});

test('HomePage pull-to-refresh clears the spinner when sync throws, when hidden, and when reads never settle', async () => {
  const timers = fakeTimers();
  let refreshed = 0;
  const throwing = homeHarness({
    hosts: [{ profile: { hostId: 'a' } }],
    botCatalog: { sync() { throw new Error('sync failed'); }, listingFor() { return undefined; } },
    onRefresh: () => { refreshed++; }
  }, timers);
  await throwing.runPullRefresh();
  assert.equal(refreshed, 1);
  assert.equal(throwing.pullRefreshing, false);
  assert.equal(timers.pending.size, 0);

  const hiddenTimers = fakeTimers();
  let hiddenSync = 0;
  const hidden = homeHarness({
    inactive: true,
    hosts: [{ profile: { hostId: 'a' } }],
    botCatalog: { sync() { hiddenSync++; }, listingFor() { return undefined; } }
  }, hiddenTimers);
  await hidden.runPullRefresh();
  assert.equal(hidden.refreshPending, true);
  assert.equal(hiddenSync, 0);
  assert.equal(hidden.pullRefreshing, false);

  const pendingTimers = fakeTimers();
  const never = Promise.withResolvers();
  const hanging = homeHarness({
    hosts: [{ profile: { hostId: 'a' } }],
    botCatalog: { sync() {}, listingFor() { return never.promise; } }
  }, pendingTimers);
  const hangingRun = hanging.runPullRefresh();
  assert.equal(hanging.pullRefreshing, true);
  assert.equal(pendingTimers.pending.size, 1);
  const [{ fn, ms }] = Array.from(pendingTimers.pending.values());
  assert.equal(ms, 10000);
  fn();
  assert.equal(hanging.pullRefreshing, false, 'timeout clears the refresh spinner even when an RPC hangs');
  assert.equal(hanging.pullTimer, -1);
  never.resolve({ bots: [] });
  await hangingRun;
});

test('last successful Bot stays scoped to the right computer and never promotes a paused or stale entry', () => {
  const source = readUI('HomePage');
  const method = source.slice(source.indexOf('  private sideChats()'), source.indexOf('  private start():'));
  const Page = Function(ts.transpile('class Page {' + method + '}', { target: ts.ScriptTarget.ES2022 }) + ';return Page;')();
  const page = new Page();
  page.botHosts = ['host1','host2'].map(hostId => ({hostId,creation:{mobile:true}}));
  page.catalogRows = page.botHosts.map(({hostId}) => ({hostId,key:JSON.stringify([hostId,'bot']),bot:{id:'bot'}}));
  page.lastSentBot = page.catalogRows[1].key;
  assert.deepEqual(page.sideChats().map(row => row.hostId), ['host2','host1']);
  assert.equal(page.catalogRows[0].hostId, 'host1');
  page.catalogRows[1].bot.paused = true;
  assert.deepEqual(page.sideChats(), [page.catalogRows[0]]);
  page.catalogRows[1].bot.paused = false;
  page.catalogRows[1].stale = true;
  assert.deepEqual(page.sideChats(), [page.catalogRows[0]]);
});

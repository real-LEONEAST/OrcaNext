import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';

const readUI = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const readPrimitive = name => readFileSync(new URL('../entry/src/main/ets/ui/primitives/' + name + '.ets', import.meta.url), 'utf8');

function ringHarness(animateTo) {
  const source = readPrimitive('StatusIndicator');
  const body = source.split('export struct WorkingSpinnerRing {')[1];
  const methods = body.slice(body.indexOf('  aboutToAppear()'), body.indexOf('  build() {'));
  const js = ts.transpileModule('class Ring { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Ring = Function('shouldAnimateMotion', 'SPINNER_CYCLE_MS', 'Curve', js + ';return Ring;')(
    (reduced, paused) => !reduced && !paused, 1000, {});
  return Object.assign(new Ring(), {
    mounted: false, running: false, startFailures: 0, angle: 0, paused: false, forceStatic: false,
    reducedEffects: false, ringSize: 64, strokeWidth: 2.5, getUIContext: () => ({ animateTo })
  });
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

test('WorkingSpinnerRing resets and restarts after paused and Visibility keep-alive flips without a running latch', () => {
  const source = readPrimitive('StatusIndicator');
  const calls = [];
  let fail = false;
  const animateTo = (options, action) => {
    calls.push(options);
    if (fail) {
      fail = false;
      throw Error('animation unavailable');
    }
    action();
  };
  const ring = ringHarness(animateTo);
  ring.aboutToAppear();
  ring.syncAnimation();
  ring.syncAnimation();
  assert.equal(calls.length, 1, 'an already running animation is not duplicated');
  assert.equal(calls[0].duration, 1000);
  assert.equal(calls[0].iterations, -1);
  assert.equal(ring.running, true);
  assert.equal(ring.angle, 360);

  ring.paused = true;
  ring.syncAnimation();
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);
  assert.equal(calls.at(-1).duration, 0);

  ring.paused = false;
  ring.syncAnimation();
  assert.equal(ring.running, true);
  assert.equal(ring.angle, 360);
  assert.equal(calls.at(-1).duration, 1000);
  assert.equal(calls.at(-1).iterations, -1);

  const hidden = calls.length;
  ring.visibilityChanged(false);
  assert.equal(ring.running, false, 'hiding clears the animation latch');
  assert.equal(ring.angle, 0);
  assert.equal(calls.at(-1).duration, 0);
  assert.equal(calls.length, hidden + 1);

  ring.visibilityChanged(true);
  assert.equal(ring.running, true, 'returning restarts the animation');
  assert.equal(ring.angle, 360);
  assert.equal(calls.at(-1).duration, 1000);
  assert.equal(calls.at(-1).iterations, -1);
  assert.ok(calls.length > hidden + 1);

  const shown = calls.length;
  ring.visibilityChanged(true);
  assert.equal(ring.running, true, 'a visible flip restarts even when a hidden callback was skipped');
  assert.equal(calls.length, shown + 2, 'restarting from 360 commits a 0-degree reset before starting the infinite loop');
  assert.equal(calls.at(-2).duration, 0);
  assert.equal(calls.at(-1).iterations, -1);

  ring.reducedEffects = true;
  ring.syncAnimation();
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);
  assert.equal(calls.at(-1).duration, 0);

  ring.reducedEffects = false;
  fail = true;
  ring.syncAnimation();
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);
  assert.equal(ring.startFailures, 1);
  ring.syncAnimation();
  assert.equal(ring.running, true);
  assert.equal(ring.angle, 360);
  assert.equal(calls.at(-1).iterations, -1);

  ring.visibilityChanged(false);
  assert.equal(ring.running, false);
  ring.aboutToDisappear();
  ring.visibilityChanged(true);
  ring.visibilityChanged(false);
  assert.equal(ring.running, false);

  assert.match(source, /duration: SPINNER_CYCLE_MS,\s*curve: Curve\.Linear,\s*iterations: -1/);
  assert.match(source, /\.onVisibleAreaChange\(\[0\], \(visible: boolean\) => \{\s*this\.visibilityChanged\(visible\);\s*\}\)/);
  assert.match(source, /private visibilityChanged\(visible: boolean\): void \{[\s\S]*?if \(!visible\) \{[\s\S]*?this\.running = false;[\s\S]*?this\.running = false;\s*this\.syncAnimation\(\);/);
});

test('AgentFeedSection pauses its working spinner through ActiveConversationRow like HomeBotStrip', () => {
  const feed = readUI('AgentFeedSection');
  const strip = readUI('HomeBotStrip');
  const home = readUI('HomePage');
  assert.match(strip, /WorkingSpinnerRing\(\{ ringSize: 64, strokeWidth: 2\.5, paused: !this\.visible \|\| this\.paused \}\)/);

  const row = feed.slice(feed.indexOf('export struct ActiveConversationRow'), feed.indexOf('export struct AgentFeedSection'));
  assert.match(row, /@Prop paused: boolean = false;/);
  assert.match(row, /WorkingSpinnerRing\(\{ ringSize: 16, paused: this\.paused, label: this\.statusLabel\(\) \}\)/);

  const section = feed.slice(feed.indexOf('export struct AgentFeedSection'));
  assert.match(section, /@Prop paused: boolean = false;/);
  assert.match(section, /ActiveConversationRow\(\{ row, paused: this\.paused, onOpen: this\.onOpen \}\)/);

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

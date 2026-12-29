import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { agentMonitoring, agentRunning, agentWorking, chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { homeBotStrip } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';
import { SPINNER_CYCLE_MS } from '../entry/src/main/ets/ui/theme/Motion.ets';

const read = rel => readFileSync(new URL('../entry/src/main/ets/' + rel, import.meta.url), 'utf8');

function ringHarness(animateTo) {
  const source = read('ui/primitives/StatusIndicator.ets');
  const body = source.split('export struct WorkingSpinnerRing {')[1];
  const methods = body.slice(body.indexOf('  aboutToAppear()'), body.indexOf('  build() {'));
  const js = ts.transpileModule('class Ring { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Ring = Function('shouldAnimateMotion', 'SPINNER_CYCLE_MS', 'Curve', js + ';return Ring;')(
    (reduced, paused) => !reduced && !paused, SPINNER_CYCLE_MS, { Linear: 'linear' });
  return Object.assign(new Ring(), {
    mounted: false, running: false, stateActive: false, startCount: 0, stopCount: 0,
    areaVisible: true, foreground: true, startFailures: 0, angle: 0,
    paused: false, forceStatic: false, reducedEffects: false, ringSize: 16, strokeWidth: 0,
    getUIContext: () => ({ animateTo })
  });
}

test('Only genuine working spins; explicit monitoring uses static waveform and stale replying never masks fresher settled or monitoring state', () => {
  assert.equal(agentWorking('working'), true);
  assert.equal(agentWorking('monitoring'), false);
  assert.equal(agentMonitoring('monitoring'), true);
  assert.equal(agentMonitoring('working'), false);
  assert.equal(agentRunning('working'), true);
  assert.equal(agentRunning('monitoring'), true);

  const bot = { id: 'b1', name: 'Helper', folderWorkspaceId: 'w1' };
  const baseRow = (extra = {}) => ({
    key: '["h1","b1"]', hostId: 'h1', hostName: 'Mac', bot,
    needsYou: false, needsYouCount: 0, workingCount: 0, workerCount: 0, ...extra
  });
  const pins = { keys: [], folded: [] };
  const mainPane = chatPaneKey('home-1');
  const workerPane = 'worker-pane-1';

  // 1. Bot itself replying -> working (spins)
  const replying = homeBotStrip([baseRow({ liveState: 'replying', workingCount: 1, lastActiveAt: 100 })], [], [], pins)[0];
  assert.equal(replying.status, 'working');

  // 2. Pure idle -> idle (no spin)
  const idle = homeBotStrip([baseRow({ liveState: 'idle', lastActiveAt: 100 })], [], [], pins)[0];
  assert.equal(idle.status, 'idle');

  // 3. Worker-only running -> idle with workerCount=1 (NO spin!)
  const workerOnly = homeBotStrip(
    [baseRow({ liveState: 'idle', workerCount: 1, workerPaneKeys: [workerPane], lastActiveAt: 100 })],
    [],
    [{ key: 'k-w', hostId: 'h1', hostName: 'Mac', worktreeId: 'folder:w1', paneKey: workerPane, parentPaneKey: mainPane,
      tree: { id: 'folder:w1', repoId: 'r', displayName: 'W', path: '' }, title: 'Worker', status: 'working', unread: false, time: 110 }],
    pins
  )[0];
  assert.equal(workerOnly.status, 'idle');
  assert.equal(workerOnly.workerCount, 1);

  // 4. Explicit monitoring -> static waveform status 'monitoring' (NEVER 'working' spinning ring!)
  const monitoring = homeBotStrip(
    [baseRow({ liveState: 'idle', workerCount: 1, lastActiveAt: 100 })],
    [],
    [{ key: 'k-m', hostId: 'h1', hostName: 'Mac', worktreeId: 'folder:w1', paneKey: mainPane,
      tree: { id: 'folder:w1', repoId: 'r', displayName: 'W', path: '' }, title: 'Main', status: 'monitoring', unread: false, time: 110 }],
    pins
  )[0];
  assert.equal(monitoring.status, 'monitoring');

  // 5. Stale replying (lastActiveAt: 100) MUST NOT mask fresher settled done/monitoring state (time: 200)!
  const staleReplyingMaskedByDone = homeBotStrip(
    [baseRow({ liveState: 'replying', workingCount: 1, lastActiveAt: 100 })],
    [],
    [{ key: 'k-d', hostId: 'h1', hostName: 'Mac', worktreeId: 'folder:w1', paneKey: mainPane,
      tree: { id: 'folder:w1', repoId: 'r', displayName: 'W', path: '' }, title: 'Main', status: 'done', unread: true, paneUnread: true, time: 200 }],
    pins
  )[0];
  assert.equal(staleReplyingMaskedByDone.status, 'unread', 'fresher done+unread must supersede stale replying');

  const staleReplyingMaskedByMonitoring = homeBotStrip(
    [baseRow({ liveState: 'replying', workingCount: 1, lastActiveAt: 100 })],
    [],
    [{ key: 'k-m2', hostId: 'h1', hostName: 'Mac', worktreeId: 'folder:w1', paneKey: mainPane,
      tree: { id: 'folder:w1', repoId: 'r', displayName: 'W', path: '' }, title: 'Main', status: 'monitoring', unread: false, time: 200 }],
    pins
  )[0];
  assert.equal(staleReplyingMaskedByMonitoring.status, 'monitoring', 'fresher monitoring must supersede stale replying');

  // 6. All UI surfaces render MonitoringWaveIcon for monitoring and WorkingSpinnerRing ONLY for working
  for (const file of ['ui/AgentFeedSection.ets', 'ui/ActivityPage.ets', 'pages/Index.ets', 'ui/WorkspaceListPage.ets', 'ui/HomeBotStrip.ets']) {
    const src = read(file);
    assert.match(src, /MonitoringWaveIcon\(/, `${file} must render static MonitoringWaveIcon for monitoring`);
  }
});

test('WorkingSpinnerRing runs at 1000ms/rev, separates stateActive vs running latch, pauses on hide/background/offscreen/reducedMotion and recovers cleanly without polling', () => {
  assert.equal(SPINNER_CYCLE_MS, 1000);
  const calls = [];
  let failOnce = false;
  const ring = ringHarness((opts, fn) => {
    calls.push({ ...opts });
    if (failOnce) {
      failOnce = false;
      throw new Error('transient animateTo failure');
    }
    fn();
  });

  ring.aboutToAppear();
  ring.syncAnimation();
  assert.equal(ring.stateActive, true);
  assert.equal(ring.running, true);
  assert.equal(ring.startCount, 1);
  assert.equal(calls.at(-1).duration, 1000);
  assert.equal(calls.at(-1).iterations, -1);

  // Background stops & resets angle to 0; foreground return clears latch and restarts cleanly
  ring.foreground = false;
  ring.resumeStateChanged();
  assert.equal(ring.stateActive, false);
  assert.equal(ring.running, false);
  assert.equal(ring.stopCount, 1);
  assert.equal(ring.angle, 0);

  ring.foreground = true;
  ring.resumeStateChanged();
  assert.equal(ring.stateActive, true);
  assert.equal(ring.running, true);
  assert.equal(ring.startCount, 2);
  assert.equal(calls.at(-1).duration, 1000);

  // Even if running latch were somehow stuck true while angle=360, foreground/unpause resume forces 0->360 restart!
  const beforeForcedResume = calls.length;
  ring.resumeStateChanged();
  assert.equal(ring.running, true);
  assert.equal(ring.startCount, 3);
  assert.equal(calls[beforeForcedResume].duration, 0);
  assert.equal(calls[beforeForcedResume + 1].duration, 1000);

  // Offscreen / hidden stops; reducedEffects keeps static; transient start failure separates stateActive(true) from running(false)
  ring.visibilityChanged(false);
  assert.equal(ring.stateActive, false);
  assert.equal(ring.running, false);

  ring.visibilityChanged(true);
  assert.equal(ring.running, true);

  ring.reducedEffects = true;
  ring.syncAnimation();
  assert.equal(ring.stateActive, false);
  assert.equal(ring.running, false);

  ring.reducedEffects = false;
  failOnce = true;
  ring.syncAnimation();
  assert.equal(ring.stateActive, true, 'state remains active even when animation start fails');
  assert.equal(ring.running, false, 'running latch stays false so next sync can recover');
  assert.equal(ring.startFailures, 1);

  ring.syncAnimation();
  assert.equal(ring.running, true);
  assert.equal(ring.angle, 360);

  // Verify zero polling timers introduced in WorkingSpinnerRing
  const indicatorSrc = read('ui/primitives/StatusIndicator.ets');
  assert.doesNotMatch(indicatorSrc, /setInterval|setTimeout/, 'WorkingSpinnerRing must never use polling timers');
});

test('workspace rows with only monitoring agents render static waveform and pass paused state to working rings', async () => {
  const { workspaceActivity, sameWorkspaceActivity } = await import('../entry/src/main/ets/ui/models/WorkspacePresentation.ets');
  const now = 1000000;
  const monOnly = workspaceActivity([{ hostId: 'h', worktreeId: 'w', paneKey: 'p1', status: 'monitoring', time: now, unread: false }], now);
  const workOnly = workspaceActivity([{ hostId: 'h', worktreeId: 'w', paneKey: 'p1', status: 'working', time: now, unread: false }], now);
  const both = workspaceActivity([
    { hostId: 'h', worktreeId: 'w', paneKey: 'p1', status: 'monitoring', time: now, unread: false },
    { hostId: 'h', worktreeId: 'w', paneKey: 'p2', status: 'working', time: now, unread: false }
  ], now);
  assert.equal(monOnly.monitoring, true);
  assert.equal(workOnly.monitoring, undefined);
  assert.equal(both.monitoring, undefined);
  assert.equal(sameWorkspaceActivity(monOnly, workOnly), false);

  const wsSrc = read('ui/WorkspaceListPage.ets');
  assert.match(wsSrc, /activity\?\.monitoring[^]*?MonitoringWaveIcon/);
  assert.match(wsSrc, /WorkingSpinnerRing\(\{ ringSize: 14, paused: this\.paused \}\)/);

  const indexSrc = read('pages/Index.ets');
  assert.match(indexSrc, /agentWorking\(row\.status\)[^]*?WorkingSpinnerRing\(\{ ringSize: 14, paused: !this\.present \|\| !this\.chatsOpen \}\)[^]*?agentMonitoring\(row\.status\)[^]*?MonitoringWaveIcon/);
});

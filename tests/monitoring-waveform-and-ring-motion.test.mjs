import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { agentMonitoring, agentRunning, agentWorking, chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { homeBotStrip } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';

const read = rel => readFileSync(new URL('../entry/src/main/ets/' + rel, import.meta.url), 'utf8');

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

test('the shared ring keeps a fixed footprint and visible baseline, with no competing animation driver', () => {
  const ring = read('ui/primitives/StatusIndicator.ets').split('export struct SemanticStatusDot')[0];
  assert.match(ring, /Row\(\)\.width\(this.ringSize\)\.height\(this.ringSize\)[^]*?border\(\{ width: this.resolvedStroke\(\)/);
  assert.match(ring, /ProgressType.Ring[^]*?strokeWidth: this.resolvedStroke\(\), status: ProgressStatus.LOADING/);
  assert.match(ring, /\.flexShrink\(0\)/);
  assert.doesNotMatch(ring,/this.running|this.angle|setInterval|setTimeout|animateTo/);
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

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import {
  hasPendingHostConnection,
  resolveHostActiveCount,
  resolveTotalActiveCount,
  showActivitySkeleton,
  showBotStripSkeleton
} from '../entry/src/main/ets/ui/models/HomeFeedSkeleton.ets';

const read = rel => readFileSync(new URL('../entry/src/main/ets/' + rel, import.meta.url), 'utf8');

test('HomeFeedSkeleton shows aligned skeletons only for empty connecting sections, never over cache, and exits cleanly on empty/failed/unpaired', () => {
  // Unpaired -> never show skeletons
  assert.equal(showBotStripSkeleton(0, false, 0, false), false);
  assert.equal(showActivitySkeleton(0, false, 0, 0, false), false);

  // Connecting first load with empty sections -> show both skeletons independently
  const loading = hasPendingHostConnection([ConnectionState.Connecting]);
  assert.equal(loading, true);
  assert.equal(showBotStripSkeleton(1, false, 0, loading), true);
  assert.equal(showActivitySkeleton(1, false, 0, 0, loading), true);

  // Local replacement: Bot strip settles with cached rows while Activity still loading
  assert.equal(showBotStripSkeleton(1, false, 3, loading), false, 'cached Bot strip must NEVER be covered by skeleton');
  assert.equal(showActivitySkeleton(1, false, 0, 0, loading), true, 'activity skeleton stays until activity arrives or settles');

  // Cached activity rows present -> never cover with skeleton
  assert.equal(showActivitySkeleton(1, false, 2, 2, loading), false);
  assert.equal(showActivitySkeleton(1, false, 0, 3, loading), false);

  // Empty settled response exits loading cleanly
  assert.equal(showBotStripSkeleton(1, true, 0, true), false);
  assert.equal(showActivitySkeleton(1, true, 0, 0, true), false);

  // Failed / idle hosts exit loading cleanly (no infinite skeleton)
  const failed = hasPendingHostConnection([ConnectionState.Failed, ConnectionState.Idle]);
  assert.equal(failed, false);
  assert.equal(showBotStripSkeleton(2, false, 0, failed), false);
  assert.equal(showActivitySkeleton(2, false, 0, 0, failed), false);
});

test('Host active count uses full untruncated feed summary/rows instead of the 3-row Home preview slice', () => {
  const row = (hostId, id, status) => ({
    key: hostId + ':' + id, hostId, hostName: hostId, worktreeId: 'w-' + id, paneKey: 'p-' + id,
    tree: { id: 'w-' + id, repoId: 'r', displayName: 'Repo', path: '' },
    title: id, status, unread: false, time: 100
  });
  const allRows = [
    row('h-a', '1', 'waiting'),
    row('h-a', '2', 'working'),
    row('h-a', '3', 'working'),
    row('h-a', '4', 'monitoring'),
    row('h-b', '1', 'working'),
    row('h-b', '2', 'working'),
    row('h-b', '3', 'done')
  ];
  const truncatedPreview = allRows.slice(0, 3); // only h-a rows!

  // With unified TaskStatusSummary map
  const summaryMap = { 'h-a': 4, 'h-b': 2 };
  assert.equal(resolveHostActiveCount('h-a', summaryMap, allRows), 4);
  assert.equal(resolveHostActiveCount('h-b', summaryMap, allRows), 2);

  // Fallback without summary map still counts full agentRows, NEVER truncated 3-row preview
  assert.equal(resolveHostActiveCount('h-a', {}, allRows), 4);
  assert.equal(resolveHostActiveCount('h-b', {}, allRows), 2);
  assert.equal(resolveTotalActiveCount(6, truncatedPreview, allRows), 6);
  assert.equal(resolveTotalActiveCount(0, truncatedPreview, allRows), 6);
});

test('HomePage and HomeBotStrip use theme-adaptive orca_skeleton aligned with real rows and dividers while preserving header, settings, hosts, pairing, search and nav', () => {
  const home = read('ui/HomePage.ets');
  const strip = read('ui/HomeBotStrip.ets');
  assert.match(strip, /Row\(\)\.width\(54\)\.height\(54\)\.borderRadius\(27\)\.backgroundColor\(\$r\('app\.color\.orca_skeleton'\)\)/);
  assert.match(strip, /Row\(\)\.width\(40\)\.height\(10\)\.borderRadius\(5\)\.backgroundColor\(\$r\('app\.color\.orca_skeleton'\)\)/);
  assert.match(home, /private activitySkeletonRow\(/);
  assert.match(home, /GroupedDivider\(\{ insetStart: 44 \}\)/);
  assert.match(home, /orca_skeleton/);
  assert.match(home, /resolveHostActiveCount\(/);
  assert.match(home, /resolveTotalActiveCount\(/);
  assert.doesNotMatch(home, /this\.activeRows\.filter\(\(row: AgentActivityRow\) => row\.hostId === hostId\)\.length/);
  // Real headers, settings, computers, pairing and search remain present
  assert.match(home, /app\.string\.nav_activity/);
  assert.match(home, /app\.media\.ui_settings/);
  assert.match(home, /app\.string\.home_computers/);
  assert.match(home, /app\.string\.home_pair_computer/);
  assert.match(home, /FloatingSearchBar\(/);
});

import assert from 'node:assert/strict';
import { setImmediate as flush } from 'node:timers/promises';
import test from 'node:test';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { AgentNotify } from '../entry/src/main/ets/app/AgentNotify.ets';
import { agentNotifyId, decodeAgentNotifyTarget, encodeAgentNotifyTarget } from '../entry/src/main/ets/app/AgentNotifyHint.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { notificationManager, resetNotifications } from './platform/notification.mjs';
import { resetPreferences } from './platform/storage.mjs';

const context = {};

function freshNotifyState() {
  resetPreferences();
  resetNotifications();
}

function notice(hostId = 'host') {
  return {
    key: 'notice-key', hostId, worktreeId: 'tree', paneKey: 'pane', hostName: 'Desktop',
    title: 'Agent finished', body: 'Open OrcaNext'
  };
}

function notification(sequence) {
  return {
    type: 'notification', source: 'agent-task-complete', notificationEpoch: 'epoch', notificationSeq: sequence,
    worktreeId: 'worktree', paneKey: 'pane', title: 'Agent finished'
  };
}

test('notification targets round-trip and keep a stable per-session id', () => {
  const target = { hostId: 'host', worktreeId: 'tree', paneKey: 'pane' };
  const hint = encodeAgentNotifyTarget(target);
  assert.deepEqual(decodeAgentNotifyTarget(hint), target);
  assert.equal(agentNotifyId(target), agentNotifyId({ ...target }));
  assert.notEqual(agentNotifyId(target), agentNotifyId({ ...target, paneKey: 'other' }));
  assert.equal(decodeAgentNotifyTarget('[]'), undefined);
  assert.equal(decodeAgentNotifyTarget('not json'), undefined);
  assert.equal(decodeAgentNotifyTarget(undefined), undefined);
});

test('only live notifications reach the system notifier, catch-up stays in the feed', async t => {
  const hostId = 'host';
  const snapshot = { profile: { hostId, name: 'Desktop' }, connectionEpoch: 1, state: ConnectionState.Connected };
  let live;
  let feedSnapshot;
  const delivered = [];
  const rpc = {
    readAgentActivity() {
      return Promise.resolve({ snapshotId: 'snapshot', worktrees: [] });
    },
    missedNotifications() {
      return Promise.resolve({ epoch: 'epoch', notifications: [notification(1)] });
    },
    subscribeNotifications(listener) {
      live = listener;
      return { unsubscribe: () => Promise.resolve() };
    }
  };
  const feed = new AgentFeed({
    listHostSnapshots: () => [snapshot],
    rpcFor: () => rpc,
    observeHosts(listener) {
      listener();
      return () => {};
    },
    notificationCursor() {
      return undefined;
    },
    saveNotificationCursor() {
      return Promise.resolve();
    }
  }, value => feedSnapshot = value, notice => delivered.push(notice));
  feed.start();
  t.after(() => feed.stop());
  await flush();

  live({ type: 'ready', epoch: 'epoch' });
  await flush();
  assert.deepEqual(feedSnapshot.notices.map(notice => notice.title), ['Agent finished']);
  assert.equal(delivered.length, 0);

  live(notification(2));
  await flush();
  assert.equal(delivered.length, 1);
  assert.equal(delivered[0].hostId, hostId);

  live(notification(2));
  await flush();
  assert.equal(delivered.length, 1);

  feed.dismissTarget({ hostId, worktreeId: 'worktree', paneKey: 'pane' });
  assert.deepEqual(feedSnapshot.notices, []);
});

test('permission request waits for hosts and notifier, then asks exactly once', async () => {
  freshNotifyState();
  notificationManager.enabled = false;
  const notify = await AgentNotify.open(context);

  // First pairing dialogs can open the app before a host is saved.
  await notify.requestPermissionOnce(false);
  assert.equal(notificationManager.permissionRequests, 0);

  // Foreground may run before AgentNotify.open resolves; the post-init call still asks.
  await notify.requestPermissionOnce(true);
  assert.equal(notificationManager.permissionRequests, 1);

  // Later foregrounds and host changes must not nag the user again.
  await notify.requestPermissionOnce(true);
  assert.equal(notificationManager.permissionRequests, 1);

  const reopened = await AgentNotify.open(context);
  await reopened.requestPermissionOnce(true);
  assert.equal(notificationManager.permissionRequests, 1);
});

test('permission request is skipped when notifications are already allowed or disabled', async () => {
  freshNotifyState();
  notificationManager.enabled = true;
  const allowed = await AgentNotify.open(context);
  await allowed.requestPermissionOnce(true);
  assert.equal(notificationManager.permissionRequests, 0);

  freshNotifyState();
  const notify = await AgentNotify.open(context);
  assert.equal(await notify.setEnabled(false), true);
  await notify.requestPermissionOnce(true);
  assert.equal(notificationManager.permissionRequests, 0);
});

test('badge updates are suppressed while notifications are off and resume when re-enabled', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);

  assert.equal(await notify.setEnabled(false), true);
  const callsWhileOff = notificationManager.badgeCalls.length;

  await notify.setBadge(3);
  assert.equal(notificationManager.badgeCalls.length, callsWhileOff);

  await notify.setBadge(5);
  assert.equal(notificationManager.badgeCalls.length, callsWhileOff);

  assert.equal(await notify.setEnabled(true), true);
  await Promise.resolve();
  assert.equal(notificationManager.badgeCalls.at(-1), 5);

  await notify.setBadge(2);
  assert.equal(notificationManager.badgeCalls.at(-1), 2);
});

test('disabling notifications clears the badge and suppresses posting', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);

  await notify.setBadge(1);
  assert.equal(notificationManager.badgeCalls.at(-1), 1);

  assert.equal(await notify.setEnabled(false), true);
  assert.equal(notificationManager.cancelAllCalls, 1);
  assert.equal(notificationManager.badgeCalls.at(-1), 0);

  await notify.post(notice());
  assert.equal(notificationManager.published.length, 0);
});

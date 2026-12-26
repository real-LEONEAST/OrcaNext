import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as flush } from 'node:timers/promises';
import test from 'node:test';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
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

async function runningFeed(t, missed = [notification(1)]) {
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
      return Promise.resolve({ epoch: 'epoch', notifications: missed });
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
  return { feed, live, delivered, snapshot: () => feedSnapshot };
}

test('only live notifications reach the system notifier, catch-up stays in the feed', async t => {
  const { feed, live, delivered, snapshot } = await runningFeed(t);
  const hostId = 'host';
  const feedSnapshot = snapshot();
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
  assert.deepEqual(snapshot().notices, []);
});

test('only the visible host and chat suppress banners, independent of live system delivery', async t => {
  const event = (seq, sessionId) => ({ ...notification(seq), paneKey: chatPaneKey(sessionId) });
  const { feed, live, delivered, snapshot } = await runningFeed(t, [event(1, 'main')]);
  const chat = { hostId: 'host', sessionId: 'live', conversationId: 'main' };
  feed.setVisibleChat(chat);
  assert.deepEqual(snapshot().notices, [], 'opening a Bot consumes a queued completion');
  live(event(2, 'live'));
  live({ ...notification(3), structuredOrigin: { sessionId: 'main' } });
  live(event(4, 'worker'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['worker']);
  feed.setVisibleChat({ ...chat, hostId: 'another-host' });
  live(event(5, 'live'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['live', 'worker']);
  feed.setVisibleChat({ hostId: 'host', sessionId: 'worker' });
  live(event(6, 'worker'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['live']);
  feed.setVisibleChat();
  live(event(7, 'worker'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['worker', 'live']);
  assert.deepEqual(delivered.map(n => n.sessionId), ['live', 'main', 'worker', 'live', 'worker', 'worker']);
});

test('the keyed banner floats above the page independently of compact layout and keyboard resize', () => {
  const read = path => readFileSync(new URL('../entry/src/main/ets/' + path, import.meta.url), 'utf8');
  const index = read('pages/Index.ets');
  const root = index.slice(index.lastIndexOf('  build() {'));
  assert.match(root, /Stack\(\{ alignContent: Alignment\.Top \}\)/);
  assert.match(root, /this\.pageBody\(\)\s+}\.width\('100%'\)\.height\('100%'\)/);
  assert.equal(root.match(/this\.agentFeedback\(\)/g).length, 1);
  assert.match(root, /this\.agentFeedback\(\)[\s\S]*?\.margin\(\{ top: this\.feedbackTopOffset\(\)/);
  assert.doesNotMatch(root, /this\.compact\(\)|keyboardVisible/);
  assert.match(index, /this\.metrics\.desktopTitle\?\.height \?\? this\.metrics\.top/);
  assert.match(index, /AgentNoticeBanner\([\s\S]*?this\.openAgent\([\s\S]*?\.dismiss\(target\.key\)[\s\S]*?=> notice\.key\)/);
  assert.match(index, /private deliverNotice[\s\S]*?if \(this\.isForeground\) \{\s+return;\s+}\s+this\.notifier\(\)\?\.post\(notice\)/);
  const banner = read('ui/AgentFeedSection.ets');
  assert.match(banner, /setTimeout\(\(\) => this\.onDismiss\(notice\), 5000\)/);
  assert.match(banner, /clearTimeout\(this\.dismissTimer\)/);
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

test('disabling notifications clears notifications and suppresses posting', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);

  assert.equal(await notify.setEnabled(false), true);
  assert.equal(notificationManager.cancelAllCalls, 1);

  await notify.post(notice());
  assert.equal(notificationManager.published.length, 0);
});

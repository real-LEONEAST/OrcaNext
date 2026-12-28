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

const context = {
  abilityInfo: { bundleName: 'com.leoneast.orcanext', name: 'EntryAbility' }
};
const statusTarget = { hostId: 'host', worktreeId: 'tree', paneKey: 'pane' };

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
    worktreeId: 'worktree', paneKey: 'pane', title: 'Input needed', agentState: 'waiting'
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
  assert.deepEqual(feedSnapshot.notices.map(notice => notice.title), ['Input needed']);
  assert.equal(delivered.length, 0);

  live(notification(2));
  await flush();
  assert.equal(delivered.length, 1);
  assert.equal(delivered[0].hostId, hostId);

  live(notification(2));
  await flush();
  assert.equal(delivered.length, 1);

  feed.dismiss(delivered[0].key);
  assert.equal(snapshot().notices.length, 1);
  feed.dismiss(snapshot().notices[0].key);
  assert.deepEqual(snapshot().notices, []);
});

test('only the visible host and chat suppress banners, independent of live system delivery', async t => {
  const event = (seq, sessionId) => ({ ...notification(seq), paneKey: chatPaneKey(sessionId) });
  const { feed, live, delivered, snapshot } = await runningFeed(t, [event(1, 'main')]);
  const chat = { hostId: 'host', sessionId: 'live', conversationId: 'main' };
  feed.setVisibleChat(chat);
  assert.equal(snapshot().notices.length, 1, 'opening a Bot leaves a pending prompt intact');
  feed.dismiss(snapshot().notices[0].key);
  live(event(2, 'live'));
  live({ ...notification(3), structuredOrigin: { sessionId: 'main' } });
  live(event(4, 'worker'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['worker']);
  feed.setVisibleChat({ ...chat, hostId: 'another-host' });
  live(event(5, 'live'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['live', 'worker']);
  feed.setVisibleChat({ hostId: 'host', sessionId: 'worker' });
  live(event(6, 'worker'));
  assert.deepEqual(snapshot().notices.map(n => n.sessionId), ['live', 'worker']);
  feed.dismiss(snapshot().notices[1].key);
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

test('status and background notifications use the silent content slot with alert-once', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);

  await notify.syncStatus(1, 0, statusTarget);
  await notify.post(notice());

  assert.equal(notificationManager.published.length, 2);
  const [summary, single] = notificationManager.published;
  for (const request of [summary, single]) {
    assert.equal(request.notificationSlotType, notificationManager.SlotType.CONTENT_INFORMATION);
    assert.notEqual(request.notificationSlotType, notificationManager.SlotType.SERVICE_INFORMATION);
    assert.equal(request.isAlertOnce, true);
    assert.equal('sound' in request, false);
    assert.ok(request.wantAgent);
  }
  assert.equal(summary.id, 7001);
  assert.equal(summary.tapDismissed, false);
  assert.equal(summary.isOngoing, true);
  assert.equal(single.id, agentNotifyId(notice()));
  assert.equal(single.tapDismissed, true);

  const source = readFileSync(new URL('../entry/src/main/ets/app/AgentNotify.ets', import.meta.url), 'utf8');
  assert.match(source, /important \? notificationManager\.SlotType\.SERVICE_INFORMATION/);
  assert.equal(source.match(/SlotType\.CONTENT_INFORMATION/g).length, 2);
});

test('status notifications dedupe counts, target and display content until something changes', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);

  await notify.syncStatus(1, 0, statusTarget);
  await notify.syncStatus(1, 0, statusTarget);
  await notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 1);

  await notify.syncStatus(2, 0, statusTarget);
  assert.equal(notificationManager.published.length, 2);

  await notify.syncStatus(2, 0, { ...statusTarget, paneKey: 'other' });
  assert.equal(notificationManager.published.length, 3);

  await notify.syncStatus(1, 1, statusTarget);
  assert.equal(notificationManager.published.length, 4);

  await notify.syncStatus(1, 1, statusTarget);
  assert.equal(notificationManager.published.length, 4);
});

test('in-flight status publishes merge repeated calls and follow the newest state', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);
  let release;
  let started;
  const began = new Promise(resolve => { started = resolve; });
  notificationManager.publishHook = () => {
    notificationManager.publishHook = undefined;
    started();
    return new Promise(resolve => { release = resolve; });
  };

  const first = notify.syncStatus(1, 0, statusTarget);
  await began;
  const second = notify.syncStatus(1, 0, statusTarget);
  const third = notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 0);
  release();
  await Promise.all([first, second, third]);
  assert.equal(notificationManager.published.length, 1);

  freshNotifyState();
  const next = await AgentNotify.open(context);
  let releaseLatest;
  let startLatest;
  const latestBegan = new Promise(resolve => { startLatest = resolve; });
  notificationManager.publishHook = () => {
    notificationManager.publishHook = undefined;
    startLatest();
    return new Promise(resolve => { releaseLatest = resolve; });
  };
  const running = next.syncStatus(1, 0, statusTarget);
  await latestBegan;
  const waiting = next.syncStatus(3, 2, statusTarget);
  releaseLatest();
  await Promise.all([running, waiting]);
  assert.equal(notificationManager.published.length, 2);
  assert.equal(notificationManager.published[1].id, 7001);
  assert.match(notificationManager.published[1].content.normal.text, /2/);
});

test('a failed status publish is not remembered and retries on the next sync', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);
  let failures = 1;
  notificationManager.publishHook = async () => {
    if (failures > 0) {
      failures--;
      throw new Error('publish failed');
    }
  };

  await notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 0);
  await notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 1);
  await notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 1);
});

test('zero counts clear the status signature and cancel a stale in-flight publish', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);
  let release;
  let started;
  const began = new Promise(resolve => { started = resolve; });
  notificationManager.publishHook = () => {
    notificationManager.publishHook = undefined;
    started();
    return new Promise(resolve => { release = resolve; });
  };

  const active = notify.syncStatus(1, 0, statusTarget);
  await began;
  const cleared = notify.syncStatus(0, 0);
  release();
  await Promise.all([active, cleared]);

  assert.equal(notificationManager.published.length, 1);
  const sequence = notificationManager.events.map(event =>
    event.type === 'publish' ? `publish:${event.id}` : event.type === 'cancel' ? `cancel:${event.id}` : event.type);
  assert.deepEqual(sequence, ['cancel:7001', 'publish:7001', 'cancel:7001']);

  await notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 2);
});

test('the first sync cancels legacy 7001 once, then publishes silently without clearing all', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);

  await notify.syncStatus(1, 0, statusTarget);
  const first = notificationManager.events.map(event =>
    event.type === 'publish' ? `publish:${event.id}` : event.type === 'cancel' ? `cancel:${event.id}` : event.type);
  assert.deepEqual(first, ['cancel:7001', 'publish:7001']);
  assert.equal(notificationManager.cancelAllCalls, 0);

  notificationManager.events.length = 0;
  await notify.syncStatus(2, 0, statusTarget);
  const updated = notificationManager.events.map(event =>
    event.type === 'publish' ? `publish:${event.id}` : event.type === 'cancel' ? `cancel:${event.id}` : event.type);
  assert.deepEqual(updated, ['publish:7001']);

  resetNotifications();
  const reopened = await AgentNotify.open(context);
  await reopened.syncStatus(1, 0, statusTarget);
  const afterRestart = notificationManager.events.map(event =>
    event.type === 'publish' ? `publish:${event.id}` : event.type === 'cancel' ? `cancel:${event.id}` : event.type);
  assert.deepEqual(afterRestart, ['publish:7001']);
  assert.equal(notificationManager.cancelAllCalls, 0);
});

test('disabling during an in-flight publish cancels the late status notification', async () => {
  freshNotifyState();
  const notify = await AgentNotify.open(context);
  let release;
  let started;
  const began = new Promise(resolve => { started = resolve; });
  notificationManager.publishHook = () => {
    notificationManager.publishHook = undefined;
    started();
    return new Promise(resolve => { release = resolve; });
  };

  const active = notify.syncStatus(1, 0, statusTarget);
  await began;
  assert.equal(await notify.setEnabled(false), true);
  release();
  await active;

  const publishIndex = notificationManager.events.findIndex(event => event.type === 'publish');
  assert.ok(publishIndex >= 0);
  assert.ok(notificationManager.events.slice(publishIndex + 1)
    .some(event => event.type === 'cancel' && event.id === 7001));
  assert.equal(notificationManager.cancelAllCalls, 1);

  await notify.syncStatus(1, 0, statusTarget);
  assert.equal(notificationManager.published.length, 1);
});

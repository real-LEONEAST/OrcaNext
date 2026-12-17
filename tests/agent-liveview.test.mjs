import assert from 'node:assert/strict';
import test from 'node:test';
import { AgentLiveView } from '../entry/src/main/ets/app/AgentLiveView.ets';
import { decodeAgentNotifyTarget } from '../entry/src/main/ets/app/AgentNotifyHint.ets';
import { wantAgent } from './platform/ability.mjs';
import { liveViewManager, resetLiveView } from './platform/liveview.mjs';

AgentLiveView.featureEnabled = true;

const context = { abilityInfo: { bundleName: 'com.leoneast.orcanext', name: 'EntryAbility' } };
const target = { hostId: 'host', worktreeId: 'tree', paneKey: 'pane' };

function withCapability(supported, run) {
  const previous = globalThis.canIUse;
  globalThis.canIUse = capability => supported && capability === 'SystemCapability.LiveView.LiveViewService';
  try {
    return run();
  } finally {
    globalThis.canIUse = previous;
  }
}

test('unsupported devices never touch the live view service', async () => {
  resetLiveView();
  wantAgent.calls.length = 0;
  await withCapability(false, async () => {
    const view = AgentLiveView.open(context);
    assert.equal(view.status(), 'unsupported');
    await view.sync({ running: 2, pending: 1, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 0);
    assert.equal(liveViewManager.updateCalls.length, 0);
    assert.equal(liveViewManager.stopCalls.length, 0);
    assert.equal(wantAgent.calls.length, 0);
  });
});

test('a missing entitlement degrades once and stays quiet until restart', async () => {
  resetLiveView();
  liveViewManager.startCode = 1003500005;
  await withCapability(true, async () => {
    const view = AgentLiveView.open(context);
    await view.sync({ running: 0, pending: 1, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 1);
    assert.equal(view.status(), 'unentitled');
    assert.equal(view.statusLabel(), '未获实况窗权益');

    await view.sync({ running: 0, pending: 2, target, foreground: true });
    await view.sync({ running: 3, pending: 0, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 1);
  });
});

test('a foreground task starts one live view, updates on change and stops when idle', async () => {
  resetLiveView();
  wantAgent.calls.length = 0;
  await withCapability(true, async () => {
    const view = AgentLiveView.open(context);
    await view.sync({ running: 2, pending: 0, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 1);
    const started = liveViewManager.startCalls[0];
    assert.equal(started.event, 'PROGRESS');
    assert.equal(started.id, 7311);
    assert.match(started.liveViewData.primary.title, /正在运行/);
    assert.equal(started.liveViewData.primary.layoutData.layoutType,
      liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS);
    assert.equal(started.liveViewData.primary.layoutData.nodeIcons.length, 2);
    assert.equal(started.liveViewData.capsule.type, liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS);
    assert.equal(started.liveViewData.capsule.icon, 'liveview_capsule.png');
    assert.equal(wantAgent.calls.length, 1);
    assert.deepEqual(decodeAgentNotifyTarget(wantAgent.calls[0].wants[0].parameters.orcanextAgent), target);
    assert.equal(view.status(), 'active');

    // Same counts and target must not spam the service.
    await view.sync({ running: 2, pending: 0, target, foreground: true });
    assert.equal(liveViewManager.updateCalls.length, 0);

    await view.sync({ running: 1, pending: 1, target, foreground: true });
    assert.equal(liveViewManager.updateCalls.length, 1);
    assert.match(liveViewManager.updateCalls[0].liveViewData.primary.title, /需要你处理/);

    await view.sync({ running: 0, pending: 0, foreground: true });
    assert.equal(liveViewManager.stopCalls.length, 1);
    assert.equal(liveViewManager.stopCalls[0].liveViewData.primary.keepTime, 0);
    assert.equal(view.status(), 'ready');
  });
});

test('a background task waits for the foreground before creating a live view', async () => {
  resetLiveView();
  await withCapability(true, async () => {
    const view = AgentLiveView.open(context);
    await view.sync({ running: 1, pending: 0, target, foreground: false });
    assert.equal(liveViewManager.startCalls.length, 0);

    await view.sync({ running: 1, pending: 0, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 1);

    // Updates are allowed while backgrounded once the live view exists.
    await view.sync({ running: 2, pending: 0, target, foreground: false });
    assert.equal(liveViewManager.updateCalls.length, 1);
  });
});

test('the system live view switch being off is reported without retrying each event', async () => {
  resetLiveView();
  liveViewManager.enabled = false;
  await withCapability(true, async () => {
    const view = AgentLiveView.open(context);
    await view.sync({ running: 0, pending: 1, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 0);
    assert.equal(view.status(), 'disabled');

    liveViewManager.enabled = true;
    await view.sync({ running: 0, pending: 2, target, foreground: true });
    assert.equal(liveViewManager.startCalls.length, 0);
  });
});

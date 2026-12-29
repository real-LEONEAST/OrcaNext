import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  effectiveGestureBottom,
  homeCompactBottomPadding,
  shouldShowActivityEmpty,
  shouldShowCachedReadOnly,
  shouldShowConnectionFault,
  withGestureBottom
} from '../entry/src/main/ets/ui/models/Batch1Polish.ets';
import {
  chromeSurfaceForRoute,
  resolveChromeSurface,
  resolveChromeSurfaceForRoute,
  resolveGroupChromeSurface,
  resolveTransitionChromeSurface
} from '../entry/src/main/ets/ui/models/TopBarChrome.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { resolveGestureBottom, safeWindow } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

const source = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8').replaceAll('\r', '');
const empty = { top: 0, bottom: 0, left: 0, right: 0 };

test('bottom cutout is part of the safe area and keyboards clear the whole bottom reserve', () => {
  const cutout = { top: 0, bottom: 22, left: 0, right: 0 };
  const navigation = { top: 0, bottom: 14, left: 0, right: 0 };
  const base = safeWindow(820, 420, empty, cutout, navigation, empty);
  assert.equal(base.bottom, 22);
  assert.equal(base.bottomSafeArea, 22);
  assert.equal(base.height, 420 - 22);

  const covered = safeWindow(820, 420, empty, cutout, navigation,
    { top: 420 - 260, left: 0, width: 820, height: 260 });
  assert.equal(covered.keyboardVisible, true);
  assert.equal(covered.bottomSafeArea, 0);

  const floating = safeWindow(820, 420, empty, cutout, navigation,
    { top: 100, left: 0, width: 820, height: 100 });
  assert.equal(floating.keyboardVisible, true);
  assert.equal(floating.bottomSafeArea, 22);
});

test('gesture extension only applies when manual immersion uses the gesture indicator as the full bottom inset', () => {
  assert.equal(resolveGestureBottom(26, 26, false, true), 26);
  assert.equal(resolveGestureBottom(26, 26, true, true), 0);
  assert.equal(resolveGestureBottom(26, 26, false, false), 0);
  assert.equal(resolveGestureBottom(26, 0, false, true), 0);
  assert.equal(resolveGestureBottom(30, 26, false, true), 0);
  assert.equal(resolveGestureBottom(0, 0, false, true), 0);
  assert.equal(resolveGestureBottom(Number.NaN, 26, false, true), 0);
  assert.equal(resolveGestureBottom(26, Number.NaN, false, true), 0);
  assert.equal(resolveGestureBottom(26, 26, false, true), 26);

  const safeArea = source('entry/src/main/ets/ui/theme/WindowSafeArea.ets');
  assert.match(safeArea, /resolveGestureBottom\(metrics\.bottomSafeArea, indicator, metrics\.keyboardVisible, manualInsets\)/);
  assert.match(safeArea, /gestureBottom=\$\{metrics\.gestureBottom \?\? 0\}/);
  assert.match(safeArea, /keyboard=\$\{metrics\.keyboardVisible \? 1 : 0\}/);
});

test('gesture helpers never double count in the keyboard state and ignore invalid values', () => {
  assert.equal(effectiveGestureBottom(26, false), 26);
  assert.equal(effectiveGestureBottom(26, true), 0);
  assert.equal(effectiveGestureBottom(-4, false), 0);
  assert.equal(effectiveGestureBottom(Number.NaN, false), 0);
  assert.equal(effectiveGestureBottom(Number.POSITIVE_INFINITY, false), 0);

  assert.equal(withGestureBottom(74, 26, false), 100);
  assert.equal(withGestureBottom(74, 26, true), 74);
  assert.equal(withGestureBottom(74 + 66, 26, false), 166);
  assert.equal(withGestureBottom(-10, 26, false), 26);
  assert.equal(withGestureBottom(Number.NaN, 26, false), 26);

  assert.equal(homeCompactBottomPadding(57, false), 131);
  assert.equal(homeCompactBottomPadding(57, true), 16);
  assert.equal(homeCompactBottomPadding(57, false, 26), 157);
  assert.equal(homeCompactBottomPadding(57, false, 26, true), 131);
  assert.equal(homeCompactBottomPadding(0, true, 26), 42);
});

test('active recovery suppresses historical faults while real failures and pairing stay visible', () => {
  assert.equal(shouldShowConnectionFault(ConnectionState.Connecting, true), false);
  assert.equal(shouldShowConnectionFault(ConnectionState.Reconnecting, true), false);
  assert.equal(shouldShowConnectionFault(ConnectionState.Connected, true), false);
  assert.equal(shouldShowConnectionFault(ConnectionState.Failed, true), true);
  assert.equal(shouldShowConnectionFault(ConnectionState.Idle, true), true);
  assert.equal(shouldShowConnectionFault(ConnectionState.Reconnecting, false), false);
  assert.equal(shouldShowConnectionFault(ConnectionState.Connecting, true, true), true);
  assert.equal(shouldShowConnectionFault(ConnectionState.Idle, false, true), false);
});

test('cached read-only hints only appear when existing content is truly restricted', () => {
  for (const phase of ['loading', 'slow', 'ready']) {
    assert.equal(shouldShowCachedReadOnly(true, phase, true), false, phase);
    assert.equal(shouldShowCachedReadOnly(true, phase, false), false, phase);
  }
  assert.equal(shouldShowCachedReadOnly(true, 'failed', true), true);
  assert.equal(shouldShowCachedReadOnly(true, 'idle', false), true);
  assert.equal(shouldShowCachedReadOnly(true, 'idle', true), false);
  assert.equal(shouldShowCachedReadOnly(false, 'failed', false), false);
});

test('activity does not claim emptiness before the first feed settles', () => {
  assert.equal(shouldShowActivityEmpty(false, 0), false);
  assert.equal(shouldShowActivityEmpty(false, 3), false);
  assert.equal(shouldShowActivityEmpty(true, 0), true);
  assert.equal(shouldShowActivityEmpty(true, 3), false);
});

test('group rooms and transition routes coordinate their chrome surface with the chat canvas', () => {
  assert.equal(resolveGroupChromeSurface(true), 'orca_chat_canvas');
  assert.equal(resolveGroupChromeSurface(false), 'orca_grouped');
  assert.equal(resolveTransitionChromeSurface(true), 'orca_chat_canvas');
  assert.equal(resolveTransitionChromeSurface(false), 'orca_grouped');
  assert.equal(resolveChromeSurfaceForRoute('bot-groups', 'bot', true), 'orca_chat_canvas');
  assert.equal(resolveChromeSurfaceForRoute('bot-groups', 'bot', false), 'orca_grouped');
  assert.equal(resolveChromeSurfaceForRoute('opening-session', 'feed', false, true), 'orca_chat_canvas');
  assert.equal(resolveChromeSurfaceForRoute('opening-session', 'feed', false, false), 'orca_grouped');
  assert.equal(resolveChromeSurfaceForRoute('launch-preview', 'feed', false, true), 'orca_chat_canvas');
  assert.equal(resolveChromeSurfaceForRoute('launch-preview', 'feed', false, false), 'orca_grouped');
  assert.equal(resolveChromeSurfaceForRoute('session', 'feed'), 'orca_chat_canvas');
  assert.equal(resolveChromeSurfaceForRoute('settings', 'feed'), 'orca_grouped');
  assert.equal(resolveChromeSurface('bot-groups', 'bot'), 'orca_grouped');
  assert.equal(chromeSurfaceForRoute('session'), 'orca_chat_canvas');
});

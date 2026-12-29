import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { HandshakeError } from '../entry/src/main/ets/crypto/ClientHandshake.ets';
import { ConnectionState, HostSession } from '../entry/src/main/ets/session/HostSession.ets';
import { LocalStorageError } from '../entry/src/main/ets/storage/HostStores.ets';
import { PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { DefaultNetworkMonitor } from '../entry/src/main/ets/transport/DefaultNetworkMonitor.ets';
import { TransportType } from '../entry/src/main/ets/transport/Transport.ets';
import { RelayError } from '../entry/src/main/ets/transport/relay/RelayProtocol.ets';
import { DelayedReveal, LOADING_DELAY_MS, LOADING_FADE_MS } from '../entry/src/main/ets/ui/models/PageRead.ets';
import {
  connectionBannerColorName,
  connectionBannerIconName,
  connectionBannerShowsAction,
  connectionLabel,
  hostConnectionDisplay,
  resolveConnectionDisplay,
  sanitizeSingleLine,
  visibleConnectionError
} from '../entry/src/main/ets/ui/models/Presentation.ets';
import { resetPreferences } from './platform/storage.mjs';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('Bot and opening-session loading states consume gesture space once and keep recovery actions separate', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /ConnectionBanner\(\{ phase: this\.connectionDisplay\.phase/);
  assert.match(index, /this\.connectionDisplay\.phase === 'pair_required' \|\| this\.connectionDisplay\.phase === 'unlock_required'\) \{\s+Notice/);
  assert.match(index, /CenteredLoadingState\(\{ label: localized\(\$r\('app\.string\.loading_chat'\)\), bottomInset: 0 \}\)/);
  assert.match(index, /!this\.chat\.id \? this\.gestureInset : 0/);
  assert.match(index, /CenteredLoadingState\(\{ label: localized\(\$r\('app\.string\.loading_chat'\)\), bottomInset: this\.metrics\.gestureBottom \?\? 0 \}\)/);
  assert.doesNotMatch(index, /Notice\(\{ title: localized\(\$r\('app\.string\.loading_chat'\)/);
  const host = { state: ConnectionState.Reconnecting, profile: { name: 'Desk$&' }, lastError: new RelayError('connect') };
  assert.equal(hostConnectionDisplay(host).title, '正在重新连接 Desk$&…');
  assert.equal(visibleConnectionError(host, 'error'), '');
});

test('reconnecting and rate-limit cooldown suppress stale R01/R09 while preserving diagnosticFault', () => {
  const r01 = new RelayError('connect');
  const reconnecting = resolveConnectionDisplay({
    state: ConnectionState.Reconnecting,
    transport: TransportType.RELAY,
    hostName: 'MateBook-Pro',
    lastError: r01,
    networkAvailable: true,
    nowMs: 1000
  });
  assert.equal(reconnecting.phase, 'reconnecting');
  assert.equal(reconnecting.tone, 'progress');
  assert.equal(reconnecting.visible, true);
  assert.equal(reconnecting.title, '正在重新连接 MateBook-Pro…');
  assert.equal(reconnecting.detail, '');
  assert.equal(reconnecting.suppressError, true);
  assert.equal(reconnecting.coolingDown, false);
  assert.equal(reconnecting.showAction, false);
  assert.equal(reconnecting.action, 'none');
  assert.equal(reconnecting.diagnosticFault?.code, 'R01');
  assert.equal(visibleConnectionError({
    state: ConnectionState.Reconnecting,
    profile: { name: 'MateBook-Pro' },
    lastError: r01,
    networkAvailable: true
  }, 'fallback'), '');

  const rateLimit = new RelayError('rate_limit', 12000);
  const cooldown = resolveConnectionDisplay({
    state: ConnectionState.Reconnecting,
    transport: TransportType.RELAY,
    hostName: 'Office-PC',
    lastError: rateLimit,
    networkAvailable: true,
    retryNotBeforeMs: 13000,
    nowMs: 1000
  });
  assert.equal(cooldown.phase, 'reconnecting');
  assert.equal(cooldown.coolingDown, true);
  assert.equal(cooldown.suppressError, true);
  assert.equal(cooldown.detail, '');
  assert.equal(cooldown.showAction, false);
  assert.equal(cooldown.diagnosticFault?.code, 'R09');
  assert.equal(rateLimit.retryAfterMs, 12000);

  const noHost = resolveConnectionDisplay({
    state: ConnectionState.Reconnecting,
    lastError: r01,
    networkAvailable: true
  });
  assert.equal(noHost.title, '正在重连…');
  assert.equal(noHost.suppressError, true);
});

test('no network, manual disconnect, pairing failure, locked storage, and terminal failure are not disguised', () => {
  const r01 = new RelayError('connect');
  const noNet = resolveConnectionDisplay({
    state: ConnectionState.Reconnecting,
    hostName: 'Home-PC',
    lastError: r01,
    networkAvailable: false
  });
  assert.equal(noNet.phase, 'no_network');
  assert.equal(noNet.title, '当前无网络连接');
  assert.equal(noNet.suppressError, true);
  assert.equal(noNet.showAction, false);
  assert.equal(noNet.diagnosticFault?.code, 'R01');

  const manual = resolveConnectionDisplay({
    state: ConnectionState.Idle,
    hostName: 'Lab-PC',
    manualDisconnect: true,
    networkAvailable: true
  });
  assert.equal(manual.phase, 'manual_disconnected');
  assert.equal(manual.title, '已断开 Lab-PC');
  assert.equal(manual.showAction, true);
  assert.equal(manual.action, 'reconnect');
  assert.equal(manual.actionLabel, '重连');

  for (const error of [
    new HandshakeError('auth', 'revoked'),
    new RelayError('invite_expired'),
    new RelayError('credential'),
    new LocalStorageError('missing', 'credential', 'read', 'missing', true)
  ]) {
    const pair = resolveConnectionDisplay({
      state: ConnectionState.Reconnecting,
      hostName: 'Work-PC',
      lastError: error,
      networkAvailable: true
    });
    assert.equal(pair.phase, 'pair_required');
    assert.equal(pair.tone, 'danger');
    assert.equal(pair.suppressError, false);
    assert.equal(pair.showAction, true);
    assert.equal(pair.action, 'pair');
    assert.ok(pair.detail.length > 0);
  }

  const locked = resolveConnectionDisplay({
    state: ConnectionState.Failed,
    hostName: 'Work-PC',
    lastError: new LocalStorageError('locked', 'credential', 'read', 'locked')
  });
  assert.equal(locked.phase, 'unlock_required');
  assert.equal(locked.tone, 'warning');
  assert.equal(locked.suppressError, false);
  assert.equal(locked.showAction, true);
  assert.equal(locked.action, 'unlock');

  const failed = resolveConnectionDisplay({
    state: ConnectionState.Failed,
    hostName: 'Work-PC',
    lastError: r01,
    networkAvailable: true
  });
  assert.equal(failed.phase, 'failed');
  assert.equal(failed.tone, 'danger');
  assert.equal(failed.title, '无法连接 Work-PC');
  assert.equal(failed.suppressError, false);
  assert.equal(failed.showAction, true);
  assert.equal(failed.action, 'retry');
  assert.equal(failed.actionLabel, '重试');
  assert.match(failed.detail, /R01/);
  assert.match(visibleConnectionError({
    state: ConnectionState.Failed,
    profile: { name: 'Work-PC' },
    lastError: r01
  }, 'fallback'), /R01/);
});

test('connected state dismisses banner while preserving relayWarning metadata and legacy connectionLabel', () => {
  const warning = { code: 'R08', source: 'relay', phase: 'read', reason: 'corrupt', action: 'pair', warning: true };
  const connected = resolveConnectionDisplay({
    state: ConnectionState.Connected,
    transport: TransportType.LAN,
    hostName: 'Work-PC',
    fault: warning
  });
  assert.equal(connected.phase, 'connected');
  assert.equal(connected.visible, false);
  assert.equal(connected.showAction, false);
  assert.equal(connected.diagnosticFault?.warning, true);
  assert.equal(connectionLabel(ConnectionState.Connected, TransportType.LAN), '局域网');
  assert.equal(connectionLabel(ConnectionState.Reconnecting, TransportType.RELAY), '正在通过官方中转重连…');
  assert.equal(connectionLabel(ConnectionState.Reconnecting), '重连中');
});

test('healthy HostSession returning to foreground probes silently without flashing disconnect state', async t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 });
  const events = [];
  const probes = [];
  const session = new HostSession(
    { endpoint: 'ws://desktop.invalid:6768', publicKeyB64: 'pk', deviceToken: 'tok', preference: 'lan' },
    () => assert.fail('must not redial'),
    { version: () => 2, async latchV2() {} },
    { bytes: () => new Uint8Array(32) }
  );
  session.automatic = true;
  session.current = ConnectionState.Connected;
  session.connection = {
    isOpen: true,
    transportType: TransportType.LAN,
    cancelProbe() {},
    close() {},
    probe(_params, _timeout, done) {
      probes.push(done);
    }
  };
  const stop = session.observe((state, error) => events.push([state, error]));
  t.after(() => stop());
  events.length = 0;

  session.onBackground();
  session.onForeground();
  assert.equal(probes.length, 1);
  assert.equal(session.state, ConnectionState.Connected);
  assert.equal(session.error, undefined);
  assert.deepEqual(events, []);
  const display = hostConnectionDisplay({
    profile: { hostId: 'h', name: 'Desk', endpoint: 'ws://desktop.invalid:6768', publicKeyB64: 'pk', e2eeVersion: 2 },
    state: session.state,
    activeTransport: session.activeTransport,
    lastError: session.error,
    networkAvailable: session.networkAvailable,
    retryNotBeforeMs: session.retryNotBeforeMs
  });
  assert.equal(display.visible, false);
  probes[0]();
  assert.equal(session.state, ConnectionState.Connected);
  assert.deepEqual(events, []);
  session.disconnect();
});

test('OrcaClientService snapshot exposes display metadata and publishes network transitions', async t => {
  resetPreferences();
  const store = await PreferencesHostStore.open({});
  const host = {
    profile: { hostId: 'h1', name: 'LongHost', e2eeVersion: 2, publicKeyB64: 'pk1', endpoint: 'ws://desktop.invalid:6768' },
    credentialSlot: 's1'
  };
  await store.put(host);
  let snapshotValue = { id: 1, bearers: [1] };
  let onSignal;
  const monitor = new DefaultNetworkMonitor({
    async read() { return snapshotValue; },
    watch(signal) { onSignal = signal; return () => {}; }
  });
  const client = new OrcaClientService(
    store,
    { async get() { return 'tok'; }, async remove() {}, async removeRelay() {} },
    {},
    () => assert.fail('no dial'),
    undefined,
    undefined,
    monitor
  );
  t.after(() => client.disconnectAll());
  await flush();

  let notifications = 0;
  client.observeHosts(() => { notifications++; });
  const before = notifications;

  const stub = {
    state: ConnectionState.Reconnecting,
    error: new RelayError('connect'),
    networkAvailable: true,
    retryNotBeforeMs: Date.now() + 5000,
    connectionEpoch: 1,
    activeTransport: undefined,
    connectionTransport: TransportType.RELAY,
    relayWarning: undefined,
    onNetworkChanged(available) { this.networkAvailable = available; },
    disconnect() {},
    settled() {}
  };
  client.connections.set('h1', { session: stub, state: ConnectionState.Reconnecting });

  const onlineSnapshot = client.getHostSnapshot('h1');
  assert.equal(onlineSnapshot.lastError instanceof RelayError, true);
  assert.equal(onlineSnapshot.fault?.code, 'R01');
  assert.equal(onlineSnapshot.manualDisconnect, false);
  assert.equal(onlineSnapshot.networkAvailable, true);
  assert.ok(onlineSnapshot.retryNotBeforeMs > Date.now());
  const onlineDisplay = hostConnectionDisplay(onlineSnapshot);
  assert.equal(onlineDisplay.phase, 'reconnecting');
  assert.equal(onlineDisplay.coolingDown, true);
  assert.equal(onlineDisplay.suppressError, true);
  assert.equal(onlineDisplay.showAction, false);

  snapshotValue = { id: 0, bearers: [] };
  onSignal?.();
  await flush();
  assert.ok(notifications > before);
  const offlineSnapshot = client.getHostSnapshot('h1');
  assert.equal(offlineSnapshot.networkAvailable, false);
  assert.equal(hostConnectionDisplay(offlineSnapshot).phase, 'no_network');

  await client.disconnectHost('h1');
  const manualSnapshot = client.getHostSnapshot('h1');
  assert.equal(manualSnapshot.manualDisconnect, true);
  assert.equal(hostConnectionDisplay(manualSnapshot).phase, 'manual_disconnected');
  assert.equal(hostConnectionDisplay(manualSnapshot).showAction, true);
});

test('DelayedReveal enforces 300ms delay, cancels cleanly on disappear, and supports immediate mode', t => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 500 });
  assert.equal(LOADING_DELAY_MS, 300);
  assert.equal(LOADING_FADE_MS, 150);

  const reveal = new DelayedReveal();
  let calls = 0;
  reveal.start(LOADING_DELAY_MS, () => { calls++; });
  assert.equal(reveal.isVisible, false);
  t.mock.timers.tick(299);
  assert.equal(reveal.isVisible, false);
  assert.equal(calls, 0);
  t.mock.timers.tick(1);
  assert.equal(reveal.isVisible, true);
  assert.equal(calls, 1);

  // Return within 300ms must never flash or fire after cancel.
  const fast = new DelayedReveal();
  let fastCalls = 0;
  fast.start(LOADING_DELAY_MS, () => { fastCalls++; });
  t.mock.timers.tick(180);
  fast.cancel();
  t.mock.timers.tick(500);
  assert.equal(fast.isVisible, false);
  assert.equal(fastCalls, 0);

  // Restart cancels prior timer.
  const restarted = new DelayedReveal();
  let restartCalls = 0;
  restarted.start(300, () => { restartCalls++; });
  t.mock.timers.tick(200);
  restarted.start(300, () => { restartCalls += 10; });
  t.mock.timers.tick(150);
  assert.equal(restartCalls, 0);
  t.mock.timers.tick(150);
  assert.equal(restartCalls, 10);

  // Immediate mode (delayMs <= 0).
  const immediate = new DelayedReveal();
  let immediateCalls = 0;
  immediate.start(0, () => { immediateCalls++; });
  assert.equal(immediate.isVisible, true);
  assert.equal(immediateCalls, 1);
});

test('pure banner helper contracts and single-line sanitization', () => {
  assert.equal(sanitizeSingleLine('无法连接官方中转\n诊断码 R01'), '无法连接官方中转 诊断码 R01');
  assert.equal(connectionBannerShowsAction('connected'), false);
  assert.equal(connectionBannerShowsAction('connecting'), false);
  assert.equal(connectionBannerShowsAction('reconnecting'), false);
  assert.equal(connectionBannerShowsAction('no_network'), false);
  assert.equal(connectionBannerShowsAction('offline'), true);
  assert.equal(connectionBannerShowsAction('failed'), true);
  assert.equal(connectionBannerShowsAction('manual_disconnected'), true);
  assert.equal(connectionBannerShowsAction('pair_required'), true);
  assert.equal(connectionBannerShowsAction('unlock_required'), true);

  assert.equal(connectionBannerIconName('reconnecting'), 'spinner');
  assert.equal(connectionBannerIconName('connecting'), 'spinner');
  assert.equal(connectionBannerIconName('failed'), 'ui_x_circle');
  assert.equal(connectionBannerIconName('pair_required'), 'ui_shield_alert');
  assert.equal(connectionBannerIconName('unlock_required'), 'ui_shield_alert');
  assert.equal(connectionBannerIconName('offline'), 'ui_info');

  assert.equal(connectionBannerColorName('failed'), 'orca_danger');
  assert.equal(connectionBannerColorName('pair_required'), 'orca_danger');
  assert.equal(connectionBannerColorName('unlock_required'), 'orca_warning');
  assert.equal(connectionBannerColorName('reconnecting'), 'orca_secondary');
});

test('Chrome and SessionDetailPage implement compact single-line banner, centered delayed loading, and preserve Notice', () => {
  const chrome = read('entry/src/main/ets/ui/Chrome.ets');
  assert.match(chrome, /export struct Notice\s*\{[\s\S]*?\.alignItems\(HorizontalAlign\.Start\)\.padding\(12\)\.width\('100%'\)/);
  assert.match(chrome, /export struct ConnectionBanner\s*\{/);
  assert.match(chrome, /Row\(\{ space: 8 \}\)/);
  assert.match(chrome, /\.width\(14\)\s*\.height\(14\)/);
  assert.match(chrome, /\.maxLines\(1\)\s*\.textOverflow\(\{ overflow: TextOverflow\.Ellipsis \}\)/);
  assert.match(chrome, /\.fontSize\(13\)/);
  assert.match(chrome, /\.constraintSize\(\{ minWidth: 44, minHeight: 44 \}\)/);
  assert.match(chrome, /connectionBannerShowsAction\(this\.phase\)/);
  assert.match(chrome, /padding\(this\.hasAction\(\) \? \{ left: 16, right: 4, top: 2, bottom: 2 \} : \{ left: 16, right: 12, top: 8, bottom: 8 \}\)/);

  assert.match(chrome, /export struct CenteredLoadingState\s*\{/);
  assert.match(chrome, /delayMs: number = LOADING_DELAY_MS/);
  assert.match(chrome, /fadeMs: number = LOADING_FADE_MS/);
  assert.match(chrome, /bottomInset: number = 0/);
  assert.match(chrome, /\.layoutWeight\(1\)/);
  assert.match(chrome, /bottom: SPACING\.lg \+ Math\.max\(0, this\.bottomInset\)/);
  assert.match(chrome, /\.constraintSize\(\{ maxWidth: 280 \}\)/);
  assert.match(chrome, /this\.reveal\.cancel\(\)/);
  assert.match(chrome, /TransitionEffect\.OPACITY\.animation\(motionAnimateParam\(this\.fadeMs/);

  const detail = read('entry/src/main/ets/ui/SessionDetailPage.ets');
  assert.match(detail, /ConnectionBanner\(\{/);
  assert.match(detail, /this\.connectionDisplay\.phase === 'pair_required' \|\| this\.connectionDisplay\.phase === 'unlock_required'/);
  assert.match(detail, /CenteredLoadingState\(\{ label: localized\(\$r\('app\.string\.session_read_tabs'\)\), bottomInset: 0 \}\)/);
  assert.doesNotMatch(detail, /Notice\(\{ title: localized\(\$r\('app\.string\.session_read_tabs'\)\) \}\)/);
});

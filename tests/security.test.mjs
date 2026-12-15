import assert from 'node:assert/strict';
import test from 'node:test';
import { AppLock } from '../entry/src/main/ets/security/AppLock.ets';
import { PRIVACY_VERSION, SecurityPreferences } from '../entry/src/main/ets/security/SecurityPreferences.ets';
import {
  ConnectionDiagnostics, DiagnosticChannel, DiagnosticCode, DiagnosticPreference, DiagnosticStage, DiagnosticStatus,
  diagnosticsRecording, setDiagnosticsRecording
} from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import { resetPreferences } from './platform/storage.mjs';
import { resetUserAuth, userAuth } from './platform/userauth.mjs';

const context = {};

test('security defaults are opt-in and consent survives a restart', async () => {
  resetPreferences();
  const prefs = await SecurityPreferences.open(context);
  assert.equal(prefs.privacyAccepted(), false);
  assert.equal(prefs.appLockEnabled(), false);
  assert.equal(prefs.diagnosticsEnabled(), false);

  await prefs.acceptPrivacy();
  assert.equal(prefs.privacyAccepted(), true);

  const reopened = await SecurityPreferences.open(context);
  assert.equal(reopened.privacyAccepted(), true);
  assert.equal(reopened.privacyAccepted(), PRIVACY_VERSION >= 1);
});

test('app lock and diagnostics switches persist', async () => {
  resetPreferences();
  const prefs = await SecurityPreferences.open(context);
  await prefs.setAppLock(true);
  await prefs.setDiagnostics(true);

  const reopened = await SecurityPreferences.open(context);
  assert.equal(reopened.appLockEnabled(), true);
  assert.equal(reopened.diagnosticsEnabled(), true);
});

test('enabling the app lock requires a successful authentication', async () => {
  resetPreferences();
  resetUserAuth();
  const prefs = await SecurityPreferences.open(context);
  const lock = AppLock.open(prefs);

  userAuth.nextResult = userAuth.UserAuthResultCode.FAIL;
  assert.equal(await lock.setEnabled(true), false);
  assert.equal(prefs.appLockEnabled(), false);
  assert.equal(userAuth.calls.length, 1);

  userAuth.nextResult = userAuth.UserAuthResultCode.SUCCESS;
  assert.equal(await lock.setEnabled(true), true);
  assert.equal(prefs.appLockEnabled(), true);
  assert.equal(userAuth.calls[1].widgetParam.title, '开启 OrcaNext 应用锁');
});

test('backgrounding locks the app and only a passing check unlocks it', async () => {
  resetPreferences();
  resetUserAuth();
  const prefs = await SecurityPreferences.open(context);
  await prefs.setAppLock(true);
  const lock = AppLock.open(prefs);
  // Cold start counts as locked; the app lock covers launch, not only background returns.
  assert.equal(lock.isLocked(), true);

  userAuth.nextResult = userAuth.UserAuthResultCode.SUCCESS;
  assert.equal(await lock.unlock(), true);
  assert.equal(lock.isLocked(), false);

  lock.background();
  assert.equal(lock.isLocked(), true);

  userAuth.nextResult = userAuth.UserAuthResultCode.CANCELED;
  assert.equal(await lock.unlock(), false);
  assert.equal(lock.isLocked(), true);

  userAuth.nextResult = userAuth.UserAuthResultCode.SUCCESS;
  assert.equal(await lock.unlock(), true);
  assert.equal(lock.isLocked(), false);

  await lock.setEnabled(false);
  lock.background();
  assert.equal(lock.isLocked(), false);
  assert.equal(await lock.unlock(), true);
});

test('diagnostics record nothing until the user opts in', () => {
  resetPreferences();
  setDiagnosticsRecording(false);
  const log = new ConnectionDiagnostics();
  log.record(DiagnosticChannel.Lan, DiagnosticStage.Ready, DiagnosticCode.Connected, 0, 1000);
  assert.equal(log.entries.length, 0);
  assert.equal(diagnosticsRecording(), false);

  setDiagnosticsRecording(true);
  log.record(DiagnosticChannel.Lan, DiagnosticStage.Ready, DiagnosticCode.Connected, 0, 1000);
  assert.equal(log.entries.length, 1);
  const report = log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto);
  assert.match(report, /脱敏连接诊断/);
  assert.doesNotMatch(report, /localhost|192\.168/);
  setDiagnosticsRecording(false);
});

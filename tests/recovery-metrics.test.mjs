import assert from 'node:assert/strict';
import test from 'node:test';
import {
  ConnectionDiagnostics, DiagnosticPreference, DiagnosticStatus, setDiagnosticsRecording
} from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import {
  launchTiming, LaunchResult, RecoveryMetrics, RecoveryFailure, RecoveryStage, RecoveryTrigger
} from '../entry/src/main/ets/session/RecoveryMetrics.ets';

function start(t) {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: 1000 });
  setDiagnosticsRecording(true);
  t.after(() => setDiagnosticsRecording(false));
  return ms => t.mock.timers.tick(ms);
}

test('nearest-rank successful percentiles, separate cancellation denominator and per-direction groups', t => {
  const tick = start(t);
  const metrics = new RecoveryMetrics();
  assert.equal(metrics.summary().failureRate, undefined);
  assert.equal(metrics.summary().p50, undefined);
  for (let i = 20; i >= 1; i--) {
    metrics.begin(RecoveryTrigger.WifiToCell);
    tick(i);
    metrics.success('relay', true);
  }
  metrics.begin(RecoveryTrigger.CellToWifi);
  metrics.fail(RecoveryFailure.Authentication);
  metrics.begin(RecoveryTrigger.Network);
  metrics.cancel();
  const result = metrics.summary();
  assert.equal(result.p50, 10);
  assert.equal(result.p95, 19);
  assert.equal(result.failureRate, 1 / 21);
  assert.equal(result.count, 22);
  assert.equal(result.canceled, 1);
  assert.equal(metrics.summary(RecoveryTrigger.WifiToCell, true).count, 20);
  assert.equal(metrics.summary(RecoveryTrigger.CellToWifi).failureRate, 1);
  assert.equal(metrics.summary(RecoveryTrigger.Network).failureRate, undefined);
  for (let i = 1; i <= 100; i++) {
    metrics.begin(RecoveryTrigger.Foreground);
    tick(i);
    metrics.success('lan', false);
  }
  assert.equal(metrics.summary().count, 100);
  assert.equal(metrics.summary().p95, 95);
  assert.equal(metrics.summary().canceled, 0);
  assert.equal(metrics.summary().failureRate, 0);
  assert.equal(metrics.summary(undefined, true).count, 0);
});

test('original event, 30 s window and first business reply are measured once, independent of wall time', t => {
  const tick = start(t);
  let elapsed = 2000;
  const metrics = new RecoveryMetrics(() => {}, () => elapsed);
  metrics.begin(RecoveryTrigger.Network, 1850);
  tick(5000);
  elapsed += 500;
  metrics.success('lan', false);
  elapsed += 25;
  metrics.businessReply();
  elapsed += 100;
  metrics.businessReply();
  assert.equal(metrics.summary().latest.elapsedMs, 650);
  assert.equal(metrics.summary().latest.businessMs, 675);
  metrics.begin(RecoveryTrigger.Foreground);
  elapsed += 30000;
  tick(30000);
  metrics.success('relay', true);
  metrics.fail(RecoveryFailure.Storage);
  assert.equal(metrics.summary().count, 2);
  assert.equal(metrics.summary().latest.failure, RecoveryFailure.Timeout);
  assert.equal(metrics.summary().latest.elapsedMs, 30000);
  metrics.begin(RecoveryTrigger.Network);
  metrics.begin(RecoveryTrigger.Foreground);
  metrics.cancel();
  assert.equal(metrics.summary().canceled, 2);
});

test('a transient failure is counted only if the observation window ends before recovery', t => {
  const tick = start(t);
  const metrics = new RecoveryMetrics();
  metrics.begin(RecoveryTrigger.Network);
  metrics.retry(RecoveryFailure.Network);
  tick(1000);
  metrics.success('lan', true);
  assert.equal(metrics.summary().failureRate, 0);
  metrics.begin(RecoveryTrigger.Network);
  metrics.retry(RecoveryFailure.RateLimit);
  tick(29999);
  assert.equal(metrics.summary().count, 1);
  tick(1);
  assert.equal(metrics.summary().latest.failure, RecoveryFailure.RateLimit);
  assert.equal(metrics.summary().failureRate, 0.5);
  metrics.success('relay', true);
  assert.equal(metrics.summary().count, 2);
});

test('opt-in only, duplicate counts stay host-local, bounded and short-lived; disabling forgets operations', t => {
  const tick = start(t);
  const a = new ConnectionDiagnostics().recovery;
  const b = new ConnectionDiagnostics().recovery;
  const id = 'opaque-operation';
  setDiagnosticsRecording(false);
  a.sent(id);
  a.begin(RecoveryTrigger.Network);
  a.success('relay', true);
  setDiagnosticsRecording(true);
  a.sent(id);
  b.sent(id);
  assert.equal(a.summary().count, 0);
  assert.equal(a.summary().duplicates, 0);
  a.sent(id);
  a.sent(id);
  a.sent('second');
  a.sent('second');
  assert.equal(a.summary().duplicates, 3);
  assert.equal(b.summary().duplicates, 0);
  a.begin(RecoveryTrigger.Available);
  setDiagnosticsRecording(false);
  setDiagnosticsRecording(true);
  a.success('lan', false);
  a.sent(id);
  assert.equal(a.summary().count, 0);
  tick(60000);
  a.sent(id);
  for (let i = 0; i < 256; i++) a.sent('test-' + i);
  a.sent(id);
  assert.equal(a.summary().duplicates, 3);
  a.sent(id);
  assert.equal(a.summary().duplicates, 4);
});

test('cold-start stages are opt-in, single-shot and independent from first business reply', t => {
  const tick = start(t);
  const log = new ConnectionDiagnostics();
  const marker = 'private name ws://192.0.2.44/secret';
  log.recovery.begin(RecoveryTrigger.ColdStart);
  tick(10);
  log.markRecovery(RecoveryStage.OldContentVisible);
  log.markRecovery(marker);
  tick(10);
  log.recovery.success('relay', true);
  log.recovery.businessReply();
  tick(10);
  log.markRecovery(RecoveryStage.FreshData);
  tick(10);
  log.markRecovery(RecoveryStage.SafeToSend);
  log.markRecovery(RecoveryStage.FreshData);
  const sample = log.recovery.summary().latest;
  assert.deepEqual(sample.timings, [
    { stage: RecoveryStage.OldContentVisible, elapsedMs: 10 },
    { stage: RecoveryStage.Authenticated, elapsedMs: 20 },
    { stage: RecoveryStage.FreshData, elapsedMs: 30 },
    { stage: RecoveryStage.SafeToSend, elapsedMs: 40 }
  ]);
  assert.equal(sample.businessMs, 20);
  sample.timings[0].stage = marker;
  const report = log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto);
  assert.match(report, /可安全发送.*40 ms/);
  assert.doesNotMatch(report, /private|secret|192\.0\.2/);
  log.recovery.begin(RecoveryTrigger.Foreground);
  log.recovery.success('lan', false);
  setDiagnosticsRecording(false);
  log.markRecovery(RecoveryStage.SafeToSend);
  assert.equal(log.recovery.summary().latest.timings.length, 1);
});

test('only whitelisted outcomes and numbers reach the report and mutable summary copies', t => {
  start(t);
  const log = new ConnectionDiagnostics();
  const marker = 'private-name ws://192.0.2.18:10001/secret?token=test';
  const metrics = log.recovery;
  metrics.begin(marker);
  metrics.fail(marker);
  assert.equal(metrics.summary().count, 0);
  metrics.begin(RecoveryTrigger.Available);
  metrics.success(marker, false);
  metrics.fail(marker);
  assert.equal(metrics.summary().latest.failure, RecoveryFailure.Other);
  metrics.summary().latest.trigger = marker;
  metrics.sent(marker);
  metrics.sent(marker);
  const report = log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto);
  assert.match(report, /P50\/P95/);
  assert.match(report, /重复发送（含手动重试）　1/);
  assert.doesNotMatch(report + JSON.stringify(metrics.summary()), /private-name|secret|token|192\.0\.2|ws:\/\//);
});

test('startup includes cache opening, records a single safe reason and separates subscription and connection reuse', t => {
  const tick = start(t);
  const log = new ConnectionDiagnostics();
  launchTiming.begin(1000);
  tick(180);
  log.recovery.begin(RecoveryTrigger.ColdStart, 1000);
  launchTiming.interactive();
  tick(20);
  launchTiming.decide('private');
  launchTiming.decide(LaunchResult.Preview);
  tick(9);
  launchTiming.visible();
  tick(2000);
  launchTiming.visible();
  launchTiming.decide(LaunchResult.Expired);
  log.recovery.success('lan', true);
  assert.equal(log.recovery.summary().latest.elapsedMs, 2209);
  for (const replaced of [true, false, false]) {
    log.recovery.begin(RecoveryTrigger.Foreground);
    tick(12);
    log.recovery.success('relay', replaced);
    tick(5);
    log.markRecovery(RecoveryStage.TabsReady);
  }
  const metrics = log.recovery.summary();
  assert.equal(metrics.reused, 2);
  assert.equal(metrics.reconnected, 1);
  assert.equal(metrics.latest.timings.at(-1).elapsedMs, 17);
  const report = log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto);
  assert.match(report, /本地页面显示.*209 ms/);
  assert.match(report, /命中聊天缓存.*20 ms/);
  assert.doesNotMatch(report, /private|已过期/);
  setDiagnosticsRecording(false);
  assert.deepEqual(launchTiming.report(), []);
});

import { attachmentTiming, AttachmentStage } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
test('add menu, picker and preview stages use only allowlisted numbers, isolate stale callbacks and reset on opt-out', t => {
  const tick = start(t);
  const stale = attachmentTiming.begin();
  tick(80);
  const id = attachmentTiming.begin();
  attachmentTiming.mark(stale, AttachmentStage.Menu);
  attachmentTiming.mark(id, 'invalid');
  for (const [stage, ms] of [[AttachmentStage.Menu, 15], [AttachmentStage.Photo, 1], [AttachmentStage.File, 0],
    [AttachmentStage.Picker, 200], [AttachmentStage.Returned, 3000], [AttachmentStage.Preview, 24]]) {
    tick(ms);
    attachmentTiming.mark(id, stage);
  }
  attachmentTiming.mark(id, AttachmentStage.Menu);
  assert.deepEqual(attachmentTiming.report().map(line => Number(line.match(/(\d+) ms/)[1])), [15,16,16,216,3216,3240]);
  setDiagnosticsRecording(false);
  setDiagnosticsRecording(true);
  attachmentTiming.mark(id, AttachmentStage.Photo);
  assert.deepEqual(attachmentTiming.report(), []);
});

import { readFileSync } from 'node:fs';
test('ConnectionDiagnosticsSheet initializes all required RecoverySummary fields including reused and reconnected', () => {
  const sheet = readFileSync(new URL('../entry/src/main/ets/ui/ConnectionDiagnosticsSheet.ets', import.meta.url), 'utf8');
  const match = sheet.match(/@State private recovery: RecoverySummary = (\{[^}]+\});/);
  assert.ok(match, 'missing initial RecoverySummary state');
  const initial = Function('return (' + match[1] + ');')();
  assert.deepEqual(initial, { count: 0, canceled: 0, duplicates: 0, reused: 0, reconnected: 0 });
  const definedKeys = Object.entries(new RecoveryMetrics().summary()).filter(([, v]) => v !== undefined).map(([k]) => k).sort();
  assert.deepEqual(Object.keys(initial).sort(), definedKeys);
});

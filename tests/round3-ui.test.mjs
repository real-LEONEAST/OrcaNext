import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { inspectPairingOffer, pairingAddress, parsePairingOffer } from '../entry/src/main/ets/protocol/PairingOffer.ets';
import {
  ConnectionDiagnostics, DiagnosticChannel, DiagnosticCode, DiagnosticPreference, DiagnosticStage, DiagnosticStatus,
  setDiagnosticsRecording
} from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import {
  canSendDraft, disclosureDirection, DISCLOSURE_GAP, isDetailSelected, transcriptGap
} from '../entry/src/main/ets/ui/models/UiPolish.ets';

const palette = mode => Object.fromEntries(JSON.parse(readFileSync(new URL(
  '../entry/src/main/resources/' + mode + '/element/color.json', import.meta.url), 'utf8'))
  .color.map(({ name, value }) => [name, value]));

function luminance(hex) {
  const channels = hex.slice(1).match(/../g).map(pair => parseInt(pair, 16) / 255);
  const [r, g, b] = channels.map(value => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrast(foreground, background) {
  const [dark, light] = [luminance(foreground), luminance(background)].sort((a, b) => a - b);
  return (light + 0.05) / (dark + 0.05);
}

test('per-computer diagnostic history caps at thirty and preserves chronological order across pairing', () => {
  setDiagnosticsRecording(true);
  const log = new ConnectionDiagnostics();
  const pairing = new ConnectionDiagnostics();
  const now = 1760000000000;
  for (let index = 0; index < 40; index++) {
    log.record(DiagnosticChannel.Lan, DiagnosticStage.Dial, DiagnosticCode.Started, now + index, now + index);
  }
  pairing.record(DiagnosticChannel.Relay, DiagnosticStage.Ready, DiagnosticCode.Connected, now + 45, now + 60);
  let observations = 0;
  const stop = log.observe(() => observations++);
  log.merge(pairing);
  stop();
  assert.equal(observations, 2);
  assert.equal(log.entries.length, 30);
  assert.equal(log.entries[0].time, now + 11);
  assert.equal(log.entries.at(-1).elapsedMs, 15);
  assert.equal(pairing.entries.length, 1);
});

test('diagnostic collection and export reject credentials, addresses, paths and conversation text', () => {
  setDiagnosticsRecording(true);
  const log = new ConnectionDiagnostics();
  const now = Date.parse('2026-12-04T00:00:00.000Z');
  const markers = [
    'deviceToken=synthetic-ticket', 'inviteToken=synthetic-invite', 'resumeToken=synthetic-resume',
    'privateKey=synthetic-key', '192.0.2.18', '2001:db8::1', 'ws://desktop.example.test/?key=synthetic',
    'Q:\\fixture\\private.txt', '/fixture/private.txt', '对话正文样本'
  ];
  for (const marker of markers) {
    log.record(marker, DiagnosticStage.Dial, DiagnosticCode.Started, now, now);
    log.record(DiagnosticChannel.Lan, marker, DiagnosticCode.Started, now, now);
    log.record(DiagnosticChannel.Lan, DiagnosticStage.Dial, marker, now, now);
    log.record(DiagnosticChannel.Lan, DiagnosticStage.Dial, DiagnosticCode.Started, now, marker);
    const report = log.report(marker, marker, marker);
    assert.ok(!report.includes(marker));
  }
  assert.deepEqual(log.entries, []);
  log.record(DiagnosticChannel.Lan, DiagnosticStage.Error, DiagnosticCode.Network, now - 42, now);
  log.entries[0].code = markers[0];
  assert.equal(log.report(DiagnosticStatus.Failed, DiagnosticPreference.Auto), [
    'OrcaNext 脱敏连接诊断', '状态　连接失败', '当前通道　无', '连接偏好　自动', '最近事件（新到旧）',
    '2026-12-04T00:00:00.000Z · 局域网直连 · 错误 · 42 ms · N01'
  ].join('\n'));
});

test('pairing preview separates expiry from invalid input and only renders host and port', () => {
  const address = 'wss://desktop.example.test:6768/path?credential=synthetic';
  const now = 1760000000000;
  const fixture = {
    v: 2, endpoint: address, deviceToken: 'synthetic-ticket', publicKeyB64: Buffer.alloc(32).toString('base64'),
    relay: { v: 1, directorUrl: 'https://director.example.test', cellUrl: 'https://cell.example.test',
      assignmentEpoch: 1, relayHostId: 'abcdefghijklmnop', e2eeFraming: 2,
      inviteToken: 'a'.repeat(43), inviteExpiresAt: now + 1000 }
  };
  const link = 'orca://pair?code=' + Buffer.from(JSON.stringify(fixture)).toString('base64url');
  const preview = inspectPairingOffer(link, now);
  assert.equal(pairingAddress(preview.offer.endpoint), 'desktop.example.test:6768');
  assert.equal(pairingAddress('wss://user:pass@desktop.example.test'), '');
  assert.deepEqual(inspectPairingOffer(link, now + 1000), { expired: true });
  assert.deepEqual(inspectPairingOffer('invalid-payload', now), {});
  assert.equal(parsePairingOffer(link, now + 1000), null);
});

test('composer enables meaningful writable drafts and both button palettes meet icon contrast', () => {
  assert.equal(canSendDraft(true, false, ' \n ', 0), false);
  assert.equal(canSendDraft(true, false, '', 1), true);
  assert.equal(canSendDraft(true, false, '消息', 0), true);
  assert.equal(canSendDraft(false, false, '消息', 1), false);
  assert.equal(canSendDraft(true, true, '消息', 1), false);
  for (const mode of ['base', 'dark']) {
    const p = palette(mode);
    assert.ok(contrast(p.orca_send_disabled_ink, p.orca_send_disabled) >= 3, mode);
    assert.ok(contrast(p.orca_send_ink, p.orca_primary) >= 3, mode);
    assert.equal(p.orca_send_ink, '#FFFFFF');
  }
});

test('inline code and selection titles meet text contrast and focus colors meet icon contrast', () => {
  for (const mode of ['base', 'dark']) {
    const p = palette(mode);
    for (const surface of [p.orca_code_surface, p.orca_background, p.orca_soft_accent]) {
      assert.ok(contrast(p.orca_code_ink, surface) >= 4.5, mode);
    }
    assert.ok(contrast(p.orca_rail_active, p.orca_list_selected) >= 4.5, mode);
    assert.ok(contrast(p.orca_rail_active, p.orca_rail_selection) >= 3, mode);
    assert.ok(contrast(p.orca_on_primary, p.orca_primary) >= 4.5, mode);
    assert.equal(p.orca_on_primary, '#FFFFFF', mode);
  }
});

test('wide selection requires the visible detail to match both its computer and row', () => {
  assert.equal(isDetailSelected(true, 'host-a', 'host-a', 'row-a', 'row-a'), true);
  assert.equal(isDetailSelected(true, 'host-a', 'host-b', 'row-a', 'row-a'), false);
  assert.equal(isDetailSelected(true, 'host-a', 'host-a', 'row-a', 'row-b'), false);
  assert.equal(isDetailSelected(false, 'host-a', 'host-a', 'row-a', 'row-a'), false);
  assert.equal(isDetailSelected(true, 'host-a', 'host-a', '', ''), false);
});

test('compact rows use a smaller gap while regular disclosures and the down chevron stay unchanged', () => {
  assert.equal(DISCLOSURE_GAP, 5);
  assert.equal(transcriptGap('tool', 'reasoning'), 3);
  assert.equal(transcriptGap('mail', 'elapsed'), 3);
  assert.equal(transcriptGap('elapsed', 'automation-run'), 3);
  assert.equal(transcriptGap('markdown', 'item-card'), 16);
  assert.equal(transcriptGap('markdown', 'markdown'), 16);
  assert.equal(transcriptGap('diff', 'attachment'), DISCLOSURE_GAP);
  assert.equal(transcriptGap('markdown', 'tool'), 8);
  assert.equal(transcriptGap('reasoning', 'markdown'), 8);
  assert.equal(disclosureDirection(false), 'right');
  assert.equal(disclosureDirection(true), 'down');
  const chrome = readFileSync(new URL('../entry/src/main/ets/ui/Chrome.ets', import.meta.url), 'utf8');
  assert.match(chrome, /disclosureDirection\(this\.expanded\) === 'down'/);
  assert.match(chrome, /SymbolGlyph\(\$r\('sys\.symbol\.chevron_right'\)\)/);
  assert.match(chrome, /\.rotate\(\{ angle: this\.angle \}\)/);
});

import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import nacl from 'tweetnacl';
import { FrameCipher, LegacyCipher, V2Cipher, FRAME_TEXT, FRAME_BINARY } from '../entry/src/main/ets/crypto/FrameCipher.ets';
import { ClientHandshake, allowLegacyRetry } from '../entry/src/main/ets/crypto/ClientHandshake.ets';
import { encodeTranscript, deriveKeys } from '../entry/src/main/ets/crypto/KeySchedule.ets';
import { utf8 } from '../entry/src/main/ets/protocol/Bytes.ets';
import { parsePairingUri } from '../entry/src/main/ets/protocol/PairingUri.ets';
import { parsePairingOffer } from '../entry/src/main/ets/protocol/PairingOffer.ets';
import { AssetCredentialStore, PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { asset } from './platform/storage.mjs';
import { reconnectDelay } from '../entry/src/main/ets/session/HostSession.ets';

const vectors = JSON.parse(readFileSync(new URL('./fixtures/upstream-v2.json', import.meta.url), 'utf8'));
const b64 = bytes => Buffer.from(bytes).toString('base64');
const repeat = value => b64(new Uint8Array(32).fill(value));
const hex = bytes => Buffer.from(bytes).toString('hex');
const code = value => Buffer.from(JSON.stringify(value)).toString('base64url');

function fixture() {
  const context = {
    protocol: 'orca-mobile-e2ee', initiator: 'mobile', responder: 'desktop', transport: 'relay',
    relayHostId: 'AbCdEf0123_-xyZ9'
  };
  const hello = {
    type: 'e2ee_hello', v: 2, clientPublicKeyB64: repeat(1), clientNonceB64: repeat(2),
    capabilities: { framing: [2], payloadKinds: ['text', 'binary'] }, context
  };
  const ready = {
    type: 'e2ee_ready', v: 2, desktopPublicKeyB64: repeat(3), clientNonceB64: repeat(2),
    desktopNonceB64: repeat(4), selection: { framing: 2, payloadKinds: ['text', 'binary'] }, context
  };
  const shared = new Uint8Array(32).fill(5);
  return { hello, ready, shared };
}

test('pairing accepts URI, old fragment and bare UTF-8 offer and preserves valid relay metadata', () => {
  const offer = {
    v: 2, endpoint: 'ws://desktop.example.test:6768', deviceToken: 'test-fixture-中文',
    publicKeyB64: repeat(3), scope: 'mobile', pairedDeviceId: 'fixture-device',
    hostDescriptor: { installationId: '12345678-1234-4000-8000-000000000000' },
    relay: {
      v: 1, directorUrl: 'https://director.example.test', cellUrl: 'https://cell.example.test',
      assignmentEpoch: 0, relayHostId: 'AbCdEf0123_-xyZ9', inviteToken: 'z'.repeat(43),
      inviteExpiresAt: 6000, e2eeFraming: 2
    }
  };
  const value = code(offer);
  for (const input of [value, 'orca://pair/#' + value, 'orca://pair?code=' + value]) {
    const parsed = parsePairingOffer(input, 5000);
    assert.equal(parsed.deviceToken, offer.deviceToken);
    assert.deepEqual(parsed.relay, offer.relay);
    assert.equal(parsed.hostDescriptor.installationId, offer.hostDescriptor.installationId);
  }
  assert.equal(parsePairingOffer(value, 6000), null);
  assert.equal(parsePairingOffer(code({ ...offer, scope: 'runtime' }), 5000), null);
  assert.equal(parsePairingOffer(code({ ...offer, relay: { ...offer.relay, cellUrl: 'https://cell.example.test/' } }), 5000), null);
  assert.equal(parsePairingOffer(code({ ...offer, v: 1 }), 5000), null);
  assert.equal(parsePairingOffer(code({ ...offer, deviceToken: 'a'.repeat(65537) }), 5000), null);
  assert.equal(parsePairingOffer(Buffer.from([255, 255]).toString('base64url')), null);
  assert.equal(parsePairingUri('orca://pair?code=%'), null);
  assert.equal(parsePairingUri('orca://pair/unexpected?code=' + value), null);
  assert.equal(parsePairingUri('A'.repeat(131073)), null);
});

test('encodes an empty text field as zero bytes on HarmonyOS', () => {
  assert.deepEqual(utf8(''), new Uint8Array(0));
});

test('matches fixed upstream transcript, HKDF and four directional XSalsa20 frames byte for byte', () => {
  const { hello, ready, shared } = fixture();
  assert.equal(encodeTranscript(hello, ready).length, vectors.transcriptLength);
  const keys = deriveKeys(shared, hello, ready);
  assert.equal(hex(keys.transcriptHash), vectors.transcriptHashHex);
  assert.equal(hex(keys.mobileToDesktop), vectors.mobileToDesktopKeyHex);
  assert.equal(hex(keys.desktopToMobile), vectors.desktopToMobileKeyHex);
  assert.equal(hex(keys.sessionId), vectors.sessionIdHex);
  const mobile = new V2Cipher(keys);
  const desktop = new V2Cipher(deriveKeys(shared, hello, ready), false);
  const payloads = [new TextEncoder().encode('Orca 字节'), Uint8Array.of(0, 19, 255, 128)];
  const ciphers = [mobile, desktop];
  for (const [direction, sender] of ciphers.entries()) {
    const receiver = ciphers[1 - direction];
    const frames = payloads.map((payload, kind) => sender.seal(payload, kind));
    assert.deepEqual(frames.map(hex), vectors.frames[direction]);
    assert.throws(() => receiver.open(frames[1], FRAME_BINARY), /counter/);
    assert.throws(() => receiver.open(frames[0], FRAME_BINARY), /kind/);
    const tampered = frames[0].slice();
    tampered[tampered.length - 1] ^= 1;
    assert.throws(() => receiver.open(tampered, FRAME_TEXT), /authentication/);
    assert.deepEqual(receiver.open(frames[0], FRAME_TEXT), payloads[0]);
    assert.throws(() => receiver.open(frames[0], FRAME_TEXT), /counter/);
    assert.deepEqual(receiver.open(frames[1], FRAME_BINARY), payloads[1]);
  }
  const wrongSession = { ...keys, sessionId: keys.sessionId.slice() };
  wrongSession.sessionId[31] ^= 1;
  assert.throws(() => new V2Cipher(wrongSession, false).open(Buffer.from(vectors.frames[0][0], 'hex'), FRAME_TEXT), /header/);
  assert.ok(mobile instanceof FrameCipher);
});

test('legacy secretbox wire bytes match TweetNaCl and v2 latch refuses a legacy handshake', () => {
  const nonce = new Uint8Array(24).fill(19);
  const key = new Uint8Array(32).fill(42);
  const payload = new Uint8Array([0, 18, 255]);
  const random = { bytes: len => new Uint8Array(len).fill(19) };
  const cipher = new LegacyCipher(key, random);
  const reference = Buffer.concat([nonce, nacl.secretbox(payload, nonce, key)]);
  assert.equal(hex(cipher.seal(payload, FRAME_BINARY)), hex(reference));
  assert.deepEqual(cipher.open(reference, FRAME_BINARY), payload);
  assert.equal(allowLegacyRetry(2, true, 4001, 1), true);
  assert.equal(allowLegacyRetry(2, true, 4001, 2), false);
  assert.equal(allowLegacyRetry(2, false, 4001, 1), false);
  assert.equal(allowLegacyRetry(2, true, 1006, 1), false);
  const peer = b64(nacl.scalarMult.base(key));
  const latch = { version: () => 2, async latchV2() {} };
  assert.throws(() => new ClientHandshake(peer, 1, latch, random), { kind: 'downgrade' });
  const v2 = new ClientHandshake(peer, 2, latch, random);
  assert.throws(() => v2.acceptReady('{"type":"e2ee_ready"}', 'test-fixture'), { kind: 'downgrade' });
  v2.destroy();
});

test('credential shim covers 1024-byte asset boundaries, multibyte round-trip and cleanup', async () => {
  const store = new AssetCredentialStore();
  const token = '秘'.repeat(1100);
  await store.put('fixture-slot', token);
  assert.equal(await store.get('fixture-slot'), token);
  await store.remove('fixture-slot');
  assert.equal(await store.get('fixture-slot'), undefined);
});

test('an interrupted secure credential write is hidden and can be retried without overwriting a committed slot', async t => {
  const slot = 'partial-write-fixture';
  const token = '文'.repeat(500);
  const store = new AssetCredentialStore();
  const add = asset.add;
  const rejectChunk = t.mock.method(asset, 'add', async attributes => {
    const alias = Buffer.from(attributes.get(asset.Tag.ALIAS)).toString();
    if (alias.endsWith('/' + slot + '/2')) throw new Error('fixture interrupted credential write');
    return add(attributes);
  });
  await assert.rejects(store.put(slot, token), /interrupted credential write/);
  const reopened = new AssetCredentialStore();
  assert.equal(await reopened.get(slot), undefined);
  rejectChunk.mock.restore();
  await reopened.put(slot, token);
  await assert.rejects(reopened.put(slot, 'wrong fixture value'), /already in use/);
  assert.equal(await reopened.get(slot), token);
  await reopened.remove(slot);
});

test('v2 key latch hydrates from Preferences after reconnect and backoff is capped', async () => {
  const store = await PreferencesHostStore.open({});
  const pinned = repeat(17);
  assert.equal(store.version(pinned), 1);
  await store.latchV2(pinned);
  assert.equal((await PreferencesHostStore.open({})).version(pinned), 2);
  assert.deepEqual([0, 1, 2, 8, 25].map(reconnectDelay), [500, 1000, 2000, 60000, 60000]);
});

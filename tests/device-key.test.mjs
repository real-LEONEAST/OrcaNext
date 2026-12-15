import assert from 'node:assert/strict';
import test from 'node:test';
import nacl from 'tweetnacl';
import {
  buildDeviceKeyRegistration, deviceProofMessage, sanitizeDeviceLabel, signDeviceProof
} from '../entry/src/main/ets/crypto/DeviceKey.ets';

const transcript = Buffer.alloc(32, 7).toString('base64');
const random = {
  bytes(length) {
    return new Uint8Array(length).fill(9);
  }
};

test('registers a device label only when the host advertises device-key.v1', () => {
  assert.equal(buildDeviceKeyRegistration(undefined, transcript, 'Mate 80', random), undefined);
  assert.equal(buildDeviceKeyRegistration(['pairing.ticket-exchange.v1'], transcript, 'Mate 80', random), undefined);
  assert.equal(buildDeviceKeyRegistration(['pairing.device-key.v1'], undefined, 'Mate 80', random), undefined);

  const registration = buildDeviceKeyRegistration(['pairing.device-key.v1'], transcript, 'Mate 80', random);
  assert.equal(registration.deviceLabel, 'Mate 80');
  assert.equal(Buffer.from(registration.devicePublicKeyB64, 'base64').length, 32);
  assert.equal(Buffer.from(registration.deviceProofB64, 'base64').length, 64);
});

test('the device proof is a detached Ed25519 signature over the domain-separated transcript', () => {
  const registration = buildDeviceKeyRegistration(['pairing.device-key.v1'], transcript, 'Mate 80', random);
  const message = deviceProofMessage(transcript);
  assert.equal(Buffer.from(message).toString('utf8').startsWith('orca-device-proof/v1\0register\0'), true);
  assert.equal(
    nacl.sign.detached.verify(
      message,
      new Uint8Array(Buffer.from(registration.deviceProofB64, 'base64')),
      new Uint8Array(Buffer.from(registration.devicePublicKeyB64, 'base64'))
    ),
    true
  );

  const pair = { publicKeyB64: registration.devicePublicKeyB64, secretKeyB64: Buffer.alloc(32, 1).toString('base64') };
  assert.throws(() => signDeviceProof(pair, transcript));
});

test('device labels drop control and bidi characters and stay within the host limit', () => {
  assert.equal(sanitizeDeviceLabel('  Mate\u0000 80 \u202ePro ', 'HarmonyOS'), 'Mate 80 Pro');
  assert.equal(sanitizeDeviceLabel('\u0001\u0002', 'HarmonyOS'), 'HarmonyOS');
  assert.equal(sanitizeDeviceLabel(undefined, 'HarmonyOS'), 'HarmonyOS');
  assert.equal(sanitizeDeviceLabel('x'.repeat(80), 'HarmonyOS').length, 64);
});

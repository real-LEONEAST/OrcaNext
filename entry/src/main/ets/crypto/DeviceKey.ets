import { deviceInfo } from '@kit.BasicServicesKit';
import { concatBytes, fromBase64, toBase64, utf8 } from '../protocol/Bytes';
import nacl from './vendor/tweetnacl/nacl';
import { RandomSource } from './Random';

export const DEVICE_KEY_CAPABILITY = 'pairing.device-key.v1';
export const REGISTER_DEVICE_KEY_METHOD = 'pairing.registerDeviceKey';

const PROOF_DOMAIN = 'orca-device-proof/v1';
const PROOF_PURPOSE = 'register';
const LABEL_LIMIT = 64;

export interface DeviceKeyPair {
  publicKeyB64: string;
  secretKeyB64: string;
}

export interface DeviceKeyRegistration {
  devicePublicKeyB64: string;
  deviceProofB64: string;
  deviceLabel: string;
}

function isValidLabelChar(code: number): boolean {
  if (code < 0x20 || code === 0x7f) {
    return false;
  }
  if (code >= 0x200e && code <= 0x200f) {
    return false;
  }
  if (code >= 0x202a && code <= 0x202e) {
    return false;
  }
  return code < 0x2066 || code > 0x2069;
}

// Mirrors upstream sanitizeDeviceLabel: drop controls and bidi marks, collapse spaces, cap length.
export function sanitizeDeviceLabel(value: string | undefined, fallback: string): string {
  if (!value) {
    return fallback;
  }
  let cleaned = '';
  for (let index = 0; index < value.length; index++) {
    const code = value.charCodeAt(index);
    if (isValidLabelChar(code)) {
      cleaned += value.charAt(index);
    }
  }
  cleaned = cleaned.replace(/\s+/g, ' ').trim().slice(0, LABEL_LIMIT);
  return cleaned.length > 0 ? cleaned : fallback;
}

export function defaultDeviceLabel(): string {
  return sanitizeDeviceLabel(deviceInfo.marketName, sanitizeDeviceLabel(deviceInfo.productModel, 'HarmonyOS'));
}

export function generateDeviceKeyPair(random: RandomSource): DeviceKeyPair {
  const pair = nacl.sign.keyPair.fromSeed(random.bytes(nacl.sign.seedLength));
  return {
    publicKeyB64: toBase64(new Uint8Array(pair.publicKey)),
    secretKeyB64: toBase64(new Uint8Array(pair.secretKey))
  };
}

export function deviceProofMessage(transcriptHashB64: string): Uint8Array {
  const transcript = fromBase64(transcriptHashB64);
  if (transcript.length !== 32) {
    throw new Error('Invalid E2EE v2 transcript hash');
  }
  return concatBytes([utf8(PROOF_DOMAIN + '\0' + PROOF_PURPOSE + '\0'), transcript]);
}

export function signDeviceProof(pair: DeviceKeyPair, transcriptHashB64: string): string {
  const secretKey = fromBase64(pair.secretKeyB64);
  if (secretKey.length !== nacl.sign.secretKeyLength) {
    throw new Error('Invalid mobile Ed25519 secret key');
  }
  try {
    const signature = nacl.sign.detached(deviceProofMessage(transcriptHashB64), secretKey);
    return toBase64(new Uint8Array(signature));
  } finally {
    secretKey.fill(0);
  }
}

export function buildDeviceKeyRegistration(capabilities: string[] | undefined, transcriptHashB64: string | undefined,
  label: string, random: RandomSource): DeviceKeyRegistration | undefined {
  if (!transcriptHashB64 || !capabilities?.includes(DEVICE_KEY_CAPABILITY)) {
    return undefined;
  }
  const pair = generateDeviceKeyPair(random);
  return {
    devicePublicKeyB64: pair.publicKeyB64,
    deviceProofB64: signDeviceProof(pair, transcriptHashB64),
    deviceLabel: sanitizeDeviceLabel(label, 'HarmonyOS')
  };
}

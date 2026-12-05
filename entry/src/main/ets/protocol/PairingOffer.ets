import { url } from '@kit.ArkTS';
import { fromBase64, readUtf8, utf8 } from './Bytes';
import { parsePairingUri } from './PairingUri';

export interface HostDescriptor {
  installationId: string;
  machineBinding?: string;
}

export interface RelayRoute {
  v: number;
  directorUrl: string;
  cellUrl: string;
  assignmentEpoch: number;
  relayHostId: string;
  e2eeFraming: number;
}

export interface PairingRelay extends RelayRoute {
  inviteToken: string;
  inviteExpiresAt: number;
}

export interface PairingOffer {
  v: number;
  endpoint: string;
  deviceToken: string;
  publicKeyB64: string;
  pairedDeviceId?: string;
  scope?: string;
  hostDescriptor?: HostDescriptor;
  relay?: PairingRelay;
}

const BASE64_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function decodePairingBytes(code: string): Uint8Array {
  let base64 = code.replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '');
  const remainder = base64.length % 4;
  if (remainder === 1) {
    throw new Error('Invalid pairing code length');
  }
  // Older saved codes may have nonzero unused tail bits. Normalize those before strict decoding.
  if (remainder !== 0) {
    const last = BASE64_ALPHABET.indexOf(base64.charAt(base64.length - 1));
    const mask = remainder === 2 ? 0x30 : 0x3c;
    base64 = base64.slice(0, -1) + BASE64_ALPHABET.charAt(last & mask);
  }
  return fromBase64(base64.padEnd(Math.ceil(base64.length / 4) * 4, '='));
}

function bounded(value: Object | undefined, max: number): boolean {
  return typeof value === 'string' && value.length > 0 && value.length <= max;
}

export function httpsOrigin(value: string): boolean {
  try {
    return bounded(value, 2048) && utf8(value).length <= 2048 &&
      value.startsWith('https://') && url.URL.parseURL(value).origin === value;
  } catch {
    return false;
  }
}

export function validRelayRoute(relay?: RelayRoute | null): boolean {
  return !!relay && relay.v === 1 && relay.e2eeFraming === 2 &&
    httpsOrigin(relay.directorUrl) && httpsOrigin(relay.cellUrl) &&
    Number.isSafeInteger(relay.assignmentEpoch) && relay.assignmentEpoch >= 0 &&
    bounded(relay.relayHostId, 16) && /^[A-Za-z0-9_-]{16}$/.test(relay.relayHostId);
}

function validRelay(relay: PairingRelay, now: number): boolean {
  return validRelayRoute(relay) &&
    bounded(relay.inviteToken, 43) && /^[A-Za-z0-9_-]{43}$/.test(relay.inviteToken) &&
    Number.isSafeInteger(relay.inviteExpiresAt) && relay.inviteExpiresAt > 0 &&
    relay.inviteExpiresAt <= now + 630000;
}

function parseDescriptor(value?: HostDescriptor): HostDescriptor | undefined {
  if (!value || typeof value.installationId !== 'string' ||
    !/^[\da-f]{8}-[\da-f]{4}-4[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/.test(value.installationId) ||
    (value.machineBinding !== undefined &&
    (!bounded(value.machineBinding, 43) || !/^[A-Za-z0-9_-]{43}$/.test(value.machineBinding)))) {
    return undefined;
  }
  return { installationId: value.installationId, machineBinding: value.machineBinding };
}

export interface PairingOfferResult {
  offer?: PairingOffer;
  expired?: boolean;
}

export function pairingAddress(endpoint: string): string {
  try {
    const address = url.URL.parseURL(endpoint);
    if ((address.protocol === 'ws:' || address.protocol === 'wss:') && address.hostname.length > 0 &&
      !address.username && !address.password && !address.hash) {
      return address.host;
    }
  } catch {
    // A malformed address has no preview.
  }
  return '';
}

export function inspectPairingOffer(input: string, now: number = Date.now(), includeExpired: boolean = false): PairingOfferResult {
  const uri = parsePairingUri(input);
  if (!uri) {
    return {};
  }
  try {
    const offer = JSON.parse(readUtf8(decodePairingBytes(uri.code))) as PairingOffer;
    if (!offer || offer.v !== 2 || !bounded(offer.endpoint, 16 * 1024) ||
      !bounded(offer.deviceToken, 64 * 1024) || !bounded(offer.publicKeyB64, 4096) ||
      (offer.pairedDeviceId !== undefined && !bounded(offer.pairedDeviceId, 128)) ||
      (offer.scope !== undefined && offer.scope !== 'mobile' && offer.scope !== 'runtime')) {
      return {};
    }
    if (offer.relay !== undefined && (offer.scope === 'runtime' ||
      fromBase64(offer.publicKeyB64).length !== 32 || !validRelay(offer.relay, now))) {
      return {};
    }
    const expired = !!offer.relay && offer.relay.inviteExpiresAt <= now;
    if (expired && !includeExpired) {
      return { expired: true };
    }
    const inspected: PairingOfferResult = { offer: {
      v: 2, endpoint: offer.endpoint, deviceToken: offer.deviceToken, publicKeyB64: offer.publicKeyB64,
      pairedDeviceId: offer.pairedDeviceId, scope: offer.scope, hostDescriptor: parseDescriptor(offer.hostDescriptor),
      relay: offer.relay
    } };
    if (expired) inspected.expired = true;
    return inspected;
  } catch {
    return {};
  }
}

export function parsePairingOffer(input: string, now: number = Date.now()): PairingOffer | null {
  return inspectPairingOffer(input, now).offer ?? null;
}

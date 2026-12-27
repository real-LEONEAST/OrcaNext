import { sha256 } from '../crypto/vendor/noble/sha2';
import { toBase64Url, utf8 } from '../protocol/Bytes';
import { PairingOffer } from '../protocol/PairingOffer';
import { CredentialStore, storageError } from '../storage/HostStores';

export interface PairingAttempt {
  v: number;
  state: 'pending' | 'paired' | 'canceled';
  hostId: string;
  slot: string;
  previousSlot?: string;
  ticket?: string;
  deviceId?: string;
}

type AttemptFailure = 'canceled' | 'used' | 'different_host';

export class PairingAttemptError extends Error implements Error {
  readonly kind: AttemptFailure;

  constructor(kind: AttemptFailure) {
    super(kind === 'different_host' ? 'Different computer' :
      kind === 'canceled' ? 'Pairing attempt canceled' : 'Pairing offer already used');
    this.kind = kind;
  }
}

export function pairingAttemptId(offer: PairingOffer): string {
  const relay = offer.relay;
  const identity = [offer.publicKeyB64, offer.deviceToken, offer.endpoint, offer.scope ?? '',
    offer.pairedDeviceId ?? '', offer.hostDescriptor?.installationId ?? '', offer.hostDescriptor?.machineBinding ?? '',
    relay?.relayHostId ?? '', relay?.inviteToken ?? '', relay?.inviteExpiresAt.toString() ?? '',
    relay?.directorUrl ?? '', relay?.cellUrl ?? '', relay?.assignmentEpoch.toString() ?? ''];
  return toBase64Url(sha256(utf8(JSON.stringify(identity))));
}

export async function readPairingAttempt(credentials: CredentialStore, id: string): Promise<PairingAttempt | undefined> {
  let raw: string | undefined;
  try {
    raw = await credentials.getPairing(id);
  } catch (error) {
    throw storageError(error as Error, 'Could not read the pairing attempt', 'pairing', 'read');
  }
  if (raw === undefined) return undefined;
  try {
    const attempt = JSON.parse(raw) as PairingAttempt;
    if (!attempt || attempt.v !== 1 || !/^[0-9a-f]{32}$/.test(attempt.slot) ||
      !/^[0-9a-f]{32}$/.test(attempt.hostId) ||
      (attempt.previousSlot !== undefined && !/^[0-9a-f]{32}$/.test(attempt.previousSlot)) ||
      (attempt.state !== 'pending' && attempt.state !== 'paired' && attempt.state !== 'canceled') ||
      (attempt.ticket !== undefined && !/^[0-9a-f]{48}$/.test(attempt.ticket)) ||
      (attempt.deviceId !== undefined && (typeof attempt.deviceId !== 'string' || attempt.deviceId.length > 128))) {
      throw new Error('Invalid pairing recovery record');
    }
    return attempt;
  } catch (error) {
    throw storageError(error as Error, 'Invalid pairing attempt', 'pairing', 'read', 'corrupt');
  }
}

export async function savePairingAttempt(credentials: CredentialStore, id: string, attempt: PairingAttempt): Promise<void> {
  try {
    await credentials.putPairing(id, JSON.stringify(attempt));
  } catch (error) {
    throw storageError(error as Error, 'Could not save the pairing attempt', 'pairing', 'write');
  }
}

import { FramingLatch } from '../crypto/ClientHandshake';
import { HostDescriptor, RelayRoute } from '../protocol/PairingOffer';
import { TransportPreference } from '../transport/Transport';
import type { NotificationCursor } from '../rpc/AgentActivity';

export class LocalStorageError extends Error implements Error {
  constructor(message: string) {
    super(message);
  }
}

export interface HostProfile {
  hostId: string;
  name: string;
  endpoint: string;
  publicKeyB64: string;
  e2eeVersion: number;
  pairedDeviceId?: string;
  hostDescriptor?: HostDescriptor;
  relay?: RelayRoute;
  transportPreference?: TransportPreference;
}

export interface StoredHost {
  profile: HostProfile;
  credentialSlot: string;
  retiredCredentialSlots?: string[];
  pairingAttemptId?: string;
}

export interface HostStore extends FramingLatch {
  list(): StoredHost[];
  put(host: StoredHost): Promise<void>;
  remove(hostId: string): Promise<void>;
  notificationCursor?(hostId: string): NotificationCursor | undefined;
  saveNotificationCursor?(hostId: string, cursor: NotificationCursor): Promise<void>;
}

export interface CredentialStore {
  get(slot: string): Promise<string | undefined>;
  put(slot: string, token: string): Promise<void>;
  remove(slot: string): Promise<void>;
  getRelay(slot: string): Promise<string | undefined>;
  putRelay(slot: string, record: string): Promise<void>;
  removeRelay(slot: string): Promise<void>;
  getPairing(id: string): Promise<string | undefined>;
  putPairing(id: string, record: string): Promise<void>;
}

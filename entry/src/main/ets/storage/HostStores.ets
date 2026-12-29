import { FramingLatch } from '../crypto/ClientHandshake';
import { sha256 } from '../crypto/vendor/noble/sha2';
import { toBase64Url, utf8 } from '../protocol/Bytes';
import type { HostPathMemory } from '../transport/HostPathMemory';
import { HostDescriptor, RelayRoute } from '../protocol/PairingOffer';
import { TransportPreference } from '../transport/Transport';
import type { NotificationCursor } from '../rpc/AgentActivity';

export type StorageSource = 'credential' | 'catalog' | 'pairing' | 'relay';
export type StorageStage = 'read' | 'write' | 'remove';
export type StorageReason = 'missing' | 'uncommitted' | 'fragment' | 'corrupt' | 'locked' | 'memory' |
  'conflict' | 'service';

export function assetCode(code?: number): number | undefined {
  return code !== undefined && Number.isInteger(code) && code >= 24000001 && code <= 24000019 ? code : undefined;
}

export class LocalStorageError extends Error implements Error {
  readonly source: StorageSource;
  readonly stage: StorageStage;
  readonly reason: StorageReason;
  readonly code?: number;

  constructor(message: string, source: StorageSource, stage: StorageStage, reason: StorageReason, code?: number) {
    super(message);
    this.source = source;
    this.stage = stage;
    this.reason = reason;
    this.code = assetCode(code);
  }

  get needsPairing(): boolean {
    return this.stage === 'read' && this.source !== 'catalog' &&
      ['missing', 'uncommitted', 'fragment', 'corrupt'].includes(this.reason);
  }
}

interface AssetFailure {
  code?: number;
}

// Only callers' fixed descriptions and known Asset Store codes cross the storage boundary.
export function storageError(error: Object, message: string, source: StorageSource, stage: StorageStage,
  fallback: StorageReason = 'service'): LocalStorageError {
  if (error instanceof LocalStorageError) return error;
  const code = source === 'catalog' ? undefined : assetCode((error as AssetFailure)?.code);
  let reason = fallback;
  switch (code) {
    case 24000002: reason = 'missing'; break;
    case 24000003: reason = 'conflict'; break;
    case 24000004:
    case 24000005: reason = 'locked'; break;
    case 24000006: reason = 'memory'; break;
    case 24000007: reason = 'corrupt'; break;
  }
  return new LocalStorageError(message, source, stage, reason, code);
}

export interface HostProfile {
  hostId: string;
  name: string;
  endpoint: string;
  publicKeyB64: string;
  e2eeVersion: number;
  pairedDeviceId?: string;
  cacheIncarnation?: string;
  hostDescriptor?: HostDescriptor;
  relay?: RelayRoute;
  transportPreference?: TransportPreference;
}

export interface StoredHost {
  profile: HostProfile;
  credentialSlot: string;
  manualDisconnect?: boolean;
  retiredCredentialSlots?: string[];
  pairingAttemptId?: string;
}

// Bind hints to the pairing and both addresses without persisting another copy of either.
export function endpointVersion(stored: StoredHost): string {
  const host = stored.profile;
  const route = host.relay;
  return toBase64Url(sha256(utf8(JSON.stringify([stored.credentialSlot, host.publicKeyB64, host.endpoint,
    route?.directorUrl, route?.relayHostId, route?.cellUrl]))));
}

export interface HostStore extends FramingLatch {
  readonly pathMemory?: HostPathMemory;
  list(): StoredHost[];
  put(host: StoredHost): Promise<void>;
  remove(hostId: string): Promise<void>;
  notificationCursor?(hostId: string): NotificationCursor | undefined;
  saveNotificationCursor?(hostId: string, cursor: NotificationCursor): Promise<void>;
}

export interface CredentialStore {
  get(slot: string, required?: boolean): Promise<string | undefined>;
  put(slot: string, token: string): Promise<void>;
  remove(slot: string): Promise<void>;
  getRelay(slot: string): Promise<string | undefined>;
  putRelay(slot: string, record: string): Promise<void>;
  removeRelay(slot: string): Promise<void>;
  getPairing(id: string): Promise<string | undefined>;
  putPairing(id: string, record: string): Promise<void>;
}

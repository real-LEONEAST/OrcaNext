import { RelayRoute, httpsOrigin } from '../../protocol/PairingOffer';

export const BAD_CREDENTIAL = 4401;
export const HOST_OFFLINE = 4404;
export const PEER_DROPPED = 4408;
export const WRONG_CELL = 4409;
export const RATE_LIMIT = 4429;
export const DRAINING = 4503;

export interface RelayAssignment {
  v: number;
  cellUrl: string;
  assignmentEpoch: number;
}

export interface RelayDialCredential {
  kind: string;
  token: string;
  version?: number;
  expiresAt: number;
}

export interface RelayHello {
  type: string;
  ok: boolean;
  code?: number;
  credentialKind?: string;
  leaseExpiresAt?: number;
  e2eeHelloForwarded?: boolean;
  acceptedCredentialVersion?: number;
  acceptedAs?: string;
  resumeExpiresAt?: number;
  graceExpiresAt?: number;
}

export class RelayError extends Error implements Error {
  readonly kind: string;
  readonly retryAfterMs: number;

  constructor(kind: string, retryAfterMs: number = 0) {
    super('Relay: ' + kind);
    this.kind = kind;
    this.retryAfterMs = retryAfterMs;
  }
}

export function epochMs(value?: number): boolean {
  return value !== undefined && Number.isSafeInteger(value) && value >= 0;
}

export function positiveVersion(value?: number): boolean {
  return value !== undefined && Number.isSafeInteger(value) && value > 0;
}

export function updatedRoute(route: RelayRoute, next: RelayAssignment, allowUnchanged: boolean = false): RelayRoute {
  if (!next || next.v !== 1 || !httpsOrigin(next.cellUrl) ||
    !epochMs(next.assignmentEpoch) || next.assignmentEpoch < route.assignmentEpoch) {
    throw new RelayError('route');
  }
  if (next.assignmentEpoch === route.assignmentEpoch) {
    if (allowUnchanged && next.cellUrl === route.cellUrl) {
      return route;
    }
    throw new RelayError('route');
  }
  return {
    v: 1, relayHostId: route.relayHostId, directorUrl: route.directorUrl, e2eeFraming: 2,
    cellUrl: next.cellUrl, assignmentEpoch: next.assignmentEpoch
  };
}

export function relayCloseError(code: number, kind: string, reason: string = ''): RelayError {
  switch (code) {
    case BAD_CREDENTIAL: return new RelayError(kind === 'invite' ? 'invite_expired' : 'credential');
    case HOST_OFFLINE: return new RelayError(reason === 'attach-timeout' ? 'attach_timeout' : 'offline');
    case WRONG_CELL: return new RelayError('wrong_cell');
    case RATE_LIMIT: return new RelayError('rate_limit');
    case DRAINING: return new RelayError('draining');
    case PEER_DROPPED: return new RelayError('peer_dropped');
    default: return new RelayError('connect');
  }
}

export function relayRetryDelay(error: Error | undefined, failures: number, jitter: number): number {
  const exponent = Math.min(Math.max(failures, 0), 8);
  if (error instanceof RelayError) {
    if (error.kind === 'attach_timeout' && failures === 0) {
      return Math.floor(1000 * (1 + jitter));
    }
    if (error.kind === 'offline' || error.kind === 'attach_timeout') {
      const cap = Math.min(60000, 10000 * 2 ** exponent);
      return Math.floor(cap / 2 * (1 + jitter));
    }
    if (error.kind === 'rate_limit') {
      const cap = Math.min(120000, 10000 * 2 ** exponent);
      return Math.max(error.retryAfterMs, Math.floor(cap / 2 * (1 + jitter)));
    }
  }
  return Math.max(250, Math.floor(Math.min(30000, 500 * 2 ** exponent) * jitter));
}

export function validateHello(hello: RelayHello, credential: RelayDialCredential): void {
  if (hello.type !== 'relay-hello' || hello.ok !== true || hello.credentialKind !== credential.kind ||
    !epochMs(hello.leaseExpiresAt) ||
    (hello.e2eeHelloForwarded !== undefined && typeof hello.e2eeHelloForwarded !== 'boolean')) {
    throw new RelayError('protocol');
  }
  if (credential.kind === 'resume' && (!positiveVersion(hello.acceptedCredentialVersion) ||
    (credential.version !== undefined && hello.acceptedCredentialVersion !== credential.version) ||
    (hello.acceptedAs !== 'current' && hello.acceptedAs !== 'grace') ||
    !epochMs(hello.resumeExpiresAt) || (hello.graceExpiresAt !== undefined && !epochMs(hello.graceExpiresAt)))) {
    throw new RelayError('protocol');
  }
}

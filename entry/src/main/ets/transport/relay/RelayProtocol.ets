import { RelayRoute, httpsOrigin } from '../../protocol/PairingOffer';

export const BAD_CREDENTIAL = 4401;
export const HOST_OFFLINE = 4404;
export const PEER_DROPPED = 4408;
export const WRONG_CELL = 4409;
export const RATE_LIMIT = 4429;
export const DRAINING = 4503;

// NetworkKit, HTTP status and protocol close codes only. Never forward a native error message.
const NETWORK_CODES: number[] = [2300001, 2300003, 2300005, 2300006, 2300007, 2300008, 2300009,
  2300027, 2300028, 2300047, 2300052, 2300055, 2300056, 2300058, 2300059, 2300060, 2300077,
  2300997, 2300998, 2300999, 2302001, 2302002, 2302003, 2302004, 2302005, 2302006, 2302007, 2302998, 2302999];
const STATUS_CODES: number[] = [400, 401, 403, 404, 408, 429, 500, 502, 503, 504,
  1000, 1001, 1002, 1006, 1008, 1011, 1012, 1013, 1015, 4001, 4002, 4003,
  BAD_CREDENTIAL, HOST_OFFLINE, PEER_DROPPED, WRONG_CELL, RATE_LIMIT, DRAINING];

export function transportCode(code?: number): number | undefined {
  return code !== undefined && (NETWORK_CODES.includes(code) || STATUS_CODES.includes(code)) ? code : undefined;
}

interface NativeFailure {
  code?: number;
}

export function networkCode(error?: Object): number | undefined {
  const code = (error as NativeFailure)?.code;
  return code !== undefined && NETWORK_CODES.includes(code) ? code : undefined;
}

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
  readonly nativeCode?: number;
  readonly director: boolean;

  constructor(kind: string, retryAfterMs: number = 0, nativeCode?: number, director: boolean = false) {
    super('Relay: ' + kind);
    this.kind = kind;
    this.retryAfterMs = retryAfterMs;
    this.nativeCode = transportCode(nativeCode);
    this.director = director;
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

export function relayCloseError(code: number, kind: string, reason: string = '', director: boolean = false): RelayError {
  let failure = 'connect';
  switch (code) {
    case BAD_CREDENTIAL: failure = kind === 'invite' ? 'invite_expired' : 'credential'; break;
    case HOST_OFFLINE: failure = reason === 'attach-timeout' ? 'attach_timeout' : 'offline'; break;
    case WRONG_CELL: failure = 'wrong_cell'; break;
    case RATE_LIMIT: failure = 'rate_limit'; break;
    case DRAINING: failure = 'draining'; break;
    case PEER_DROPPED: failure = 'peer_dropped'; break;
  }
  return new RelayError(failure, 0, code, director);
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

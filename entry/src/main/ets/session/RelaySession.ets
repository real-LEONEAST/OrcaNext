import { RandomSource } from '../crypto/Random';
import { sha256 } from '../crypto/vendor/noble/sha2';
import { toBase64Url, utf8 } from '../protocol/Bytes';
import { RelayRoute, validRelayRoute } from '../protocol/PairingOffer';
import { RpcConnection, RpcError } from '../rpc/RpcConnection';
import { CredentialStore, LocalStorageError, storageError } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError, epochMs, positiveVersion } from '../transport/relay/RelayProtocol';
import { RelayWebSocketTransport, SaveRelayRoute } from '../transport/relay/RelayWebSocketTransport';

const ROTATION_WINDOW_MS = 7 * 24 * 60 * 60 * 1000;

interface Invite {
  token: string;
  expiresAt: number;
}

interface Resume extends Invite {
  version: number;
}

interface Pending {
  token: string;
  reqId: string;
}

interface Bundle {
  v: number;
  invite?: Invite;
  current?: Resume;
  grace?: Resume;
  pending?: Pending;
}

interface ProvisionParams {
  reqId: string;
  newResumeTokenHash: string;
  expectedCurrentHash?: string;
}

interface EndpointParams {
  installReqId?: string;
  resumeConfirmReqId?: string;
}

interface Receipt {
  v: number;
  reqId: string;
  currentVersion: number;
  resumeExpiresAt: number;
  graceExpiresAt?: number;
  authorizationMode: string;
}

interface InstallStatus {
  v: number;
  reqId: string;
  state: string;
  result?: Receipt;
}

interface ResumeConfirmation {
  v: number;
  reqId: string;
  currentVersion: number;
  acceptedAs: string;
  renewed: boolean;
  resumeExpiresAt: number;
  graceExpiresAt?: number;
}

interface Endpoints {
  v: number;
  relay: RelayRoute | null;
  installStatus?: InstallStatus;
  resumeConfirmation?: ResumeConfirmation;
}

function tokenHash(token: string): string {
  return toBase64Url(sha256(utf8(token)));
}

function validInvite(invite: Invite): boolean {
  return /^[A-Za-z0-9_-]{43}$/.test(invite.token) && epochMs(invite.expiresAt);
}

function validResume(resume: Resume): boolean {
  return validInvite(resume) && positiveVersion(resume.version);
}

function validReceipt(receipt: Receipt | undefined, reqId: string): boolean {
  return !!receipt && receipt.v === 1 && receipt.reqId === reqId &&
    (receipt.authorizationMode === 'authenticated-direct' || receipt.authorizationMode === 'relay-basis') &&
    positiveVersion(receipt.currentVersion) && epochMs(receipt.resumeExpiresAt) && receipt.resumeExpiresAt > Date.now() &&
    (receipt.graceExpiresAt === undefined || epochMs(receipt.graceExpiresAt));
}

function sameReceipt(left: Receipt, right: Receipt): boolean {
  return left.currentVersion === right.currentVersion && left.authorizationMode === right.authorizationMode &&
    left.resumeExpiresAt === right.resumeExpiresAt && left.graceExpiresAt === right.graceExpiresAt;
}

class PendingRelayInstall extends RelayError {
  constructor() {
    super('install');
  }
}

function canDeferInstall(error: Error): boolean {
  return error instanceof PendingRelayInstall || (error instanceof RpcError &&
    (error.code === 'timeout' || (error.remote && [
      'relay_unavailable', 'service_unavailable', 'unavailable', 'rate_limit', 'internal', 'internal_error',
      'method_not_found', 'method_not_supported', 'unknown_method'
    ].includes(error.code))));
}

function verifiedInstallStatus(endpoints: Endpoints, reqId: string): InstallStatus {
  const status = endpoints.installStatus;
  if (status === undefined) {
    throw new PendingRelayInstall();
  }
  if (!status || status.v !== 1 || status.reqId !== reqId || (status.state !== 'committed' && status.result !== undefined)) {
    throw new RelayError('install');
  }
  if (status.state === 'unknown') {
    throw new PendingRelayInstall();
  }
  return status;
}

export function initialRelayRecord(token: string, expiresAt: number): string {
  const bundle: Bundle = { v: 1, invite: { token, expiresAt } };
  return JSON.stringify(bundle);
}

export class RelaySession {
  private route: RelayRoute;
  private savingRoute?: Promise<void>;
  private savingLease?: Promise<void>;
  private readonly credentials: CredentialStore;
  private readonly slot: string;
  private readonly random: RandomSource;
  private readonly saveRoute: SaveRelayRoute;

  constructor(route: RelayRoute, credentials: CredentialStore, slot: string, random: RandomSource,
    saveRoute: SaveRelayRoute) {
    if (!validRelayRoute(route)) {
      throw new RelayError('route');
    }
    this.route = route;
    this.credentials = credentials;
    this.slot = slot;
    this.random = random;
    this.saveRoute = saveRoute;
  }

  get endpoint(): RelayRoute {
    return this.route;
  }

  async settled(): Promise<void> {
    // Only an issued write owns the slot. A canceled read can finish after the next foreground dial.
    await Promise.all([this.savingRoute?.catch(() => {}), this.savingLease?.catch(() => {})]);
  }

  transport(candidate: RelayDialCredential, current: () => boolean = () => true): RelayWebSocketTransport {
    return new RelayWebSocketTransport(this.route, candidate, (route: RelayRoute) => this.move(route, current));
  }

  // A racing redirect is private until this path wins authentication.
  speculativeTransport(candidate: RelayDialCredential, stage: SaveRelayRoute): RelayWebSocketTransport {
    return new RelayWebSocketTransport(this.route, candidate, stage);
  }

  async commitRedirect(route: RelayRoute, connection: RpcConnection): Promise<void> {
    await this.move(route, () => connection.isOpen);
  }

  async canRecoverInstall(): Promise<boolean> {
    const bundle = await this.read();
    return bundle.pending !== undefined || (bundle.current !== undefined && bundle.current.expiresAt > Date.now());
  }

  async candidates(invite?: RelayDialCredential): Promise<RelayDialCredential[]> {
    if (invite) {
      return [invite];
    }
    const bundle = await this.read();
    const now = Date.now();
    const result: RelayDialCredential[] = [];
    for (const lease of [bundle.current, bundle.grace]) {
      if (lease && lease.expiresAt > now) {
        result.push({ kind: 'resume', token: lease.token, expiresAt: lease.expiresAt, version: lease.version });
      }
    }
    if (bundle.pending) {
      // After an uncertain install, the pending token may already be live at the Relay.
      result.push({
        kind: 'resume', token: bundle.pending.token, expiresAt: Number.MAX_SAFE_INTEGER,
        version: bundle.current ? bundle.current.version + 1 : undefined
      });
    }
    if (bundle.invite && bundle.invite.expiresAt > now) {
      result.push({ kind: 'invite', token: bundle.invite.token, expiresAt: bundle.invite.expiresAt });
    }
    if (result.length === 0) {
      throw new RelayError(bundle.invite ? 'invite_expired' : 'credential');
    }
    return result;
  }

  // Re-read the lease: confirmation may have renewed it, or pairing may
  // have exchanged the original invitation for the first resume token.
  async resumeCandidate(previous?: RelayDialCredential): Promise<RelayDialCredential> {
    // A staged install is not a confirmed lease. Only ordinary selection may try to recover it.
    const bundle = await this.read();
    const resumes = [bundle.current, bundle.grace].filter(item => item && item.expiresAt > Date.now());
    const candidate = resumes.find(item => item?.token === previous?.token) ?? resumes[0];
    if (!candidate) {
      throw new RelayError('credential');
    }
    return { kind: 'resume', token: candidate.token, version: candidate.version, expiresAt: candidate.expiresAt };
  }

  async prepare(connection: RpcConnection, candidate?: RelayDialCredential, outerVersion?: number,
    firstPairing: boolean = false, savedLan: boolean = false): Promise<LocalStorageError | undefined> {
    let bundle: Bundle;
    try {
      bundle = await this.read();
    } catch (error) {
      // No lease transaction has started. Only a separately authenticated saved LAN path can proceed.
      if (savedLan && !candidate && !firstPairing && connection.isOpen &&
        connection.transportType === TransportType.LAN && error instanceof LocalStorageError &&
        error.source === 'relay' && error.stage === 'read') {
        return error;
      }
      throw error as Error;
    }
    this.checkOpen(connection);
    if (candidate?.kind === 'resume') {
      await this.confirmResume(connection, bundle, candidate, outerVersion);
      return undefined;
    }
    try {
      await this.install(connection, bundle, firstPairing);
    } catch (error) {
      const problem = error as Error;
      if (connection.transportType !== TransportType.LAN || !connection.isOpen || !canDeferInstall(problem) ||
        (firstPairing && (!bundle.invite || bundle.invite.expiresAt <= Date.now()))) {
        throw problem;
      }
      // The verified LAN connection can be saved while the secure record still holds the same install request.
    }
    return undefined;
  }

  private async install(connection: RpcConnection, bundle: Bundle, firstPairing: boolean = false): Promise<void> {
    const current = bundle.current;
    if (!bundle.pending && current && current.expiresAt > Date.now() &&
      (firstPairing || current.expiresAt - Date.now() > ROTATION_WINDOW_MS)) {
      return;
    }
    let pending = bundle.pending;
    const recovering = pending !== undefined;
    if (!pending) {
      if (firstPairing && (!bundle.invite || bundle.invite.expiresAt <= Date.now())) {
        throw new RelayError('invite_expired');
      }
      pending = {
        token: toBase64Url(this.random.bytes(32)),
        reqId: toBase64Url(this.random.bytes(16))
      };
      const staged: Bundle = { v: 1, invite: bundle.invite, current, grace: bundle.grace, pending };
      await this.write(staged, connection);
    }
    let endpoints: Endpoints | undefined;
    if (recovering || (!bundle.invite && connection.transportType === TransportType.LAN)) {
      endpoints = await this.getEndpoints(connection, { installReqId: pending.reqId });
    }
    const status = endpoints ? verifiedInstallStatus(endpoints, pending.reqId) : undefined;
    let installed: Receipt | undefined;
    if (!endpoints || status?.state !== 'committed') {
      if (status && status.state !== 'not-found') {
        throw new RelayError('install');
      }
      if (firstPairing && (!bundle.invite || bundle.invite.expiresAt <= Date.now())) {
        throw new RelayError('invite_expired');
      }
      const params: ProvisionParams = {
        reqId: pending.reqId, newResumeTokenHash: tokenHash(pending.token),
        expectedCurrentHash: current ? tokenHash(current.token) : undefined
      };
      try {
        installed = await connection.call('pairing.provisionRelay', params) as Receipt;
      } catch (error) {
        if (error instanceof RpcError && error.remote && error.code === 'invite_expired') {
          throw new RelayError('invite_expired');
        }
        if (error instanceof RpcError && error.code !== 'disconnected' && error.code !== 'timeout') {
          if (canDeferInstall(error)) {
            throw new PendingRelayInstall();
          }
          throw new RelayError('install');
        }
        throw error as Error;
      }
      if (!validReceipt(installed, pending.reqId)) {
        throw new RelayError('install');
      }
      endpoints = await this.getEndpoints(connection, { installReqId: pending.reqId });
    }
    const next = this.confirmedInstall(bundle, pending, endpoints, installed);
    await this.refreshRoute(endpoints, connection);
    await this.write(next, connection);
  }

  private confirmedInstall(bundle: Bundle, pending: Pending, endpoints: Endpoints, first?: Receipt): Bundle {
    const status = verifiedInstallStatus(endpoints, pending.reqId);
    if (status.state === 'not-found') {
      throw new PendingRelayInstall();
    }
    const receipt = status.result;
    if (status.state !== 'committed' ||
      !receipt || !validReceipt(receipt, pending.reqId) ||
      (first && !sameReceipt(first, receipt)) ||
      (bundle.current && receipt.currentVersion !== bundle.current.version + 1)) {
      throw new RelayError('install');
    }
    return {
      v: 1,
      current: { token: pending.token, version: receipt.currentVersion, expiresAt: receipt.resumeExpiresAt },
      grace: bundle.current && receipt.graceExpiresAt !== undefined
        ? { token: bundle.current.token, version: bundle.current.version, expiresAt: receipt.graceExpiresAt } : undefined
    };
  }

  private async confirmResume(connection: RpcConnection, bundle: Bundle, used: RelayDialCredential,
    outerVersion?: number): Promise<void> {
    const reqId = toBase64Url(this.random.bytes(16));
    const pending = bundle.pending;
    const endpoints = await this.getEndpoints(connection, { resumeConfirmReqId: reqId, installReqId: pending?.reqId });
    const receipt = endpoints.resumeConfirmation;
    if (!receipt || receipt.v !== 1 || receipt.reqId !== reqId ||
      (receipt.acceptedAs !== 'current' && receipt.acceptedAs !== 'grace') ||
      typeof receipt.renewed !== 'boolean' || !positiveVersion(receipt.currentVersion) ||
      !epochMs(receipt.resumeExpiresAt) || (receipt.graceExpiresAt !== undefined && !epochMs(receipt.graceExpiresAt))) {
      throw new RelayError('confirmation');
    }
    let next = bundle;
    if (pending && endpoints.installStatus?.state === 'committed') {
      if (endpoints.installStatus.result?.currentVersion !== receipt.currentVersion) {
        throw new RelayError('confirmation');
      }
      next = this.confirmedInstall(bundle, pending, endpoints);
    }
    const current = next.current;
    const lease = receipt.acceptedAs === 'current' ? current : next.grace;
    const expiry = receipt.acceptedAs === 'current' ? receipt.resumeExpiresAt : receipt.graceExpiresAt;
    if (!current || current.version !== receipt.currentVersion || lease?.token !== used.token ||
      lease.version !== (outerVersion ?? used.version) || (expiry ?? lease.expiresAt) <= Date.now()) {
      throw new RelayError('confirmation');
    }
    await this.refreshRoute(endpoints, connection);
    if (expiry !== undefined && expiry !== lease.expiresAt) {
      lease.expiresAt = expiry;
      await this.write(next, connection);
    } else if (next !== bundle) {
      await this.write(next, connection);
    }
  }

  private async getEndpoints(connection: RpcConnection, params: EndpointParams): Promise<Endpoints> {
    const response = await connection.call('pairing.getEndpoints', params) as Endpoints;
    if (!response || response.v !== 1 || !validRelayRoute(response.relay) ||
      response.relay?.relayHostId !== this.route.relayHostId || response.relay.directorUrl !== this.route.directorUrl) {
      throw new RelayError('route');
    }
    return response;
  }

  private async refreshRoute(endpoints: Endpoints, connection: RpcConnection): Promise<void> {
    const route = endpoints.relay;
    if (route && route.assignmentEpoch > this.route.assignmentEpoch) {
      const next: RelayRoute = {
        v: 1, directorUrl: route.directorUrl, cellUrl: route.cellUrl, assignmentEpoch: route.assignmentEpoch,
        relayHostId: route.relayHostId, e2eeFraming: 2
      };
      await this.move(next, () => connection.isOpen);
    }
  }

  private async move(route: RelayRoute, current: () => boolean): Promise<void> {
    // A redirect can arrive before authentication. Serialize saves and recheck ownership
    // after earlier disk writes, including writes issued by a retired network generation.
    const save = this.settled().then(async () => {
      if (!current()) {
        throw new RelayError('peer_dropped');
      }
      if (route.assignmentEpoch > this.route.assignmentEpoch) {
        await this.saveRoute(route);
        this.route = route;
      } else if (route.assignmentEpoch !== this.route.assignmentEpoch || route.cellUrl !== this.route.cellUrl) {
        throw new RelayError('route');
      }
    });
    this.savingRoute = save;
    try {
      await save;
    } finally {
      if (this.savingRoute === save) {
        this.savingRoute = undefined;
      }
    }
  }

  private async read(): Promise<Bundle> {
    let record: string | undefined;
    try {
      record = await this.credentials.getRelay(this.slot);
    } catch (error) {
      throw storageError(error as Error, 'Could not read the Relay credentials', 'relay', 'read');
    }
    if (record === undefined || record === '') return { v: 1 };
    try {
      const bundle = JSON.parse(record) as Bundle;
      if (!bundle || bundle.v !== 1 || (bundle.invite !== undefined && !validInvite(bundle.invite)) ||
        (bundle.current !== undefined && !validResume(bundle.current)) ||
        (bundle.grace !== undefined && !validResume(bundle.grace)) ||
        (bundle.pending !== undefined && (!/^[A-Za-z0-9_-]{43}$/.test(bundle.pending.token) ||
        !/^[A-Za-z0-9_-]{22}$/.test(bundle.pending.reqId)))) {
        throw new Error('Invalid Relay credential record');
      }
      return bundle;
    } catch (error) {
      throw storageError(error as Error, 'Could not read the Relay credentials', 'relay', 'read', 'corrupt');
    }
  }

  private checkOpen(connection: RpcConnection): void {
    if (!connection.isOpen) {
      throw new RpcError('disconnected', 'Relay setup canceled');
    }
  }

  private async write(bundle: Bundle, connection: RpcConnection): Promise<void> {
    this.checkOpen(connection);
    const saving = this.credentials.putRelay(this.slot, JSON.stringify(bundle));
    this.savingLease = saving;
    try {
      await saving;
    } catch (error) {
      throw storageError(error as Error, 'Could not save the Relay credentials', 'relay', 'write');
    } finally {
      if (this.savingLease === saving) this.savingLease = undefined;
    }
  }
}

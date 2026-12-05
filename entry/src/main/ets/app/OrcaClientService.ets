import { common } from '@kit.AbilityKit';
import { RandomSource, SystemRandom } from '../crypto/Random';
import { toHex } from '../protocol/Bytes';
import {
  PairingOffer, PairingRelay, RelayRoute, inspectPairingOffer, pairingAddress, parsePairingOffer
} from '../protocol/PairingOffer';
import { RpcConnection, RpcError, TransportFactory } from '../rpc/RpcConnection';
import type { NotificationCursor } from '../rpc/AgentActivity';
import { HarmonyPushRpc } from '../rpc/HarmonyPushRpc';
import { RuntimeRpc, RuntimeStatus } from '../rpc/RuntimeRpc';
import { ConnectionListener, ConnectionState, HostSession, SessionTarget } from '../session/HostSession';
import {
  ConnectionDiagnostics, DiagnosticCode, DiagnosticStage, diagnosticChannel
} from '../session/ConnectionDiagnostics';
import { RelaySession, initialRelayRecord } from '../session/RelaySession';
import { AssetCredentialStore, PreferencesHostStore, openChatTailCache } from '../storage/HarmonyStores';
import { ChatTailCache } from '../storage/ChatTailCache';
import { CredentialStore, HostProfile, HostStore, LocalStorageError, StoredHost } from '../storage/HostStores';
import { LanWebSocketTransport } from '../transport/LanWebSocketTransport';
import { TransportPreference, TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError } from '../transport/relay/RelayProtocol';

interface ExchangeParams { deviceToken: string }
interface ExchangeReceipt { deviceId: string }

export interface HostSnapshot {
  profile: HostProfile;
  state: ConnectionState;
  connectionEpoch: number;
  activeTransport?: TransportType;
  connectionTransport?: TransportType;
  lastError?: Error;
  transportPreference: TransportPreference;
}

export type HostsListener = () => void;

interface HostConnection {
  state: ConnectionState;
  lastError?: Error;
  session?: HostSession;
  rpc?: RuntimeRpc;
  harmonyPush?: HarmonyPushRpc;
  ready?: Promise<RuntimeRpc>;
  stopObserving?: () => void;
}

interface HostOperation {
  canceled: boolean;
  incoming?: HostSession;
}

function relayRoute(relay?: PairingRelay): RelayRoute | undefined {
  if (!relay) {
    return undefined;
  }
  return {
    v: relay.v, directorUrl: relay.directorUrl, cellUrl: relay.cellUrl, assignmentEpoch: relay.assignmentEpoch,
    relayHostId: relay.relayHostId, e2eeFraming: relay.e2eeFraming
  };
}

function withTransport(stored: StoredHost, preference?: TransportPreference, route?: RelayRoute): StoredHost {
  const host = stored.profile;
  const profile: HostProfile = {
    hostId: host.hostId, name: host.name, endpoint: host.endpoint, publicKeyB64: host.publicKeyB64,
    e2eeVersion: host.e2eeVersion, pairedDeviceId: host.pairedDeviceId, hostDescriptor: host.hostDescriptor,
    transportPreference: preference, relay: route
  };
  return { profile, credentialSlot: stored.credentialSlot, retiredCredentialSlots: stored.retiredCredentialSlots };
}

export class OrcaClientService {
  readonly chatTails: ChatTailCache;
  private selectedId?: string;
  private selection = 0;
  private readonly connections = new Map<string, HostConnection>();
  private readonly diagnostics = new Map<string, ConnectionDiagnostics>();
  private readonly operations = new Map<string, HostOperation>();
  private readonly pairingKeys = new Set<string>();
  private readonly retiring = new Map<string, Promise<void>>();
  private readonly listeners = new Set<HostsListener>();
  private pushHostRemoval?: (hostId: string) => Promise<void>;

  private readonly hosts: HostStore;
  private readonly credentials: CredentialStore;
  private readonly random: RandomSource;
  private readonly makeTransport: TransportFactory;

  constructor(hosts: HostStore, credentials: CredentialStore,
    random: RandomSource, makeTransport: TransportFactory, chatTails: ChatTailCache = new ChatTailCache()) {
    this.hosts = hosts;
    this.credentials = credentials;
    this.random = random;
    this.makeTransport = makeTransport;
    this.chatTails = chatTails;
  }

  static async open(context: common.UIAbilityContext): Promise<OrcaClientService> {
    const openingCache = openChatTailCache(context).catch(() => new ChatTailCache());
    const hosts = await PreferencesHostStore.open(context);
    const chatTails = await openingCache;
    chatTails.keepHosts(hosts.list().map(host => host.profile.hostId));
    return new OrcaClientService(hosts, new AssetCredentialStore(), new SystemRandom(),
      (endpoint: string) => new LanWebSocketTransport(endpoint), chatTails);
  }

  parsePairing(input: string): PairingOffer | null {
    return parsePairingOffer(input);
  }

  listHosts(): HostProfile[] {
    return this.hosts.list().map(host => host.profile);
  }

  getHostSnapshot(hostId: string): HostSnapshot | undefined {
    const stored = this.hosts.list().find(host => host.profile.hostId === hostId);
    return stored ? this.snapshot(stored.profile) : undefined;
  }

  listHostSnapshots(): HostSnapshot[] {
    return this.hosts.list().map(host => this.snapshot(host.profile));
  }

  notificationCursor(hostId: string): NotificationCursor | undefined {
    return this.hosts.notificationCursor?.(hostId);
  }

  async saveNotificationCursor(hostId: string, cursor: NotificationCursor): Promise<void> {
    await this.hosts.saveNotificationCursor?.(hostId, cursor);
  }

  harmonyPushFor(hostId: string): HarmonyPushRpc | undefined {
    return this.connections.get(hostId)?.harmonyPush;
  }

  diagnosticsFor(hostId: string): ConnectionDiagnostics {
    this.findHost(hostId);
    let log = this.diagnostics.get(hostId);
    if (!log) {
      log = new ConnectionDiagnostics();
      this.diagnostics.set(hostId, log);
    }
    return log;
  }

  async reconnectHost(hostId: string): Promise<void> {
    const stored = this.findHost(hostId);
    if (this.operations.has(hostId)) {
      throw new Error('A host operation is in progress');
    }
    const current = this.connections.get(hostId);
    if (current?.ready) {
      await current.ready;
      return;
    }
    const channel = current?.session?.connectionTransport ?? stored.profile.transportPreference ?? 'lan';
    this.diagnosticsFor(hostId).record(diagnosticChannel(channel), DiagnosticStage.Reconnect, DiagnosticCode.Manual,
      Date.now());
    this.release(hostId);
    await this.ensureConnection(stored, true);
  }

  private snapshot(profile: HostProfile): HostSnapshot {
    const entry = this.connections.get(profile.hostId);
    const state = entry?.session?.state ?? entry?.state ?? ConnectionState.Idle;
    const connecting = state === ConnectionState.Connecting || state === ConnectionState.Reconnecting;
    return {
      profile, state,
      connectionEpoch: entry?.session?.connectionEpoch ?? 0,
      activeTransport: entry?.session?.activeTransport, lastError: entry?.session?.error ?? entry?.lastError,
      connectionTransport: entry?.session?.connectionTransport ?? (connecting ?
        (profile.transportPreference === 'relay' ? TransportType.RELAY : TransportType.LAN) : undefined),
      transportPreference: profile.transportPreference ?? 'auto'
    };
  }

  get state(): ConnectionState {
    return this.activeSnapshot()?.state ?? ConnectionState.Idle;
  }

  get activeHostId(): string | undefined {
    return this.selectedId;
  }

  get activeHost(): Readonly<HostProfile> | undefined {
    return this.activeSnapshot()?.profile;
  }

  get activeTransport(): TransportType | undefined {
    return this.activeSnapshot()?.activeTransport;
  }

  private activeSnapshot(): HostSnapshot | undefined {
    return this.selectedId === undefined ? undefined : this.getHostSnapshot(this.selectedId);
  }

  selectHost(hostId: string): void {
    this.findHost(hostId);
    this.selection++;
    if (this.selectedId !== hostId) {
      this.selectedId = hostId;
      this.publish();
    }
  }

  getTransportPreference(hostId: string): TransportPreference {
    return this.findHost(hostId).profile.transportPreference ?? 'auto';
  }

  async setTransportPreference(hostId: string, preference: TransportPreference): Promise<void> {
    const existing = this.findHost(hostId);
    if (preference !== 'auto' && preference !== 'lan' && preference !== 'relay') {
      throw new Error('Invalid transport preference');
    }
    if (preference === 'relay' && !existing.profile.relay) {
      throw new RelayError('credential');
    }
    if (this.getTransportPreference(hostId) === preference) {
      return;
    }
    const operation = this.begin(hostId);
    try {
      const reconnect = this.connections.has(hostId);
      if (reconnect) {
        this.release(hostId);
        this.publish();
      }
      await this.retiring.get(hostId);
      this.checkOperation(operation);
      const stored = this.findHost(hostId);
      const updated = withTransport(stored, preference, stored.profile.relay);
      await this.hosts.put(updated);
      this.publish();
      this.checkOperation(operation);
      if (reconnect) {
        await this.ensureConnection(updated);
      }
    } finally {
      this.operations.delete(hostId);
    }
  }

  get rpc(): RuntimeRpc {
    if (this.selectedId === undefined) {
      throw new RpcError('disconnected', 'Select a paired host first');
    }
    return this.rpcFor(this.selectedId);
  }

  // The RPC object stays with this host across automatic reconnects.
  rpcFor(hostId: string): RuntimeRpc {
    const rpc = this.connections.get(hostId)?.rpc;
    if (!rpc) {
      throw new RpcError('disconnected', 'RPC connection is unavailable');
    }
    return rpc;
  }

  observeHosts(listener: HostsListener): () => void {
    this.listeners.add(listener);
    listener();
    return () => {
      this.listeners.delete(listener);
    };
  }

  observeConnection(listener: ConnectionListener): () => void {
    let hostId: string | undefined;
    let state: ConnectionState | undefined;
    let error: Error | undefined;
    let transport: TransportType | undefined;
    return this.observeHosts(() => {
      const next = this.activeSnapshot();
      const nextState = next?.state ?? ConnectionState.Idle;
      if (hostId !== this.selectedId || state !== nextState || error !== next?.lastError ||
        transport !== next?.connectionTransport) {
        hostId = this.selectedId;
        state = nextState;
        error = next?.lastError;
        transport = next?.connectionTransport;
        listener(nextState, error, transport);
      }
    });
  }

  async pair(input: string, name?: string, listener?: ConnectionListener): Promise<HostProfile> {
    const inspected = inspectPairingOffer(input);
    if (inspected.expired) {
      throw new RelayError('invite_expired');
    }
    const offer = inspected.offer;
    if (!offer) {
      throw new Error('Invalid Orca pairing offer');
    }
    if (!pairingAddress(offer.endpoint)) {
      throw new Error('Invalid direct WebSocket endpoint');
    }
    const previous = this.hosts.list().find(host => host.profile.publicKeyB64 === offer.publicKeyB64);
    const slot = toHex(this.random.bytes(16));
    const hostId = previous?.profile.hostId ?? toHex(this.random.bytes(16));
    const route = relayRoute(offer.relay);
    const relay = this.createRelay(hostId, slot, route);
    const invite: RelayDialCredential | undefined = offer.relay
      ? { kind: 'invite', token: offer.relay.inviteToken, expiresAt: offer.relay.inviteExpiresAt } : undefined;
    const preference = route ? previous?.profile.transportPreference ?? 'auto' : 'lan';
    const target: SessionTarget = {
      endpoint: offer.endpoint, publicKeyB64: offer.publicKeyB64, deviceToken: offer.deviceToken, preference, relay, invite
    };
    const session = new HostSession(target, this.makeTransport, this.hosts, this.random);
    if (this.pairingKeys.has(offer.publicKeyB64)) {
      throw new Error('This host is already pairing');
    }
    const operation = this.begin(hostId);
    operation.incoming = session;
    this.pairingKeys.add(offer.publicKeyB64);
    const selection = ++this.selection;
    let stored = false;
    let committed = false;
    let stop: (() => void) | undefined;
    try {
      stop = listener ? session.observe(listener) : undefined;
      let verified: RuntimeStatus | undefined;
      await session.start(false, async (connection: RpcConnection) => {
        const params: Record<string, boolean> = {};
        const timeout = connection.transportType === TransportType.RELAY ? 30000 : 8000;
        const status = await connection.call('status.get', params, timeout) as RuntimeStatus;
        if (!status || typeof status.runtimeId !== 'string' || status.runtimeId.length === 0) {
          throw new RpcError('protocol', 'Invalid desktop status response');
        }
        verified = status;
      });
      const status = verified as RuntimeStatus;
      let token = offer.deviceToken;
      const originalDeviceId = status.pairedDeviceId ?? offer.pairedDeviceId;
      let pairedDeviceId = originalDeviceId;
      if (status.capabilities?.includes('pairing.ticket-exchange.v1')) {
        const candidate = toHex(this.random.bytes(24));
        try {
          const params: ExchangeParams = { deviceToken: candidate };
          const receipt = await session.call('pairing.exchangeTicket', params) as ExchangeReceipt;
          if (typeof receipt?.deviceId === 'string' && receipt.deviceId.length > 0) {
            token = candidate;
            pairedDeviceId = receipt.deviceId;
          }
        } catch {
          // The desktop keeps the pairing credential until the new ticket authenticates.
        }
      }
      if (session.state === ConnectionState.Connected) {
        try {
          await session.announceCapabilities();
        } catch (error) {
          if (session.state === ConnectionState.Connected) {
            throw error as Error;
          }
        }
      }
      this.checkOperation(operation);
      try {
        await this.credentials.put(slot, token);
      } catch {
        if (token === offer.deviceToken) {
          throw new LocalStorageError('Could not save the pairing credential');
        }
        token = offer.deviceToken;
        pairedDeviceId = originalDeviceId;
        try {
          await this.credentials.put(slot, token);
        } catch {
          throw new LocalStorageError('Could not save the pairing credential');
        }
      }
      stored = true;
      this.checkOperation(operation);
      if (invite) {
        try {
          await this.credentials.putRelay(slot, initialRelayRecord(invite.token, invite.expiresAt));
        } catch {
          throw new LocalStorageError('Could not save the Relay pairing record');
        }
      }
      this.checkOperation(operation);
      if (this.connections.has(hostId)) {
        this.release(hostId);
        this.publish();
      }
      await this.retiring.get(hostId);
      this.checkOperation(operation);
      const host: HostProfile = {
        hostId,
        name: name?.trim() || status.machineName || previous?.profile.name || 'Orca',
        endpoint: offer.endpoint, publicKeyB64: offer.publicKeyB64,
        e2eeVersion: session.e2eeVersion, pairedDeviceId,
        hostDescriptor: status.hostDescriptor ?? offer.hostDescriptor,
        relay: relay?.endpoint,
        transportPreference: route ? preference : undefined
      };
      const retired = previous ? [previous.credentialSlot, ...(previous.retiredCredentialSlots ?? [])] : [];
      try {
        await this.hosts.put({ profile: host, credentialSlot: slot, retiredCredentialSlots: retired });
      } catch {
        throw new LocalStorageError('Could not save the paired host');
      }
      committed = true;
      session.adoptDiagnostics(this.diagnosticsFor(hostId));
      this.publish();
      this.checkOperation(operation);
      if (relay && session.state === ConnectionState.Connected) {
        await session.installRelay();
      }
      const saved = this.findHost(hostId);
      if (retired.length > 0) {
        try {
          for (const oldSlot of retired) {
            await this.removeCredentials(oldSlot);
          }
          await this.hosts.put({ profile: saved.profile, credentialSlot: slot });
        } catch {
          // The catalog retains all retired slots for a later cleanup attempt.
        }
      }
      this.checkOperation(operation);
      if (this.selection === selection) {
        this.selectedId = hostId;
      }
      session.enableReconnect(token);
      const entry: HostConnection = { state: session.state };
      this.connections.set(hostId, entry);
      this.attach(hostId, entry, session);
      return saved.profile;
    } catch (error) {
      if (committed && !operation.canceled) {
        const failed: HostConnection = { state: ConnectionState.Failed, lastError: error as Error };
        this.connections.set(hostId, failed);
        this.publish();
      }
      throw error as Error;
    } finally {
      stop?.();
      if (this.connections.get(hostId)?.session !== session) {
        session.disconnect();
      }
      if (stored && !committed) {
        await this.credentials.remove(slot).catch(() => {});
        if (invite) {
          await this.credentials.removeRelay(slot).catch(() => {});
        }
      }
      this.pairingKeys.delete(offer.publicKeyB64);
      this.operations.delete(hostId);
    }
  }

  async connect(hostId: string): Promise<RuntimeRpc> {
    const stored = this.findHost(hostId);
    if (this.operations.has(hostId)) {
      throw new Error('A host operation is in progress');
    }
    this.selection++;
    const changed = this.selectedId !== hostId;
    this.selectedId = hostId;
    const ready = this.ensureConnection(stored);
    if (changed) {
      this.publish();
    }
    return await ready;
  }

  async connectSavedHosts(): Promise<void> {
    await Promise.all(this.hosts.list().map(async stored => {
      if (!this.operations.has(stored.profile.hostId)) {
        await this.ensureConnection(stored).catch(() => {});
      }
    }));
  }

  onPushHostRemoval(listener: (hostId: string) => Promise<void>): void {
    this.pushHostRemoval = listener;
  }

  async removeHost(hostId: string): Promise<void> {
    const stored = this.hosts.list().find(host => host.profile.hostId === hostId);
    if (!stored) {
      return;
    }
    this.begin(hostId);
    try {
      if (this.pushHostRemoval) await this.pushHostRemoval(hostId).catch(() => {});
      this.dropConnection(hostId);
      // Keep the catalog entry as a retry handle if secure storage fails partway through.
      await this.retiring.get(hostId);
      await this.removeCredentials(stored.credentialSlot);
      for (const slot of stored.retiredCredentialSlots ?? []) {
        await this.removeCredentials(slot);
      }
      await this.hosts.remove(hostId);
      this.chatTails.keepHosts(this.hosts.list().map(host => host.profile.hostId));
      await this.chatTails.flush().catch(() => {});
      this.diagnostics.delete(hostId);
      if (this.selectedId === hostId) {
        this.selectedId = undefined;
      }
      this.publish();
    } finally {
      this.operations.delete(hostId);
    }
  }

  onForeground(): void {
    this.connections.forEach(entry => entry.session?.onForeground());
  }

  disconnectHost(hostId: string): void {
    this.cancelOperation(hostId);
    this.dropConnection(hostId);
  }

  private dropConnection(hostId: string): void {
    this.release(hostId);
    if (this.selectedId === hostId) {
      this.selectedId = undefined;
      this.selection++;
    }
    this.publish();
  }

  disconnectAll(): void {
    this.selection++;
    this.selectedId = undefined;
    this.operations.forEach((_operation, hostId) => this.cancelOperation(hostId));
    this.connections.forEach((_entry, hostId) => this.release(hostId));
    this.publish();
  }

  disconnect(): void {
    if (this.selectedId !== undefined) {
      this.disconnectHost(this.selectedId);
    }
  }

  private begin(hostId: string): HostOperation {
    if (this.operations.has(hostId)) {
      throw new Error('A host operation is in progress');
    }
    const operation: HostOperation = { canceled: false };
    this.operations.set(hostId, operation);
    return operation;
  }

  private cancelOperation(hostId: string): void {
    const operation = this.operations.get(hostId);
    if (operation) {
      operation.canceled = true;
      operation.incoming?.disconnect();
    }
  }

  private checkOperation(operation: HostOperation): void {
    if (operation.canceled) {
      throw new RpcError('disconnected', 'Host operation was canceled');
    }
  }

  private findHost(hostId: string): StoredHost {
    const host = this.hosts.list().find(entry => entry.profile.hostId === hostId);
    if (!host) {
      throw new Error('Unknown paired host');
    }
    return host;
  }

  private async removeCredentials(slot: string): Promise<void> {
    await this.credentials.remove(slot);
    await this.credentials.removeRelay(slot);
  }

  private ensureConnection(stored: StoredHost, reconnecting: boolean = false): Promise<RuntimeRpc> {
    const hostId = stored.profile.hostId;
    const existing = this.connections.get(hostId);
    if (existing?.ready) {
      return existing.ready;
    }
    const session = existing?.session;
    if (existing?.rpc && (session?.state === ConnectionState.Connected ||
      session?.state === ConnectionState.Reconnecting)) {
      if (session.state === ConnectionState.Reconnecting) {
        session.onForeground();
      }
      return Promise.resolve(existing.rpc);
    }
    this.release(hostId);
    const settling = this.retiring.get(hostId);
    const entry: HostConnection = { state: reconnecting ? ConnectionState.Reconnecting : ConnectionState.Connecting };
    this.connections.set(hostId, entry);
    entry.ready = this.connectStored(hostId, entry, settling).catch((error: Error) => {
      if (this.connections.get(hostId) === entry && !entry.session) {
        const channel = diagnosticChannel(stored.profile.transportPreference ?? 'lan');
        this.diagnosticsFor(hostId).record(channel, DiagnosticStage.Error, DiagnosticCode.Storage, Date.now());
        entry.state = ConnectionState.Failed;
        entry.lastError = error;
        this.publish();
      }
      throw error;
    }).finally(() => {
      entry.ready = undefined;
    });
    this.publish();
    return entry.ready;
  }

  private async connectStored(hostId: string, entry: HostConnection, settling?: Promise<void>): Promise<RuntimeRpc> {
    await settling;
    this.checkConnection(hostId, entry);
    const stored = this.findHost(hostId);
    const host = stored.profile;
    const token = await this.credentials.get(stored.credentialSlot);
    this.checkConnection(hostId, entry);
    if (!token) {
      throw new Error('Saved pairing credential is unavailable');
    }
    const target: SessionTarget = {
      endpoint: host.endpoint, publicKeyB64: host.publicKeyB64, deviceToken: token,
      relay: this.createRelay(host.hostId, stored.credentialSlot, host.relay), preference: host.transportPreference
    };
    const session = new HostSession(target, this.makeTransport, this.hosts, this.random, this.diagnosticsFor(hostId));
    const started = session.start(true, undefined, entry.state === ConnectionState.Reconnecting);
    const rpc = this.attach(hostId, entry, session);
    await started;
    this.checkConnection(hostId, entry);
    return rpc;
  }

  private checkConnection(hostId: string, entry: HostConnection): void {
    if (this.connections.get(hostId) !== entry) {
      throw new RpcError('disconnected', 'Host connection was canceled');
    }
  }

  private createRelay(hostId: string, slot: string, route?: RelayRoute): RelaySession | undefined {
    if (!route) {
      return undefined;
    }
    return new RelaySession(route, this.credentials, slot, this.random, async (next: RelayRoute) => {
      const stored = this.hosts.list().find(host => host.profile.hostId === hostId && host.credentialSlot === slot);
      if (stored) {
        const updated = withTransport(stored, stored.profile.transportPreference, next);
        try {
          await this.hosts.put(updated);
        } catch {
          throw new LocalStorageError('Could not save the Relay route');
        }
        this.publish();
      }
    });
  }

  private release(hostId: string): void {
    const entry = this.connections.get(hostId);
    if (!entry) {
      return;
    }
    this.connections.delete(hostId);
    entry.stopObserving?.();
    entry.session?.disconnect();
    const settled = entry.session?.settled();
    const previous = this.retiring.get(hostId);
    const retiring = Promise.all([previous, settled, entry.ready?.catch(() => {})]).then(() => {});
    this.retiring.set(hostId, retiring);
    retiring.then(() => {
      if (this.retiring.get(hostId) === retiring) {
        this.retiring.delete(hostId);
      }
    });
  }

  private attach(hostId: string, entry: HostConnection, session: HostSession): RuntimeRpc {
    const rpc = new RuntimeRpc(session, this.random);
    entry.session = session;
    entry.rpc = rpc;
    entry.harmonyPush = new HarmonyPushRpc(session);
    const stop = session.observe(() => this.publish());
    if (this.connections.get(hostId) === entry) {
      entry.stopObserving = stop;
    } else {
      stop();
    }
    return rpc;
  }

  private publish(): void {
    this.listeners.forEach((listener) => {
      try {
        listener();
      } catch {
        // Independent consumers still receive updates.
      }
    });
  }
}

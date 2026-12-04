import { common } from '@kit.AbilityKit';
import { url } from '@kit.ArkTS';
import { RandomSource, SystemRandom } from '../crypto/Random';
import { toHex } from '../protocol/Bytes';
import { PairingOffer, PairingRelay, RelayRoute, parsePairingOffer } from '../protocol/PairingOffer';
import { RpcConnection, RpcError, TransportFactory } from '../rpc/RpcConnection';
import { RuntimeRpc, RuntimeStatus } from '../rpc/RuntimeRpc';
import { ConnectionListener, ConnectionState, HostSession, SessionTarget } from '../session/HostSession';
import { RelaySession, initialRelayRecord } from '../session/RelaySession';
import { AssetCredentialStore, PreferencesHostStore } from '../storage/HarmonyStores';
import { CredentialStore, HostProfile, HostStore, LocalStorageError, StoredHost } from '../storage/HostStores';
import { LanWebSocketTransport } from '../transport/LanWebSocketTransport';
import { TransportPreference, TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError } from '../transport/relay/RelayProtocol';

interface ExchangeParams { deviceToken: string }
interface ExchangeReceipt { deviceId: string }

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
  private session?: HostSession;
  private selectedHost?: HostProfile;
  private runtime?: RuntimeRpc;
  private busy = false;
  private lifecycle = 0;
  private incoming?: HostSession;
  private retiring: Promise<void> = Promise.resolve();
  private unobserve?: () => void;
  private readonly listeners = new Set<ConnectionListener>();

  private readonly hosts: HostStore;
  private readonly credentials: CredentialStore;
  private readonly random: RandomSource;
  private readonly makeTransport: TransportFactory;

  constructor(hosts: HostStore, credentials: CredentialStore,
    random: RandomSource, makeTransport: TransportFactory) {
    this.hosts = hosts;
    this.credentials = credentials;
    this.random = random;
    this.makeTransport = makeTransport;
  }

  static async open(context: common.UIAbilityContext): Promise<OrcaClientService> {
    const hosts = await PreferencesHostStore.open(context);
    return new OrcaClientService(hosts, new AssetCredentialStore(), new SystemRandom(),
      (endpoint: string) => new LanWebSocketTransport(endpoint));
  }

  parsePairing(input: string): PairingOffer | null {
    return parsePairingOffer(input);
  }

  listHosts(): HostProfile[] {
    return this.hosts.list().map(host => host.profile);
  }

  get state(): ConnectionState {
    return this.session?.state ?? this.incoming?.state ?? ConnectionState.Idle;
  }

  get activeHostId(): string | undefined {
    return this.selectedHost?.hostId;
  }

  get activeHost(): Readonly<HostProfile> | undefined {
    return this.hosts.list().find(host => host.profile.hostId === this.activeHostId)?.profile;
  }

  get activeTransport(): TransportType | undefined {
    return this.session?.activeTransport;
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
    const lifecycle = this.begin();
    try {
      const reconnect = this.activeHostId === hostId;
      if (reconnect) {
        this.releaseActive();
        this.publish(ConnectionState.Idle);
      }
      await this.retiring;
      this.checkLifecycle(lifecycle);
      const stored = this.findHost(hostId);
      const updated = withTransport(stored, preference, stored.profile.relay);
      await this.hosts.put(updated);
      if (reconnect) {
        await this.connectStored(updated, lifecycle);
      }
    } finally {
      this.busy = false;
    }
  }

  get rpc(): RuntimeRpc {
    if (!this.runtime) {
      throw new RpcError('disconnected', 'Select a paired host first');
    }
    return this.runtime;
  }

  observeConnection(listener: ConnectionListener): () => void {
    this.listeners.add(listener);
    listener(this.state, (this.session ?? this.incoming)?.error);
    return () => {
      this.listeners.delete(listener);
    };
  }

  async pair(input: string, name?: string): Promise<HostProfile> {
    const offer = this.parsePairing(input);
    if (!offer) {
      throw new Error('Invalid Orca pairing offer');
    }
    this.validateEndpoint(offer.endpoint);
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
    const rpc = new RuntimeRpc(session, this.random);
    const lifecycle = this.begin();
    let stored = false;
    let committed = false;
    this.incoming = session;
    const stopObserving = session.observe((state, error) => {
      if (!this.session) {
        this.publish(state, error);
      }
    });
    try {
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
      this.checkLifecycle(lifecycle);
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
      this.checkLifecycle(lifecycle);
      if (invite) {
        try {
          await this.credentials.putRelay(slot, initialRelayRecord(invite.token, invite.expiresAt));
        } catch {
          throw new LocalStorageError('Could not save the Relay pairing record');
        }
      }
      if (previous && this.activeHostId === hostId) {
        this.releaseActive();
      }
      await this.retiring;
      this.checkLifecycle(lifecycle);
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
      if (relay && session.state === ConnectionState.Connected) {
        await session.installRelay();
      }
      const saved = this.findHost(hostId);
      if (retired.length > 0) {
        try {
          for (const oldSlot of retired) {
            await this.removeCredentials(oldSlot, true);
          }
          await this.hosts.put({ profile: saved.profile, credentialSlot: slot });
        } catch {
          // The catalog retains all retired slots for a later cleanup attempt.
        }
      }
      if (this.lifecycle === lifecycle) {
        session.enableReconnect(token);
        this.activate(session, rpc, saved.profile);
      }
      return saved.profile;
    } finally {
      stopObserving();
      this.incoming = undefined;
      if (this.session !== session) {
        session.disconnect();
      }
      if (stored && !committed) {
        await this.credentials.remove(slot).catch(() => {});
        if (invite) {
          await this.credentials.removeRelay(slot).catch(() => {});
        }
      }
      this.busy = false;
    }
  }

  async connect(hostId: string): Promise<RuntimeRpc> {
    this.findHost(hostId);
    const lifecycle = this.begin();
    try {
      if (this.activeHostId === hostId) {
        this.releaseActive();
      }
      await this.retiring;
      return await this.connectStored(this.findHost(hostId), lifecycle);
    } finally {
      this.busy = false;
    }
  }

  async removeHost(hostId: string): Promise<void> {
    const stored = this.hosts.list().find(host => host.profile.hostId === hostId);
    if (!stored) {
      return;
    }
    this.begin();
    try {
      if (this.activeHostId === hostId) {
        this.disconnect();
      }
      // Keep the catalog entry as a retry handle if secure storage fails partway through.
      await this.retiring;
      await this.removeCredentials(stored.credentialSlot, stored.profile.relay !== undefined);
      for (const slot of stored.retiredCredentialSlots ?? []) {
        await this.removeCredentials(slot, true);
      }
      await this.hosts.remove(hostId);
    } finally {
      this.busy = false;
    }
  }

  onForeground(): void {
    this.session?.onForeground();
  }

  disconnect(): void {
    this.lifecycle++;
    this.releaseActive();
    this.incoming?.disconnect();
    this.publish(ConnectionState.Idle);
  }

  private begin(): number {
    if (this.busy) {
      throw new Error('A host operation is in progress');
    }
    this.busy = true;
    return this.lifecycle;
  }

  private checkLifecycle(lifecycle: number): void {
    if (this.lifecycle !== lifecycle) {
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

  private async removeCredentials(slot: string, relay: boolean): Promise<void> {
    await this.credentials.remove(slot);
    if (relay) {
      await this.credentials.removeRelay(slot);
    }
  }

  private async connectStored(stored: StoredHost, lifecycle: number): Promise<RuntimeRpc> {
    this.checkLifecycle(lifecycle);
    const host = stored.profile;
    const token = await this.credentials.get(stored.credentialSlot);
    this.checkLifecycle(lifecycle);
    if (!token) {
      throw new Error('Saved pairing credential is unavailable');
    }
    const target: SessionTarget = {
      endpoint: host.endpoint, publicKeyB64: host.publicKeyB64, deviceToken: token,
      relay: this.createRelay(host.hostId, stored.credentialSlot, host.relay), preference: host.transportPreference
    };
    const session = new HostSession(target, this.makeTransport, this.hosts, this.random);
    const rpc = new RuntimeRpc(session, this.random);
    this.activate(session, rpc, host);
    await session.start(true);
    this.checkLifecycle(lifecycle);
    return rpc;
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
      }
    });
  }

  private releaseActive(): void {
    this.unobserve?.();
    this.unobserve = undefined;
    const session = this.session;
    this.session = undefined;
    this.runtime = undefined;
    this.selectedHost = undefined;
    if (session) {
      session.disconnect();
      const previous = this.retiring;
      this.retiring = previous.then(() => session.settled());
    }
  }

  private activate(session: HostSession, rpc: RuntimeRpc, host: HostProfile): void {
    this.releaseActive();
    this.session = session;
    this.runtime = rpc;
    this.selectedHost = host;
    this.unobserve = session.observe((state, error) => this.publish(state, error));
  }

  private publish(state: ConnectionState, error?: Error): void {
    this.listeners.forEach((listener) => {
      try {
        listener(state, error);
      } catch {
        // Independent consumers still receive updates.
      }
    });
  }

  private validateEndpoint(endpoint: string): void {
    try {
      const address = url.URL.parseURL(endpoint);
      if ((address.protocol === 'ws:' || address.protocol === 'wss:') && address.hostname.length > 0 &&
        !address.username && !address.password && !address.hash) {
        return;
      }
    } catch {
      // Normalize platform URL errors so they never include pairing data.
    }
    throw new Error('Invalid direct WebSocket endpoint');
  }
}

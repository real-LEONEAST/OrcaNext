import { common } from '@kit.AbilityKit';
import { url } from '@kit.ArkTS';
import { RandomSource, SystemRandom } from '../crypto/Random';
import { toHex } from '../protocol/Bytes';
import { PairingOffer, PairingRelay, RelayRoute, parsePairingOffer } from '../protocol/PairingOffer';
import { RpcError, TransportFactory } from '../rpc/RpcConnection';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { ConnectionListener, ConnectionState, HostSession, SessionTarget } from '../session/HostSession';
import { AssetCredentialStore, PreferencesHostStore } from '../storage/HarmonyStores';
import { CredentialStore, HostProfile, HostStore, LocalStorageError } from '../storage/HostStores';
import { LanWebSocketTransport } from '../transport/LanWebSocketTransport';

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

export class OrcaClientService {
  private session?: HostSession;
  private selectedHost?: HostProfile;
  private runtime?: RuntimeRpc;
  private busy = false;
  private lifecycle = 0;
  private incoming?: HostSession;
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
    return this.selectedHost;
  }

  get rpc(): RuntimeRpc {
    if (!this.runtime) {
      throw new RpcError('disconnected', 'Select a paired host first');
    }
    return this.runtime;
  }

  observeConnection(listener: ConnectionListener): () => void {
    this.listeners.add(listener);
    listener(this.state);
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
    const session = this.createSession(offer.endpoint, offer.publicKeyB64, offer.deviceToken);
    const rpc = new RuntimeRpc(session, this.random);
    const slot = toHex(this.random.bytes(16));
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
      await session.start(false);
      const status = await rpc.status();
      if (!status || typeof status.runtimeId !== 'string' || status.runtimeId.length === 0) {
        throw new RpcError('protocol', 'Invalid desktop status response');
      }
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
      const host: HostProfile = {
        hostId: previous?.profile.hostId ?? toHex(this.random.bytes(16)),
        name: name?.trim() || status.machineName || previous?.profile.name || 'Orca',
        endpoint: offer.endpoint, publicKeyB64: offer.publicKeyB64,
        e2eeVersion: session.e2eeVersion, pairedDeviceId,
        hostDescriptor: status.hostDescriptor ?? offer.hostDescriptor,
        relay: relayRoute(offer.relay)
      };
      try {
        await this.hosts.put({ profile: host, credentialSlot: slot });
      } catch {
        throw new LocalStorageError('Could not save the paired host');
      }
      committed = true;
      if (previous) {
        await this.credentials.remove(previous.credentialSlot).catch(() => {});
      }
      if (this.lifecycle === lifecycle) {
        session.enableReconnect(token);
        this.activate(session, rpc, host);
      }
      return host;
    } finally {
      stopObserving();
      this.incoming = undefined;
      this.busy = false;
      if (this.session !== session) {
        session.disconnect();
      }
      if (stored && !committed) {
        await this.credentials.remove(slot).catch(() => {});
      }
    }
  }

  async connect(hostId: string): Promise<RuntimeRpc> {
    const stored = this.hosts.list().find(host => host.profile.hostId === hostId);
    if (!stored) {
      throw new Error('Unknown paired host');
    }
    const lifecycle = this.begin();
    try {
      const token = await this.credentials.get(stored.credentialSlot);
      this.checkLifecycle(lifecycle);
      if (!token) {
        throw new Error('Saved pairing credential is unavailable');
      }
      const session = this.createSession(stored.profile.endpoint, stored.profile.publicKeyB64, token);
      const rpc = new RuntimeRpc(session, this.random);
      this.activate(session, rpc, stored.profile);
      await session.start(true);
      this.checkLifecycle(lifecycle);
      return rpc;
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
      await this.credentials.remove(stored.credentialSlot);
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
    this.unobserve?.();
    this.unobserve = undefined;
    this.session?.disconnect();
    this.incoming?.disconnect();
    this.session = undefined;
    this.runtime = undefined;
    this.selectedHost = undefined;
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

  private createSession(endpoint: string, publicKeyB64: string, deviceToken: string): HostSession {
    const target: SessionTarget = { endpoint, publicKeyB64, deviceToken };
    return new HostSession(target, this.makeTransport, this.hosts, this.random);
  }

  private activate(session: HostSession, rpc: RuntimeRpc, host: HostProfile): void {
    this.unobserve?.();
    this.session?.disconnect();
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

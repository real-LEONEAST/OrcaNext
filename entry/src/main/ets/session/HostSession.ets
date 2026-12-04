import { FramingLatch, HandshakeError } from '../crypto/ClientHandshake';
import { RandomSource } from '../crypto/Random';
import { RpcConnection, RpcError, StreamListener, TransportFactory } from '../rpc/RpcConnection';
import { LocalStorageError } from '../storage/HostStores';
import { Transport, TransportPreference, TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError, relayRetryDelay } from '../transport/relay/RelayProtocol';
import { RelaySession } from './RelaySession';

export enum ConnectionState {
  Idle = 'idle',
  Connecting = 'connecting',
  Connected = 'connected',
  Reconnecting = 'reconnecting',
  Failed = 'failed'
}

export interface SessionTarget {
  endpoint: string;
  publicKeyB64: string;
  deviceToken: string;
  preference?: TransportPreference;
  relay?: RelaySession;
  invite?: RelayDialCredential;
}

export interface SessionSubscription {
  unsubscribe: () => Promise<void>;
}

export type ConnectionListener = (state: ConnectionState, error?: Error) => void;
export type UnsubscribeParams = (requestId: string) => Object;
export type VerifyPairing = (connection: RpcConnection) => Promise<void>;

interface Stream {
  method: string;
  params: Object;
  unsubscribeMethod: string;
  unsubscribeParams: UnsubscribeParams;
  listener: StreamListener;
  requestId?: string;
}

interface StreamResult {
  type?: string;
}

interface ClientCapabilities {
  clientCapabilities: string[];
}

interface Probe {
  probe: boolean;
}

interface ProbeStatus {
  runtimeId: string;
}

export function reconnectDelay(failures: number): number {
  return Math.min(60000, 500 * Math.pow(2, failures));
}

export class HostSession {
  private connection?: RpcConnection;
  private stopped = false;
  private automatic = false;
  private retryTimer = -1;
  private probeTimer = -1;
  private probing?: RpcConnection;
  private failures = 0;
  private retryingRelay = false;
  private retryNotBefore = 0;
  private dialWork?: Promise<void>;
  private version = 2;
  private current = ConnectionState.Idle;
  private readonly streams = new Set<Stream>();
  private readonly listeners = new Set<ConnectionListener>();

  private readonly target: SessionTarget;
  private readonly makeTransport: TransportFactory;
  private readonly latch: FramingLatch;
  private readonly random: RandomSource;

  constructor(target: SessionTarget, makeTransport: TransportFactory,
    latch: FramingLatch, random: RandomSource) {
    this.target = target;
    this.makeTransport = makeTransport;
    this.latch = latch;
    this.random = random;
  }

  get state(): ConnectionState {
    return this.current;
  }

  get e2eeVersion(): number {
    return this.version;
  }

  get activeTransport(): TransportType | undefined {
    if (this.current !== ConnectionState.Connected || !this.connection?.isOpen) {
      return undefined;
    }
    return this.connection.transportType === TransportType.RELAY ? TransportType.RELAY : TransportType.LAN;
  }

  observe(listener: ConnectionListener): () => void {
    this.listeners.add(listener);
    listener(this.current);
    return () => {
      this.listeners.delete(listener);
    };
  }

  // Pairing dials once. Saved profiles opt into retry and announce before restoring subscriptions.
  start(automatic: boolean, verify?: VerifyPairing): Promise<void> {
    this.automatic = automatic;
    return this.runDial(automatic, verify);
  }

  async installRelay(): Promise<void> {
    const connection = this.connection;
    if (connection?.isOpen) {
      await this.target.relay?.prepare(connection);
    } else {
      throw new RpcError('disconnected', 'Connection closed during Relay setup');
    }
  }

  settled(): Promise<void> {
    return this.dialWork?.catch(() => {}) ?? Promise.resolve();
  }

  enableReconnect(deviceToken: string): void {
    this.target.deviceToken = deviceToken;
    this.target.invite = undefined;
    this.automatic = true;
    if (this.connection?.isOpen) {
      this.armProbe(this.connection);
    } else if (!this.stopped) {
      this.scheduleRetry();
    }
  }

  onForeground(): void {
    if (this.stopped || !this.automatic) {
      return;
    }
    if (this.current === ConnectionState.Connected && this.connection?.isOpen) {
      this.armProbe(this.connection, 0);
    } else if (this.retryTimer !== -1 && Date.now() >= this.retryNotBefore) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
      this.runDial(true).catch(() => {});
    }
  }

  call(method: string, params?: Object, timeout: number = 15000): Promise<Object | undefined> {
    if (!this.connection?.isOpen) {
      return Promise.reject(new RpcError('disconnected', 'RPC connection is unavailable'));
    }
    return this.connection.call(method, params, timeout);
  }

  async announceCapabilities(): Promise<void> {
    const connection = this.connection;
    if (connection) {
      await this.announceOn(connection);
    }
  }

  private async announceOn(connection: RpcConnection): Promise<void> {
    const params: ClientCapabilities = {
      clientCapabilities: ['agent-session.structured.v1', 'agent-session.structured.claude.v1']
    };
    try {
      await connection.call('runtime.clientCapabilities.update', params);
    } catch (error) {
      if (!(error instanceof RpcError) || (error.code !== 'method_not_found' && error.code !== 'unknown_method')) {
        throw error as Error;
      }
    }
  }

  subscribe(method: string, params: Object, unsubscribeMethod: string, unsubscribeParams: UnsubscribeParams,
    listener: StreamListener): SessionSubscription {
    if (this.stopped || this.current === ConnectionState.Failed) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    const stream: Stream = { method, params, unsubscribeMethod, unsubscribeParams, listener };
    this.streams.add(stream);
    if (this.connection?.isOpen && this.current === ConnectionState.Connected) {
      this.attach(this.connection, stream);
    }
    const handle: SessionSubscription = {
      unsubscribe: (): Promise<void> => this.unsubscribe(stream)
    };
    return handle;
  }

  disconnect(): void {
    this.stopped = true;
    clearTimeout(this.retryTimer);
    clearTimeout(this.probeTimer);
    const connection = this.connection;
    this.connection = undefined;
    this.streams.clear();
    connection?.close();
    this.setState(ConnectionState.Idle);
  }

  private runDial(announce: boolean, verify?: VerifyPairing): Promise<void> {
    if (!this.dialWork) {
      this.dialWork = this.dial(announce, verify).finally(() => {
        this.dialWork = undefined;
      });
    }
    return this.dialWork;
  }

  private async dial(announce: boolean, verify?: VerifyPairing): Promise<void> {
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    this.setState(this.failures === 0 ? ConnectionState.Connecting : ConnectionState.Reconnecting);
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    try {
      const connection = await this.selectPath(announce, verify);
      this.version = connection.version;
      if (this.connection !== connection || !connection.isOpen) {
        throw new RpcError('disconnected', 'Connection closed during setup');
      }
      this.streams.forEach(stream => this.attach(connection, stream));
      this.setState(ConnectionState.Connected);
      if (this.automatic && this.connection === connection) {
        this.armProbe(connection);
      }
    } catch (error) {
      const problem = error instanceof Error ? error : new Error('Connection failed');
      const connection = this.connection;
      this.connection = undefined;
      connection?.close();
      if (!this.stopped) {
        if (!this.automatic || this.isTerminal(problem)) {
          this.setState(ConnectionState.Failed, problem);
        } else {
          this.scheduleRetry(problem);
        }
      }
      throw problem;
    }
  }

  private async selectPath(announce: boolean, verify?: VerifyPairing): Promise<RpcConnection> {
    const relay = this.target.relay;
    const preference = this.target.preference ?? 'auto';
    this.retryingRelay = preference === 'relay';
    if (preference !== 'relay') {
      try {
        let connection: RpcConnection;
        try {
          connection = await this.open(this.makeTransport(this.target.endpoint), 2);
        } catch (error) {
          if (!(error instanceof HandshakeError) || error.kind !== 'legacy_retry' || this.stopped) {
            throw error as Error;
          }
          connection = await this.open(this.makeTransport(this.target.endpoint), 1);
        }
        await this.preparePath(connection, announce, verify);
        if (connection.isOpen) {
          return connection;
        }
        throw new RpcError('disconnected', 'LAN connection closed during setup');
      } catch (error) {
        this.closeAttempt();
        if (this.stopped || !relay || preference === 'lan' || error instanceof LocalStorageError ||
          (error instanceof HandshakeError && (error.kind === 'auth' || error.kind === 'storage' ||
            error.kind === 'crypto'))) {
          throw error as Error;
        }
      }
    }
    if (!relay) {
      throw new RelayError('credential');
    }
    this.retryingRelay = true;
    const candidates = await relay.candidates(this.target.invite);
    let refusal: Error = new RelayError('credential');
    for (const candidate of candidates) {
      const transport = relay.transport(candidate);
      try {
        const connection = await this.open(transport, 2);
        await this.preparePath(connection, announce, verify, candidate, transport.hello?.acceptedCredentialVersion);
        if (connection.isOpen) {
          return connection;
        }
        throw new RelayError('peer_dropped');
      } catch (error) {
        this.closeAttempt();
        if (this.stopped || !(error instanceof RelayError) || error.kind !== 'credential') {
          throw error as Error;
        }
        refusal = error;
      }
    }
    throw refusal;
  }

  private async preparePath(connection: RpcConnection, announce: boolean, verify?: VerifyPairing,
    candidate?: RelayDialCredential, outerVersion?: number): Promise<void> {
    if (verify) {
      await verify(connection);
    }
    if (announce) {
      if (this.target.relay && connection.transportType === TransportType.LAN && this.target.preference !== 'lan') {
        const params: Probe = { probe: true };
        const status = await connection.call('status.get', params, 8000) as ProbeStatus;
        if (typeof status?.runtimeId !== 'string' || status.runtimeId.length === 0) {
          throw new RpcError('protocol', 'Desktop status is unavailable');
        }
      }
      await this.announceOn(connection);
      await this.target.relay?.prepare(connection, candidate, outerVersion);
    }
  }

  private closeAttempt(): void {
    const connection = this.connection;
    this.connection = undefined;
    connection?.close();
  }

  private async open(transport: Transport, version: number): Promise<RpcConnection> {
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    const connection = new RpcConnection(transport, this.target.publicKeyB64, this.target.deviceToken, version,
      this.latch, this.random, (error: Error) => this.lost(error));
    this.connection = connection;
    await connection.open();
    return connection;
  }

  private lost(error: Error): void {
    if (!this.connection) {
      return;
    }
    this.connection = undefined;
    clearTimeout(this.probeTimer);
    this.streams.forEach((stream) => {
      stream.requestId = undefined;
    });
    if (this.current !== ConnectionState.Connected) {
      return;
    }
    const tryOtherCredentials = error instanceof RelayError && error.kind === 'credential';
    if (this.automatic && (!this.isTerminal(error) || tryOtherCredentials)) {
      this.scheduleRetry(error);
    } else {
      this.setState(ConnectionState.Failed, error);
    }
  }

  private isTerminal(error: Error): boolean {
    if (error instanceof RelayError) {
      return error.kind === 'credential' || error.kind === 'invite_expired';
    }
    return error instanceof LocalStorageError || (error instanceof HandshakeError &&
      (error.kind === 'auth' || error.kind === 'auth_unconfirmed' || error.kind === 'downgrade' ||
        error.kind === 'desktop_key' || error.kind === 'storage' || error.kind === 'crypto'));
  }

  private scheduleRetry(error?: Error): void {
    if (this.retryTimer !== -1 || this.stopped) {
      return;
    }
    const failures = this.failures++;
    const delay = this.retryingRelay ? relayRetryDelay(error, failures, Math.random()) : reconnectDelay(failures);
    this.retryNotBefore = error instanceof RelayError && error.kind === 'rate_limit' ? Date.now() + delay : 0;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      this.runDial(true).catch(() => {});
    }, delay);
    this.setState(ConnectionState.Reconnecting, error);
  }

  private armProbe(connection: RpcConnection, delay: number = 15000): void {
    if (this.probing === connection) {
      return;
    }
    clearTimeout(this.probeTimer);
    this.probeTimer = setTimeout(async () => {
      this.probing = connection;
      const params: Probe = { probe: true };
      try {
        await connection.call('status.get', params, 8000);
        if (this.connection === connection) {
          this.failures = 0;
        }
      } catch {
        if (this.connection === connection) {
          connection.close();
        }
      } finally {
        if (this.probing === connection) {
          this.probing = undefined;
        }
        if (this.connection === connection && connection.isOpen) {
          this.armProbe(connection);
        }
      }
    }, delay);
  }

  private attach(connection: RpcConnection, stream: Stream): void {
    stream.requestId = connection.subscribe(stream.method, stream.params, (value: Object | undefined, error?: Error) => {
      if (error instanceof RpcError && error.code === 'timeout') {
        // The server could have registered the stream before its first response timed out.
        this.unsubscribe(stream).catch(() => {});
      } else if (error || (value as StreamResult | undefined)?.type === 'end') {
        this.streams.delete(stream);
      }
      stream.listener(value, error);
    });
  }

  private async unsubscribe(stream: Stream): Promise<void> {
    if (!this.streams.delete(stream)) {
      return;
    }
    const connection = this.connection;
    const id = stream.requestId;
    if (connection?.isOpen && id !== undefined) {
      connection.forget(id);
      await connection.call(stream.unsubscribeMethod, stream.unsubscribeParams(id));
    }
  }

  private setState(state: ConnectionState, error?: Error): void {
    this.current = state;
    this.listeners.forEach((listener) => {
      try {
        listener(state, error);
      } catch {
        // UI code cannot interfere with reconnection.
      }
    });
  }
}

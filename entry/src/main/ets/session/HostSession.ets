import { FramingLatch, HandshakeError } from '../crypto/ClientHandshake';
import { RandomSource } from '../crypto/Random';
import { RpcConnection, RpcError, StreamListener, TransportFactory } from '../rpc/RpcConnection';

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
}

export interface SessionSubscription {
  unsubscribe: () => Promise<void>;
}

export type ConnectionListener = (state: ConnectionState, error?: Error) => void;
export type UnsubscribeParams = (requestId: string) => Object;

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

  observe(listener: ConnectionListener): () => void {
    this.listeners.add(listener);
    listener(this.current);
    return () => {
      this.listeners.delete(listener);
    };
  }

  // Pairing dials once. Saved profiles opt into retry and announce before restoring subscriptions.
  async start(automatic: boolean): Promise<void> {
    this.automatic = automatic;
    await this.dial(automatic);
  }

  enableReconnect(deviceToken: string): void {
    this.target.deviceToken = deviceToken;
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
    } else if (this.retryTimer !== -1) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
      this.dial(true).catch(() => {});
    }
  }

  call(method: string, params?: Object, timeout: number = 15000): Promise<Object | undefined> {
    if (!this.connection?.isOpen) {
      return Promise.reject(new RpcError('disconnected', 'RPC connection is unavailable'));
    }
    return this.connection.call(method, params, timeout);
  }

  async announceCapabilities(): Promise<void> {
    const params: ClientCapabilities = {
      clientCapabilities: ['agent-session.structured.v1', 'agent-session.structured.claude.v1']
    };
    try {
      await this.call('runtime.clientCapabilities.update', params);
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

  private async dial(announce: boolean): Promise<void> {
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    this.setState(this.failures === 0 ? ConnectionState.Connecting : ConnectionState.Reconnecting);
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    try {
      let connection: RpcConnection;
      try {
        connection = await this.open(2);
      } catch (error) {
        if (!(error instanceof HandshakeError) || error.kind !== 'legacy_retry' || this.stopped) {
          throw error as Error;
        }
        connection = await this.open(1);
      }
      this.version = connection.version;
      if (announce) {
        await this.announceCapabilities();
      }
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

  private async open(version: number): Promise<RpcConnection> {
    if (this.connection?.isOpen) {
      throw new Error('An authenticated connection is already active');
    }
    const connection = new RpcConnection(this.makeTransport(this.target.endpoint), this.target.publicKeyB64,
      this.target.deviceToken, version, this.latch, this.random, (error: Error) => this.lost(error));
    this.connection = connection;
    await connection.open();
    return connection;
  }

  private lost(error: Error): void {
    this.connection = undefined;
    clearTimeout(this.probeTimer);
    this.streams.forEach((stream) => {
      stream.requestId = undefined;
    });
    if (this.automatic && !this.isTerminal(error)) {
      this.scheduleRetry(error);
    } else {
      this.setState(ConnectionState.Failed, error);
    }
  }

  private isTerminal(error: Error): boolean {
    return error instanceof HandshakeError &&
      (error.kind === 'auth' || error.kind === 'auth_unconfirmed' || error.kind === 'downgrade');
  }

  private scheduleRetry(error?: Error): void {
    if (this.retryTimer !== -1 || this.stopped) {
      return;
    }
    const delay = reconnectDelay(this.failures++);
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      this.dial(true).catch(() => {});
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

import { FramingLatch, HandshakeError } from '../crypto/ClientHandshake';
import { RandomSource } from '../crypto/Random';
import { BinaryListener, RpcConnection, RpcError, StreamListener, TransportFactory } from '../rpc/RpcConnection';
import { CHAT_LAUNCH_CHOICE, CURRENT_REQUESTS, PI_DIALOGS, REGISTERED_AGENTS, TURN_ITEMS } from '../rpc/AgentControl';
import { MODEL_CATALOG, MODEL_EFFORTS, MODEL_PROGRESS } from '../rpc/AgentSessionExtras';
import { ITEM_WAITING, PERSISTENT_NEEDS_YOU } from '../rpc/BotRpc';
import { QUEUE_IMAGE_CARDS } from '../rpc/ChatDelivery';
import { COMMANDS_ON_REQUEST } from '../rpc/ChatCommands';
import type { TerminalClient } from '../rpc/TerminalStream';
import { LocalStorageError } from '../storage/HostStores';
import { Transport, TransportPreference, TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError, relayRetryDelay } from '../transport/relay/RelayProtocol';
import { RelaySession } from './RelaySession';
import {
  ConnectionDiagnostics, DiagnosticChannel, DiagnosticCode, DiagnosticStage, diagnosticChannel
} from './ConnectionDiagnostics';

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

export type ConnectionListener = (state: ConnectionState, error?: Error, transport?: TransportType) => void;
export type UnsubscribeParams = (requestId: string) => Object | undefined;
export type VerifyPairing = (connection: RpcConnection) => Promise<void>;

interface Stream {
  method: string;
  params: Object | undefined;
  unsubscribeMethod: string;
  unsubscribeParams: UnsubscribeParams;
  listener: StreamListener;
  timeout?: number;
  extendOnKeepalive: boolean;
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

export const CLIENT_CAPABILITIES: string[] = [
  'agent-session.structured.v1', 'agent-session.structured.claude.v1',
  REGISTERED_AGENTS, PI_DIALOGS, CURRENT_REQUESTS, TURN_ITEMS, CHAT_LAUNCH_CHOICE, ITEM_WAITING, PERSISTENT_NEEDS_YOU,
  QUEUE_IMAGE_CARDS, COMMANDS_ON_REQUEST, MODEL_CATALOG, MODEL_PROGRESS, MODEL_EFFORTS
];

export function reconnectDelay(failures: number): number {
  return Math.min(60000, 500 * Math.pow(2, failures));
}

export class HostSession {
  private static lastConnectionEpoch = 0;
  private authenticatedEpoch = 0;
  private connection?: RpcConnection;
  private relayBasis?: RelayDialCredential;
  private relayBasisVersion?: number;
  private stopped = false;
  private automatic = false;
  private retryTimer = -1;
  private stopRelayBackoff?: () => void;
  private probeTimer = -1;
  private probing?: RpcConnection;
  private failures = 0;
  private retryingRelay = false;
  private retryNotBefore = 0;
  private dialWork?: Promise<void>;
  private version = 2;
  private current = ConnectionState.Idle;
  private connectionError?: Error;
  private readonly streams = new Set<Stream>();
  private readonly listeners = new Set<ConnectionListener>();

  private readonly target: SessionTarget;
  private readonly makeTransport: TransportFactory;
  private readonly latch: FramingLatch;
  private readonly random: RandomSource;
  private readonly firstPath?: TransportPreference;
  private diagnostics: ConnectionDiagnostics;
  private diagnosticRoute = DiagnosticChannel.Lan;
  private attemptStarted = 0;

  constructor(target: SessionTarget, makeTransport: TransportFactory,
    latch: FramingLatch, random: RandomSource, diagnostics: ConnectionDiagnostics = new ConnectionDiagnostics(),
    firstPath?: TransportPreference) {
    this.target = target;
    this.makeTransport = makeTransport;
    this.latch = latch;
    this.random = random;
    this.diagnostics = diagnostics;
    this.firstPath = firstPath;
  }

  adoptDiagnostics(log: ConnectionDiagnostics): void {
    log.merge(this.diagnostics);
    this.diagnostics = log;
  }

  private diagnostic(stage: DiagnosticStage, code: DiagnosticCode, since: number = this.attemptStarted): void {
    if (!this.stopped) {
      this.diagnostics.record(this.diagnosticRoute, stage, code, since);
    }
  }

  private diagnosticError(error: Error): void {
    const code = error instanceof LocalStorageError ? DiagnosticCode.Storage :
      error instanceof HandshakeError ? DiagnosticCode.Authentication :
        error instanceof RelayError && error.kind === 'invite_expired' ? DiagnosticCode.Expired :
          this.diagnosticRoute === DiagnosticChannel.Relay ? DiagnosticCode.Relay : DiagnosticCode.Network;
    this.diagnostic(DiagnosticStage.Error, code);
  }

  get state(): ConnectionState {
    return this.current;
  }

  get connectionEpoch(): number {
    return this.authenticatedEpoch;
  }

  get e2eeVersion(): number {
    return this.version;
  }

  get error(): Error | undefined {
    return this.connectionError;
  }

  get activeTransport(): TransportType | undefined {
    if (this.current !== ConnectionState.Connected || !this.connection?.isOpen) {
      return undefined;
    }
    return this.connection.transportType === TransportType.RELAY ? TransportType.RELAY : TransportType.LAN;
  }

  get connectionTransport(): TransportType | undefined {
    if (this.current === ConnectionState.Connecting || this.current === ConnectionState.Reconnecting) {
      return this.diagnosticRoute === DiagnosticChannel.Relay ? TransportType.RELAY : TransportType.LAN;
    }
    return this.activeTransport;
  }

  observe(listener: ConnectionListener): () => void {
    this.listeners.add(listener);
    listener(this.current, this.connectionError, this.connectionTransport);
    return () => {
      this.listeners.delete(listener);
    };
  }

  // Pairing has bounded Relay retries. Saved profiles also keep retrying in the background.
  start(automatic: boolean, verify?: VerifyPairing, reconnecting: boolean = false): Promise<void> {
    this.automatic = automatic;
    return this.runDial(automatic, verify, reconnecting);
  }

  async installRelay(): Promise<void> {
    const connection = this.connection;
    if (connection?.isOpen) {
      await this.target.relay?.prepare(connection, this.relayBasis, this.relayBasisVersion, true);
    } else {
      throw new RpcError('disconnected', 'Connection closed during Relay setup');
    }
  }

  async settled(): Promise<void> {
    await this.dialWork?.catch(() => {});
    await this.target.relay?.settled();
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

  call(method: string, params?: Object, timeout: number = 15000,
    extendOnKeepalive: boolean = true): Promise<Object | undefined> {
    if (!this.connection?.isOpen) {
      return Promise.reject(new RpcError('disconnected', 'RPC connection is unavailable'));
    }
    return this.connection.call(method, params, timeout, extendOnKeepalive);
  }

  async announceCapabilities(): Promise<void> {
    const connection = this.connection;
    if (connection) {
      await this.announceOn(connection);
    }
  }

  transcriptHashB64(): string | undefined {
    return this.connection?.transcriptHashB64();
  }

  observeBinary(listener: BinaryListener): () => void {
    return this.connection?.observeBinary(listener) ?? (() => {});
  }

  rpcAtEpoch(epoch: number): RpcConnection {
    const connection = this.connection;
    if (this.current !== ConnectionState.Connected || this.authenticatedEpoch !== epoch || !connection?.isOpen) {
      throw new RpcError('disconnected', 'The authenticated connection has changed');
    }
    return connection;
  }

  terminalClient(): TerminalClient {
    // The terminal driver is keyed to the authenticated WebSocket principal.
    return { id: this.target.deviceToken, type: 'mobile' };
  }

  private async announceOn(connection: RpcConnection): Promise<void> {
    const params: ClientCapabilities = { clientCapabilities: CLIENT_CAPABILITIES };
    try {
      await connection.call('runtime.clientCapabilities.update', params);
    } catch (error) {
      if (!(error instanceof RpcError) || (error.code !== 'method_not_found' && error.code !== 'unknown_method')) {
        throw error as Error;
      }
    }
  }

  subscribe(method: string, params: Object | undefined, unsubscribeMethod: string, unsubscribeParams: UnsubscribeParams,
    listener: StreamListener, timeout?: number, extendOnKeepalive: boolean = true): SessionSubscription {
    if (this.stopped || this.current === ConnectionState.Failed) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    const stream: Stream = { method, params, unsubscribeMethod, unsubscribeParams, listener, timeout, extendOnKeepalive };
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
    this.stopRelayBackoff?.();
    clearTimeout(this.retryTimer);
    clearTimeout(this.probeTimer);
    const connection = this.connection;
    this.connection = undefined;
    this.streams.clear();
    connection?.close();
    this.setState(ConnectionState.Idle);
  }

  private runDial(announce: boolean, verify?: VerifyPairing, reconnecting: boolean = false): Promise<void> {
    if (!this.dialWork) {
      this.dialWork = this.dial(announce, verify, reconnecting).finally(() => {
        this.dialWork = undefined;
      });
    }
    return this.dialWork;
  }

  private async dial(announce: boolean, verify: VerifyPairing | undefined, reconnecting: boolean): Promise<void> {
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    this.diagnosticRoute = diagnosticChannel(this.target.preference ?? TransportType.LAN);
    this.setState(reconnecting || this.failures !== 0 ? ConnectionState.Reconnecting : ConnectionState.Connecting,
      this.connectionError);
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
      this.diagnostic(DiagnosticStage.Ready, DiagnosticCode.Connected);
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
    const preference = (verify ? this.firstPath : undefined) ?? this.target.preference ?? 'auto';
    this.relayBasis = undefined;
    this.relayBasisVersion = undefined;
    this.retryingRelay = preference === 'relay';
    if (preference !== 'relay') {
      this.attemptStarted = Date.now();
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
        this.diagnosticError(error as Error);
        if (this.stopped || !relay || preference === 'lan' || error instanceof LocalStorageError ||
          (error instanceof HandshakeError && (error.kind === 'auth' || error.kind === 'storage' ||
            error.kind === 'crypto'))) {
          throw error as Error;
        }
      }
    }
    if (this.diagnosticRoute !== DiagnosticChannel.Relay) {
      this.diagnosticRoute = DiagnosticChannel.Relay;
      this.publish();
    }
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    if (!relay) {
      this.attemptStarted = Date.now();
      const error = new RelayError('credential');
      this.diagnosticError(error);
      throw error;
    }
    this.retryingRelay = true;
    const retries = verify ? 2 : this.failures === 0 ? 1 : 0;
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.openRelayPath(relay, announce, verify);
      } catch (error) {
        const problem = error as Error;
        this.diagnosticError(problem);
        if (this.stopped || attempt >= retries || !this.canRetryRelaySetup(problem)) {
          throw problem;
        }
        this.diagnostic(DiagnosticStage.Reconnect, DiagnosticCode.Scheduled, Date.now());
        await this.waitForRelayRetry(problem, attempt);
        if (this.stopped) {
          throw new RpcError('disconnected', 'RPC session is closed');
        }
      }
    }
  }

  private async openRelayPath(relay: RelaySession, announce: boolean, verify?: VerifyPairing): Promise<RpcConnection> {
    this.attemptStarted = Date.now();
    this.diagnostic(DiagnosticStage.Route, DiagnosticCode.Started);
    const candidates = await relay.candidates(this.target.invite);
    let refusal: Error = new RelayError('credential');
    for (const candidate of candidates) {
      const transport = relay.transport(candidate);
      try {
        const connection = await this.open(transport, 2);
        await this.preparePath(connection, announce, verify, candidate, transport.hello?.acceptedCredentialVersion);
        if (connection.isOpen) {
          this.relayBasis = candidate;
          this.relayBasisVersion = transport.hello?.acceptedCredentialVersion;
          return connection;
        }
        throw new RelayError('peer_dropped');
      } catch (error) {
        this.closeAttempt();
        if (error instanceof RpcError) {
          if (error.code === 'timeout') {
            throw new RelayError('response_timeout');
          }
          if (error.code === 'disconnected') {
            throw new RelayError('peer_dropped');
          }
        }
        if (this.stopped || !(error instanceof RelayError) || error.kind !== 'credential') {
          throw error as Error;
        }
        refusal = error;
      }
    }
    throw refusal;
  }

  private canRetryRelaySetup(error: Error): boolean {
    if (!(error instanceof RelayError)) {
      return false;
    }
    switch (error.kind) {
      case 'connect':
      case 'timeout':
      case 'director_connect':
      case 'director_timeout':
      case 'handshake_timeout':
      case 'response_timeout':
      case 'wrong_cell':
      case 'draining':
      case 'peer_dropped':
      case 'attach_timeout': return true;
      default: return false;
    }
  }

  private async waitForRelayRetry(error: Error, attempt: number): Promise<void> {
    const delay = relayRetryDelay(error, attempt, Math.random());
    await new Promise<void>(resolve => {
      const timer = setTimeout(resolve, delay);
      this.stopRelayBackoff = () => {
        clearTimeout(timer);
        resolve();
      };
    });
    this.stopRelayBackoff = undefined;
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
    this.diagnosticRoute = diagnosticChannel(transport.type);
    this.attemptStarted = Date.now();
    this.diagnostic(DiagnosticStage.Dial, DiagnosticCode.Started);
    const connection: RpcConnection = new RpcConnection(transport, this.target.publicKeyB64, this.target.deviceToken,
      version, this.latch, this.random, (error: Error) => {
        if (this.connection === connection) {
          this.lost(error);
        }
      }, () => this.diagnostic(DiagnosticStage.Handshake, DiagnosticCode.Started));
    this.connection = connection;
    await connection.open();
    if (this.connection === connection && connection.isOpen) {
      this.authenticatedEpoch = ++HostSession.lastConnectionEpoch;
    }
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
    this.diagnosticError(error);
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
    this.diagnostic(DiagnosticStage.Reconnect, DiagnosticCode.Scheduled, Date.now());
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
        const timeout = connection.transportType === TransportType.RELAY ? 20000 : 8000;
        await connection.call('status.get', params, timeout);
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
      if (this.connection !== connection || !this.streams.has(stream)) {
        return;
      }
      if (error instanceof RpcError && error.code === 'timeout') {
        // The server could have registered the stream before its first response timed out.
        this.unsubscribe(stream).catch(() => {});
      } else if (error || (value as StreamResult | undefined)?.type === 'end') {
        this.streams.delete(stream);
      }
      stream.listener(value, error);
    }, stream.timeout, stream.extendOnKeepalive);
  }

  private async unsubscribe(stream: Stream): Promise<void> {
    if (!this.streams.delete(stream)) {
      return;
    }
    const connection = this.connection;
    const id = stream.requestId;
    if (connection?.isOpen && id !== undefined) {
      connection.forget(id);
      const params = stream.unsubscribeParams(id);
      if (params !== undefined) {
        await connection.call(stream.unsubscribeMethod, params);
      }
    }
  }

  private setState(state: ConnectionState, error?: Error): void {
    this.current = state;
    this.connectionError = error;
    this.publish();
  }

  private publish(): void {
    this.listeners.forEach((listener) => {
      try {
        listener(this.current, this.connectionError, this.connectionTransport);
      } catch {
        // UI code cannot interfere with reconnection.
      }
    });
  }
}

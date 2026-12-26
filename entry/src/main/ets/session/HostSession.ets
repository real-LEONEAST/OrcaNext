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

const FOREGROUND_PROBE_MS = 4000;
const RELAY_SILENCE_MS = 500;

// Only the candidate belongs to a dial. The published socket stays usable
// until the replacement completes authentication and Relay confirmation.
class DialAttempt {
  connection?: RpcConnection;
  basis?: RelayDialCredential;
  basisVersion?: number;
  canceled = false;
  readonly fast: boolean;
  private stopBackoff?: () => void;

  constructor(fast: boolean) {
    this.fast = fast;
  }

  check(): void {
    if (this.canceled) {
      throw new RpcError('disconnected', 'Connection attempt canceled');
    }
  }

  async backoff(error: Error, retry: number): Promise<void> {
    this.check();
    await new Promise<void>(resolve => {
      const timer = setTimeout(resolve, relayRetryDelay(error, retry, Math.random()));
      this.stopBackoff = () => {
        clearTimeout(timer);
        resolve();
      };
    });
    this.stopBackoff = undefined;
    this.check();
  }

  cancel(): void {
    this.canceled = true;
    this.stopBackoff?.();
    this.close();
  }

  close(): void {
    const connection = this.connection;
    this.connection = undefined;
    connection?.close();
  }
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
  private backgrounded = false;
  private retryTimer = -1;
  private probeTimer = -1;
  private resumeTimer = -1;
  private attempt?: DialAttempt;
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

  // Pairing has bounded Relay retries. Saved profiles retry while the app is active.
  start(automatic: boolean, verify?: VerifyPairing, reconnecting: boolean = false): Promise<void> {
    this.automatic = automatic;
    if (automatic && this.backgrounded && !this.stopped) {
      this.setState(ConnectionState.Reconnecting);
      return Promise.resolve();
    }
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

  onBackground(): void {
    this.backgrounded = true;
    this.stopProbes();
    this.stopRetry();
    if (this.automatic) {
      this.attempt?.cancel();
    }
  }

  onForeground(): void {
    this.backgrounded = false;
    if (this.stopped || !this.automatic) {
      return;
    }
    if (this.current === ConnectionState.Connected && this.connection?.isOpen) {
      this.stopProbes();
      this.probe(this.connection, true);
    } else if (this.current === ConnectionState.Reconnecting) {
      this.resume();
    }
  }

  private canResumeRelay(): boolean {
    return !!this.target.relay && !!this.relayBasis && this.target.preference !== 'lan';
  }

  private resume(): void {
    if (this.stopped || this.backgrounded || this.attempt) {
      return;
    }
    this.stopRetry();
    const remaining = this.retryNotBefore - Date.now();
    if (remaining > 0) {
      if (!this.connection) {
        this.armRetry(remaining, true);
      }
    } else {
      this.runDial(true, undefined, true, this.canResumeRelay()).catch(() => {});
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
    this.stopRetry();
    this.stopProbes();
    this.attempt?.cancel();
    const connection = this.connection;
    this.connection = undefined;
    this.streams.clear();
    connection?.close();
    this.setState(ConnectionState.Idle);
  }

  private runDial(announce: boolean, verify?: VerifyPairing, reconnecting: boolean = false,
    fast: boolean = false): Promise<void> {
    if (!this.dialWork) {
      const attempt = new DialAttempt(fast);
      this.attempt = attempt;
      this.dialWork = this.dial(attempt, announce, verify, reconnecting).finally(() => {
        this.attempt = undefined;
        this.dialWork = undefined;
        // A rapid background / foreground pair may arrive while close is settling.
        if (attempt.canceled && this.current === ConnectionState.Reconnecting) {
          this.resume();
        }
      });
    }
    return this.dialWork;
  }

  private async dial(attempt: DialAttempt, announce: boolean, verify: VerifyPairing | undefined,
    reconnecting: boolean): Promise<void> {
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    this.diagnosticRoute = attempt.fast ? DiagnosticChannel.Relay :
      diagnosticChannel(this.target.preference ?? TransportType.LAN);
    if (!this.connection) {
      this.setState(reconnecting || this.failures !== 0 ? ConnectionState.Reconnecting : ConnectionState.Connecting,
        this.connectionError);
    }
    try {
      attempt.check();
      const connection = await this.selectPath(attempt, announce, verify);
      attempt.check();
      if (!connection.isOpen) {
        throw new RpcError('disconnected', 'Connection closed during setup');
      }
      this.activate(attempt, connection);
    } catch (error) {
      const problem = error instanceof Error ? error : new Error('Connection failed');
      attempt.close();
      if (!this.stopped && !attempt.canceled) {
        if (this.connection) {
          // A speculative refusal never tears down the still-live original.
          this.rememberRateLimit(problem);
        } else if (!this.automatic || this.isTerminal(problem, attempt.fast)) {
          this.setState(ConnectionState.Failed, problem);
        } else {
          this.scheduleRetry(problem);
        }
      } else if (!this.stopped && !this.connection && this.current !== ConnectionState.Failed) {
        this.setState(ConnectionState.Reconnecting, this.connectionError);
      }
      throw problem;
    }
  }

  private activate(attempt: DialAttempt, connection: RpcConnection): void {
    this.stopRetry();
    const previous = this.connection;
    if (previous) {
      this.stopProbes();
      this.connection = undefined;
      this.clearStreamIds();
      previous.close();
      // Epoch-bound observers can retire old subscriptions before we restore
      // the ones owned by the session. Ordinary calls stay on the old socket.
      this.setState(ConnectionState.Reconnecting);
      attempt.check();
    }
    this.connection = connection;
    attempt.connection = undefined;
    this.attempt = undefined;
    this.relayBasis = attempt.basis;
    this.relayBasisVersion = attempt.basisVersion;
    this.version = connection.version;
    this.authenticatedEpoch = ++HostSession.lastConnectionEpoch;
    this.diagnostic(DiagnosticStage.Ready, DiagnosticCode.Connected);
    if (this.connection !== connection) {
      return;
    }
    this.setState(ConnectionState.Connected);
    this.streams.forEach(stream => {
      if (stream.requestId === undefined && this.connection === connection) {
        this.attach(connection, stream);
      }
    });
    if (this.automatic && this.connection === connection) {
      this.armProbe(connection);
    }
  }

  private async selectPath(attempt: DialAttempt, announce: boolean, verify?: VerifyPairing): Promise<RpcConnection> {
    const relay = this.target.relay;
    const preference = attempt.fast ? 'relay' : (verify ? this.firstPath : undefined) ?? this.target.preference ?? 'auto';
    this.retryingRelay = preference === 'relay';
    if (preference !== 'relay') {
      this.attemptStarted = Date.now();
      try {
        let connection: RpcConnection;
        try {
          connection = await this.open(attempt, this.makeTransport(this.target.endpoint), 2);
        } catch (error) {
          if (!(error instanceof HandshakeError) || error.kind !== 'legacy_retry' || this.stopped) {
            throw error as Error;
          }
          attempt.check();
          connection = await this.open(attempt, this.makeTransport(this.target.endpoint), 1);
        }
        await this.preparePath(connection, announce, verify);
        if (connection.isOpen) {
          return connection;
        }
        throw new RpcError('disconnected', 'LAN connection closed during setup');
      } catch (error) {
        attempt.close();
        attempt.check();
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
    const retries = attempt.fast ? 0 : verify ? 2 : this.failures === 0 ? 1 : 0;
    for (let retry = 0; ; retry++) {
      try {
        return await this.openRelayPath(attempt, relay, announce, verify);
      } catch (error) {
        attempt.check();
        const problem = error as Error;
        this.diagnosticError(problem);
        if (retry >= retries || Date.now() < this.retryNotBefore || !this.canRetryRelaySetup(problem)) {
          throw problem;
        }
        this.diagnostic(DiagnosticStage.Reconnect, DiagnosticCode.Scheduled, Date.now());
        await attempt.backoff(problem, retry);
      }
    }
  }

  private async openRelayPath(attempt: DialAttempt, relay: RelaySession, announce: boolean,
    verify?: VerifyPairing): Promise<RpcConnection> {
    this.attemptStarted = Date.now();
    this.diagnostic(DiagnosticStage.Route, DiagnosticCode.Started);
    const candidates = attempt.fast ? [await relay.resumeCandidate(this.relayBasis)] :
      await relay.candidates(this.target.invite);
    let refusal: Error = new RelayError('credential');
    for (const candidate of candidates) {
      attempt.check();
      const transport = relay.transport(candidate);
      try {
        const connection = await this.open(attempt, transport, 2);
        await this.preparePath(connection, announce, verify, candidate, transport.hello?.acceptedCredentialVersion);
        if (connection.isOpen) {
          attempt.basis = candidate;
          attempt.basisVersion = transport.hello?.acceptedCredentialVersion;
          return connection;
        }
        throw new RelayError('peer_dropped');
      } catch (error) {
        attempt.close();
        attempt.check();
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

  private async preparePath(connection: RpcConnection, announce: boolean, verify?: VerifyPairing,
    candidate?: RelayDialCredential, outerVersion?: number): Promise<void> {
    if (verify) {
      await verify(connection);
    }
    if (announce) {
      if (this.target.relay && connection.transportType === TransportType.LAN && this.target.preference !== 'lan') {
        const params: Probe = { probe: true };
        const status = await connection.call('status.get', params, 8000, false) as ProbeStatus;
        if (typeof status?.runtimeId !== 'string' || status.runtimeId.length === 0) {
          throw new RpcError('protocol', 'Desktop status is unavailable');
        }
      }
      await this.announceOn(connection);
      await this.target.relay?.prepare(connection, candidate, outerVersion);
    }
  }

  private async open(attempt: DialAttempt, transport: Transport, version: number): Promise<RpcConnection> {
    attempt.check();
    this.diagnosticRoute = diagnosticChannel(transport.type);
    this.attemptStarted = Date.now();
    this.diagnostic(DiagnosticStage.Dial, DiagnosticCode.Started);
    const connection: RpcConnection = new RpcConnection(transport, this.target.publicKeyB64, this.target.deviceToken,
      version, this.latch, this.random, (error: Error) => {
        if (this.connection === connection) {
          this.lost(error);
        } else if (attempt.connection === connection) {
          this.rememberRateLimit(error);
        }
      }, () => this.diagnostic(DiagnosticStage.Handshake, DiagnosticCode.Started));
    attempt.connection = connection;
    await connection.open();
    attempt.check();
    return connection;
  }

  private clearStreamIds(): void {
    this.streams.forEach((stream) => {
      stream.requestId = undefined;
    });
  }

  private lost(error: Error): void {
    const fastPending = this.resumeTimer !== -1;
    this.stopProbes();
    this.connection = undefined;
    this.clearStreamIds();
    if (this.current !== ConnectionState.Connected) {
      return;
    }
    this.diagnosticError(error);
    if (!this.automatic || this.isTerminal(error, true)) {
      this.attempt?.cancel();
      this.setState(ConnectionState.Failed, error);
    } else if (error instanceof RelayError && error.kind === 'rate_limit') {
      this.attempt?.cancel();
      this.scheduleRetry(error);
    } else if (this.attempt?.fast || fastPending) {
      // The incumbent closed before the 500 ms grace period or while the
      // replacement was opening. Never start a second retry alongside it.
      this.setState(ConnectionState.Reconnecting, error);
      this.resume();
    } else {
      this.scheduleRetry(error);
    }
  }

  private isTerminal(error: Error, singleCredential: boolean): boolean {
    if (error instanceof RelayError) {
      // Refusal of one lease still allows normal selection to try a rotated lease.
      return (!singleCredential && error.kind === 'credential') || error.kind === 'invite_expired';
    }
    return error instanceof LocalStorageError || (error instanceof HandshakeError &&
      (error.kind === 'auth' || error.kind === 'auth_unconfirmed' || error.kind === 'downgrade' ||
        error.kind === 'desktop_key' || error.kind === 'storage' || error.kind === 'crypto'));
  }

  private rememberRateLimit(error?: Error, delay?: number): void {
    if (error instanceof RelayError && error.kind === 'rate_limit') {
      const wait = delay ?? relayRetryDelay(error, this.failures, Math.random());
      this.retryNotBefore = Math.max(this.retryNotBefore, Date.now() + wait);
    }
  }

  private stopRetry(): void {
    clearTimeout(this.retryTimer);
    this.retryTimer = -1;
  }

  private armRetry(delay: number, resume: boolean): void {
    if (this.backgrounded || this.stopped) {
      return;
    }
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (resume) {
        this.resume();
      } else {
        this.runDial(true).catch(() => {});
      }
    }, delay);
  }

  private scheduleRetry(error?: Error): void {
    if (this.retryTimer !== -1 || this.stopped) {
      return;
    }
    const failures = this.failures++;
    const delay = this.retryingRelay ? relayRetryDelay(error, failures, Math.random()) : reconnectDelay(failures);
    this.rememberRateLimit(error, delay);
    this.armRetry(Math.max(delay, this.retryNotBefore - Date.now()), false);
    this.diagnostic(DiagnosticStage.Reconnect, DiagnosticCode.Scheduled, Date.now());
    this.setState(ConnectionState.Reconnecting, error);
  }

  private stopProbes(): void {
    clearTimeout(this.probeTimer);
    clearTimeout(this.resumeTimer);
    this.probeTimer = -1;
    this.resumeTimer = -1;
    this.connection?.cancelProbe();
  }

  private armProbe(connection: RpcConnection): void {
    if (this.backgrounded || this.stopped) {
      return;
    }
    clearTimeout(this.probeTimer);
    this.probeTimer = setTimeout(() => this.probe(connection, false), 15000);
  }

  private probe(connection: RpcConnection, foreground: boolean): void {
    if (this.backgrounded || this.stopped || this.connection !== connection || !connection.isOpen) {
      return;
    }
    if (foreground && this.canResumeRelay()) {
      this.resumeTimer = setTimeout(() => {
        this.resumeTimer = -1;
        if (this.connection === connection) {
          this.resume();
        }
      }, RELAY_SILENCE_MS);
    }
    const timeout = foreground ? FOREGROUND_PROBE_MS : connection.transportType === TransportType.RELAY ? 20000 : 8000;
    const params: Probe = { probe: true };
    connection.probe(params, timeout, (error?: Error) => {
      if (this.connection !== connection || this.backgrounded) {
        return;
      }
      if (error) {
        connection.close();
        return;
      }
      this.stopProbes();
      if (this.attempt?.fast) {
        this.attempt.cancel();
      }
      this.failures = 0;
      this.armProbe(connection);
    });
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

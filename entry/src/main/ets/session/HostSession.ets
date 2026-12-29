import { FramingLatch, HandshakeError } from '../crypto/ClientHandshake';
import { RandomSource } from '../crypto/Random';
import type { RelayRoute } from '../protocol/PairingOffer';
import type { HostPathMemory, PathOrder, PathScope } from '../transport/HostPathMemory';
import { BinaryListener, RpcConnection, RpcError, StreamListener, TransportFactory } from '../rpc/RpcConnection';
import { CHAT_LAUNCH_CHOICE, CURRENT_REQUESTS, PI_DIALOGS, REGISTERED_AGENTS, TURN_ITEMS } from '../rpc/AgentControl';
import { MODEL_CATALOG, MODEL_EFFORTS, MODEL_PROGRESS } from '../rpc/AgentSessionExtras';
import { ITEM_WAITING, PERSISTENT_NEEDS_YOU } from '../rpc/BotRpc';
import { QUEUE_IMAGE_CARDS } from '../rpc/ChatDelivery';
import { COMMANDS_ON_REQUEST } from '../rpc/ChatCommands';
import type { TerminalClient } from '../rpc/TerminalStream';
import type { ClientWrite } from '../rpc/RememberedWrite';
import { LocalStorageError } from '../storage/HostStores';
import { Transport, TransportPreference, TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError, relayRetryDelay } from '../transport/relay/RelayProtocol';
import { RelaySession } from './RelaySession';
import { RecoveryFailure, RecoveryTrigger } from './RecoveryMetrics';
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
  retainOnDisconnect?: () => boolean;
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

enum DialMode {
  Normal,
  ForegroundRelay,
  AlternateRelay,
  AlternateLan,
  Staggered
}

interface CandidateResult {
  attempt: DialAttempt;
  error?: Error;
}

function recoveryFailure(error: Error): RecoveryFailure {
  if (error instanceof LocalStorageError || (error instanceof HandshakeError && error.kind === 'storage')) {
    return RecoveryFailure.Storage;
  }
  if (error instanceof HandshakeError) {
    return RecoveryFailure.Authentication;
  }
  if (error instanceof RelayError) {
    if (error.kind === 'rate_limit') return RecoveryFailure.RateLimit;
    if (error.kind.endsWith('timeout')) return RecoveryFailure.Timeout;
    if (['credential', 'invite_expired', 'install', 'confirmation'].includes(error.kind)) return RecoveryFailure.Lease;
    return RecoveryFailure.Network;
  }
  if (error instanceof RpcError) {
    return error.code.endsWith('timeout') ? RecoveryFailure.Timeout : RecoveryFailure.Network;
  }
  return RecoveryFailure.Other;
}

class SharedDialLatch implements FramingLatch {
  private readonly source: FramingLatch;
  private pin?: Promise<void>;

  constructor(source: FramingLatch) {
    this.source = source;
  }

  version(key: string): number {
    return this.source.version(key);
  }

  latchV2(key: string): Promise<void> {
    if (!this.pin) this.pin = this.source.latchV2(key);
    return this.pin;
  }
}

// Only the candidate belongs to a dial. The published socket stays usable
// until the replacement completes authentication and Relay confirmation.
class DialAttempt {
  connection?: RpcConnection;
  redirect?: RelayRoute;
  latch?: FramingLatch;
  relayWarning?: LocalStorageError;
  basis?: RelayDialCredential;
  basisVersion?: number;
  canceled = false;
  readonly mode: DialMode;
  direct?: DialAttempt;
  alternate?: DialAttempt;
  route = DiagnosticChannel.Lan;
  started = 0;
  release?: () => void;
  private stopBackoff?: () => void;

  constructor(mode: DialMode) {
    this.mode = mode;
  }

  get fast(): boolean {
    return this.mode === DialMode.ForegroundRelay || this.mode === DialMode.AlternateRelay ||
      this.mode === DialMode.AlternateLan;
  }

  get isBackingOff(): boolean {
    return !this.canceled && (this.stopBackoff !== undefined ||
      this.direct?.isBackingOff === true || this.alternate?.isBackingOff === true);
  }

  check(): void {
    if (this.canceled) {
      throw new RpcError('disconnected', 'Connection attempt canceled');
    }
  }

  async stageRedirect(route: RelayRoute): Promise<void> {
    this.check();
    this.redirect = route;
  }

  async commitRedirect(relay: RelaySession, connection: RpcConnection): Promise<void> {
    this.check();
    if (this.redirect && this.redirect.assignmentEpoch > relay.endpoint.assignmentEpoch) {
      await relay.commitRedirect(this.redirect, connection);
      this.check();
    }
  }

  async wait(delay: number): Promise<void> {
    // Negative delay reserves the second socket for a live incumbent until it closes.
    if (delay !== 0) {
      await new Promise<void>(resolve => {
        const timer = delay < 0 ? -1 : setTimeout(resolve, delay);
        this.release = () => {
          clearTimeout(timer);
          resolve();
        };
      });
      this.release = undefined;
    }
    this.check();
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
    this.release?.();
    this.direct?.cancel();
    this.alternate?.cancel();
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
  QUEUE_IMAGE_CARDS, COMMANDS_ON_REQUEST, MODEL_CATALOG, MODEL_PROGRESS, MODEL_EFFORTS,
  'agent-session.background-task-child-views.v1', 'agent-session.background-task-finished-runs.v1'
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
  private online = true;
  private pendingNetwork?: RecoveryTrigger;
  private networkProbe = false;
  private retryTimer = -1;
  private probeTimer = -1;
  private resumeTimer = -1;
  private attempt?: DialAttempt;
  private failures = 0;
  private retryingRelay = false;
  private retryNotBefore = 0;
  private dialWork?: Promise<void>;
  private paths?: HostPathMemory;
  private pathScope?: () => PathScope;
  private version = 2;
  private current = ConnectionState.Idle;
  private connectionError?: Error;
  private relayReadFailure?: LocalStorageError;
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

  bindPaths(memory: HostPathMemory, scope: () => PathScope): void {
    this.paths = memory;
    this.pathScope = scope;
  }

  private rememberPath(transport: string, success: boolean): void {
    if (this.paths && this.pathScope && this.online && !this.stopped && !this.backgrounded) {
      this.paths.remember(this.pathScope(), transport === TransportType.RELAY ? 'relay' : 'direct', success);
    }
  }

  private diagnostic(stage: DiagnosticStage, code: DiagnosticCode, since: number = this.attemptStarted): void {
    if (!this.stopped) {
      this.diagnostics.record(this.diagnosticRoute, stage, code, since);
    }
  }

  private diagnosticError(error: Error, candidate?: DialAttempt): void {
    const route = candidate?.route ?? this.diagnosticRoute;
    if (!this.stopped) {
      this.diagnostics.recordFailure(route, error, candidate?.started ?? this.attemptStarted);
    }
  }

  connectedTo(publicKeyB64: string): boolean {
    return this.target.publicKeyB64 === publicKeyB64 && this.activeTransport !== undefined;
  }

  get relayWarning(): LocalStorageError | undefined {
    return this.activeTransport === TransportType.LAN ? this.relayReadFailure : undefined;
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

  get networkAvailable(): boolean {
    return this.online;
  }

  get retryNotBeforeMs(): number {
    return this.retryNotBefore;
  }

  get isProbing(): boolean {
    if (this.networkProbe || this.resumeTimer !== -1) return true;
    if (!this.automatic || !this.online || this.backgrounded || !this.activeTransport) return false;
    // Foreground LAN checks disarm the timer. Periodic checks leave the fired
    // timer id in place. Only RpcConnection holds their outstanding probe id.
    if (this.probeTimer === -1) return true;
    const socket: Object | undefined = this.connection;
    return socket !== undefined && (socket as Record<string, Object>)['probeId'] !== undefined;
  }

  get isFastDialing(): boolean {
    return this.attempt?.fast === true && !this.attempt.canceled;
  }

  get isBackingOff(): boolean {
    return this.retryTimer !== -1 || this.attempt?.isBackingOff === true;
  }

  get isRateLimited(): boolean {
    return this.retryNotBefore > Date.now();
  }

  get isStablyConnected(): boolean {
    return this.activeTransport !== undefined && this.authenticatedEpoch > 0 && this.online &&
      !this.stopped && !this.backgrounded && !this.pendingNetwork && !this.attempt &&
      !this.isProbing && !this.isBackingOff && !this.isRateLimited;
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
  start(automatic: boolean, verify?: VerifyPairing, reconnecting: boolean = false,
    online: boolean = true): Promise<void> {
    this.automatic = automatic;
    this.online = online;
    if (automatic && (this.backgrounded || !online) && !this.stopped) {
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
    await this.target.relay?.settled();
  }

  enableReconnect(deviceToken: string): void {
    this.target.deviceToken = deviceToken;
    this.target.invite = undefined;
    this.automatic = true;
    if (this.connection?.isOpen) {
      this.rememberPath(this.connection.transportType, true);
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
      this.diagnostics.recovery.cancel();
      this.cancelDial();
    }
  }

  onForeground(started?: number): void {
    this.backgrounded = false;
    if (this.stopped || !this.automatic || !this.online) {
      return;
    }
    if (this.pendingNetwork) {
      this.onNetworkChanged(true, this.pendingNetwork);
      return;
    }
    if (this.current === ConnectionState.Connected && this.connection?.isOpen) {
      this.stopProbes();
      this.diagnostics.recovery.begin(RecoveryTrigger.Foreground, started);
      this.probe(this.connection, true);
    } else if (this.current === ConnectionState.Reconnecting) {
      if (!this.attempt) {
        this.diagnostics.recovery.begin(RecoveryTrigger.Foreground, started);
      }
      this.resume();
    }
  }

  onNetworkChanged(available: boolean, trigger: RecoveryTrigger = RecoveryTrigger.Network, started?: number): void {
    if (!this.automatic || this.stopped || this.current === ConnectionState.Failed) {
      return;
    }
    this.online = available;
    this.stopProbes();
    this.stopRetry();
    this.cancelDial();
    this.diagnostics.recovery.cancel();
    this.pendingNetwork = this.backgrounded && available ? trigger : undefined;
    if (!available || this.backgrounded) {
      return;
    }
    this.diagnostics.recovery.begin(trigger, started);
    const connection = this.connection;
    if (connection?.isOpen) {
      this.probe(connection, true, true);
    } else {
      this.resume(true);
    }
  }

  private cancelDial(): void {
    const attempt = this.attempt;
    if (attempt?.fast && !attempt.canceled) this.diagnostics.fastDial('快拨取消', this.diagnosticRoute);
    this.attempt = undefined;
    this.dialWork = undefined;
    attempt?.cancel();
    if (attempt && !this.stopped && !this.connection && this.current === ConnectionState.Connecting) {
      this.setState(ConnectionState.Reconnecting, this.connectionError);
    }
  }

  private canResumeRelay(): boolean {
    return !!this.target.relay && !!this.relayBasis && this.target.preference !== 'lan';
  }

  private resume(switching: boolean = false, previous?: string): void {
    if (this.stopped || this.backgrounded || !this.online || this.attempt) {
      return;
    }
    this.stopRetry();
    const remaining = this.retryNotBefore - Date.now();
    if (remaining > 0) {
      this.diagnostics.recovery.retry(RecoveryFailure.RateLimit);
      if (!this.connection) {
        this.armRetry(remaining, true, switching);
      }
    } else {
      let mode = DialMode.Normal;
      if (switching && this.target.relay && (this.target.preference ?? 'auto') === 'auto') {
        const original = previous ?? this.connection?.transportType;
        mode = original === TransportType.LAN ? DialMode.AlternateRelay :
          this.connection ? DialMode.AlternateLan : DialMode.Staggered;
      } else if (this.canResumeRelay()) {
        mode = DialMode.ForegroundRelay;
      }
      this.runDial(true, undefined, true, mode).catch(() => {});
    }
  }

  call(method: string, params?: Object, timeout: number = 15000,
    extendOnKeepalive: boolean = true, write?: ClientWrite): Promise<Object | undefined> {
    if (!this.connection?.isOpen) {
      return Promise.reject(new RpcError('disconnected', 'RPC connection is unavailable'));
    }
    const request = write ? write.requestFor(this, method, params) : params;
    return this.connection.call(method, request, timeout, extendOnKeepalive);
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
    listener: StreamListener, timeout?: number, extendOnKeepalive: boolean = true,
    retainOnDisconnect?: () => boolean): SessionSubscription {
    if (this.stopped || this.current === ConnectionState.Failed) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    const stream: Stream = { method, params, unsubscribeMethod, unsubscribeParams, listener, timeout, extendOnKeepalive,
      retainOnDisconnect };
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
    this.diagnostics.recovery.cancel();
    if (this.attempt?.fast && !this.attempt.canceled) this.diagnostics.fastDial('快拨取消', this.diagnosticRoute);
    this.attempt?.cancel();
    const connection = this.connection;
    this.connection = undefined;
    this.streams.clear();
    connection?.close();
    this.setState(ConnectionState.Idle);
  }

  private runDial(announce: boolean, verify?: VerifyPairing, reconnecting: boolean = false,
    mode: DialMode = DialMode.Normal): Promise<void> {
    if (!this.dialWork) {
      const attempt = new DialAttempt(mode);
      this.attempt = attempt;
      const work: Promise<void> = this.dial(attempt, announce, verify, reconnecting).finally(() => {
        if (this.dialWork !== work) {
          return;
        }
        this.attempt = undefined;
        this.dialWork = undefined;
      });
      if (this.attempt === attempt) {
        this.dialWork = work;
      }
      return work;
    }
    return this.dialWork;
  }

  private async dial(attempt: DialAttempt, announce: boolean, verify: VerifyPairing | undefined,
    reconnecting: boolean): Promise<void> {
    if (this.stopped) {
      throw new RpcError('disconnected', 'RPC session is closed');
    }
    this.diagnosticRoute = attempt.fast && attempt.mode !== DialMode.AlternateLan ? DiagnosticChannel.Relay :
      diagnosticChannel(this.target.preference ?? TransportType.LAN);
    if (attempt.fast) this.diagnostics.fastDial('快拨开始', this.diagnosticRoute);
    if (!this.connection) {
      this.setState(reconnecting || this.failures !== 0 ? ConnectionState.Reconnecting : ConnectionState.Connecting,
        this.connectionError);
    }
    try {
      attempt.check();
      let winner = attempt;
      const automaticRace = this.automatic && !verify && !this.target.invite && !this.connection &&
        (this.target.preference ?? 'auto') === 'auto' &&
        (attempt.mode === DialMode.Normal || attempt.mode === DialMode.ForegroundRelay);
      if (this.target.relay && (automaticRace || attempt.mode === DialMode.Staggered ||
        attempt.mode === DialMode.AlternateLan)) {
        winner = await this.staggered(attempt, this.target.relay);
      } else {
        await this.selectPath(attempt, announce, verify);
      }
      await this.target.relay?.settled();
      attempt.check();
      const connection = winner.connection;
      if (!connection?.isOpen) {
        throw new RpcError('disconnected', 'Connection closed during setup');
      }
      this.activate(winner, connection);
    } catch (error) {
      const problem = error instanceof Error ? error : new Error('Connection failed');
      attempt.close();
      attempt.direct?.cancel();
      attempt.alternate?.cancel();
      if (!this.stopped && !attempt.canceled) {
        if (attempt.fast) this.diagnostics.fastDial('快拨失败', this.diagnosticRoute);
        if (this.connection) {
          // A speculative refusal never tears down the still-live original.
          this.rememberRateLimit(problem);
        } else if (!this.automatic || this.isTerminal(problem, attempt.fast)) {
          if (this.pathScope && problem instanceof HandshakeError && problem.kind === 'auth') {
            this.paths?.clear(this.pathScope().hostId);
          }
          this.diagnostics.recovery.fail(recoveryFailure(problem));
          this.setState(ConnectionState.Failed, problem);
        } else {
          this.scheduleRetry(problem);
        }
      }
      throw problem;
    }
  }

  private activate(attempt: DialAttempt, connection: RpcConnection): void {
    this.stopRetry();
    const previous = this.connection;
    if (this.attempt?.fast) this.diagnostics.fastDial('快拨胜出', attempt.route);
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
    this.relayReadFailure = attempt.relayWarning;
    if (attempt.relayWarning) {
      this.diagnostics.recordFailure(DiagnosticChannel.Relay, attempt.relayWarning, attempt.started);
    }
    this.version = connection.version;
    this.authenticatedEpoch = ++HostSession.lastConnectionEpoch;
    this.retryingRelay = connection.transportType === TransportType.RELAY;
    this.rememberPath(connection.transportType, true);
    this.diagnosticRoute = attempt.route;
    this.attemptStarted = attempt.started;
    this.diagnostics.recovery.success(connection.transportType, true);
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

  private async openLan(attempt: DialAttempt): Promise<RpcConnection> {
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
    if (this.automatic && this.target.relay && this.target.preference !== 'lan') {
      const params: Probe = { probe: true };
      const status = await connection.call('status.get', params, 8000, false) as ProbeStatus;
      if (typeof status?.runtimeId !== 'string' || status.runtimeId.length === 0) {
        throw new RpcError('protocol', 'Desktop status is unavailable');
      }
    }
    return connection;
  }

  // With no incumbent, keep both candidates private until one is fully prepared.
  // Resolve failures as values so the other path can finish without an unhandled rejection.
  private async readCandidate(attempt: DialAttempt, delay: number, relay?: RelaySession): Promise<CandidateResult> {
    try {
      if (delay !== 0) await attempt.wait(delay);
      attempt.check();
      if (!relay) {
        await this.openLan(attempt);
      } else {
        attempt.started = Date.now();
        attempt.route = DiagnosticChannel.Relay;
        this.diagnostics.record(attempt.route, DiagnosticStage.Route, DiagnosticCode.Started, attempt.started);
        this.retryingRelay = true;
        this.diagnosticRoute = DiagnosticChannel.Relay;
        this.publish();
        const lease = await relay.resumeCandidate(attempt.mode === DialMode.ForegroundRelay ? this.relayBasis : undefined);
        attempt.check();
        const transport = relay.speculativeTransport(lease, next => attempt.stageRedirect(next));
        attempt.basis = lease;
        await this.open(attempt, transport, 2);
        attempt.basisVersion = transport.hello?.acceptedCredentialVersion;
      }
      return { attempt };
    } catch (error) {
      const problem = error as Error;
      if (!attempt.canceled) {
        this.rememberRateLimit(problem);
      }
      return { attempt, error: problem };
    }
  }

  private async staggered(owner: DialAttempt, relay: RelaySession): Promise<DialAttempt> {
    const lan = new DialAttempt(owner.mode);
    const foreground = owner.mode === DialMode.ForegroundRelay;
    const other = new DialAttempt(foreground ? DialMode.ForegroundRelay : DialMode.AlternateRelay);
    owner.direct = lan;
    owner.alternate = other;
    // Both sockets authenticate the same pinned desktop. Share the monotonic v2 latch, including a failed flush.
    // A fresh generation retries the flush even if the earlier failure left the in-memory version at v2.
    const latch = new SharedDialLatch(this.latch);
    lan.latch = latch;
    other.latch = latch;
    const order: PathOrder = this.pathOrder(owner.mode);
    const relayFirst = order.first === 'relay';
    this.retryingRelay = relayFirst;
    const direct = this.readCandidate(lan, relayFirst ? order.delayMs : 0);
    const resume = this.readCandidate(other, relayFirst ? 0 : this.connection ? -1 : order.delayMs, relay);
    let result = await Promise.race([direct, resume]);
    let relayFailure: Error | undefined;
    for (let index = 0; index < 2; index++) {
      owner.check();
      const candidate = result.attempt;
      const connection = candidate.connection;
      try {
        if (result.error || !connection?.isOpen) {
          throw result.error ?? new RpcError('disconnected', 'Candidate closed');
        }
        // The race has one consumer. No candidate may announce, commit a redirect or change a lease on its own.
        candidate.relayWarning = await this.preparePath(connection, true, undefined, candidate.basis, candidate.basisVersion);
        await candidate.commitRedirect(relay, connection);
        owner.check();
        if (!connection.isOpen) {
          throw new RpcError('disconnected', 'Candidate closed during setup');
        }
        if (candidate === lan) {
          other.cancel();
        } else {
          lan.cancel();
        }
        return candidate;
      } catch (error) {
        owner.check();
        candidate.close();
        const problem = error as Error;
        this.diagnosticError(problem, candidate);
        if (candidate === other) relayFailure = problem;
        // A speculative lease read may finish before LAN authentication. Let LAN finish its own checks.
        const isolated = candidate === other && problem instanceof LocalStorageError &&
          problem.source === 'relay' && problem.stage === 'read';
        if (foreground && problem instanceof RelayError && problem.kind === 'rate_limit' && !lan.connection) {
          throw problem;
        }
        if (!isolated && (this.isTerminal(problem, true) ||
          (candidate === lan && this.blocksLanFallback(problem)))) {
          throw problem;
        }
        if (!isolated && (candidate === lan || candidate.basis)) {
          this.rememberPath(candidate === lan ? TransportType.LAN : TransportType.RELAY, false);
        }
        if (index === 1) {
          const failure = relayFailure ?? problem;
          this.retryingRelay = true;
          if (!foreground && failure instanceof RelayError && failure.kind === 'credential' &&
            Date.now() >= this.retryNotBefore) {
            // LAN has failed. Ordinary selection can now try a rotated lease or an unfinished install.
            await this.openRelayPath(lan, relay, true, undefined, other.basis);
            return lan;
          }
          if (lan.mode === DialMode.Normal && this.failures === 0 && this.canRetryRelaySetup(failure) &&
            Date.now() >= this.retryNotBefore) {
            await lan.backoff(failure, 0);
            await this.openRelayPath(lan, relay, true);
            return lan;
          }
          throw failure;
        }
        if (!this.connection) {
          (candidate === lan ? other : lan).release?.();
        }
        result = await (candidate === lan ? resume : direct);
      }
    }
    throw new RelayError('connect');
  }

  private pathOrder(mode: DialMode): PathOrder {
    if (mode === DialMode.ForegroundRelay) return { first: 'relay', delayMs: 200 };
    if (mode !== DialMode.Normal) return { first: 'direct', delayMs: RELAY_SILENCE_MS };
    if (this.paths && this.pathScope) return this.paths.order(this.pathScope());
    return { first: 'direct', delayMs: 200 };
  }

  private blocksLanFallback(error: Error): boolean {
    return (error instanceof HandshakeError && error.kind === 'decrypt') ||
      (error instanceof RelayError && (error.kind === 'install' || error.kind === 'route'));
  }

  private async selectPath(attempt: DialAttempt, announce: boolean, verify?: VerifyPairing): Promise<RpcConnection> {
    const relay = this.target.relay;
    const preference = attempt.fast ? 'relay' : (verify ? this.firstPath : undefined) ?? this.target.preference ?? 'auto';
    this.retryingRelay = preference === 'relay';
    if (preference !== 'relay') {
      this.attemptStarted = Date.now();
      try {
        const connection = await this.openLan(attempt);
        attempt.relayWarning = await this.preparePath(connection, announce, verify);
        if (connection.isOpen) {
          return connection;
        }
        throw new RpcError('disconnected', 'LAN connection closed during setup');
      } catch (error) {
        attempt.close();
        attempt.check();
        this.diagnosticError(error as Error);
        if (this.stopped || !relay || preference === 'lan' || this.isTerminal(error as Error, true) ||
          this.blocksLanFallback(error as Error)) {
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
    verify?: VerifyPairing, refused?: RelayDialCredential): Promise<RpcConnection> {
    this.attemptStarted = Date.now();
    this.diagnostic(DiagnosticStage.Route, DiagnosticCode.Started);
    const resumeOnly = attempt.mode === DialMode.ForegroundRelay || attempt.mode === DialMode.AlternateRelay;
    const previous = attempt.mode === DialMode.ForegroundRelay ? this.relayBasis : undefined;
    const candidates = resumeOnly ? [await relay.resumeCandidate(previous)] : await relay.candidates(this.target.invite);
    let refusal: Error = new RelayError('credential');
    for (const candidate of candidates) {
      attempt.check();
      if (candidate.token === refused?.token) {
        continue;
      }
      const transport = resumeOnly ? relay.speculativeTransport(candidate, next => attempt.stageRedirect(next)) :
        relay.transport(candidate, () => !attempt.canceled && attempt.connection !== undefined);
      try {
        const connection = await this.open(attempt, transport, 2);
        await this.preparePath(connection, announce, verify, candidate, transport.hello?.acceptedCredentialVersion);
        if (resumeOnly) await attempt.commitRedirect(relay, connection);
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
            throw new RelayError('peer_dropped', 0, error.nativeCode);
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
    candidate?: RelayDialCredential, outerVersion?: number): Promise<LocalStorageError | undefined> {
    let warning: LocalStorageError | undefined;
    if (verify) {
      await verify(connection);
    }
    if (announce) {
      // A canceled socket cannot start a write. Only already issued saves block the new generation.
      await this.target.relay?.settled();
      if (!connection.isOpen) {
        throw new RpcError('disconnected', 'Candidate retired');
      }
      await this.announceOn(connection);
      if (connection.isOpen) {
        const savedLan = this.automatic && !verify && !this.target.invite && !candidate &&
          this.target.preference !== 'relay' && connection.transportType === TransportType.LAN;
        warning = await this.target.relay?.prepare(connection, candidate, outerVersion, false, savedLan);
      }
    }
    return warning;
  }

  private async open(attempt: DialAttempt, transport: Transport, version: number): Promise<RpcConnection> {
    attempt.check();
    attempt.route = diagnosticChannel(transport.type);
    attempt.started = Date.now();
    this.diagnosticRoute = attempt.route;
    this.attemptStarted = attempt.started;
    this.diagnostics.record(attempt.route, DiagnosticStage.Dial, DiagnosticCode.Started, attempt.started);
    attempt.check();
    const connection: RpcConnection = new RpcConnection(transport, this.target.publicKeyB64, this.target.deviceToken,
      version, attempt.latch ?? this.latch, this.random, (error: Error) => {
        if (this.connection === connection) {
          this.lost(error);
        } else if (attempt.connection === connection) {
          this.rememberRateLimit(error);
        }
      }, () => {
        if (!attempt.canceled && !this.stopped) {
          this.diagnostics.record(attempt.route, DiagnosticStage.Handshake, DiagnosticCode.Started, attempt.started);
        }
      }, {
        diagnostics: () => this.diagnostics,
        sent: operation => this.diagnostics.recovery.sent(operation),
        reply: () => {
          if (this.connection === connection) {
            this.diagnostics.recovery.businessReply();
          }
        }
      });
    attempt.connection = connection;
    await connection.open();
    attempt.check();
    return connection;
  }

  private clearStreamIds(): void {
    this.streams.forEach((stream) => {
      stream.requestId = undefined;
      // A watcher waiting only for its old server id must never register again on a replacement socket.
      if (stream.retainOnDisconnect && !stream.retainOnDisconnect()) this.streams.delete(stream);
    });
  }

  private lost(error: Error): void {
    const fastPending = this.resumeTimer !== -1;
    const switching = this.networkProbe;
    const previous = this.connection?.transportType;
    this.stopProbes();
    this.connection = undefined;
    this.clearStreamIds();
    if (this.current !== ConnectionState.Connected) {
      return;
    }
    this.diagnosticError(error);
    if (!this.automatic || this.isTerminal(error, true)) {
      if (this.pathScope && error instanceof HandshakeError && error.kind === 'auth') {
        this.paths?.clear(this.pathScope().hostId);
      }
      this.cancelDial();
      this.diagnostics.recovery.fail(recoveryFailure(error));
      this.setState(ConnectionState.Failed, error);
    } else if (error instanceof RelayError && error.kind === 'rate_limit') {
      this.cancelDial();
      this.rememberRateLimit(error);
      this.scheduleRetry(error);
    } else if (this.attempt?.fast || fastPending || switching) {
      // The incumbent closed before the 500 ms grace period or while the
      // replacement was opening. Never start a second retry alongside it.
      this.setState(ConnectionState.Reconnecting, error);
      this.attempt?.alternate?.release?.();
      this.resume(switching, fastPending ? previous : undefined);
    } else {
      if (previous) this.rememberPath(previous, false);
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

  private armRetry(delay: number, resume: boolean, switching: boolean = false): void {
    if (this.backgrounded || this.stopped || !this.online) {
      return;
    }
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (resume) {
        this.resume(switching);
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
    if (error) {
      this.diagnostics.recovery.retry(recoveryFailure(error));
    }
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
    this.networkProbe = false;
    this.connection?.cancelProbe();
  }

  private armProbe(connection: RpcConnection): void {
    if (this.backgrounded || this.stopped || !this.online) {
      return;
    }
    clearTimeout(this.probeTimer);
    this.probeTimer = setTimeout(() => this.probe(connection, false), 15000);
  }

  private probe(connection: RpcConnection, foreground: boolean, switching: boolean = false): void {
    if (this.backgrounded || this.stopped || !this.online || this.connection !== connection || !connection.isOpen) {
      return;
    }
    this.networkProbe = switching;
    if (foreground && (this.canResumeRelay() ||
      (switching && this.target.relay && (this.target.preference ?? 'auto') === 'auto'))) {
      this.resumeTimer = setTimeout(() => {
        this.resumeTimer = -1;
        if (this.connection === connection) {
          this.resume(switching);
        }
      }, RELAY_SILENCE_MS);
    }
    const timeout = foreground ? FOREGROUND_PROBE_MS : connection.transportType === TransportType.RELAY ? 20000 : 8000;
    const params: Probe = { probe: true };
    try {
      this.diagnostics.probeQueued(connection, foreground, switching);
    } catch {
      // Probing must still run if the diagnostic clock is unavailable.
    }
    connection.probe(params, timeout, (error?: Error) => {
      if (this.connection !== connection || this.backgrounded) {
        return;
      }
      // close() reports a generic disconnect. Preserve the classified probe result before that callback runs.
      try {
        this.diagnostics.probeFinished(connection, error);
      } catch {
        // Never change the probe decision because of a diagnostic failure.
      }
      if (error) {
        connection.close();
        return;
      }
      this.stopProbes();
      if (this.attempt?.fast) {
        this.cancelDial();
      }
      this.diagnostics.recovery.success(connection.transportType, false);
      this.rememberPath(connection.transportType, true);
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

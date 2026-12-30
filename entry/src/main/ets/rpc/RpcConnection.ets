import { ClientHandshake, FramingLatch, HandshakeError, allowLegacyRetry } from '../crypto/ClientHandshake';
import { FRAME_BINARY, FrameCipher } from '../crypto/FrameCipher';
import { RandomSource } from '../crypto/Random';
import { Transport, TransportFrame, TransportType } from '../transport/Transport';
import { RelayError, networkCode, transportCode } from '../transport/relay/RelayProtocol';
import { LocalStorageError } from '../storage/HostStores';
import type { ConnectionDiagnostics } from '../session/ConnectionDiagnostics';
import { recoveryRecording } from '../session/RecoveryMetrics';

const RELAY_HANDSHAKE_TIMEOUT_MS = 20000;

export type TransportFactory = (endpoint: string) => Transport;
export type StreamListener = (result: Object | undefined, error?: Error) => void;
export type BinaryListener = (payload: Uint8Array) => void;

interface Envelope {
  id?: string;
  _keepalive?: boolean;
  ok?: boolean;
  streaming?: boolean;
  result?: Object;
  error?: RpcFailure;
}

interface RpcFailure {
  code: string;
  message: string;
  data?: Object;
}

interface Request {
  id: string;
  deviceToken: string;
  method: string;
  params?: Object;
}

interface Pending {
  business: boolean;
  timer: number;
  timeout: number;
  deadline: number;
  extendOnKeepalive: boolean;
  listener: StreamListener;
  stream: boolean;
  notifyOnDisconnect: boolean;
}

interface ChatOperation {
  envelope?: ChatEnvelope;
}

interface ChatEnvelope {
  clientOperationId?: string;
}

export interface RpcObservation {
  sent: (operation: string) => void;
  reply: () => void;
  diagnostics?: () => ConnectionDiagnostics;
}

interface StreamResult {
  type?: string;
}

export class RpcError extends Error implements Error {
  readonly code: string;
  readonly nativeCode?: number;
  readonly data?: Object;
  readonly remote: boolean;

  constructor(code: string, message: string, data?: Object, remote: boolean = false, nativeCode?: number) {
    super(message);
    this.code = code;
    this.data = data;
    this.remote = remote;
    this.nativeCode = remote ? undefined : transportCode(nativeCode);
  }
}

export class SocketHandshakeError extends HandshakeError {
  readonly nativeCode?: number;

  constructor(kind: string, message: string, code: number) {
    super(kind, message);
    this.nativeCode = transportCode(code);
  }
}

function sendFailure(error: Error): RpcError {
  return new RpcError('disconnected', 'WebSocket send failed. Delivery is unknown.', undefined, false,
    error instanceof RelayError ? error.nativeCode : networkCode(error));
}

export class RpcConnection {
  private readonly handshake: ClientHandshake;
  private phase = 'new';
  private channel?: FrameCipher;
  private settleOpen?: (error?: Error) => void;
  private dialTimer = -1;
  private sent = 0;
  private outgoing: Promise<void> = Promise.resolve();
  private readonly pending = new Map<string, Pending>();
  private probeId?: string;
  private readonly binaryListeners = new Set<BinaryListener>();
  private readonly transport: Transport;
  private readonly key: string;
  private readonly token: string;
  readonly version: number;
  private readonly latch: FramingLatch;
  private readonly onDisconnected: (error: Error) => void;
  private readonly onHandshake?: () => void;
  private readonly observation?: RpcObservation;

  constructor(transport: Transport, key: string, token: string, version: number, latch: FramingLatch,
    random: RandomSource, onDisconnected: (error: Error) => void, onHandshake?: () => void, observation?: RpcObservation) {
    this.transport = transport;
    this.key = key;
    this.token = token;
    this.version = version;
    this.latch = latch;
    this.onDisconnected = onDisconnected;
    this.onHandshake = onHandshake;
    this.observation = observation;
    this.handshake = new ClientHandshake(key, version, latch, random, transport.relayHostId);
  }

  get isOpen(): boolean {
    return this.phase === 'open';
  }

  get isProbing(): boolean {
    return this.probeId !== undefined;
  }

  get transportType(): string {
    return this.transport.type;
  }

  transcriptHashB64(): string | undefined {
    return this.handshake.transcriptHashB64();
  }

  open(): Promise<void> {
    this.phase = 'opening';
    return new Promise<void>((resolve, reject) => {
      this.settleOpen = (error?: Error) => {
        if (error) {
          reject(error);
        } else {
          resolve();
        }
      };
      if (this.transportType !== TransportType.RELAY) {
        this.dialTimer = setTimeout(() => this.openTimedOut(), 10000);
      }
      this.openTransport().catch((error: Error) => this.fail(error instanceof HandshakeError ||
        error instanceof RelayError || error instanceof LocalStorageError ? error :
        new RpcError('connect', 'Could not open the WebSocket or send the hello', undefined, false, networkCode(error))));
    });
  }

  private async openTransport(): Promise<void> {
    if (this.transportType === TransportType.RELAY) {
      if (!this.transport.relayHostId) {
        throw new RelayError('protocol');
      }
      await this.transport.connect({
        onFrame: (frame: TransportFrame) => {
          this.startRelayHandshake();
          this.receive(frame);
        },
        onError: (error: Error) => this.fail(error),
        onClose: (code: number, _reason: string) => this.transportClosed(code)
      }, this.handshake.helloText());
      this.startRelayHandshake();
      return;
    }
    await this.transport.connect({
      onFrame: (frame: TransportFrame) => this.receive(frame),
      onError: (error: Error) => this.socketClosed(1006, networkCode(error)),
      onClose: (code: number, _reason: string) => this.transportClosed(code)
    });
    if (this.phase === 'opening') {
      this.phase = 'ready';
      this.onHandshake?.();
      await this.transport.send(this.handshake.helloText());
    }
  }

  private startRelayHandshake(): void {
    if (this.phase === 'opening') {
      this.phase = 'ready';
      this.onHandshake?.();
      this.dialTimer = setTimeout(() => this.openTimedOut(), RELAY_HANDSHAKE_TIMEOUT_MS);
    }
  }

  private openTimedOut(): void {
    if (this.phase === 'confirming') {
      this.fail(new HandshakeError('storage', 'Timed out saving the encryption version'));
      return;
    }
    if (this.transportType === TransportType.RELAY) {
      this.fail(new RelayError('handshake_timeout'));
      return;
    }
    const code = this.phase === 'opening' ? 'connect_timeout' : 'handshake_timeout';
    this.fail(new RpcError(code, 'Timed out opening the authenticated connection'));
  }

  call(method: string, params?: Object, timeout: number = 15000,
    extendOnKeepalive: boolean = true): Promise<Object | undefined> {
    return new Promise<Object | undefined>((resolve, reject) => {
      this.start(method, params, false, timeout, (result: Object | undefined, error?: Error) => {
        if (error) {
          reject(error);
        } else {
          resolve(result);
        }
      }, extendOnKeepalive);
    });
  }

  subscribe(method: string, params: Object | undefined, listener: StreamListener, timeout: number = 15000,
    extendOnKeepalive: boolean = true, notifyOnDisconnect: boolean = false): string {
    return this.start(method, params, true, timeout, listener, extendOnKeepalive, notifyOnDisconnect);
  }

  // A probe is expendable. Forgetting its request also prevents a queued send and
  // makes any late reply invisible to the next foreground check.
  probe(params: Object, timeout: number, done: (error?: Error) => void): void {
    this.cancelProbe();
    const id = this.start('status.get', params, false, timeout, (_value, error) => {
      if (this.probeId === id) {
        this.probeId = undefined;
        done(error);
      }
    }, false);
    this.probeId = id;
  }

  cancelProbe(): void {
    if (this.probeId !== undefined) {
      this.forget(this.probeId);
      this.probeId = undefined;
    }
  }

  private observeTiming(step: 'inbound' | 'dispatch' | 'close', code?: number): void {
    try {
      const log = this.observation?.diagnostics?.();
      if (!log) return;
      if (step === 'inbound') log.inbound(this);
      else if (step === 'dispatch') log.probeDispatched(this);
      else if (code !== undefined) log.transportClosed(this, code);
    } catch {
      // Timing is optional, including between sealing a frame and dispatching it.
    }
  }

  private receivedTraffic(): void {
    if (recoveryRecording()) this.observeTiming('inbound');
    const id = this.probeId;
    if (id !== undefined) {
      const probe = this.pending.get(id);
      if (probe) {
        this.forget(id);
        this.deliver(probe);
      }
    }
  }

  forget(id: string): void {
    const pending = this.pending.get(id);
    if (pending) {
      clearTimeout(pending.timer);
      this.pending.delete(id);
    }
  }

  close(): void {
    this.fail(new RpcError('disconnected', 'Connection closed. In-flight delivery is unknown.'));
  }

  observeBinary(listener: BinaryListener): () => void {
    this.binaryListeners.add(listener);
    return () => { this.binaryListeners.delete(listener); };
  }

  private start(method: string, params: Object | undefined, stream: boolean, timeout: number,
    listener: StreamListener, extendOnKeepalive: boolean = true, notifyOnDisconnect: boolean = false): string {
    if (!this.isOpen) {
      throw new RpcError('disconnected', 'RPC connection is unavailable');
    }
    const id = (++this.sent).toString();
    const request: Request = { id, deviceToken: this.token, method, params };
    const business = method !== 'status.get' && method !== 'runtime.clientCapabilities.update' &&
      !method.startsWith('pairing.');
    const pending: Pending = { business, timer: -1, timeout, deadline: Date.now() + Math.max(timeout, 120000),
      listener, stream, extendOnKeepalive, notifyOnDisconnect };
    this.pending.set(id, pending);
    this.arm(id, pending);
    const send = this.outgoing.then(async () => {
      const channel = this.channel;
      if (this.isOpen && channel && this.pending.has(id)) {
        const frame = channel.sealText(JSON.stringify(request));
        if (id === this.probeId && recoveryRecording()) this.observeTiming('dispatch');
        const sending = this.transport.send(frame);
        // Count dispatches, including uncertain delivery. Queued requests forgotten before this point never count.
        if (method === 'agentSession.send' && this.observation) {
          try {
            const operation = (params as ChatOperation | undefined)?.envelope?.clientOperationId;
            if (operation) {
              this.observation.sent(operation);
            }
          } catch {
            // A diagnostics failure cannot change delivery or disconnect the socket.
          }
        }
        await sending;
      }
    });
    this.outgoing = send.catch((error: Error) => this.fail(sendFailure(error)));
    return id;
  }

  private arm(id: string, pending: Pending): void {
    clearTimeout(pending.timer);
    const remaining = Math.min(pending.timeout, pending.deadline - Date.now());
    pending.timer = setTimeout(() => {
      this.forget(id);
      pending.listener(undefined, new RpcError('timeout', 'RPC request timed out. Delivery is unknown.'));
    }, Math.max(0, remaining));
  }

  private receive(frame: TransportFrame): void {
    if (this.phase === 'closed') {
      return;
    }
    try {
      if (this.phase === 'ready' && typeof frame === 'string') {
        const auth = this.handshake.acceptReady(frame, this.token);
        this.phase = 'auth';
        this.transport.send(auth).catch((error: Error) => this.fail(sendFailure(error)));
      } else if (this.phase === 'auth' && typeof frame === 'string') {
        this.phase = 'confirming';
        this.handshake.authenticate(frame).then((channel: FrameCipher) => {
          if (this.phase !== 'confirming') {
            channel.destroy();
            return;
          }
          this.channel = channel;
          this.phase = 'open';
          clearTimeout(this.dialTimer);
          this.settleOpen?.();
          this.settleOpen = undefined;
        }).catch((error: Error) => this.fail(error));
      } else if (this.channel && this.isOpen) {
        if (typeof frame === 'string') {
          this.receiveEnvelope(this.channel.openText(frame));
        } else {
          // Binary and text share the receive counter, even when no binary RPC streams were requested.
          const payload = this.channel.open(new Uint8Array(frame), FRAME_BINARY);
          this.receivedTraffic();
          this.binaryListeners.forEach(listener => {
            try {
              listener(payload);
            } catch (_) {
              // One stream consumer cannot invalidate the authenticated connection.
            }
          });
        }
      } else {
        throw new HandshakeError('protocol', 'Unexpected frame during E2EE handshake');
      }
    } catch (error) {
      this.fail(error instanceof HandshakeError ? error : new HandshakeError('protocol', 'Invalid desktop frame'));
    }
  }

  private receiveEnvelope(plaintext: string): void {
    const response = JSON.parse(plaintext) as Envelope;
    if (!response || typeof response !== 'object') {
      throw new Error('Invalid RPC response');
    }
    if (response._keepalive === true) {
      this.pending.forEach((pending, id) => {
        if (pending.extendOnKeepalive && pending.timer !== -1 && pending.timeout > 8000) {
          this.arm(id, pending);
        }
      });
      return;
    }
    const id = response.id;
    if (typeof id !== 'string' || typeof response.ok !== 'boolean') {
      throw new Error('Invalid RPC response');
    }
    const pending = this.pending.get(id);
    if (!pending) {
      return;
    }
    // Only actual RPC traffic counts. Keepalive hints and expired request IDs
    // must not mask a silent foreground probe.
    if (id !== this.probeId) {
      this.receivedTraffic();
    } else if (recoveryRecording()) {
      this.observeTiming('inbound');
    }
    if (pending.business) {
      try {
        this.observation?.reply();
      } catch {
        // The authenticated reply still belongs to the caller.
      }
    }
    if (!response.ok) {
      this.forget(id);
      const fault = response.error;
      this.deliver(pending, undefined, new RpcError(fault?.code ?? 'rpc_error', fault?.message ?? 'RPC failed', fault?.data, true));
      return;
    }
    if (pending.stream && response.streaming !== true) {
      this.forget(id);
      this.deliver(pending, undefined, new RpcError('protocol', 'Expected a streaming response'));
      return;
    }
    const result = response.result as StreamResult | undefined;
    if (!pending.stream || result?.type === 'end') {
      this.forget(id);
    } else {
      clearTimeout(pending.timer);
      pending.timer = -1;
    }
    this.deliver(pending, response.result);
  }

  private deliver(pending: Pending, result?: Object, error?: Error): void {
    try {
      pending.listener(result, error);
    } catch {
      // A UI callback cannot close the authenticated transport.
    }
  }

  private transportClosed(code: number): void {
    if (recoveryRecording()) this.observeTiming('close', code);
    this.socketClosed(code);
  }

  private socketClosed(code: number, nativeCode?: number): void {
    if (this.phase === 'closed') {
      return;
    }
    if (this.transportType !== TransportType.RELAY &&
      allowLegacyRetry(this.version, this.phase === 'ready', code, this.latch.version(this.key))) {
      this.fail(new HandshakeError('legacy_retry', 'Desktop declined the v2 hello'));
    } else if (this.phase === 'opening') {
      this.fail(new RpcError('connect', 'WebSocket closed before opening', undefined, false, nativeCode ?? code));
    } else if (code === 4001 && this.phase === 'ready') {
      this.fail(new SocketHandshakeError(this.version === 2 ? 'downgrade' : 'protocol', 'Desktop declined the E2EE hello', code));
    } else if (code === 4001) {
      // Orca uses this code for both failed decryption and credential rejection.
      this.fail(new SocketHandshakeError('auth_unconfirmed', 'Desktop ended authentication without a verified reply', code));
    } else if (code === 4002 && !this.isOpen) {
      this.fail(this.transportType === TransportType.RELAY ? new RelayError('handshake_timeout', 0, code) :
        new RpcError('handshake_timeout', 'Desktop timed out during the E2EE handshake', undefined, false, code));
    } else if (code === 4003) {
      this.fail(new SocketHandshakeError('decrypt', 'Desktop reported repeated decryption failures', code));
    } else {
      this.fail(new RpcError('disconnected', 'WebSocket closed. In-flight delivery is unknown.', undefined, false,
        nativeCode ?? code));
    }
  }

  private fail(error: Error): void {
    if (this.phase === 'closed') {
      return;
    }
    const wasOpen = this.isOpen;
    this.phase = 'closed';
    clearTimeout(this.dialTimer);
    this.handshake.destroy();
    this.channel?.destroy();
    this.channel = undefined;
    this.transport.close().catch(() => {});
    this.settleOpen?.(error);
    this.settleOpen = undefined;
    if (wasOpen) {
      this.onDisconnected(error);
    }
    // A logical subscription stays registered across a transient socket loss.
    const pendingError = error instanceof RelayError
      ? new RpcError('disconnected', 'Relay closed. In-flight delivery is unknown.', undefined, false, error.nativeCode) : error;
    this.pending.forEach((pending) => {
      clearTimeout(pending.timer);
      if (!pending.stream || pending.notifyOnDisconnect) {
        this.deliver(pending, undefined, pendingError);
      }
    });
    this.pending.clear();
  }
}

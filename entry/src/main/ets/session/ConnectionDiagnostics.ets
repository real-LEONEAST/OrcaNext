import {
  attachmentTiming, launchTiming, RECOVERY_TRIGGERS, recoveryClock, RecoveryMetrics, RecoveryStage, RecoverySummary,
  setRecoveryRecording
} from './RecoveryMetrics';
import { HandshakeError } from '../crypto/ClientHandshake';
import { RpcConnection, RpcError, SocketHandshakeError } from '../rpc/RpcConnection';
import { LocalStorageError, assetCode } from '../storage/HostStores';
import { RelayError, transportCode } from '../transport/relay/RelayProtocol';

export const DIAGNOSTIC_LIMIT = 30;

// Diagnostics are opt-in: nothing is collected until the user enables the switch.
let recording = false;
// Dropping the maps also forgets the clocks of live sockets and any outstanding first frames.
// Neither the timeline nor the reset mechanism needs a host identifier or a registry of past sessions.
let histories = new WeakMap<ConnectionDiagnostics, DiagnosticHistory>();
let sockets = new WeakMap<RpcConnection, SocketTiming>();
const observed = new Set<ConnectionDiagnostics>();

export function setDiagnosticsRecording(enabled: boolean): void {
  recording = enabled;
  setRecoveryRecording(enabled);
  if (!enabled) {
    histories = new WeakMap<ConnectionDiagnostics, DiagnosticHistory>();
    sockets = new WeakMap<RpcConnection, SocketTiming>();
    observed.forEach(log => log.notifyReset());
  }
}

export function diagnosticsRecording(): boolean {
  return recording;
}

export enum DiagnosticChannel {
  Lan = '局域网直连',
  Relay = '官方中转'
}

export enum DiagnosticStage {
  Dial = '拨号',
  Route = '路由',
  Handshake = '握手',
  Ready = '就绪',
  Reconnect = '重连',
  Error = '错误'
}

export enum DiagnosticCode {
  Started = '开始',
  Connected = '已连接',
  Scheduled = '等待重试',
  Manual = '手动重试',
  Network = 'N01',
  Relay = 'R01',
  Expired = 'R06',
  Authentication = 'A01',
  Storage = 'S01',
  Other = 'C00'
}

export enum DiagnosticStatus {
  Idle = '未连接',
  Connecting = '连接中',
  Ready = '已连接',
  Reconnecting = '重连中',
  Failed = '连接失败'
}

export enum DiagnosticPreference {
  Auto = '自动',
  Lan = '仅局域网',
  Relay = '仅官方中转'
}

const CHANNELS = [DiagnosticChannel.Lan, DiagnosticChannel.Relay];
const STAGES = [DiagnosticStage.Dial, DiagnosticStage.Route, DiagnosticStage.Handshake, DiagnosticStage.Ready,
  DiagnosticStage.Reconnect, DiagnosticStage.Error];
const CODES = [DiagnosticCode.Started, DiagnosticCode.Connected, DiagnosticCode.Scheduled, DiagnosticCode.Manual,
  DiagnosticCode.Network, DiagnosticCode.Relay, DiagnosticCode.Expired, DiagnosticCode.Authentication,
  DiagnosticCode.Storage, DiagnosticCode.Other];
const STATUSES = [DiagnosticStatus.Idle, DiagnosticStatus.Connecting, DiagnosticStatus.Ready,
  DiagnosticStatus.Reconnecting, DiagnosticStatus.Failed];
const PREFERENCES = [DiagnosticPreference.Auto, DiagnosticPreference.Lan, DiagnosticPreference.Relay];

export interface DiagnosticEvent {
  readonly time: number;
  readonly channel: DiagnosticChannel;
  readonly stage: DiagnosticStage;
  readonly elapsedMs: number;
  readonly code: string;
  readonly source?: string;
  readonly phase?: string;
  readonly reason?: string;
  readonly nativeCode?: number;
}

export interface TimingEvent {
  readonly step: string;
  readonly channel?: DiagnosticChannel;
  readonly phase?: string;
  readonly elapsed?: string;
  readonly queue?: string;
  readonly inbound?: string;
  readonly closeCode?: number;
}

type UsageStep = '用量首帧' | '不支持订阅，回退读取' | '订阅失败，回退读取' | '首帧超时，回退读取' | '首帧前离开';
type FastStep = '快拨开始' | '快拨取消' | '快拨胜出' | '快拨失败';

export interface UsageTiming {
  mark: (step: UsageStep) => void;
}

class DiagnosticHistory {
  readonly events: DiagnosticEvent[] = [];
  readonly timeline: TimingEvent[] = [];
  readonly usageStarts = new WeakMap<UsageTiming, number>();
  fastStart?: number;
}

class SocketTiming {
  inbound?: number;
  queued?: number;
  dispatched?: number;
}

function timingClock(): number {
  try {
    return recoveryClock();
  } catch {
    // An unavailable clock drops the duration, never a dial, an unsubscribe or an inbound frame.
    return Number.NaN;
  }
}

function bucket(now: number, start?: number): string | undefined {
  if (start === undefined || !Number.isFinite(now - start) || now < start) return undefined;
  const ms = now - start;
  if (ms < 50) return '<50ms';
  if (ms < 500) return '50–499ms';
  if (ms < 1000) return '500–999ms';
  if (ms < 4000) return '1–4s';
  if (ms < 8000) return '4–8s';
  if (ms < 20000) return '8–20s';
  if (ms < 35000) return '20–35s';
  return '≥35s';
}

function socketTiming(connection: RpcConnection): SocketTiming {
  let timing = sockets.get(connection);
  if (!timing) {
    timing = new SocketTiming();
    sockets.set(connection, timing);
  }
  return timing;
}

const USAGE_PHASES = ['idle', 'offline', 'connecting', 'connected', 'reconnecting', 'manual_disconnected',
  'no_network', 'pair_required', 'unlock_required', 'failed'];
const USAGE_STEPS: UsageStep[] = ['用量首帧', '不支持订阅，回退读取', '订阅失败，回退读取', '首帧超时，回退读取',
  '首帧前离开'];
const FAST_STEPS: FastStep[] = ['快拨开始', '快拨取消', '快拨胜出', '快拨失败'];

function timingLine(event: TimingEvent): string {
  return event.step + (event.channel ? ' · ' + event.channel : '') + (event.phase ? ' · ' + event.phase : '') +
    (event.closeCode ? ' · ' + event.closeCode : '') + (event.elapsed ? ' · 耗时 ' + event.elapsed : '') +
    (event.queue ? ' · 排队 ' + event.queue : '') + (event.inbound ? ' · 距有效入站 ' + event.inbound : '');
}

export interface ConnectionFault {
  code: string;
  source: string;
  phase: string;
  reason?: string;
  nativeCode?: number;
  action: 'pair' | 'unlock' | 'retry' | 'check';
  warning?: boolean;
}

const RELAY_FAILURES = ['connect', 'timeout', 'director_timeout', 'route', 'offline', 'invite_expired',
  'director_connect', 'credential', 'rate_limit', 'wrong_cell', 'draining', 'attach_timeout', 'peer_dropped',
  'handshake_timeout', 'response_timeout', 'install', 'confirmation', 'protocol'];

function handshakeCode(kind: string): string {
  switch (kind) {
    case 'auth': return 'A01';
    case 'auth_unconfirmed': return 'A02';
    case 'desktop_storage': return 'A03';
    case 'desktop_key': return 'H01';
    case 'downgrade': return 'H02';
    case 'decrypt': return 'H03';
    case 'crypto': return 'H04';
    case 'storage': return 'S02';
    default: return 'H05';
  }
}

function storageFault(error: LocalStorageError, warning: boolean): ConnectionFault {
  const source = ['catalog', 'credential', 'relay', 'pairing'].includes(error.source) ? error.source : 'storage';
  const phase = ['read', 'write', 'remove'].includes(error.stage) ? error.stage : 'storage';
  const reason = ['missing', 'fragment', 'uncommitted', 'corrupt', 'locked', 'memory', 'conflict'].includes(error.reason)
    ? error.reason : 'service';
  let code = phase === 'read' ? 'S03' : 'S01';
  if (source === 'catalog' && reason === 'corrupt') code = 'S04';
  else if (reason === 'locked') code = 'S05';
  else if (reason === 'memory') code = 'S06';
  else if (error.needsPairing) code = source === 'relay' ? 'R08' : reason === 'corrupt' ? 'S08' : 'S07';
  return { code, source, phase, reason, nativeCode: assetCode(error.code), warning,
    action: reason === 'locked' ? 'unlock' : error.needsPairing ? 'pair' : code === 'S04' ? 'check' : 'retry' };
}

// No free-form exception fields, remote error codes or RPC data are part of a fault.
export function connectionFault(error: Error, warning: boolean = false): ConnectionFault {
  if (error instanceof LocalStorageError) return storageFault(error, warning);
  if (error instanceof HandshakeError) {
    const code = handshakeCode(error.kind);
    return { code, source: code === 'S02' ? 'catalog' : 'handshake', phase: 'handshake',
      nativeCode: error instanceof SocketHandshakeError ? transportCode(error.nativeCode) : undefined,
      action: code === 'A01' ? 'pair' : code.startsWith('H') ? 'check' : 'retry' };
  }
  if (error instanceof RelayError) {
    const index = RELAY_FAILURES.indexOf(error.kind);
    const code = index < 0 ? 'R18' : 'R' + (index + 1).toString().padStart(2, '0');
    const director = error.director || code === 'R03' || code === 'R07';
    return { code, source: director ? 'director' : 'relay',
      phase: director || code === 'R04' ? 'route' : code === 'R14' ? 'handshake' :
        code === 'R16' || code === 'R17' ? 'lease' : 'dial',
      nativeCode: transportCode(error.nativeCode), action: code === 'R06' || code === 'R08' ? 'pair' : 'retry' };
  }
  if (error instanceof RpcError && !error.remote) {
    const nativeCode = transportCode(error.nativeCode);
    let code = 'N01';
    switch (error.code) {
      case 'connect_timeout': code = 'N02'; break;
      case 'handshake_timeout': code = 'N03'; break;
      case 'disconnected': code = 'N04'; break;
      case 'timeout': code = 'N05'; break;
      case 'protocol': code = 'H05'; break;
    }
    if (nativeCode === 2300028) code = 'N02';
    if (nativeCode === 2300060 || nativeCode === 2302002 || nativeCode === 1015) code = 'N06';
    return { code, source: 'rpc', phase: code === 'N03' ? 'handshake' :
      code === 'N04' || code === 'N05' ? 'stream' : 'dial', nativeCode, action: 'retry' };
  }
  return { code: 'C00', source: 'connection', phase: 'unknown', action: 'retry' };
}

export function diagnosticChannel(value: string): DiagnosticChannel {
  return value === 'relay' ? DiagnosticChannel.Relay : DiagnosticChannel.Lan;
}

// Only fixed labels and numbers cross the collection and export boundaries.
function recoveryStats(summary: RecoverySummary): string {
  const rate = summary.failureRate === undefined ? '—' : (summary.failureRate * 100).toFixed(1) + '%';
  return '样本 ' + summary.count + ' · P50/P95 (ms) ' + (summary.p50 ?? '—') + '/' + (summary.p95 ?? '—') +
    ' · 失败率 ' + rate + ' · 取消 ' + summary.canceled;
}

export class ConnectionDiagnostics {
  readonly recovery = new RecoveryMetrics(() => this.publish());

  markRecovery(stage: RecoveryStage): void {
    this.recovery.mark(stage);
  }

  private get history(): DiagnosticHistory {
    let log = histories.get(this);
    if (!log) {
      log = new DiagnosticHistory();
      histories.set(this, log);
    }
    return log;
  }

  private get events(): DiagnosticEvent[] {
    return this.history.events;
  }

  // Only fixed labels, allowlisted close codes and coarse durations leave the timing collector.
  private trace(event: TimingEvent): void {
    const timeline = this.history.timeline;
    if (timeline.length === DIAGNOSTIC_LIMIT) timeline.shift();
    timeline.push(event);
  }

  get timeline(): TimingEvent[] {
    return this.history.timeline.map((row): TimingEvent => ({
      step: row.step, channel: row.channel, phase: row.phase, elapsed: row.elapsed, queue: row.queue,
      inbound: row.inbound, closeCode: row.closeCode
    }));
  }

  usageEntered(phase: string, fromActivity: boolean, transport?: string): void {
    if (!recording || !USAGE_PHASES.includes(phase)) return;
    this.trace({ step: fromActivity === true ? '动态进入用量' : '进入用量', phase,
      channel: transport ? diagnosticChannel(transport) : undefined });
  }

  beginUsage(): UsageTiming | undefined {
    if (!recording) return undefined;
    // A settings sheet and a root page can overlap. Each ticket belongs to a single visible binding.
    const ticket: UsageTiming = {
      mark: (step: UsageStep): void => {
        if (!recording || !USAGE_STEPS.includes(step)) return;
        const starts = this.history.usageStarts;
        const started = starts.get(ticket);
        if (started === undefined) return;
        this.trace({ step, elapsed: bucket(timingClock(), started) });
        if (step === '用量首帧' || step === '首帧前离开') starts.delete(ticket);
      }
    };
    this.history.usageStarts.set(ticket, timingClock());
    this.trace({ step: '订阅用量' });
    return ticket;
  }

  fastDial(step: FastStep, channel: DiagnosticChannel): void {
    if (!recording || !FAST_STEPS.includes(step) || !CHANNELS.includes(channel)) return;
    const history = this.history;
    const now = timingClock();
    if (step === '快拨开始') {
      history.fastStart = now;
      this.trace({ step, channel });
    } else if (history.fastStart !== undefined) {
      this.trace({ step, channel, elapsed: bucket(now, history.fastStart) });
      history.fastStart = undefined;
    }
  }

  inbound(connection: RpcConnection): void {
    if (recording) socketTiming(connection).inbound = timingClock();
  }

  probeQueued(connection: RpcConnection, foreground: boolean, switching: boolean): void {
    if (!recording) return;
    const timing = socketTiming(connection);
    timing.queued = timingClock();
    timing.dispatched = undefined;
    this.trace({ step: switching ? '换网探测' : foreground ? '前台探测' : '定时探测',
      channel: diagnosticChannel(connection.transportType), inbound: bucket(timing.queued, timing.inbound) ?? '未知' });
  }

  probeDispatched(connection: RpcConnection): void {
    if (!recording) return;
    const timing = sockets.get(connection);
    if (timing?.queued === undefined) return;
    timing.dispatched = timingClock();
    this.trace({ step: '探测发出', channel: diagnosticChannel(connection.transportType),
      queue: bucket(timing.dispatched, timing.queued) });
  }

  probeFinished(connection: RpcConnection, error?: Error): void {
    if (!recording) return;
    const timing = sockets.get(connection);
    if (timing?.queued === undefined) return;
    const now = timingClock();
    const step = !error ? '探测通过' : error instanceof RpcError && error.remote ? '探测收到错误回复' :
      error instanceof RpcError && error.code === 'timeout' ? '探测超时' : '探测失败';
    this.trace({ step, channel: diagnosticChannel(connection.transportType), elapsed: bucket(now, timing.queued),
      queue: timing.dispatched === undefined ? '未发出' : bucket(timing.dispatched, timing.queued),
      inbound: bucket(now, timing.inbound) ?? '未知' });
    timing.queued = undefined;
  }

  transportClosed(connection: RpcConnection, code: number): void {
    if (!recording) return;
    // Observe the original close callback, even if Relay delivered onError first. Never consume its reason.
    const closeCode = code === 1009 ? 1009 : code >= 1000 && code < 5000 ? transportCode(code) : undefined;
    this.trace({ step: closeCode === 1009 ? '传输关闭，消息过大' : '传输关闭',
      channel: diagnosticChannel(connection.transportType), closeCode,
      inbound: bucket(timingClock(), sockets.get(connection)?.inbound) ?? '未知' });
  }

  private readonly listeners = new Set<() => void>();

  observe(listener: () => void): () => void {
    observed.add(this);
    this.listeners.add(listener);
    listener();
    return () => {
      this.listeners.delete(listener);
      if (!this.listeners.size) observed.delete(this);
    };
  }

  notifyReset(): void {
    this.publish();
  }

  private publish(): void {
    this.listeners.forEach(listener => {
      try {
        listener();
      } catch {
        // Diagnostics cannot interfere with the connection.
      }
    });
  }

  record(channel: DiagnosticChannel, stage: DiagnosticStage, code: DiagnosticCode, startedAt: number,
    timestamp?: number): void {
    if (!recording) {
      return;
    }
    const time = timestamp ?? Date.now();
    if (!CHANNELS.includes(channel) || !STAGES.includes(stage) || !CODES.includes(code) ||
      !Number.isSafeInteger(time) || time < 0 || time > 8640000000000000) {
      return;
    }
    const elapsedMs = Number.isSafeInteger(startedAt) && startedAt >= 0 ? Math.max(0, time - startedAt) : 0;
    this.append({ time, channel, stage, elapsedMs, code });
    this.publish();
  }

  recordFailure(channel: DiagnosticChannel, error: Error, startedAt: number): void {
    if (!recording || !CHANNELS.includes(channel)) return;
    const fault = connectionFault(error);
    const time = Date.now();
    const elapsedMs = Number.isSafeInteger(startedAt) && startedAt >= 0 ? Math.max(0, time - startedAt) : 0;
    this.append({ time, channel, elapsedMs, stage: DiagnosticStage.Error, code: fault.code,
      source: fault.source, phase: fault.phase, reason: fault.reason, nativeCode: fault.nativeCode });
    this.publish();
  }

  private append(event: DiagnosticEvent): void {
    if (this.events.length === DIAGNOSTIC_LIMIT) {
      this.events.shift();
    }
    this.events.push(event);
  }

  merge(log: ConnectionDiagnostics): void {
    if (!recording) return;
    const ordered = this.events.concat(log.events).sort((left, right) => left.time - right.time);
    this.events.splice(0);
    ordered.slice(-DIAGNOSTIC_LIMIT).forEach(event => this.append(event));
    log.timeline.forEach(event => this.trace(event));
    this.publish();
  }

  get entries(): DiagnosticEvent[] {
    return this.events.map((event: DiagnosticEvent): DiagnosticEvent => ({
      time: event.time, channel: event.channel, stage: event.stage, elapsedMs: event.elapsedMs, code: event.code,
      source: event.source, phase: event.phase, reason: event.reason, nativeCode: event.nativeCode
    }));
  }

  report(status: DiagnosticStatus, preference: DiagnosticPreference, channel?: DiagnosticChannel): string {
    if (!recording) return 'OrcaNext 脱敏连接诊断\n暂无连接记录';
    const state = STATUSES.includes(status) ? status : DiagnosticStatus.Idle;
    const route = PREFERENCES.includes(preference) ? preference : DiagnosticPreference.Auto;
    const active = channel !== undefined && CHANNELS.includes(channel) ? channel : '无';
    const lines = this.events.slice().reverse().map(event => new Date(event.time).toISOString() + ' · ' +
      event.channel + ' · ' + event.stage + ' · ' + event.elapsedMs + ' ms · ' + event.code +
      (event.source ? ' · ' + event.source + '/' + event.phase : '') +
      (event.reason ? ' · ' + event.reason : '') + (event.nativeCode ? ' · ' + event.nativeCode : ''));
    const metrics = this.recovery.summary();
    const last = metrics.latest;
    const recovery = launchTiming.report().concat(attachmentTiming.report());
    if (this.history.timeline.length) {
      recovery.push('连接与用量时序（旧到新）', ...this.history.timeline.map(timingLine));
    }
    if (last) {
      recovery.push('最近恢复　' + last.trigger + ' · ' + last.elapsedMs + ' ms · ' +
        (last.channel ?? last.failure ?? '已取消') + ' · 首次业务响应 (ms) ' + (last.businessMs ?? '—'));
      last.timings.forEach(item => recovery.push(item.stage + '　' + item.elapsedMs + ' ms'));
      recovery.push('复用连接　' + metrics.reused + ' · 重新连接　' + metrics.reconnected);
      recovery.push('最近 100 轮（观察 30 秒）　' + recoveryStats(metrics));
      RECOVERY_TRIGGERS.forEach(trigger => {
        const group = this.recovery.summary(trigger);
        if (group.count) {
          recovery.push(trigger + '　' + recoveryStats(group));
        }
      });
      for (const replaced of [false, true]) {
        const group = this.recovery.summary(undefined, replaced);
        if (group.count) {
          recovery.push((replaced ? '换链成功' : '原链恢复') + '　' + recoveryStats(group));
        }
      }
    }
    if (last || metrics.duplicates) {
      recovery.push('重复发送（含手动重试）　' + metrics.duplicates);
    }
    return ['OrcaNext 脱敏连接诊断', '状态　' + state, '当前通道　' + active, '连接偏好　' + route,
      ...recovery, '最近事件（新到旧）', ...(lines.length ? lines : ['暂无连接记录'])].join('\n');
  }
}

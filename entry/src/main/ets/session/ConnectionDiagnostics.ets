import { RECOVERY_TRIGGERS, RecoveryMetrics, RecoverySummary, setRecoveryRecording } from './RecoveryMetrics';

export const DIAGNOSTIC_LIMIT = 30;

// Diagnostics are opt-in: nothing is collected until the user enables the switch.
let recording = false;

export function setDiagnosticsRecording(enabled: boolean): void {
  recording = enabled;
  setRecoveryRecording(enabled);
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
  readonly code: DiagnosticCode;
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
  private readonly events: DiagnosticEvent[] = [];
  private readonly listeners = new Set<() => void>();

  observe(listener: () => void): () => void {
    this.listeners.add(listener);
    listener();
    return () => {
      this.listeners.delete(listener);
    };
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
    time: number = Date.now()): void {
    if (!recording) {
      return;
    }
    if (!CHANNELS.includes(channel) || !STAGES.includes(stage) || !CODES.includes(code) ||
      !Number.isSafeInteger(time) || time < 0 || time > 8640000000000000) {
      return;
    }
    const elapsedMs = Number.isSafeInteger(startedAt) && startedAt >= 0 ? Math.max(0, time - startedAt) : 0;
    this.append({ time, channel, stage, elapsedMs, code });
    this.publish();
  }

  private append(event: DiagnosticEvent): void {
    if (this.events.length === DIAGNOSTIC_LIMIT) {
      this.events.shift();
    }
    this.events.push(event);
  }

  merge(log: ConnectionDiagnostics): void {
    const ordered = this.events.concat(log.events).sort((left, right) => left.time - right.time);
    this.events.splice(0);
    ordered.slice(-DIAGNOSTIC_LIMIT).forEach(event => this.append(event));
    this.publish();
  }

  get entries(): DiagnosticEvent[] {
    return this.events.map((event: DiagnosticEvent): DiagnosticEvent => ({
      time: event.time, channel: event.channel, stage: event.stage, elapsedMs: event.elapsedMs, code: event.code
    }));
  }

  report(status: DiagnosticStatus, preference: DiagnosticPreference, channel?: DiagnosticChannel): string {
    const state = STATUSES.includes(status) ? status : DiagnosticStatus.Idle;
    const route = PREFERENCES.includes(preference) ? preference : DiagnosticPreference.Auto;
    const active = channel !== undefined && CHANNELS.includes(channel) ? channel : '无';
    const lines = this.events.slice().reverse().map(event => new Date(event.time).toISOString() + ' · ' +
      event.channel + ' · ' + event.stage + ' · ' + event.elapsedMs + ' ms · ' + event.code);
    const metrics = this.recovery.summary();
    const last = metrics.latest;
    const recovery: string[] = [];
    if (last) {
      recovery.push('最近恢复　' + last.trigger + ' · ' + last.elapsedMs + ' ms · ' +
        (last.channel ?? last.failure ?? '已取消') + ' · 首次业务响应 (ms) ' + (last.businessMs ?? '—'));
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

import { TransportType } from '../transport/Transport';

const WINDOW_MS = 30000;
const HISTORY = 100;
const SEND_TTL_MS = 60000;
const SEND_LIMIT = 256;

export enum RecoveryTrigger {
  ColdStart = '冷启动',
  Foreground = '回到前台',
  Network = '默认网络变化',
  WifiToCell = '无线局域网转蜂窝',
  CellToWifi = '蜂窝转无线局域网',
  Available = '网络恢复'
}

export enum RecoveryStage {
  OldContentVisible = '首条旧内容可见',
  Authenticated = '认证通路可用',
  TabsReady = '当前会话标签恢复',
  FreshData = '首份最新数据',
  SafeToSend = '可安全发送'
}

const STAGES = [RecoveryStage.TabsReady, RecoveryStage.OldContentVisible, RecoveryStage.Authenticated, RecoveryStage.FreshData,
  RecoveryStage.SafeToSend];

export interface RecoveryTiming {
  stage: RecoveryStage;
  elapsedMs: number;
}

export enum RecoveryFailure {
  Network = '网络',
  Timeout = '超时',
  RateLimit = '限流',
  Authentication = '认证',
  Lease = '租约',
  Storage = '存储',
  Other = '其他'
}

export const RECOVERY_TRIGGERS = [RecoveryTrigger.ColdStart, RecoveryTrigger.Foreground, RecoveryTrigger.Network, RecoveryTrigger.WifiToCell,
  RecoveryTrigger.CellToWifi, RecoveryTrigger.Available];
const FAILURES = [RecoveryFailure.Network, RecoveryFailure.Timeout, RecoveryFailure.RateLimit,
  RecoveryFailure.Authentication, RecoveryFailure.Lease, RecoveryFailure.Storage, RecoveryFailure.Other];

let uptime: () => number = () => Date.now();

// Select the time base before starting the monitor, never in the middle of an observation.
export async function initializeRecoveryClock(): Promise<void> {
  try {
    const clock = await import('@ohos.systemDateTime');
    const read = (): number => clock.default.getUptime(clock.default.TimeType.STARTUP);
    read();
    uptime = read;
  } catch {
    // Non-device platforms can supply their own clock.
  }
}

export function recoveryClock(): number {
  return uptime();
}

interface Observation {
  timings: RecoveryTiming[];
  trigger: RecoveryTrigger;
  started: number;
  reason?: RecoveryFailure;
}

export interface RecoverySample {
  timings: RecoveryTiming[];
  trigger: RecoveryTrigger;
  elapsedMs: number;
  channel?: TransportType;
  replaced?: boolean;
  failure?: RecoveryFailure;
  businessMs?: number;
}

export interface RecoverySummary {
  count: number;
  canceled: number;
  duplicates: number;
  reused: number;
  reconnected: number;
  latest?: RecoverySample;
  p50?: number;
  p95?: number;
  failureRate?: number;
}

let recording = false;

export function recoveryRecording(): boolean {
  return recording;
}

export enum LaunchResult {
  Empty = '无记录', Invalid = '记录异常', Expired = '已过期', Unstable = '连续异常',
  Home = '默认首页', Root = '恢复栏目', Preview = '命中聊天缓存', Parent = '上级页面待验证',
  Timeout = '本地超时', Identity = '身份无效', Storage = '读写失败', Canceled = '入口变化'
}

const RESULTS = [LaunchResult.Empty, LaunchResult.Invalid, LaunchResult.Expired, LaunchResult.Unstable,
  LaunchResult.Home, LaunchResult.Root, LaunchResult.Preview, LaunchResult.Parent, LaunchResult.Timeout,
  LaunchResult.Identity, LaunchResult.Storage, LaunchResult.Canceled];

// Ability-wide: a miss or an offline launch need not have a connected host.
class LaunchTiming {
  private start?: number;
  private decisionStart?: number;
  private visibleMs?: number;
  private decisionMs?: number;
  private result?: LaunchResult;

  begin(started?: number): void {
    this.start = started;
    this.decisionStart = undefined;
    this.visibleMs = undefined;
    this.decisionMs = undefined;
    this.result = undefined;
  }

  interactive(): void {
    if (recording && this.start !== undefined && this.decisionStart === undefined) this.decisionStart = recoveryClock();
  }

  decide(result: LaunchResult): void {
    if (!recording || this.start === undefined || this.result || !RESULTS.includes(result)) return;
    const elapsed = recoveryClock() - (this.decisionStart ?? this.start);
    if (!Number.isSafeInteger(elapsed) || elapsed < 0) return;
    this.result = result;
    this.decisionMs = elapsed;
  }

  visible(): void {
    if (!recording || this.start === undefined || this.visibleMs !== undefined) return;
    const elapsed = recoveryClock() - this.start;
    if (Number.isSafeInteger(elapsed) && elapsed >= 0) this.visibleMs = elapsed;
  }

  report(): string[] {
    if (!recording || this.start === undefined) return [];
    const rows: string[] = [];
    if (this.visibleMs !== undefined) rows.push('启动至本地页面显示　' + this.visibleMs + ' ms');
    if (this.result) rows.push('本地恢复　' + this.result + ' · ' + this.decisionMs + ' ms');
    return rows;
  }
}

export const launchTiming = new LaunchTiming();

export enum AttachmentStage {
  Menu = '菜单出现', Photo = '照片项出现', File = '文件项出现', Picker = '调用系统选择器',
  Returned = '选择器返回', Preview = '附件预览'
}

const ATTACHMENT_STAGES = [AttachmentStage.Menu, AttachmentStage.Photo, AttachmentStage.File, AttachmentStage.Picker,
  AttachmentStage.Returned, AttachmentStage.Preview];

// Keep only the latest tap. A previous picker or delayed thumbnail cannot mark a newer sample.
class AttachmentTiming {
  private sequence = 0;
  private start = 0;
  private stages = new Map<AttachmentStage, number>();

  begin(): number {
    this.stages.clear();
    this.sequence++;
    this.start = recording ? recoveryClock() : 0;
    return recording ? this.sequence : 0;
  }

  mark(ticket: number, stage: AttachmentStage): void {
    if (!recording || !ticket || ticket !== this.sequence || !ATTACHMENT_STAGES.includes(stage) ||
      this.stages.has(stage)) return;
    const elapsed = recoveryClock() - this.start;
    if (Number.isSafeInteger(elapsed) && elapsed >= 0) this.stages.set(stage, elapsed);
  }

  report(): string[] {
    if (!recording) return [];
    return ATTACHMENT_STAGES.filter(stage => this.stages.has(stage))
      .map(stage => '加号至' + stage + '　' + this.stages.get(stage) + ' ms');
  }
}

export const attachmentTiming = new AttachmentTiming();
// Only retain collectors while a deadline or temporary deduplication entry exists.
const active = new Set<RecoveryMetrics>();

export function setRecoveryRecording(enabled: boolean): void {
  recording = enabled;
  if (!enabled) {
    launchTiming.begin();
    attachmentTiming.begin();
    active.forEach(metrics => metrics.stop());
  }
}

export class RecoveryMetrics {
  private readonly samples: RecoverySample[] = [];
  private readonly sends = new Map<string, number>();
  private readonly now: () => number;
  private readonly changed: () => void;
  private pending?: Observation;
  private businessStart?: number;
  private deadline = -1;
  private expiry = -1;
  private duplicates = 0;

  constructor(changed: () => void = () => {}, now: () => number = recoveryClock) {
    this.changed = changed;
    this.now = now;
  }

  stop(): void {
    clearTimeout(this.deadline);
    clearTimeout(this.expiry);
    this.pending = undefined;
    this.businessStart = undefined;
    this.sends.clear();
    active.delete(this);
  }

  begin(trigger: RecoveryTrigger, start?: number): void {
    if (!recording || !RECOVERY_TRIGGERS.includes(trigger)) return;
    const started = start ?? this.now();
    if (!Number.isSafeInteger(started) || started < 0) return;
    this.cancel();
    this.pending = { trigger, started, timings: [] };
    active.add(this);
    this.deadline = setTimeout(() => this.fail(this.pending?.reason ?? RecoveryFailure.Timeout),
      Math.max(0, WINDOW_MS - Math.max(0, this.now() - started)));
  }

  success(channel: string, replaced: boolean): void {
    if (channel === TransportType.LAN || channel === TransportType.RELAY) {
      this.mark(RecoveryStage.Authenticated);
      this.finish(channel, replaced === true);
    }
  }

  // The page knows when data is visible and its send target is verified. A generic RPC reply proves neither.
  mark(stage: RecoveryStage): void {
    const started = this.pending?.started ?? this.businessStart;
    if (!recording || started === undefined || !STAGES.includes(stage)) return;
    const elapsedMs = this.now() - started;
    const timings = this.pending?.timings ?? this.samples[this.samples.length - 1]?.timings;
    if (!timings || !Number.isSafeInteger(elapsedMs) || elapsedMs < 0 || elapsedMs >= WINDOW_MS ||
      timings.some(item => item.stage === stage)) return;
    timings.push({ stage, elapsedMs });
    if (!this.pending) this.changed();
  }

  fail(reason: RecoveryFailure): void {
    this.finish(undefined, undefined, FAILURES.includes(reason) ? reason : RecoveryFailure.Other);
  }

  // A transient problem is not a failed round unless recovery also misses its deadline.
  retry(reason: RecoveryFailure): void {
    if (this.pending && FAILURES.includes(reason)) {
      this.pending.reason = reason;
    }
  }

  cancel(): void {
    clearTimeout(this.deadline);
    this.businessStart = undefined;
    this.finish();
    this.release();
  }

  private finish(channel?: TransportType, replaced?: boolean, failure?: RecoveryFailure): void {
    const pending = this.pending;
    if (!recording || !pending) {
      return;
    }
    this.pending = undefined;
    clearTimeout(this.deadline);
    const elapsed = Math.max(0, this.now() - pending.started);
    if (elapsed >= WINDOW_MS) {
      channel = undefined;
      replaced = undefined;
      failure = pending.reason ?? RecoveryFailure.Timeout;
    }
    const sample: RecoverySample = {
      trigger: pending.trigger, elapsedMs: Math.min(WINDOW_MS, elapsed),
      channel, replaced, failure, timings: pending.timings
    };
    if (this.samples.length === HISTORY) {
      this.samples.shift();
    }
    this.samples.push(sample);
    if (channel) {
      this.businessStart = pending.started;
      this.deadline = setTimeout(() => {
        this.businessStart = undefined;
        this.release();
      }, WINDOW_MS - elapsed);
    }
    this.release();
    this.changed();
  }

  businessReply(): void {
    if (recording && this.businessStart !== undefined && this.samples[this.samples.length - 1].businessMs === undefined) {
      const elapsed = this.now() - this.businessStart;
      if (elapsed >= 0 && elapsed <= WINDOW_MS) {
        this.samples[this.samples.length - 1].businessMs = elapsed;
        this.changed();
      }
    }
  }

  sent(operation: string): void {
    if (!recording || typeof operation !== 'string' || !operation || operation.length > 128) {
      return;
    }
    const now = this.now();
    const repeated = (this.sends.get(operation) ?? 0) > now;
    this.sends.delete(operation);
    this.sends.set(operation, now + SEND_TTL_MS);
    this.prune(now);
    if (repeated) {
      this.duplicates++;
      this.changed();
    }
  }

  private prune(now: number): void {
    clearTimeout(this.expiry);
    let first = 0;
    this.sends.forEach((until, key) => {
      if (until <= now || this.sends.size > SEND_LIMIT) {
        this.sends.delete(key);
      } else if (!first) {
        first = until;
      }
    });
    if (first) {
      active.add(this);
      this.expiry = setTimeout(() => this.prune(this.now()), first - now);
    } else {
      this.release();
    }
  }

  private release(): void {
    if (!this.pending && this.businessStart === undefined && !this.sends.size) {
      active.delete(this);
    }
  }

  summary(trigger?: RecoveryTrigger, replaced?: boolean): RecoverySummary {
    const group = this.samples.filter(item => (trigger === undefined || trigger === item.trigger) &&
      (replaced === undefined || replaced === item.replaced));
    const times = group.filter(item => !!item.channel).map(item => item.elapsedMs).sort((a, b) => a - b);
    const failures = group.filter(item => !!item.failure).length;
    const completed = times.length + failures;
    const last = group[group.length - 1];
    const latest: RecoverySample | undefined = last ? {
      trigger: last.trigger, elapsedMs: last.elapsedMs, channel: last.channel, replaced: last.replaced,
      failure: last.failure, businessMs: last.businessMs,
      timings: last.timings.map((item): RecoveryTiming => ({ stage: item.stage, elapsedMs: item.elapsedMs }))
    } : undefined;
    return {
      reused: group.filter(item => item.replaced === false).length,
      reconnected: group.filter(item => item.replaced === true && item.trigger !== RecoveryTrigger.ColdStart).length,
      count: group.length, canceled: group.length - completed, duplicates: this.duplicates, latest,
      p50: times[Math.ceil(0.50 * times.length) - 1], p95: times[Math.ceil(0.95 * times.length) - 1],
      failureRate: completed ? failures / completed : undefined
    };
  }
}

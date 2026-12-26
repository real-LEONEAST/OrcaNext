import { TransportType } from '../transport/Transport';

const WINDOW_MS = 30000;
const HISTORY = 100;
const SEND_TTL_MS = 60000;
const SEND_LIMIT = 256;

export enum RecoveryTrigger {
  Foreground = '回到前台',
  Network = '默认网络变化',
  WifiToCell = '无线局域网转蜂窝',
  CellToWifi = '蜂窝转无线局域网',
  Available = '网络恢复'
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

export const RECOVERY_TRIGGERS = [RecoveryTrigger.Foreground, RecoveryTrigger.Network, RecoveryTrigger.WifiToCell,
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
  trigger: RecoveryTrigger;
  started: number;
  reason?: RecoveryFailure;
}

export interface RecoverySample {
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
  latest?: RecoverySample;
  p50?: number;
  p95?: number;
  failureRate?: number;
}

let recording = false;
// Only retain collectors while a deadline or temporary deduplication entry exists.
const active = new Set<RecoveryMetrics>();

export function setRecoveryRecording(enabled: boolean): void {
  recording = enabled;
  if (!enabled) {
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

  begin(trigger: RecoveryTrigger, started: number = this.now()): void {
    if (!recording || !RECOVERY_TRIGGERS.includes(trigger) || !Number.isSafeInteger(started) || started < 0) {
      return;
    }
    this.cancel();
    this.pending = { trigger, started };
    active.add(this);
    this.deadline = setTimeout(() => this.fail(this.pending?.reason ?? RecoveryFailure.Timeout),
      Math.max(0, WINDOW_MS - Math.max(0, this.now() - started)));
  }

  success(channel: string, replaced: boolean): void {
    if (channel === TransportType.LAN || channel === TransportType.RELAY) {
      this.finish(channel, replaced === true);
    }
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
      channel, replaced, failure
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
    if (recording && this.businessStart !== undefined) {
      const elapsed = this.now() - this.businessStart;
      this.businessStart = undefined;
      clearTimeout(this.deadline);
      this.release();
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
      failure: last.failure, businessMs: last.businessMs
    } : undefined;
    return {
      count: group.length, canceled: group.length - completed, duplicates: this.duplicates, latest,
      p50: times[Math.ceil(0.50 * times.length) - 1], p95: times[Math.ceil(0.95 * times.length) - 1],
      failureRate: completed ? failures / completed : undefined
    };
  }
}

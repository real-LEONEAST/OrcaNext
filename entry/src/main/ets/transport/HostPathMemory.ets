import type { NetworkClass } from './Transport';

const MINUTE = 60000;
const SUCCESS_TTL = 24 * 60 * MINUTE;
const CLASSES: NetworkClass[] = ['wifi', 'cellular', 'ethernet', 'unknown'];

export type HostPath = 'direct' | 'relay';

export interface PathScope {
  hostId: string;
  endpointVersion: string;
  networkClass: NetworkClass;
}

export interface HostPathRecord extends PathScope {
  path: HostPath;
  at: number;
}

export interface PathOrder {
  first: HostPath;
  delayMs: number;
}

function sameScope(a: PathScope, b: PathScope): boolean {
  return a.hostId === b.hostId && a.endpointVersion === b.endpointVersion && a.networkClass === b.networkClass;
}

function record(scope: PathScope, path: HostPath, at: number): HostPathRecord {
  return { hostId: scope.hostId, endpointVersion: scope.endpointVersion, networkClass: scope.networkClass, path, at };
}

// A hint can change only the head start. No failure or network identifier is written to disk.
export class HostPathMemory {
  private successes: HostPathRecord[] = [];
  private failures: HostPathRecord[] = [];
  private readonly now: () => number;
  private readonly changed: () => void;

  constructor(saved: HostPathRecord[] = [], changed: () => void = () => {}, now: () => number = () => Date.now()) {
    this.now = now;
    this.changed = changed;
    if (Array.isArray(saved)) {
      saved.forEach(item => {
        if (item && typeof item.hostId === 'string' && !!item.hostId && typeof item.endpointVersion === 'string' &&
          !!item.endpointVersion && CLASSES.includes(item.networkClass) && (item.path === 'direct' || item.path === 'relay') &&
          Number.isSafeInteger(item.at) && item.at >= 0 && item.at % MINUTE === 0) {
          this.successes.push(record(item, item.path, item.at));
        }
      });
    }
    this.prune();
  }

  private prune(): void {
    const now = this.now();
    this.successes = this.successes.filter(item => item.at <= now && now - item.at < SUCCESS_TTL);
    this.failures = this.failures.filter(item => item.at <= now && now - item.at < MINUTE);
  }

  snapshot(): HostPathRecord[] {
    this.prune();
    return this.successes.map(item => record(item, item.path, item.at));
  }

  order(scope: PathScope): PathOrder {
    this.prune();
    const last = this.successes.find(item => sameScope(item, scope))?.path;
    const failed = this.failures.filter(item => sameScope(item, scope));
    const directFailed = failed.some(item => item.path === 'direct');
    const relayFailed = failed.some(item => item.path === 'relay');
    if (!relayFailed && (directFailed || last === 'relay')) {
      return { first: 'relay', delayMs: 200 };
    }
    return { first: 'direct', delayMs: last === 'direct' && !directFailed ? 400 : 200 };
  }

  remember(scope: PathScope, path: HostPath, success: boolean): void {
    if (!CLASSES.includes(scope.networkClass) || (path !== 'direct' && path !== 'relay')) return;
    this.prune();
    this.failures = this.failures.filter(item => !sameScope(item, scope) || item.path !== path);
    if (!success) {
      this.failures.push(record(scope, path, this.now()));
      return;
    }
    const at = Math.floor(this.now() / MINUTE) * MINUTE;
    if (this.successes.some(item => sameScope(item, scope) && item.path === path && item.at === at)) return;
    this.successes = this.successes.filter(item => !sameScope(item, scope));
    this.successes.push(record(scope, path, at));
    this.changed();
  }

  clear(hostId?: string): void {
    const before = this.successes.length;
    this.successes = this.successes.filter(item => hostId !== undefined && item.hostId !== hostId);
    this.failures = this.failures.filter(item => hostId !== undefined && item.hostId !== hostId);
    if (before !== this.successes.length) this.changed();
  }
}

import { connection } from '@kit.NetworkKit';
import type { NetworkClass } from './Transport';
import { RecoveryTrigger, recoveryClock } from '../session/RecoveryMetrics';

const SETTLE_MS = 150;
const QUERY_LIMIT_MS = 1000;

export interface DefaultNetwork {
  id: number;
  bearers: number[];
}

export interface NetworkSource {
  read: () => Promise<DefaultNetwork>;
  watch: (signal: (lost?: number) => void, failed: () => void) => () => void;
}

class SystemNetwork implements NetworkSource {
  async read(): Promise<DefaultNetwork> {
    try {
      const handle = await connection.getDefaultNet();
      if (handle.netId === 0) {
        return { id: 0, bearers: [] };
      }
      const capabilities = await connection.getNetCapabilities(handle);
      return { id: handle.netId, bearers: capabilities.bearerTypes };
    } catch {
      throw new Error('Default network unavailable');
    }
  }

  watch(signal: (lost?: number) => void, failed: () => void): () => void {
    const listener = connection.createNetConnection();
    listener.register(error => {
      if (error?.code) {
        failed();
      }
    });
    const stop = (): void => {
      try {
        listener.unregister(() => {});
      } catch {
        // The platform may already have disposed a failed registration.
      }
    };
    try {
      listener.on('netAvailable', () => signal());
      listener.on('netCapabilitiesChange', () => signal());
      listener.on('netLost', handle => signal(handle.netId));
      listener.on('netUnavailable', () => signal());
    } catch {
      stop();
      throw new Error('Network listener unavailable');
    }
    return stop;
  }
}

export type NetworkChange = (available: boolean, trigger?: RecoveryTrigger, started?: number) => void;

function direction(before: DefaultNetwork, after: DefaultNetwork): RecoveryTrigger {
  if (!before.id) {
    return RecoveryTrigger.Available;
  }
  const wifi = connection.NetBearType.BEARER_WIFI;
  const cell = connection.NetBearType.BEARER_CELLULAR;
  if (before.bearers.includes(wifi) && !after.bearers.includes(wifi) && after.bearers.includes(cell)) {
    return RecoveryTrigger.WifiToCell;
  }
  if (before.bearers.includes(cell) && !after.bearers.includes(cell) && after.bearers.includes(wifi)) {
    return RecoveryTrigger.CellToWifi;
  }
  return RecoveryTrigger.Network;
}

function sameNetwork(a: DefaultNetwork, b: DefaultNetwork): boolean {
  return a.id === b.id && a.bearers.length === b.bearers.length && a.bearers.every(type => b.bearers.includes(type));
}

// Event payloads are hints. Only the newest default-network query may update the baseline.
// Network handles and bearer sets never leave this monitor.
export class DefaultNetworkMonitor {
  private readonly source: NetworkSource;
  private readonly now: () => number;
  private notify?: NetworkChange;
  private unregister?: () => void;
  private generation = 0;
  private baseline?: DefaultNetwork;
  private pending?: DefaultNetwork;
  private started?: number;
  private timer = -1;
  private queryTimer = -1;
  private querying?: Promise<void>;
  private complete?: () => void;

  constructor(source: NetworkSource = new SystemNetwork(), now: () => number = recoveryClock) {
    this.source = source;
    this.now = now;
  }

  get available(): boolean {
    return this.baseline?.id !== 0;
  }

  get networkClass(): NetworkClass {
    const types = this.baseline?.bearers;
    if (!this.available || !types) return 'unknown';
    if (types.includes(connection.NetBearType.BEARER_WIFI)) return 'wifi';
    if (types.includes(connection.NetBearType.BEARER_CELLULAR)) return 'cellular';
    if (types.includes(connection.NetBearType.BEARER_ETHERNET)) return 'ethernet';
    return 'unknown';
  }

  get reading(): Promise<void> | undefined {
    return this.querying;
  }

  start(notify: NetworkChange): void {
    if (this.notify) {
      return;
    }
    this.notify = notify;
    try {
      const stop = this.source.watch(lost => this.refresh(lost), () => this.fallback());
      if (!this.notify) {
        stop();
        return;
      }
      this.unregister = stop;
      this.refresh();
    } catch {
      this.fallback();
    }
  }

  stop(): void {
    this.notify = undefined;
    this.generation++;
    this.baseline = undefined;
    this.pending = undefined;
    this.started = undefined;
    clearTimeout(this.timer);
    this.finishQuery();
    this.unregister?.();
    this.unregister = undefined;
  }

  private fallback(): void {
    const notify = this.notify;
    const paused = !this.available;
    this.stop();
    if (paused) {
      notify?.(true, RecoveryTrigger.Available);
    }
  }

  private finishQuery(): void {
    clearTimeout(this.queryTimer);
    this.complete?.();
    this.querying = undefined;
    this.complete = undefined;
  }

  private refresh(lost?: number): void {
    if (!this.notify || (lost !== undefined && (this.pending ?? this.baseline)?.id !== lost && this.baseline)) {
      return;
    }
    const version = ++this.generation;
    clearTimeout(this.timer);
    // Wait for the latest snapshot across a burst, with a bounded fallback if the service stops answering.
    if (!this.querying) {
      this.querying = new Promise<void>(resolve => {
        this.complete = resolve;
      });
      this.queryTimer = setTimeout(() => this.fallback(), QUERY_LIMIT_MS);
    }
    if (this.started === undefined) {
      this.started = this.now();
    }
    this.source.read().then(snapshot => {
      if (version !== this.generation) {
        return;
      }
      this.finishQuery();
      const old = this.baseline;
      if (!old || sameNetwork(old, snapshot) || snapshot.id === 0) {
        this.pending = undefined;
        this.started = undefined;
        this.baseline = snapshot;
        if (!snapshot.id && old?.id !== 0) {
          this.notify?.(false);
        }
        return;
      }
      this.pending = snapshot;
      this.timer = setTimeout(() => this.flush(), SETTLE_MS);
    }).catch(() => {
      if (version === this.generation) {
        this.fallback();
      }
    });
  }

  // Commit a settled snapshot before foreground probes so a background change is handled just once.
  flush(): void {
    if (this.querying) {
      return;
    }
    clearTimeout(this.timer);
    const before = this.baseline;
    const after = this.pending;
    if (before && after) {
      const started = this.started;
      this.pending = undefined;
      this.started = undefined;
      this.baseline = after;
      this.notify?.(true, direction(before, after), started);
    }
  }
}

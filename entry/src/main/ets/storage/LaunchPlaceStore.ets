import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import type { OrcaClientService } from '../app/OrcaClientService';
import {
  canRestore, decodeLaunchPlace, launchRecord, LaunchPlace, LaunchRoute, sameLaunchRoute, localLaunchPreview, VerifiedLaunch, verifyLaunch
} from '../ui/models/LaunchPlace';
import type { CachedChatTail } from './ChatTailCache';
import { snapshots } from './EncryptedSnapshotCache';

const KEY = 'orca:launchPlace:v1';
const DECISION_MS = 1000;
const STABLE_MS = 5000;

// One instance per ability, including across window or Index recreation.
export class LaunchPlaceStore {
  private readonly opening: Promise<preferences.Preferences | undefined>;
  private readonly initial: Promise<LaunchPlace | undefined>;
  private pending: Promise<void> = Promise.resolve();
  private last?: LaunchPlace;
  private started = false;
  private settled = false;
  private counting = false;
  private deadlineTimer = -1;
  private stableTimer = -1;
  private readonly removed = new Set<string>();

  constructor(context: common.UIAbilityContext) {
    snapshots.bind(context.cacheDir);
    this.opening = this.open(context);
    this.initial = this.read();
  }

  private async open(context: common.UIAbilityContext): Promise<preferences.Preferences | undefined> {
    try {
      return await preferences.getPreferences(context, 'orca-launch-place');
    } catch {
      return undefined;
    }
  }

  private async read(): Promise<LaunchPlace | undefined> {
    try {
      const prefs = await this.opening;
      const raw = await prefs?.get(KEY, '');
      return typeof raw === 'string' ? decodeLaunchPlace(raw) : undefined;
    } catch {
      return undefined;
    }
  }

  get decided(): boolean {
    return this.settled;
  }

  // Sticky, even after Index consumes a Want or closes the sheet it opened.
  cancel(): void {
    this.settled = true;
    clearTimeout(this.deadlineTimer);
    // A later intent can arrive while put/flush is still in flight. Queue its safe root after
    // the counter so an interrupted decision cannot count as an unstable page visit.
    if (this.counting) {
      this.counting = false;
      this.remember({ tab: 'feed', kind: 'tab' });
    }
  }

  private enqueue(value: string, removeOnlyHost?: string): Promise<void> {
    const write = this.pending.then(async () => {
      const prefs = await this.opening;
      if (!prefs) {
        throw new Error('Launch preferences unavailable');
      }
      if (removeOnlyHost && (await this.read())?.hostId !== removeOnlyHost) {
        return;
      }
      await prefs.put(KEY, value);
      await prefs.flush();
    });
    this.pending = write.catch(() => {});
    return write;
  }

  removeHost(id: string): void {
    this.removed.add(id);
    // EntryAbility already reports removed profiles here, including removal from outside HomePage.
    snapshots.removeHost(id).catch(() => {});
    if (this.last?.hostId === id) {
      clearTimeout(this.stableTimer);
      this.last = undefined;
    }
    this.enqueue('', id);
  }

  remember(route: LaunchRoute, force: boolean = false): void {
    if (!this.settled || (route.hostId && this.removed.has(route.hostId))) {
      return;
    }
    const next = launchRecord(route, Date.now(), 0);
    if (!next || (!force && this.last && sameLaunchRoute(this.last, next))) {
      return;
    }
    clearTimeout(this.stableTimer);
    this.last = next;
    this.enqueue(JSON.stringify(next)).catch(() => {
      if (this.last === next) {
        this.last = undefined;
      }
    });
  }

  background(): void {
    this.cancel();
    if (this.last) {
      this.remember(this.last, true);
    }
  }

  dispose(): void {
    this.cancel();
    clearTimeout(this.stableTimer);
  }

  // A navigation timeout settles restore(), not a preview already shown by the caller.
  async preview(client: OrcaClientService, allowed: () => boolean): Promise<CachedChatTail | undefined> {
    const saved = await this.initial;
    if (!saved || !saved.hostId) return undefined;
    const current = (): boolean => !this.settled && allowed() && !this.removed.has(saved.hostId!);
    return localLaunchPreview(saved, client, current);
  }

  // The read starts in onCreate. The budget starts only at the first interactive foreground.
  async restore(client: OrcaClientService, allowed: () => boolean, uptime: () => number,
    apply: (place: LaunchPlace, target: VerifiedLaunch) => void): Promise<void> {
    if (this.started || this.settled || !allowed()) {
      return;
    }
    this.started = true;
    const deadline = uptime() + DECISION_MS;
    const active = (): boolean => !this.settled && allowed() && uptime() < deadline;
    const fallback = (): void => {
      if (!this.settled) {
        // Only navigation expires. Keep the previous location until the UI reports its next route.
        this.cancel();
      }
    };
    this.deadlineTimer = setTimeout(fallback, DECISION_MS);
    try {
      const saved = await this.initial;
      if (!active()) return;
      if (!saved || !canRestore(saved, Date.now())) {
        // Forget invalid, expired and repeatedly interrupted routes, independently of network timeouts.
        this.cancel();
        this.remember({ tab: 'feed', kind: 'tab' });
        return;
      }
      if (saved.kind === 'tab' && saved.tab === 'feed') return;
      const current = (): boolean => active() && !this.removed.has(saved.hostId ?? '');
      const target = await verifyLaunch(saved, client, current);
      if (!target || !target.current()) {
        return;
      }
      const attempt = launchRecord(saved, saved.leftAt, saved.attempts + 1)!;
      this.counting = true;
      await this.enqueue(JSON.stringify(attempt));
      if (!target.current()) {
        return;
      }
      this.counting = false;
      this.cancel();
      this.last = attempt;
      this.stableTimer = setTimeout(() => {
        if (this.last === attempt) {
          this.remember(attempt, true);
        }
      }, STABLE_MS);
      apply(saved, target);
    } catch {
      // An unreadable preference, failed attempt flush or unavailable RPC leaves the original home intact.
    } finally {
      fallback();
    }
  }
}

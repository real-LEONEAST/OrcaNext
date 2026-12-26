import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export type HomePinKind = 'bot' | 'group' | 'folder';
export const PINNED_SECTION = 'pinned';
const STORAGE_KEY = 'orca:homeBotPins:v1';

export interface HomePinState {
  keys: string[];
  folded: string[];
}

export function homePinKey(hostId: string, kind: HomePinKind, id: string): string {
  return JSON.stringify([hostId, kind, id]);
}

// A missing key follows the desktop. Explicitly opening a desktop-folded folder
// needs its own marker, even if the desktop changes its default again later.
export function homeFolded(state: HomePinState, key: string, desktop: boolean = false): boolean {
  return state.folded.includes(key) || (desktop && !state.folded.includes('open:' + key));
}

function strings(values: string[]): string[] {
  return Array.isArray(values) ? Array.from(new Set(values.filter(value => typeof value === 'string' && !!value))) : [];
}

function decode(raw: string): HomePinState {
  if (raw) {
    try {
      const saved = JSON.parse(raw) as HomePinState;
      return { keys: strings(saved.keys), folded: strings(saved.folded) };
    } catch {
      // Ignore a malformed local value. A failed Preferences read is handled separately.
    }
  }
  return { keys: [], folded: [] };
}

type PinListener = (state: HomePinState) => void;

export class HomeBotPins {
  private readonly listeners = new Set<PinListener>();
  private state: HomePinState = { keys: [], folded: [] };
  private opening?: Promise<preferences.Preferences>;
  private pending: Promise<void> = Promise.resolve();

  private async read(context: common.UIAbilityContext): Promise<preferences.Preferences> {
    try {
      const prefs = await preferences.getPreferences(context, 'orca-home');
      const raw = await prefs.get(STORAGE_KEY, '');
      this.state = decode(typeof raw === 'string' ? raw : '');
      this.listeners.forEach(listener => listener(this.state));
      return prefs;
    } catch (error) {
      this.opening = undefined;
      throw error as Error;
    }
  }

  async load(context: common.UIAbilityContext): Promise<HomePinState> {
    if (!this.opening) {
      this.opening = this.read(context);
    }
    await this.opening;
    return this.state;
  }

  observe(listener: PinListener): () => void {
    this.listeners.add(listener);
    listener(this.state);
    return () => { this.listeners.delete(listener); };
  }

  setPinned(key: string, pinned: boolean): Promise<void> {
    return this.edit(state => {
      const keys = state.keys.filter(item => item !== key);
      if (pinned) {
        keys.unshift(key);
      }
      return { keys, folded: state.folded };
    });
  }

  setFolded(key: string, folded: boolean): Promise<void> {
    return this.edit(state => {
      const next = state.folded.filter(item => item !== key && item !== 'open:' + key);
      if (folded || key !== PINNED_SECTION) {
        next.push(folded ? key : 'open:' + key);
      }
      return { keys: state.keys, folded: next };
    });
  }

  private edit(change: (state: HomePinState) => HomePinState): Promise<void> {
    const write = this.pending.then(async () => {
      const prefs = await this.opening;
      if (!prefs) {
        throw new Error('Home preferences unavailable');
      }
      // Always edit the whole stored state. A disconnected host may have no visible rows.
      const next = change(this.state);
      await prefs.put(STORAGE_KEY, JSON.stringify(next));
      await prefs.flush();
      this.state = next;
      this.listeners.forEach(listener => listener(next));
    });
    this.pending = write.catch(() => {});
    return write;
  }
}

// Feed, Bots and group rooms share a single read and write queue.
export const homeBotPins = new HomeBotPins();

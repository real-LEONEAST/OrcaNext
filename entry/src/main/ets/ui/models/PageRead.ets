import { hilog } from '@kit.PerformanceAnalysisKit';

export type ReadPhase = 'idle' | 'loading' | 'slow' | 'ready' | 'failed';
type ReadOperation = 'worktree.list' | 'repo.list' | 'bots.list' | 'bots.chats';

export const LOADING_DELAY_MS = 300;
export const LOADING_FADE_MS = 150;

export class DelayedReveal {
  private timer: number = -1;
  private generation: number = 0;
  private shown: boolean = false;
  private active: boolean = false;

  get isVisible(): boolean {
    return this.shown;
  }

  start(delayMs: number, onReveal: () => void): void {
    this.cancel();
    this.active = true;
    const generation = this.generation;
    const wait = Number.isFinite(delayMs) && delayMs > 0 ? delayMs : 0;
    if (wait === 0) {
      this.shown = true;
      onReveal();
      return;
    }
    this.shown = false;
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (this.active && this.generation === generation) {
        this.shown = true;
        onReveal();
      }
    }, wait);
  }

  cancel(): void {
    this.generation++;
    this.active = false;
    this.shown = false;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}

export class ReadState {
  phase: ReadPhase = 'idle';
  problem: string = '';

  constructor(phase: ReadPhase = 'idle', problem: string = '') {
    this.phase = phase;
    this.problem = problem;
  }
}

let lastPage = 0;

export function nextReadPage(): number {
  return ++lastPage;
}

export class PageRead {
  private generation = 0;
  private timer = -1;
  private attemptedEpoch = 0;

  cancel(): void {
    this.generation++;
    this.attemptedEpoch = 0;
    clearTimeout(this.timer);
  }

  async ensure<T>(page: number, operation: ReadOperation, epoch: number, all: boolean, force: boolean,
    fetch: () => Promise<T>, apply: (reply: T) => void, state: (state: ReadState) => void,
    message: (error: Error) => string): Promise<void> {
    if (!force && this.attemptedEpoch === epoch) {
      return;
    }
    this.cancel();
    this.attemptedEpoch = epoch;
    const generation = this.generation;
    const start = Date.now();
    const log = (event: string): void => {
      hilog.debug(0x0000, 'OrcaCatalog', 'page=%{public}d all=%{public}d epoch=%{public}d %{public}s %{public}s ms=%{public}d',
        page, all ? 1 : 0, epoch, operation, event, Date.now() - start);
    };
    log('start');
    state(new ReadState('loading'));
    this.timer = setTimeout(() => {
      if (generation === this.generation) {
        state(new ReadState('slow'));
        log('ui-slow');
      }
    }, 4000);
    try {
      const value = await fetch();
      log('finish');
      if (generation === this.generation) {
        apply(value);
        if (generation === this.generation) {
          state(new ReadState('ready'));
          log('ui-ready');
        }
      }
    } catch (error) {
      log('failure');
      if (generation === this.generation) {
        state(new ReadState('failed', message(error as Error)));
        log('ui-failed');
      }
    } finally {
      if (generation === this.generation) {
        clearTimeout(this.timer);
      }
    }
  }
}

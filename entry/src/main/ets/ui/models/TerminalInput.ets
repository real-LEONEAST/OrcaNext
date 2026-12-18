export enum InputPause {
  None,
  Rejected,
  Unconfirmed,
  Overflow
}

// Each admission belongs to one uninterrupted run. Invalidate queued work even if
// the user resumes before the promise chain has finished unwinding.
export class TerminalInputQueue {
  private tail: Promise<void> = Promise.resolve();
  private revision = 0;
  private units = 0;
  private paused = false;
  private readonly onPause: (reason: InputPause) => void;

  constructor(onPause: (reason: InputPause) => void) {
    this.onPause = onPause;
  }

  private pause(reason: InputPause): void {
    this.revision++;
    this.units = 0;
    this.paused = true;
    this.onPause(reason);
  }

  disconnect(): void {
    if (this.units > 0) {
      this.pause(InputPause.Unconfirmed);
    }
    this.tail = Promise.resolve();
  }

  resume(): void {
    this.paused = false;
  }

  enqueue(units: number, send: () => Promise<boolean | undefined>, accepted: () => void): Promise<void> {
    if (this.paused || units < 1) {
      return this.tail;
    }
    if (units + this.units > 65536) {
      this.pause(InputPause.Overflow);
      return this.tail;
    }
    const revision = this.revision;
    this.units += units;
    this.tail = this.tail.then(async () => {
      if (revision !== this.revision) {
        return;
      }
      try {
        const receipt = await send();
        if (revision !== this.revision) {
          return;
        }
        if (receipt !== true) {
          this.pause(receipt === false ? InputPause.Rejected : InputPause.Unconfirmed);
          return;
        }
        this.units -= units;
        accepted();
      } catch (_) {
        if (revision === this.revision) {
          this.pause(InputPause.Unconfirmed);
        }
      }
    });
    return this.tail;
  }
}

// Keep a deletable character in an otherwise empty native field so a software
// Backspace produces a change. Rotating the seed clears committed text without
// timers or a second insertion callback. Neither seed is sent to the PTY.
const FIRST_SEED = '\u200b';
const SECOND_SEED = '\u2060';

export class TerminalComposition {
  seed = FIRST_SEED;
  composing = false;
  private previous = '';
  private submitHeld = false;

  // Some IMEs dispatch submit in the same turn as candidate confirmation.
  private holdSubmit(): void {
    if (!this.submitHeld) {
      this.submitHeld = true;
      setTimeout(() => this.submitHeld = false, 0);
    }
  }

  submit(): string {
    if (this.composing || this.submitHeld) {
      return '';
    }
    this.holdSubmit();
    return '\r';
  }

  change(value: string, preview: string): string {
    const wasComposing = this.composing;
    this.composing = preview.length > 0;
    if (this.composing) {
      return '';
    }
    if (wasComposing) {
      this.holdSubmit();
    }
    if (value === this.seed) {
      this.previous = '';
      return '';
    }
    const other = this.seed === FIRST_SEED ? SECOND_SEED : FIRST_SEED;
    const stale = value.includes(other) && !value.includes(this.seed);
    const data = value.replace(FIRST_SEED, '').replace(SECOND_SEED, '');
    if (stale) {
      // A second edit can arrive before ArkUI applies the new seed.
      const previous = this.previous;
      if (!previous || data === previous) {
        return '';
      }
      this.previous = data;
      if (data.startsWith(previous)) {
        return data.substring(previous.length);
      }
      if (data.endsWith(previous)) {
        return data.substring(0, data.length - previous.length);
      }
      return previous.startsWith(data) ? '\x7f' : '';
    }
    if (data && !value.includes(this.seed) && data === this.previous && !wasComposing) {
      return '';
    }
    this.previous = data;
    this.seed = other;
    return data || (wasComposing ? '' : '\x7f');
  }
}

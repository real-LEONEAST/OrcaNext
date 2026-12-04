enum EscapeState {
  Plain, Start, Csi, ControlString, ControlStringEnd, Intermediate
}

const LINE_WIDTH_LIMIT = 4096;

export class TerminalBuffer {
  private readonly history: string[] = [];
  private partial = '';
  private start = 0;
  private escape = EscapeState.Plain;
  private carriageReturn = false;
  private readonly capacity: number;

  constructor(capacity: number = 1500) {
    this.capacity = Math.max(1, capacity);
  }

  get firstLine(): number {
    return this.start;
  }

  replace(lines: string[]): void {
    this.start += this.history.length + (this.partial ? 1 : 0);
    this.history.length = 0;
    this.partial = '';
    this.escape = EscapeState.Plain;
    this.carriageReturn = false;
    this.append(lines.slice(-this.capacity).join('\n'));
  }

  append(chunk: string): void {
    for (let index = 0; index < chunk.length; index++) {
      const char = chunk.charAt(index);
      const code = chunk.charCodeAt(index);
      if (this.consumeEscape(code)) {
        continue;
      }
      if (char === '\n') {
        this.history.push(this.partial);
        this.partial = '';
        this.carriageReturn = false;
        // Trim while consuming the chunk so bursts cannot build up an unbounded buffer.
        if (this.history.length >= this.capacity * 2) {
          this.trim();
        }
      } else if (char === '\r') {
        this.carriageReturn = true;
      } else if (char === '\b') {
        this.partial = this.partial.slice(0, -1);
      } else if (code >= 32 || char === '\t') {
        if (this.carriageReturn) {
          this.partial = '';
          this.carriageReturn = false;
        }
        if (this.partial.length < LINE_WIDTH_LIMIT) {
          this.partial += char;
        }
      }
    }
    this.trim();
  }

  lines(): string[] {
    // A trailing line feed ends the preceding row without creating a visible blank row.
    return this.partial.length ? [...this.history, this.partial] : this.history.slice();
  }

  private trim(): void {
    const overflow = this.history.length - this.capacity + (this.partial.length ? 1 : 0);
    if (overflow > 0) {
      this.history.splice(0, overflow);
      this.start += overflow;
    }
  }

  private consumeEscape(code: number): boolean {
    switch (this.escape) {
      case EscapeState.Start:
        if (code === 91) {
          this.escape = EscapeState.Csi;
        } else if (code === 93 || code === 80 || code === 88 || code === 94 || code === 95) {
          this.escape = EscapeState.ControlString;
        } else {
          this.escape = code >= 32 && code <= 47 ? EscapeState.Intermediate : EscapeState.Plain;
        }
        return true;
      case EscapeState.Csi:
        if (code >= 64 && code <= 126) {
          this.escape = EscapeState.Plain;
        }
        return true;
      case EscapeState.Intermediate:
        if (code >= 48 && code <= 126) {
          this.escape = EscapeState.Plain;
        }
        return true;
      case EscapeState.ControlString:
      case EscapeState.ControlStringEnd:
        if (code === 7 || code === 156 || (this.escape === EscapeState.ControlStringEnd && code === 92)) {
          this.escape = EscapeState.Plain;
        } else {
          this.escape = code === 27 ? EscapeState.ControlStringEnd : EscapeState.ControlString;
        }
        return true;
      default:
        if (code === 27) {
          this.escape = EscapeState.Start;
        } else if (code === 155) {
          this.escape = EscapeState.Csi;
        } else if (code === 157) {
          this.escape = EscapeState.ControlString;
        }
        return this.escape !== EscapeState.Plain || (code >= 127 && code <= 159);
    }
  }
}

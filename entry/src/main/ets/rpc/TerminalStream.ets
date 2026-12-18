import { concatBytes, readUtf8 } from '../protocol/Bytes';

export const BINARY_TERMINAL = 'terminal.binary-stream.v1';
export const TERMINAL_CREATE_REPLAY = 'terminal.create-idempotency.v2';

export interface TerminalClient {
  id: string;
  type: string;
}

export interface TerminalViewport {
  cols: number;
  rows: number;
}

export interface TerminalStreamEvent {
  type: string;
  streamId?: number | null;
  streamToken?: string;
  cols?: number;
  rows?: number;
  serialized?: string;
  lines?: string[];
  chunk?: string;
  truncated?: boolean;
}

interface SnapshotMeta extends TerminalViewport {
  truncatedByByteBudget?: boolean;
}

export function terminalViewport(cols: number, rows: number): TerminalViewport {
  return {
    cols: Math.max(20, Math.min(1000, Math.round(cols))),
    rows: Math.max(8, Math.min(500, Math.round(rows)))
  };
}

export class TerminalStreamDecoder {
  private readonly streamId: number;
  private meta?: SnapshotMeta;
  private chunks: Uint8Array[] = [];
  private length = 0;

  constructor(streamId: number) {
    this.streamId = streamId;
  }

  accept(bytes: Uint8Array): TerminalStreamEvent | undefined {
    if (bytes.length < 16 || bytes[0] !== 0x74 || bytes[1] !== 1 ||
      new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint32(4, true) !== this.streamId) {
      return undefined;
    }
    const payload = bytes.subarray(16);
    switch (bytes[2]) {
      case 1: return { type: 'data', chunk: readUtf8(payload), streamId: this.streamId };
      case 2:
        if (payload.length > 65536) {
          throw new Error('Invalid terminal snapshot metadata');
        }
        this.meta = JSON.parse(readUtf8(payload)) as SnapshotMeta;
        this.length = 0;
        this.chunks = [];
        return undefined;
      case 3:
        if (!this.meta || (this.length += payload.length) > 2 * 1024 * 1024) {
          throw new Error('Invalid terminal snapshot');
        }
        // Snapshot boundaries can split a UTF-8 code point. Decode only after reassembly.
        if (payload.length) {
          this.chunks.push(payload.slice());
        }
        return undefined;
      case 4: {
        const meta = this.meta;
        if (!meta) {
          throw new Error('Missing terminal snapshot start');
        }
        const event: TerminalStreamEvent = { type: 'scrollback', streamId: this.streamId, cols: meta.cols,
          rows: meta.rows, serialized: readUtf8(concatBytes(this.chunks)), truncated: meta.truncatedByByteBudget };
        this.meta = undefined;
        this.chunks = [];
        this.length = 0;
        return event;
      }
      case 5: {
        const size = JSON.parse(readUtf8(payload)) as TerminalViewport;
        return { type: 'resized', cols: size.cols, rows: size.rows, streamId: this.streamId };
      }
      case 12: return undefined; // CWD metadata does not change the terminal contents.
      case 15: {
        const output = JSON.parse(readUtf8(payload)) as TerminalOutputSpan;
        return { type: 'data', chunk: output.data, streamId: this.streamId };
      }
      default: throw new Error('Unsupported terminal stream frame');
    }
  }
}

interface TerminalOutputSpan {
  data?: string;
}

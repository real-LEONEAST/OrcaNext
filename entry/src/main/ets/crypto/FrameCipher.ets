import nacl from './vendor/tweetnacl/nacl';
import { RandomSource } from './Random';
import { concatBytes, decodeCanonicalBase64, equalBytes, readUtf8, toBase64, utf8 } from '../protocol/Bytes';
import { SessionKeys } from './KeySchedule';

export const FRAME_TEXT = 0;
export const FRAME_BINARY = 1;
const NONCE_BYTES = 24;
const MAC_BYTES = 16;
const HEADER_BYTES = 42;
const UINT32_MAX = 0xffffffff;

class Counter {
  private high = 0;
  private low = 0;

  write(target: Uint8Array, offset: number): void {
    if (this.high > UINT32_MAX) {
      throw new Error('E2EE counter exhausted');
    }
    const view = new DataView(target.buffer, target.byteOffset, target.byteLength);
    view.setUint32(offset, this.high);
    view.setUint32(offset + 4, this.low);
  }

  advance(): void {
    if (this.low === UINT32_MAX) {
      this.high++;
      this.low = 0;
    } else {
      this.low++;
    }
  }
}

export abstract class FrameCipher {
  abstract seal(payload: Uint8Array, kind: number): Uint8Array;
  abstract open(frame: Uint8Array, kind: number): Uint8Array;
  abstract destroy(): void;

  sealText(text: string): string {
    return toBase64(this.seal(utf8(text), FRAME_TEXT));
  }

  openText(frame: string): string {
    return readUtf8(this.open(decodeCanonicalBase64(frame), FRAME_TEXT));
  }
}

export class V2Cipher extends FrameCipher {
  private readonly sent = new Counter();
  private readonly received = new Counter();
  private readonly outgoing: number;

  private readonly keys: SessionKeys;

  constructor(keys: SessionKeys, mobile: boolean = true) {
    super();
    this.keys = keys;
    this.outgoing = mobile ? 0 : 1;
  }

  seal(payload: Uint8Array, kind: number): Uint8Array {
    const nonce = this.nonce(this.outgoing, kind, this.sent);
    const body = concatBytes([this.header(this.outgoing, kind, this.sent), payload]);
    const box = nacl.secretbox(body, nonce, this.key(this.outgoing));
    this.sent.advance();
    return concatBytes([nonce, box]);
  }

  open(frame: Uint8Array, kind: number): Uint8Array {
    const direction = 1 - this.outgoing;
    const nonce = this.nonce(direction, kind, this.received);
    if (frame.length < NONCE_BYTES + MAC_BYTES + HEADER_BYTES ||
      !equalBytes(nonce, frame.subarray(0, NONCE_BYTES))) {
      throw new Error('Unexpected E2EE frame direction, kind or counter');
    }
    const body = nacl.secretbox.open(frame.subarray(NONCE_BYTES), nonce, this.key(direction));
    if (!body || !equalBytes(body.subarray(0, HEADER_BYTES), this.header(direction, kind, this.received))) {
      throw new Error('Invalid E2EE authentication or header');
    }
    this.received.advance();
    return body.subarray(HEADER_BYTES);
  }

  destroy(): void {
    this.keys.mobileToDesktop.fill(0);
    this.keys.desktopToMobile.fill(0);
  }

  private key(direction: number): Uint8Array {
    return direction === 0 ? this.keys.mobileToDesktop : this.keys.desktopToMobile;
  }

  private nonce(direction: number, kind: number, counter: Counter): Uint8Array {
    const nonce = new Uint8Array(NONCE_BYTES);
    nonce.set(this.keys.sessionId.subarray(0, 12));
    nonce[12] = 2;
    nonce[13] = direction;
    nonce[14] = kind;
    counter.write(nonce, 16);
    return nonce;
  }

  private header(direction: number, kind: number, counter: Counter): Uint8Array {
    const header = new Uint8Array(HEADER_BYTES);
    header.set(this.keys.sessionId);
    header[32] = direction;
    header[33] = kind;
    counter.write(header, 34);
    return header;
  }
}

export class LegacyCipher extends FrameCipher {
  private readonly key: Uint8Array;
  private readonly random: RandomSource;

  constructor(key: Uint8Array, random: RandomSource) {
    super();
    this.key = key;
    this.random = random;
  }

  seal(payload: Uint8Array, _kind: number): Uint8Array {
    const nonce = this.random.bytes(NONCE_BYTES);
    return concatBytes([nonce, nacl.secretbox(payload, nonce, this.key)]);
  }

  open(frame: Uint8Array, _kind: number): Uint8Array {
    if (frame.length < NONCE_BYTES + MAC_BYTES) {
      throw new Error('Invalid legacy frame');
    }
    const body = nacl.secretbox.open(frame.subarray(NONCE_BYTES), frame.subarray(0, NONCE_BYTES), this.key);
    if (!body) {
      throw new Error('Invalid legacy frame authentication');
    }
    return body;
  }

  destroy(): void {
    this.key.fill(0);
  }
}

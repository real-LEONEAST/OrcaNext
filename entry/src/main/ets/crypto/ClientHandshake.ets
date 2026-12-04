import { equalBytes, toBase64 } from '../protocol/Bytes';
import { FrameCipher, LegacyCipher, V2Cipher } from './FrameCipher';
import { decodeKey, deriveKeys, E2eeContext, V2Hello, V2Ready } from './KeySchedule';
import { RandomSource } from './Random';
import nacl from './vendor/tweetnacl/nacl';

export interface FramingLatch {
  // This is hydrated by the caller before opening a socket.
  version(publicKeyB64: string): number;
  latchV2(publicKeyB64: string): Promise<void>;
}

interface LegacyHello {
  type: string;
  publicKeyB64: string;
}

interface AuthMessage {
  type: string;
  deviceToken?: string;
  v?: number;
  transcriptHashB64?: string;
  error?: AuthError;
}

interface AuthError {
  code?: string;
}

export class HandshakeError extends Error implements Error {
  readonly kind: string;

  constructor(kind: string, message: string) {
    super(message);
    this.kind = kind;
  }
}

export function allowLegacyRetry(version: number, awaitingReady: boolean, closeCode: number, latched: number): boolean {
  return version === 2 && awaitingReady && closeCode === 4001 && latched < 2;
}

export class ClientHandshake {
  private readonly hello: V2Hello | LegacyHello;
  private readonly sharedKey: Uint8Array;
  private channel?: FrameCipher;
  private digest?: string;

  private readonly pinnedKey: string;
  private readonly version: number;
  private readonly latch: FramingLatch;
  private readonly random: RandomSource;

  constructor(pinnedKey: string, version: number,
    latch: FramingLatch, random: RandomSource) {
    this.pinnedKey = pinnedKey;
    this.version = version;
    this.latch = latch;
    this.random = random;
    this.checkLegacy();
    const secret = random.bytes(32);
    try {
      const peer = decodeKey(pinnedKey);
      const rawShared = nacl.scalarMult(secret, peer);
      const degenerate = equalBytes(rawShared, new Uint8Array(32));
      rawShared.fill(0);
      if (degenerate) {
        throw new HandshakeError('protocol', 'Invalid desktop Curve25519 key');
      }
      const publicKeyB64 = toBase64(nacl.scalarMult.base(secret));
      if (version === 2) {
        const hello: V2Hello = {
          type: 'e2ee_hello', v: 2, clientPublicKeyB64: publicKeyB64,
          clientNonceB64: toBase64(random.bytes(32)),
          capabilities: { framing: [2], payloadKinds: ['text', 'binary'] },
          context: { protocol: 'orca-mobile-e2ee', initiator: 'mobile', responder: 'desktop', transport: 'direct' }
        };
        this.hello = hello;
      } else {
        const hello: LegacyHello = { type: 'e2ee_hello', publicKeyB64 };
        this.hello = hello;
      }
      this.sharedKey = nacl.box.before(peer, secret);
    } finally {
      secret.fill(0);
    }
  }

  helloText(): string {
    this.checkLegacy();
    return JSON.stringify(this.hello);
  }

  acceptReady(text: string, token: string): string {
    const ready = JSON.parse(text) as V2Ready;
    if (!ready || ready.type !== 'e2ee_ready') {
      throw new HandshakeError('protocol', 'Expected E2EE ready');
    }
    if (this.version === 2) {
      const hello = this.hello as V2Hello;
      if (ready.v === undefined) {
        throw new HandshakeError('downgrade', 'Unexpected legacy E2EE ready');
      }
      if (Object.keys(ready).length !== 7 || ready.v !== 2 || ready.desktopPublicKeyB64 !== this.pinnedKey ||
        ready.clientNonceB64 !== hello.clientNonceB64 || !ready.selection || Object.keys(ready.selection).length !== 2 ||
        ready.selection.framing !== 2 || !Array.isArray(ready.selection.payloadKinds) ||
        ready.selection.payloadKinds.length !== 2 || ready.selection.payloadKinds[0] !== 'text' ||
        ready.selection.payloadKinds[1] !== 'binary' ||
        !this.matchesContext(ready.context)) {
        throw new HandshakeError('protocol', 'Invalid E2EE v2 ready');
      }
      const keys = deriveKeys(this.sharedKey, hello, ready);
      this.digest = toBase64(keys.transcriptHash);
      this.channel = new V2Cipher(keys);
      this.sharedKey.fill(0);
    } else {
      this.checkLegacy();
      if (ready.v !== undefined || Object.keys(ready).length !== 1) {
        throw new HandshakeError('protocol', 'Invalid legacy E2EE ready');
      }
      this.channel = new LegacyCipher(this.sharedKey, this.random);
    }
    const auth: AuthMessage = {
      type: 'e2ee_auth', deviceToken: token,
      v: this.version === 2 ? 2 : undefined, transcriptHashB64: this.digest
    };
    return this.channel.sealText(JSON.stringify(auth));
  }

  async authenticate(text: string): Promise<FrameCipher> {
    this.checkLegacy();
    const channel = this.channel;
    if (!channel) {
      throw new HandshakeError('protocol', 'E2EE channel is missing');
    }
    const reply = JSON.parse(channel.openText(text)) as AuthMessage;
    if (!reply || reply.type !== 'e2ee_authenticated') {
      throw new HandshakeError('auth', 'Desktop refused authentication');
    }
    if (this.version === 2) {
      if (reply.v !== 2 || reply.transcriptHashB64 !== this.digest || Object.keys(reply).length !== 3) {
        throw new HandshakeError('protocol', 'E2EE transcript confirmation mismatch');
      }
      await this.latch.latchV2(this.pinnedKey);
    }
    this.channel = undefined;
    return channel;
  }

  destroy(): void {
    this.sharedKey.fill(0);
    this.channel?.destroy();
  }

  private matchesContext(context: E2eeContext): boolean {
    return !!context && Object.keys(context).length === 4 &&
      context.protocol === 'orca-mobile-e2ee' && context.initiator === 'mobile' &&
      context.responder === 'desktop' && context.transport === 'direct';
  }

  private checkLegacy(): void {
    if (this.version === 1 && this.latch.version(this.pinnedKey) >= 2) {
      throw new HandshakeError('downgrade', 'Desktop key requires E2EE v2');
    }
  }
}

import { sha256 } from './vendor/noble/sha2';
import { hkdf } from './vendor/noble/hkdf';
import { concatBytes, fromBase64, utf8 } from '../protocol/Bytes';

export interface E2eeContext {
  protocol: string;
  initiator: string;
  responder: string;
  transport: string;
  relayHostId?: string;
}

export interface V2Capabilities {
  framing: number[];
  payloadKinds: string[];
  ciphers?: string[];
}

export interface V2Selection {
  framing: number;
  payloadKinds: string[];
  cipher?: string;
}

export interface V2Hello {
  type: string;
  v: number;
  clientPublicKeyB64: string;
  clientNonceB64: string;
  capabilities: V2Capabilities;
  context: E2eeContext;
}

export interface V2Ready {
  type: string;
  v: number;
  desktopPublicKeyB64: string;
  clientNonceB64: string;
  desktopNonceB64: string;
  selection: V2Selection;
  context: E2eeContext;
}

export interface SessionKeys {
  mobileToDesktop: Uint8Array;
  desktopToMobile: Uint8Array;
  sessionId: Uint8Array;
  transcriptHash: Uint8Array;
}

export function decodeKey(text: string): Uint8Array {
  if (typeof text !== 'string' || text.length !== 44) {
    throw new Error('Invalid E2EE key or nonce');
  }
  const bytes = fromBase64(text);
  if (bytes.length !== 32) {
    throw new Error('Invalid E2EE key or nonce');
  }
  return bytes;
}

function u32(value: number): Uint8Array {
  const bytes = new Uint8Array(4);
  new DataView(bytes.buffer).setUint32(0, value);
  return bytes;
}

function sized(bytes: Uint8Array): Uint8Array {
  return concatBytes([u32(bytes.length), bytes]);
}

function strings(values: string[]): Uint8Array {
  const parts: Uint8Array[] = [u32(values.length)];
  for (const value of values) {
    parts.push(sized(utf8(value)));
  }
  return concatBytes(parts);
}

function field(name: string, bytes: Uint8Array): Uint8Array {
  return concatBytes([sized(utf8(name)), sized(bytes)]);
}

function appendContext(parts: Uint8Array[], prefix: string, context: E2eeContext): void {
  parts.push(field(prefix + '.context.protocol', utf8(context.protocol)));
  parts.push(field(prefix + '.context.initiator', utf8(context.initiator)));
  parts.push(field(prefix + '.context.responder', utf8(context.responder)));
  parts.push(field(prefix + '.context.transport', utf8(context.transport)));
  parts.push(field(prefix + '.context.relay-host-id', utf8(context.relayHostId ?? '')));
}

export function encodeTranscript(hello: V2Hello, ready: V2Ready): Uint8Array {
  const mobile = 'mobile-to-desktop';
  const desktop = 'desktop-to-mobile';
  const framing: Uint8Array[] = [u32(hello.capabilities.framing.length)];
  for (const version of hello.capabilities.framing) {
    framing.push(u32(version));
  }
  const parts: Uint8Array[] = [
    field('domain', utf8('orca-mobile-e2ee/v2/transcript')),
    field(mobile + '.type', utf8(hello.type)),
    field(mobile + '.version', u32(hello.v)),
    field(mobile + '.client-public-key', decodeKey(hello.clientPublicKeyB64)),
    field(mobile + '.client-nonce', decodeKey(hello.clientNonceB64)),
    field(mobile + '.capabilities.framing', concatBytes(framing)),
    field(mobile + '.capabilities.payload-kinds', strings(hello.capabilities.payloadKinds))
  ];
  if (hello.capabilities.ciphers) {
    parts.push(field(mobile + '.capabilities.ciphers', strings(hello.capabilities.ciphers)));
  }
  appendContext(parts, mobile, hello.context);
  parts.push(field(desktop + '.type', utf8(ready.type)));
  parts.push(field(desktop + '.version', u32(ready.v)));
  parts.push(field(desktop + '.desktop-public-key', decodeKey(ready.desktopPublicKeyB64)));
  parts.push(field(desktop + '.client-nonce-echo', decodeKey(ready.clientNonceB64)));
  parts.push(field(desktop + '.desktop-nonce', decodeKey(ready.desktopNonceB64)));
  parts.push(field(desktop + '.selection.framing', u32(ready.selection.framing)));
  parts.push(field(desktop + '.selection.payload-kinds', strings(ready.selection.payloadKinds)));
  if (ready.selection.cipher) {
    parts.push(field(desktop + '.selection.cipher', utf8(ready.selection.cipher)));
  }
  appendContext(parts, desktop, ready.context);
  return concatBytes(parts);
}

export function deriveKeys(sharedKey: Uint8Array, hello: V2Hello, ready: V2Ready): SessionKeys {
  const transcriptHash = sha256(encodeTranscript(hello, ready));
  const salt = sha256(concatBytes([
    utf8('orca-mobile-e2ee/v2/salt\0'), decodeKey(hello.clientNonceB64), decodeKey(ready.desktopNonceB64)
  ]));
  const info = concatBytes([utf8('orca-mobile-e2ee/v2/session\0'), transcriptHash]);
  const expanded = hkdf(sha256, sharedKey, salt, info, 96);
  const result: SessionKeys = {
    mobileToDesktop: expanded.slice(0, 32),
    desktopToMobile: expanded.slice(32, 64),
    sessionId: expanded.slice(64),
    transcriptHash
  };
  expanded.fill(0);
  return result;
}

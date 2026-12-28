import { util } from '@kit.ArkTS';

const encoder = util.TextEncoder.create('utf-8');
const base64 = new util.Base64Helper();
const BASE64_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export function utf8(text: string): Uint8Array {
  // HarmonyOS TextEncoder.encodeInto can return undefined for an empty string.
  return text.length === 0 ? new Uint8Array(0) : encoder.encodeInto(text);
}

export function readUtf8(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
}

export function toBase64(bytes: Uint8Array): string {
  return base64.encodeToStringSync(bytes);
}

export function toBase64Url(bytes: Uint8Array): string {
  return toBase64(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function decodeCanonicalBase64(text: string): Uint8Array {
  if (typeof text !== 'string' || text.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(text)) {
    throw new Error('Invalid base64');
  }
  if (text.length === 0) {
    return new Uint8Array(0);
  }
  const padding = text.endsWith('==') ? 2 : text.endsWith('=') ? 1 : 0;
  if (padding > 0) {
    // One remaining byte leaves four unused bits, two bytes leave two. Both must encode zeros.
    const last = BASE64_ALPHABET.indexOf(text.charAt(text.length - padding - 1));
    if ((last & (padding === 2 ? 0x0f : 0x03)) !== 0) {
      throw new Error('Invalid base64 padding');
    }
  }
  const bytes = base64.decodeSync(text);
  if (bytes.byteLength !== text.length / 4 * 3 - padding) {
    throw new Error('Invalid base64 length');
  }
  return bytes;
}

export { decodeCanonicalBase64 as fromBase64 };

export function concatBytes(parts: Uint8Array[]): Uint8Array {
  const bytes = new Uint8Array(parts.reduce((total, part) => total + part.length, 0));
  let offset = 0;
  for (const part of parts) {
    bytes.set(part, offset);
    offset += part.length;
  }
  return bytes;
}

export function equalBytes(left: Uint8Array, right: Uint8Array): boolean {
  if (left.length !== right.length) {
    return false;
  }
  let difference = 0;
  for (let i = 0; i < left.length; i++) {
    difference |= left[i] ^ right[i];
  }
  return difference === 0;
}

export function toHex(bytes: Uint8Array): string {
  let hex = '';
  for (let i = 0; i < bytes.length; i++) {
    hex += bytes[i].toString(16).padStart(2, '0');
  }
  return hex;
}

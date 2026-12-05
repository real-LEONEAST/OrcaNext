import { randomUUID } from 'node:crypto';

export const url = { URL: { parseURL: (text) => new URL(text) } };
export const util = {
  generateRandomUUID: () => randomUUID(),
  // HarmonyOS encodeInto returns undefined for an empty input.
  TextEncoder: { create: () => ({ encodeInto: text => text === '' ? undefined : new TextEncoder().encode(text) }) },
  TextDecoder: { create: (encoding, options) => ({
    decodeToString: bytes => new TextDecoder(encoding, options).decode(bytes)
  }) },
  Base64Helper: class {
    encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
    decodeSync(text) { return Uint8Array.from(Buffer.from(text, 'base64')); }
  }
};

import { Sha256 } from './sha2';
export function hkdf(hash: Sha256, secret: Uint8Array, salt: Uint8Array, info: Uint8Array,
  length: number): Uint8Array;

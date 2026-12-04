import { randomBytes } from 'node:crypto';

export const cryptoFramework = {
  createRandom: () => ({ generateRandomSync: len => ({ data: Uint8Array.from(randomBytes(len)) }) })
};

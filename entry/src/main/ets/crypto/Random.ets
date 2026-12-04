import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export interface RandomSource {
  bytes(length: number): Uint8Array;
}

export class RandomError extends Error implements Error {
  constructor() {
    super('Could not generate secure random bytes');
  }
}

export class SystemRandom implements RandomSource {
  private readonly random = cryptoFramework.createRandom();

  bytes(length: number): Uint8Array {
    try {
      return this.random.generateRandomSync(length).data;
    } catch {
      throw new RandomError();
    }
  }
}

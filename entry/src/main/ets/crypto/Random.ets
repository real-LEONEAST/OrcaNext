import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export interface RandomSource {
  bytes(length: number): Uint8Array;
}

export class SystemRandom implements RandomSource {
  private readonly random = cryptoFramework.createRandom();

  bytes(length: number): Uint8Array {
    return this.random.generateRandomSync(length).data;
  }
}

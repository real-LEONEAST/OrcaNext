export interface Sha256 {
  (bytes: Uint8Array): Uint8Array;
}
export const sha256: Sha256;

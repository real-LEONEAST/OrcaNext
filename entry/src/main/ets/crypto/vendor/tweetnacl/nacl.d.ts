interface SecretBox {
  (message: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array;
  open(box: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array | null;
}
interface Box {
  before(peer: Uint8Array, secret: Uint8Array): Uint8Array;
}
interface ScalarMult {
  (secret: Uint8Array, peer: Uint8Array): Uint8Array;
  base(secret: Uint8Array): Uint8Array;
}
interface NaCl {
  secretbox: SecretBox;
  box: Box;
  scalarMult: ScalarMult;
}
declare const nacl: NaCl;
export default nacl;

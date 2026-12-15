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
interface SignKeyPair {
  publicKey: Uint8Array;
  secretKey: Uint8Array;
}
interface SignKeyPairFactory {
  fromSeed(seed: Uint8Array): SignKeyPair;
  fromSecretKey(secretKey: Uint8Array): SignKeyPair;
}
interface Sign {
  (message: Uint8Array, secretKey: Uint8Array): Uint8Array;
  open(signedMessage: Uint8Array, publicKey: Uint8Array): Uint8Array | null;
  detached: DetachedSign;
  keyPair: SignKeyPairFactory;
  seedLength: number;
  secretKeyLength: number;
}
interface DetachedSign {
  (message: Uint8Array, secretKey: Uint8Array): Uint8Array;
  verify(message: Uint8Array, signature: Uint8Array, publicKey: Uint8Array): boolean;
}
interface NaCl {
  secretbox: SecretBox;
  box: Box;
  scalarMult: ScalarMult;
  sign: Sign;
}
declare const nacl: NaCl;
export default nacl;

import assert from 'node:assert/strict';
import { fileIo } from '@kit.CoreFileKit';
import { createCipheriv, createDecipheriv } from 'node:crypto';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
// Run the real cache, including the disk lane, against a simulated private directory.
// Use Node's AES-GCM to check nonce/tag layout, AAD and authentication failures.
const files = new Map();
const times = new Map();
let failedRename = false;
let beforeRead;
Object.assign(fileIo, {
  OpenMode: { CREATE: 1, WRITE_ONLY: 2, READ_ONLY: 4, TRUNC: 8 },
  async mkdir() {},
  async listFile(dir) { return [...files.keys()].filter(k=>k.startsWith(dir+"/")).map(key => key.slice(dir.length + 1)); },
  async stat(path) { return { size: files.get(path).length, mtime: times.get(path) / 1000 }; },
  async open(path, mode) {
    // CREATE is observable even for an empty file with no subsequent write.
    if ((mode & fileIo.OpenMode.CREATE) && !files.has(path)) {
      files.set(path, Buffer.alloc(0));
      times.set(path, Date.now());
    }
    return { fd: path };
  },
  async close() {},
  async fsync() {},
  async read(fd, buffer) {
    await beforeRead?.();
    new Uint8Array(buffer).set(files.get(fd));
    return buffer.byteLength;
  },
  async write(fd, buffer) {
    assert.ok(fd.endsWith('.tmp'));
    files.set(fd, Buffer.from(buffer));
    return buffer.byteLength;
  },
  async rename(temp, dest) {
    if (failedRename) throw Error('disk full');
    files.set(dest, files.get(temp));
    times.set(dest, Date.now());
    files.delete(temp);
  },
  async unlink(path) { files.delete(path); },
  utimes(path, time) { times.set(path, time); }
});
Object.assign(cryptoFramework, {
  CryptoMode: { ENCRYPT_MODE: 1, DECRYPT_MODE: 2 },
  createSymKeyGenerator: () => ({ convertKey: async ({ data }) => ({ key: data.slice(), clearMem() {} }) }),
  createCipher: alg => {
    assert.equal(alg, 'AES256|GCM|NoPadding');
    let cipher, encrypt;
    return {
      async init(mode, { key }, params) {
        encrypt = mode === 1;
        cipher = (encrypt ? createCipheriv : createDecipheriv)('aes-256-gcm', key, params.iv.data);
        cipher.setAAD(params.aad.data);
        if (!encrypt) cipher.setAuthTag(params.authTag.data);
      },
      async doFinal({ data }) {
        const parts = [cipher.update(data), cipher.final()];
        if (encrypt) parts.push(cipher.getAuthTag());
        return { data: Uint8Array.from(Buffer.concat(parts)) };
      }
    };
  }
});

export { files, times };
export function failRename(value) { failedRename=value; }
export function interceptRead(action) { beforeRead=action; }

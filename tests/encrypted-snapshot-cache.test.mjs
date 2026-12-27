import test from 'node:test';
import assert from 'node:assert/strict';
import { fileIo } from '@kit.CoreFileKit';
import { createCipheriv, createDecipheriv } from 'node:crypto';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { preferences } from '@kit.ArkData';
import { openChatTailCache, saveSnapshotPreference } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { EncryptedSnapshotCache, pairingScope, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';

// Run the real cache, including the disk lane, against a simulated private directory.
// Use Node's AES-GCM to check nonce/tag layout, AAD and authentication failures.
const files = new Map();
const times = new Map();
let failedRename = false;
let beforeRead;
Object.assign(fileIo, {
  OpenMode: { CREATE: 1, WRITE_ONLY: 2, READ_ONLY: 4, TRUNC: 8 },
  async mkdir() {},
  async listFile(dir) { return [...files.keys()].map(key => key.slice(dir.length + 1)); },
  async stat(path) { return { size: files.get(path).length, mtime: times.get(path) / 1000 }; },
  async open(path) { return { fd: path }; },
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
function cache() {
  const device = new EncryptedSnapshotCache();
  device.bind('/private/cache');
  return device;
}
const host = 'desktop-private';
const kind = snapshotKind('home', pairingScope({ hostId: host, publicKeyB64: 'key' }), 'bot');
test.beforeEach(() => { files.clear(); times.clear(); failedRename = false; beforeRead = undefined; });

test('cold restore, random nonce, authenticated partition, tamper and atomic replacement', async () => {
  const device = cache();
  await device.write(host, kind, { home: 'private-session' });
  assert.equal(files.size, 1);
  const [path, sealed] = [...files][0];
  assert.ok(!path.includes(host) && !sealed.includes('private-session'));
  assert.equal((await cache().read(host, kind)).payload.home, 'private-session');
  failedRename = true;
  await device.write(host, kind, { home: 'not-committed' });
  assert.equal(files.size, 1);
  assert.equal((await cache().read(host, kind)).payload.home, 'private-session');
  failedRename = false;
  await device.write(host, kind, { home: 'new' });
  assert.notDeepEqual(files.get(path).subarray(0, 12), sealed.subarray(0, 12));
  await device.write('other', kind, { home: 'other' });
  files.set(path, [...files.values()][1]);
  assert.equal(await cache().read(host, kind), undefined);
  sealed[13] ^= 1;
  files.set(path, sealed);
  assert.equal(await cache().read(host, kind), undefined);
  await device.removeHost(host);
  assert.equal(files.size, 1);
  await device.setEnabled(false);
  await device.write(host, kind, { home: 'blocked' });
  assert.equal(files.size, 0);
  assert.equal(await device.read(host, kind), undefined);
});

test('chat tails replace plaintext, restore from encrypted disk, expire separately and respect opt-out', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1700000000000 });
  const context = { cacheDir: '/private/cache' };
  const profile = { hostId: host, publicKeyB64: 'key' };
  const scope = pairingScope(profile);
  const hosts = { list: () => [{ profile }] };
  const prefs = await preferences.getPreferences(context, 'orca-chat-tail');
  await prefs.put('preview-v1', 'old-plaintext');
  const tails = await openChatTailCache(context, hosts);
  const item = { itemId: 'msg', sequence: 1, revision: 1, body: { kind: 'message',
    role: 'assistant', text: 'private preview', toolOutput: 'tool-secret' } };
  tails.write(host, 'old', 'epoch', [item], undefined, 'bot', scope);
  await tails.flush();
  assert.equal(await prefs.get('preview-v1'), '');
  assert.equal(files.size, 1);
  assert.ok(![...files.values()][0].includes('private preview'));
  const kind = snapshotKind('tails', scope);
  const saved = (await cache().read(host, kind)).payload.tails;
  assert.ok(JSON.stringify(saved).includes('private preview'));
  assert.ok(!JSON.stringify(saved).includes('tool-secret'));
  t.mock.timers.tick(13 * 86400000);
  tails.write(host, 'new', 'epoch', [item], undefined, 'bot', scope);
  await tails.flush();
  t.mock.timers.tick(86400000);
  const restored = await openChatTailCache(context, hosts);
  assert.equal(restored.read(host, 'old'), undefined);
  assert.ok(restored.read(host, 'new'));
  await saveSnapshotPreference(context, false);
  const disabled = await openChatTailCache(context, hosts);
  disabled.write(host, 'blocked', 'epoch', [item], undefined, 'bot', scope);
  await disabled.flush();
  assert.equal(disabled.read(host, 'blocked'), undefined);
  assert.equal(files.size, 0);
});

test('identical sanitized tails skip the encrypted snapshot write until renewal or an explicit flush', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: 1700000000000 });
  const settle = () => new Promise(resolve => setImmediate(resolve));
  const context = { cacheDir: '/private/cache-t2' };
  const profile = { hostId: 'desktop-t2', publicKeyB64: 'key-t2' };
  const scope = pairingScope(profile);
  const hosts = { list: () => [{ profile }] };
  await saveSnapshotPreference(context, true);
  const tails = await openChatTailCache(context, hosts);
  const item = { itemId: 'msg', sequence: 1, revision: 1, body: { kind: 'message',
    role: 'assistant', text: 'same preview' } };
  tails.write(profile.hostId, 'chat', 'epoch', [item], undefined, 'bot', scope);
  await tails.flush();
  assert.equal(files.size, 1);
  const path = [...files.keys()][0];
  const beforeTime = times.get(path);
  const beforeBytes = files.get(path);
  t.mock.timers.tick(10);
  tails.write(profile.hostId, 'chat', 'epoch', [item], undefined, 'bot', scope);
  t.mock.timers.tick(600);
  await settle();
  assert.equal(files.size, 1);
  assert.equal(times.get(path), beforeTime);
  assert.equal(files.get(path), beforeBytes);
  await tails.flush();
  assert.equal(files.size, 1);
});

test('missing system crypto capabilities keep previews in memory without starting a disk write', async t => {
  for (const capability of ['Rand', 'Key.SymKey', 'Cipher']) {
    const missing = t.mock.method(globalThis, 'canIUse', name =>
      name !== 'SystemCapability.Security.CryptoFramework.' + capability);
    const device = cache();
    await device.write(host, kind, { home: 'memory-only' });
    assert.equal((await device.read(host, kind)).payload.home, 'memory-only');
    assert.equal(files.size, 0);
    missing.mock.restore();
  }
});

test('asset or cipher failure keeps only memory, lifespan is 14 days even after reads', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 1000000000 });
  for (const [object, key] of [[asset, 'query'], [cryptoFramework, 'createCipher']]) {
    const fail = t.mock.method(object, key, () => { throw Error('locked'); });
    const device = cache();
    await device.write(host, kind, { home: 'only-memory' });
    assert.equal((await device.read(host, kind)).payload.home, 'only-memory');
    assert.equal(files.size, 0);
    fail.mock.restore();
  }
  const device = cache();
  await device.write(host, kind, { home: 'expiring' });
  t.mock.timers.tick(14 * 86400000 - 1);
  assert.ok(await device.read(host, kind));
  t.mock.timers.tick(1);
  assert.equal(await device.read(host, kind), undefined);
  assert.equal(files.size, 0);
});

test('two observers can hydrate, but a late disk result loses to live data or removal', async () => {
  const device = cache();
  await cache().write(host, kind, { home: 'old' });
  assert.ok((await Promise.all([device.read(host, kind), device.read(host, kind)])).every(Boolean));
  for (const clear of [false, true]) {
    const target = cache();
    const started = Promise.withResolvers(), release = Promise.withResolvers();
    beforeRead = () => { started.resolve(); return release.promise; };
    const late = target.read(host, kind);
    await started.promise;
    const update = clear ? target.removeHost(host) : target.write(host, kind, { home: 'live' });
    release.resolve();
    assert.equal(await late, undefined);
    await update;
    assert.equal((await target.read(host, kind))?.payload.home, clear ? undefined : 'live');
  }
});

test('closed projection never persists RPC payloads, terminal keys, actions, links or credentials', async () => {
  const device = cache();
  const secret = 'SHOULD_NOT_SURVIVE';
  const row = { id: '1', name: 'Example', title: 'Bearer ' + secret, toolOutput: secret, attachments: [secret],
    wait: secret, question: secret, needsYou: secret, token: secret, description: secret, doneMeans: secret,
    paneKey: secret, url: secret, path: secret, lastEventId: secret, members: [{ botId: 'b', sessionId: secret }],
    owner: { botId: 'b' }, chat: { id: secret }, avatar: 'data:image/png;base64,' + secret };
  const payload = { listing: { bots: [row], capabilities: [secret], needsYou: { b: 4 } },
    groups: [row], repos: [row], worktrees: [row], activity: [{ ...row, tree: row }],
    tasks: [{ ...row, source: row, task: row }], items: [row], chats: [row] };
  for (const type of ['bots', 'groups', 'repos', 'worktrees', 'activity', 'tasks', 'items', 'chats']) {
    await device.write(host, type, payload);
    const saved = (await cache().read(host, type)).payload;
    assert.ok(saved[type === 'bots' ? 'listing' : type]);
    assert.ok(!JSON.stringify(saved).includes(secret));
    assert.equal(saved.listing?.needsYou, undefined);
  }
  await device.write(host, 'unknown', payload);
  assert.equal(await device.read(host, 'unknown'), undefined);
});

test('entry and global byte budgets evict least recently read on disk and in memory', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 1000000000 });
  const device = cache();
  const row = { id: '1', name: 'long label '.repeat(46) };
  const groups = Array(1800).fill({ ...row, members: [] });
  await device.write(host, 'groups', { groups: groups.concat(groups) });
  assert.equal(files.size, 0);
  for (let n = 0; n < 34; n++) {
    t.mock.timers.tick(2000);
    if (n === 31) assert.ok(await device.read('0', 'groups'));
    await device.write(String(n), 'groups', { groups });
  }
  assert.ok([...files.values()].reduce((total, file) => total + file.length, 0) <= 32 * 1024 * 1024);
  assert.equal(await device.read('1', 'groups'), undefined);
  assert.ok(await cache().read('0', 'groups'));
  await device.clearAll();
  assert.equal(files.size, 0);
});

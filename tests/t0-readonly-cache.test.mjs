import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as tick } from 'node:timers/promises';
import { fileIo as fs } from '@kit.CoreFileKit';
import { asset } from '@kit.AssetStoreKit';
import { files, times, interceptRead } from './platform/sealed.mjs';
import { digest, pairingScope, snapshotKind, snapshots, SealedDirectory }
  from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { chatName, EncryptedChatArchive } from '../entry/src/main/ets/storage/EncryptedChatArchive.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { BotAvatarCache } from '../entry/src/main/ets/storage/BotAvatarCache.ets';

const start = 1700000000000, day = 86400000;
const host = 'desktop', bot = 'bot', session = 'chat';
const profile = { hostId: host, publicKeyB64: 'key', cacheIncarnation: 'one' };
const hosts = { list: () => [{ profile }] };
const scope = pairingScope(profile);
const kind = snapshotKind('home', scope, bot);
const target = { hostId: host, botId: bot, identity: scope, upload: 'upload:v1' };
const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a9sAAAAASUVORK5CYII=';
const items = [{ itemId: 'm', sequence: 1, revision: 1, body: { kind: 'message', role: 'user', text: 'cached' } }];
const prefix = '/cache/orca-snapshots-v1/';
const homePath = prefix + digest(host) + '-' + digest(kind);
const chatPath = prefix + chatName(host, scope, session);
const marker = chatPath.replace('-c2-', '-x2-');
const drain = () => snapshots.files.run(async () => {});

test.beforeEach(async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: start });
  interceptRead();
  files.clear();
  times.clear();
  profile.cacheIncarnation = 'one';
  snapshots.bind('');
  snapshots.bind('/cache');
  await snapshots.setEnabled(true);
  // The shared fake lacks the platform ENOENT code. Other errors must fail closed.
  const stat = fs.stat;
  t.mock.method(fs, 'stat', async path => {
    if (!files.has(path)) throw Object.assign(Error('missing'), { code: 13900002 });
    return stat(path);
  });
});

function open() {
  const archive = new EncryptedChatArchive(snapshots.files, hosts);
  const tails = new ChatTailCache('', undefined, archive);
  const avatars = new BotAvatarCache(snapshots);
  return { archive, tails, avatars };
}

async function seed() {
  const warm = open();
  await snapshots.write(host, kind, { home: session });
  warm.tails.write(host, session, 'E', items, undefined, bot, scope);
  await warm.tails.flush();
  const rpc = { connectionEpoch: 1, readBotAvatar: async () => png };
  assert.equal(await warm.avatars.fetch(target, rpc, async () => png), png);
  await drain();
  assert.equal(files.size, 3);
  return warm;
}

function cold() {
  snapshots.bind('');
  snapshots.bind('/cache');
  return open();
}

// Count even attempts swallowed by a catch. Also protect the index, live state and transfer path.
function watch(t) {
  const spies = [];
  for (const [object, names] of [
    [fs, ['mkdir', 'listFile', 'write', 'rename', 'unlink', 'fsync', 'utimes']],
    [asset, ['add', 'remove']],
    [SealedDirectory.prototype, ['scan', 'touch', 'remove', 'replace', 'clear', 'reserve']],
    [ChatTailCache.prototype, ['scheduleSave', 'read', 'hydrate', 'write']],
    [EncryptedChatArchive.prototype, ['load', 'legacy', 'retire', 'purge', 'save']],
    [BotAvatarCache.prototype, ['read', 'fetch', 'keep']]
  ]) {
    for (const name of names) spies.push([name, t.mock.method(object, name)]);
  }
  const opens = t.mock.method(fs, 'open');
  const before = new Map([...files].map(([key, data]) => [key, Buffer.from(data)]));
  const mtimes = new Map(times);
  return () => {
    for (const [name, spy] of spies) {
      assert.equal(spy.mock.callCount(), 0, name);
      spy.mock.restore();
    }
    for (const { arguments: [path, mode] } of opens.mock.calls) {
      assert.equal(mode, fs.OpenMode.READ_ONLY);
      assert.ok(!path.endsWith('.tmp'));
    }
    opens.mock.restore();
    assert.deepEqual(files, before);
    assert.deepEqual(times, mtimes);
  };
}

const reads = ({ archive, tails, avatars }) => [
  () => snapshots.peekSnapshot(host, 'home', scope, bot),
  () => archive.peekTail(host, scope, session),
  () => tails.peekChatTail(host, scope, session),
  () => tails.peekHomeMapping(host, scope, bot),
  () => avatars.peekAvatar(target)
];

async function check(cache, hit) {
  const results = await Promise.all(reads(cache).map(read => read()));
  if (!hit) return assert.deepEqual(results, Array(5).fill(undefined));
  const [page, tail, preview, home, avatar] = results;
  assert.equal(page.payload.home, session);
  assert.equal(tail.items[0].body.blocks[0].text, 'cached');
  assert.deepEqual(preview, tail);
  assert.equal(home, session);
  assert.equal(avatar, png);
  preview.items[0].body.blocks[0].text = 'changed';
  page.payload.home = 'changed';
  assert.equal(tail.items[0].body.blocks[0].text, 'cached');
}

test('warm and cold peeks are detached and read-only through the exclusive 14 day boundary', async t => {
  const warm = await seed();
  warm.tails.write(host, 'other', 'E', items, undefined, undefined, scope);
  await warm.tails.flush();
  files.set(prefix + 'uncommitted.tmp', Buffer.alloc(3));
  const verify = watch(t);
  await check(warm, true);
  assert.deepEqual(warm.tails.pages().map(p => p.sessionId), [session, 'other']);
  assert.equal(warm.tails.pages()[0].items[0].body.blocks[0].text, 'cached');
  assert.equal(snapshots.homeTarget(host, scope, bot), session);
  const cache = cold();
  for (const elapsed of [0, day, 14 * day - 1, 14 * day, 15 * day]) {
    t.mock.timers.setTime(start + elapsed);
    await check(cache, elapsed < 14 * day);
  }
  t.mock.timers.setTime(start - 1);
  await check(cache, false);
  assert.deepEqual(cache.tails.pages(), []);
  assert.equal(snapshots.homeTarget(host, scope, bot), undefined);
  assert.equal(cache.avatars.memory.size, 0);
  await drain();
  verify();
});

test('missing key, missing directory, unbound directory and disabled previews do no work to recover', async t => {
  await seed();
  const cache = cold();
  let verify = watch(t);
  const query = t.mock.method(asset, 'query', async () => {
    throw Object.assign(Error('missing'), { code: asset.ErrorCode.NOT_FOUND });
  });
  await check(cache, false);
  assert.ok(query.mock.callCount() > 0);
  query.mock.restore();
  snapshots.bind('/missing');
  await check(open(), false);
  snapshots.bind('');
  await check(open(), false);
  verify();
  snapshots.bind('/cache');
  await snapshots.setEnabled(false);
  const disabled = open();
  verify = watch(t);
  const stats = t.mock.method(fs, 'stat');
  await check(disabled, false);
  assert.equal(stats.mock.callCount(), 0);
  verify();
});

test('scope, source, version and query are isolated, including a same-host replacement', async t => {
  await seed();
  const cache = cold();
  const verify = watch(t);
  profile.cacheIncarnation = 'two';
  const next = pairingScope(profile);
  assert.notEqual(next, scope);
  for (const [id, type, identity, query] of [
    [host, 'home', next, bot], ['other', 'home', scope, bot], [host, 'home', scope, 'other'],
    [host, 'chats', scope, bot], [host, 'home', '', bot]
  ]) assert.equal(await snapshots.peekSnapshot(id, type, identity, query), undefined);
  for (const identity of [scope, next]) {
    assert.equal(await cache.archive.peekTail(host, identity, session), undefined);
    assert.equal(await cache.tails.peekChatTail(host, identity, session), undefined);
    assert.equal(await cache.tails.peekHomeMapping(host, identity, bot), undefined);
  }
  for (const change of [{ identity: next }, { botId: 'other' }, { upload: 'upload:v2' }, { hostId: 'other' }]) {
    assert.equal(await cache.avatars.peekAvatar({ ...target, ...change }), undefined);
  }
  verify();
});

test('a changed pairing or upload during a disk read invalidates the detached result', async t => {
  await seed();
  const cache = cold();
  const verify = watch(t);
  const owner = { ...target };
  for (const read of [() => cache.tails.peekChatTail(host, scope, session),
    () => cache.tails.peekHomeMapping(host, scope, bot), () => cache.avatars.peekAvatar(owner)]) {
    profile.cacheIncarnation = 'one';
    const started = Promise.withResolvers(), release = Promise.withResolvers();
    interceptRead(() => { started.resolve(); return release.promise; });
    const late = read();
    await started.promise;
    profile.cacheIncarnation = 'two';
    owner.upload = 'upload:v2';
    release.resolve();
    assert.equal(await late, undefined);
    owner.upload = target.upload;
    interceptRead();
  }
  verify();
});

test('current catalogs remain detached and expired memory thumbnails retain their LRU slot', async t => {
  const warm = await seed();
  const listing = { bots: [{ id: bot, name: 'name' }] };
  await snapshots.write(host, snapshotKind('bots', scope), { listing });
  const verify = watch(t);
  const page = await snapshots.peekSnapshot(host, 'bots', scope);
  page.payload.listing.bots[0].name = 'edited';
  assert.equal((await snapshots.peekSnapshot(host, 'bots', scope)).payload.listing.bots[0].name, 'name');
  t.mock.timers.tick(14 * day);
  assert.equal(await warm.avatars.peekAvatar(target), undefined);
  assert.equal(warm.avatars.memory.size, 1);
  verify();
});

test('v1 alone is never migrated, and even a warm v2 cannot bypass a deletion marker', async t => {
  await snapshots.write(host, snapshotKind('tails', scope), {
    tails: [{ hostId: host, sessionId: session, pairing: scope, epoch: 'E', items, savedAt: start }]
  });
  const cache = cold();
  let verify = watch(t);
  assert.equal(await snapshots.peekSnapshot(host, 'tails', scope), undefined);
  assert.equal(await cache.tails.peekChatTail(host, scope, session), undefined);
  verify();
  await snapshots.write(host, kind, { home: session });
  cache.tails.write(host, session, 'E', items, undefined, bot, scope);
  await cache.tails.flush();
  files.set(marker, Buffer.alloc(0));
  verify = watch(t);
  assert.equal(await snapshots.peekSnapshot(host, 'home', scope, bot), undefined);
  for (const reader of [cache, cold()]) {
    assert.equal(await reader.archive.peekTail(host, scope, session), undefined);
    assert.equal(await reader.tails.peekChatTail(host, scope, session), undefined);
    assert.equal(await reader.tails.peekHomeMapping(host, scope, bot), undefined);
  }
  verify();
});

test('bad tags, substituted ciphertext, invalid sizes and malformed records stay on disk', async t => {
  await seed();
  const cache = cold();
  for (const path of [...files.keys()]) {
    const sealed = files.get(path);
    sealed[sealed.length - 1] ^= 1;
  }
  let verify = watch(t);
  await check(cache, false);
  verify();
  const name = homePath.slice(prefix.length);
  for (const record of [
    { version: 2, savedAt: start, payload: { home: session } },
    { version: 1, savedAt: start, payload: { groups: [] } }
  ]) {
    await snapshots.files.run(async () => {
      assert.ok(await snapshots.files.replace(name, JSON.stringify(record), 1024, () => true));
    });
    verify = watch(t);
    assert.equal(await snapshots.peekSnapshot(host, 'home', scope, bot), undefined);
    verify();
  }
  const other = snapshotKind('home', scope, 'other');
  await snapshots.write(host, other, { home: session });
  files.set(homePath, files.get(prefix + digest(host) + '-' + digest(other)));
  verify = watch(t);
  assert.equal(await snapshots.peekSnapshot(host, 'home', scope, bot), undefined);
  verify();
  for (const [version, pairing] of [[1, scope], [2, 'wrong']]) {
    const tail = { hostId: host, sessionId: session, epoch: 'E', savedAt: start, pairing, items };
    await snapshots.files.run(async () => {
      assert.ok(await snapshots.files.replace(chatPath.slice(prefix.length), JSON.stringify({ version, tail }), 1024, () => true));
    });
    verify = watch(t);
    assert.equal(await cache.tails.peekChatTail(host, scope, session), undefined);
    verify();
  }
  for (const size of [28, 1024 * 1024 + 1]) {
    for (const path of files.keys()) files.set(path, Buffer.alloc(size));
    verify = watch(t);
    const read = t.mock.method(fs, 'read');
    await check(cache, false);
    assert.equal(read.mock.callCount(), 0);
    read.mock.restore();
    verify();
  }
});

test('saving a changed reading position fences an already pending tail peek', async () => {
  const { tails } = await seed();
  const gate = Promise.withResolvers();
  const occupied = snapshots.files.run(() => gate.promise);
  const late = tails.peekChatTail(host, scope, session);
  const revision = tails.peekRevision;
  const point = { epoch: 'E', follow: false, itemId: 'm', part: 0, offset: -42, previous: '', next: '' };
  tails.savePosition(host, scope, session, point);
  tails.savePosition(host, scope, session, point);
  gate.resolve();
  await occupied;
  assert.equal(tails.peekRevision, revision + 1);
  assert.equal(await late, undefined);
  await tails.flush();
  assert.equal((await tails.peekChatTail(host, scope, session)).position.offset, -42);
});

test('ordinary work serializes peeks, queued removal or clear immediately fences all readers', async t => {
  for (const action of ['remove', 'forget', 'invalidate', 'clear', 'disable']) {
    files.clear();
    cold();
    const cache = await seed();
    const gate = Promise.withResolvers();
    const occupied = snapshots.files.run(() => gate.promise);
    const verify = watch(t);
    const read = t.mock.method(fs, 'read');
    const late = cache.tails.peekChatTail(host, scope, session);
    await tick();
    assert.equal(read.mock.callCount(), 0);
    const barrier = {
      remove: () => cache.archive.remove(host, scope, session),
      forget: () => cache.archive.forget(host),
      invalidate: () => snapshots.invalidate(host, kind),
      clear: () => snapshots.clearAll(),
      disable: () => snapshots.setEnabled(false)
    }[action]();
    let done = false;
    const missed = check(cache, false).then(() => { done = true; });
    await tick();
    assert.ok(done, action);
    assert.equal(read.mock.callCount(), 0);
    verify();
    gate.resolve();
    await occupied;
    await missed;
    assert.equal(await late, undefined);
    await barrier;
    read.mock.restore();
  }
});

test('failed marker creation and failed clear both fail closed without a peek retry', async t => {
  const cache = await seed();
  const openFile = t.mock.method(fs, 'open', async () => { throw Error('no space'); });
  await assert.rejects(cache.archive.remove(host, scope, session));
  openFile.mock.restore();
  assert.ok(files.has(chatPath) && !files.has(marker));
  let verify = watch(t);
  assert.equal(await cache.tails.peekChatTail(host, scope, session), undefined);
  verify();
  const unlink = t.mock.method(fs, 'unlink', async () => { throw Error('locked'); });
  await assert.rejects(snapshots.clearAll());
  unlink.mock.restore();
  verify = watch(t);
  await check(cache, false);
  verify();
});

test('expiration while reading rejects every late result without filling memory', async t => {
  await seed();
  const cache = cold();
  const verify = watch(t);
  for (const read of reads(cache)) {
    t.mock.timers.setTime(start + 14 * day - 1);
    const started = Promise.withResolvers(), release = Promise.withResolvers();
    interceptRead(() => { started.resolve(); return release.promise; });
    const late = read();
    await started.promise;
    t.mock.timers.tick(1);
    release.resolve();
    assert.equal(await late, undefined);
    interceptRead();
  }
  assert.deepEqual(cache.tails.pages(), []);
  assert.equal(cache.avatars.memory.size, 0);
  assert.equal(snapshots.homeTarget(host, scope, bot), undefined);
  verify();
});

test('clear during a read discards already opened data before the queued deletion', async t => {
  await seed();
  const cache = cold();
  const started = Promise.withResolvers(), release = Promise.withResolvers();
  interceptRead(() => { started.resolve(); return release.promise; });
  const verify = watch(t);
  const late = cache.tails.peekChatTail(host, scope, session);
  await started.promise;
  const clear = snapshots.removeHost(host);
  await check(cache, false);
  verify();
  release.resolve();
  assert.equal(await late, undefined);
  await clear;
  assert.equal(files.size, 0);
  assert.deepEqual(cache.tails.pages(), []);
});

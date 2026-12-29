import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { setImmediate as tick } from 'node:timers/promises';
import { crc32, deflateSync } from 'node:zlib';
import ts from 'typescript';
import { files, times, interceptRead } from './platform/sealed.mjs';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { SharedCatalog } from '../entry/src/main/ets/app/SharedCatalog.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { toBase64 } from '../entry/src/main/ets/protocol/Bytes.ets';
import { botAvatarAppearance } from '../entry/src/main/ets/ui/models/BotAvatar.ets';
import { avatarPng, botAvatars } from '../entry/src/main/ets/storage/BotAvatarCache.ets';
import { pairingScope, snapshots, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import {
  AVATAR_DISK_LIMIT, AVATAR_MEMORY_LIMIT, AVATAR_EDGE, AVATAR_PNG_BYTES, AVATAR_UPLOAD_BYTES, CACHE_AGE_MS
} from '../entry/src/main/ets/storage/CachePolicy.ets';

const profile = { hostId: 'private-host', publicKeyB64: 'public', name: 'desktop', cacheIncarnation: 'first' };
const identity = pairingScope(profile);
const target = { hostId: profile.hostId, identity, botId: 'private-bot', upload: 'upload:v1' };
const bot = { id: target.botId, name: 'Test', avatar: target.upload, folderWorkspaceId: 'room' };
const kind = snapshotKind('bots', identity);
function pngByte(value) {
  function chunk(type, data) {
    const part = Buffer.alloc(12 + data.length);
    part.writeUInt32BE(data.length);
    part.write(type, 4);
    data.copy(part, 8);
    part.writeUInt32BE(crc32(part.subarray(4, -4)), part.length - 4);
    return part;
  }
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'),
    chunk('IHDR', Buffer.from('00000001000000010800000000', 'hex')),
    chunk('IDAT', deflateSync(Buffer.from([0, value]))), chunk('IEND', Buffer.alloc(0))]).toString('base64');
}
const png = pngByte(17), changed = pngByte(201);
const copy = async source => toBase64(source.bytes);
const flush = () => snapshots.files.run(async () => {});
function cold() {
  snapshots.bind('');
  snapshots.bind('/avatars');
}
function makeRpc(owner, handler) {
  const session = { connectionEpoch: 1, state: ConnectionState.Connected, call: handler };
  const rpc = new RuntimeRpc(session, {});
  rpc.bindCatalog(new SharedCatalog(), owner.hostId, owner.identity);
  return { rpc, session };
}
test.beforeEach(async () => {
  await flush();
  interceptRead();
  files.clear();
  times.clear();
  cold();
  await snapshots.setEnabled(true);
});

test('cold offline HomeBots restores only allowed appearances, including old records without avatar fields', async () => {
  const listing = { bots: [
    { ...bot, avatar: 'mascot:G1', avatarColor: '#1f2126', avatarOutfit: 'hard-hat' },
    { ...bot, id: 'emoji', avatar: '👩🏽‍💻' }, { ...bot, id: 'photo' }, { id: 'old', name: 'Legacy' },
    ...['data:image/png;base64,xx', 'file:///private', 'https://example.org', 'mascot:../A1', 'upload:',
      'upload:../x', 'upload:' + 'a'.repeat(154), 'abc\n', '🦊'.repeat(13), { uri: 'x' }].map((avatar, i) =>
      ({ ...bot, id: 'bad' + i, avatar, avatarColor: '#aa1100ff', avatarOutfit: '../../outside' }))
  ] };
  await snapshots.write(target.hostId, kind, { listing });
  cold();
  let rows;
  const home = new HomeBots({ rpcFor: () => assert.fail('offline') }, result => { rows = result; });
  home.sync([{ profile, connectionEpoch: 0, state: ConnectionState.Idle }]);
  await tick();
  assert.equal(rows.length, listing.bots.length);
  assert.ok(rows.every(r => r.stale && !r.unread));
  const appearance = rows.map(r => botAvatarAppearance(r.bot, r.hostId));
  assert.deepEqual([appearance[0].mascot, appearance[0].outfit, appearance[0].color], ['G1', 'hard-hat', '#1f2126']);
  assert.deepEqual(appearance.slice(1, 4).map(a => a.upload || a.text), ['👩🏽‍💻', target.upload, 'L']);
  for (const { bot } of rows.slice(4)) {
    assert.deepEqual([bot.avatar, bot.avatarColor, bot.avatarOutfit], [undefined, undefined, undefined]);
  }
  assert.equal(home.cacheStats().snapshotHits, 1);
  home.sync([{ profile: { ...profile, cacheIncarnation: 'replacement' }, connectionEpoch: 0,
    state: ConnectionState.Idle }]);
  await tick();
  assert.deepEqual(rows, []);
  assert.equal(home.cacheStats().misses, 1);
  home.stop();
});

test('more than three uploads coalesce through conversion, survive encrypted cold restore, and reject wrong owners', async () => {
  let calls = 0, conversions = 0;
  const { rpc } = makeRpc(target, async method => {
    assert.equal(method, 'bots.avatar.read');
    calls++;
    return { png };
  });
  const targets = Array.from({ length: 9 }, (_, i) => ({ ...target, botId: target.botId + i }));
  const resize = async source => { conversions++; return copy(source); };
  const all = await Promise.all([...targets, ...targets].map(owner => botAvatars.fetch(owner, rpc, resize)));
  assert.ok(all.every(value => value === png));
  assert.deepEqual([calls, conversions], [9, 9]);
  await flush();
  assert.equal(files.size, 9);
  for (const [file, bytes] of files) {
    assert.ok(!file.includes(target.hostId) && !file.includes(target.botId) && !file.includes(target.upload));
    assert.ok(!bytes.includes(png));
  }
  let reads = 0;
  interceptRead(() => reads++);
  for (const owner of targets) assert.equal(await botAvatars.read(owner), png);
  assert.equal(reads, 0);
  cold();
  const first = targets[0];
  assert.deepEqual(await Promise.all([botAvatars.read(first), botAvatars.read(first)]), [png, png]);
  assert.equal(reads, 1);
  const other = { ...first, hostId: 'other' };
  const replaced = { ...first, identity: pairingScope({ ...profile, cacheIncarnation: 'new' }) };
  for (const owner of [other, replaced, { ...first, botId: 'wrong' }, { ...first, upload: 'upload:v2' }]) {
    assert.equal(await botAvatars.read(owner), undefined);
  }
  for (const owner of [other, replaced]) {
    assert.equal(await botAvatars.fetch(owner, rpc, resize), undefined);
  }
  assert.equal(calls, 9);
  const second = makeRpc(other, async () => ({ png: changed }));
  await botAvatars.fetch(other, second.rpc, copy);
  await flush();
  await snapshots.removeHost(target.hostId);
  cold();
  assert.equal(await botAvatars.read(first), undefined);
  assert.equal(await botAvatars.read(other), changed);
});

test('invalid input, over-budget thumbnails, failed decoder and a mismatched upload never pollute the store', async () => {
  let reply, conversions = 0;
  const { rpc } = makeRpc(target, async () => reply);
  function dimensions(width, height) {
    const bytes = Buffer.from(png, 'base64');
    bytes.writeUInt32BE(width, 16);
    bytes.writeUInt32BE(height, 20);
    return bytes.toString('base64');
  }
  for (const raw of ['ZmFrZQ==', 'iVBORw0KGgoA', png + 'junk', png.slice(0, -8), dimensions(0, 0),
    dimensions(1, 2), dimensions(2001, 2001), 'iVBORw0KGgo' + 'A'.repeat(AVATAR_UPLOAD_BYTES * 2)]) {
    reply = { png: raw };
    assert.equal(await botAvatars.fetch(target, rpc, async () => { conversions++; return png; }), undefined);
  }
  assert.equal(conversions, 0);
  reply = { png, avatar: 'upload:v2' };
  assert.equal(await botAvatars.fetch(target, rpc, copy), undefined);
  reply = { png };
  for (const resize of [async () => { throw Error('decode'); }, async () => 'bad', async () => dimensions(129, 129)]) {
    assert.equal(await botAvatars.fetch(target, rpc, resize), undefined);
  }
  await flush();
  assert.equal(files.size, 0);
  assert.equal(await botAvatars.read(target), undefined);
  assert.equal(await botAvatars.fetch(target, rpc, copy), png);
});

test('opt-out, cache clear, unpair and epoch change fence conversions, including after re-enable', async () => {
  for (const action of ['disable', 'clear', 'forget', 'epoch']) {
    const { rpc, session } = makeRpc(target, async () => ({ png }));
    const gate = Promise.withResolvers(), started = Promise.withResolvers();
    const result = botAvatars.fetch(target, rpc, async () => { started.resolve(); return gate.promise; });
    await started.promise;
    if (action === 'disable') {
      await snapshots.setEnabled(false);
      assert.equal(await botAvatars.fetch(target, rpc, copy), png);
      await snapshots.setEnabled(true);
    } else if (action === 'clear') await snapshots.clearAll();
    else if (action === 'forget') await snapshots.removeHost(target.hostId);
    else session.connectionEpoch++;
    gate.resolve(png);
    assert.equal(await result, undefined);
    await flush();
    assert.equal(await botAvatars.read(target), undefined);
    assert.equal(files.size, 0);
  }
});

test('avatar memory and disk are bounded, touches preserve recent entries and cannot extend TTL', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 1700000000000 });
  const { rpc } = makeRpc(target, async () => ({ png }));
  const owner = i => ({ ...target, botId: 'bot' + i });
  for (let i = 0; i < AVATAR_DISK_LIMIT; i++) {
    await botAvatars.fetch(owner(i), rpc, copy);
    await flush();
    t.mock.timers.tick(100);
  }
  let reads = 0;
  interceptRead(() => reads++);
  await botAvatars.read(owner(AVATAR_DISK_LIMIT - AVATAR_MEMORY_LIMIT));
  assert.equal(reads, 0);
  await botAvatars.read(owner(0));
  assert.equal(reads, 1);
  t.mock.timers.tick(100);
  await botAvatars.fetch(owner(AVATAR_DISK_LIMIT), rpc, copy);
  await flush();
  assert.equal(files.size, AVATAR_DISK_LIMIT);
  cold();
  assert.equal(await botAvatars.read(owner(1)), undefined);
  assert.equal(await botAvatars.read(owner(0)), png);
  t.mock.timers.tick(CACHE_AGE_MS);
  assert.equal(await botAvatars.read(owner(0)), undefined);
  cold();
  assert.equal(await botAvatars.read(owner(AVATAR_DISK_LIMIT)), undefined);
});

// Execute the component's lifecycle and request handlers with an ImageKit stand-in.
function component(service) {
  const text = readFileSync(new URL('../entry/src/main/ets/ui/BotAvatar.ets', import.meta.url), 'utf8');
  const source = text.slice(text.indexOf('const DEFAULT_AVATAR_SIZE'), text.indexOf('  build()'))
    .replace('@Component', '').replace('export struct', 'class').replace(/@\w+(\('.*?'\))? /g, '') + '}';
  const js = ts.transpile(source, { target: ts.ScriptTarget.ES2022 });
  const image = {
    createImageSource: bytes => ({ release: async () => {}, createPixelMap: async () =>
      ({ bytes, released: false, async release() { this.released = true; } }) }),
    createImagePacker: () => ({ packToData: async pixels => pixels.bytes, release: async () => {} })
  };
  const deps = { image, botAvatarAppearance, botAvatars, ConnectionState, snapshots, pairingScope, avatarPng,
    AVATAR_EDGE, AVATAR_PNG_BYTES, toBase64 };
  return Object.assign(Function(...Object.keys(deps), js + ';return new BotAvatar();')(...Object.values(deps)),
    { service, bot, hostId: profile.hostId });
}

test('same epoch ready publication retries a transient miss only once, clear never triggers an immediate refetch', async () => {
  let notify, calls = 0;
  const host = { profile, state: ConnectionState.Connected };
  const { rpc, session } = makeRpc(target, async () => ({ png: ++calls < 3 ? null : png }));
  const cell = component({ getHostSnapshot: () => host, rpcFor: () => rpc,
    observeHosts(listener) { notify = listener; listener(); return () => {}; } });
  cell.aboutToAppear();
  await tick();
  assert.equal(calls, 1);
  for (let i = 0; i < 4; i++) {
    notify();
    await tick();
  }
  assert.equal(calls, 2);
  assert.equal(cell.picture, undefined);
  session.connectionEpoch++;
  notify();
  await tick();
  assert.ok(cell.picture);
  await snapshots.clearAll();
  notify();
  await tick();
  assert.equal(calls, 3);
  assert.equal(cell.picture, undefined);
  assert.equal(files.size, 0);
  cell.aboutToDisappear();
});

test('mounted avatar retries on ready, keeps a hot offline picture, rejects late A after version B and clears on unpair', async () => {
  let notify, calls = 0;
  const host = { profile, state: ConnectionState.Idle };
  const gate = Promise.withResolvers();
  const { rpc } = makeRpc(target, async () => ++calls === 1 ? gate.promise : { png: changed });
  const service = {
    getHostSnapshot: () => host, rpcFor: () => rpc,
    observeHosts(listener) { notify = listener; listener(); return () => { notify = undefined; }; }
  };
  const cell = component(service);
  cell.aboutToAppear();
  await tick();
  assert.equal(calls, 0);
  host.state = ConnectionState.Connected;
  notify();
  await tick();
  assert.equal(calls, 1);
  cell.bot = { ...bot, avatar: 'upload:v2' };
  cell.syncAvatar();
  await tick();
  const picture = cell.picture;
  assert.equal(toBase64(new Uint8Array(picture.bytes)), changed);
  gate.resolve({ png });
  await tick();
  assert.equal(cell.picture, picture);
  host.state = ConnectionState.Reconnecting;
  notify();
  assert.equal(cell.picture, picture);
  cell.aboutToDisappear();
  assert.ok(picture.released);
  assert.equal(notify, undefined);
  await flush();
  cold();
  cell.aboutToAppear();
  await tick();
  assert.equal(toBase64(new Uint8Array(cell.picture.bytes)), changed);
  assert.equal(calls, 2);
  host.profile = { ...profile, cacheIncarnation: 'other' };
  notify();
  assert.equal(cell.picture, undefined);
  await tick();
  assert.equal(cell.picture, undefined);
  host.profile = profile;
  notify();
  await tick();
  assert.ok(cell.picture);
  await snapshots.removeHost(target.hostId);
  assert.equal(cell.picture, undefined);
  cell.aboutToDisappear();
});

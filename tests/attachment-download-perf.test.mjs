import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { registerHooks } from 'node:module';
import test from 'node:test';
import { setImmediate as tick } from 'node:timers/promises';
import { V2Cipher } from '../entry/src/main/ets/crypto/FrameCipher.ets';
import { decodeCanonicalBase64, fromBase64, toBase64 } from '../entry/src/main/ets/protocol/Bytes.ets';
import { ATTACHMENT_RANGE_BYTES as range, ATTACHMENT_READ } from '../entry/src/main/ets/rpc/ChatMedia.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { util } from './platform/arkts.mjs';

const path = '/host/agent-session-attachments/01234567-89ab-cdef-0123-456789abcdef/output.hap';
const snapshot = 'a'.repeat(64);
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

test('strict Base64 accepts only canonical encodings, including all possible padded final sextets', () => {
  for (const text of ['', 'AA==', 'AAE=', 'AAEC', '+///', '/w==', '//8=']) {
    assert.deepEqual(Buffer.from(fromBase64(text)), Buffer.from(text, 'base64'));
  }
  for (const text of ['A', 'AA', 'AAA', 'AAAA=', '=AAA', 'A=AA', 'AA=A', 'A===', '====', 'AA==AAAA',
    'AA==\r\n  ', 'A AA', 'AAA\n', 'A\tA=', 'AA\u00a0A', '汉AAA', '-_AA', 'AA*A', 'AA\0A']) {
    assert.throws(() => fromBase64(text), /Invalid base64/);
  }
  for (let i = 0; i < alphabet.length; i++) {
    for (const [text, mask] of [['A' + alphabet[i] + '==', 15], ['AA' + alphabet[i] + '=', 3]]) {
      if (i & mask) assert.throws(() => fromBase64(text), /padding/);
      else assert.equal(Buffer.from(fromBase64(text)).toString('base64'), text);
    }
  }
});

test('native Base64 round-trips small and large buffers without re-encoding decoded bytes', t => {
  const encode = t.mock.method(util.Base64Helper.prototype, 'encodeToStringSync');
  for (const length of [...Array.from({ length: 65 }, (_, i) => i), range, range + 1, 1024 * 1024 + 1]) {
    const bytes = randomBytes(length);
    const text = toBase64(bytes);
    const before = encode.mock.callCount();
    assert.ok(Buffer.from(decodeCanonicalBase64(text)).equals(bytes));
    assert.ok(Buffer.from(fromBase64(text)).equals(bytes));
    assert.equal(encode.mock.callCount(), before);
  }
});

test('openText rejects noncanonical padding before consuming the authenticated frame counter', () => {
  const keys = { mobileToDesktop: randomBytes(32), desktopToMobile: randomBytes(32), sessionId: randomBytes(32) };
  const sender = new V2Cipher(keys);
  const receiver = new V2Cipher(keys, false);
  const frame = sender.sealText('x');
  assert.match(frame, /[^=]=$/);
  const bad = frame.slice(0, -2) + alphabet[alphabet.indexOf(frame.at(-2)) | 1] + '=';
  assert.throws(() => receiver.openText(bad), /padding/);
  assert.equal(receiver.openText(frame), 'x');
  assert.throws(() => receiver.openText(frame), /counter/);
});

function page(data, offset, length) {
  const bytes = data.subarray(offset, offset + length);
  return { size: data.length, snapshot, bytesRead: bytes.length, contentBase64: bytes.toString('base64'),
    eof: offset + bytes.length === data.length };
}

// A manually advanced clock and individually released RPCs keep ordering independent of machine load.
function start(data, write) {
  const pending = new Map();
  const calls = [], writes = [], progress = [];
  let time = 0, active = true, requested = 0;
  const session = {
    connectionEpoch: 12, state: ConnectionState.Connected,
    async call(method, params, timeout, extend) {
      calls.push(method);
      assert.equal(timeout, 15000);
      if (method === 'status.get') return { runtimeId: 'host', capabilities: [ATTACHMENT_READ] };
      assert.equal(method, 'agentSessionAttachment.readTextChunk');
      assert.equal(extend, false);
      const index = requested++;
      assert.deepEqual(params, { path, length: range, offset: index * range,
        ...(index ? { expectedSnapshot: snapshot } : {}) });
      const wait = Promise.withResolvers();
      pending.set(index, wait);
      assert.ok(pending.size <= 2);
      try {
        return await wait.promise;
      } finally {
        pending.delete(index);
      }
    }
  };
  const rpc = new RuntimeRpc(session, {});
  const done = rpc.downloadAttachment(path, 'host', 12, () => active, async bytes => {
    writes.push(Buffer.from(bytes));
    return write ? write(bytes, writes.length) : bytes.length;
  }, (received, size) => progress.push([received, size]), () => time);
  return {
    done, calls, writes, progress, pending,
    cancel() { active = false; },
    reply(index, elapsed = 1, patch = {}) {
      time += elapsed;
      pending.get(index).resolve({ ...page(data, index * range, range), ...patch });
    }
  };
}

test('15,081,013 bytes need 58 aligned ranges, with a single full first read and two host checks', async () => {
  assert.equal(range, 262143);
  assert.equal(range % 3, 0);
  const data = randomBytes(15081013);
  const count = Math.ceil(data.length / range);
  assert.equal(count, 58);
  assert.equal(Math.ceil(count / 2), 29); // If both slots were available from the start.
  const f = start(data);
  const rounds = 1 + Math.ceil((count - 1) / 2);
  for (let i = 0; i < rounds; i++) {
    await tick();
    const indices = [...f.pending.keys()];
    assert.equal(indices.length, i === 0 || i === rounds - 1 ? 1 : 2);
    for (const index of indices.reverse()) f.reply(index);
  }
  assert.equal(await f.done, data.length);
  assert.deepEqual(f.calls, ['status.get', ...Array(count).fill('agentSessionAttachment.readTextChunk'), 'status.get']);
  assert.ok(Buffer.concat(f.writes).equals(data));
  assert.deepEqual(f.progress, Array.from({ length: count }, (_, i) =>
    [Math.min((i + 1) * range, data.length), data.length]));
});

test('exact multiples and both padded tails round-trip without an extra EOF request', async () => {
  for (const [tail, padding] of [[0, ''], [1, '=='], [2, '=']]) {
    const data = randomBytes(2 * range + tail);
    const f = start(data);
    await tick();
    f.reply(0);
    await tick();
    assert.deepEqual([...f.pending.keys()], tail ? [1, 2] : [1]);
    const last = page(data, (tail ? 2 : 1) * range, range);
    assert.equal(last.contentBase64.match(/=*$/)[0], padding);
    f.reply(1);
    if (tail) f.reply(2);
    assert.equal(await f.done, data.length);
    assert.ok(Buffer.concat(f.writes).equals(data));
  }
});

test('4000 ms stays serial, 3999 ms opens two slots, slow replies drain the window before it reopens', async () => {
  const f = start(Buffer.alloc(7 * range));
  await tick();
  assert.deepEqual([...f.pending.keys()], [0]);
  f.reply(0, 4000);
  await tick();
  assert.deepEqual([...f.pending.keys()], [1]);
  f.reply(1, 3999);
  await tick();
  assert.deepEqual([...f.pending.keys()], [2, 3]);
  f.reply(2, 4000);
  await tick();
  assert.deepEqual([...f.pending.keys()], [3]);
  f.reply(3, 1);
  await tick();
  assert.deepEqual([...f.pending.keys()], [4]);
  f.reply(4, 1);
  await tick();
  assert.deepEqual([...f.pending.keys()], [5, 6]);
  f.reply(5);
  f.reply(6);
  assert.equal(await f.done, 7 * range);
});

test('an early later reply waits for the preceding reply and asynchronous write', async () => {
  const data = randomBytes(3 * range);
  const gate = Promise.withResolvers();
  const f = start(data, (bytes, n) => n === 2 ? gate.promise : bytes.length);
  await tick();
  f.reply(0);
  await tick();
  f.reply(2);
  await tick();
  assert.equal(f.writes.length, 1);
  f.reply(1);
  await tick();
  assert.equal(f.writes.length, 2);
  assert.deepEqual(f.progress, [[range, data.length]]);
  gate.resolve(range);
  assert.equal(await f.done, data.length);
  assert.ok(Buffer.concat(f.writes).equals(data));
});

test('a fast head refills one slot while its sibling is still in flight', async () => {
  const f = start(Buffer.alloc(4 * range));
  await tick();
  f.reply(0);
  await tick();
  f.reply(1);
  await tick();
  assert.deepEqual([...f.pending.keys()], [2, 3]);
  f.reply(3);
  f.reply(2);
  assert.equal(await f.done, 4 * range);
});

test('invalid or canceled later reply stops immediately while the preceding request is still pending', async () => {
  for (const [patch, code] of [
    [{ snapshot: 'b'.repeat(64) }, 'attachment_changed'], [{ size: 1 }, 'attachment_changed'],
    [{ bytesRead: 0 }, 'attachment_incomplete'], [{ eof: false }, 'attachment_incomplete'],
    [{ contentBase64: 'AB==' }, 'attachment_incomplete'], [{ contentBase64: 'AAA=' }, 'attachment_incomplete'],
    [{ contentBase64: 'AAAAAA==' }, 'attachment_incomplete'], [null, 'canceled']
  ]) {
    const f = start(Buffer.alloc(2 * range + 1));
    await tick();
    f.reply(0);
    await tick();
    if (!patch) f.cancel();
    f.reply(2, 1, patch);
    await assert.rejects(f.done, { code });
    f.reply(1);
    await tick();
    assert.equal(f.writes.length, 1);
    assert.equal(f.progress.length, 1);
    assert.equal(f.calls.length, 4);
  }
});

test('either sibling can fail first without another read, write or unhandled rejection', async t => {
  const unhandled = [];
  const record = error => unhandled.push(error);
  process.on('unhandledRejection', record);
  t.after(() => process.off('unhandledRejection', record));
  for (const first of [1, 2]) {
    const f = start(Buffer.alloc(6 * range));
    await tick();
    f.reply(0);
    await tick();
    const original = new RpcError('timeout', 'first failure');
    f.pending.get(first).reject(original);
    await assert.rejects(f.done, error => error === original);
    f.pending.get(3 - first).reject(new Error('late failure'));
    await tick();
    assert.equal(f.calls.length, 4);
    assert.equal(f.writes.length, 1);
    assert.deepEqual(unhandled, []);
  }
});

test('failure during an earlier write waits for that write to settle and stops refilling the queue', async () => {
  const gate = Promise.withResolvers();
  const f = start(Buffer.alloc(5 * range), (bytes, n) => n === 2 ? gate.promise : bytes.length);
  await tick();
  f.reply(0);
  await tick();
  f.reply(1);
  await tick();
  const failure = new Error('failed sibling');
  f.pending.get(2).reject(failure);
  await tick();
  gate.resolve(range);
  await assert.rejects(f.done, error => error === failure);
  assert.equal(f.writes.length, 2);
  assert.equal(f.progress.length, 1);
  assert.equal(f.calls.length, 4);
});

test('fallback image reads concatenate full aligned ranges and only the tail has padding', async () => {
  const data = randomBytes(2 * range + 2);
  const requests = [];
  const rpc = new RuntimeRpc({ async call(method, params) {
    if (method === 'agentSessionAttachment.read') throw new RpcError('read', 'file_too_large');
    assert.equal(method, 'agentSessionAttachment.readTextChunk');
    requests.push([params.offset, params.length, params.expectedSnapshot]);
    return page(data, params.offset, params.length);
  } }, {});
  const uri = await rpc.readChatImage('worktree', path.replace('.hap', '.png'), () => true);
  assert.ok(uri === 'data:image/png;base64,' + data.toString('base64'));
  assert.deepEqual(requests, [[0, 1, undefined], [0, range, snapshot], [range, range, snapshot],
    [2 * range, range, snapshot]]);
});

test('cache writes reuse full buffers, isolate subviews and sync both files after a 1 MiB copy loop', async t => {
  const shim = 'data:text/javascript,export const fileIo={},picker={},fileUri={},window={},systemShare={},uniformTypeDescriptor={}';
  const kits = ['@kit.ArkUI', '@kit.CoreFileKit', '@kit.ShareKit', '@kit.ArkData'];
  const hook = registerHooks({
    resolve(specifier, context, next) {
      return kits.includes(specifier) ? { shortCircuit: true, url: shim } : next(specifier, context);
    }
  });
  t.after(() => hook.deregister());
  const { fileIo, picker, window } = await import(shim);
  const { transferAttachment } = await import('../entry/src/main/ets/ui/AttachmentSave.ets');
  const uri = 'file://docs/output.hap';
  window.getLastWindow = async () => ({ isWindowShowing: () => true });
  picker.DocumentSaveOptions = class {};
  picker.DocumentViewPicker = class { async save() { return [uri]; } };
  const full = new Uint8Array(randomBytes(range));
  const backing = new Uint8Array(randomBytes(20));
  const views = [...Array(8).fill(full), backing.subarray(0, 7), backing.subarray(10)];
  const source = Buffer.concat(views);
  const cache = [], destination = [], reads = [], checks = [];
  let offset = 0, saved;
  Object.assign(fileIo, {
    OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2 },
    async listFile() { return []; }, async mkdir() {}, async rmdir() {}, async close() {},
    async open(target) { return { fd: target === uri ? 'dest' : 'cache' }; },
    async write(fd, buffer) {
      if (fd === 'cache') cache.push(buffer);
      else destination.push(Buffer.from(new Uint8Array(buffer)));
      return buffer.byteLength;
    },
    async read(fd, buffer) {
      reads.push(buffer);
      const count = saved.copy(new Uint8Array(buffer), 0, offset, offset + buffer.byteLength);
      offset += count;
      return count;
    },
    async fsync(fd) {
      checks.push('sync ' + fd);
      if (fd === 'cache') saved = Buffer.concat(cache.map(buffer => Buffer.from(buffer)));
    },
    async stat(fd) {
      checks.push('stat ' + fd);
      return { size: fd === 'cache' ? saved.length : Buffer.concat(destination).length };
    }
  });
  const rpc = { async downloadAttachment(_path, _host, _epoch, _active, write) {
    let size = 0;
    for (const bytes of views) size += await write(bytes);
    return size;
  } };
  await transferAttachment({ cacheDir: '/cache' }, { rpc, path, active: () => true, progress() {}, targetStarted() {} });
  assert.ok(cache.slice(0, 8).every(buffer => buffer === full.buffer));
  assert.notEqual(cache[8], backing.buffer);
  assert.notEqual(cache[9], backing.buffer);
  assert.ok(saved.equals(source));
  assert.deepEqual(reads.map(buffer => buffer.byteLength), [1024 * 1024, 1024 * 1024, 9]);
  assert.equal(reads[0], reads[1]);
  assert.ok(Buffer.concat(destination).equals(source));
  assert.deepEqual(checks, ['sync cache', 'stat cache', 'stat dest', 'sync dest', 'stat dest']);
});

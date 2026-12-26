import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import test from 'node:test';
import {
  botAttachmentFile, botAttachmentImages, extractBotItemAttachments, uniqueBotFiles
} from '../entry/src/main/ets/rpc/BotItemAttachments.ets';
import { botItemNoteUpdate } from '../entry/src/main/ets/rpc/BotItemMail.ets';
import { ATTACHMENT_READ, ATTACHMENT_RANGE_BYTES } from '../entry/src/main/ets/rpc/ChatMedia.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { botItemDecisions, readDecisionPage } from '../entry/src/main/ets/ui/models/BotItemDecisions.ets';

const uuid = '01234567-89ab-CDEF-0123-456789abcdef';
const root = '/host/agent-session-attachments/' + uuid + '/';
const path = root + '构建.hap';
const win = 'C:\\Orca 测试\\agent-session-attachments\\' + uuid + '\\包 @ 1.hap';
const unc = '\\\\server\\共享\\agent-session-attachments\\' + uuid + '\\构建.hap';
const image = { path: root + '视图.png', name: '视图.png', bytes: 30 };
const comment = '完成\n\n@"' + win + '"\n@' + path + "\n@'" + unc + "'\n@" + path;
const extract = extractBotItemAttachments;

test('desktop quoting, POSIX, drive and UNC references retain Unicode and distinct paths, not duplicates', () => {
  assert.deepEqual(extract(comment), { cleanText: '完成', files: [
    { path: win, name: '包 @ 1.hap', isPasteText: false },
    { path, name: '构建.hap', isPasteText: false },
    { path: unc, name: '构建.hap', isPasteText: false }
  ] });
  const name = 'A "test" 的\'附件.hap';
  const text = '@"' + root + name.replaceAll('"', '\\"') + '"\n@' + root + 'orca-paste-123.txt';
  assert.deepEqual(extract(text).files, [
    { path: root + name, name, isPasteText: false },
    { path: root + 'orca-paste-123.txt', name: 'orca-paste-123.txt', isPasteText: true }
  ]);
  assert.equal(extract('第一行\n\n@' + path + '\n\n第二行').cleanText, '第一行\n\n第二行');
  assert.equal(extract('前 @' + path + ' 后').cleanText, '前 后');
  assert.deepEqual(extract('@"未结束\n@' + path), { cleanText: '@"未结束', files: [botAttachmentFile(path)] });
  assert.equal(uniqueBotFiles([extract(comment), extract('@' + path)]).length, 3);
});

test('ordinary mentions, links, traversal, temporary files, directories and oversized tokens stay literal', () => {
  const rejected = [
    'person@domain.com', '@src/app.ets', '@/tmp/test.hap', '@C:\\dir\\app.hap', '@' + path.slice(1),
    '@' + root, '@' + root + '.', '@' + root + '..', '@' + root + 'file/child',
    '@' + root + '.upload.part', '@' + root + 'abc.upload.part', '@' + root + 'a\0b',
    '@"' + root + 'a\tb"', '@' + root + 'a\x7f', '@' + path.replace(uuid, 'not-a-uuid'),
    '@/tmp/..' + path, '@' + win.replace('Orca 测试', '..'), '@' + root + 'folder\\file',
    'https://example.com/@' + path, '@https://example.com' + path, '@file://' + path,
    '@//example.com' + path, '@"' + path + '"/child', '@"' + path, "@'" + path, '@' + root + 'x'.repeat(4097),
    '@"' + root + 'x'.repeat(8200) + '"'
  ];
  for (const text of rejected) assert.deepEqual(extract(text), { cleanText: text, files: [] });
  assert.deepEqual(extract('看 @src/a 与 https://example.org\n@' + path).cleanText, '看 @src/a 与 https://example.org');
  assert.ok(botAttachmentFile('C:' + path));
  const limit = root + 'x'.repeat(4096 - root.length);
  assert.ok(botAttachmentFile(limit));
  assert.equal(botAttachmentFile(limit + 'x'), undefined);
});

test('note images and raw entries survive projection, while display and offline cache omit attachment paths', async () => {
  const entries = [{ uid: 'A', number: 7, event: 'commented', text: comment, images: [image] }];
  const update = botItemNoteUpdate(entries, 'bot');
  assert.deepEqual(update.items[0].entries[0].images, [image]);
  assert.equal(update.items[0].entries[0].text, comment);
  assert.match(update.detail, /完成/);
  assert.doesNotMatch(update.detail + update.subject, /agent-session-attachments/);
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('h', 'c', 'e', [{ itemId: 'n', revision: 1, sequence: 1, body: {
    kind: 'bot-item-note', by: 'bot', entries
  } }]);
  await cache.flush();
  assert.doesNotMatch(saved, /agent-session-attachments|视图.png|"entries"/);
  assert.deepEqual(botAttachmentImages([image, image, { path }, { path: 'https://host/view.png' }]), [image]);
});

const item = { uid: 'old-7', number: 7, owner: { botId: 'b' }, status: 'done', question: null };
const event = { id: 'e1', kind: 'commented', actor: { kind: 'bot' }, data: { text: comment, images: [image] } };
test('numeric owner.show resolves old Done to its real UID, preserving data.images on earlier pages', async () => {
  const calls = [];
  const rpc = new RuntimeRpc({ call: async (method, params) => {
    assert.equal(method, 'bots.items.owner.show');
    calls.push(params);
    return params.before ? { item, events: [event] } : { item, events: [], earlierCursor: 'e2' };
  } }, {});
  const read = (before, id) => rpc.readBotItem(id, before, 'b');
  const first = await readDecisionPage('7', 'b', read, () => true);
  assert.equal(first.item.uid, 'old-7');
  const merged = await readDecisionPage(first.item.uid, 'b', read, () => true, first);
  assert.deepEqual(merged.events[0].data.images, [image]);
  assert.deepEqual(calls, [
    { botId: 'b', item: '7', newest: true, before: undefined },
    { botId: 'b', item: 'old-7', newest: true, before: 'e2' }
  ]);
  for (const invalid of [{ number: 8 }, { owner: { botId: 'x' } }, { uid: '  ' }, { uid: 7 }]) {
    assert.equal(await readDecisionPage('7', 'b', async () => ({ item: { ...item, ...invalid }, events: [] }),
      () => true), undefined);
  }
});

test('questions keep images and files, pinning the resolved UID even when the next page has the same number', async () => {
  const waiting = { ...item, status: 'needs_you', waitingAsk: 'e1',
    question: { eventId: 'e1', text: comment, images: [image], decisions: [{ question: '发吗？', replies: [] }] } };
  const ask = botItemDecisions(waiting);
  assert.equal(ask.context, '完成');
  assert.deepEqual(ask.images, [image]);
  assert.equal(ask.files.length, 3);
  const ids = [];
  const result = await readDecisionPage('7', 'b', async (before, id) => {
    ids.push(id);
    return before ? { item: { ...waiting, uid: 'reused-7' }, events: [event] } :
      { item: waiting, events: [], earlierCursor: 'e2' };
  }, () => true);
  assert.deepEqual(ids, ['7', 'old-7']);
  assert.equal(result, undefined);
});

const data = Buffer.from(Array.from({ length: 600001 }, (_, index) => (index * 31) % 256));
const snapshot = '0123456789abcdef'.repeat(4);
const status = { runtimeId: 'runtime', capabilities: [ATTACHMENT_READ] };
function fixture(options = {}) {
  const chunks = [], progress = [], requests = [];
  let checks = 0;
  const session = {
    state: ConnectionState.Connected, connectionEpoch: 12,
    async call(method, params, timeout, extend) {
      if (method === 'status.get') return options.status?.(checks++) ?? status;
      assert.equal(method, 'agentSessionAttachment.readTextChunk');
      assert.equal(timeout, 15000);
      assert.equal(extend, false);
      const { offset, length } = params;
      const bytes = data.subarray(offset, offset + length);
      requests.push(params);
      const page = { snapshot, size: data.length, bytesRead: bytes.length, contentBase64: bytes.toString('base64'),
        eof: offset + bytes.length === data.length };
      options.mutate?.(page, requests.length, session);
      return page;
    }
  };
  const rpc = new RuntimeRpc(session, {});
  const download = () => rpc.downloadAttachment(options.path ?? path, 'runtime', 12,
    options.active ?? (() => true), async bytes => {
      chunks.push(Buffer.from(bytes));
      return options.write?.(bytes) ?? bytes.length;
    }, (received, size) => progress.push([received, size]));
  return { rpc, requests, progress, download, chunks };
}

test('600,001 raw binary bytes including NUL round-trip serially with a pinned snapshot and exact writes', async () => {
  const f = fixture();
  assert.equal(ATTACHMENT_RANGE_BYTES, 196608);
  assert.equal(await f.download(), data.length);
  assert.deepEqual(Buffer.concat(f.chunks), data);
  assert.deepEqual(f.requests, [0, 196608, 393216, 589824].map(offset =>
    ({ path, offset, length: 196608, ...(offset ? { expectedSnapshot: snapshot } : {}) })));
  assert.deepEqual(f.progress, [196608, 393216, 589824, data.length].map(n => [n, data.length]));
});

test('invalid path, absent capability and stale runtime fail before the first file request', async () => {
  for (const [options, code] of [
    [{ path: '/private/other.hap' }, 'invalid_path'],
    [{ status: () => ({ runtimeId: 'runtime' }) }, 'attachment_unsupported'],
    [{ status: () => ({ ...status, runtimeId: 'other' }) }, 'disconnected']
  ]) {
    const f = fixture(options);
    await assert.rejects(f.download(), { code });
    assert.equal(f.requests.length, 0);
  }
  const changed = fixture({ status: n => n ? { ...status, runtimeId: 'other' } : status });
  await assert.rejects(changed.download(), { code: 'disconnected' });
});

test('reject malformed or changed snapshots, oversize, short, empty, corrupt, out-of-bounds and inconsistent replies', async () => {
  for (const [at, patch, code] of [
    [1, { snapshot: snapshot.toUpperCase() }, 'attachment_changed'],
    [1, { snapshot: 'a'.repeat(63) }, 'attachment_changed'],
    [2, { snapshot: 'b'.repeat(64) }, 'attachment_changed'],
    [2, { size: data.length + 1 }, 'attachment_changed'],
    [1, { size: 52428801 }, 'attachment_size'], [1, { size: -1 }, 'attachment_size'],
    [1, { bytesRead: 0, contentBase64: '' }], [2, { bytesRead: 1, contentBase64: 'AA==' }],
    [1, { bytesRead: 196609 }], [1, { contentBase64: 'AA==' }], [1, { contentBase64: '*'.repeat(262144) }],
    [1, { eof: true }], [4, { eof: false }], [4, { bytesRead: 10178 }],
    [4, { contentBase64: 'A'.repeat(13569) + 'B==' }]
  ]) {
    const f = fixture({ mutate: (page, n) => { if (at === n) Object.assign(page, patch); } });
    await assert.rejects(f.download(), { code: code ?? 'attachment_incomplete' });
    assert.equal(f.chunks.length, at - 1);
  }
});

test('cancellation during RPC or write, disconnect, epoch changes and partial writes stop before further reads', async () => {
  let active = true;
  const pending = fixture({ active: () => active, mutate: () => { active = false; } });
  await assert.rejects(pending.download(), { code: 'canceled' });
  assert.equal(pending.chunks.length, 0);
  active = true;
  const writing = fixture({ active: () => active, write: () => { active = false; } });
  await assert.rejects(writing.download(), { code: 'canceled' });
  assert.equal(writing.requests.length, 1);
  assert.equal(writing.progress.length, 0);
  for (const change of [{ connectionEpoch: 13 }, { state: ConnectionState.Idle }]) {
    const f = fixture({ mutate: (_, n, session) => Object.assign(session, change) });
    await assert.rejects(f.download(), { code: 'disconnected' });
    assert.equal(f.chunks.length, 0);
  }
  const short = fixture({ write: bytes => bytes.length - 1 });
  await assert.rejects(short.download(), { code: 'attachment_write' });
  assert.equal(short.requests.length, 1);
});

// Keep the device-only shims local to this suite. Exercise the actual cache, picker and share code.
const kit = {};
globalThis.attachmentTestKit = kit;
const hooks = registerHooks({
  resolve(specifier, context, next) {
    if (['@kit.ArkUI', '@kit.CoreFileKit', '@kit.ShareKit', '@kit.ArkData'].includes(specifier)) {
      return { url: 'attachment-test:' + specifier, shortCircuit: true };
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (url.startsWith('attachment-test:')) {
      return { format: 'module', shortCircuit: true, source:
        'export const { fileIo, picker, fileUri, systemShare, uniformTypeDescriptor, window } = globalThis.attachmentTestKit;' };
    }
    return next(url, context);
  }
});
const destination = 'file://docs/download/saved.hap';
const context = { cacheDir: '/cache' };
let device;
kit.fileIo = {
  OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 2 },
  async listFile() { return []; },
  async mkdir(dir) {
    assert.match(dir, /^\/cache\/orca-share-\d+-[a-f0-9-]+$/);
    device.dir = dir;
  },
  async rmdir(dir) {
    assert.equal(dir, device.dir);
    device.cleaned = true;
  },
  async open(target, mode) {
    assert.ok(target === destination || target === device.dir + '/构建.hap');
    const fd = target === destination ? 'dest' : 'cache';
    assert.equal(device.open.has(fd), false);
    if (fd === 'dest') assert.equal(mode, 1);
    device.open.add(fd);
    return { fd };
  },
  async read(fd, buffer) {
    assert.equal(fd, 'cache');
    const count = device.cache.copy(new Uint8Array(buffer), 0, device.offset, device.offset + buffer.byteLength);
    device.offset += count;
    return count;
  },
  async write(fd, buffer) {
    assert.ok(device.open.has(fd));
    assert.ok(buffer.byteLength <= 196608);
    if (device.fault === 'space') throw Object.assign(new Error('disk'), { code: 13900025 });
    const count = buffer.byteLength - (device.fault === 'short' && fd === 'dest' ? 1 : 0);
    device[fd] = Buffer.concat([device[fd], Buffer.from(buffer, 0, count)]);
    if (device.fault === 'exit' && fd === 'dest') device.active = false;
    return count;
  },
  async fsync(fd) { assert.ok(device.open.has(fd)); },
  async stat(fd) { return { size: device[fd].length }; },
  async close({ fd }) {
    assert.equal(device.open.delete(fd), true);
    if (device.fault === 'close' && fd === 'dest') throw new Error('close failed');
  }
};
kit.window = { getLastWindow: async () => ({ isWindowShowing: () => device.fault !== 'background' }) };
kit.picker = {
  DocumentSaveOptions: class {},
  DocumentViewPicker: class {
    constructor(host) { assert.equal(host, context); }
    async save(options) {
      assert.deepEqual(options.newFileNames, ['构建.hap']);
      assert.equal(device.open.size, 0);
      assert.deepEqual(device.cache, data);
      device.picked = true;
      return device.fault === 'cancel' ? [] : [destination];
    }
  }
};
kit.fileUri = { getUriFromPath: local => 'file://' + local };
kit.uniformTypeDescriptor = { getUniformDataTypeByFilenameExtension: () => '' };
kit.systemShare = {
  SharedData: class { constructor(options) { device.share = options; } },
  ShareController: class {
    async show(host) {
      assert.equal(host, context);
      assert.equal(device.open.size, 0);
      assert.deepEqual(device.cache, data);
    }
  }
};
const { attachmentName, attachmentProblem, transferAttachment } =
  await import('../entry/src/main/ets/ui/AttachmentSave.ets');
hooks.deregister();
delete globalThis.attachmentTestKit;

function transfer(fault, share = false) {
  device = { fault, active: true, open: new Set(), offset: 0, cache: Buffer.alloc(0),
    dest: fault === 'exists' ? Buffer.from('keep') : Buffer.alloc(0) };
  const f = fixture({ mutate: (page, n) => { if (fault === 'snapshot' && n === 2) page.snapshot = 'b'.repeat(64); } });
  return transferAttachment(context, { rpc: f.rpc, path, runtimeId: 'runtime', connectionEpoch: 12,
    active: () => device.active, progress: () => {}, share });
}

test('save uses a sanitized basename, completely closed cache, then byte-exact authorized document and cleanup', async () => {
  assert.equal(attachmentName('.'.repeat(3) + '/危\\险:?*.hap'), '_危_险___.hap');
  const long = attachmentName('📥'.repeat(500) + '.hap');
  assert.ok(Buffer.byteLength(long) <= 255 && long.endsWith('.hap'));
  await transfer();
  assert.deepEqual(device.dest, data);
  assert.equal(device.open.size, 0);
  assert.equal(device.cleaned, true);
});

test('picker cancellation, stale page, disk, destination, close and snapshot failures never report success', async () => {
  for (const [fault, code] of [['cancel', 'canceled'], ['exit', 'canceled'], ['space', 13900025],
    ['short', 'attachment_write'], ['close', 'attachment_write'], ['snapshot', 'attachment_changed'],
    ['exists', 'attachment_exists'], ['background', 'background']]) {
    await assert.rejects(transfer(fault), error => {
      assert.equal(error.code, code, fault);
      if (fault === 'space') assert.match(attachmentProblem(error, false), /空间不足/);
      return true;
    });
    if (['snapshot', 'space', 'background'].includes(fault)) assert.equal(device.picked, undefined);
    if (fault === 'exists') assert.equal(device.dest.toString(), 'keep');
    if (fault === 'cancel') assert.equal(device.dest.length, 0);
    if (fault === 'exit') assert.equal(device.dest.length, ATTACHMENT_RANGE_BYTES);
    assert.equal(device.cleaned, true, fault);
    assert.equal(device.open.size, 0, fault);
  }
});

test('share hands off the verified cache URI with a generic UTD and retains it until deferred cleanup', async t => {
  let cleanup;
  t.mock.method(globalThis, 'setTimeout', (callback, ms) => {
    assert.ok(ms >= 60000);
    cleanup = callback;
  });
  await transfer(undefined, true);
  assert.equal(device.picked, undefined);
  assert.deepEqual(device.share, { title: '构建.hap', utd: 'general.file', uri: 'file://' + device.dir + '/构建.hap' });
  assert.equal(device.cleaned, undefined);
  cleanup();
  assert.equal(device.cleaned, true);
});

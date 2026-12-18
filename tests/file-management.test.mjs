import test from 'node:test';
import assert from 'node:assert/strict';
import { WorkspaceRpc } from '../entry/src/main/ets/rpc/WorkspaceRpc.ets';
import { safeFilePath, copyName, diskSignature, editablePreview, fileCapability } from '../entry/src/main/ets/rpc/FileOperations.ets';

const caps = ['files.mutation-ownership.v1', 'files.mobile-write-if-unchanged.v1', 'files.write.identical-noop.v1',
  'files.mobile-explorer-mutations.v1', 'files.upload.staged.v1'];
const owned = { worktree: 'id:first', expectedExecutionHostId: 'local' };
function setup(answer = () => ({ ok: true }), capabilities = caps) {
  const calls = [];
  const session = { connectionEpoch: 7, current: true, rpcAtEpoch(epoch) {
    if (epoch !== this.connectionEpoch) throw Object.assign(new Error('Connection changed'), { code: 'disconnected' });
    return this;
  }, async call(method, params) {
    calls.push([method, params]);
    return answer(method, params, session);
  } };
  const files = new WorkspaceRpc(session).files('id:first', 7, capabilities, () => session.current);
  return { files, calls, session };
}

test('file mutations reject traversal, ambiguous names and nested leaf input before RPC', async () => {
  const { files, calls } = setup();
  for (const path of ['', '.', '..', 'a/../b', '/etc', 'a//b', 'x\\y', 'C:dir', 'x\0', 'file:stream',
    'con.txt', '.Git/config', 'foo/bar.', 'a/.. ', 'a/\u202eexe', 'x'.repeat(256)]) {
    assert.equal(safeFilePath(path), false, path);
    await assert.rejects(files.save(path, 'a', 'b'), { code: 'invalid_path' });
  }
  await assert.rejects(files.mutate('rename', '', 'a/b', 'c', false));
  await assert.rejects(files.mutate('delete', '../out', 'name', 'name', true));
  await assert.rejects(files.mutate('delete', '', 'other', 'target', true));
  await assert.rejects(files.mutate('copy', '', 'new', 'folder', true));
  assert.deepEqual(calls, []);
  assert.equal(safeFilePath('代码/测试 文件.md'), true);
  assert.equal(copyName('.env'), '.env copy');
  assert.equal(copyName('a.b.txt'), 'a.b copy.txt');
});

test('explorer calls pin local execution and scope both ends to the displayed directory', async () => {
  const { files, calls } = setup();
  for (const kind of ['file', 'folder', 'rename', 'copy']) await files.mutate(kind, 'dir', 'new', 'old', false);
  await files.mutate('delete', 'dir', 'old', 'old', true);
  assert.deepEqual(calls, [
    ['files.createFile', { ...owned, relativePath: 'dir/new' }],
    ['files.createDir', { ...owned, relativePath: 'dir/new' }],
    ['files.rename', { ...owned, oldRelativePath: 'dir/old', newRelativePath: 'dir/new' }],
    ['files.copy', { ...owned, sourceRelativePath: 'dir/old', destinationRelativePath: 'dir/new' }],
    ['files.delete', { ...owned, relativePath: 'dir/old', recursive: true }]
  ]);
});

test('unsafe previews and old runtimes remain read-only', async () => {
  for (const file of [{}, { truncated: true }, { isImage: true }, { isBinary: true }, { content: '�' },
    { content: 'x\0' }, { content: 'x'.repeat(120001) }]) {
    assert.equal(editablePreview(file.content === undefined && Object.keys(file).length ? { content: 'abc', ...file } : file), false);
  }
  assert.equal(editablePreview({ content: '' }), true);
  for (const missing of caps.slice(0, 3)) {
    const partial = caps.filter(cap => cap !== missing);
    assert.equal(fileCapability(partial, 'edit'), false);
    const { files, calls } = setup(undefined, partial);
    await assert.rejects(files.save('a', '', 'b'), { code: 'method_not_found' });
    assert.equal(calls.length, 0);
  }
  const { files, calls } = setup(undefined, []);
  await assert.rejects(files.mutate('file', '', 'new', '', false));
  await assert.rejects(files.upload('a', 0, async () => new Uint8Array(), () => {}));
  assert.equal(calls.length, 0);
});

test('guarded save hashes original UTF-16 units and never replaces a stale baseline', async () => {
  assert.equal(diskSignature(''), '811c9dc5-50c5d1f-0');
  assert.equal(diskSignature('\ud800'), diskSignature('�'));
  const { files, calls } = setup();
  await files.save('a', 'hello', 'hello');
  await files.save('a', '你好😀\r\n', 'edited');
  assert.deepEqual(calls, [['files.writeIfUnchanged', { ...owned, relativePath: 'a', content: 'edited',
    diskPrecondition: { expectedSignature: '64b8a4d0-e0faae5e-6', requireLosslessUtf8: true } }]]);
  for (const diskConflict of ['changed', 'missing', 'not-utf8', 'unknown']) {
    const conflict = setup(() => ({ ok: false, diskConflict }));
    await assert.rejects(conflict.files.save('a', 'old', 'new'), { code: diskConflict === 'unknown' ? 'protocol' : diskConflict });
    assert.deepEqual(conflict.calls.map(([m]) => m), ['files.writeIfUnchanged']);
  }
});

test('late save receipts cannot mark a draft saved in a replaced session or workspace', async () => {
  for (const change of ['workspace', 'epoch', 'connection']) {
    const { files, calls } = setup((_method, _params, session) => {
      if (change === 'workspace') session.current = false;
      if (change === 'epoch') session.connectionEpoch++;
      if (change === 'connection') session.rpcAtEpoch = () => ({});
      return { ok: true };
    });
    await assert.rejects(files.save('a', 'old', 'draft'), { code: 'disconnected' });
    await assert.rejects(files.mutate('delete', '', 'a', 'a', false), { code: 'disconnected' });
    assert.equal(calls.length, 1);
  }
});

test('ambiguous replies and oversized writes fail closed', async () => {
  const { files, calls } = setup(() => ({}));
  await assert.rejects(files.save('a', 'old', 'new'), { code: 'protocol' });
  await assert.rejects(files.mutate('folder', '', 'docs', '', false), { code: 'refused' });
  await assert.rejects(files.save('a', 'old', '测'.repeat(200000)), { code: 'too_large' });
  await assert.rejects(files.upload('a', 50 * 1024 * 1024 + 1), { code: 'too_large' });
  assert.equal(calls.length, 2);
});

function staged(method) { return method === 'files.uploadBegin' ? { saveId: 'ticket' } : { ok: true }; }
test('empty and multi-chunk uploads preserve offsets, exact bytes and destination', async () => {
  for (const size of [0, 384 * 1024 + 3]) {
    const { files, calls } = setup(staged);
    let sent = 0;
    await files.upload('dir/name', size, async n => new Uint8Array(Math.min(n, size - sent)).fill(255), n => sent = n);
    assert.deepEqual(calls[0], ['files.uploadBegin', { ...owned, relativePath: 'dir/name', totalBytes: size }]);
    const chunks = calls.slice(1, -1);
    assert.deepEqual(chunks.map(([, p]) => p.offset), size ? [0, 384 * 1024] : []);
    assert.deepEqual(Buffer.concat(chunks.map(([, p]) => Buffer.from(p.contentBase64, 'base64'))), Buffer.alloc(size, 255));
    assert.deepEqual(calls.at(-1), ['files.uploadCommit', { saveId: 'ticket' }]);
  }
});

test('workspace switches, reconnects, short and growing sources cannot commit', async () => {
  for (const mode of ['switch', 'reconnect', 'short', 'growth']) {
    const { files, calls, session } = setup(staged);
    await assert.rejects(files.upload('dir/a', 1, async () => {
      if (mode === 'switch') session.current = false;
      if (mode === 'reconnect') session.connectionEpoch++;
      return new Uint8Array(mode === 'short' ? 0 : 1);
    }, () => {}));
    const methods = calls.map(([m]) => m);
    assert.equal(methods.includes('files.uploadCommit'), false);
    assert.equal(methods.includes('files.saveAbort'), mode !== 'reconnect');
    if (mode === 'switch' || mode === 'reconnect') await assert.rejects(files.save('a', '', 'x'), { code: 'disconnected' });
  }
});

test('upload collision and missing commit acknowledgement never trigger automatic retry or overwrite', async () => {
  for (const message of ['already exists', 'timeout']) {
    const { files, calls } = setup(method => {
      if (method === 'files.uploadCommit') throw new Error(message);
      return staged(method);
    });
    await assert.rejects(files.upload('a', 0, async () => new Uint8Array(), () => {}), { message });
    assert.deepEqual(calls.map(([m]) => m), ['files.uploadBegin', 'files.uploadCommit', 'files.saveAbort']);
  }
});

test('sharing checks chunk size and final metadata and cancels on workspace change', async () => {
  for (const mode of ['ok', 'short', 'changed', 'switch']) {
    let reads = 0;
    const { files, session } = setup(method => {
      if (method === 'files.stat') return { size: 2, isDirectory: false, mtime: mode === 'changed' ? ++reads : 1 };
      assert.equal(method, 'files.readChunk');
      return { contentBase64: 'AP8=', bytesRead: mode === 'short' ? 1 : 2, eof: true };
    });
    const download = files.download('a.bin', async data => {
      assert.deepEqual([...data], [0, 255]);
      if (mode === 'switch') session.current = false;
    });
    if (mode === 'ok') await download;
    else await assert.rejects(download);
  }
});

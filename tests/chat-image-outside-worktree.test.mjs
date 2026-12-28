import assert from 'node:assert/strict';
import test from 'node:test';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ChatImageReads, allowedChatImageSource, chatImageKey, readScopedChatImage }
  from '../entry/src/main/ets/ui/models/ChatImageReads.ets';
import { chatSections, parseMarkdown } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';

const uuid = '123e4567-e89b-12d3-a456-426614174000';
const folder = 'folder:' + uuid;
const worktree = 'id:' + folder;
const root = 'C:\\Users\\xuyus\\.orca\\bots\\orcanext';
const outside = 'D:\\ProgramData\\HarmonyProjects\\审阅版\\foo.png';
const attachment = 'C:\\Orca\\agent-session-attachments\\' + uuid + '\\foo.png';
const preview = { isImage: true, mimeType: 'image/png', content: 'AAEC' };
const data = 'data:image/png;base64,AAEC';
const active = () => true;
const label = { type: 'text', text: 'Viewed image', presentation: 'image-operation' };

function viewed(path, type = 'image-ref', role = 'assistant') {
  return chatSections({ kind: 'message', role, blocks: [label, { type, path }] }).at(-1)?.media;
}

function fixture(reply = () => preview) {
  const calls = [];
  const rpc = new RuntimeRpc({ async call(method, params) {
    calls.push([method, params]);
    return method === 'worktree.show' ? { worktree: { id: folder, path: root } } : reply();
  } });
  const reads = new ChatImageReads({
    read: (id, current) => readScopedChatImage(rpc, id.worktreeId, id.source, current, id.allowOutsideWorktree),
    decode: async uri => ({ pixel: { uri }, bytes: 4 }),
    release() {}
  });
  function request(media) {
    const id = { hostId: 'host', connectionEpoch: 1, sessionId: 'chat', worktreeId: folder,
      source: media.source, allowOutsideWorktree: media.allowOutsideWorktree };
    return new Promise(resolve => reads.request(id, true, true, { onLoaded: resolve, onFailed: () => resolve(null) }));
  }
  return { rpc, calls, request };
}

test('Viewed image passes the original absolute path with exactly one Bot folder selector', async () => {
  for (const type of ['image-ref', 'image']) {
    const media = viewed(outside, type);
    assert.equal(media.allowOutsideWorktree, true);
    for (const tree of [folder, worktree]) {
      const { rpc, calls } = fixture();
      assert.equal(await readScopedChatImage(rpc, tree, media.source, active, media.allowOutsideWorktree), data);
      assert.deepEqual(calls, [['files.readChatImage', { worktree, path: outside }]]);
    }
  }
});

test('the same path in prose and tables has no image access, even beside a trusted image', async () => {
  const inline = '![preview](' + outside + ')';
  const markdown = inline + '\n\n| Image | Notes |\n|---|---|\n| ' + inline + ' | ![ok](assets/foo.png) |';
  const sections = chatSections({ kind: 'message', role: 'assistant', blocks: [
    label, { type: 'image-ref', path: outside }, { type: 'text', text: markdown, allowOutsideWorktree: true }
  ] });
  assert.equal(sections[1].media.allowOutsideWorktree, true);
  assert.equal(sections[2].media, undefined);
  const [prose, table] = parseMarkdown(sections[2].detail);
  assert.equal(prose.kind, 'paragraph');
  const [blocked, relative] = table.table.rows[0];
  assert.equal(blocked.image, undefined);
  assert.equal(relative.image.source, 'assets/foo.png');
  assert.equal(relative.image.allowOutsideWorktree, undefined);
  const { rpc, calls } = fixture();
  assert.equal(await readScopedChatImage(rpc, worktree, outside, active), '');
  assert.deepEqual(calls, [['worktree.show', { worktree }]]);
});

test('only structured assistant image operations grant access, regardless of wire flags or path names', async () => {
  const { rpc, calls } = fixture();
  const ordinary = chatSections({ kind: 'message', role: 'assistant', blocks: [
    label, { type: 'text', text: 'Other content' }, { type: 'image-ref', path: outside, allowOutsideWorktree: true }
  ] }).at(-1).media;
  for (const media of [ordinary, viewed(outside, 'image-ref', 'user'), viewed(outside, 'image', 'tool')]) {
    assert.notEqual(media.allowOutsideWorktree, true);
    assert.equal(await readScopedChatImage(rpc, folder, media.source, active, media.allowOutsideWorktree), '');
  }
  const screenshot = 'C:\\Temp\\orca-browser-screenshots\\' + uuid + '-screenshot.png';
  assert.equal(await readScopedChatImage(rpc, folder, screenshot, active, false), '');
  assert.equal(await readScopedChatImage(rpc, folder, outside, active, 'true'), '');
  assert.equal(await readScopedChatImage(rpc, '', outside, active, true), '');
  assert.equal(await readScopedChatImage(rpc, folder, outside, () => false, true), '');
  assert.deepEqual(calls.map(([method]) => method), Array(5).fill('worktree.show'));
});

test('untrusted reads never join a trusted in-flight image or reuse it after completion', async () => {
  const pending = Promise.withResolvers();
  const { calls, request } = fixture(() => pending.promise);
  const trusted = viewed(outside);
  const untrusted = { source: outside };
  assert.notEqual(chatImageKey(trusted), chatImageKey(untrusted));
  assert.equal(chatImageKey(untrusted), chatImageKey({ source: outside, allowOutsideWorktree: false }));
  const first = request(trusted);
  const duplicate = request(trusted);
  const blocked = request(untrusted);
  pending.resolve(preview);
  assert.equal((await first).uri, data);
  assert.equal(await duplicate, await first);
  assert.equal(await blocked, null);
  assert.equal(await request(untrusted), null);
  assert.deepEqual(calls, [
    ['files.readChatImage', { worktree, path: outside }],
    ['worktree.show', { worktree }], ['worktree.show', { worktree }]
  ]);
});

test('immutable attachments use their own RPC and keep separate cached pixels for each scope', async () => {
  const { calls, request } = fixture();
  const trusted = viewed(attachment);
  const table = parseMarkdown('| A | B |\n|---|---|\n| ![image](' + attachment + ') | note |')[0];
  const inline = table.table.rows[0][0].image;
  const first = await request(trusted);
  assert.equal(first.uri, data);
  assert.equal(await request(trusted), first);
  const second = await request(inline);
  assert.equal(second.uri, data);
  assert.notEqual(second, first);
  assert.equal(await request(inline), second);
  const read = ['agentSessionAttachment.read', { path: attachment }];
  assert.deepEqual(calls, [read, read]);
});

test('trusted image operations still reject unsafe sources before any RPC', async () => {
  const { rpc, calls } = fixture();
  for (const source of [
    'file:///D:/foo.png', '\\\\server\\share\\foo.png', '//server/share/foo.png',
    '\\\\server\\share\\agent-session-attachments\\' + uuid + '\\foo.png',
    'D:\\bad\u0000name.png', 'D:\\bad\nname.png', 'D:\\foo.png.exe', 'assets/foo.txt', 'D:\\..\\foo.png'
  ]) {
    assert.equal(allowedChatImageSource(source), false, source);
    assert.equal(await readScopedChatImage(rpc, folder, source, active, true), '', source);
  }
  assert.deepEqual(calls, []);
});

test('a failed outside-worktree preview leaves no pending or cached result on retry', async () => {
  let attempts = 0;
  const { calls, request } = fixture(() => {
    if (++attempts === 1) throw new Error('timeout');
    return preview;
  });
  const media = viewed(outside);
  assert.equal(await request(media), null);
  assert.equal((await request(media)).uri, data);
  const read = ['files.readChatImage', { worktree, path: outside }];
  assert.deepEqual(calls, [read, read]);
});

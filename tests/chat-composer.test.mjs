import assert from 'node:assert/strict';
import test from 'node:test';
import { chatImageFile } from '../entry/src/main/ets/ui/models/AttachmentTransfer.ets';
import { botMentionToken, chatReferenceRanges, visibleBotMentions } from '../entry/src/main/ets/ui/models/ChatMentions.ets';
import { workspaceReference } from '../entry/src/main/ets/rpc/WorkspaceRpc.ets';

test('the document picker recognizes image filenames without classifying other documents as images', () => {
  for (const name of ['截图.PNG', 'photo.jpeg', 'photo.heic', 'image.webp', 'page.tiff', 'screen.avif']) {
    assert.equal(chatImageFile(name), true, name);
  }
  for (const name of ['image.png.md', 'README', 'draw.svg', 'screenshot', '']) {
    assert.equal(chatImageFile(name), false, name);
  }
});

test('composer distinguishes selected Bot and file references and leaves incomplete @ text unstyled', () => {
  const bot = botMentionToken('sample', '开发顾问');
  const file = workspaceReference('notes/mobile report.md');
  const raw = '请 ' + bot + ' 看 ' + file + ' 和 @其他';
  const visible = visibleBotMentions(raw);
  assert.deepEqual(chatReferenceRanges(raw, [file, '']).map(range => ({
    label: visible.slice(range.start, range.end), bot: range.bot,
  })), [
    { label: '@开发顾问', bot: true },
    { label: '@"notes/mobile report.md"', bot: false },
  ]);
  assert.equal(chatReferenceRanges('@orcanext.png.bak', ['@orcanext.png']).length, 0);
  assert.deepEqual(chatReferenceRanges(visible, []), []);
});

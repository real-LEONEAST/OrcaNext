import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { interceptRead, files } from './platform/sealed.mjs';
import { Drafts } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { EncryptedDraftStore } from '../entry/src/main/ets/storage/EncryptedDraftStore.ets';
import * as mentions from '../entry/src/main/ets/ui/models/ChatMentions.ets';

const source = readFileSync(new URL('../entry/src/main/ets/ui/ChatRichInput.ets', import.meta.url), 'utf8');
const methods = ['syncReplacement', 'acceptChange', 'didChange', 'handleKey']
  .map(n => source.match(new RegExp('^  private ' + n + '\\([^]*?^  }', 'm'))[0]);
const code = ts.transpile('class Editor {\n' + methods.join('\n') + '\n}', {target: ts.ScriptTarget.ES2022});
const deps = { ...mentions, MESSAGE_INPUT: {fontSize: 16}, FontWeight: {}, $r: x => x,
  KeyType: {Down: 1, Up: 0}, KeyCode: {KEYCODE_ENTER: 3} };
const Editor = Function(...Object.keys(deps), code + '\nreturn Editor;')(...Object.values(deps));
const book = () => {
  const b = new Drafts();
  b.storage = new EncryptedDraftStore('/mock');
  return b;
};
for (const mode of ['commit', 'cancel', 'ordinary', 'preview-commit', 'preview-cancel']) {
  test('late draft never replaces IME input, ' + mode, async () => {
    files.clear();
    const original = book();
    original.chat('h', 's', 'scope').replaceText('prior', 2);
    await original.storage.flush();
    const gate = Promise.withResolvers(), started = Promise.withResolvers();
    interceptRead(() => { started.resolve(); return gate.promise; });
    const b = book(), live = b.chat('h', 's', 'scope');
    const draft = mode.startsWith('preview') ? b.preview('h', 's', 'scope') : live;
    let spans = '', preview = '', sends = 0;
    const writes = [];
    const editor = Object.assign(new Editor(), {
      draft, ready: true, appliedRaw: '', held: new Set(), editable: true, enterAction: 'send',
      onSend: () => sends++, onInput: (raw, caret) => draft.editText(raw, caret),
      input: {getPreviewText: () => ({value: preview}), getSpans: () => [{value: spans}],
        deleteSpans() { spans = ''; writes.push('delete'); }, addTextSpan(s) { spans += s; writes.push(s); },
        getCaretOffset: () => spans.length, setTypingStyle() {}, setCaretOffset() {} }
    });
    editor.syncReplacement();
    writes.length = 0;
    await started.promise;
    if (mode === 'ordinary') spans = '新';
    else {
      preview = spans = 'zhong';
      editor.acceptChange({replacedSpans:[{previewText: preview}]});
      assert.equal(editor.handleKey({type: 1, keyCode: 3}), false);
    }
    editor.didChange();
    gate.resolve();
    await live.loading;
    interceptRead();
    editor.syncReplacement();
    assert.deepEqual(writes, []);
    assert.equal(spans, mode === 'ordinary' ? '新' : 'zhong');
    if (mode !== 'ordinary') {
      preview = '';
      spans = mode.endsWith('cancel') ? '' : '中';
      editor.didChange();
      await Promise.resolve();
      editor.syncReplacement();
    }
    const expected = mode === 'ordinary' ? '新' : mode.endsWith('cancel') ? 'prior' : '中';
    assert.equal(spans, expected);
    assert.equal(live.text, expected);
    assert.deepEqual(writes, mode.endsWith('cancel') ? ['delete', 'prior'] : []);
    assert.equal(sends, 0);
    await b.storage.flush();
    const restored = book().chat('h', 's', 'scope');
    await restored.loading;
    assert.equal(restored.text, expected);
  });
}

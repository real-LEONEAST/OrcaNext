import {readFileSync} from 'node:fs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {fileIo} from '@kit.CoreFileKit';
import {files,times,failRename,interceptRead} from './platform/sealed.mjs';
import {Drafts} from '../entry/src/main/ets/ui/models/DetailState.ets';
import {EncryptedDraftStore} from '../entry/src/main/ets/storage/EncryptedDraftStore.ets';
import {EncryptedSnapshotCache} from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';

const open=()=>{const d=new Drafts();d.storage=new EncryptedDraftStore('/private/files');return d};
const get=async(d=open(),host='h',session='session',scope='a')=>{
  const draft=d.chat(host,session,scope);await draft.loading;return draft;
};
test.beforeEach(()=>{files.clear();times.clear();failRename(false);interceptRead()});
test('typing coalesces, Unicode and caret survive restart; no RPC, queue, grant, attachments or plain text',async t=>{
  t.mock.timers.enable({apis:['Date','setTimeout'],now:1700000000000});
  const d=open(),draft=await get(d),text='第一行\nsecond🙂';
  draft.editText('before');draft.replaceText(text,2);draft.moveCaret(3);
  draft.attachments=[{uri:'private://photo',bytes:new ArrayBuffer(99)}];
  draft.pendingSend={};draft.pendingCommand={};draft.pendingQuestion='ask';
  t.mock.timers.tick(599);assert.equal(files.size,0);
  t.mock.timers.tick(1);await d.storage.flush();
  assert.equal(files.size,1);
  const [path,bytes]=[...files][0];assert.ok(!path.includes('session'));assert.ok(!bytes.includes(text));
  const ordinary=new EncryptedSnapshotCache();ordinary.bind('/private/cache');
  await ordinary.clearAll();await ordinary.setEnabled(false);
  const restored=await get();
  assert.equal(restored.text,text);assert.equal(restored.replacement.caret,3);
  assert.deepEqual(restored.attachments,[]);assert.equal(restored.pendingSend,undefined);
  assert.equal(restored.pendingCommand,undefined);assert.equal(restored.pendingQuestion,'');
  assert.equal((await get(open(),'other')).text,'');assert.equal((await get(open(),'h','session','b')).text,'');
  t.mock.timers.tick(30*86400000);assert.equal((await get()).text,'');assert.equal(files.size,0);
});
test('late read cannot overwrite edits and late send cannot clear a newer same-text version',async()=>{
  const d=open();(await get(d)).editText('old');await d.storage.flush();
  const start=Promise.withResolvers(),gate=Promise.withResolvers();
  interceptRead(()=>{start.resolve();return gate.promise});
  const next=open(),draft=next.chat('h','session','a');await start.promise;
  draft.editText('new');gate.resolve();await draft.loading;assert.equal(draft.text,'new');
  const version=draft.version;draft.replaceText('new');draft.acceptSent(version);
  await next.storage.flush();assert.equal((await get()).text,'new');
  draft.acceptSent(draft.version);await next.storage.flush();assert.equal((await get()).text,'');
});
test('budget, rename failure, unavailable crypto retain all existing valid drafts and current input',async t=>{
  const d=open(),a=await get(d),b=await get(d,'h','bot-live');
  a.editText('A'.repeat(3*1024*1024));await d.storage.flush();
  const original=[...files.values()][0];assert.ok(original);
  b.editText('B'.repeat(1024*1024));await d.storage.flush();
  assert.equal(b.storageFailed,true);assert.equal(b.text.length,1024*1024);assert.equal(files.size,1);
  assert.equal([...files.values()][0],original);assert.equal((await get()).text.length,a.text.length);
  failRename(true);a.editText('changed');await d.storage.flush();assert.equal(a.storageFailed,true);
  failRename(false);const fail=t.mock.method(globalThis,'canIUse',()=>false);
  await d.storage.flush();assert.equal(files.size,1);assert.equal([...files.values()][0],original);
  fail.mock.restore();await d.storage.flush();assert.equal(a.storageFailed,false);assert.equal((await get()).text,'changed');
  assert.equal((await get(open(),'h','bot-live')).text.length,1024*1024);
});
test('delete and re-pair retire writes during fsync, same host and session can start fresh',async t=>{
  const d=open(),draft=await get(d);
  const gate=Promise.withResolvers(),start=Promise.withResolvers();
  t.mock.method(fileIo,'fsync',async()=>{start.resolve();await gate.promise});
  draft.editText('old');const pending=d.storage.flush();await start.promise;
  d.bind('h','b');const clear=d.storage.forget('h');gate.resolve();await pending;await clear;
  assert.equal(files.size,0);assert.equal(draft.retired,true);
  const next=await get(d,'h','session','b');next.editText('next');await d.storage.flush();assert.equal(files.size,1);
  await d.remove('h','session');assert.equal(files.size,0);next.editText('late');await d.storage.flush();assert.equal(files.size,0);
});
test('separate preview cannot resurrect operations or replace newer verified Bot text', async()=>{
  const d=open(),live=await get(d,'h','live');live.editText('existing');await d.storage.flush();
  const other=open(),p=other.preview('h','prior','a');p.editText('typed');
  other.transferPreview('h','live','a',p);assert.equal((await get(other,'h','live')).text,'existing');
  const original=other.chat('h','prior','a');original.pendingSend={};original.attachments=[{}];
  const shadow=other.preview('h','prior','a');assert.equal(shadow.pendingSend,undefined);assert.deepEqual(shadow.attachments,[]);
  await other.storage.flush();
});

test('mounted preview pins only its own live source, persists clears, further edits and retry after cipher recovery', async () => {
  const book = open(), other = await get(book, 'h', 'other');
  other.mounted++;
  const live = await get(book);
  live.replaceText('before');
  await book.storage.flush();
  const preview = book.preview('h', 'session', 'a');
  preview.mounted++;
  for (const text of ['after', '', '重编🙂']) {
    book.trim(1);
    assert.ok(!live.retired);
    preview.editText(text);
    await book.storage.flush();
    book.transferPreview('h', 'session', 'a', preview);
    assert.equal((await get(book)).text, text);
    assert.equal((await get()).text, text);
  }
  failRename(true);
  preview.editText('not yet saved');
  await book.storage.flush();
  assert.equal(preview.storageFailed, true);
  assert.equal((await get()).text, '重编🙂');
  failRename(false);
  await preview.retryStorage();
  assert.equal(preview.storageFailed, false);
  assert.equal((await get()).text, 'not yet saved');
  preview.mounted--;
  preview.releasePreview();
  book.trim(1);
  assert.equal(live.retired, true);
  assert.equal((await get(book)).text, 'not yet saved');
});
test('preview can retry a read, newer user input and changed pairing remain authoritative', async () => {
  const initial = open();
  (await get(initial)).editText('initial');
  await initial.storage.flush();
  const d = open(), can = globalThis.canIUse;
  const preview = d.preview('h', 'session', 'a');
  try {
    globalThis.canIUse = () => false;
    await preview.loading;
    assert.equal(preview.storageFailed, true);
  } finally { globalThis.canIUse = can; }
  await preview.retryStorage();
  assert.equal(preview.text, 'initial');
  assert.equal(preview.storageFailed, false);
  const live = await get(d);
  live.replaceText('trusted');
  preview.editText('late');
  assert.equal(live.text, 'trusted');
  assert.equal(preview.storageFailed, true);
  d.bind('h', 'next');
  assert.equal(preview.retired, true);
  assert.equal(preview.text, '');
  assert.equal(preview.retryStorage, undefined);
  await d.storage.flush();
});

for (const timing of ['before','after','refused']) {
  for (const value of ['', '新输入🙂', 'sent']) {
    test('preview edits cross only the original receipt, timing=' + timing + ' length=' + value.length, async () => {
      const book=open(), source=await get(book);
      source.editText('sent');
      await book.storage.flush();
      const sent = source.pendingVersion = source.version;
      source.pendingSend={body:{text:'sent'}};
      source.busy=true;
      const copy=book.preview('h','session','a');
      copy.mounted++;
      const settle=()=>{
        assert.equal(source.pendingSend.body.text,'sent');
        source.pendingSend=undefined;
        if(timing!=='refused')source.acceptSent(sent);
        source.busy=false;
      };
      if(timing==='after')settle();
      copy.editText('first');
      copy.editText(value, value.length);
      assert.equal(copy.pendingSend,undefined);
      await book.storage.flush();
      assert.equal((await get()).text,value);
      if(timing!=='after')settle();
      book.transferPreview('h','session','a',copy);
      await copy.retryStorage();
      await book.storage.flush();
      assert.equal(copy.storageFailed,false);
      assert.equal((await get(book)).text,value);
      assert.equal((await get()).text,value);
    });
  }
}
test('an unrelated save cannot clear a conflict or make an ABA edit overwrite the verified draft', async()=>{
  const book=open(),source=await get(book);
  source.editText('first');
  source.pendingSend={};
  source.pendingVersion=source.version;
  const copy=book.preview('h','session','a');
  const sent=source.version;
  source.editText('newer');
  source.editText('first');
  source.pendingSend=undefined;
  source.acceptSent(sent);
  copy.editText('uncommitted');
  await book.storage.flush();
  await copy.retryStorage();
  assert.ok(copy.storageFailed && copy.previewConflict);
  assert.equal(copy.text,'uncommitted');
  assert.equal((await get()).text,'first');
});
test('failed save after a linked edit can be retried from the visible editor after acknowledgement', async()=>{
  const book=open(),source=await get(book);
  source.editText('sent');
  await book.storage.flush();
  const sent=source.pendingVersion=source.version;
  source.pendingSend={};
  const copy=book.preview('h','session','a');
  copy.editText('edited',2);
  source.pendingSend=undefined;
  source.acceptSent(sent);
  failRename(true);
  await book.storage.flush();
  assert.equal(copy.storageFailed,true);
  failRename(false);
  await copy.retryStorage();
  const reboot=await get();
  assert.deepEqual([copy.storageFailed,reboot.text,reboot.caret],[false,'edited',2]);
});

test('a failed draft unlink survives restart and ordinary clear, unrelated drafts remain encrypted and readable',async t=>{
  const book=open(),a=await get(book);
  a.editText('draft-a');await book.storage.flush();
  const first=[...files.keys()][0];
  (await get(book,'h','b')).editText('draft-b');await book.storage.flush();
  const other=[...files.keys()].find(key=>key!==first);
  const untouched=files.get(other);
  const unlink=fileIo.unlink;
  let denied=true;
  t.mock.method(fileIo,'unlink',async key=>{
    if(key===first&&denied)throw Error('denied');
    await unlink(key);
  });
  await assert.rejects(book.remove('h','session'));
  assert.ok(a.retired);
  const cache=new EncryptedSnapshotCache();cache.bind('/private/cache');
  await cache.clearAll();await cache.setEnabled(false);
  assert.equal(files.size,3);
  const reboot=open(), blocked=await get(reboot);
  assert.ok(blocked.storageFailed);
  assert.equal(blocked.text,'');
  assert.equal((await get(reboot,'h','b')).text,'draft-b');
  denied=false;
  const retry=open();
  await retry.storage.flush();
  assert.equal(files.size,1);
  assert.equal(files.get(other),untouched);
  assert.equal((await get(retry)).text,'');
});

for(const action of ['clear','accepted'])test('restarting after failed unlink never restores '+action+' text',async t=>{
  const book=open(),source=await get(book);
  source.editText('do not restore');
  await book.storage.flush();
  const name=[...files.keys()][0];
  const unlink=fileIo.unlink;
  t.mock.method(fileIo,'unlink',async key=>{
    if(key===name)throw Error('temporarily busy');
    return unlink(key);
  });
  const copy=book.preview('h','session','a');
  if(action==='clear')copy.editText('');
  else source.acceptSent(source.version);
  await book.storage.flush();
  assert.equal(source.storageFailed,true);
  assert.equal(source.text,'');
  if(action==='clear')assert.equal(copy.storageFailed,true);
  assert.ok(files.has(name));
  t.mock.restoreAll();
  const reboot=await get();
  assert.equal(reboot.text,'');
  assert.equal(files.size,0);
});

test('an overlapping editor must not keep the accepted version or turn a subsequent new edit into a conflict',async()=>{
  const book=open(),live=await get(book);
  live.editText('old');await book.storage.flush();
  const copy=book.preview('h','session','a');
  assert.equal(copy.text,'old');
  live.acceptSent(live.version);
  await book.storage.flush();
  assert.equal(copy.text,'');
  assert.deepEqual(copy.replacement,{raw:'',caret:0});
  copy.editText('later');
  await book.storage.flush();
  assert.equal(copy.storageFailed,false);
  assert.equal((await get()).text,'later');
});

test('preview does not report a pending save as failed, actual failure exposes working retry',async()=>{
  const ui=readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets',import.meta.url),'utf8');
  const branch=ui.match(/^      if \(this\.draft\.storageFailed\) \{[^]*?^      }/m)[0];
  const render=Function('Notice','localized','$r',branch.replace('Notice({','return Notice({'));
  const book=open(),source=await get(book);
  source.editText('sent');
  await book.storage.flush();
  const sent=source.pendingVersion=source.version;
  source.pendingSend={};
  const copy=book.preview('h','session','a');
  const notice=()=>render.call({draft:copy},x=>x,x=>x,x=>x);
  copy.editText('new');
  assert.equal(notice(),undefined);
  source.pendingSend=undefined;
  source.acceptSent(sent);
  failRename(true);
  await book.storage.flush();
  assert.equal(notice().title,'app.string.draft_storage_error');
  failRename(false);
  notice().onAction();
  await book.storage.flush();
  assert.equal(notice(),undefined);
  assert.equal((await get()).text,'new');
});

for(const action of ['compact','clear'])for(const outcome of ['confirm','deny','pending']){
  test('new preview and restart survive '+action+' '+outcome,async()=>{
    const d=open(),live=await get(d);
    live.editText('/'+action);await d.storage.flush();
    live.busy=true;
    const version=live.commandVersion=live.version;
    live.pendingCommand={command:action};
    const copy=d.preview('h','session','a');
    copy.editText('new');await d.storage.flush();
    assert.equal(d.preview('h','session','a').text,'new');
    if(outcome!=='pending')live.pendingCommand=undefined;
    if(outcome==='confirm')live.acceptSent(version);
    live.busy=false;
    assert.equal(copy.holdPreview(),false);
    assert.equal(live.text,'new');
    assert.equal((await get()).text,'new');
    copy.editText('');await d.storage.flush();
    assert.equal((await get()).text,'');
  });
}

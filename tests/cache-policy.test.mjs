import test from 'node:test';
import assert from 'node:assert/strict';
import {ChatTailCache} from '../entry/src/main/ets/storage/ChatTailCache.ets';
import {CHAT_NETWORK_PAGE_SIZE} from '../entry/src/main/ets/storage/CachePolicy.ets';
import {ChatTimeline} from '../entry/src/main/ets/ui/models/ChatTimeline.ets';

test('retention uses the newest 200 useful items, UTF-8 bytes and no network fill', () => {
  const cache = new ChatTailCache();
  assert.equal(CHAT_NETWORK_PAGE_SIZE,50);
  for (const large of [false,true]) {
    const rows = Array.from({length:250},(_,i)=>({itemId:'m'+i,sequence:i,revision:1,
      body:{kind:'message',role:'assistant',text:large?'长'.repeat(12000):'ok'}}));
    cache.write('h','s','E',rows.concat({itemId:'ignored',sequence:251,revision:1,body:{kind:'rpc'}}));
    const p=cache.read('h','s');
    assert.equal(p.items.at(-1).sequence,249);
    assert.ok(Buffer.byteLength(JSON.stringify(p))+28<=512*1024);
    if (large) assert.ok(p.items.length>1 && p.items.length<16);
    else assert.equal(p.items.length,200);
  }
});

test('refresh and pagination preserve older previews only until their range is confirmed', () => {
  const t = new ChatTimeline();
  const rows = Array.from({length:200},(_,sequence)=>({itemId:'m'+sequence,sequence,revision:1}));
  t.restorePreview('e',rows);
  t.refreshTail({epoch:'e',items:rows.slice(150),hasOlder:true,window:{oldest:{epoch:'e',sequence:150}}});
  assert.equal(t.ordered().length,200);
  assert.equal(t.isPreview('m149'),true);
  assert.equal(t.isPreview('m150'),false);
  t.prepend({epoch:'e',items:rows.slice(100,149),hasOlder:true});
  assert.equal(t.ordered().length,199);
  assert.equal(t.isPreview('m99'),true);
  assert.equal(t.isPreview('m100'),false);
  t.refreshTail({epoch:'next',items:[],hasOlder:false});
  assert.equal(t.ordered().length,0);
});

import {Drafts} from '../entry/src/main/ets/ui/models/DetailState.ets';
test('LRU releases cold state before pinned, unsaved or unresolved drafts; no disclosure leak on re-pair',()=>{
  const drafts=new Drafts();
  const pin=drafts.chat('h','pin','a');pin.mounted++;
  const unsaved=drafts.chat('h','dirty');unsaved.editText('keep');
  const pending=drafts.chat('h','pending');pending.busy=true;
  const oldest=drafts.chat('h','old');
  for(let i=0;i<9;i++)drafts.chat('h','s'+i);
  assert.equal(oldest.retired,true);
  assert.equal(drafts.recent.size,8);
  drafts.trim(1);
  assert.equal(drafts.recent.size,3);
  assert.equal(drafts.chat('h','dirty').text,'keep');
  pin.disclosures.setExpanded('tool',true);
  drafts.bind('h','b');
  assert.equal(drafts.chat('h','pin').disclosures.isExpanded('tool'),false);
  assert.equal(pin.retired,true);
});

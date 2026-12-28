import test from 'node:test';
import assert from 'node:assert/strict';
import {files} from './platform/sealed.mjs';
import {snapshots} from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import {SentImagePreviews} from '../entry/src/main/ets/storage/SentImagePreviews.ets';
const path='/mock/agent-session-attachments/123e4567-e89b-12d3-a456-426614174000/photo.jpg';
const data='data:image/jpeg;base64,/9j/2Q==';
const attachment={image:true,uri:'grant',thumbnail:data,transfer:{phase:'ready',uploaded:{path}}};
test('sent derivative survives re-entry and cold hit, scoped by pairing session and receipt, no original grants',async()=>{
  snapshots.bind('/private/cache');
  const c=new SentImagePreviews();
  const read=(v,h='h',p='pair',s='s',src=path)=>v.read(h,p,s,src,()=>true);
  c.remember('h','pair','s',[attachment],false);
  assert.equal(await read(c),data);assert.equal(files.size,0);
  assert.equal(await read(new SentImagePreviews()),'');
  c.remember('h','pair','s',[attachment],true);
  const cold=new SentImagePreviews();assert.equal(await read(cold),data);
  assert.equal(files.size,1);
  const [name,bytes]=[...files][0];assert.ok(!name.includes('photo'));assert.ok(!bytes.includes('grant'));assert.ok(!bytes.includes(data));
  for(const args of [['other'],['h','other'],['h','pair','other'],['h','pair','s','assets/photo.jpg']]){
    assert.equal(await read(cold,...args),'');
  }
  cold.clear('h','pair','s');assert.equal(await read(cold),'');assert.equal(files.size,0);
  await snapshots.setEnabled(false);c.remember('h','pair','s',[attachment],true);
  assert.equal(await read(c),'');assert.equal(files.size,0);
});

import {photoLayout} from '../entry/src/main/ets/ui/models/PhotoLayout.ets';
import {chatSections} from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import {transcriptRows} from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
test('one user submission owns its stack, including after expansion; file labels and assistant order survive',()=>{
  for(const n of [1,2,6]){
    const entries=['a','b'].map((itemId,sequence)=>{
      const body={kind:'message',role:'user',blocks:[{type:'text',text:'hello'},
        ...Array.from({length:n},(_,i)=>({type:'image-ref',path:itemId+i+'.png'})),
        {type:'file-ref',name:'doc.txt'}]};
      return {item:{itemId,sequence,revision:1,body},sections:chatSections(body)};
    });
    const rows=transcriptRows(entries);assert.equal(rows.length,2);
    for(const row of rows){
      const layout=photoLayout(row.sections,true);
      assert.equal(layout.photos.length,n);assert.equal(layout.stack.at(-1),layout.photos[0]);
      assert.equal(layout.stack.length,Math.min(3,n));
      assert.deepEqual(layout.photos.map(i=>row.sections[i].media.source),Array.from({length:n},(_,i)=>row.itemId+i+'.png'));
      assert.equal(layout.content.length,2);assert.match(JSON.stringify(layout.content.map(i=>row.sections[i])),/doc.txt/);
      assert.deepEqual(photoLayout(row.sections,false).content,row.sections.map((_,i)=>i));
    }
  }
});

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

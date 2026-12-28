import test from 'node:test';
import assert from 'node:assert/strict';
import { fileIo } from '@kit.CoreFileKit';
import { files, times, failRename, interceptRead } from './platform/sealed.mjs';
import { EncryptedSnapshotCache, pairingScope, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { EncryptedChatArchive, legacyName, chatName } from '../entry/src/main/ets/storage/EncryptedChatArchive.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';

const host='h', profile={hostId:host,publicKeyB64:'a'}, scope=pairingScope(profile);
const hosts={list:()=>[{profile}]};
const prefix='/private/cache/orca-snapshots-v1/';
function disk(){const dev=new EncryptedSnapshotCache();dev.bind('/private/cache');return dev;}
function open(dev=disk()){return new ChatTailCache('',undefined,new EncryptedChatArchive(dev.files,hosts))}
const items=(text='hidden')=>[{itemId:'msg',sequence:1,revision:1,body:{kind:'message',role:'user',text}}];
const store=(c,s,text)=>c.write(host,s,'E',items(text),undefined,undefined,scope);
const load=(c,s)=>c.hydrate(host,scope,s);
const legacy=async()=>disk().write(host,snapshotKind('tails',scope),{tails:['a','b'].map(sessionId=>({
  hostId:host,pairing:scope,sessionId,savedAt:Date.now(),items:items(),epoch:'E'
}))});
const v1=()=>disk().read(host,snapshotKind('tails',scope));
const v2=s=>prefix+chatName(host,scope,s);
test.beforeEach(()=>{files.clear(); times.clear(); failRename(false); interceptRead(); profile.publicKeyB64='a'});
test('migration fails closed, resumes per session and preserves unread sisters', async()=>{
  await legacy();
  const old=files.get(prefix+legacyName(host,scope));
  failRename(true);
  assert.equal((await load(open(),'a')).sessionId,'a');
  assert.equal(files.size,1);assert.equal(files.get(prefix+legacyName(host,scope)),old);
  failRename(false);
  assert.equal((await load(open(),'a')).sessionId,'a');
  assert.ok(files.has(v2('a')));
  assert.deepEqual((await v1()).payload.tails.map(p=>p.sessionId),['b']);
  assert.equal((await load(open(),'b')).sessionId,'b');
  assert.equal(await v1(),undefined);
});
test('newer format wins interruption between commit and legacy retirement, damaged sibling isolated',async()=>{
  const c=open();store(c,'a','current');await c.flush();
  await legacy();
  assert.match(JSON.stringify(await load(open(),'a')),/current/);
  assert.deepEqual((await v1()).payload.tails.map(p=>p.sessionId),['b']);
  files.get(v2('a'))[20]^=1;
  const reopened=open();
  assert.equal(await load(reopened,'a'),undefined);
  assert.equal((await load(reopened,'b')).sessionId,'b');
});
test('one read per target, unchanged siblings never rewritten, no rescans',async t=>{
  const seed=open();store(seed,'a');store(seed,'b');await seed.flush();
  const sibling=files.get(v2('b'));
  const spy=t.mock.method(fileIo,'listFile');
  const c=open();
  let reads=0;interceptRead(()=>reads++);
  assert.equal(reads,0);
  const results=await Promise.all([load(c,'a'),load(c,'a')]);
  assert.equal(results[0],results[1]);assert.equal(reads,1);
  for(let i=0;i<6;i++){store(c,'a','new'+i);await c.flush()}
  assert.equal(spy.mock.callCount(),1);assert.equal(files.get(v2('b')),sibling);
  for(const [path,data] of files){assert.ok(!data.includes('hidden'));assert.ok(!path.includes('session'))}
});
test('live, delete, unpair and clear supersede a delayed migration and in-flight writes',async()=>{
  for(const event of ['live','delete','identity','clear']){
    files.clear();profile.publicKeyB64='a';await legacy();
    const c=open(),started=Promise.withResolvers(),gate=Promise.withResolvers();
    interceptRead(()=>{started.resolve();return gate.promise});
    const read=load(c,'a');await started.promise;
    if(event==='live')store(c,'a','live');
    if(event==='delete')c.remove(host,'a');
    if(event==='identity')profile.publicKeyB64='new';
    if(event==='clear')c.keepHosts([]);
    gate.resolve();assert.equal(await read,undefined);await c.flush();interceptRead();
    if(event==='live')assert.match(JSON.stringify(await load(open(),'a')),/live/);
    else assert.equal(await load(open(),'a'),undefined);
  }
});
test('disk LRU keeps recently opened record through eviction, memory count is independent',async t=>{
  t.mock.timers.enable({apis:['Date','setTimeout'],now:1700000000000});
  const c=open();
  for(let i=0;i<24;i++){store(c,'s'+i);await c.flush();t.mock.timers.tick(2000)}
  assert.equal(files.size,24);assert.equal(c.pages().length,8);
  assert.ok(await load(c,'s0'));t.mock.timers.tick(2000);store(c,'s24');await c.flush();
  assert.equal(files.size,24);assert.ok(files.has(v2('s0')));assert.ok(!files.has(v2('s1')));
  assert.ok([...files.values()].every(v=>v.length<=512*1024));
});
test('clear while fsync is pending cannot restore a record',async t=>{
  const c=open(),start=Promise.withResolvers(),gate=Promise.withResolvers();
  t.mock.method(fileIo,'fsync',async()=>{start.resolve();await gate.promise});
  store(c,'a');const first=c.flush();await start.promise;c.keepHosts([]);
  gate.resolve();await first;await c.flush();assert.equal(files.size,0);
});

test('pressure releases previews but keeps pins, pending data and disk copies',async()=>{
  const c=open();store(c,'pin');c.pin(host,'pin');
  for(let i=0;i<10;i++)store(c,'s'+i);
  assert.equal(c.pages().length,8);c.trim();assert.equal(c.pages()[0].sessionId,'pin');
  await c.flush();assert.equal(files.size,11);assert.ok(await load(open(),'s0'));
});

import {ReadingAnchor, capturePosition} from '../entry/src/main/ets/ui/models/ReadingAnchor.ets';
test('restart restores ID, message part and viewport offset; append, deletion, epoch and budget',async()=>{
  const c=open();store(c,'a');
  const rows=['first','msg','msg','next'].map(itemId=>({itemId,key:itemId}));
  const p=capturePosition(rows,'E',2,-37.5,false);
  c.savePosition(host,scope,'a',p);
  await c.flush();
  const point=(await load(open(),'a')).position;
  assert.deepEqual(point,p);
  const r=new ReadingAnchor();
  r.restore(point);
  assert.deepEqual(r.locate([{key:'old'},...rows,{key:'new'}],'E',true),{index:3,offset:-37.5});
  assert.deepEqual(r.locate([rows[0],rows[3]],'E',true),{index:1,offset:0});
  assert.equal(r.locate(rows,'changed',true),undefined);
  for(let n=0;n<3;n++){
    assert.equal(r.locate([{key:'later'}],'E',true),undefined);
    assert.equal(r.requestPage(),true);
  }
  assert.equal(r.requestPage(),false);
  assert.deepEqual(r.locate([{key:'later'}],'E',true),{index:0,offset:0});
  assert.equal(capturePosition(rows,'E',0,-3,true).follow,true);
});
test('user gesture supersedes deferred seek and delayed restore; programmatic seek never follows',t=>{
  t.mock.timers.enable({apis:['setTimeout']});
  const r=new ReadingAnchor(),rows=[{key:'m'}],point=capturePosition(rows,'e',0,-10,false);
  let jumps=0;
  r.restore(point);r.schedule(()=>jumps++);t.mock.timers.tick(32);
  assert.equal(jumps,1);assert.equal(r.point.follow,false);
  r.schedule(()=>jumps++);r.begin();r.restore(point);
  t.mock.timers.tick(100);assert.equal(jumps,1);assert.equal(r.point,undefined);
  r.stop(capturePosition(rows,'e',0,0,true));r.restore(point);
  assert.equal(r.point.follow,true);assert.equal(r.requestPage(),false);
});

test('session leases expire on clear, disable and removal, never on disconnection or for a different chat',async()=>{
  const cache=open(),a=cache.lease(host,'a'),b=cache.lease(host,'b');
  store(cache,'a');store(cache,'b');await cache.flush();
  cache.remove(host,'a');await cache.flush();
  assert.equal(a(),false);assert.equal(b(),true);
  assert.equal(files.size,1);
  cache.setEnabled(false);cache.setEnabled(true);await cache.flush();
  assert.equal(b(),false);assert.equal(files.size,0);
  assert.notEqual(pairingScope({...profile,cacheIncarnation:'replacement'}),scope);
});
test('mixed directory and full-size chat budgets are inclusive and enforced on both writers',async()=>{
  const dev=disk(),c=open(dev);
  const groups=Array(1800).fill({id:'1',name:'long label '.repeat(46),members:[]});
  for(let i=0;i<23;i++)await dev.write('d'+i,'groups',{groups});
  const batch=Array.from({length:200},(_,i)=>({...items('汉'.repeat(12000))[0],itemId:'r'+i,sequence:i}));
  for(let j=0;j<26;j++){c.write(host,'large'+j,'E',batch,undefined,undefined,scope);await c.flush()}
  await dev.write('extra','groups',{groups});
  const chats=[...files].filter(([k])=>k.includes('-c2-')).map(([,v])=>v);
  const sum=arr=>arr.reduce((n,b)=>n+b.length,0);
  assert.ok(chats.length<=24 && chats.length>18);assert.ok(sum(chats)<=12*1024*1024);
  assert.ok(chats.every(v=>v.length<=512*1024));assert.ok(sum([...files.values()])<=32*1024*1024);
});

test('empty remote history clears stale content without revoking the first actual message', async () => {
  const cache = open();
  const current = cache.lease(host, 'a');
  store(cache, 'a');
  await cache.flush();
  cache.write(host, 'a', 'E', [], undefined, undefined, scope);
  await cache.flush();
  assert.equal(files.size, 0);
  assert.equal(current(), true);
  store(cache, 'a', 'new');
  await cache.flush();
  assert.equal((await load(open(), 'a')).items[0].body.blocks[0].text, 'new');
  cache.remove(host, 'a');
  assert.equal(current(), false);
  await cache.flush();
});

test('deleting with unavailable cipher or failed legacy rewrite leaves only an opaque retry barrier, never a fallback', async () => {
  const can = globalThis.canIUse;
  const rename = fileIo.rename;
  for (const problem of ['cipher', 'rewrite']) {
    files.clear();
    times.clear();
    await legacy();
    const name = prefix + legacyName(host, scope);
    const t = open();
    try {
      if (problem === 'cipher') globalThis.canIUse = () => false;
      else {
        fileIo.rename = async (temp, path) => {
          if (path === name) throw Error('simulated rewrite failure');
          await rename(temp, path);
        };
        store(t, 'a', 'latest');
        await t.flush();
        assert.ok(files.has(v2('a')));
      }
      const active = t.lease(host, 'a');
      assert.equal(await t.remove(host, 'a'), false);
      assert.equal(active(), false);
      assert.equal(files.has(v2('a')), false);
      const barrier = [...files.keys()].find(key => key.includes('-x2-'));
      assert.ok(barrier);
      assert.equal(files.get(barrier).length, 0);
      assert.equal(await load(open(), 'a'), undefined);
      assert.ok(files.has(barrier));
    } finally {
      globalThis.canIUse = can;
      fileIo.rename = rename;
    }
    assert.equal(await load(open(), 'a'), undefined);
    assert.deepEqual((await v1()).payload.tails.map(row => row.sessionId), ['b']);
    assert.equal([...files.keys()].some(key => key.includes('-x2-')), false);
    assert.equal((await load(open(), 'b')).items[0].body.blocks[0].text, 'hidden');
    assert.equal(await open().remove(host, 'a'), true);
  }
});

test('capacity eviction retires a superseded legacy copy first, including a restart between the two commits', async () => {
  const rename = fileIo.rename;
  for (const stillFailing of [true, false]) {
    files.clear();
    times.clear();
    await legacy();
    const old = prefix + legacyName(host, scope);
    fileIo.rename = async (from, to) => {
      if (to === old) throw Error('legacy replacement blocked');
      await rename(from, to);
    };
    try {
      const cache = open();
      store(cache, 'a', 'NEW');
      await cache.flush();
      assert.ok(files.has(v2('a')) && files.has(old));
      times.set(v2('a'), Date.now() - 10000);
      if (!stillFailing) fileIo.rename = rename;
      const cold = open();
      for (let i = 0; i < 24; i++) store(cold, 'new' + i);
      await cold.flush();
      assert.equal(files.has(v2('a')), stillFailing);
      assert.equal([...files.keys()].filter(n => n.includes('-c2-')).length, 24);
    } finally { fileIo.rename = rename; }
    const hit = await load(open(), 'a');
    assert.equal(hit?.items[0].body.blocks[0].text, stillFailing ? 'NEW' : undefined);
    assert.equal((await load(open(), 'b')).items[0].body.blocks[0].text, 'hidden');
  }
});

test('migrating B under pressure cannot reinsert a stale A from the pre-eviction aggregate', async () => {
  const initial = open();
  store(initial, 'a', 'NEW');
  for (let i = 0; i < 23; i++) store(initial, 'n' + i);
  await initial.flush();
  await legacy();
  times.set(v2('a'), Date.now() - 10000);
  const migrated = await load(open(), 'b');
  assert.equal(migrated.items[0].body.blocks[0].text, 'hidden');
  assert.equal(files.has(v2('a')), false);
  assert.equal(await load(open(), 'a'), undefined);
  assert.equal(await v1(), undefined);
  assert.equal(files.size, 24);
});

for (const format of ['v1', 'v2', 'dual']) {
  for (const failure of ['create', 'sync']) {
    test('delete survives a completely unwritable barrier until ' + failure + ' recovers, ' + format, async t => {
      if (format !== 'v2') await legacy();
      const c = open();
      if (format !== 'v1') {
        if (format === 'dual') {
          const rename = fileIo.rename;
          t.mock.method(fileIo, 'rename', async (tmp, dest) => {
            if (dest === prefix + legacyName(host,scope)) throw Error('old busy');
            return rename(tmp,dest);
          });
        }
        store(c,'a','new');
        if (format === 'v2') store(c,'b','sibling');
        await c.flush();
        t.mock.restoreAll();
      }
      const marker = v2('a').replace('-c2-', '-x2-');
      const method = failure === 'sync' ? 'fsync' : 'open';
      const op = fileIo[method];
      let denied = 0;
      t.mock.method(fileIo, method, async (name,...args) => {
        if (name.startsWith(marker)) { denied++; throw Error('offline volume') }
        return op(name,...args);
      });
      const old = c.lease(host,'a');
      assert.equal(await c.remove(host,'a'),false);
      assert.equal(old(),false);
      assert.equal(await load(c,'a'),undefined);
      assert.equal(await load(c,'a'),undefined);
      assert.ok(denied >= 3);
      assert.equal(c.localPreview(host,scope,'a'),undefined);
      t.mock.restoreAll();
      await c.flush();
      assert.equal(files.has(marker),false);
      const restart = open();
      assert.equal(await load(restart,'a'),undefined);
      assert.equal((await load(restart,'b')).sessionId,'b');
    });
  }
}
test('one rejected direct create uses a synced temporary marker without exposing the old record',async t=>{
  await legacy();
  const op=fileIo.open;
  const seen=[];
  t.mock.method(fileIo,'open',async (name,...args)=>{
    if(name.includes('-x2-')) {
      seen.push(name.endsWith('.tmp'));
      if(!name.endsWith('.tmp')) throw Error('cannot create');
    }
    return op(name,...args);
  });
  const c=open();
  assert.equal(await c.remove(host,'a'),false);
  assert.deepEqual(seen,[false,true]);
  assert.equal(await load(open(),'a'),undefined);
  assert.equal((await load(open(),'b')).sessionId,'b');
});

for (const disable of [false,true]) {
  for (const markerFirst of [false,true]) {
    test('interrupted clear preserves barriers across restart, disable=' + disable + ' marker first=' + markerFirst,async t=>{
      await legacy();
      const dev=disk(), c=open(dev), barrier=v2('a').replace('-c2-','-x2-');
      failRename(true);
      assert.equal(await c.remove(host,'a'),false);
      failRename(false);
      const list=fileIo.listFile,unlink=fileIo.unlink,attempted=[];
      t.mock.method(fileIo,'listFile',async path=>(await list(path)).sort((a,b)=>
        (Number(b.includes('-x2-'))-Number(a.includes('-x2-')))*(markerFirst?1:-1)));
      t.mock.method(fileIo,'unlink',async name=>{
        attempted.push(name);
        if(name===prefix+legacyName(host,scope)) throw Error('still present');
        await unlink(name);
      });
      await assert.rejects(disable?dev.setEnabled(false):dev.clearAll());
      assert.ok(!attempted.includes(barrier));
      assert.ok(files.has(barrier));
      t.mock.restoreAll();
      const restart=open();
      assert.equal(await load(restart,'a'),undefined);
      assert.equal((await load(restart,'b')).sessionId,'b');
      assert.ok(!files.has(barrier));
      if(disable)await dev.setEnabled(false);
      else await dev.clearAll();
      assert.equal(await load(open(),'b'),undefined);
    });
  }
}

for(const action of ['clear','disable'])test('an interrupted '+action+' must not revive a superseded v1 even without a deletion marker',async t=>{
  await legacy();
  const dev=disk(),c=open(dev),aggregate=prefix+legacyName(host,scope);
  const rename=fileIo.rename,list=fileIo.listFile,unlink=fileIo.unlink;
  t.mock.method(fileIo,'rename',async (temp,name)=>{
    if(name===aggregate)throw Error('interrupted retirement');
    return rename(temp,name);
  });
  store(c,'a','replacement');
  await c.flush();
  assert.ok(files.has(v2('a')) && files.has(aggregate));
  t.mock.restoreAll();
  t.mock.method(fileIo,'listFile',async dir=>(await list(dir)).sort((x,y)=>Number(y.includes('-c2-'))-Number(x.includes('-c2-'))));
  t.mock.method(fileIo,'unlink',async name=>{
    if(name===aggregate)throw Error('failed clear');
    return unlink(name);
  });
  await assert.rejects(action==='clear'?dev.clearAll():dev.setEnabled(false));
  t.mock.restoreAll();
  const restart=open();
  assert.equal((await load(restart,'a'))?.items[0].body.blocks[0].text,'replacement');
  assert.equal((await load(restart,'b')).sessionId,'b');
});

test('an older read-only archive can still release a late hydration after a live tail wins', async()=>{
  const gate=Promise.withResolvers();
  const c=new ChatTailCache('',undefined,{identity:()=>scope,load:()=>gate.promise,
    save:async()=>true,touch:()=>{},forget:async()=>{}});
  const reading=load(c,'a');
  store(c,'a','authoritative');
  gate.resolve({hostId:host,sessionId:'a',epoch:'E',pairing:scope,items:items('old'),savedAt:Date.now()});
  assert.equal(await reading,undefined);
  await c.flush();
  assert.equal(c.read(host,'a').items[0].body.blocks[0].text,'authoritative');
});

test('flush retries dirty chat tails and reading positions after transient save failures without reviving cleared entries', async()=>{
  const can=globalThis.canIUse;
  const point={epoch:'E',follow:false,itemId:'m',part:0,offset:-12,previous:'',next:''};
  const c=open();
  try{
    globalThis.canIUse=()=>false;
    store(c,'a','pending-tail');
    c.savePosition(host,scope,'a',point);
    await c.flush();
    assert.equal(files.has(v2('a')),false);
  }finally{
    globalThis.canIUse=can;
  }
  await c.flush();
  const restored=await load(open(),'a');
  assert.equal(restored?.items[0].body.blocks[0].text,'pending-tail');
  assert.deepEqual(restored?.position,point);

  // Removing or disabling after a failed write must drop the pending dirty entry and never revive it.
  for(const stop of ['remove','disable']){
    files.clear();
    times.clear();
    const failing=open();
    try{
      globalThis.canIUse=()=>false;
      store(failing,'a','must-stay-gone');
      await failing.flush();
      if(stop==='remove')await failing.remove(host,'a');
      else failing.setEnabled(false);
    }finally{
      globalThis.canIUse=can;
    }
    if(stop==='disable')failing.setEnabled(true);
    await failing.flush();
    assert.equal(await load(open(),'a'),undefined);
    assert.equal(files.has(v2('a')),false);
  }
});

test('flush clears writing guard when archive.save rejects and retries on the next flush', async()=>{
  let attempts=0;
  const saved=[];
  const c=new ChatTailCache('',undefined,{
    identity:()=>scope,homeTarget:()=>undefined,home:async()=>'',
    load:async()=>undefined,
    save:async(page,current)=>{
      attempts++;
      if(attempts===1)throw Error('transient reject');
      if(!current())return false;
      saved.push(page.sessionId);
      return true;
    },
    remove:async()=>{},retryRemoval:async()=>{},forget:async()=>{},touch:()=>{}
  });
  store(c,'a','after-reject');
  await assert.rejects(c.flush(),/transient reject/);
  await c.flush();
  assert.equal(attempts,2);
  assert.deepEqual(saved,['a']);
});

test('flush persists a new authoritative tail on the follow-up flush after clearing a stale deletion barrier', async()=>{
  const can=globalThis.canIUse;
  await legacy();
  const c=open();
  try{
    globalThis.canIUse=()=>false;
    assert.equal(await c.remove(host,'a'),false);
  }finally{
    globalThis.canIUse=can;
  }
  assert.ok([...files.keys()].some(key=>key.includes('-x2-')));
  // A fresh authoritative tail arrives before the stale marker was retired.
  store(c,'a','fresh-after-barrier');
  await c.flush();
  assert.equal([...files.keys()].some(key=>key.includes('-x2-')),false);
  await c.flush();
  assert.equal((await load(open(),'a'))?.items[0].body.blocks[0].text,'fresh-after-barrier');
});

test('sustained failures bound dirty backlog count, bytes and per-flush retry work while keeping revisited and pinned tails', async()=>{
  const rename=fileIo.rename;
  let attempts=0;
  const order=[];
  let recovering=false;
  const c=open();
  const save=c.archive.save.bind(c.archive);
  c.archive.save=(page,current)=>{
    if(recovering)order.push(page.sessionId);
    return save(page,current);
  };
  fileIo.rename=async(...args)=>{attempts++;if(args[1].includes('-c2-')&&!recovering)throw Error('sustained outage');return rename(...args)};
  try{
    c.pin(host,'pinned');
    store(c,'pinned','stay-pinned');
    await c.flush();
    for(let i=1;i<=48;i++){
      store(c,'s'+i,'msg-'+i);
      await c.flush();
    }
    // One attempt per new session instead of quadratic backlog retries.
    assert.ok(attempts<=55,'expected O(N) attempts during sustained failure, got '+attempts);
    assert.equal(c.dirty.size,24);
    assert.equal(c.dirty.has(JSON.stringify([host,'pinned'])),true);
    // Revisit s1 with newer message; it must move to newest end and survive recovery.
    store(c,'s1','msg-91');
    c.savePosition(host,scope,'s1',{epoch:'E',follow:false,itemId:'m',part:0,offset:-91,previous:'',next:''});
    await c.flush();
    const beforeEmpty=attempts;
    await c.flush();
    assert.ok(attempts-beforeEmpty<=1,'empty retry flush must probe at most one backlog entry');
    recovering=true;
    await c.flush();
    assert.equal(c.dirty.size,0);
    assert.equal(c.writing.size,0);
    assert.equal(order.at(-1),'s1');
    assert.ok(order.includes('pinned'));
    const s1=await load(open(),'s1');
    assert.equal(s1?.items[0].body.blocks[0].text,'msg-91');
    assert.equal(s1?.position?.offset,-91);
    assert.equal((await load(open(),'pinned'))?.items[0].body.blocks[0].text,'stay-pinned');
  }finally{
    fileIo.rename=rename;
  }
});

test('dirty queue enforces total byte cap on large windows without deleting disk history or barriers', async()=>{
  const rename=fileIo.rename;
  const c=open();
  fileIo.rename=async(...args)=>{if(args[1].includes('-c2-'))throw Error('outage');return rename(...args)};
  try{
    const bigText='x'.repeat(11000);
    for(let i=1;i<=32;i++){
      const rows=Array.from({length:45},(_,k)=>({itemId:'b'+i+'-'+k,sequence:k+1,revision:1,body:{kind:'message',role:'assistant',text:'r'+i+'-'+k+'-'+bigText}}));
      c.write(host,'b'+i,'E',rows,undefined,undefined,scope);
      await c.flush();
    }
    const sizes=[...c.dirty.values()].map(p=>Buffer.byteLength(JSON.stringify(p)));
    const total=sizes.reduce((x,y)=>x+y,0);
    assert.ok(c.dirty.size<=24);
    assert.ok(total<=12*1024*1024,'dirty byte total exceeded 12 MiB: '+total);
    assert.equal(c.dirty.has(JSON.stringify([host,'b32'])),true);
  }finally{
    fileIo.rename=rename;
  }
  c.keepHosts([]);
  await c.flush();
  assert.equal(c.dirty.size,0);
});

test('persist waits for concurrent slow save after fast reject and releases writing on sync throw', async()=>{
  const gate=Promise.withResolvers();
  const started=Promise.withResolvers();
  let calls=0;
  const c=new ChatTailCache('',undefined,{
    identity:()=>scope,homeTarget:()=>undefined,home:async()=>'',
    load:async()=>undefined,remove:async()=>{},forget:async()=>{},touch:()=>{},
    save:async(page,current)=>{
      if(page.sessionId==='two'){started.resolve();await gate.promise;return current()}
      if(++calls===1)throw Error('fast reject');
      return current();
    }
  });
  store(c,'one','a');
  store(c,'two','b');
  await assert.rejects(c.flush(),/fast reject/);
  await started.promise;
  let finished=false;
  const second=c.flush().then(()=>{finished=true});
  await new Promise(r=>setImmediate(r));
  assert.equal(finished,false);
  gate.resolve();
  await second;
  assert.equal(c.dirty.size+c.writing.size,0);

  const c2=new ChatTailCache('',undefined,{
    identity:()=>scope,homeTarget:()=>undefined,home:async()=>'',
    load:async()=>undefined,remove:async()=>{},forget:async()=>{},touch:()=>{},
    save:()=>{throw Error('sync throw')}
  });
  store(c2,'x','boom');
  await assert.rejects(c2.flush(),/sync throw/);
  assert.equal(c2.writing.size,0);
});

test('re-reading a dirty session refreshes its retention order across eviction and recovery', async()=>{
  const rename=fileIo.rename;
  let recovering=false;
  const c=open();
  fileIo.rename=async(...args)=>{if(args[1].includes('-c2-')&&!recovering)throw Error('outage');return rename(...args)};
  try{
    store(c,'s1','keep-read');
    await c.flush();
    for(let i=2;i<=25;i++){
      if(i===20)c.read(host,'s1');
      store(c,'s'+i,'m-'+i);
      await c.flush();
    }
    assert.equal(c.dirty.has(JSON.stringify([host,'s1'])),true);
    assert.equal(c.dirty.has(JSON.stringify([host,'s2'])),false);
    recovering=true;
    await c.flush();
    assert.equal((await load(open(),'s1'))?.items[0].body.blocks[0].text,'keep-read');
  }finally{
    fileIo.rename=rename;
  }
});

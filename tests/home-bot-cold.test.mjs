import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { files, times, interceptRead } from './platform/sealed.mjs';
import { beginBotHome } from '../entry/src/main/ets/app/BotConversations.ets';
import { pairingScope, snapshots, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { openChatTailCache } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

const index = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
const open = index.match(/^  private openHomeBot\([^]*?^  }/m)[0];
const code = ts.transpile('class Page {\n' + open + '\n}', {target:ts.ScriptTarget.ES2022});
const Page = Function('pairingScope', 'beginBotHome', code + '\nreturn Page;')(
  pairingScope, beginBotHome);
async function fixture() {
  snapshots.bind('');
  files.clear();
  times.clear();
  interceptRead();
  const profile = {hostId:'h', name:'same', publicKeyB64:'sim'};
  const host = {profile, state:ConnectionState.Idle, connectionEpoch:1};
  const hosts = {list:() => [host]}, scope = pairingScope(profile);
  const ctx = {cacheDir:'/home'};
  const warm = await openChatTailCache(ctx, hosts);
  for (const id of ['a', 'b', 'unopened']) {
    const session = 'live-' + id;
    warm.write('h', session, 'E', [{itemId:'i', sequence:1, revision:1,
      body:{kind:'message', role:'user', text:'synthetic'}}], undefined, id, scope);
    await snapshots.write('h', snapshotKind('home',scope,id), {home:session});
  }
  await warm.flush();
  snapshots.bind('');
  const calls = [];
  const client = {getHostSnapshot:() => host, chatTails:await openChatTailCache(ctx, hosts),
    rpcFor:() => assert.fail('manual offline restore must not use RPC')};
  const page = Object.assign(new Page(), {client, navigationRequest:0, interactive:() => true,
    showHomeBot:(row,chat,verify,preview) => {
      page.navigationRequest++; // openDetail also advances the navigation generation.
      calls.push({id:chat.id,verify,preview});
    }});
  const row = id => ({hostId:'h', bot:{id, name:'same'}, pairing:scope});
  return {page,host,row,calls,scope,client};
}
test('offline home tap reads only its mapping and conversation, warm is synchronous, never verified', async () => {
  const {page,row,calls} = await fixture();
  let reads = 0;
  interceptRead(() => reads++);
  page.openHomeBot(row('a'));
  assert.equal(calls[0].id, '');
  assert.equal((await calls[0].preview).id, 'live-a');
  assert.equal(reads, 2);
  assert.ok(calls[0].verify);
  page.openHomeBot(row('a'));
  assert.equal(calls[1].id, 'live-a');
  assert.equal(reads, 2);
  interceptRead();
});
test('wrong Bot mapping and stale row from a replaced pair cannot open another home', async () => {
  const {page,row,calls,scope} = await fixture();
  await snapshots.write('h', snapshotKind('home',scope,'b'), {home:'live-a'});
  page.openHomeBot({...row('a'), pairing:'other'});
  assert.equal(calls.length, 0);
  page.openHomeBot(row('b'));
  assert.equal(await calls[0].preview, undefined);
  assert.deepEqual(calls.map(c=>c.id), ['']);
  assert.ok(calls[0].verify);
});
for (const mode of ['back','re-pair','epoch','other']) {
  test('cold tap rejects a late mapping after ' + mode, async () => {
    const {page,host,row,calls} = await fixture();
    const gate=Promise.withResolvers(), started=Promise.withResolvers();
    interceptRead(()=>{started.resolve();return gate.promise});
    page.openHomeBot(row('a'));
    await started.promise;
    if (mode==='back') page.navigationRequest++;
    if (mode==='re-pair') host.profile.publicKeyB64='other';
    if (mode==='epoch') host.connectionEpoch++;
    if (mode==='other') page.openHomeBot(row('b'));
    interceptRead();
    gate.resolve();
    assert.equal(await calls[0].preview, undefined);
    assert.deepEqual(calls.map(c=>[c.id,c.verify]), mode==='other'?[['',true],['',true]]:[['',true]]);
    if (mode==='other') assert.equal((await calls[1].preview).id, 'live-b');
  });
}
test('a stalled read enters pending detail once and supplies the same unverified result without another navigation', async t => {
  const {page,client,row,calls} = await fixture();
  t.mock.timers.enable({apis:['setTimeout']});
  const gate=Promise.withResolvers();
  interceptRead(()=>gate.promise);
  page.openHomeBot(row('a'));
  assert.equal(calls.length, 1);
  t.mock.timers.tick(client.chatTails.previewGraceMs);
  assert.equal(calls[0].id, '');
  assert.ok(calls[0].verify);
  gate.resolve();
  assert.equal((await calls[0].preview).id, 'live-a');
  assert.equal(calls.length, 1);
  interceptRead();
});

import {bindBotDirectory,readBotDirectory} from '../entry/src/main/ets/app/BotConversations.ets';
async function publishHome(ctx,next,gate) {
  const rpc={listBotConversations:async()=>({chats:next?[{id:'stable',home:true,liveSessionId:next,closed:false}]:[]})};
  bindBotDirectory(rpc,'h',ctx.scope,ctx.host.connectionEpoch,()=>true);
  await readBotDirectory(rpc,ctx.row('a').bot,false,undefined,gate??Promise.resolve(undefined));
}
for(const next of ['live-a','next',''])test('an authoritative home, including an empty value, wins over a warm page: '+next,async()=>{
  const ctx=await fixture(),{page,row,calls,scope,client}=ctx;
  page.openHomeBot(row('a'));
  await settle();
  assert.equal((await calls[0].preview).id,'live-a');
  const writer=await openChatTailCache({cacheDir:'/home'},{list:()=>[ctx.host]});
  writer.write('h','next','E',[{itemId:'q',sequence:1,revision:1,body:{kind:'message',role:'user',text:'second'}}],
    undefined,'a',scope);
  await writer.flush();
  await publishHome(ctx,next);
  let reads=0;
  interceptRead(()=>reads++);
  page.openHomeBot(row('a'));
  if(next==='live-a')assert.equal(calls[1].id,'live-a');
  await settle();
  assert.deepEqual(calls.map(c=>[c.id,c.verify]),[['',true],[next==='live-a'?next:'',true]]);
  assert.equal((await calls[1].preview)?.id ?? calls[1].id, next);
  assert.equal(reads,next==='next'?1:0);
  assert.equal(!!client.chatTails.localPreview('h',scope,'live-a','','','a'),next==='live-a');
  interceptRead();
});
test('a home clear during delayed tail hydration cannot bind the old target even in the same epoch',async()=>{
  const ctx=await fixture(),gate=Promise.withResolvers(),began=Promise.withResolvers();
  let n=0;
  interceptRead(()=>{if(++n===2){began.resolve();return gate.promise}});
  ctx.page.openHomeBot(ctx.row('a'));
  await began.promise;
  await publishHome(ctx,'');
  gate.resolve();
  await settle();
  interceptRead();
  assert.equal(await ctx.calls[0].preview, undefined);
  assert.deepEqual(ctx.calls.map(c=>[c.id,c.verify]),[['',true]]);
  assert.equal(ctx.client.chatTails.localPreview('h',ctx.scope,'live-a','','','a'),undefined);
});

import {readOrOpenBotHome} from '../entry/src/main/ets/app/BotConversations.ets';
for(const next of ['next','','live-a'])test('a late open-home reply cannot restore an evicted directory mapping '+next,async()=>{
  const {page,client,row,scope,calls}=await fixture();
  const bot=row('a').bot,gate=Promise.withResolvers(),started=Promise.withResolvers();
  let first=true;
  const rpc={status:async()=>({}),listBotConversations:async()=>{
    if(first){first=false;started.resolve();await gate.promise;return {chats:[{id:'old',liveSessionId:'live-a',home:true}]}}
    return {chats:next?[{id:'verified',liveSessionId:next,home:true}]:[]}
  }};
  bindBotDirectory(rpc,'h',scope,1);
  const opening=readOrOpenBotHome(rpc,bot,()=>true);await started.promise;
  await readBotDirectory(rpc,bot,false,undefined,Promise.resolve(undefined));
  await snapshots.files.run(async()=>{});
  snapshots.memory.clear();
  assert.equal(snapshots.homeTarget('h',scope,'a'),undefined);
  gate.resolve();assert.equal(await opening,undefined);
  await snapshots.files.run(async()=>{});
  assert.equal((await snapshots.read('h',snapshotKind('home',scope,'a'))).payload.home,next);
  if(next==='live-a'){
    page.openHomeBot(row('a'));await settle();assert.equal((await calls[0].preview).id,next);
    snapshots.memory.clear();assert.equal(client.chatTails.localPreview('h',scope,next,'','','a'),undefined);
    page.openHomeBot(row('a'));await settle();assert.equal((await calls[1].preview).id,next);
  }
  const verified=await readOrOpenBotHome(rpc,bot,()=>true);
  assert.equal(verified?.liveSessionId,next||undefined);
});

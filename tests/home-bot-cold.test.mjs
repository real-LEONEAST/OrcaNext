import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { files, times, interceptRead } from './platform/sealed.mjs';
import { cachedBotHome, pendingBotHome } from '../entry/src/main/ets/app/BotConversations.ets';
import { pairingScope, snapshots, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { openChatTailCache } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

const index = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
const open = index.match(/^  private openHomeBot\([^]*?^  }/m)[0];
const code = ts.transpile('class Page {\n' + open + '\n}', {target:ts.ScriptTarget.ES2022});
const Page = Function('pairingScope', 'cachedBotHome', 'pendingBotHome', code + '\nreturn Page;')(
  pairingScope, cachedBotHome, pendingBotHome);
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
    showHomeBot:(row,chat,verify,preview) => calls.push({id:chat.id,verify,preview})});
  const row = id => ({hostId:'h', bot:{id, name:'same'}, pairing:scope});
  return {page,host,row,calls,scope,client};
}
test('offline home tap reads only its mapping and conversation, warm is synchronous, never verified', async () => {
  const {page,row,calls} = await fixture();
  let reads = 0;
  interceptRead(() => reads++);
  page.openHomeBot(row('a'));
  await settle();
  assert.equal(reads, 2);
  assert.equal(calls[0].id, 'live-a');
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
  await settle();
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
    await settle();
    assert.deepEqual(calls.map(c=>c.id), mode==='other'?['live-b']:[]);
  });
}
test('a stalled read enters pending detail once and supplies the same unverified result without another navigation', async t => {
  const {page,client,row,calls} = await fixture();
  t.mock.timers.enable({apis:['setTimeout']});
  const gate=Promise.withResolvers();
  interceptRead(()=>gate.promise);
  page.openHomeBot(row('a'));
  t.mock.timers.tick(client.chatTails.previewGraceMs);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].id, '');
  assert.ok(calls[0].verify);
  gate.resolve();
  assert.equal((await calls[0].preview).id, 'live-a');
  assert.equal(calls.length, 1);
  interceptRead();
});

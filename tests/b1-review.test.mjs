import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { ChatDraft, Drafts } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8').replaceAll('\r','');
const index = read('pages/Index');
const pane = read('ui/ChatPane');
const detail = read('ui/SessionDetailPage');
function handlers(source, names, state, extra = {}) {
  const methods = names.split(' ').map(name => source.match(
    new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
  const code = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { pairingScope, ConnectionState, localized: String, $r: String, ...extra };
  return Object.assign(Function(...Object.keys(deps), code + 'return new Page()')(...Object.values(deps)), state);
}
const profile = { hostId: 'h', publicKeyB64: 'key', pairedDeviceId: 'first' };
const identity = pairingScope(profile);
const noop = () => {};

test('D1 a retained host number cannot carry draft state through a new pairing or removal', async () => {
  const drafts = new Drafts();
  drafts.bind('h', identity);
  const select = scope => {
    const page = handlers(detail, 'selectMode', { drafts, selection: {}, hostId: 'h', views: [], selectedId: 't',
      selected: { type: 'agent-session', sessionId: 's' }, onSelection: noop, publishView: noop, identity: scope });
    page.selectMode('chat');
    return page.activeDraft;
  };
  const before = select(identity);
  before.editText('fixture');
  before.attachments = [{uri:'mock',image:false}];
  before.pendingCommand = {};
  const revision = drafts.revision('h');
  drafts.saveTerminal('h','t','terminal',revision);
  assert.equal(drafts.bind('h',identity),false);
  assert.equal(select(identity),before);
  assert.equal(select(identity).attachments.length,1);
  before.pendingCommand = undefined;
  const gate = Promise.withResolvers();
  const sending = handlers(pane, 'send', { draft: before, visible:true, online:true, canWrite:true,
    handleCommand:()=>gate.promise, service:{rpcFor:()=>assert.fail('late send')} }).send();
  const next = pairingScope({...profile,pairedDeviceId:'replacement'});
  assert.equal(drafts.bind('h',next),true);
  gate.resolve(false);
  await sending;
  before.replaceText('late');
  assert.equal(before.text,'');
  assert.equal(before.attachments.length,0);
  assert.equal(select(identity).retired,true);
  const now = select(next);
  assert.notEqual(now,before);
  assert.equal(now.text,'');
  assert.equal(now.attachments.length,0);
  drafts.saveTerminal('h','t','late',revision);
  assert.equal(drafts.terminal('h','t'),'');
  now.pendingSend = {};
  now.editText('new');
  drafts.retire('h');
  drafts.bind('h',next);
  assert.equal(now.pendingSend,undefined);
  assert.equal(select(next).text,'');
  assert.notEqual(select(next),now);
});

import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { snapshots } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { chatPaneKey, sessionIdForPane } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { publishedSession } from '../entry/src/main/ets/ui/models/LaunchPlace.ets';
import { publishedTab, reconcilePublishedTabs } from '../entry/src/main/ets/ui/models/SessionManagement.ets';

test('D2 published A is required even when B is newer, active, first or reuses the cached tab ID', async t => {
  const tree = { id: 'W' };
  const tails = new ChatTailCache();
  const ids = ['A','B'];
  for (const id of ids) tails.write('h',id,'epoch',[{itemId:'i',revision:1,sequence:1,
    body:{kind:'message',role:'assistant',text:id}}],{worktreeId:'W',tabId:'t'+id},undefined,identity);
  let snapshot;
  const service = {getHostSnapshot:()=>({profile}),chatTails:tails};
  const feed = new AgentFeed(service,x=>snapshot=x);
  t.mock.method(snapshots,'read',async()=>({payload:{activity:ids.map(sessionId=>({sessionId,tree,time:1,title:'same',active:true}))}}));
  feed.previews.set('h',identity);
  await feed.restore('h','host',identity);
  const a=snapshot.rows.find(row=>row.paneKey===chatPaneKey('A'));
  assert.equal(a.previewPairing,identity);
  for (const ambiguous of [false,true]) {
    const page = handlers(detail,'aboutToAppear restoreChatPreview applyTabSnapshot applyTabs select selectMode missingSession', {
      service:{...service,observeHosts:noop},hostId:'h',worktree:tree,selection:{tabId:''},drafts:new Drafts(),
      views:[],tabs:[],targetPane:a.paneKey,publishView:noop,onSelection:noop,onRestoreMissing:noop
    },{parseAgentViewPreference:()=> 'chat',sessionIdForPane,publishedSession,publishedTab,reconcilePublishedTabs});
    page.aboutToAppear();
    assert.equal(page.views[0].target,'A');
    const tabs=[{id:'tA',sessionId:'B',type:'agent-session'},{id:'t2',sessionId:'A',type:'agent-session'}];
    if(ambiguous) tabs.push({id:'t3',sessionId:'A',type:'agent-session'});
    page.applyTabSnapshot({worktree:'W',publicationEpoch:'p',snapshotVersion:1,activeTabId:'tA',tabs});
    assert.equal(page.views[0]?.target,ambiguous?undefined:'A');
    assert.equal(page.tabsReady,!ambiguous);
    assert.equal(page.publishedChats,!ambiguous);
  }
});

import { verifiedBotChat } from '../entry/src/main/ets/app/ViewedActivity.ets';
import { readBotDirectory } from '../entry/src/main/ets/app/BotConversations.ets';
import { BOTS_ITEMS, BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
const bot = {id:'bot',folderWorkspaceId:'f'};
const old = {id:'stable',liveSessionId:'one',worktreeId:'f'};
const next = {...old,liveSessionId:'two'};
test('D3 the stack reuses only the same pairing, Bot, stable and live chat', () => {
  class BotRoute {constructor(hostId,chat,bot) {Object.assign(this,{hostId,chat,bot,identity});}}
  const items={hostId:'h',bot,identity};
  for (const kind of ['same','live','pair','stale','other','different','closed']) {
    const previous=new BotRoute('h',old,bot);
    if(kind==='pair') previous.identity='other';
    if(kind==='other') previous.bot={...bot,id:'other'};
    if(kind==='different') previous.chat={...old,id:'prior'};
    const stack=[previous,items];
    const page=handlers(index,'openBotItemChat',{
      client:{getHostSnapshot:()=>({state:ConnectionState.Connected,profile})},navigationRequest:0,
      interactive:()=>true,syncRoute:noop,paths:{size:()=>stack.length,getParamByIndex:i=>stack[i],
        getAllPathName:()=>['bot-chat','bot-items'],pop:()=>stack.pop(),
        removeByIndexes:([i])=>stack.splice(i,1),replacePath:({param})=>stack.splice(-1,1,param),
        pushPathByName:(_,route)=>stack.push(route)}
    },{BotRoute,isBotChatRoute:n=>n==='bot-chat',verifiedBotChat});
    page.openBotItemChat(kind==='stale'?{...items}:items,kind==='live'?next:kind==='closed'?{...old,closed:true}:old);
    if(kind==='stale'||kind==='closed') {assert.deepEqual(stack,[previous,items]);continue;}
    assert.equal(stack.length,kind==='other'||kind==='different'?3:1);
    assert.equal(stack.at(-1)===previous,kind==='same');
    assert.equal(stack.at(-1).identity,identity);
    assert.equal(stack.at(-1).chat.liveSessionId,kind==='live'?'two':'one');
  }
});
test('D3 a replacement in the same connection revokes the old target before pending tabs resolve',async()=>{
  const pending=Promise.withResolvers();
  const route={hostId:'h',bot,chat:old,selectTab:true,selectionEpoch:1};
  const rpc={status:async()=>({capabilities:[BOTS_MOBILE]}),readBotChatTree:async()=>({
    chats:[{chatId:'stable',liveSessionId:'two'}]})};
  const actions=[];
  const page=handlers(index,'loadBotChats acceptTarget',{
    visible:true,present:true,isCurrentRoute:()=>true,state:ConnectionState.Connected,route,epoch:1,
    chatsEpoch:1,verifiedEpoch:1,chatsRequest:0,pane:{},service:{rpcFor:()=>rpc},
    stopTabStream:()=>actions.push('stop'),publishView:()=>actions.push('leave'),onBack:()=>actions.push('back'),
    loadBotTabs:()=>pending.promise
  },{readBotDirectory,BOTS_ITEMS,BOTS_MOBILE,verifiedBotChat});
  const loading=page.loadBotChats(true);
  await new Promise(setImmediate);
  assert.equal(page.verifiedEpoch,-1);
  assert.equal(page.present,false);
  assert.equal(page.pane,undefined);
  assert.equal(route.selectTab,false);
  assert.deepEqual(actions,['stop','leave','back']);
  pending.resolve(undefined);
  await loading;
  assert.equal(actions.length,3);
});

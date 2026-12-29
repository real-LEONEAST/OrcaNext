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
  const rpc={status:async()=>({capabilities:[BOTS_MOBILE]}),readHostCapabilities:async()=>({capabilities:[BOTS_MOBILE]}),readBotChatTree:async()=>({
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

import { attachmentTiming, AttachmentStage } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
import { chatImageFile } from '../entry/src/main/ets/ui/models/AttachmentTransfer.ets';
function attachmentPage() {
  const calls=[];
  const item=name=>({uri:name,name,image:chatImageFile(name),transfer:{phase:'queued',percent:0}});
  const rpc={prepareChatMessage:(id,f,t,photos)=>({envelope:{clientOperationId:'one',sessionId:id},body:{blocks:photos.map(path=>({path,type:'image-ref'}))}}),
    sendChat:async()=>{calls.push('submit');return {ok:true};}};
  const actions={pick:async()=>[item('mock.jpg')],upload:async()=>({path:'mock'})};
  const ui=handlers(pane,'imagesAllowed attachmentHint pickAttachments canPasteImages pasteImages preupload transferAttachment retryAttachment submitChat send settleSend rewindBinding loadChatOptions syncChatOptions setChatOption',{
    visible:true,active:true,online:true,phoneAttachments:true,previewIdentity:identity,hostId:'h',sessionId:'chat',
    connectionEpoch:1,canWrite:true,generation:1,modelRevision:0,draft:new ChatDraft(),timeline:{fence:2,journalEpoch:'j',trackFence:noop},
    optionsRequest:0,optionsBinding:'',getUIContext:()=>({getHostContext:noop}),
    service:{getHostSnapshot:()=>({state:ConnectionState.Connected,connectionEpoch:1,profile}),rpcFor:()=>rpc},
    handleCommand:async()=>false,queueWhileBusy:()=>false,settlePublishedSend:noop,scheduleBottom:noop,
    renderTimeline:noop,wantsCommands:()=>false
  },{attachmentTiming,AttachmentStage,MAX_DRAFT_ATTACHMENTS:5,friendlyError:String,
    localizedArgs:(key,...args)=>[key,...args].join(' '),
    CHAT_ATTACHMENT_MAX_BYTES:32,packClipboardImage:(...args)=>actions.pack(...args),
    readClipboardImages:(...args)=>actions.clipboard(...args),
    pickChatAttachments:async()=>{calls.push('pick');return actions.pick();},
    uploadPickedChatAttachment:async()=>{calls.push('upload');return actions.upload();}});
  const allow=acceptsImages=>{ui.chatOptions={current:{},acceptsImages};ui.optionsBinding=ui.rewindBinding();};
  return {ui,calls,actions,item,rpc,allow};
}
test('D5 pending, denied, supported and confirmed legacy options guard photos without blocking ordinary files',async()=>{
  for(const capability of ['pending',false,true,undefined]) {
    const {ui,calls,actions,item,allow}=attachmentPage();
    if(capability!=='pending')allow(capability);
    const permitted=capability===true || capability===undefined;
    await ui.pickAttachments(true);
    assert.equal(ui.canPasteImages(),permitted);
    assert.equal(calls.filter(c=>c==='pick').length,Number(permitted));
    assert.equal(calls.filter(c=>c==='upload').length,Number(permitted));
    actions.pick=async()=>[item('file.PNG'),item('doc.txt')];
    await ui.pickAttachments(false);
    assert.deepEqual(ui.draft.attachments.map(row=>row.name),permitted?['mock.jpg','file.PNG','doc.txt']:['doc.txt']);
    await new Promise(setImmediate);
    assert.equal(calls.filter(c=>c==='upload').length,permitted?2:0);
    await ui.send();
    assert.equal(calls.filter(c=>c==='upload').length,permitted?3:1);
    assert.equal(calls.at(-1),'submit');
  }
});
test('D5 stale model replies, picker, transfer, retry and final image send cannot cross a capability change',async()=>{
  const {ui,calls,actions,item,rpc,allow}=attachmentPage();
  const options=Promise.withResolvers(),picker=Promise.withResolvers(),upload=Promise.withResolvers();
  allow(true);
  rpc.readChatOptions=()=>options.promise;
  const waiting=ui.loadChatOptions(1);
  assert.equal(ui.imagesAllowed(),false);
  ui.timeline.fence++; // Supersede the pending binding. Same-binding reads now share one request.
  rpc.readChatOptions=async()=>({current:{},acceptsImages:false});
  await ui.loadChatOptions(1);
  options.resolve({current:{},acceptsImages:true});
  await waiting;
  assert.equal(ui.imagesAllowed(),false);
  allow(true);
  actions.pick=()=>picker.promise;
  const pending=ui.pickAttachments(true);
  rpc.setChatOption=async()=>({ok:true});
  await ui.setChatOption('model','changed');
  picker.resolve([item('picture.png')]);
  await pending;
  assert.deepEqual(ui.draft.attachments,[]);
  allow(true);
  ui.draft.attachments=[item('photo.webp')];
  actions.upload=()=>upload.promise;
  ui.preupload(ui.draft.attachments[0]);
  const sending=ui.send();
  await new Promise(setImmediate);
  assert.deepEqual(calls,['pick','upload']);
  allow(false);
  upload.resolve({path:'photo'});
  await sending;await new Promise(setImmediate);
  assert.deepEqual(ui.draft.attachments[0].transfer,{phase:'queued',percent:0});
  ui.draft.attachments[0].transfer={phase:'failed',percent:0};
  await ui.retryAttachment(ui.draft.attachments[0]);
  await ui.submitChat(rpc,{body:{blocks:[{type:'image-ref'}]}},true);
  await ui.send();
  assert.deepEqual(calls,['pick','upload']);
  allow(true);
  ui.connectionEpoch++;
  assert.equal(ui.imagesAllowed(),false);
});

import { botChatAsks, readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { CHAT_STATUS_FEED } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { groupBotItems, itemEventNumber } from '../entry/src/main/ets/rpc/BotRpc.ets';
const items = read('ui/BotItemsPage');
test('D7 items and live asks resolve independently, including real status readiness, failure and retry',async()=>{
  const host={profile,state:ConnectionState.Connected,connectionEpoch:1};
  const route={hostId:'h',bot,identity};
  const tree=Promise.withResolvers();
  const frames=[],clicks=[];
  let timeout;
  const rpc=new RuntimeRpc({subscribe(_m,_p,_u,_a,fn){frames.push(fn);return {unsubscribe:async()=>{}};}},{});
  rpc.status=async()=>({capabilities:[BOTS_MOBILE,CHAT_STATUS_FEED,BOTS_ITEMS]});
  rpc.readBotChatTree=()=>tree.promise;
  const service={getHostSnapshot:()=>host,rpcFor:()=>rpc};
  const root=handlers(index,'needsYouCount updateDetailCount',{sharedNeedsYou:{h:{bot:1}},countRoute:route,client:service});
  const meta=handlers(index,'loadMeta metaChanged botSegmentOptions',{service,route,chatsRequest:0,epoch:1,
    active:true,visible:true,chatIdentity:identity,state:host.state,itemCount:-1,needsYouCount:1,asks:[],
    onBadge:(...args)=>root.updateDetailCount(route,...args)},
    {readBotConversations,BOTS_MOBILE,CHAT_STATUS_FEED,botChatAsks,botItemsLabel:String,
      setTimeout:fn=>{timeout=fn;return 42;},clearTimeout:()=>{timeout=undefined;}});
  const child=handlers(items,'online allConfirmed visibleAsks openAsk refresh verifyCapabilities currentRead',{
    service,active:true,visible:true,embedded:true,hostId:'h',bot,epoch:1,state:host.state,token:0,caps:[],capsEpoch:0,
    scope:'test',items:[],uid:'',seen:0,selected:[],askSession:()=>({accept:noop}),loadPartialAsks:noop,
    onAsk:chat=>clicks.push(chat.liveSessionId),onCount:count=>{meta.itemCount=count;}
  },{BOTS_ITEMS,beginAskRead:noop,itemEventNumber,groupBotItems,snapshotKind:()=> 'test',snapshots:{write:noop}});
  const sync=()=>Object.assign(child,{chatAsks:meta.asks,chatLoading:meta.chatsLoading,
    chatConfirmed:meta.chatConfirmed,chatError:meta.metaFailed});
  rpc.readBotItems=async()=>({items:[],seenEventId:'e0'});
  const loading=meta.loadMeta();
  await child.refresh();
  assert.equal(child.loading,false);
  assert.equal(child.stale,false);
  assert.equal(sync().allConfirmed(),false);
  const item={owner:{botId:bot.id},uid:'own',lastEventId:'e3',status:'needs_you'};
  rpc.readBotItems=async()=>({items:[item,{...item,status:'done',lastEventId:'e1'},
    {...item,owner:{botId:'other'}}],seenEventId:'e0'});
  await child.refresh();
  assert.equal(meta.itemCount,1);
  assert.equal(child.items.length,1);
  tree.resolve({chats:[{chatId:'stable',liveSessionId:'two'}]});
  await loading;
  assert.equal(sync().allConfirmed(),false);
  assert.equal(meta.chatsLoading,true);
  const initialDeadline=timeout;
  frames[0]({type:'status',session:{sessionId:'unrelated'}});
  assert.equal(timeout,initialDeadline,'deltas must not extend the snapshot deadline');
  timeout();
  assert.equal(meta.metaFailed,true);
  assert.equal(meta.chatsLoading,false);
  assert.equal(sync().allConfirmed(),false);
  const ask={sessionId:'two',awaitsQuestion:{itemId:'q',text:'example'}};
  frames[0]({type:'snapshot',sessions:[ask,{...ask,sessionId:'unrelated'}]});
  assert.equal(sync().allConfirmed(),true);
  assert.equal(child.visibleAsks().length,1);
  assert.equal(meta.botSegmentOptions()[0].badgeCount,2);
  assert.equal(root.needsYouCount(route),2);
  assert.equal(root.needsYouCount({...route,identity:'other'}),1);
  assert.equal(root.needsYouCount({...route,bot:{id:'other'}}),0);
  const row=child.visibleAsks()[0];
  child.openAsk(row);
  frames[0](undefined,new Error('offline'));
  assert.equal(sync().allConfirmed(),false);
  assert.equal(meta.metaFailed,true);
  assert.equal(child.visibleAsks().length,1);
  child.openAsk(row);
  assert.deepEqual(clicks,['two']);
  await meta.loadMeta(true);
  frames[0]({type:'snapshot',sessions:[]});
  assert.equal(sync().allConfirmed(),false);
  frames[1]({type:'snapshot',sessions:[]});
  assert.equal(sync().allConfirmed(),true);
  assert.equal(root.needsYouCount(route),1);
  assert.equal(child.visibleAsks().length,0);
  child.openAsk(row);
  assert.deepEqual(clicks,['two']);
  meta.active=false;meta.metaChanged();
});
test('D7 a chat with its own ask plus a worker is two sources even with repeated status and worker rows',()=>{
  const row={...old,ownNeedsYou:true,waitingWorkers:[{key:'w',dispatchId:'d'},{key:'changed',dispatchId:'d'}]};
  assert.deepEqual(botChatAsks([row,row],new Map([['one',{sessionId:'one',awaitsQuestion:{itemId:'q'}}]]))
    .map(a=>a.key),['chat:one','worker:w']);
});

function statusTransport() {
  const frames = [], stopped = [];
  const host = { profile, state: ConnectionState.Connected, connectionEpoch: 1 };
  const wire = {
    get connectionEpoch() { return host.connectionEpoch; },
    subscribe(method, _params, _un, _args, receive) {
      assert.equal(method, 'agentSession.subscribeStatus');
      const index = frames.length;
      frames.push(receive);
      return { unsubscribe: async () => { stopped.push(index); } };
    }
  };
  const rpc = new RuntimeRpc(wire, {});
  rpc.status = async () => ({ capabilities: [BOTS_MOBILE, CHAT_STATUS_FEED, BOTS_ITEMS] });
  const tree = { chats: [{ chatId: 'stable', liveSessionId: 'two' }] };
  rpc.readBotChatTree = async () => tree;
  const ask = { sessionId: 'two', awaitsQuestion: { itemId: 'ask', text: 'current' } };
  return { frames, stopped, host, rpc, tree, ask };
}

function retainedItems({ host, rpc }) {
  const route = { hostId: 'h', bot, identity };
  const service = { getHostSnapshot: () => host, rpcFor: () => rpc };
  const root = handlers(index, 'needsYouCount updateDetailCount', {
    sharedNeedsYou: { h: { bot: 1 } }, countRoute: route, client: service
  });
  const timers = new Map(), clicks = [];
  const previous = { key: 'chat:one', chat: old, question: 'old' };
  let timer = 0;
  const meta = handlers(index.slice(index.indexOf('struct BotDetailPage {')),
    'loadMeta metaChanged botSegmentOptions aboutToDisappear', {
      service, route, chatsRequest: 0, epoch: 1, active: true, visible: true, chatIdentity: identity,
      state: host.state, itemCount: 1, needsYouCount: 1, asks: [previous],
      onBadge: (...args) => root.updateDetailCount(route, ...args)
    }, {
      readBotConversations, BOTS_MOBILE, CHAT_STATUS_FEED, botChatAsks, botItemsLabel: String,
      setTimeout(fn, ms) { assert.equal(ms, 10000); timers.set(++timer, fn); return timer; },
      clearTimeout(id) { timers.delete(id); }
    });
  const list = handlers(items, 'manualRefresh openAsk visibleAsks online allConfirmed', {
    visible: true, embedded: true, active: true, confirmed: true, state: host.state,
    onItemsChanged: () => meta.loadMeta(true), requestRefresh: noop, onAsk: chat => clicks.push(chat.liveSessionId)
  });
  function sync() {
    return Object.assign(list, { chatAsks: meta.asks, chatError: meta.metaFailed,
      chatLoading: meta.chatsLoading, chatConfirmed: meta.chatConfirmed });
  }
  function expire() {
    assert.equal(timers.size, 1);
    const [[id, fn]] = timers;
    timers.delete(id);
    fn();
    assert.equal(meta.metaFailed, true);
    assert.equal(sync().allConfirmed(), false);
    return fn;
  }
  function confirm() {
    assert.equal(sync().allConfirmed(), true);
    assert.equal(list.visibleAsks().length, 1);
    assert.equal(list.visibleAsks()[0].chat.liveSessionId, 'two');
    assert.equal(meta.botSegmentOptions()[0].badgeCount, 2);
    assert.equal(root.needsYouCount(route), 2);
    assert.equal(timers.size, 0);
  }
  return { meta, list, timers, clicks, previous, sync, expire, confirm };
}

for (const multiple of [false, true]) {
  test('D7 manual refresh replaces a stalled stream once before a delayed tree with ' +
    (multiple ? 'shared observers' : 'one observer'), async () => {
    const transport = statusTransport();
    const { frames, stopped, rpc, tree, ask } = transport;
    const page = retainedItems(transport);
    const peer = multiple ? retainedItems(transport) : undefined;
    const observed = [];
    const stop = multiple ? rpc.observeChatStatus('two', (row, confirmed) => {
      if (confirmed) observed.push(row?.awaitsQuestion?.itemId);
    }) : undefined;
    await page.meta.loadMeta();
    await peer?.meta.loadMeta();
    assert.equal(frames.length, 1);
    frames[0]({ type: 'status', session: { sessionId: 'unrelated' } });
    const staleTimer = page.expire();
    const peerTimer = peer?.expire();
    assert.deepEqual(page.list.visibleAsks(), [page.previous]);
    page.list.openAsk(page.previous);
    assert.deepEqual(page.clicks, []);
    const gate = Promise.withResolvers();
    rpc.readBotChatTree = () => gate.promise;
    page.list.manualRefresh();
    assert.equal(frames.length, 2, 'do not wait for the directory to fence off the stalled subscription');
    page.list.manualRefresh();
    peer?.list.manualRefresh();
    assert.equal(frames.length, 2);
    assert.deepEqual(stopped, [0]);
    frames[0]({ type: 'snapshot', sessions: [ask] });
    frames[0]({ type: 'end' });
    gate.resolve(tree);
    await new Promise(setImmediate);
    staleTimer();
    peerTimer?.();
    assert.equal(page.sync().allConfirmed(), false);
    assert.equal(page.meta.metaFailed, false);
    assert.equal(page.timers.size, 1);
    page.list.manualRefresh();
    await new Promise(setImmediate);
    assert.equal(frames.length, 2);
    frames[1]({ type: 'snapshot', sessions: [ask] });
    page.confirm();
    peer?.confirm();
    assert.deepEqual(observed, multiple ? ['ask'] : []);
    frames[0]({ type: 'removed', sessionIds: ['two'] });
    frames[0](undefined, new Error('late'));
    page.confirm();
    page.list.openAsk(page.previous);
    page.list.openAsk(page.list.visibleAsks()[0]);
    assert.deepEqual(page.clicks, ['two']);
    page.list.manualRefresh();
    await new Promise(setImmediate);
    assert.equal(frames.length, 2, 'healthy stream is shared');
    page.confirm();
    frames[1]({ type: 'end' });
    assert.equal(page.sync().allConfirmed(), false);
    assert.equal(page.list.visibleAsks().length, 1);
    page.list.openAsk(page.list.visibleAsks()[0]);
    assert.equal(page.clicks.length, 1);
    page.list.manualRefresh();
    await new Promise(setImmediate);
    assert.equal(frames.length, 3);
    assert.deepEqual(stopped, [0,1]);
    frames[1]({ type: 'snapshot', sessions: [ask] });
    assert.equal(page.sync().allConfirmed(), false);
    frames[2]({ type: 'snapshot', sessions: [ask] });
    page.confirm();
    peer?.confirm();
    page.meta.active = false;
    page.meta.metaChanged();
    page.meta.aboutToDisappear();
    if (multiple) {
      assert.deepEqual(stopped, [0,1]);
      peer.meta.aboutToDisappear();
      frames[2]({ type: 'status', session: { ...ask, awaitsQuestion: { ...ask.awaitsQuestion, itemId: 'later' } } });
      assert.equal(observed.at(-1), 'later');
      stop();
    }
    assert.deepEqual(stopped, [0,1,2]);
  });
}

test('D7 deadlines and frames from hidden, abandoned or reconnected streams cannot clear newer data', async () => {
  const transport = statusTransport();
  const { frames, stopped, host, ask, rpc } = transport;
  const page = retainedItems(transport);
  await page.meta.loadMeta();
  const hiddenTimer = [...page.timers.values()][0];
  page.meta.active = false;
  page.meta.metaChanged();
  assert.equal(page.timers.size, 0);
  hiddenTimer();
  page.list.manualRefresh();
  assert.equal(frames.length, 1);
  assert.deepEqual(stopped, [0]);
  page.meta.active = true;
  await page.meta.loadMeta(true);
  page.expire();
  frames[1]({ type: 'snapshot', sessions: [ask] });
  page.confirm();
  page.list.manualRefresh();
  await new Promise(setImmediate);
  assert.equal(frames.length, 2, 'late full snapshot before refresh is authoritative');
  const seen = [];
  const close = rpc.observeChatStatus('two', state => seen.push(state));
  host.connectionEpoch++;
  page.meta.epoch = host.connectionEpoch;
  await page.meta.loadMeta(true);
  assert.equal(frames.length, 3);
  assert.deepEqual(stopped, [0,1]);
  frames[1]({ type: 'snapshot', sessions: [ask] });
  assert.equal(page.sync().allConfirmed(), false);
  frames[2]({ type: 'snapshot', sessions: [ask] });
  page.confirm();
  assert.equal(seen.length, 1, 'previous connection observer has no authority in the new epoch');
  frames[2]({ type: 'end' });
  await page.meta.loadMeta(true);
  const late = [...page.timers.values()][0];
  page.meta.aboutToDisappear();
  assert.equal(page.timers.size, 0);
  late();
  assert.equal(page.meta.retryStatuses, undefined);
  assert.deepEqual(stopped, [0,1,2,3], 'old observers cannot keep the new connection subscribed');
  close();
  assert.deepEqual(stopped, [0,1,2,3]);
});

test('pre-upload edits remain live, early tap never queues; partial retry and out-of-order receipts preserve order',async()=>{
  const {ui,calls,actions,item,allow,rpc}=attachmentPage();allow(true);
  const first=Promise.withResolvers(), second=Promise.withResolvers();
  actions.pick=async()=>[item('a.png'),item('b.png')];
  const attempts=[first,second];actions.upload=()=>attempts.shift().promise;
  let sent,finish=Promise.withResolvers();
  rpc.prepareChatMessage=(id,f,text,photos)=>({body:{blocks:photos.map(path=>({type:'image-ref',path}))},envelope:{sessionId:id,clientOperationId:'one'},text});
  rpc.sendChat=async msg=>{calls.push('submit');sent=msg;return finish.promise};
  await ui.pickAttachments(true);
  assert.deepEqual(calls,['pick','upload','upload']);assert.equal(ui.draft.busy,false);
  ui.draft.editText('multi');await ui.send();assert.match(ui.sendProblem,/photo_not_ready/);
  second.resolve({path:'second'});first.reject(Error('broken'));await new Promise(setImmediate);
  assert.deepEqual(ui.draft.attachments.map(x=>x.transfer.phase),['failed','ready']);
  await ui.send();assert.equal(calls.includes('submit'),false);
  actions.upload=async()=>({path:'first'});await ui.retryAttachment(ui.draft.attachments[0]);
  await new Promise(setImmediate);assert.equal(calls.includes('submit'),false);
  const pending=ui.send();await ui.send();await new Promise(setImmediate);
  assert.equal(calls.filter(x=>x==='submit').length,1);
  assert.deepEqual(sent.body.blocks.map(x=>x.path),['first','second']);assert.equal(sent.text,'multi');
  assert.equal(calls.filter(x=>x==='upload').length,3);
  ui.draft.editText('edited while sending');finish.resolve({ok:true});await pending;
  assert.equal(ui.draft.text,'edited while sending');
  assert.equal(ui.draft.pendingSend,undefined);
});
test('pre-upload cannot claim a replacement URI, switched host, chat, epoch, model, retired draft or canceled item',async()=>{
  for(const mode of ['uri','host','session','epoch','model','unpair','remove']){
    const {ui,calls,actions,allow}=attachmentPage();allow(true);
    const old=Promise.withResolvers();actions.upload=()=>old.promise;await ui.pickAttachments(true);
    const selected=ui.draft;
    if(mode==='uri'||mode==='remove')selected.attachments=[];
    if(mode==='uri'){actions.upload=async()=>({path:'fresh'});await ui.pickAttachments(true)}
    if(mode==='host')ui.hostId='other';
    if(mode==='session')ui.sessionId='other';
    if(mode==='epoch')ui.connectionEpoch++;
    if(mode==='model')ui.modelRevision++;
    if(mode==='unpair')selected.retire();
    old.resolve({path:'stale'});await new Promise(setImmediate);
    assert.equal(selected.attachments.some(x=>x.transfer.uploaded?.path==='stale'),false,mode);
    if(mode==='uri')assert.equal(selected.attachments[0].transfer.uploaded.path,'fresh');
    assert.equal(calls.includes('submit'),false);
  }
});

import * as mentions from '../entry/src/main/ets/ui/models/ChatMentions.ets';

test('mixed RichEditor paste keeps text and image order, retries only the failed upload, never submits automatically', async () => {
  const {ui, actions, item, calls, allow, rpc} = attachmentPage();
  allow(true);
  ui.draft.editText('old!');
  const packed = [];
  actions.pack = async (picture, name, budget) => {
    packed.push([picture.n, budget]);
    return {...item(picture.n+'.png'), bytes:new ArrayBuffer(3)};
  };
  const first = Promise.withResolvers(), second = Promise.withResolvers(), results = [first,second];
  actions.upload = () => results.shift().promise;
  let pending;
  const editor = handlers(read('ui/ChatRichInput'), 'acceptChange', {
    draft:ui.draft, ready:true, canPasteImages:true, onInput:(raw, caret)=>ui.draft.editText(raw,caret),
    onImage:pictures=>{ pending=ui.pasteImages(pictures); }
  }, mentions);
  const images = [{valuePixelMap:{n:1}},{valuePixelMap:{n:2}}];
  assert.equal(editor.acceptChange({rangeBefore:{start:0,end:3},
    replacedSpans:[{value:'a文字',offsetInSpan:[1,3]}, {value:'🙂'}],replacedImageSpans:images}),false);
  await ui.pasteImages([{n:3}]);
  await pending;
  assert.equal(ui.draft.text,'文字🙂!');
  assert.equal(ui.draft.caret,4);
  assert.deepEqual(packed,[[1,32],[2,29]]);
  assert.deepEqual(calls,['upload','upload']);
  second.resolve({path:'second'});first.reject(Error('failed'));
  await new Promise(setImmediate);
  await ui.send();
  assert.deepEqual(ui.draft.attachments.map(x=>x.transfer.phase), ['failed','ready']);
  actions.upload = async()=>({path:'first'});
  await ui.retryAttachment(ui.draft.attachments[0]);
  await new Promise(setImmediate);
  assert.deepEqual(calls,['upload','upload','upload']);
  const sent=[];
  rpc.sendChat=async msg=>{sent.push(msg);return {ok:true}};
  await Promise.all([ui.send(),ui.send()]);
  assert.equal(sent.length,1);
  assert.deepEqual(sent[0].body.blocks.map(x=>x.path),['first','second']);
});

test('clipboard and rich packing cannot follow a different destination even when the new one passes capability gates', async () => {
  for(const mode of ['host','pair','connection','session','draft','rpc','model','retired']) {
    for(const rich of [true,false]) {
      const {ui,actions,item,calls,allow,rpc}=attachmentPage();
      allow(true);
      const wait=Promise.withResolvers();
      actions.pack=actions.clipboard=()=>wait.promise;
      const original=ui.draft;
      const pending=ui.pasteImages(rich?[{}]:undefined);
      assert.equal(ui.picking,true);
      const next={...profile};
      if(mode==='host') next.hostId=ui.hostId='other';
      if(mode==='pair') next.pairedDeviceId='changed';
      if(mode==='connection') ui.connectionEpoch++;
      if(mode==='session') ui.sessionId='new';
      if(mode==='draft') ui.draft=new ChatDraft();
      if(mode==='retired') original.retire();
      if(mode==='model') ui.modelRevision++;
      if(mode==='rpc') { const other={...rpc};ui.service.rpcFor=()=>other; }
      ui.previewIdentity=pairingScope(next);
      ui.service.getHostSnapshot=()=>({state:ConnectionState.Connected,connectionEpoch:ui.connectionEpoch,profile:next});
      allow(true);
      wait.resolve(rich?item('a.png'):[item('a.png')]);
      await pending;
      assert.equal(ui.picking,false);
      assert.deepEqual(calls,[],mode);
      assert.equal(original.attachments.length,0);
      assert.equal(ui.draft.attachments.length,0);
    }
  }
});

test('rich paste count and byte caps leave text intact, ordinary clipboard deduplicates URIs and retains order',async()=>{
  const {ui,actions,item,calls,allow}=attachmentPage();
  allow(true);
  ui.draft.editText('typed');
  actions.pack=async()=>({...item('large.png'),bytes:new ArrayBuffer(33)});
  await ui.pasteImages(Array(6).fill({}));
  assert.match(ui.sendProblem,/attach_limit/);
  await ui.pasteImages([{}]);
  assert.match(ui.sendProblem,/clipboard_failed/);
  assert.deepEqual(calls,[]);
  assert.equal(ui.draft.text,'typed');
  actions.clipboard=async()=>[item('a.png'),item('a.png'),item('b.png')];
  await ui.pasteImages();
  assert.deepEqual(ui.draft.attachments.map(x=>x.uri),['a.png','b.png']);
  assert.deepEqual(calls,['upload','upload']);
});

test('single PixelMap uses the same target gates and never falls back to reading the clipboard',async()=>{
  const {ui,actions,item,calls,allow}=attachmentPage();
  const picture = {id: 'one'};
  const packed = [];
  actions.pack=async source=>{packed.push(source);return item('single.png')};
  actions.clipboard=async()=>{calls.push('clipboard');return []};
  allow(false);
  await ui.pasteImages(picture);
  assert.deepEqual(packed,[]);
  allow(true);
  await ui.pasteImages(picture);
  assert.deepEqual(packed,[picture]);
  assert.deepEqual(ui.draft.attachments.map(x=>x.uri),['single.png']);
  assert.deepEqual(calls,['upload']);
});

for(const entry of ['history','detail'])test('only the locally deleted session is retried via '+entry,async t=>{
  const {fileIo}=await import('@kit.CoreFileKit');
  const {files}=await import('./platform/sealed.mjs');
  const {OrcaClientService}=await import('../entry/src/main/ets/app/OrcaClientService.ets');
  const {EncryptedDraftStore}=await import('../entry/src/main/ets/storage/EncryptedDraftStore.ets');
  const {ChatTailCache}=await import('../entry/src/main/ets/storage/ChatTailCache.ets');
  files.clear();
  const drafts=new Drafts();
  drafts.storage=new EncryptedDraftStore('/private/retry');
  drafts.bind('h',identity);
  const edit=async id=>{
    const d=drafts.chat('h',id,identity);
    await d.loading;
    d.editText(id);
    await drafts.storage.flush();
  };
  await edit('a');
  const target=[...files.keys()].find(k=>k.includes('-d1-'));
  await edit('b');
  let denied=true,calls=0;
  const unlink=fileIo.unlink;
  t.mock.method(fileIo,'unlink',async name=>{
    if(denied && name===target)throw Error('no unlink');
    await unlink(name);
  });
  const service=Object.assign(Object.create(OrcaClientService.prototype),{drafts,chatTails:new ChatTailCache(),
    sentImages:{clear:noop},getHostSnapshot:()=>({profile,connectionEpoch:3}),
    rpcFor:()=>({deleteChat:async()=>{calls++;return {outcome:'deleted'}}})});
  const tab={sessionId:'a',id:'tab'},row={id:'row',chat:tab};
  let retry,feedback='',host;
  const state={service,hostId:'h',visible:true,selectedId:'tab',tabs:[tab],capabilities:['del'],
    connectedTo:()=>true,tabScope:()=>'',refresh:noop,current:()=>true,request:0,canDelete:true,rows:[row],restartOffers:[],
    getUIContext:()=>({showAlertDialog:options=>{feedback=options.message;retry=options.secondaryButton.action},
      getPromptAction:()=>({showToast:opts=>feedback=opts.message})})};
  if(entry==='history'){
    host=handlers(read('ui/AgentHistorySheet'),'delete',state);
    await host.delete(row,3);
    retry=host.retryDeletion;
    assert.deepEqual(host.rows,[]);
  } else {
    host=handlers(detail,'deleteChat',state,{publishedTab:()=>true,PHONE_DELETE:'del'});
    await host.deleteChat(tab,'',3);
  }
  const status=()=>entry==='history'?host.problem:feedback;
  assert.equal(status(),'app.string.chat_cleanup_pending');
  assert.ok(files.has(target));
  assert.equal(await service.retryChatCleanup('h','a',2),false);
  await retry();await new Promise(resolve=>setImmediate(resolve));
  assert.equal(status(),'app.string.chat_cleanup_pending');
  denied=false;
  await retry();await new Promise(resolve=>setImmediate(resolve));
  assert.equal(status(),'app.string.chat_cleanup_done');
  assert.equal(files.has(target),false);
  assert.equal(calls,1);
  assert.equal(files.size,1);
  await edit('a');
  await retry();await new Promise(resolve=>setImmediate(resolve));
  assert.equal(files.size,2);
  assert.equal(calls,1);
});

for(const remaining of [0,1,3,5])test('system paste keeps the accepted prefix and reports omitted image counts, free='+remaining,async()=>{
  const {ui,actions,item,calls,allow}=attachmentPage();
  allow(true);
  ui.draft.editText('kept');
  ui.draft.attachments=Array.from({length:5-remaining},(_,i)=>item('prior'+i+'.png'));
  const picker=read('ui/ChatAttachmentPicker');
  const body=picker.match(/export async function readClipboardImages[^]*?^}/m)[0].replace('export ','');
  const js=ts.transpileModule(body,{compilerOptions:{target:ts.ScriptTarget.ES2022}}).outputText;
  const records=[{mimeType:1,text:'text'},{mimeType:2,pixelMap:1},{uri:'file://a.png'},
    {uri:'file://a.png'},{uri:'file://b.bin'},{mimeType:2,pixelMap:2}];
  let reads=0;
  const packed=[];
  const board={MIMETYPE_PIXELMAP:2,getSystemPasteboard:()=>({getData:async()=>{
    reads++;return {getRecordCount:()=>records.length,getRecord:i=>records[i]};
  }})};
  const pack=async id=>{packed.push(id);return {...item(id+'.png'),bytes:new ArrayBuffer(4)}};
  actions.clipboard=Function('pasteboard','packClipboardImage','fileUri','chatImageFile','readClipboardImageFile',
    js+';return readClipboardImages')(board,pack,{FileUri:class{constructor(uri){this.name=uri}}},chatImageFile,pack);
  await ui.pasteImages();
  const count=Math.min(remaining,3);
  assert.equal(reads,1);
  assert.deepEqual(packed,[1,'file://a.png',2].slice(0,count));
  assert.equal(ui.draft.attachments.length,5-remaining+count);
  assert.equal(ui.draft.text,'kept');
  assert.deepEqual(calls,Array(count).fill('upload'));
  assert.equal(ui.sendProblem,count===3?'':'app.string.clipboard_partial '+count+' '+(3-count));
});

for(const change of ['rpc','draft','epoch','writable','none'])test('a returned photo selection is bound to its initiating UI and RPC: '+change,async()=>{
  const {ui,actions,item,calls,allow,rpc}=attachmentPage();
  allow(true);
  const gate=Promise.withResolvers();
  actions.pick=()=>gate.promise;
  const old=ui.draft,task=ui.pickAttachments(true);
  if(change==='draft')ui.draft=new ChatDraft();
  if(change==='epoch')ui.connectionEpoch++;
  if(change==='writable')ui.canWrite=false;
  const current={...rpc};
  if(change==='rpc')ui.service.rpcFor=()=>current;
  gate.resolve([item('picked.png')]);
  await task;
  assert.deepEqual(calls,change==='none'?['pick','upload']:['pick']);
  assert.equal(old.attachments.length,change==='none'?1:0);
  assert.equal(ui.draft.attachments.length,change==='none'?1:0);
});

for (const phase of ['initial','event','older','submit']) {
  for (const change of ['none','epoch','pair','rpc','retired']) {
    test('live host changes before ArkUI property delivery: '+phase+' / '+change,async()=>{
      const {ui,allow,calls,rpc}=attachmentPage();
      const gate=Promise.withResolvers(),began=Promise.withResolvers();
      const host={profile,state:ConnectionState.Connected,connectionEpoch:ui.connectionEpoch};
      const handled=[];
      const wait=async step=>{if(phase===step){began.resolve();await gate.promise}};
      let push;
      rpc.readChat=async params=>{
        await wait(params.direction==='tail'?'initial':'older');
        return {ok:true,page:{sessionId:ui.sessionId,epoch:'e',items:[]},fence:7};
      };
      rpc.subscribeChat=(_id,cb)=>{push=cb;return {unsubscribe:async()=>{}}};
      const extracted=handlers(pane,'load older',{}, {CHAT_NETWORK_PAGE_SIZE:50});
      ui.service.getHostSnapshot=()=>host;
      ui.service.chatRequested=noop;
      Object.assign(ui,{load:extracted.load,older:extracted.older,stopStream:noop,follow:true,
        loadCapabilities:async()=>{},rememberPromptEpoch:noop,replaceWorkState:noop,updateQueue:noop,replaceWorkflow:noop,
        renderTimeline:()=>{ui.canWrite=true},remoteTailChanged:noop,onReady:noop,loadChatOptions:async()=>{},
        receive:(_event,error)=>{assert.ifError(error);handled.push('event')},windowVersion:0,reportTail:noop,
        handleCommand:async()=>{await wait('submit');return false},
        tail:{pause:noop},timeline:{fence:7,olderCursor:{},reset:()=>handled.push('initial'),trackFence:noop,
          prepend:()=>{handled.push('older');return true}}});
      allow(true);
      const first=ui.load();
      if(phase!=='initial')await first;
      if(phase==='submit')ui.draft.editText('keep');
      const action=phase==='initial'?first:phase==='older'?ui.older():phase==='submit'?ui.send():undefined;
      if(phase!=='event')await began.promise;
      if(change==='rpc'){const next={...rpc};ui.service.rpcFor=()=>next}
      if(change==='epoch')host.connectionEpoch++;
      if(change==='pair')host.profile={...profile,cacheIncarnation:'changed'};
      if(change==='retired')ui.draft.retire();
      if(phase==='event')push({type:'batch'});
      gate.resolve();
      await action;
      const valid=change==='none';
      assert.deepEqual(handled,phase==='initial'&&!valid?[]:
        valid&&['older','event'].includes(phase)?['initial',phase]:['initial']);
      assert.deepEqual(calls,phase==='submit'&&valid?['submit']:[]);
      if(phase==='initial'&&!valid){assert.equal(push,undefined);assert.equal(ui.canWrite,false)}
      if(phase==='submit'&&!valid&&change!=='retired')assert.equal(ui.draft.text,'keep');
    });
  }
}

for (const valid of [false,true])test('a pending host change also gates side actions and obsolete queue releases: current='+valid,async()=>{
  const calls=[];
  const rpc={
    continueChat:async()=>{calls.push('continue');return {outcome:'continued'}},
    chatMcp:async()=>{calls.push('mcp');return {}},
    holdQueueEdit:async()=>{calls.push('release')},
    readCurrentRequests:async()=>{calls.push('requests')}
  };
  const ui=handlers(pane,'continueWork requestMcp closeQueueEdit loadRequests',{
    chatCurrent:()=>valid,online:true,visible:true,canWrite:true,continueTurnId:'turn',sessionId:'s',
    requestMarker:{version:2},capabilities:['continue','mcp'],generation:1,
    editing:{editId:'old'},queueOwner:release=>{if(valid&&release)rpc.holdQueueEdit();return valid},service:{rpcFor:()=>rpc}
  },{PHONE_CONTINUE:'continue',CHAT_MCP:'mcp',friendlyError:String});
  await ui.continueWork();await ui.requestMcp({});ui.closeQueueEdit();
  await ui.loadRequests(ui.requestMarker,false);
  assert.deepEqual(calls,valid?['continue','mcp','release','requests']:[]);
});

test('inline Bot answers require a current connection in addition to a loaded matching journal',()=>{
  const ui=handlers(pane,'timelineReady canAnswerItems',{
    journalEpoch:'E',timeline:{journalEpoch:'E'},loading:false,online:true,readOnly:false,
    canWrite:true,canOpenBotItem:true,chatCurrent:()=>true
  });
  assert.equal(ui.canAnswerItems(),true);
  for(const change of [{journalEpoch:''},{journalEpoch:'stale'},{loading:true},{online:false},
    {readOnly:true},{canWrite:false},{canOpenBotItem:false},{chatCurrent:()=>false}]){
    const before={...ui};
    Object.assign(ui,change);
    assert.equal(ui.canAnswerItems(),false);
    Object.assign(ui,before);
  }
});

for(const phase of ['uploadStart','read','uploadAppend','uploadCommit','normal','cancel']){
  test('upload callbacks never send even an abort to a replacement epoch '+phase,async()=>{
    const {RuntimeRpc}=await import('../entry/src/main/ets/rpc/RuntimeRpc.ets');
    let active=true;
    const seen=[];
    const session={connectionEpoch:3,call:async(method)=>{
      const op=method.split('.')[1];seen.push([op,session.connectionEpoch]);
      if(op===phase)session.connectionEpoch++;
      if(op==='uploadStart')return {uploadId:'id'};
      if(op==='uploadAppend')return {receivedBytes:1};
      if(op==='uploadCommit')return {byteLength:1,path:'one'};
    }};
    const rpc=new RuntimeRpc(session,{});
    const result=rpc.uploadChatAttachment('s','test',1,async()=>{
      if(phase==='read')session.connectionEpoch++;
      if(phase==='cancel')active=false;
      return new Uint8Array([4]);
    },()=>active);
    if(phase==='normal')assert.equal((await result).path,'one');
    else await assert.rejects(result,/canceled/);
    assert.deepEqual(seen.map(r=>r[0]),phase==='cancel'?['uploadStart','uploadAbort']:
      ['uploadStart','read'].includes(phase)?['uploadStart']:phase==='uploadAppend'?['uploadStart','uploadAppend']:
      ['uploadStart','uploadAppend','uploadCommit']);
    assert.ok(seen.every(row=>row[1]===3));
  });
}
for(const reason of ['current','readOnly','permission','rpc','draft','session','connection']){
  test('ordinary file retry rechecks ownership before upload and before applying its receipt '+reason,async()=>{
    const {ui,actions,item,calls}=attachmentPage(),file=item('file.txt');
    file.transfer.phase='failed';ui.draft.attachments=[file];
    let valid=true;ui.chatCurrent=()=>valid;
    const gate=Promise.withResolvers();actions.upload=()=>gate.promise;
    if(reason==='readOnly')ui.readOnly=true;
    const draft=ui.draft,job=ui.retryAttachment(file);
    if(reason==='permission')ui.canWrite=false;
    if(reason==='connection')valid=false;
    if(reason==='rpc')ui.service.rpcFor=()=>({});
    if(reason==='draft')ui.draft=new ChatDraft();
    if(reason==='session')ui.sessionId='changed';
    gate.resolve({path:'safe'});await job;
    assert.deepEqual(calls,reason==='readOnly'?[]:['upload']);
    assert.equal(draft.attachments[0].transfer.phase==='ready',reason==='current');
    assert.equal(draft.busy,false);
  });
}

for(const outcome of ['current','stale','stale-error','denied','reload'])for(const key of ['model','goal','compact','mcp','continue','approval','queue','stop']){
  test('a completed '+key+' action cannot act on another binding: '+outcome,async()=>{
    const calls=[],gate=Promise.withResolvers(),draft=new ChatDraft();
    const rpc={}, run=async()=>{calls.push('action');return gate.promise};
    for(const method of ['setChatOption','changeThreadGoal','conversationCommand','chatMcp','continueChat','respondToPrompt','writeQueue','cancelChat'])rpc[method]=run;
    const approval={itemId:'item',revision:1,body:{kind:'approval',options:[{id:'allow'}]}};
    const ui=handlers(pane,'setChatOption changeGoal submitCommand requestMcp continueWork respond queueAction stopWork',{
      service:{rpcFor:()=>rpc},sessionId:'s',online:true,visible:true,active:true,connectionEpoch:3,generation:1,
      chatCurrent:()=>valid,canWrite:true,draft,chatOptions:{threadGoal:true},capabilities:['goal','mcp','continue'],
      canChangeOption:()=>true,canStopWork:()=>true,continueTurnId:'t',working:key==='stop',promptReady:true,prompts:[approval],
      settledPrompts:new Map(),setPrompts:()=>calls.push('approved'),onReplace:()=>calls.push('navigate'),invalidateTail:noop,
      timeline:{trackFence:()=>calls.push('fence')},loadChatOptions:async()=>{calls.push('options');ui.optionsBinding='ok'},
      load:async()=>calls.push('reload'),deliveryUncertain:()=>false
    },{PHONE_THREAD_GOAL:'goal',CHAT_MCP:'mcp',PHONE_CONTINUE:'continue',friendlyError:String,sendError:String});
    let valid=true;
    const action={model:()=>ui.setChatOption('model','a'),goal:()=>ui.changeGoal({kind:'set',objective:'a'}),
      compact:()=>ui.submitCommand({envelope:{sessionId:'s'}}),mcp:()=>ui.requestMcp({}),continue:()=>ui.continueWork(),
      approval:()=>ui.respond(approval,'allow'),queue:()=>ui.queueAction('cancel','m'),stop:()=>ui.stopWork()};
    const pending=action[key]();assert.deepEqual(calls,['action']);
    if(outcome.startsWith('stale'))valid=false;
    if(outcome==='denied')ui.canWrite=false;
    if(outcome==='reload'){ui.generation++;ui.chatCurrent=()=>true}
    if(outcome==='stale-error')gate.reject(Error('offline'));
    else gate.resolve({ok:true,fence:9,status:'ok',outcome:'continued',value:{state:'completed',
      replacementSessionId:'next',itemId:'item',revision:1,resolution:{state:'resolved'}}});
    await pending;
    const expected={model:['fence','options'],goal:['fence','options'],compact:['navigate'],mcp:[],
      continue:[],approval:['fence','approved'],queue:['fence'],stop:['fence']};
    assert.deepEqual(calls,['action',...(outcome==='current'?expected[key]:[])]);
    assert.equal(!!ui.mcp,key==='mcp'&&outcome==='current');
    assert.equal(ui.continueRequested==='t',key==='continue'&&outcome==='current');
  });
}

for(const scenario of ['held','hide','reload','new epoch','same id','denied','other pane'])test('queue ownership survives '+scenario,async()=>{
  const {RuntimeRpc}=await import('../entry/src/main/ets/rpc/RuntimeRpc.ets');
  const gate=Promise.withResolvers(),seen=[];
  const session={connectionEpoch:1,call:async(method,params)=>{
    seen.push([params.action,session.connectionEpoch]);
    if(seen.length===1)await gate.promise;
    return {status:'held'};
  }};
  const rpc=new RuntimeRpc(session,{});
  rpc.prepareQueueEdit=()=>({messageId:'m',editId:'same',originalText:'ok'});
  const paneFor=()=>handlers(pane,'startQueueEdit closeQueueEdit renewQueueEdit',{
    sessionId:'s',generation:1,service:{rpcFor:()=>rpc},chatCurrent:()=>true,
    online:true,visible:true,canWrite:true,capabilities:['edit']
  },{QUEUE_EDIT:'edit',friendlyError:String});
  const first=paneFor(),job=first.startQueueEdit({});
  const next=scenario==='other pane'?paneFor():first;
  if(!['held','other pane'].includes(scenario)){
    first.visible=scenario!=='hide';first.generation++;first.closeQueueEdit();first.queueBusy=false;
    if(scenario==='new epoch')session.connectionEpoch++;
  }
  if(scenario==='denied')first.canWrite=false;
  const again=['same id','other pane'].includes(scenario);
  if(again)await next.startQueueEdit({});
  gate.resolve();await job;
  assert.equal(!!next.editing,again||scenario==='held');
  if(again)assert.deepEqual(seen,[['acquire',1],['acquire',1]]);
  first.closeQueueEdit();next.closeQueueEdit();next.closeQueueEdit();
  assert.deepEqual(seen.filter(x=>x[0]==='release'),scenario==='new epoch'?[]:[['release',1]]);
});

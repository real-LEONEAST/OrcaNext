import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { files, times } from './platform/sealed.mjs';
import { EncryptedDraftStore } from '../entry/src/main/ets/storage/EncryptedDraftStore.ets';
import { ChatDraft, Drafts } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';

const read = path => readFileSync(new URL('../entry/src/main/ets/' + path + '.ets', import.meta.url), 'utf8').replaceAll('\r','');
const pane = read('ui/ChatPane');
function handlers(source, names, state, extra = {}) {
  const methods = names.split(' ').map(name => source.match(
    new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'))[0]);
  const code = ts.transpileModule('class Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const deps = { pairingScope, ConnectionState, localized: String, $r: String, ...extra };
  return Object.assign(Function(...Object.keys(deps), code + 'return new Page()')(...Object.values(deps)), state);
}

const noop=()=>{};
const methods='loadModelCatalog loadCommands insertFileReference addSheetFile toggleDictation rewind submitChat settleSend checkSend';
for(const op of ['models','commands','mention','file','voice','rewind','refusal','accepted','recorded']){
  for(const mode of ['valid','connection','lost permission','other draft']){
    test('delayed '+op+' ownership '+mode,async()=>{
      const calls=[],gate=Promise.withResolvers(),wait=()=>gate.promise;
      const draft=new ChatDraft();
      draft.editText('initial');
      const rpc={modelCatalog:async()=>{calls.push('catalog');return calls.length===1?wait():{origin:'fresh'}},
        chatCommands:wait,workspace:{fileExists:wait},rewindChat:wait,sendChat:wait,chatSendRecorded:wait};
      const message={envelope:{sessionId:'s',clientOperationId:'op'},body:{blocks:[]}};
      let current=true,voice;
      const ui=handlers(pane,methods,{
        visible:true,online:true,canWrite:true,active:true,sessionId:'s',hostId:'h',agent:'a',
        draft,connectionEpoch:1,generation:1,windowVersion:1,chatCurrent:()=>current,
        timeline:{journalEpoch:'E',fence:1,trackFence:()=>calls.push('track')},
        capabilities:['catalog','recorded'],catalogRequest:0,commandRequest:0,optionOpen:true,optionKind:'model',
        service:{rpcFor:()=>rpc,chatTails:{remove:()=>calls.push('remove')}},
        getUIContext:()=>({getHostContext:noop}),dictation:{start:async(_c,cb)=>{voice=cb}},
        mention:{},canApplyMention:()=>true,applyMention:()=>calls.push('insert'),
        rememberFileReference:()=>calls.push('reference'),worktreeId:'tree',wantsCommands:()=>true,
        rewindOpen:true,currentRewindItem:()=>({itemId:'x'}),load:async()=>calls.push('load'),
        scheduleBottom:()=>calls.push('bottom'),settlePublishedSend:()=>false,deliveryUncertain:()=>false
      },{MODEL_CATALOG:'catalog',MODEL_EFFORTS:'catalog',MODEL_PROGRESS:'catalog',MODEL_SAVED:'catalog',
        SEND_RECORDED:'recorded',MAX_DRAFT_ATTACHMENTS:20,workspaceReference:String,
        restoreRewindDraft:()=>calls.push('restore'),chatRefusalMessage:String,sendError:String,friendlyError:String});
      if(op==='recorded'){draft.pendingSend=message;draft.pendingVersion=draft.version}
      const execute={models:()=>ui.loadModelCatalog(),commands:()=>ui.loadCommands(),mention:()=>ui.insertFileReference('p'),
        file:()=>ui.addSheetFile('p'),voice:()=>ui.toggleDictation(),rewind:()=>ui.rewind(),
        accepted:()=>ui.submitChat(rpc,message,false),refusal:()=>ui.submitChat(rpc,message,false),recorded:()=>ui.checkSend()};
      const job=execute[op]();
      if(mode==='connection')current=false;
      if(mode==='lost permission')ui.canWrite=false;
      if(mode==='other draft'){current=false;ui.draft=new ChatDraft();ui.draft.editText('untouched');ui.draft.busy=true}
      gate.resolve({ok:op!=='refusal',origin:'new',commands:['c'],listingInProgress:true,
        value:{itemId:'x',epoch:'E2'},refusal:{code:'agent_session_checkpoint_stale'},recorded:true});
      if(voice)voice('voice');
      await job;
      const normal=mode==='valid';
      const expected={models:['catalog','catalog'],commands:[],mention:['reference','insert'],file:['reference'],
        voice:[],rewind:['remove','restore','load'],refusal:['track','load'],accepted:['track','bottom'],recorded:['bottom']};
      assert.deepEqual(calls,normal?expected[op]:op==='models'?['catalog']:[]);
      if(op==='commands')assert.equal(!!ui.commands,normal);
      if(op==='voice')assert.equal(draft.text,normal?'initial voice':'initial');
      if(op==='accepted'||op==='recorded')assert.equal(draft.text,'');
      if(mode==='other draft')assert.deepEqual([ui.draft.text,ui.draft.busy],['untouched',true]);
      if(op==='rewind')assert.equal(draft.busy,false);
    });
  }
}

const profile={hostId:'h',publicKeyB64:'synthetic'};
for (const name of ['fixture.txt', 'fixture.png']) {
  for (const change of ['reconnect', 'replace RPC']) {
    test(`attachment retry keeps the upload on its original connection: ${name}, ${change}`, async () => {
      const start = Promise.withResolvers();
      const calls = [];
      const session = epoch => ({
        connectionEpoch: epoch,
        async call(method, params) {
          // Record before replying. The caller intentionally ignores abort errors.
          calls.push([this.connectionEpoch, method, params.uploadId ?? params.sessionId]);
          if (method.endsWith('.uploadStart')) return start.promise;
          if (method.endsWith('.uploadAppend')) return { receivedBytes: 1 };
          if (method.endsWith('.uploadCommit')) return { path: 'stored', byteLength: 1 };
        }
      });
      const original = session(3);
      let rpc = new RuntimeRpc(original, {});
      const draft = new ChatDraft();
      const item = { uri: name, name, image: name.endsWith('.png'), transfer: { phase: 'failed', percent: 0 } };
      draft.attachments = [item];
      const ui = handlers(pane, 'retryAttachment preupload transferAttachment', {
        draft, visible: true, active: true, online: true, canWrite: true, phoneAttachments: true,
        hostId: 'h', sessionId: 's', previewIdentity: pairingScope(profile), connectionEpoch: 3,
        service: { rpcFor: () => rpc }, imagesAllowed: () => true
      }, {
        friendlyError: String,
        uploadPickedChatAttachment: (owner, id, file, active, progress) =>
          owner.uploadChatAttachment(id, file.name, 1, async () => Uint8Array.of(1), active, progress)
      });
      // Photo retry starts a background pre-upload. Wait for that exact transfer, too.
      const transfer = ui.transferAttachment.bind(ui);
      let pending;
      ui.transferAttachment = (...args) => (pending = transfer(...args));
      const retry = ui.retryAttachment(item);
      const expected = [[3, 'agentSessionAttachment.uploadStart', 's']];
      assert.deepEqual(calls, expected);
      if (change === 'reconnect') {
        original.connectionEpoch++;
      } else {
        rpc = new RuntimeRpc(session(4), {});
        expected.push([3, 'agentSessionAttachment.uploadAbort', 'original-upload']);
      }
      start.resolve({ uploadId: 'original-upload' });
      await retry;
      await assert.rejects(pending, { code: 'disconnected' });
      assert.deepEqual(calls, expected);
      assert.notEqual(draft.attachments[0].transfer.phase, 'ready');
    });
  }
}

for(const mode of ['valid','rpc','epoch','pair','hidden']) {
  test('history reveal cannot fetch tabs or navigate after '+mode, async()=>{
    const calls=[],gate=Promise.withResolvers();
    const host={profile:{...profile},state:ConnectionState.Connected,connectionEpoch:3};
    let rpc={revealAgentSession:()=>gate.promise,listTabs:async()=>{calls.push('tabs');return {tabs:[{type:'agent-session',sessionId:'s'}]}}};
    const ui=handlers(read('ui/AgentHistorySheet'),'open current ownsHistory',{
      service:{rpcFor:()=>rpc,getHostSnapshot:()=>host},canReveal:true,online:true,visible:true,
      hostId:'h',worktreeId:'w',identity:pairingScope(profile),request:1,epoch:3,
      onOpened:()=>{calls.push('opened');return true}
    },{hasAuthoritativeTabRead:()=>true});
    const job=ui.open({id:'r',chat:{workspaceId:'w',sessionId:'s'}});
    if(mode==='rpc')rpc={...rpc};
    if(mode==='epoch')host.connectionEpoch++;
    if(mode==='pair')host.profile.cacheIncarnation='other';
    if(mode==='hidden')ui.visible=false;
    ui.opening='active';
    gate.resolve();await job;
    assert.equal(ui.opening,mode==='valid'?'':'active');
    assert.deepEqual(calls,mode==='valid'?['tabs','opened']:[]);
  });
  test('workspace parent rejects delayed tabs and old stream after '+mode, async()=>{
    const calls=[],gate=Promise.withResolvers(),host={profile:{...profile},state:ConnectionState.Connected,connectionEpoch:3};
    let emit,rpc={listTabs:()=>gate.promise,subscribeTabs:(_w,cb)=>{emit=cb;return {}}};
    const ui=handlers(read('ui/SessionDetailPage'),'loadTabs connectedTo',{
      service:{rpcFor:()=>rpc,getHostSnapshot:()=>host},visible:true,present:true,state:ConnectionState.Connected,
      hostId:'h',worktree:{id:'w'},identity:pairingScope(profile),connectionEpoch:3,generation:1,
      views:[{}],stopTabs:noop,stopSlowTimer:noop,isCurrentRoute:()=>true,publishView:noop,
      applyTabSnapshot:()=>calls.push('read'),applyTabs:()=>calls.push('stream')
    },{isPublishedTabSnapshot:()=>true,friendlyError:String});
    const job=ui.loadTabs();
    if(mode==='rpc')rpc={...rpc};
    if(mode==='epoch')host.connectionEpoch++;
    if(mode==='pair')host.profile.cacheIncarnation='other';
    if(mode==='hidden')ui.visible=false;
    gate.resolve({});await job;emit({type:'snapshot'});
    assert.deepEqual(calls,mode==='valid'?['read','stream']:[]);
  });
  test('agent creation never follows an obsolete preflight into a new workspace '+mode,async()=>{
    const calls=[],gate=Promise.withResolvers(),host={profile:{...profile},state:ConnectionState.Connected,connectionEpoch:3};
    let rpc={readAgentCreateSupport:()=>gate.promise,prepareAgentCreate:()=>({agent:'a',envelope:{sessionId:'s'}}),
      createAgent:async()=>{calls.push('create');return {ok:true,value:{sessionId:'s'}}}};
    const ui=handlers(read('ui/AgentLaunchSheet'),'submit finish',{
      service:{rpcFor:()=>rpc,getHostSnapshot:()=>host},visible:true,connectionGeneration:3,
      hostId:'h',worktreeId:'w',requestSeq:1,isCurrent:()=>true,draft:{},selected:'a',
      onCreated:()=>calls.push('created')
    });
    const job=ui.submit();
    if(mode==='rpc')rpc={...rpc};
    if(mode==='epoch')host.connectionEpoch++;
    if(mode==='pair')host.fault={action:'pair'};
    if(mode==='hidden')ui.visible=false;
    gate.resolve({supported:true});await job;
    assert.deepEqual(calls,mode==='valid'?['create','created']:[]);
  });
}

for(const outcome of ['accepted','refused','dropped'])for(const edit of ['mine','clear','both']) {
  test('real command receipt, preview and sealed restart '+outcome+' '+edit,async()=>{
    files.clear();times.clear();
    const open=()=>{const b=new Drafts();b.storage=new EncryptedDraftStore('/private/files');return b};
    const book=open(),draft=book.chat('h','s','id');
    await draft.loading;draft.editText('/compact');await book.storage.flush();
    const gate=Promise.withResolvers(),calls=[];
    const rpc={conversationCommand:()=>{calls.push('command');return gate.promise},sendChat:()=>calls.push('send')};
    const ui=handlers(pane,'submitCommand',{
      visible:true,online:true,canWrite:true,active:true,sessionId:'s',hostId:'h',draft,connectionEpoch:1,generation:1,
      chatCurrent:()=>ui.visible,service:{rpcFor:()=>rpc},onReplace:()=>calls.push('replace'),
      deliveryUncertain:()=>true,invalidateTail:()=>calls.push('drop')
    });
    const job=ui.submitCommand({envelope:{sessionId:'s'}});ui.visible=false;
    const copy=book.preview('h','s','id');copy.editText('next');
    if(edit==='clear')copy.editText('');
    if(edit==='both')draft.editText('elsewhere');
    if(outcome==='dropped')gate.reject(Error('offline'));
    else gate.resolve({ok:outcome==='accepted',value:{state:'completed',replacementSessionId:'other'}});
    await job;await book.storage.flush();
    assert.deepEqual(calls,['command']);
    assert.equal(copy.holdPreview(),edit==='both');
    if(edit==='both'){
      assert.deepEqual([copy.text,copy.originalText],['next','elsewhere']);
      copy.choosePreview(true,copy.originalVersion);
    }
    assert.equal(draft.text,edit==='clear'?'':'next');
    if(edit!=='clear')copy.editText('after');
    await book.storage.flush();
    const restored=open().chat('h','s','id');await restored.loading;
    assert.equal(restored.text,edit==='clear'?'':'after');
    assert.equal(restored.pendingCommand,undefined);
    assert.deepEqual(calls,['command']);
  });
}

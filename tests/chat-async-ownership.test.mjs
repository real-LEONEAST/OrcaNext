import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import ts from 'typescript';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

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

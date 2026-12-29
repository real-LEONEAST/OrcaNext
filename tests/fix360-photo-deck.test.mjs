import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { ANCHOR_PAGE_LIMIT, CHAT_NETWORK_PAGE_SIZE } from '../entry/src/main/ets/storage/CachePolicy.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { photoGallery } from '../entry/src/main/ets/ui/models/PhotoLayout.ets';
import { motionAnimateParam, DISCLOSURE_MS } from '../entry/src/main/ets/ui/theme/Motion.ets';

const read = file => readFileSync(new URL('../entry/src/main/' + file, import.meta.url), 'utf8');
const ui = name => read('ets/ui/' + name + '.ets');
const deck = ui('PhotoDeck'), pane = ui('ChatPane');
function component(body, deps) {
  const js = ts.transpile('class View {\n' + body + '\n}', { target: ts.ScriptTarget.ES2022 });
  return Function(...Object.keys(deps), js + '\nreturn View;')(...Object.values(deps));
}
const Deck = component(deck.slice(deck.indexOf('  private resetDeck'), deck.indexOf('  @Builder')), {
  DISCLOSURE_MS, motionAnimateParam: (ms, reduced) => motionAnimateParam(ms, reduced, 'ease'),
  GestureJudgeResult: { CONTINUE: true, REJECT: false }
});
const path = '/data/agent-session-attachments/11111111-1111-4111-8111-111111111111/photo.jpg';
for (const count of [2,3,5]) {
  test('deck of ' + count + ' cycles in both directions, preserves front on collapse and selects the visible occurrence', () => {
    const taps = [], animations = [];
    const photos = Array.from({ length: count }, (_, i) => ({ source: path, kind: 'image', title: String(i) }));
    const view = Object.assign(new Deck(), { photos, online: true, canOpenMedia: true,
      open: (index, media) => taps.push([index, media.title]),
      getUIContext: () => ({ animateTo: (options, apply) => { animations.push(options.duration); apply(); } }) });
    view.resetDeck();
    const tap = () => view.select(view.offsetIndex(0));
    function swipe(offsetX, offsetY = 0, cancel = false) {
      const event = { offsetX, offsetY };
      if (!view.judge({ tag: 'deck' }, event)) return;
      view.swiping = true;
      view.move(event);
      const before = taps.length;
      tap();
      assert.equal(taps.length, before);
      view.settle(cancel ? undefined : event);
      assert.equal(view.drag, 0);
    }
    swipe(9, 90);
    assert.equal(animations.length, 0);
    swipe(-31); swipe(65, 2, true);
    assert.equal(view.front, 0);
    for (const dir of [1,-1]) {
      for (let step = 1; step <= count; step++) {
        swipe(-dir * 45, 9);
        const expected = (step * dir + count) % count;
        assert.equal(view.front, expected);
        assert.deepEqual(view.layers().map(i => view.depth(i)), count === 2 ? [0,1] : [0,1,2]);
        assert.equal(new Set(view.layers()).size, Math.min(3, count));
        view.toggle();
        assert.ok(view.expanded);
        view.toggle();
        assert.equal(view.front, expected);
        tap();
        assert.deepEqual(taps.at(-1), [expected, String(expected)]);
      }
    }
    assert.ok(animations.every(ms => ms === 160));
    view.reduced = true;
    swipe(-32);
    assert.equal(animations.at(-1), 0);
    view.resetDeck();
    assert.equal(view.front, 0);
  });
}

test('both chats use the same solid, clipped placeholder and exclusive horizontal gesture across layouts', () => {
  for (const name of ['ChatMessage','BotGroupTranscript']) assert.match(ui(name), /PhotoDeck\(\{ photos:/);
  assert.match(deck, /this\.photo\(0, false, false\)/);
  assert.match(deck, /FlexWrap\.Wrap[^]*?this\.photo\(index, true, false\)/);
  assert.match(deck, /this\.photo\(index, true, true\)[^]*?HitTestMode\.None/);
  assert.match(deck, /GestureMode\.Exclusive[^]*?PanDirection\.Horizontal, distance: 12[^]*?TapGesture\(\).onAction\(\(\) => this.select\(this.offsetIndex\(0\)\)\)/);
  assert.match(deck, /behind: stacked && index !== this.offsetIndex\(0\)/);
  const sheet = ui('ChatMediaSheet');
  const frame = sheet.slice(sheet.indexOf('  placeholderFrame()'),sheet.lastIndexOf('  build()'));
  assert.doesNotMatch(frame, /backgroundColor\(this.userPhoto/);
  assert.match(frame, /if \(!this.behind\)[^]*?SymbolGlyph[^]*?Text\(/);
  assert.match(frame, /backgroundColor\(this.behind \? \$r\('app.color.orca_panel'\) : \$r\('app.color.orca_raised'\)\)[^]*?borderRadius\(RADIUS.control\).clip\(true\)/);
  for (const theme of ['base','dark']) {
    const colors = JSON.parse(read('resources/'+theme+'/element/color.json')).color;
    for (const name of ['orca_panel','orca_raised']) assert.match(colors.find(c => c.name === name).value, /^#[0-9a-f]{6}$/i);
  }
  assert.match(sheet, /this.card \? ImageFit.Cover : ImageFit.Contain[^]*?this.userPhoto \? Color.Transparent[^]*?width: this.userPhoto \? 0 : 0.5/);
});

const History = component(pane.slice(pane.indexOf('  private recoverPhotos()'), pane.indexOf('  // Use the raw page:')), {
  ANCHOR_PAGE_LIMIT, CHAT_NETWORK_PAGE_SIZE, localized: String, $r: String, friendlyError: () => 'failed'
});
const item = { itemId: 'photo', sequence: 1, revision: 1, body: { kind: 'message', role: 'user',
  blocks: [{ type: 'image-ref', name: 'one', path }, { type: 'image-ref', name: 'two', path }] } };
const page = { epoch: 'journal', sessionId: 'chat', hasOlder: false, items: [item] };
async function previous(readChat) {
  let saved;
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host','chat','journal',[item]);
  await cache.flush();
  assert.ok(!saved.includes(path));
  const timeline = new ChatTimeline();
  timeline.restorePreview('journal', new ChatTailCache(saved).read('host','chat').items);
  timeline.refreshTail({ ...page, hasOlder: true, items: [], window: { oldest: { epoch: 'journal', sequence: 51 } } });
  const view = Object.assign(new History(), { timeline, generation: 1, windowVersion: 1, follow: true,
    active: true, online: true, visible: true, hostId: 'host', sessionId: 'chat', chatCurrent: () => view.sessionId === 'chat',
    service: { rpcFor: () => ({ readChat }) }, historyHeader: () => 1, photoCursor: -1, photoHistoryPages: 0,
    firstVisible: 1, lastVisible: 1, renderTimeline() {
      this.lastDisplayRows = transcriptRows(timeline.ordered().map(item => ({ item, sections: chatSections(item.body),
        preview: timeline.isPreview(item.itemId) })));
    } });
  view.renderTimeline();
  assert.equal(view.lastDisplayRows[0].sections[0].media, undefined);
  return view;
}

test('a visible sanitized pair outside the fresh tail is hydrated once, retaining the current scroll mode', async () => {
  const calls = [];
  const v = await previous(async args => { calls.push(args); return { ok: true, page }; });
  v.firstVisible = 2; v.recoverPhotos(); assert.equal(calls.length, 0);
  v.firstVisible = 1; v.recoverPhotos(); v.recoverPhotos();
  await settle();
  assert.deepEqual(calls, [{ sessionId:'chat', direction:'before', cursor:{ epoch:'journal', sequence:51 }, limit:50 }]);
  assert.equal(v.follow, true);
  assert.equal(v.timeline.hasPreviews, false);
  assert.equal(photoGallery(v.lastDisplayRows[0].sections, 1).index, 1);
  assert.equal(v.lastDisplayRows[0].sections[0].media.source, path);
});

test('photo history never guesses paths, retries a stuck cursor or accepts a late page from another chat', async () => {
  for (const change of ['switch','stuck','failure','budget','offline']) {
    let calls = 0;
    const v = await previous(async () => {
      calls++;
      if (change === 'failure') throw new Error('refused');
      return { ok: true, page: change === 'stuck' ? { ...page, hasOlder:true, items:[],
        window:{ oldest:{ epoch:'journal', sequence:51 } } } : page };
    });
    if (change === 'budget') v.photoHistoryPages = ANCHOR_PAGE_LIMIT;
    if (change === 'offline') v.online = false;
    v.recoverPhotos();
    if (change === 'switch') v.sessionId = 'other';
    await settle(); v.recoverPhotos();
    assert.equal(calls, ['budget','offline'].includes(change) ? 0 : 1);
    assert.equal(v.lastDisplayRows[0].sections[0].media, undefined);
  }
});

test('legacy image references and owner store attachments retain source without granting outside-worktree permission', () => {
  const blocks = ['image-ref','image_ref','imageRef','attachment'].map(type => ({ type, path }));
  const sections = chatSections({ kind:'message',role:'user',blocks });
  assert.equal(sections.length,4);
  const cache = new ChatTailCache('');
  cache.write('host','chat','journal',[{...item, body:{...item.body,blocks}}]);
  const restored = cache.read('host','chat').items[0].body;
  assert.ok(!JSON.stringify(restored).includes(path));
  assert.equal(chatSections(restored).filter(s => s.image && !s.media).length,4);
  assert.ok(sections.every(s => s.media.source === path && !s.media.allowOutsideWorktree));
  for (const path of ['/secret/photo.jpg','https://invalid.test/file.png','docs/readme.txt']) {
    assert.equal(chatSections({kind:'message',role:'user',blocks:[{type:'attachment',path}]})[0].media, undefined);
  }
});

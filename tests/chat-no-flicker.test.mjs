import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';
import { ReadingAnchor, capturePosition } from '../entry/src/main/ets/ui/models/ReadingAnchor.ets';
import { FollowTail, chatTailIndex } from '../entry/src/main/ets/ui/models/FollowTail.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('ConnectionBanner renders as a floating overlay in SessionDetailPage and BotChat without taking content height', () => {
  const chrome = read('entry/src/main/ets/ui/Chrome.ets');
  assert.match(chrome, /@Prop floating: boolean = false;/);
  assert.match(chrome, /private floatingBanner\(\)/);
  assert.match(chrome, /hitTestBehavior\(this\.hasAction\(\) \? HitTestMode\.Default : HitTestMode\.None\)/);

  const detail = read('entry/src/main/ets/ui/SessionDetailPage.ets');
  assert.match(detail, /Stack\(\{ alignContent: Alignment\.Top \}\) \{[\s\S]*?ConnectionBanner\(\{[\s\S]*?floating: true/);

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /Stack\(\{ alignContent: Alignment\.Top \}\) \{[\s\S]*?ConnectionBanner\(\{ phase: this\.connectionDisplay\.phase[\s\S]*?floating: true/);
});

test('ChatPane removes layout-shifting sync banner above transcript and keeps load_earlier header stable across online toggles', () => {
  const pane = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.doesNotMatch(pane, /cache_sync_updating/);
  assert.doesNotMatch(pane, /cache_sync_read_only/);
  assert.match(pane, /if \(this\.hasOlder\) \{\s*ListItem\(\) \{/);
  assert.match(pane, /\.visibility\(this\.online \? Visibility\.Visible : Visibility\.Hidden\)/);
  assert.match(pane, /private historyHeader\(\): number \{\s*return \(this\.hasOlder \? 1 : 0\) \+ \(this\.historyProblem \? 1 : 0\);/);
  assert.match(pane, /private tailIndex\(\): number \{\s*return chatTailIndex\(this\.messageCount, this\.hasOlder, !!this\.historyProblem\);/);

  const composer = read('entry/src/main/ets/ui/ChatComposer.ets');
  const addControl = composer.slice(composer.indexOf('  addControl() {'), composer.indexOf('  private modelPillLabel('));
  assert.doesNotMatch(addControl, /if \(this\.canAdd \|\| this\.picking\)/);
});

test('ChatTailCache persists and restores hasOlder so cold-start previews match live header count', () => {
  const pairing = 'a'.repeat(64);
  const cache = new ChatTailCache();
  const items = [{ itemId: 'm1', sequence: 1, revision: 1, body: { kind: 'message', role: 'user', text: 'hello' } }];
  cache.write('host-1', 'session-1', 'epoch-1', items, { worktreeId: 'wt-1', tabId: 'tab-1' }, undefined, pairing, true);
  const stored = cache.read('host-1', 'session-1');
  assert.equal(stored?.hasOlder, true);

  const restored = new ChatTailCache(JSON.stringify(cache.pages()));
  assert.equal(restored.read('host-1', 'session-1')?.hasOlder, true);
});

test('ChatTimeline and sameTranscriptMessage prevent redundant DataSource updates on reconnect and preview promotion', () => {
  const makeItem = text => ({
    itemId: 'item-1',
    sequence: 1,
    revision: 2,
    body: { kind: 'message', role: 'assistant', text }
  });
  const timeline = new ChatTimeline();
  const preview = makeItem('Same markdown body');
  timeline.restorePreview('epoch-1', [preview]);
  timeline.refreshTail({ sessionId: 's1', epoch: 'epoch-1', items: [makeItem('Same markdown body')], hasOlder: false }, 3);
  assert.equal(timeline.ordered()[0], preview);

  timeline.reset({ sessionId: 's1', epoch: 'epoch-1', items: [makeItem('Same markdown body')], hasOlder: false }, 4);
  assert.equal(timeline.ordered()[0], preview);

  // Even if chatSections produces fresh section objects, structural comparison prevents onDataChange.
  const source = new KeyedDataSource(row => row.key, sameTranscriptMessage);
  const changes = [];
  source.registerDataChangeListener({
    onDataReloaded: () => changes.push('reload'),
    onDataAdd: i => changes.push(['add', i]),
    onDataDelete: i => changes.push(['delete', i]),
    onDataMove: (a, b) => changes.push(['move', a, b]),
    onDataChange: i => changes.push(['change', i])
  });
  const buildRows = () => transcriptRows([{ item: makeItem('Same markdown body'), sections: chatSections(makeItem('Same markdown body').body) }], false, false, '');
  source.replace(buildRows());
  changes.length = 0;
  source.replace(buildRows());
  assert.deepEqual(changes, []);
});

test('alignReading skips redundant scrollToIndex when viewport is already aligned', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const pane = read('entry/src/main/ets/ui/ChatPane.ets');
  const names = ['historyHeader', 'isAlignedAt', 'alignReading'];
  const methods = names.map(name => pane.match(new RegExp('^  private ' + name + '\\([^]*?^  }', 'm'))[0]);
  const js = ts.transpileModule('class Pane {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Pane = Function('LengthMetrics', 'ScrollAlign', js + '\nreturn Pane;')(
    { vp: v => v },
    { START: 'start' }
  );
  const scrolls = [];
  let itemY = -120;
  const rows = [{ key: 'm0', itemId: 'm0' }, { key: 'm1', itemId: 'm1' }];
  const reader = new ReadingAnchor();
  reader.restore(capturePosition(rows, 'ep1', 1, -120, false));
  const page = Object.assign(new Pane(), {
    visible: true, active: true, follow: false, online: true, hasOlder: true, historyProblem: '',
    loadingOlder: false, firstVisible: 1, lastVisible: 2,
    timeline: { journalEpoch: 'ep1', olderCursor: undefined },
    lastDisplayRows: rows, reader, tail: new FollowTail(),
    scroller: {
      getItemRect: () => ({ x: 0, y: itemY, width: 360, height: 300 }),
      scrollToIndex: (...args) => scrolls.push(args)
    },
    scheduleBottom() {}, older() {}
  });
  page.alignReading();
  t.mock.timers.tick(40);
  assert.deepEqual(scrolls, []);

  // When drifted by more than 2vp, alignReading restores exact reading position.
  itemY = -80;
  page.alignReading();
  t.mock.timers.tick(40);
  assert.equal(scrolls.length, 1);
  assert.equal(scrolls[0][0], 2);
});

import assert from 'node:assert/strict';
import test from 'node:test';
import { nextAttachmentTransfer } from '../entry/src/main/ets/ui/models/AttachmentTransfer.ets';
import { chatSections, parseDiffLines } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import {
  activeSection, BotListPosition, detailKey, DisclosureState, Drafts, replaceTopDetail
} from '../entry/src/main/ets/ui/models/DetailState.ets';

test('a phone replaces consecutive notice sessions and retains ordinary back navigation', () => {
  assert.equal(replaceTopDetail(true, 'session', true, true), true);
  assert.equal(replaceTopDetail(true, 'session', true, false), false);
  assert.equal(replaceTopDetail(true, 'session', false, true), false);
  assert.equal(replaceTopDetail(true, 'workspace', true, false), false);
  assert.equal(replaceTopDetail(true, '', true, false), false);
  assert.equal(replaceTopDetail(false, 'session', false, false), true);
  assert.equal(replaceTopDetail(false, 'workspace', true, false), false);
  assert.equal(replaceTopDetail(false, 'agent-activity', false, false), false);
  assert.equal(replaceTopDetail(false, 'home-bot-catalog', false, false), false);
});
import { FollowTail } from '../entry/src/main/ets/ui/models/FollowTail.ets';
import { KeyedDataSource } from '../entry/src/main/ets/ui/models/KeyedDataSource.ets';
import { distinctWorktreeBranch } from '../entry/src/main/ets/ui/models/RecentWorktrees.ets';
import { widthClass } from '../entry/src/main/ets/ui/theme/WindowLayout.ets';

test('primary routes select exactly one rail item while settings returns to its originating section', () => {
  assert.equal(activeSection('feed', ''), 'feed');
  assert.equal(activeSection('feed', 'workspace'), 'workspace');
  assert.equal(activeSection('workspace', 'session'), 'workspace');
  assert.equal(activeSection('feed', 'bot-chat'), 'bot');
  assert.equal(activeSection('feed', 'home-bot-chat'), 'feed');
  assert.equal(activeSection('workspace', 'settings'), 'settings');
  assert.equal(activeSection('workspace', 'workspace'), 'workspace');
  assert.equal(activeSection('bot', ''), 'bot');
});

test('workspace rows hide only the branch already displayed as the title', () => {
  assert.equal(distinctWorktreeBranch({ name: 'main', branch: 'refs/heads/main' }), '');
  assert.equal(distinctWorktreeBranch({ displayName: 'feat/port-mapping', branch: ' feat/port-mapping ' }), '');
  assert.equal(distinctWorktreeBranch({ displayName: 'Release', name: 'fix/one', branch: 'refs/heads/fix/one' }), 'fix/one');
  assert.equal(distinctWorktreeBranch({ name: 'Scratch' }), '');
});

test('the same host and session draft survives switching panes and recreating them across the breakpoint', () => {
  const drafts = new Drafts();
  const active = drafts.chat('fixture-a', 'conversation');
  active.text = '第一行\n第二行';
  active.attachments = [{ uri: 'fixture-document', name: 'example.md', image: false,
    transfer: { phase: 'queued', percent: 0 } }];
  drafts.chat('fixture-a', 'other').text = '另一页签';
  drafts.chat('fixture-b', 'conversation').text = '另一台电脑';
  for (const width of [719, 720, 1040, 719]) {
    assert.ok(['compact', 'medium', 'expanded'].includes(widthClass(width, 845)));
    const rebuilt = drafts.chat('fixture-a', 'conversation');
    assert.equal(rebuilt, active);
    assert.equal(rebuilt.text, '第一行\n第二行');
    assert.equal(rebuilt.attachments[0].uri, 'fixture-document');
  }
  assert.equal(drafts.chat('fixture-a', 'other').text, '另一页签');
  assert.equal(drafts.chat('fixture-b', 'conversation').text, '另一台电脑');
  drafts.saveTerminal('fixture-a', 'terminal', 'pwd');
  assert.equal(drafts.terminal('fixture-a', 'terminal'), 'pwd');
  assert.equal(drafts.terminal('fixture-b', 'terminal'), '');
});

test('diff fences retain surrounding prose and split unified patches into separate files', () => {
  const patch = [
    '--- a/alpha.txt', '+++ b/alpha.txt', '@@ -1 +1 @@', '-old', '+new',
    '--- a/beta.txt', '+++ b/beta.txt', '@@ -1 +1 @@', '-a', '+b'
  ];
  const fence = '```';
  const sections = chatSections({ kind: 'message', blocks: [{ type: 'text',
    text: ['Before', fence + 'diff', ...patch, fence, 'After'].join('\n') }] });
  assert.deepEqual(sections.map(({ kind, summary }) => [kind, summary]), [
    ['markdown', ''], ['diff', 'alpha.txt'], ['diff', 'beta.txt'], ['markdown', '']
  ]);
  assert.equal(sections[1].detail, patch.slice(0, 5).join('\n'));
  const lines = parseDiffLines(['--- a/a', '+++ b/a', '@@ -1,2 +1,2 @@',
    '--- source line', '+++ replacement line', ' same'].join('\n'));
  assert.deepEqual(lines.map(line => line.kind), ['header', 'header', 'header', 'deletion', 'addition', 'context']);
  assert.equal(chatSections({ kind: 'message', text: [fence + 'sh', 'echo ok', fence].join('\n') })[0].kind,
    'markdown');
});

test('chat classifies tool patches, reasoning, attachments and approval history separately', () => {
  const patch = 'diff --git a/demo.txt b/demo.txt\n--- a/demo.txt\n+++ b/demo.txt\n@@ -1 +1 @@\n-x\n+y';
  const sections = chatSections({ kind: 'message', blocks: [
    { type: 'tool_result', name: 'Edit', state: 'completed', output: patch },
    { type: 'thinking', detail: '检查结果' },
    { type: 'image_ref', name: 'example.png' },
    { type: 'file_ref', name: 'example.md' },
    { type: 'permission_request', title: 'Edit', state: 'pending', text: '等待桌面确认' }
  ] });
  assert.deepEqual(sections.map(section => section.kind), ['tool', 'diff', 'reasoning', 'attachment', 'attachment', 'permission']);
  assert.equal(sections[0].summary, 'Edit · 已完成');
  assert.equal(sections[1].detail, patch);
  assert.equal(sections[2].detail, '检查结果');
  assert.equal(sections[3].image, true);
  assert.equal(sections[4].image, false);
  assert.equal(sections[5].summary, 'Edit · 只读');
});

test('folded card and Bot scroll state are isolated by their parent identity', () => {
  const state = new DisclosureState();
  const key = (host, chat, message) => JSON.stringify([detailKey(host, chat), message, 'tool', 0]);
  const active = key('fixture-a', 'chat', 'message');
  state.setExpanded(active, true);
  assert.equal(state.isExpanded(active), true);
  assert.equal(state.isExpanded(key('fixture-b', 'chat', 'message')), false);
  assert.equal(state.isExpanded(key('fixture-a', 'other', 'message')), false);
  assert.equal(state.isExpanded(key('fixture-a', 'chat', 'other')), false);
  state.setExpanded(active, false);
  assert.equal(state.isExpanded(active), false);
  const position = new BotListPosition();
  position.save('fixture-a', 'bot-a', 480);
  position.save('fixture-a', 'bot-b', 100);
  assert.equal(position.read('fixture-a', 'bot-a'), 480);
  assert.equal(position.read('fixture-a', 'bot-b'), 100);
  assert.equal(position.read('fixture-b', 'bot-a'), 0);
});

test('a manual scroll or older-page request cancels any queued tail-follow operation', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const tail = new FollowTail();
  let calls = 0;
  const follow = () => tail.schedule(() => calls++);
  follow();
  tail.userScroll();
  t.mock.timers.tick(64);
  tail.scrollStopped(false);
  follow();
  tail.scrollStopped(true);
  t.mock.timers.tick(64);
  assert.equal(tail.enabled, false);
  assert.equal(calls, 0);

  tail.userScroll();
  tail.scrollStopped(true);
  follow();
  tail.pause();
  follow();
  t.mock.timers.tick(64);
  assert.equal(calls, 0);

  tail.resume();
  follow();
  follow();
  t.mock.timers.tick(64);
  assert.equal(calls, 1);
});

test('history prepend, live append and tail reread keep the same row identity in the loaded history', () => {
  const timeline = new ChatTimeline();
  const sequence = number => ({ epoch: 'fixture-epoch', sequence: number });
  const item = number => ({ itemId: String(number), sequence: number, revision: 1, body: {} });
  const page = (first, last, hasOlder = true) => ({
    epoch: 'fixture-epoch', items: Array.from({ length: last - first + 1 }, (_, index) => item(index + first)),
    hasOlder, liveCursor: sequence(last), window: { oldest: sequence(first), newest: sequence(last) }
  });
  const source = new KeyedDataSource(item => item.itemId);
  timeline.reset(page(4, 6));
  source.replace(timeline.ordered());
  const anchor = source.getData(0);

  assert.equal(timeline.prepend(page(1, 3, false)), true);
  timeline.apply({ items: [item(7)], removedItemIds: [], cursor: sequence(7) });
  source.replace(timeline.ordered());
  assert.equal(source.getData(3), anchor);
  timeline.refreshTail(page(6, 8));
  source.replace(timeline.ordered());
  assert.equal(source.getData(3), anchor);
  assert.equal(source.getData(7).key, '8');
  assert.equal(timeline.olderCursor, undefined);
});

test('attachment upload state handles progress, failure, retries, cancellation and committed receipts', () => {
  const store = new Drafts().chat('fixture', 'chat');
  store.attachments = [{ uri: 'fixture-file', name: 'upload.txt', image: false, transfer: { phase: 'queued', percent: 0 } }];
  const set = (phase, percent, uploaded) => {
    store.transfer('fixture-file', phase, percent, uploaded);
    return store.attachments[0].transfer;
  };
  assert.deepEqual(set('ready', 100), { phase: 'queued', percent: 0 });
  assert.deepEqual(set('uploading'), { phase: 'uploading', percent: 0 });
  assert.equal(set('uploading', 48).percent, 48);
  assert.equal(set('uploading', 20).percent, 48);
  assert.equal(set('uploading', 100).percent, 99);
  assert.deepEqual(set('failed'), { phase: 'failed', percent: 0 });
  assert.deepEqual(set('uploading'), { phase: 'uploading', percent: 0 });
  assert.deepEqual(set('queued'), { phase: 'queued', percent: 0 });
  set('uploading');
  const receipt = { path: 'attachments/upload.txt', byteLength: 123 };
  assert.deepEqual(set('ready', 99, receipt), { phase: 'ready', percent: 100, uploaded: receipt });
  assert.equal(nextAttachmentTransfer(set('failed'), 'uploading').phase, 'ready');
  store.attachments = [];
  store.transfer('fixture-file', 'ready', 100, receipt);
  assert.deepEqual(store.attachments, []);
});

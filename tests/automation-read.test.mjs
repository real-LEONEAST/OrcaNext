import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { readBotConversations } from '../entry/src/main/ets/app/BotConversations.ets';
import { affectsBot, ReadChanges, verifiedBotChat, ViewedActivity, ViewedPane } from '../entry/src/main/ets/app/ViewedActivity.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';

const bot = { id: 'architect', folderWorkspaceId: 'w' };
const sessionId = 'scheduled';
const paneKey = chatPaneKey(sessionId);
const worktreeId = 'folder:w';
const target = { hostId: 'a', worktreeId, paneKey };
const row = { chatId: sessionId, origin: 'automation', closed: false, live: 'idle', unread: true,
  unseen: false, lastActiveAt: 101 };
const sibling = { ...row, chatId: 'sibling' };
const project = chats => readBotConversations({ readBotChatTree: async () => ({ chats }) }, bot, true);
const [chat] = await project([row]);

test('run now shows refusal or unknown without resubmission and only adds a confirmed run', async () => {
  const code = readFileSync(new URL('../entry/src/main/ets/ui/AutomationsPage.ets', import.meta.url), 'utf8');
  const act = code.slice(code.indexOf('  private async act('), code.indexOf('  private detailMenu('));
  const js = ts.transpileModule('class Page {' + act + '}', { compilerOptions: { target: ts.ScriptTarget.ES2022 } });
  const Page = Function('localized', '$r', js.outputText + '; return Page')(key => key, key => key);
  for (const status of ['refused', 'unknown', 'confirmed']) {
    let writes = 0;
    const run = { id: 'r', automationId: 'job' };
    const page = Object.assign(new Page(), {
      online: true, visible: true, selected: { id: 'job' }, runRows: [], refresh() {},
      rpc: () => ({ async runResult(id) {
        assert.equal(id, 'job');
        writes++;
        return { status, value: status === 'confirmed' ? run : undefined };
      } })
    });
    await Promise.all([page.act('run'), page.act('run')]);
    assert.equal(writes, 1);
    assert.deepEqual(page.runRows, status === 'confirmed' ? [run] : []);
    assert.equal(page.problem, status === 'confirmed' ? '' :
      'app.string.remembered_write_' + (status === 'refused' ? 'refused' : 'unknown_run'));
  }
});

function history(at = 101) {
  const epoch = 'journal';
  const itemId = 'turn-' + at;
  const turn = { turnId: 'id-' + at, state: 'completed', completedAt: at };
  return { sessionId, epoch, working: false, hasNewer: false, hasOlder: true,
    latestTurn: { itemId, turn }, liveCursor: { epoch, sequence: 2 },
    window: { oldest: { epoch, sequence: 1 }, nextCursor: { epoch, sequence: 2 } },
    items: [
      { itemId, revision: 2, sequence: 1, observedAt: 10, body: { kind: 'turn', ...turn } },
      { itemId: 'reply', revision: 1, sequence: 2, observedAt: at - 1, body: { kind: 'message', role: 'assistant' } }
    ] };
}

// Compile the production tail and subscription handlers, leaving out ArkUI rendering and unrelated controls.
const source = readFileSync(new URL('../entry/src/main/ets/ui/ChatPane.ets', import.meta.url), 'utf8');
const methods = ['verifiedTailCompletion', 'remoteTailChanged', 'reportTail', 'invalidateTail', 'timelineReady',
  'receive', 'replaceWorkState', 'rememberPromptEpoch', 'older'].map(name => {
  const match = source.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
  assert.ok(match, name);
  return match[0];
});
const js = ts.transpileModule('class Pane {\n' + methods.join('\n') + '\n}', {
  compilerOptions: { target: ts.ScriptTarget.ES2022 }
}).outputText;
const Pane = Function('CHAT_NETWORK_PAGE_SIZE', 'localized', '$r', js + '\nreturn Pane;')(50, key => key, key => key);
const noop = () => {};

function fixture({ hostId = 'a', epoch = 1, controller = new ViewedActivity(), actions = {} } = {}) {
  const reads = [], seen = [], failures = [], frames = [];
  const view = new ViewedPane(hostId, epoch, worktreeId, sessionId);
  view.bot = bot;
  view.chat = verifiedBotChat(bot, chat, [chat]);
  view.visible = true;
  const handlers = {
    read: async item => { reads.push(item); return true; },
    seen: async ids => { seen.push(ids); return true; },
    failed: () => failures.push('unconfirmed'), ...actions
  };
  const sync = (rows = [], interactive = true, connection = epoch, hint) =>
    controller.sync(view, connection, interactive, rows, hint, handlers);
  const ui = Object.assign(new Pane(), {
    sessionId, hostId, connectionEpoch: epoch, activeEpoch: epoch, visible: true, online: true, follow: true,
    timeline: new ChatTimeline(), tailEpoch: 0, contentVersion: 0, windowVersion: 0, generation: 1,
    settledPrompts: new Map(), draft: {}, resetWorkflow: noop, replaceWorkflow: noop, updateQueue: noop,
    closeQueueEdit: noop, tail: { pause: noop },
    renderTimeline() {
      this.working = this.work.working;
      this.messageCount = this.timeline.ordered().filter(item => item.body.kind === 'message').length;
    },
    onVisibleTail(info) { frames.push(info); view.tail(info); }
  });
  const show = (page = history()) => {
    ui.receive({ type: 'snapshot', sessionId, page });
    ui.reportTail(true);
  };
  return { ui, view, sync, show, frames, reads, seen, failures };
}

test('the five observed directory shapes keep activity and unseen independent without a verified turn', async () => {
  const activity = { ...target, paneUnread: true, time: 101 };
  for (const [fields, rows, read, seen] of [
    [{}, [], false, false],
    [{ turnDone: { paneKey, at: 101 } }, [], true, false],
    [{}, [activity], true, false],
    [{}, [{ ...activity, paneKey: chatPaneKey(sibling.chatId) }], false, false],
    [{ unread: false, unseen: true }, [], false, true]
  ]) {
    const f = fixture();
    f.view.chat = verifiedBotChat(bot, chat, await project([{ ...row, ...fields }, sibling]));
    f.show({ ...history(), latestTurn: undefined });
    f.sync(rows);
    await settle();
    f.sync(rows);
    assert.deepEqual(f.reads, read ? [{ ...target, through: 101 }] : []);
    assert.deepEqual(f.seen, seen ? [[sessionId]] : []);
  }
});

test('a raw, current, matching, completed turn on the same remote page is required', () => {
  const invalid = [
    { sessionId: 'other' }, { sessionId: undefined }, { epoch: '' }, { liveCursor: { epoch: 'other' } },
    { hasNewer: true }, { hasNewer: undefined }, { working: true }, { latestTurn: null }, { items: [] },
    { items: history().items.slice(1) }, { items: history().items.slice(0, 1) },
    { items: [history().items[0], ...history().items] }
  ];
  for (const fields of invalid) {
    const f = fixture();
    f.ui.timeline.restorePreview('journal', history().items);
    f.ui.reportTail(true);
    f.sync();
    f.show({ ...history(), ...fields });
    f.sync();
    assert.equal(f.view.verifiedCompletedAt, undefined);
    assert.deepEqual(f.reads, []);
  }
  for (const edit of [
    p => { p.latestTurn.itemId = 'other'; }, p => { p.latestTurn.turn.turnId = 'other'; },
    p => { p.latestTurn.turn.state = 'running'; }, p => { p.latestTurn.turn.state = 'interrupted'; },
    p => { p.items[0].body.state = 'interrupted'; }, p => { p.items[0].body.kind = 'status'; },
    p => { p.items[0].body.completedAt--; }, p => { p.latestTurn.turn.completedAt++; },
    p => { p.latestTurn.turn.turnId = p.items[0].body.turnId = ''; },
    p => { p.latestTurn.itemId = p.items[0].itemId = ' '; },
    p => { p.items.push({ ...history(202).items[0], sequence: 3 }); },
    p => { p.items[0].body.startedAt = 1; p.items[0].body.durationMs = 100; delete p.items[0].body.completedAt; }
  ]) {
    const f = fixture(), page = history();
    edit(page);
    f.show(page);
    f.sync();
    assert.equal(f.view.verifiedCompletedAt, undefined);
    assert.deepEqual(f.reads, []);
  }
  for (const at of [0, -1, 1.5, NaN, Infinity, Number.MAX_SAFE_INTEGER + 1, '101', null]) {
    const f = fixture();
    f.view.chat = { ...chat, lastActiveAt: at };
    f.show(history(at));
    f.sync();
    assert.equal(f.view.verifiedCompletedAt, undefined);
    assert.deepEqual(f.reads, []);
  }
});

test('the fallback needs the exact verified automation and never overrides another pane or an existing bound', () => {
  for (const fields of [{ origin: 'home' }, { origin: 'side' }, { id: 'stable' }, { liveSessionId: 'other' },
    { lastActiveAt: 102 }, { lastActiveAt: undefined }, { activityUnread: false }, { activityUnread: undefined },
    { closed: true }, { working: true }, { turnDone: { paneKey: chatPaneKey('other'), at: 101 } }]) {
    const f = fixture();
    f.view.chat = { ...chat, ...fields };
    f.show();
    f.sync();
    assert.deepEqual(f.reads, []);
  }
  const f = fixture();
  f.show();
  f.sync([], true, 1, { ...target, paneKey: chatPaneKey('other'), through: 101 });
  assert.deepEqual(f.reads, []);
  f.sync([{ ...target, paneUnread: true, time: 98 }], true, 1, { ...target, through: 99 });
  f.sync();
  assert.deepEqual(f.reads, [{ ...target, through: 98 }]);
  const done = fixture();
  done.view.chat = { ...chat, turnDone: { paneKey, at: 88 } };
  done.show();
  done.sync();
  assert.deepEqual(done.reads, [{ ...target, through: 88 }]);
});

test('a delayed tree can confirm the first visible frame, but lock, overlays, history and stale content cannot', () => {
  const f = fixture();
  f.view.chat = undefined;
  f.show();
  f.sync();
  f.view.chat = verifiedBotChat(bot, chat, [chat]);
  f.view.visible = false;
  f.sync();
  f.view.visible = true;
  f.sync([], false);
  f.view.covered = true;
  f.sync();
  f.view.covered = false;
  f.ui.reportTail(false);
  f.sync();
  assert.deepEqual(f.reads, []);
  f.ui.reportTail(true);
  f.sync();
  f.sync();
  assert.deepEqual(f.reads, [{ ...target, through: 101 }]);

  const next = fixture();
  next.show();
  next.sync([], false);
  const stale = next.frames.at(-1);
  next.view.chat = { ...chat, lastActiveAt: 202 };
  next.sync();
  next.show({ ...history(202), working: true });
  next.view.tail(stale);
  next.sync();
  assert.deepEqual(next.reads, []);
  next.show(history(202));
  next.sync();
  next.view.chat = { ...chat, lastActiveAt: 303 };
  next.view.tail({ ...next.frames.at(-1), verifiedCompletedAt: 303 });
  next.sync();
  assert.deepEqual(next.reads, [{ ...target, through: 202 }]);
});

test('deletions, status-only and roster batches, reset, disconnect and older pages revoke previous evidence', async () => {
  const batch = { cursor: { epoch: 'journal', sequence: 3 }, items: [], removedItemIds: [] };
  for (const event of [
    { type: 'batch', batch }, { type: 'batch', batch, backgroundTasks: null },
    { type: 'batch', batch: { ...batch, removedItemIds: ['turn-101'] } },
    { type: 'batch', batch: { ...batch, items: history(202).items } },
    { type: 'status', working: true }, { type: 'reset' }, { type: 'reset', page: { ...history(), latestTurn: null } },
    { type: 'snapshot', page: history(), working: true },
    { type: 'snapshot', page: history(), latestTurn: history(202).latestTurn },
    { type: 'end' }
  ]) {
    const f = fixture();
    f.show();
    assert.equal(f.view.verifiedCompletedAt, 101);
    f.ui.receive({ sessionId, ...event });
    f.ui.reportTail(true);
    f.sync();
    assert.equal(f.view.verifiedCompletedAt, undefined, event.type);
    assert.deepEqual(f.reads, []);
  }
  const f = fixture();
  f.show();
  f.ui.service = { rpcFor: () => ({ readChat: async () => ({ ok: true, page: history(90) }) }) };
  await f.ui.older();
  f.ui.follow = true;
  f.ui.reportTail(true);
  f.sync();
  assert.deepEqual(f.reads, []);
});

test('identical session ids are scoped to host and connection, including in-flight reads', async () => {
  const controller = new ViewedActivity();
  const pending = Promise.withResolvers();
  const writes = [];
  const actions = { read: item => { writes.push(item); return pending.promise; } };
  const open = (hostId, epoch) => fixture({ hostId, epoch, controller, actions });
  const a = open('a', 1), b = open('b', 1), reconnected = open('a', 2);
  a.show();
  a.sync([], true, 2);
  for (const other of [b, reconnected]) {
    other.view.tail(a.frames.at(-1));
    other.sync();
  }
  assert.deepEqual(writes, []);
  for (const f of [a, open('a', 1), b, reconnected]) {
    f.show();
    f.sync();
  }
  assert.deepEqual(writes.map(w => [w.hostId, w.through]), [['a', 101], ['b', 101], ['a', 101]]);
  pending.resolve(true);
  await settle();
});

test('setRead is exact and bounded, then both directories follow the host verdict and keep siblings unread', async t => {
  for (const verdict of ['read', 'still unread', 'not applied']) {
    const calls = [], writes = [];
    const tree = [{ ...row }, { ...sibling }];
    const rpc = new RuntimeRpc({
      connectionEpoch: 1,
      subscribe: () => ({ unsubscribe: async () => {} }),
      async call(method, params) {
        calls.push(method);
        if (method === 'worktree.ps' || method === 'worktree.list') return { worktrees: [] };
        if (method === 'bots.chatTree') return { chats: structuredClone(tree) };
        if (method === 'agentActivity.setRead') {
          writes.push(params);
          if (verdict === 'read') tree[0].unread = false;
          return { applied: verdict !== 'not applied' };
        }
        throw Error(method);
      }
    }, { bytes: n => new Uint8Array(n) });
    const host = { profile: { hostId: 'a' }, state: ConnectionState.Connected, connectionEpoch: 1 };
    const changes = new ReadChanges();
    const feed = new AgentFeed({ rpcFor: () => rpc, listHostSnapshots: () => [host],
      observeHosts(cb) { cb(); return noop; } }, noop, undefined, changes);
    t.after(() => feed.stop());
    feed.start();
    const open = () => fixture({ actions: { read: async item => {
      await feed.markRead(item, item.through, bot.id);
      return true;
    } } });
    const f = open();
    const directory = () => readBotConversations(rpc, bot, true);
    let list = await directory(), drawer = list;
    f.view.chat = verifiedBotChat(bot, chat, drawer);
    changes.observe(async change => {
      if (change.epoch === 1 && affectsBot(change, 'a', bot)) list = await directory();
    });
    changes.observe(async change => {
      if (change.epoch !== 1 || !affectsBot(change, 'a', bot)) return;
      drawer = await directory();
      f.view.chat = verifiedBotChat(bot, chat, drawer);
      f.sync();
    });
    f.show();
    f.sync(feed.confirmedRows('a', 1));
    f.sync();
    await settle();
    f.sync();
    assert.deepEqual(writes, [{ paneKeys: [paneKey], read: true, upToTimestamp: 101 }]);
    // B3-02 SharedCatalog coalesces the two simultaneous post-markRead bots.chatTree directory refreshes into one RPC.
    assert.equal(calls.filter(method => method === 'bots.chatTree').length, verdict === 'not applied' ? 1 : 2);
    assert.equal(f.failures.length, verdict === 'not applied' ? 1 : 0);
    assert.deepEqual(f.seen, []);
    for (const chats of [list, drawer]) {
      assert.deepEqual(chats.map(c => c.activityUnread), [verdict !== 'read', true]);
    }
    if (verdict === 'still unread') {
      const retry = open();
      retry.view.chat = verifiedBotChat(bot, chat, drawer);
      retry.show();
      retry.sync();
      await settle();
      assert.equal(writes.length, 2);
      assert.deepEqual(writes[1], writes[0]);
    }
  }
});

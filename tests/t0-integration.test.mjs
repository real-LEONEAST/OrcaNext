import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as flush } from 'node:timers/promises';
import ts from 'typescript';
import { fileIo } from '@kit.CoreFileKit';
import { asset } from '@kit.AssetStoreKit';
import { files, times } from './platform/sealed.mjs';
import { BotViewport, OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { HostEventRouter } from '../entry/src/main/ets/app/HostEventRouter.ets';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { EncryptedChatArchive } from '../entry/src/main/ets/storage/EncryptedChatArchive.ets';
import { snapshots, pairingScope, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ChatTimeline } from '../entry/src/main/ets/ui/models/ChatTimeline.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { botAvatars } from '../entry/src/main/ets/storage/BotAvatarCache.ets';

const source = file => readFileSync(new URL('../entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
const workspace = source('ui/WorkspaceListPage');
const createSpec = Function(ts.transpile(workspace.slice(workspace.indexOf('export function createWorkspaceWarmupSpec'),
  workspace.indexOf('export function applyWarmupSnapshot')).replace('export ', ''),
  { target: ts.ScriptTarget.ES2022 }) + '; return createWorkspaceWarmupSpec;')();

function handlers(file, names) {
  const code = source(file);
  const methods = names.map(name => {
    const start = code.indexOf('  private ' + name + '(');
    assert.ok(start > 0, name);
    return code.slice(start, code.indexOf('\n  }', start) + 4);
  });
  return Function(ts.transpile('class View {\n' + methods.join('\n') + '\n}', {
    target: ts.ScriptTarget.ES2022
  }) + '; return new View();')();
}

const view = { foreground: true, visible: true, privacyAccepted: true, unlocked: true,
  snapshotsEnabled: true, hostId: 'pc' };
const bot = { id: 'b', name: 'Bot', folderWorkspaceId: 'folder-a', avatar: 'upload:v1' };
const items = [{ itemId: 'msg', sequence: 1, revision: 1, body: { kind: 'message', role: 'user', text: 'hello' } }];
const unexpected = () => assert.fail('unexpected UI publication');

function setup(t) {
  const profile = { hostId: 'pc', name: 'PC', publicKeyB64: 'saved', cacheIncarnation: 'first' };
  const identity = pairingScope(profile);
  let stored = [{ profile, credentialSlot: 'test' }];
  const hosts = { list: () => stored, remove: async () => { stored = []; } };
  const session = { connectionEpoch: 2, state: ConnectionState.Connected, activeTransport: 'relay',
    networkAvailable: true, isStablyConnected: true, isProbing: false, isFastDialing: false, isBackingOff: false,
    isRateLimited: false, observe(listener) { listener(); return () => {}; }, disconnect() {}, settled: async () => {} };
  const tails = new ChatTailCache('', undefined, new EncryptedChatArchive(snapshots.files, hosts));
  const service = new OrcaClientService(hosts, { remove: async () => {}, removeRelay: async () => {} }, {}, unexpected, tails, undefined,
    { start() {}, stop() {}, available: true });
  const entry = {};
  service.connections.set('pc', entry);
  const rpc = service.attach('pc', entry, session);
  const router = new HostEventRouter(unexpected, service.catalog);
  const feed = new AgentFeed(service, unexpected, unexpected);
  service.bindPreload({ feed, router, options: () => ({ visibleBotIds: ['b'] }),
    workspace: (hostId, identity, epoch, cachedTruncated) =>
      createSpec({ hostId, identity, epoch, repoIds: ['repo'], cachedTruncated }) });
  const calls = [];
  session.call = async (method, params) => {
    calls.push([method, params]);
    if (method === 'repo.list') return { repos: [] };
    if (method === 'worktree.list') return { worktrees: [] };
    if (method === 'agentSession.history') return { ok: true, page: { sessionId: 's', epoch: 'E', items, fence: 8 } };
    throw Error('unexpected ' + method);
  };
  const run = async (state = view) => {
    service.updatePreloadView(state);
    await service.warmIdle(service.idleRound);
    await flush();
  };
  t.after(() => service.stopPreload());
  return { service, session, profile, identity, rpc, router, calls, run, feed, tails };
}

test('real service gates fail closed before dispatch, including independent switches', async t => {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now: Date.now() });
  const { service, session, calls, run } = setup(t);
  for (const field of ['foreground', 'visible', 'privacyAccepted', 'unlocked', 'snapshotsEnabled']) {
    await run({ ...view, [field]: false });
  }
  for (const field of ['isProbing', 'isBackingOff', 'isFastDialing', 'isRateLimited']) {
    session[field] = true;
    await run();
    session[field] = false;
  }
  service.setPreloadEnabled(false);
  await run();
  service.setPreloadEnabled(true);
  service.setPreloadEnabled(false, 'directories');
  await run();
  assert.equal(service.preloadStats().dispatched, 0);
  assert.deepEqual(calls, []);
  service.setPreloadEnabled(true, 'directories');
  await run();
  assert.equal(service.preloadStats().dispatched, 1);
  t.mock.timers.tick(2001);
  await flush();
  assert.equal(service.preloadStats().dispatched, 2);
  assert.deepEqual(calls.map(c => c[0]), ['repo.list', 'worktree.list']);
});

test('idle uses exact workspace scopes, clicks retire pending reads and foreground skips busy relay', async t => {
  const { service, session, rpc, run, calls } = setup(t);
  rpc.cachedWorktrees = () => ({ truncated: true });
  const pending = Promise.withResolvers();
  rpc.listRepos = () => pending.promise;
  await run();
  assert.equal(service.preloadStats().relay, 1);
  assert.equal(service.preloadStats().queued, 1);
  service.notifyUserInteraction();
  assert.equal(service.preloadStats().queued, 0);
  await rpc.readWorktreesCatalog('id:repo');
  assert.deepEqual(calls, [['worktree.list', { repo: 'id:repo', limit: undefined }]]);
  assert.equal(service.preloadStats().relay, 1);
  pending.resolve({ repos: [] });
  await flush();
  await rpc.readReposCatalog();
  await run();
  assert.equal(service.preloadStats().dispatched, 1);
  assert.equal(session.activeTransport, 'relay');
});

test('pairing, clear, replacement, deletion, epoch and memory pressure reject late RPCs', async t => {
  for (const event of ['scope', 'clear', 'replace', 'remove', 'epoch', 'memory', 'lock', 'rpc']) {
    const { service, session, profile, rpc, identity, run } = setup(t);
    const response = Promise.withResolvers();
    rpc.listRepos = () => response.promise;
    await run();
    assert.equal(service.preloadStats().queued, 1);
    if (event === 'scope') { profile.cacheIncarnation = 'new'; service.publish(); }
    if (event === 'clear') await snapshots.clearAll();
    if (event === 'replace') service.begin('pc');
    if (event === 'remove') await service.removeHost('pc');
    if (event === 'epoch') { session.connectionEpoch++; service.publish(); }
    if (event === 'memory') service.preloadLowMemory();
    if (event === 'lock') service.updatePreloadView({ ...view, unlocked: false });
    if (event === 'rpc') service.attach('pc', service.connections.get('pc'), session);
    assert.equal(service.preloadStats().queued, 0, event);
    response.resolve({ repos: [{ id: 'old' }] });
    await flush();
    assert.equal(service.preloadStats().ramEntries, 0, event);
    assert.equal(service.catalog.peekFresh({ hostId: 'pc', identity, category: 'workspaces', epoch: 2,
      scope: 'repos' }), undefined, event);
    service.stopPreload();
  }
});

function seedTree(service, identity) {
  service.catalog.seed('bots', identity, 'pc', 2, 'pc|' + identity, { bots: [bot] });
  service.catalog.seed('botConversations', identity, 'pc', 2, 'tree:b', { chats: [
    { chatId: 's', liveSessionId: 's', title: 'Home', closed: false, lastActiveAt: 10, origin: 'home' },
    { chatId: 'older', liveSessionId: 'old', closed: false, lastActiveAt: 8 },
    { chatId: 'closed', liveSessionId: 'closed', closed: true, lastActiveAt: 99 },
    { chatId: 'ambiguous1', liveSessionId: 'duplicate', closed: false, lastActiveAt: 88 },
    { chatId: 'ambiguous2', liveSessionId: 'duplicate', closed: false, lastActiveAt: 89 },
    { chatId: 'unknown', closed: false, lastActiveAt: 100 }
  ] });
}

test('one verified tail, read-only encrypted peeks, display-only adoption and deletion fence', async t => {
  files.clear();
  times.clear();
  snapshots.bind('/integration');
  const stat = fileIo.stat;
  t.mock.method(fileIo, 'stat', async path => {
    if (!files.has(path)) throw Object.assign(Error('missing'), { code: 13900002 });
    return stat(path);
  });
  const { service, tails, identity, session, calls, run, feed } = setup(t);
  seedTree(service, identity);
  await snapshots.write('pc', snapshotKind('home', identity, 'b'), { home: 's' });
  await snapshots.write('pc', snapshotKind('bots', identity), { listing: { bots: [bot] } });
  await snapshots.write('pc', snapshotKind('activity', identity), { activity: [
    { sessionId: 's', title: 'Chat', time: 1, tree: { id: 'folder-a' }, active: false }
  ] });
  tails.write('pc', 's', 'E', items, undefined, 'b', identity);
  await tails.flush();
  await snapshots.files.run(async () => {});
  tails.entries.clear();
  const spies = [];
  for (const [object, methods] of [
    [fileIo, ['write', 'unlink', 'rename', 'mkdir', 'utimes']], [asset, ['add', 'remove']],
    [tails, ['write', 'read', 'hydrate', 'scheduleSave']], [snapshots, ['write', 'read']],
    [botAvatars, ['read', 'fetch']]
  ]) for (const name of methods) spies.push([name, t.mock.method(object, name)]);
  const avatar = t.mock.method(botAvatars, 'peekAvatar');
  const home = t.mock.method(tails, 'peekHomeMapping');
  const tail = t.mock.method(tails, 'peekChatTail');
  const pending = Promise.withResolvers();
  const rpc = session.call;
  session.call = async (method, params) => {
    const reply = await rpc(method, params);
    if (method === 'agentSession.history') await pending.promise;
    return reply;
  };
  await run();
  assert.equal(avatar.mock.callCount(), 1);
  assert.equal(home.mock.callCount(), 1);
  assert.equal(tail.mock.callCount(), 1);
  assert.deepEqual(calls, [['agentSession.history', { sessionId: 's', direction: 'tail', limit: 50 }]]);
  assert.equal(feed.warmPreviewRows('pc', 2, identity).length, 1);
  for (const [name, spy] of spies) {
    assert.equal(spy.mock.callCount(), 0, name);
    spy.mock.restore();
  }
  const pane = Object.assign(handlers('ui/ChatPane', ['showPreview', 'discardWarmTail']), {
    active: true, visible: true, online: true, hostId: 'pc', botId: 'b', botHome: true, sessionId: 's',
    previewIdentity: identity, connectionEpoch: 2, cacheCurrent: () => true, draft: {}, canWrite: false,
    timeline: new ChatTimeline(), reader: { restore() {} }, service, renderTimeline(scroll, preview) {
      assert.equal(preview, true);
    }, onVisibleTail: unexpected, onReady: unexpected
  });
  pane.showPreview();
  assert.ok(pane.timeline.hasPreviews);
  assert.equal(pane.timeline.fence, 0);
  assert.equal(pane.canWrite, false);
  assert.equal(service.readWarmTail('pc', identity, 3, 'b', 's'), undefined);
  assert.equal(service.readWarmTail('pc', identity, 2, 'b', 'other'), undefined);
  service.setPreloadEnabled(false, 'chatTail');
  assert.equal(pane.timeline.hasPreviews, false, 'switch clears the mounted warm projection immediately');
  service.setPreloadEnabled(true, 'chatTail');
  await run();
  pane.timeline.reset({ epoch: 'newer', items: [], fence: 9 });
  pane.showPreview();
  assert.equal(pane.timeline.journalEpoch, 'newer');
  assert.equal(pane.timeline.fence, 9);
  await service.chatDeleted('pc', 's', 2, identity);
  pending.resolve();
  await flush();
  assert.equal(service.readWarmTail('pc', identity, 2, 'b', 's'), undefined);
  assert.equal(service.preloadStats().ramEntries, 0);
  assert.equal(calls.length, 1);
});

test('successful online projection is sanitized and scoped, even when its RPC carried a write fence', async t => {
  const { service, identity, tails, run, calls, router } = setup(t);
  seedTree(service, identity);
  tails.peekHomeMapping = async () => 's';
  tails.peekChatTail = async () => ({ hostId: 'pc', pairing: identity, sessionId: 's', epoch: 'old',
    items, savedAt: Date.now(), homeBotId: 'b' });
  await run();
  const warm = service.readWarmTail('pc', identity, 2, 'b', 's');
  assert.equal(warm.epoch, 'E');
  assert.equal(warm.fence, undefined);
  assert.equal(warm.items[0].body.blocks[0].text, 'hello');
  assert.deepEqual(tails.pages(), []);
  assert.deepEqual(calls, [['agentSession.history', { sessionId: 's', direction: 'tail', limit: 50 }]]);
  router.invalidate('pc', 'gap');
  assert.equal(service.readWarmTail('pc', identity, 2, 'b', 's'), undefined);
  assert.equal(service.preloadStats().ramEntries, 0);
});

test('first visible idle frame decodes at most four cached avatars, one at a time, and stops on lock', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const { service, identity, calls } = setup(t);
  service.preloadBindings.options = () => ({ visibleBotIds: ['0', '1', '2', '3', '4', '5'] });
  const seen = [];
  let concurrent = 0;
  let peak = 0;
  t.mock.method(snapshots, 'peekSnapshot', async (_host, kind, scope) => {
    assert.equal(scope, identity);
    if (kind === 'bots') return { savedAt: Date.now(), payload: { listing: {
      bots: Array.from({ length: 6 }, (_, i) => ({ ...bot, id: String(i) }))
    } } };
  });
  t.mock.method(botAvatars, 'peekAvatar', async target => target.botId);
  service.preloadBindings.decodeAvatar = async png => {
    seen.push(png);
    peak = Math.max(peak, ++concurrent);
    await flush();
    concurrent--;
  };
  service.updatePreloadView({ ...view, visible: false });
  t.mock.timers.tick(1000);
  assert.deepEqual(seen, []);
  service.updatePreloadView(view);
  assert.deepEqual(seen, []);
  t.mock.timers.tick(1000);
  for (let i = 0; i < 6; i++) await flush();
  assert.deepEqual(seen, ['0', '1', '2', '3']);
  assert.equal(peak, 1);
  service.updatePreloadView({ ...view, unlocked: false });
  t.mock.timers.tick(3000);
  assert.equal(calls.length, 1);
  assert.equal(service.preloadStats().queued, 0);
});

test('Index, HomePage and BotConversationsPage constrain real eager reads to visible and selected rows', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const bots = Array.from({ length: 9 }, (_, i) => ({ ...bot, id: 'b' + i }));
  const viewport = new BotViewport();
  const page = Object.assign(handlers('pages/Index', ['homeSyncOptions']), {
    tabInteractive: tab => tab === 'feed', feedViewport: viewport, chosenBot: 'b8'
  });
  const calls = [];
  const catalog = new HomeBots({ rpcFor: () => ({
    listBots: async () => ({ bots }), status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async id => { calls.push(id); return { chats: [] }; }
  }) }, () => {});
  const host = { profile: { hostId: 'pc', publicKeyB64: 'key' }, connectionEpoch: 2, state: ConnectionState.Connected };
  const service = { listHostSnapshots: () => [host], getHostSnapshot: () => host, catalog: { peekFresh: () => undefined } };
  const home = Object.assign(handlers('ui/HomePage', ['botVisibility', 'refreshBots']), {
    service, viewport, hosts: [host], botCatalog: catalog, inactive: false, selectedBotId: 'b8'
  });
  home.botVisibility('pc', 'b7', true);
  home.botVisibility('pc', 'b7', false);
  home.botVisibility('pc', 'b6', true);
  home.botVisibility('pc', 'b6', true);
  assert.deepEqual(page.homeSyncOptions(), { selectedBotId: 'b8', visibleBotIds: ['b6'] });
  home.refreshBots();
  await flush();
  assert.deepEqual(calls, ['b8', 'b6']);
  home.inactive = true;
  t.mock.timers.tick(200);
  await flush();
  assert.equal(calls.length, 2);
  viewport.clear();
  calls.length = 0;
  const list = Object.assign(handlers('ui/BotConversationsPage', ['botVisibility', 'syncCatalog']), {
    service, catalog, viewport, active: true, visible: true, botId: 'b5'
  });
  list.botVisibility({ hostId: 'pc', bot: bots[3] }, true);
  list.syncCatalog(true);
  await flush();
  assert.deepEqual(calls, ['b5', 'b3']);
  viewport.clear();
  list.botVisibility({ hostId: 'pc', bot: bots[7] }, true);
  t.mock.timers.tick(200);
  await flush();
  assert.deepEqual(calls, ['b5', 'b3', 'b7']);
  assert.match(source('ui/HomeBotStrip'), /onVisibleAreaChange\(\[0\][^]*?onBotVisibility\?\.\(bot.hostId, bot.bot.id, visible\)/);
  viewport.clear();
  catalog.stop();
});

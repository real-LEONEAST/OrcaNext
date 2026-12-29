import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as flush } from 'node:timers/promises';
import ts from 'typescript';
import { files, times } from './platform/sealed.mjs';
import { HomeBots, selectEagerLiveBotIds } from '../entry/src/main/ets/app/HomeBots.ets';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import {
  collectWarmupChatCandidates, injectBotWarmupPreview, readBotWarmupPreview, discardBotWarmupPreviews
} from '../entry/src/main/ets/app/BotConversations.ets';
import { pairingScope, snapshots, snapshotKind } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { BOTS_MOBILE } from '../entry/src/main/ets/rpc/BotRpc.ets';

const profile = { hostId: 'pc', name: 'Desktop', publicKeyB64: 'key-a' };
const identity = pairingScope(profile);
const host = (epoch = 1, state = ConnectionState.Connected) => ({ profile, connectionEpoch: epoch, state });

function zeroStorage() {
  snapshots.bind('/t0-warmup-hooks');
  snapshots.memory.clear();
  files.clear();
  times.clear();
}

function noDiskWrites() {
  assert.equal(files.size, 0, 'read-only warmup must not write files');
  assert.equal(times.size, 0, 'read-only warmup must not touch files');
}

function bot(id, fields = {}) {
  return { id, name: 'Bot ' + id, folderWorkspaceId: 'folder-' + id, ...fields };
}

test('HomeBots converges eager chat trees to visible and selected Bots without exceeding the limit', async () => {
  const calls = [];
  const bots = Array.from({ length: 10 }, (_, index) => bot('b' + index));
  const rpc = {
    listBots: async () => ({ bots, botsEnabled: true, needsYou: {} }),
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async id => {
      calls.push(id);
      return { chats: [{ chatId: 'c-' + id, origin: 'home', closed: false, live: 'idle' }] };
    }
  };
  let rows = [];
  const catalog = new HomeBots({ rpcFor: () => rpc }, next => rows = next);
  catalog.sync([host()], false, true, false, true, undefined,
    { visibleBotIds: ['b1', 'b2'], selectedBotId: 'b5', eagerChatTreeLimit: 2 });
  await flush();
  await flush();
  assert.deepEqual(calls, ['b5', 'b1'], 'selected first, then visible, capped to eagerChatTreeLimit');
  assert.equal(rows.length, 10, 'all rows remain reachable even when only some trees are eager');

  calls.length = 0;
  catalog.sync([host()], true, true, false, true);
  await flush();
  await flush();
  assert.deepEqual(calls, ['b5', 'b1'], 'subsequent sync without options retains the controllable bounds');

  calls.length = 0;
  catalog.sync([host()], true, true, false, true, undefined,
    { visibleBotIds: [], selectedBotId: '', eagerChatTreeLimit: 4 });
  await flush();
  await flush();
  assert.deepEqual(calls, [], 'no visible or selected Bot means no chat tree read');

  calls.length = 0;
  catalog.sync([host()], true, true, false, true, undefined, { visibleBotIds: ['b1'], eagerChatTreeLimit: 0 });
  await flush();
  await flush();
  assert.deepEqual(calls, [], 'zero limit disables eager chat trees');
  catalog.stop();
});

test('HomeBots selected Bot beyond the first eight can still be the only eager target', async () => {
  const calls = [];
  const bots = Array.from({ length: 12 }, (_, index) => bot('b' + index));
  const rpc = {
    listBots: async () => ({ bots, botsEnabled: true }),
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    readBotChatTree: async id => {
      calls.push(id);
      return { chats: [] };
    }
  };
  const catalog = new HomeBots({ rpcFor: () => rpc }, () => {});
  catalog.sync([host()], false, true, false, true, undefined, { selectedBotId: 'b10' });
  await flush();
  await flush();
  assert.deepEqual(calls, ['b10']);
  catalog.stop();

  assert.deepEqual(selectEagerLiveBotIds(bots, undefined, { visibleBotIds: ['b0', 'b2'], selectedBotId: 'b1' }), ['b1', 'b0', 'b2']);
  assert.deepEqual(selectEagerLiveBotIds(bots, ['b9']), ['b9']);
});

test('HomeBots read-only cache warmup returns at most four versioned avatar targets with zero writes or UI side effects', async () => {
  zeroStorage();
  const bots = Array.from({ length: 6 }, (_, index) => bot('a' + index, { avatar: 'upload:v' + index }));
  bots.push(bot('mascot', { avatar: 'mascot:G1' }), bot('emoji', { avatar: '🐳' }));
  const listing = { bots, botsEnabled: true, needsYou: { a0: 5 } };
  const publishes = [];
  const catalog = new HomeBots({ rpcFor: () => assert.fail('warmup must not use RPC') }, (rows, hosts, settled) => {
    publishes.push({ rows, hosts, settled });
  });
  const peeked = [];
  const result = await catalog.warmFromReadOnlyCache(async (hostId, kind) => {
    peeked.push([hostId, kind]);
    return { savedAt: Date.now(), payload: { listing } };
  }, { hosts: [{ hostId: 'pc', identity, epoch: 1 }], maxAvatarTargets: 99 });

  assert.deepEqual(peeked, [['pc', snapshotKind('bots', identity)]]);
  assert.equal(result.listings, 1);
  assert.equal(result.rows.length, bots.length);
  assert.ok(result.rows.every(row => row.stale && !row.needsYou && row.needsYouCount === 0 && !row.unread));
  assert.equal(result.avatarTargets.length, 4, 'clamped to at most four');
  assert.deepEqual(result.avatarTargets.map(target => [target.hostId, target.identity, target.botId, target.upload]),
    [0, 1, 2, 3].map(index => ['pc', identity, 'a' + index, 'upload:v' + index]));
  assert.equal(catalog.buildWarmupAvatarTargets(2).length, 2);
  assert.equal(catalog.buildWarmupAvatarTargets().length, 4);
  assert.equal(catalog.buildWarmupAvatarTargets(-1).length, 0);
  assert.equal(publishes.length, 0, 'warmup must not publish rows or red dots');
  noDiskWrites();
  catalog.stop();
});

test('HomeBots read-only warmup discards stale scope, expired snapshots and late previews without writes', async () => {
  zeroStorage();
  const listing = { bots: [bot('a0', { avatar: 'upload:v1' })], botsEnabled: true };
  const publishes = [];
  const catalog = new HomeBots({ rpcFor: () => assert.fail('offline') }, () => publishes.push(true));
  const invalidScope = await catalog.warmFromReadOnlyCache(async () => ({ savedAt: Date.now(), payload: { listing } }), {
    hosts: [{ hostId: 'pc', identity, epoch: 1 }], current: () => false
  });
  assert.equal(invalidScope.listings, 0);
  assert.equal(invalidScope.rows.length, 0);
  assert.equal(invalidScope.avatarTargets.length, 0);

  const expired = await catalog.warmFromReadOnlyCache(async () => ({
    savedAt: Date.now() - 60 * 60 * 1000, payload: { listing }
  }), { hosts: [{ hostId: 'pc', identity, epoch: 1 }], maxAgeMs: 1000 });
  assert.equal(expired.listings, 0);
  assert.equal(expired.discarded, 1);

  const newer = await catalog.warmFromReadOnlyCache(async () => ({
    savedAt: Date.now(), payload: { listing: { bots: [bot('new', { avatar: 'upload:new' })], botsEnabled: true } }
  }), { hosts: [{ hostId: 'pc', identity, epoch: 1 }] });
  assert.equal(newer.listings, 1);
  const older = await catalog.warmFromReadOnlyCache(async () => ({
    savedAt: Date.now() - 10, payload: { listing: { bots: [bot('old', { avatar: 'upload:old' })], botsEnabled: true } }
  }), { hosts: [{ hostId: 'pc', identity, epoch: 1 }] });
  assert.equal(older.listings, 0, 'an older late preview cannot replace a newer warm preview');
  assert.deepEqual(catalog.buildWarmupAvatarTargets().map(target => target.upload), ['upload:new']);
  assert.equal(publishes.length, 0);
  noDiskWrites();
  catalog.stop();
});

test('AgentFeed read-only warmup stores only a discardable preview and leaves writes, unread and notifications untouched', async () => {
  zeroStorage();
  const notices = [];
  const publishes = [];
  const feed = new AgentFeed({ listHostSnapshots: () => [], observeHosts: () => () => {} },
    snapshot => publishes.push(snapshot), notice => notices.push(notice));
  const original = {
    key: 'row-key', hostId: 'pc', hostName: 'Desktop', worktreeId: 'folder:w1',
    tree: { id: 'folder:w1', repoId: 'r', displayName: 'Project', path: '' },
    paneKey: 'pane-key', title: 'Stale preview', status: 'working', unread: true, time: 200
  };
  const rowBefore = structuredClone(original);
  const accepted = feed.warmActivityFromReadOnly([original], () => true,
    { hostId: 'pc', identity, epoch: 1 });
  assert.equal(accepted, 1);
  const rows = feed.warmPreviewRows('pc', 1, identity);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].previewPairing, identity);
  assert.equal(rows[0].status, 'unverifiable');
  assert.equal(rows[0].unread, false);
  assert.equal(rows[0].paneKey, '');
  assert.deepEqual(original, rowBefore, 'source rows are never mutated');
  assert.equal(feed.warmPreviewRows('pc', 2, identity).length, 0, 'generation mismatch discards preview');
  assert.equal(feed.warmPreviewRows('pc', 1, 'other').length, 0, 'pairing mismatch discards preview');
  assert.equal(publishes.length, 0);
  assert.equal(notices.length, 0);
  noDiskWrites();
  feed.discardWarmPreviews('pc', identity);
  assert.equal(feed.warmPreviewRows('pc', 1, identity).length, 0);
  feed.stop();
});

test('AgentFeed late read-only preview never overrides confirmed online rows and scope mismatch is discarded', async t => {
  zeroStorage();
  const latest = [];
  const publishes = [];
  const rpc = {
    readAgentActivity: async () => ({
      snapshotId: 's1',
      worktrees: [{ worktreeId: 'folder:w1', repoId: 'r', displayName: 'Project', path: '',
        agents: [{ paneKey: 'pane-online', state: 'working', updatedAt: 100, activity: {
          title: 'Confirmed online', sortAt: 300, unread: true, listed: true
        } }] }]
    }),
    subscribeNotifications() {
      throw Error('unavailable');
    }
  };
  const service = {
    listHostSnapshots: () => [host()],
    rpcFor: () => rpc,
    observeHosts(callback) {
      callback();
      return () => {};
    }
  };
  const feed = new AgentFeed(service, snapshot => {
    latest.push(snapshot);
    publishes.push(snapshot);
  });
  t.after(() => feed.stop());
  feed.start();
  await flush();
  const confirmed = latest.at(-1);
  assert.equal(confirmed.rows[0].title, 'Confirmed online');
  const filesBefore = files.size;
  const timesBefore = [...times.entries()].map(([key, value]) => [key, value]);

  const stale = {
    key: 'stale', hostId: 'pc', hostName: 'Desktop', worktreeId: 'folder:w1',
    tree: { id: 'folder:w1', repoId: 'r', displayName: 'Project', path: '' },
    paneKey: 'pane-stale', title: 'Late offline preview', status: 'done', unread: true, time: 400
  };
  const publishCount = publishes.length;
  assert.equal(feed.warmActivityFromReadOnly([stale], () => true,
    { hostId: 'pc', identity, epoch: 1 }), 0, 'confirmed online host rejects late preview');
  assert.equal(feed.warmPreviewRows('pc', 1, identity).length, 0);
  assert.equal(latest.at(-1), confirmed, 'confirmed snapshot identity is preserved');
  assert.equal(publishes.length, publishCount);
  assert.equal(latest.at(-1).rows[0].title, 'Confirmed online');

  assert.equal(feed.warmActivityFromReadOnly([stale], () => false,
    { hostId: 'pc', identity, epoch: 1 }), 0, 'invalid scope callback rejects preview');
  assert.equal(feed.warmActivityFromReadOnly([stale], () => true,
    { hostId: 'pc', identity: 'other-pair', epoch: 1 }), 0, 'mismatched pairing rejects preview');
  assert.equal(files.size, filesBefore, 'warmup itself adds no snapshot writes');
  assert.deepEqual([...times.entries()], timesBefore, 'warmup itself touches no files');
  feed.stop();
});

test('BotConversations warmup candidates exclude deleted, closed, ambiguous and unverified targets and default to one', () => {
  const okFolder = 'folder:w1';
  const chat = (id, fields = {}) => ({
    id, liveSessionId: id, title: 'Chat ' + id, home: false, agent: 'codex',
    worktreeId: 'id:' + okFolder, lastActiveAt: 10, ...fields
  });
  const inputs = [
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('recent', { lastActiveAt: 900 }), verified: true },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('older', { lastActiveAt: 500 }), verified: true },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('deleted', { lastActiveAt: 999 }), verified: true, deleted: true },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('closed', { lastActiveAt: 998, closed: true }), verified: true },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('ambiguous-flag', { lastActiveAt: 997 }), verified: true, ambiguous: true },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('unverified', { lastActiveAt: 996 }), verified: false },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('missing-verify', { lastActiveAt: 995 }) },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('wrong-folder', { lastActiveAt: 994, worktreeId: 'id:folder:other' }), verified: true },
    { hostId: 'pc', identity, botId: 'bot-a', botFolderWorkspaceId: okFolder,
      chat: chat('shared-session', { lastActiveAt: 993 }), verified: true },
    { hostId: 'pc', identity, botId: 'bot-b', botFolderWorkspaceId: okFolder,
      chat: chat('other-chat', { liveSessionId: 'shared-session', lastActiveAt: 992 }), verified: true }
  ];
  const first = collectWarmupChatCandidates(inputs);
  assert.deepEqual(first.map(row => row.sessionId), ['recent'], 'default limit is 1');
  assert.equal(first[0].readOnly, true);
  const two = collectWarmupChatCandidates(inputs, 2);
  assert.deepEqual(two.map(row => row.sessionId), ['recent', 'older']);
  assert.equal(collectWarmupChatCandidates(inputs, 0).length, 0);
  assert.ok(!collectWarmupChatCandidates(inputs, 99).some(row =>
    ['deleted', 'closed', 'ambiguous-flag', 'unverified', 'missing-verify', 'wrong-folder', 'shared-session']
      .includes(row.sessionId)), 'every unsafe target is excluded');
  assert.deepEqual(collectWarmupChatCandidates([], 1), []);
});

test('BotConversations read-only preview injection is fenced, bounded and never reads or writes disk', () => {
  zeroStorage();
  const entry = {
    hostId: 'pc', identity, epoch: 1, botId: 'bot-a', sessionId: 'session-a',
    savedAt: Date.now(), data: { message: 'preview' }
  };
  assert.equal(injectBotWarmupPreview(entry, () => true), true);
  assert.equal(readBotWarmupPreview('pc', identity, 1, 'bot-a', 'session-a')?.data, entry.data);
  assert.equal(readBotWarmupPreview('pc', identity, 2, 'bot-a', 'session-a'), undefined);
  assert.equal(readBotWarmupPreview('pc', 'other', 1, 'bot-a', 'session-a'), undefined);
  assert.equal(injectBotWarmupPreview({ ...entry, sessionId: 'session-b' }, () => false), false);
  assert.equal(readBotWarmupPreview('pc', identity, 1, 'bot-a', 'session-b'), undefined);
  discardBotWarmupPreviews('pc', identity);
  assert.equal(readBotWarmupPreview('pc', identity, 1, 'bot-a', 'session-a'), undefined);
  noDiskWrites();

  const source = readFileSync(new URL('../entry/src/main/ets/app/BotConversations.ets', import.meta.url), 'utf8');
  const warmup = source.slice(source.indexOf('export interface WarmupChatCandidateInput'));
  assert.doesNotMatch(warmup, /['"]bots\.chat\.open['"]|\bopenBotHome\s*\(|\bactivate\s*\(|\brecordViewed\s*\(|\bmarkBotChatsSeen\s*\(|owner\.opened|\breadBotDirectory\s*\(/);
  assert.doesNotMatch(warmup, /snapshots\.write|snapshots\.save/);
});

function workspaceModule() {
  const source = readFileSync(new URL('../entry/src/main/ets/ui/WorkspaceListPage.ets', import.meta.url), 'utf8');
  const start = source.indexOf('export interface WorkspaceWarmupParams');
  const end = source.indexOf('enum WorkspaceGrouping');
  assert.ok(start >= 0 && end > start);
  const slice = source.slice(start, end);
  const js = ts.transpileModule('class WorkspaceWarmupModule {\n' + slice + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS }
  }).outputText;
  const module = { exports: {} };
  Function('exports', js)(module.exports);
  return { ...module.exports, source: slice, fullSource: source };
}

test('chat, bot and workspace previews expire exactly at 14 days', async t => {
  const now = 1700000000000;
  const ttl = 14 * 86400000;
  t.mock.timers.enable({ apis: ['Date'], now });
  const ws = workspaceModule();
  const spec = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1 });
  const guard = { hostId: 'pc', identity, epoch: 1, current: () => true };
  const catalog = new HomeBots({}, () => assert.fail('unexpected publication'));
  const chat = { hostId: 'pc', identity, epoch: 1, botId: 'b', sessionId: 's',
    savedAt: now - ttl + 1, data: {} };
  assert.equal(injectBotWarmupPreview(chat, () => true), true);
  for (const offset of [0, 1, 2]) {
    t.mock.timers.setTime(now + offset);
    const valid = offset === 0;
    assert.equal(!!readBotWarmupPreview('pc', identity, 1, 'b', 's'), valid);
    const result = await catalog.warmFromReadOnlyCache(async () => ({
      savedAt: chat.savedAt, payload: { listing: { bots: [bot('b')] } }
    }), { hosts: [guard] });
    assert.equal(result.listings, Number(valid));
    assert.equal(ws.applyWarmupSnapshot({ spec, savedAt: chat.savedAt, repos: { repos: [] } },
      guard, () => {}), valid);
  }
  discardBotWarmupPreviews();
  catalog.stop();
});

test('Workspace warmup spec matches page canonical parameters and reuses shared catalog readers', async () => {
  const ws = workspaceModule();
  const selected = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1,
    repoIds: ['r1'], cachedTruncated: true, forceRepos: true, forceWorktrees: false });
  assert.equal(selected.repoAll, false);
  assert.equal(selected.onlyRepo, 'r1');
  assert.equal(selected.worktreeScope, 'id:r1');
  assert.equal(selected.worktreeAll, false);
  assert.equal(selected.forceRepos, true);
  assert.equal(selected.forceWorktrees, false);
  const same = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1,
    repoIds: ['r1'], cachedTruncated: true, forceRepos: true, forceWorktrees: false });
  assert.equal(same.canonicalKey, selected.canonicalKey);
  const all = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1, repoIds: [], cachedTruncated: true });
  assert.equal(all.repoAll, true);
  assert.equal(all.onlyRepo, '');
  assert.equal(all.worktreeScope, undefined);
  assert.equal(all.worktreeAll, true);
  const oneRepoWholeCatalog = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1,
    repoIds: ['r1'], cachedTruncated: false });
  assert.equal(oneRepoWholeCatalog.worktreeScope, undefined);
  assert.equal(oneRepoWholeCatalog.worktreeAll, false, 'page passes !onlyRepo for a selected repo');
  const multi = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1, repoIds: ['r1', 'r2'],
    cachedTruncated: true });
  assert.equal(multi.onlyRepo, '');
  assert.equal(multi.worktreeScope, undefined);

  const calls = [];
  const repos = { repos: [{ id: 'r1', displayName: 'R1' }] };
  const trees = { worktrees: [{ id: 'w1', repoId: 'r1', displayName: 'W1' }], truncated: false };
  const rpc = {
    cachedRepos: () => undefined,
    cachedWorktrees: () => undefined,
    readReposCatalog: async force => {
      calls.push(['repos', force]);
      return repos;
    },
    readWorktreesCatalog: async (scope, limit, force) => {
      calls.push(['trees', scope, limit, force]);
      return trees;
    }
  };
  const warmed = await ws.warmWorkspaceReadOnly(rpc, { hostId: 'pc', identity, epoch: 1,
    repoIds: ['r1'], cachedTruncated: true, forceRepos: true, forceWorktrees: true });
  assert.ok(warmed);
  assert.equal(warmed.spec.canonicalKey, selected.canonicalKey);
  assert.deepEqual(calls, [['repos', true], ['trees', 'id:r1', undefined, true]]);
  assert.equal(warmed.repos, repos);
  assert.equal(warmed.worktrees, trees);

  calls.length = 0;
  const cachedRpc = {
    cachedRepos: () => repos,
    cachedWorktrees: repo => repo === 'id:r1' ? trees : undefined,
    readReposCatalog: () => assert.fail('cached repos must be reused'),
    readWorktreesCatalog: () => assert.fail('cached worktrees must be reused')
  };
  const reused = await ws.warmWorkspaceReadOnly(cachedRpc, { hostId: 'pc', identity, epoch: 1,
    repoIds: ['r1'], cachedTruncated: true });
  assert.ok(reused);
  assert.equal(reused.repos, repos);
  assert.equal(reused.worktrees, trees);

  const gate = Promise.withResolvers();
  let alive = true;
  const gated = {
    cachedRepos: () => undefined,
    cachedWorktrees: () => undefined,
    readReposCatalog: () => gate.promise,
    readWorktreesCatalog: async () => trees
  };
  const pending = ws.warmWorkspaceReadOnly(gated, { hostId: 'pc', identity, epoch: 1, current: () => alive });
  alive = false;
  gate.resolve(repos);
  assert.equal(await pending, undefined, 'scope loss discards a late warm reply');
});

test('Workspace warmup snapshot guard rejects mismatched scopes and never overwrites confirmed data or page state', async () => {
  const ws = workspaceModule();
  const spec = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1, repoIds: ['r1'],
    cachedTruncated: true });
  const repos = { repos: [{ id: 'r1', displayName: 'R1' }] };
  const worktrees = { worktrees: [{ id: 'w1', repoId: 'r1', displayName: 'W1' }], truncated: false };
  const snapshot = { spec, savedAt: Date.now(), repos, worktrees };
  const applied = [];
  const guard = {
    hostId: 'pc', identity, epoch: 1, current: () => true, expected: spec
  };
  assert.equal(ws.applyWarmupSnapshot(snapshot, guard,
    value => applied.push(['repos', value.repos.length]), value => applied.push(['trees', value.worktrees.length])), true);
  assert.deepEqual(applied, [['repos', 1], ['trees', 1]]);

  applied.length = 0;
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, hostId: 'other' },
    () => applied.push('repos'), () => applied.push('trees')), false);
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, identity: 'other-pair' },
    () => applied.push('repos'), () => applied.push('trees')), false);
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, epoch: 2 },
    () => applied.push('repos'), () => applied.push('trees')), false);
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, current: () => false },
    () => applied.push('repos'), () => applied.push('trees')), false);
  const otherSpec = ws.createWorkspaceWarmupSpec({ hostId: 'pc', identity, epoch: 1, repoIds: ['r2'],
    cachedTruncated: true });
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, expected: otherSpec },
    () => applied.push('repos'), () => applied.push('trees')), false);
  assert.equal(ws.applyWarmupSnapshot({ ...snapshot, savedAt: Date.now() - 20 * 24 * 60 * 60 * 1000 }, guard,
    () => applied.push('repos'), () => applied.push('trees')), false);
  assert.deepEqual(applied, []);

  const confirmed = [];
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, reposConfirmed: true },
    () => confirmed.push('repos'), () => confirmed.push('trees')), true);
  assert.deepEqual(confirmed, ['trees']);
  assert.equal(ws.applyWarmupSnapshot(snapshot, { ...guard, reposConfirmed: true, treeConfirmed: true },
    () => confirmed.push('repos'), () => confirmed.push('trees')), false);
  assert.deepEqual(confirmed, ['trees']);

  assert.doesNotMatch(ws.source, /new PageRead|PageRead\(|\.loading\s*[=;]|\bNotice\s*\(|\bToast\s*\(|\bshowToast\s*\(|snapshots\.write/);
  const full = ws.fullSource;
  assert.match(full, /\.scrollBar\(BarState\.Off\)/);
  assert.doesNotMatch(full, /\.scrollBar\(BarState\.(?:On|Auto)\)/);
  assert.match(full, /withGestureBottom\(8, this\.gestureBottom, this\.keyboardVisible\)/);
  assert.match(full, /withGestureBottom\(68 \+ Math\.max\(0, this\.bottomInset\), this\.gestureBottom, this\.keyboardVisible\)/);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import { files, times } from './platform/sealed.mjs';
import * as BotConv from '../entry/src/main/ets/app/BotConversations.ets';
import { verifiedBotChat } from '../entry/src/main/ets/app/ViewedActivity.ets';
import { CHAT_STATUS_FEED } from '../entry/src/main/ets/rpc/AgentSessionExtras.ets';
import { BOTS_ITEMS, BOTS_MOBILE, botFolderWorktreeTarget } from '../entry/src/main/ets/rpc/BotRpc.ets';
import { RpcError } from '../entry/src/main/ets/rpc/RpcConnection.ets';
import { pairingScope, snapshotKind, snapshots } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';

function component(text, names, fields, bindings = {}) {
  const methods = names.map(name => {
    const found = text.match(new RegExp('^  private (?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(found, name);
    return found[0];
  });
  const js = ts.transpileModule('\nclass Page {\n' + methods.join('\n') + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  return Object.assign(Function(...Object.keys(bindings), js + ';return new Page()')(...Object.values(bindings)), fields);
}

const index = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8').replaceAll('\r', '');
const botDetail = index.slice(index.indexOf('@Component\nstruct BotDetail {'), index.indexOf('@Entry({ useSharedStorage: true })'));
const resolveName = typeof BotConv.resolveBotHome === 'function' ? 'resolveBotHome' : 'readOrOpenBotHome';

function resetStorage() {
  snapshots.bind('/bot-home-concurrency');
  snapshots.memory.clear();
  files.clear();
  times.clear();
}

function makeBot(id = 'qa6857-botcase', folderWorkspaceId = 'qa6857-wt') {
  return { id, name: 'QAPC BotCase', agent: 'codex', folderWorkspaceId };
}

function makeScope(hostId = 'h1', key = 'k1', epoch = 1) {
  const profile = { hostId, name: 'QAPC', publicKeyB64: key };
  return { profile, identity: pairingScope(profile), hostId, epoch };
}

function createDetail(rpc, scope, bot, initialChat, verify = true, overrides = {}) {
  if (rpc && !rpc.readHostCapabilities && rpc.status) {
    rpc.readHostCapabilities = () => rpc.status();
  }
  const events = [];
  const route = {
    hostId: scope.hostId,
    identity: scope.identity,
    bot,
    chat: initialChat,
    verifyHome: verify,
    stableChatId: '',
    shown: true,
    selectTab: false,
    selectionEpoch: -1
  };
  const page = component(
    botDetail,
    ['verifyHome', 'loadBotChats', 'acceptTarget', 'setChat', 'catalogChatId', 'publishView', 'readOnly', 'showChat'],
    {
      visible: true,
      present: true,
      route,
      state: ConnectionState.Connected,
      epoch: scope.epoch,
      homeReady: !verify,
      homeEpoch: -1,
      homeRequest: 0,
      homeProblem: '',
      chatsEpoch: -1,
      chatsRequest: 0,
      chatsLoading: false,
      verifiedEpoch: -1,
      botChats: [],
      chat: initialChat,
      draft: {},
      drafts: { chat: () => ({}) },
      viewingPage: '',
      visibleId: '',
      chatsOpen: false,
      newTabOpen: false,
      pane: undefined,
      stopAskCount: undefined,
      webTabsEpoch: 0,
      webTabsWorktree: '',
      webTabs: [],
      webNotice: '',
      isCurrentRoute: () => true,
      service: { rpcFor: () => rpc },
      onResolved: () => events.push('resolved'),
      onView: view => events.push(view ? 'view:' + view.sessionId : 'view:none'),
      onBack: () => events.push('back'),
      loadWebTabs: () => events.push('webTabs'),
      stopTabStream: () => events.push('stopTabStream'),
      loadBotTabs: async () => undefined,
      ...overrides
    },
    {
      ConnectionState,
      BOTS_ITEMS,
      BOTS_MOBILE,
      CHAT_STATUS_FEED,
      botChatAsks: BotConv.botChatAsks,
      readBotDirectory: BotConv.readBotDirectory,
      readOrOpenBotHome: BotConv.readOrOpenBotHome,
      resolveBotHome: BotConv.resolveBotHome ?? BotConv.readOrOpenBotHome,
      verifiedBotChat,
      botFolderWorktreeTarget,
      localized: res => res.key ?? String(res),
      friendlyError: (_err, fallback) => fallback,
      ViewedPane: class {
        constructor(hostId, epoch, worktreeId, sessionId) {
          this.hostId = hostId;
          this.epoch = epoch;
          this.worktreeId = worktreeId;
          this.sessionId = sessionId;
        }
      },
      $r: key => ({ key })
    }
  );
  return { page, route, events };
}

const MISSING_KEY = 'app.string.bot_home_missing';
const SYNC_FAILED_KEY = 'app.string.bot_home_sync_failed';

test('first tap: concurrent verifyHome and loadBotChats opens qa3 without false missing notice', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const calls = [];
  const statusGate = Promise.withResolvers();
  const treeGate = Promise.withResolvers();
  let statusCount = 0;

  const rpc = {
    status: async () => {
      calls.push('status.get');
      if (++statusCount === 1) await statusGate.promise;
      return { capabilities: [BOTS_MOBILE, BOTS_ITEMS] };
    },
    openBotHome: async id => {
      calls.push('bots.chat.open:' + id);
      return { sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: id };
    },
    readBotChatTree: async () => {
      calls.push('bots.chatTree');
      await treeGate.promise;
      return { chats: [{ chatId: 'qa3', liveSessionId: 'qa3', title: 'B2PC 3', origin: 'home', closed: false, live: 'idle', running: [] }] };
    },
    listTabs: async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] })
  };

  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const { page, route, events } = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);

  // Triggered together in BotDetail.refreshTabs(true)
  const v = page.verifyHome();
  const c = page.loadBotChats();
  await settle();

  // Directory has started (bumping homeRequests) but has not resolved yet.
  statusGate.resolve();
  await v;

  assert.equal(page.homeReady, true, 'verifyHome must succeed on first tap even while directory read is in flight');
  assert.equal(page.homeProblem, '', 'must not falsely show bot_home_missing or sync error');
  assert.equal(page.chat.liveSessionId, 'qa3');
  assert.equal(route.verifyHome, false);
  assert.equal(calls.filter(m => m.startsWith('bots.chat.open:')).length, 1);
  assert.equal(calls.some(m => /create|start|send|markRead/i.test(m)), false);
  assert.equal(events.some(e => e.startsWith('view:qa3')), false, 'must not mark/publish view before directory verifies');

  // Now finish directory read with qa3; cache should contain qa3 and page becomes verified.
  treeGate.resolve();
  await c;
  await settle();
  await snapshots.files.run(async () => {});
  assert.equal(page.verifiedEpoch, scope.epoch);
  assert.equal((await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id))).payload.home, 'qa3');
  assert.ok(events.includes('view:qa3'));
});

test('directory finishes first with same home qa3 before verifyHome completes', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const statusGate = Promise.withResolvers();
  let statusCount = 0;

  const rpc = {
    status: async () => {
      if (++statusCount === 1) await statusGate.promise;
      return { capabilities: [BOTS_MOBILE, BOTS_ITEMS] };
    },
    openBotHome: async () => ({ sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id }),
    readBotChatTree: async () => ({
      chats: [{ chatId: 'qa3', liveSessionId: 'qa3', title: 'B2PC 3', origin: 'home', closed: false }]
    }),
    listTabs: async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] })
  };

  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const { page } = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);

  const v = page.verifyHome();
  const c = page.loadBotChats();
  await c;
  assert.equal(page.verifiedEpoch, scope.epoch);
  assert.equal(page.homeReady, false);

  statusGate.resolve();
  await v;

  assert.equal(page.homeReady, true);
  assert.equal(page.homeProblem, '');
  assert.equal(page.chat.liveSessionId, 'qa3');
  assert.equal(page.pane?.chat?.liveSessionId, 'qa3');
});

for (const next of ['qa4', '']) {
  test('stale verifyHome reply cannot override newer directory mapping: ' + (next || '<empty>'), async () => {
    resetStorage();
    const bot = makeBot();
    const scope = makeScope();
    const openGate = Promise.withResolvers();
    const openStarted = Promise.withResolvers();

    const rpc = {
      status: async () => ({ capabilities: [BOTS_MOBILE, BOTS_ITEMS] }),
      openBotHome: async () => {
        openStarted.resolve();
        await openGate.promise;
        return { sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id };
      },
      readBotChatTree: async () => ({
        chats: next ? [{ chatId: next, liveSessionId: next, title: 'Next', origin: 'home', closed: false }] : []
      }),
      listTabs: async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] })
    };

    BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
    const { page } = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);

    const v = page.verifyHome();
    await openStarted.promise;
    await page.loadBotChats();
    await snapshots.files.run(async () => {});
    assert.equal((await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id))).payload.home, next);

    openGate.resolve();
    await v;
    await snapshots.files.run(async () => {});

    assert.equal(page.homeReady, false, 'stale qa3 must not be adopted over newer directory mapping');
    assert.equal(page.chat.liveSessionId ?? '', '');
    assert.notEqual(page.homeProblem, MISSING_KEY, 'conflict must not falsely claim missing main conversation');
    assert.equal(page.homeProblem, SYNC_FAILED_KEY);
    assert.equal(page.homeEpoch, -1);
    assert.equal((await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id))).payload.home, next);
  });
}

test('directory failure while verifyHome succeeds still opens qa3 without false missing', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const statusGate = Promise.withResolvers();
  let statusCount = 0;

  const rpc = {
    status: async () => {
      if (++statusCount === 1) await statusGate.promise;
      return { capabilities: [BOTS_MOBILE, BOTS_ITEMS] };
    },
    openBotHome: async () => ({ sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id }),
    readBotChatTree: async () => {
      throw new RpcError('network', 'tree failed');
    }
  };

  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const { page } = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);

  const v = page.verifyHome();
  const c = page.loadBotChats();
  await c;
  statusGate.resolve();
  await v;

  assert.equal(page.homeReady, true);
  assert.equal(page.homeProblem, '');
  assert.equal(page.chat.liveSessionId, 'qa3');
});

test('concurrent Bots list directory read does not suppress verifyHome open result', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const statusGate = Promise.withResolvers();
  const treeGate = Promise.withResolvers();

  const rpc = {
    status: async () => {
      await statusGate.promise;
      return { capabilities: [BOTS_MOBILE] };
    },
    openBotHome: async () => ({ sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id }),
    readBotChatTree: async () => {
      await treeGate.promise;
      return { chats: [{ chatId: 'qa3', liveSessionId: 'qa3', title: 'B2PC 3', origin: 'home', closed: false }] };
    },
    listTabs: async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] })
  };

  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const resolver = BotConv[resolveName];
  const opening = resolver(rpc, bot, () => true);
  // Concurrent background readBotConversations (like Bots list refresh/search)
  const listing = BotConv.readBotConversations(rpc, bot, true);
  await settle();
  statusGate.resolve();
  const result = await opening;
  if (resolveName === 'resolveBotHome') {
    assert.equal(result.kind, 'ready');
    assert.equal(result.chat?.liveSessionId, 'qa3');
  } else {
    assert.equal(result?.liveSessionId, 'qa3');
  }
  treeGate.resolve();
  await listing;
});

test('true missing home reports missing; missing method does not wipe cache; RPC error reports sync failed', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  await snapshots.write(scope.hostId, snapshotKind('home', scope.identity, bot.id), { home: 'prev-qa' });

  const missingRpc = {
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    openBotHome: async () => { throw new RpcError('method_not_found', 'old'); },
    listBotConversations: async () => ({ chats: [] })
  };
  BotConv.bindBotDirectory(missingRpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const d1 = createDetail(missingRpc, scope, bot, BotConv.pendingBotHome(bot), true);
  await d1.page.verifyHome();
  assert.equal(d1.page.homeReady, false);
  assert.equal(d1.page.homeProblem, MISSING_KEY);
  await snapshots.files.run(async () => {});
  assert.equal((await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id))).payload.home, '');

  // When host does not even expose bots.chats, do not overwrite an existing cache mapping.
  await snapshots.write(scope.hostId, snapshotKind('home', scope.identity, bot.id), { home: 'prev-qa' });
  const unsupportedRpc = {
    status: async () => ({}),
    listBotConversations: async () => { throw new RpcError('method_not_found', 'no chats'); }
  };
  BotConv.bindBotDirectory(unsupportedRpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const d2 = createDetail(unsupportedRpc, scope, bot, BotConv.pendingBotHome(bot), true);
  await d2.page.verifyHome();
  assert.equal(d2.page.homeReady, false);
  assert.equal(d2.page.homeProblem, MISSING_KEY);
  await snapshots.files.run(async () => {});
  assert.equal((await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id))).payload.home, 'prev-qa');

  // Transport/RPC error reports sync_failed, not missing.
  const errorRpc = {
    status: async () => ({ capabilities: [BOTS_MOBILE] }),
    openBotHome: async () => { throw new RpcError('internal', 'boom'); }
  };
  BotConv.bindBotDirectory(errorRpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const d3 = createDetail(errorRpc, scope, bot, BotConv.pendingBotHome(bot), true);
  await d3.page.verifyHome();
  assert.equal(d3.page.homeReady, false);
  assert.equal(d3.page.homeProblem, SYNC_FAILED_KEY);
});

test('missing reply cannot clear newer directory home qa3', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const gate = Promise.withResolvers();
  const started = Promise.withResolvers();

  const rpc = {
    status: async () => ({}),
    listBotConversations: async () => {
      started.resolve();
      await gate.promise;
      return { chats: [] };
    }
  };
  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const d = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);
  const v = d.page.verifyHome();
  await started.promise;

  // Newer authoritative directory confirms qa3
  rpc.listBotConversations = async () => ({ chats: [{ id: 'qa3', liveSessionId: 'qa3', home: true, closed: false }] });
  rpc.listTabs = async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] });
  await BotConv.readBotDirectory(rpc, bot, false, undefined, Promise.resolve(undefined));
  await snapshots.files.run(async () => {});

  gate.resolve();
  await v;
  await snapshots.files.run(async () => {});

  assert.equal(d.page.homeReady, false);
  assert.notEqual(d.page.homeProblem, MISSING_KEY);
  assert.equal(d.page.homeProblem, SYNC_FAILED_KEY);
  assert.equal((await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id))).payload.home, 'qa3');
});

for (const reason of ['back', 'switch-bot', 'reconnect', 're-pair']) {
  test('late verifyHome reply is silently ignored after ' + reason, async () => {
    resetStorage();
    const bot = makeBot();
    const scope = makeScope();
    const gate = Promise.withResolvers();
    const started = Promise.withResolvers();
    let scopeAlive = true;

    const rpc = {
      status: async () => ({ capabilities: [BOTS_MOBILE] }),
      openBotHome: async () => {
        started.resolve();
        await gate.promise;
        return { sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id };
      }
    };
    BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => scopeAlive);
    const { page, events } = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);
    const v = page.verifyHome();
    await started.promise;

    if (reason === 'back') page.visible = false;
    if (reason === 'switch-bot') page.isCurrentRoute = () => false;
    if (reason === 'reconnect') page.epoch = scope.epoch + 1;
    if (reason === 're-pair') {
      scopeAlive = false;
      BotConv.bindBotDirectory(rpc, scope.hostId, pairingScope({ hostId: scope.hostId, name: 'QAPC', publicKeyB64: 'k2' }), scope.epoch + 1, () => true);
    }

    gate.resolve();
    await v;
    await snapshots.files.run(async () => {});

    assert.equal(page.homeReady, false);
    assert.equal(page.homeProblem, '');
    assert.equal(page.chat.liveSessionId ?? '', '');
    assert.deepEqual(events, []);
    assert.equal(await snapshots.read(scope.hostId, snapshotKind('home', scope.identity, bot.id)), undefined);
  });
}

test('warm cached qa3 stays unverified until verifyHome settles and never flashes missing under concurrency', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const warmChat = { id: 'qa3', liveSessionId: 'qa3', title: null, home: true, agent: 'codex', worktreeId: bot.folderWorkspaceId };
  const statusGate = Promise.withResolvers();
  const treeGate = Promise.withResolvers();
  let statusCount = 0;

  const rpc = {
    status: async () => {
      if (++statusCount === 1) await statusGate.promise;
      return { capabilities: [BOTS_MOBILE, BOTS_ITEMS] };
    },
    openBotHome: async () => ({ sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id }),
    readBotChatTree: async () => {
      await treeGate.promise;
      return { chats: [{ chatId: 'qa3', liveSessionId: 'qa3', title: 'B2PC 3', origin: 'home', closed: false }] };
    },
    listTabs: async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] })
  };

  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const { page, events } = createDetail(rpc, scope, bot, warmChat, true);

  const v = page.verifyHome();
  const c = page.loadBotChats();
  await settle();
  assert.equal(events.some(e => e.startsWith('view:')), false);

  statusGate.resolve();
  await v;
  assert.equal(page.homeReady, true);
  assert.equal(page.homeProblem, '');

  treeGate.resolve();
  await c;
  assert.equal(page.verifiedEpoch, scope.epoch);
  assert.ok(events.includes('view:qa3'));
});

test('later directory change after verifyHome opened qa3 revokes and returns safely', async () => {
  resetStorage();
  const bot = makeBot();
  const scope = makeScope();
  const treeGate = Promise.withResolvers();

  const rpc = {
    status: async () => ({ capabilities: [BOTS_MOBILE, BOTS_ITEMS] }),
    openBotHome: async () => ({ sessionId: 'qa3', worktreeId: bot.folderWorkspaceId, botId: bot.id }),
    readBotChatTree: async () => {
      await treeGate.promise;
      return { chats: [{ chatId: 'qa4', liveSessionId: 'qa4', title: 'Replaced', origin: 'home', closed: false }] };
    },
    listTabs: async () => ({ worktree: 'id:' + bot.folderWorkspaceId, publicationEpoch: 'e1', snapshotVersion: 1, tabs: [] })
  };

  BotConv.bindBotDirectory(rpc, scope.hostId, scope.identity, scope.epoch, () => true);
  const { page, events } = createDetail(rpc, scope, bot, BotConv.pendingBotHome(bot), true);

  const v = page.verifyHome();
  const c = page.loadBotChats();
  await v;
  assert.equal(page.homeReady, true);

  treeGate.resolve();
  await c;

  assert.equal(page.verifiedEpoch, -1);
  assert.equal(page.present, false);
  assert.equal(page.pane, undefined);
  assert.ok(events.includes('back'));
});

test('dynamic avatar strip and Bots list wide/narrow entries all route through openHomeBot -> BotDetail verifyHome', () => {
  const botsPage = readFileSync(new URL('../entry/src/main/ets/ui/BotConversationsPage.ets', import.meta.url), 'utf8');
  assert.match(index, /onBotOpen:\s*\(row:\s*HomeBotRow\)\s*=>\s*this\.openHomeBot\(row\)/);
  assert.match(index, /onHomeBotOpen:\s*\(row:\s*HomeBotRow\)\s*=>\s*this\.openHomeBot\(row\)/);
  assert.match(index, /beginBotHome\(cache, id, row\.bot, identity, sameTarget, \(chat, verify, preview\) => \{[^]*?this\.showHomeBot\(row, chat, verify, preview\)/);
  assert.match(botsPage, /if \(row && this\.onHomeBotOpen\) \{\s*this\.onHomeBotOpen\(row\);/);
  assert.match(botsPage, /this\.onOpen\(cached \?\? pendingBotHome\(bot\),\s*bot,\s*true\)/);
});

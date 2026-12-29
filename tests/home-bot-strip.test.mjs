import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as flush } from 'node:timers/promises';
import ts from 'typescript';
import { HomeBots } from '../entry/src/main/ets/app/HomeBots.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { homePinKey, PINNED_SECTION } from '../entry/src/main/ets/storage/HomeBotPins.ets';
import { groupFaces, homeBotStrip, otherUnreadChats, stripPlaceholders } from '../entry/src/main/ets/ui/models/HomeBotStrip.ets';

const readUI = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const host = (hostId, connectionEpoch = 1) => ({
  profile: { hostId, name: 'PC ' + hostId }, connectionEpoch, state: ConnectionState.Connected
});
const bot = (id, name = id) => ({ id, name, folderWorkspaceId: id });
const row = (id, hostId = 'a', extra = {}) => ({
  key: JSON.stringify([hostId, id]), hostId, hostName: 'PC ' + hostId, bot: bot(id),
  needsYou: false, needsYouCount: 0, workingCount: 0, ...extra
});
const room = (id, ...members) => ({
  id, name: id, members: members.map(botId => ({ botId, sessionId: 'session-' + botId }))
});
const catalog = (hostId, ...groups) => ({ hostId, hostName: 'PC ' + hostId, folders: [], groups });
const agent = (id, status, time, extra = {}) => ({
  hostId: 'a', paneKey: id, worktreeId: 'folder:' + id, status, time, unread: false, ...extra
});
const pins = (keys = [], folded = []) => ({ keys, folded });
const ids = items => items.map(item => item.id);

// Run the component's real lifecycle and event handlers without an ArkUI renderer.
function component(name, start, end, dependencies, initial) {
  const source = readUI(name).split('export struct ' + name + ' {')[1];
  const methods = source.slice(source.indexOf(start), source.indexOf(end));
  const js = ts.transpileModule('class Component { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const Component = Function(...Object.keys(dependencies), js + ';return Component')(...Object.values(dependencies));
  return Object.assign(new Component(), initial);
}

test('empty Feed reserves up to four slots only on the first read and cancels the 150ms delay on early completion', () => {
  assert.deepEqual(homeBotStrip([], [], [], pins()), []);
  assert.deepEqual([0, 1, 3, 4, 11].map(n => stripPlaceholders(false, n)), [4, 3, 1, 0, 0]);
  assert.deepEqual([0, 1, 4].map(n => stripPlaceholders(true, n)), [0, 0, 0]);
  const home = readUI('HomePage');
  assert.match(home, /if \(!this\.catalogReady \|\| this\.stripItems\.length\) \{\s*HomeBotStrip/);
  assert.doesNotMatch(home, /botQuery|BotSummaryRow|home_view_all_bots/);
  const pending = new Map();
  function mount(loaded) {
    const strip = component('HomeBotStrip', 'aboutToAppear()', '  @Builder', {
      setTimeout: (fn, ms) => { assert.equal(ms, 150); pending.set(1, fn); return 1; },
      clearTimeout: id => pending.delete(id)
    }, { loaded, items: [], rows: { replace() {} }, delay: -1, showSkeleton: false });
    strip.aboutToAppear();
    return strip;
  }
  const early = mount(false);
  assert.equal(early.showSkeleton, false);
  assert.match(readUI('HomeBotStrip'), /@Watch\('stopDelay'\) loaded/);
  early.stopDelay();
  assert.equal(pending.size, 0);
  mount(false).aboutToDisappear();
  assert.equal(pending.size, 0);
  mount(true);
  assert.equal(pending.size, 0);
  const waiting = mount(false);
  pending.get(1)();
  assert.equal(waiting.showSkeleton, true);
});

test('initial completion waits for current Bot and room lists across computers, independent of status and live summaries', async () => {
  const groups = Promise.withResolvers(), status = Promise.withResolvers();
  const snapshots = [];
  const client = { rpcFor(id) {
    if (id === 'gone') throw new Error('synchronous disconnect');
    return {
      async listBots() {
        if (id === 'old') throw new Error('unavailable');
        return { bots: [bot('one')] };
      },
      groups: { async list() {
        if (id === 'old') throw new Error('unsupported');
        return groups.promise;
      } },
      status: () => status.promise
    };
  } };
  const directory = new HomeBots(client, (rows, hosts, settled) => snapshots.push({ rows, hosts, settled }));
  directory.sync([host('gone'), host('old'), host('new')], false, true, true);
  await flush();
  assert.deepEqual(snapshots.at(-1).rows.map(r => r.bot.id), ['one']);
  assert.ok(snapshots.every(snapshot => !snapshot.settled));
  groups.resolve([room('shared')]);
  await flush();
  assert.equal(snapshots.at(-1).settled, true);
  assert.deepEqual(ids(snapshots.at(-1).hosts.at(-1).groups), ['shared']);
  status.resolve({});
  await directory.listingFor('new');
  directory.sync([]);
  assert.deepEqual(snapshots.at(-1), { rows: [], hosts: [], settled: true });
});

test('failed or disconnected first reads collapse the strip, and late failures cannot settle a superseding read', async () => {
  const reads = [], rooms = [], states = [];
  const defer = queue => {
    const read = Promise.withResolvers();
    queue.push(read);
    return read.promise;
  };
  const directory = new HomeBots({ rpcFor: () => ({
    listBots: () => defer(reads), groups: { list: () => defer(rooms) }
  }) }, (rows, hosts, settled) => states.push({ rows, hosts, settled }));
  directory.sync([host('a')], false, false, true);
  directory.sync([host('a')], true, false, true);
  reads[0].reject(new Error('old'));
  rooms[0].resolve([room('stale')]);
  reads[1].reject(new Error('list unavailable'));
  await flush();
  assert.ok(states.every(s => !s.settled));
  rooms[1].reject(new Error('unsupported'));
  await flush();
  assert.equal(states.at(-1).settled, true);
  assert.deepEqual(states.at(-1).hosts[0].groups, []);
  directory.sync([host('a', 2)], false, false, true);
  assert.equal(states.at(-1).settled, false);
  directory.sync([]);
  assert.deepEqual(states.at(-1), { rows: [], hosts: [], settled: true });
  const count = states.length;
  reads[2].resolve({ bots: [bot('late')] });
  rooms[2].resolve([room('late')]);
  await flush();
  assert.equal(states.length, count);
});

test('all Bots remain reachable beyond ten, sorted by pending, latest time, name and scoped key', () => {
  const rows = Array.from({ length: 14 }, (_, i) => row(String(i).padStart(2, '0')));
  rows[13].lastActiveAt = 12;
  rows[11].needsYou = true;
  rows[9].lastActiveAt = 22;
  rows[2].bot.name = rows[1].bot.name;
  const agents = [agent('01', 'working', 3), agent('02', 'done', 3), agent('13', 'done', 8),
    agent('10', 'waiting', 1), agent('00', 'done', 16)];
  const original = structuredClone(rows);
  const view = homeBotStrip(rows.toReversed(), [], agents, pins());
  assert.deepEqual(ids(view), ['10', '11', '09', '00', '13', '01', '02', '03', '04', '05', '06', '07', '08', '12']);
  assert.equal(view[0].row, rows[10]);
  assert.deepEqual(rows, original);
});

test('a name needs a nonblank source only when another host shares it, even for identical Bot and room ids', () => {
  const a = row('id', 'a', { bot: bot('id', ' Luna ') });
  const b = row('id', 'b', { bot: bot('id', 'lUna'), hostName: '  ' });
  const same = { ...room('id'), name: 'Luna' };
  assert.deepEqual(homeBotStrip([a], [catalog('a', same)], [], pins()).map(v => v.source), ['', '']);
  const view = homeBotStrip([a, b, row('other')], [catalog('a', same), catalog('b', same)], [], pins());
  assert.equal(new Set(view.map(item => item.key)).size, 5);
  const byKey = (h, k) => view.find(item => item.key === homePinKey(h, k, 'id'));
  assert.equal(byKey('a', 'bot').source, 'PC a');
  assert.equal(byKey('b', 'bot').source, '');
  assert.equal(byKey('a', 'group').source, 'PC a');
  assert.equal(byKey('b', 'group').source, 'PC b');
  assert.equal(view.find(item => item.id === 'other').source, '');
});

test('folds, folders, duplicates and stale pins do not suppress or repeat entries; pending outranks pin order', () => {
  const rows = [row('b', 'a', { needsYou: true }), row('a', 'a', { needsYou: true }), row('c'), row('d')];
  const hosts = [catalog('a', room('z'), room('e'))];
  const stale = [homePinKey('a', 'folder', 'c'), homePinKey('other', 'bot', 'c')];
  const pinned = homePinKey('a', 'bot', 'd');
  const folded = [PINNED_SECTION, ...stale, pinned];
  const base = homeBotStrip(rows, hosts, [], pins(stale, folded));
  assert.deepEqual(ids(base), ['a', 'b', 'c', 'd', 'z', 'e']);
  const order = [...stale, homePinKey('a', 'group', 'e'), pinned, homePinKey('a', 'bot', 'b'), pinned];
  const view = homeBotStrip(rows, hosts, [], pins(order, folded));
  assert.deepEqual(ids(view), ['a', 'b', 'e', 'd', 'c', 'z']);
});

test('exactly one status wins and folder activity stays scoped to a real workspace and its host', () => {
  const paused = { ...bot('x'), paused: true };
  const unread = agent('x', 'done', 3, { unread: true });
  const running = agent('x', 'working', 4);
  const monitoring = agent('x', 'monitoring', 4);
  const status = (fields, agents = [], offline = false) => homeBotStrip([row('x', 'a', fields)], [], agents,
    pins(), new Set(offline ? ['a'] : []))[0].status;
  assert.equal(status({ needsYouCount: 2, workingCount: 1, bot: paused }, [unread], true), 'needs-you');
  assert.equal(status({ liveState: 'needs-you' }, [running]), 'needs-you');
  assert.equal(status({ bot: paused }, [running, agent('x', 'permission', 2)], true), 'needs-you');
  assert.equal(status({ bot: paused }, [unread, running], true), 'working');
  assert.equal(status({ workingCount: 1, bot: paused }, [unread]), 'working');
  assert.equal(status({ liveState: 'replying' }, [unread]), 'working');
  assert.equal(status({ bot: paused }, [unread]), 'paused');
  assert.equal(status({}, [unread], true), 'offline');
  assert.equal(status({}, [unread]), 'unread');
  assert.equal(status({}, [monitoring]), 'monitoring');
  assert.equal(status({ bot: paused }, [monitoring]), 'paused');
  assert.equal(status({}, [monitoring], true), 'offline');
  assert.equal(status({}, [agent('x', 'blocked', 1, { hostId: 'b' })]), 'idle');
  for (const id of [undefined, '', '  ']) {
    assert.equal(status({ bot: { ...bot('x'), folderWorkspaceId: id } }, [agent(String(id), 'waiting', 1)]), 'idle');
  }
});

test('a home avatar summarizes remaining folder activity without counting unseen-only chats or another host', () => {
  const home = { id: 'main', liveSessionId: 'live' };
  const side = { id: 'side', liveSessionId: 'side', unseen: true, activityUnread: false };
  const a = agent('x', 'done', 1, { paneKey: chatPaneKey('live'), paneUnread: true, unread: true });
  const b = { ...a, paneKey: chatPaneKey('side') };
  const foreign = { ...b, hostId: 'b' };
  const view = agents => homeBotStrip([row('x')], [], agents, pins())[0];
  const others = agents => otherUnreadChats('a', bot('x'), home, [home, side], agents);
  assert.equal(view([a, b, foreign]).unreadPanes, 2);
  assert.equal(view([b, foreign]).status, 'unread');
  assert.equal(others([b, foreign]), true);
  assert.equal(others([a, foreign]), false);
  assert.equal(view([foreign]).status, 'idle');
  assert.equal(others([{ ...b, worktreeId: 'folder:other' }]), false);
  side.activityUnread = true;
  assert.equal(others([]), true);
});

test('rooms use only their own local session and thread panes, never personal needs, unread, or names from another host', () => {
  const group = { ...room('room', 'x', 'missing'), remoteMembers: [{ botId: 'remote', name: 'Remote' }],
    threads: [{ id: 't', members: [{ botId: 'x', sessionId: 'thread' }] }] };
  const rows = [row('x', 'a', { needsYou: true }), row('missing', 'b'), row('remote', 'a')];
  const member = agent('x', 'working', 12, { paneKey: chatPaneKey('session-x') });
  const topic = agent('x', 'permission', 4, { paneKey: chatPaneKey('thread') });
  const roomItem = agents => homeBotStrip(rows, [catalog('a', group)], agents, pins()).find(v => !v.row);
  assert.deepEqual(roomItem([]).faces.map(face => face.bot.name), ['Remote', 'x']);
  assert.equal(roomItem([{ ...member, hostId: 'b' }, agent('x', 'permission', 6)]).status, 'idle');
  assert.equal(roomItem([{ ...member, status: 'done', unread: true }]).status, 'idle');
  assert.equal(roomItem([member]).status, 'working');
  assert.equal(roomItem([member, topic]).status, 'needs-you');
  assert.equal(roomItem([member, topic]).time, 12);
});

test('group faces use drawable member count, back-to-front coordinates and outside outlines', () => {
  const bots = ['a', 'b', 'c', 'd', 'e'].map(id => bot(id));
  const unit = 54 / 28;
  function layout(count) {
    return groupFaces(bots.slice(0, count)).map(f => [
      f.bot?.id ?? '+' + f.extra, f.x / unit, f.y / unit, f.size / unit, f.outline / unit
    ]);
  }
  assert.deepEqual(layout(0), []);
  assert.deepEqual(layout(1), [['a', 2, 2, 24, 0]]);
  assert.deepEqual(layout(2), [['b', 10, 0, 18, 0], ['a', 0, 10, 18, 1.5]]);
  const pair = [['b', 12, 0, 16, 0], ['a', 0, 0, 16, 1.5]];
  assert.deepEqual(layout(3), [...pair, ['c', 6, 12, 16, 1.5]]);
  assert.deepEqual(layout(4), [...pair, ['+2', 6, 12, 16, 1.5]]);
  assert.deepEqual(layout(5), [...pair, ['+3', 6, 12, 16, 1.5]]);
});

test('refresh retains a verifiable Bot working while the last live summary is pending, and invalidates on idle or lost capability', async () => {
  const bots = Array.from({ length: 9 }, (_, index) => bot('b' + index));
  let capabilities = ['bots.mobile.v1'];
  let live = 'replying';
  let holdSeventh = false;
  let seventhStarted = Promise.withResolvers();
  const held = Promise.withResolvers();
  const rpc = {
    async listBots() { return { bots, botsEnabled: true, needsYou: {} }; },
    async status() { return { capabilities }; },
    async readBotChatTree(id) {
      if (holdSeventh && id === 'b7') {
        seventhStarted.resolve();
        return held.promise;
      }
      return { chats: [{ chatId: 'c-' + id, live }] };
    }
  };
  let snapshots = [];
  const directory = new HomeBots({ rpcFor: () => rpc }, rows => {
    snapshots.push(rows.map(row => ({
      id: row.bot.id,
      status: homeBotStrip([row], [], [], pins())[0].status,
      liveState: row.liveState
    })));
  });
  const until = async check => {
    for (let attempt = 0; attempt < 200 && !check(); attempt++) await flush();
    assert.ok(check(), 'condition not reached');
  };
  directory.sync([host('H')], false, true);
  await until(() => snapshots.at(-1)?.length === 9 &&
    snapshots.at(-1).find(row => row.id === 'b0')?.status === 'working');
  assert.equal(snapshots.at(-1).find(row => row.id === 'b0').liveState, 'replying');
  assert.equal(snapshots.at(-1).find(row => row.id === 'b8').status, 'idle');

  snapshots = [];
  holdSeventh = true;
  seventhStarted = Promise.withResolvers();
  directory.sync([host('H')], true, true);
  await seventhStarted.promise;
  await flush();
  const during = snapshots.map(rows => rows.find(row => row.id === 'b0')?.status).filter(Boolean);
  assert.ok(during.length > 0);
  assert.ok(during.every(status => status === 'working'));
  held.resolve({ chats: [{ chatId: 'c-b7', live: 'replying' }] });
  await flush();
  await flush();
  assert.equal(snapshots.at(-1).find(row => row.id === 'b0').status, 'working');
  assert.equal(snapshots.at(-1).find(row => row.id === 'b8').status, 'idle');

  holdSeventh = false;
  live = 'idle';
  directory.sync([host('H')], true, true);
  await until(() => snapshots.at(-1)?.find(row => row.id === 'b0')?.liveState === 'idle');
  assert.equal(snapshots.at(-1).find(row => row.id === 'b0').status, 'idle');

  capabilities = [];
  directory.sync([host('H')], true, true);
  await until(() => snapshots.at(-1)?.find(row => row.id === 'b0')?.liveState === undefined);
  assert.equal(snapshots.at(-1).find(row => row.id === 'b0').status, 'idle');
  directory.stop();
});

test('working ring merges duplicate starts and retries after a failed animation start when visible again', () => {
  const source = readFileSync(new URL('../entry/src/main/ets/ui/primitives/StatusIndicator.ets', import.meta.url), 'utf8');
  const body = source.split('export struct WorkingSpinnerRing {')[1];
  const methods = body.slice(body.indexOf('  aboutToAppear()'), body.indexOf('  build() {'));
  const js = ts.transpileModule('class Ring { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2022 }
  }).outputText;
  const calls = [];
  let fail = false;
  const animateTo = (options, action) => {
    calls.push(options);
    if (fail) {
      fail = false;
      throw Error('animation unavailable');
    }
    action();
  };
  const Ring = Function('shouldAnimateMotion', 'SPINNER_CYCLE_MS', 'Curve', js + ';return Ring;')(
    (reduced, paused) => !reduced && !paused, 900, {});
  const ring = Object.assign(new Ring(), {
    mounted: false, running: false, startFailures: 0, angle: 0, paused: false, forceStatic: false,
    reducedEffects: false, ringSize: 64, strokeWidth: 2.5, getUIContext: () => ({ animateTo })
  });
  ring.aboutToAppear();
  ring.syncAnimation();
  ring.syncAnimation();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].iterations, -1);
  assert.equal(ring.running, true);
  assert.equal(ring.angle, 360);

  ring.reducedEffects = true;
  ring.syncAnimation();
  assert.equal(calls.at(-1).duration, 0);
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);

  ring.reducedEffects = false;
  fail = true;
  ring.syncAnimation();
  assert.equal(ring.running, false);
  assert.equal(ring.angle, 0);
  assert.equal(ring.startFailures, 1);
  ring.syncAnimation();
  assert.equal(ring.running, true);
  assert.equal(ring.angle, 360);
  assert.equal(calls.at(-1).iterations, -1);

  ring.paused = true;
  ring.syncAnimation();
  assert.equal(calls.at(-1).duration, 0);
  assert.equal(ring.running, false);
  ring.paused = false;
  ring.syncAnimation();
  assert.equal(ring.running, true);
  assert.match(source, /\.onVisibleAreaChange\(\[0\], \(visible: boolean\) => \{\s*this\.visibilityChanged\(visible\);\s*\}\)/);
});

test('a tap resolves the latest row by host, kind and id after refresh or a host switch; the first load stays settled', async () => {
  let snapshots = [{ ...host('a'), state: ConnectionState.Connecting }], observe, reply = Promise.withResolvers();
  const opened = [];
  const service = {
    observeHosts(fn) { observe = fn; fn(); return () => {}; },
    listHostSnapshots: () => snapshots,
    rpcFor: () => ({ listBots: () => reply.promise, groups: { list: async () => [room('id')] }, status: async () => ({}) })
  };
  const page = component('HomePage', 'aboutToAppear()', '  private addComputer', {
    homeBotStrip, HomeBots, ConnectionState, watchHomePins: (_, apply) => { apply(pins()); return () => {}; }
  }, {
    service, agentRows: [], hosts: [], catalogRows: [], botHosts: [], catalogReady: false,
    getUIContext() {}, sharedNeedsYou: {},
    onBotOpen: row => opened.push(row), onGroupOpen: (...ids) => opened.push(ids)
  });
  const a = homePinKey('a', 'bot', 'id'), b = homePinKey('b', 'bot', 'id');
  page.aboutToAppear();
  assert.equal(page.catalogReady, false);
  snapshots = [host('a')];
  observe();
  const stale = reply;
  snapshots = [host('b')];
  reply = Promise.withResolvers();
  observe();
  stale.resolve({ bots: [bot('id', 'late')] });
  await flush();
  assert.equal(page.catalogReady, false);
  page.openStripItem(a);
  assert.deepEqual(opened, []);
  reply.resolve({ bots: [bot('id', 'before')] });
  await flush();
  assert.equal(page.catalogReady, true);
  reply = Promise.withResolvers();
  page.refreshBots();
  assert.equal(page.catalogReady, true);
  reply.resolve({ bots: [bot('id', 'after')], needsYou: { id: 3 } });
  await flush();
  assert.equal(page.catalogRows[0].needsYouCount, 0, 'directory cannot supply a stale badge');
  page.sharedNeedsYou = { b: { id: 2 } };
  page.syncCounts();
  assert.equal(page.catalogRows[0].needsYouCount, 2);
  page.openStripItem(b);
  page.openStripItem(homePinKey('b', 'group', 'id'));
  assert.equal(opened[0], page.catalogRows[0]);
  assert.equal(opened[0].bot.name, 'after');
  assert.deepEqual(opened[1], ['b', 'id']);
  snapshots = [];
  observe();
  page.openStripItem(b);
  page.openStripItem(homePinKey('b', 'group', 'id'));
  assert.equal(opened.length, 2);
  assert.deepEqual(page.stripItems, []);
  page.aboutToDisappear();
});

test('strip shares a measured column width, aligns source lines, renders circular faces and exposes distinct spoken states', () => {
  const strip = readUI('HomeBotStrip'), avatar = readUI('BotAvatar');
  assert.match(strip, /LazyForEach\(this\.rows/);
  assert.match(strip, /stripCellWidth\(this.viewport, this.items.length, this.loaded\)/);
  assert.match(strip, /\.margin\(\{ top: 8, bottom: 16 \}\)/);
  assert.match(strip, /\.width\(this\.cellWidth\)/);
  assert.match(strip, /avatarSize: 54, circular: true/);
  assert.match(strip, /this\.items\.some\(item => !!item\.source\)/);
  assert.match(strip, /ellipsisMode\(EllipsisMode\.CENTER\)/);
  assert.match(strip, /onVisibleAreaChange\(\[0\]/);
  assert.match(strip, /\.opacity\(this\.dimmed\(\) \? 0\.45 : 1\)/);
  assert.match(strip, /this\.onOpen\(this\.item\.key\)/);
  assert.match(avatar, /@Prop circular: boolean = false/);
  assert.match(avatar, /this\.circular \? this\.avatarSize \/ 2/);
  for (const key of ['bot_items_group_needs_you', 'agent_status_working', 'queue_paused', 'pres_not_connected', 'unread']) {
    assert.ok(strip.includes('app.string.' + key));
  }
});

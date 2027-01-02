import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as settle } from 'node:timers/promises';
import { preferences } from './platform/storage.mjs';
import { LaunchPlaceStore } from '../entry/src/main/ets/storage/LaunchPlaceStore.ets';
import {
  canRestore, decodeLaunchPlace, launchRecord, launchRoot, launchTab
} from '../entry/src/main/ets/ui/models/LaunchPlace.ets';

const now = 1_700_000_000_000;
const key = 'orca:launchPlace:v1';
const feed = { tab: 'feed', kind: 'tab' };
const agents = { tab: 'agents', kind: 'tab' };
const chat = { tab: 'feed', kind: 'bot-chat', hostId: 'host-a', botId: 'bot_1', chatId: 'c.2' };
const session = { tab: 'agents', kind: 'session', hostId: 'host-b', sessionId: 'session-1' };
const record = (route, attempts = 0) => ({ ...route, leftAt: now, attempts });
const decode = value => decodeLaunchPlace(JSON.stringify(value));

function fixture(t, initial = record(agents)) {
  t.mock.timers.enable({ apis: ['Date', 'setTimeout'], now });
  const writes = [];
  let raw = JSON.stringify(initial);
  const prefs = {
    async get(k) { assert.equal(k, key); return raw; },
    async put(k, value) { assert.equal(k, key); writes.push(value); raw = value; },
    async flush() {}
  };
  t.mock.method(preferences, 'getPreferences', async (_, name) => {
    assert.equal(name, 'orca-launch-place');
    return prefs;
  });
  const store = new LaunchPlaceStore({});
  const opened = [];
  const launch = (allowed = () => true) =>
    store.restore({}, allowed, Date.now, place => opened.push(place));
  return { store, launch, prefs, writes, opened, saved: () => decodeLaunchPlace(raw) };
}

test('logical tab ids survive rearrangement and More routes, unrelated pages only keep a safe root', () => {
  for (const tab of ['feed', 'agents', 'workspace', 'activity', 'bot', 'usage', 'tasks', 'automation', 'artifacts']) {
    assert.equal(launchTab(tab, []), tab);
    const place = record(launchRoot(tab, 'h'));
    assert.deepEqual(decode(place), place);
  }
  for (const name of ['agent-activity', 'tasks', 'artifacts']) {
    const tab = name === 'agent-activity' ? 'activity' : name;
    assert.equal(launchTab('feed', [name, 'session']), tab);
    assert.equal(launchTab(tab, []), tab);
  }
  assert.equal(launchTab('workspace', ['settings']), 'workspace');
  assert.equal(launchTab('settings', ['other']), 'feed');
  assert.deepEqual(launchRoot('tasks', ''), feed);
  assert.deepEqual(launchRoot('agents', 'ignored'), agents);
  for (const route of [chat, session, { tab: 'bot', kind: 'bot', hostId: 'one', botId: 'a' },
    { tab: 'feed', kind: 'group', hostId: 'one', groupId: 'g' }]) {
    assert.deepEqual(decode(record(route)), record(route));
  }
});

test('read and write both reject unknown fields, one-shot params, extra identifiers and missing identifiers', () => {
  for (const field of ['stack', 'slot', 'more', 'scroll', 'folded', 'worktreeId', 'name', 'token', 'uri', 'path',
    'publicKeyB64', 'target', 'targetTime', 'paneKey', 'notificationId', 'itemNumber', 'questionId', 'threadId',
    'liveSessionId', 'body', 'draft', 'attachments', 'pendingSend', 'pendingCommand', 'sessionId', 'groupId']) {
    const bad = { ...chat, [field]: 'forbidden' };
    assert.equal(launchRecord(bad, now, 0), undefined, field);
    assert.equal(decode(record(bad)), undefined, field);
  }
  for (const bad of [{ ...feed, hostId: 'extra' }, { ...agents, botId: 'x' }, { ...chat, kind: 'bot' },
    { ...chat, tab: 'more' }, { ...chat, tab: 1 }, { ...chat, kind: 'bot-items' },
    { ...session, hostId: undefined }, { ...chat, chatId: null }, { ...feed, kind: 'group' },
    { ...agents, tab: 'settings' }, { ...agents, tab: 'tasks' }]) {
    assert.equal(decode(record(bad)), undefined);
  }
  assert.equal(decodeLaunchPlace('{"__proto__":{},"tab":"feed","kind":"tab","leftAt":0,"attempts":0}'), undefined);
});

test('reject malformed JSON, illegal times, paths, URI, worktree separators, control and bidi characters', () => {
  for (const raw of ['', '{', 'null', '12', '[]', '{}', JSON.stringify(agents), ' '.repeat(1025) + JSON.stringify(record(agents))]) {
    assert.equal(decodeLaunchPlace(raw), undefined);
  }
  for (const id of ['', 'x'.repeat(129), null, 4, {}, 'x::y', 'id:folder:x', 'orca://pair?code=x',
    'content:abc', '../a', 'C:\\file', '/path', '\\server', 'x\n', '\tx', '\u0000', '\u202eabc', '%2f', '..']) {
    for (const field of ['hostId', 'chatId', 'botId']) {
      assert.equal(decode(record({ ...chat, [field]: id })), undefined, field);
    }
    assert.equal(decode(record({ ...session, sessionId: id })), undefined);
  }
  assert.ok(decode(record({ ...session, sessionId: 'a'.repeat(128) })));
  for (const attempts of [-1, 3, 0.5, '1', null]) assert.equal(decode(record(chat, attempts)), undefined);
  for (const leftAt of [-1, null, '0', 0.1, Number.MAX_SAFE_INTEGER + 1]) {
    assert.equal(decode({ ...record(chat), leftAt }), undefined);
  }
});

test('age includes 0 and 23h59m and exactly 24 hours. Two unsettled launches exhaust the budget', () => {
  const place = record(agents);
  assert.equal(canRestore(place, now - 1), false);
  assert.equal(canRestore(place, now), true);
  assert.equal(canRestore(place, now + 86_340_000), true);
  assert.equal(canRestore(place, now + 86_400_000), true);
  assert.equal(canRestore(place, NaN), false);
  assert.equal(canRestore(place, now + 0.5), false);
  assert.equal(canRestore(place, now + 86_400_001), false);
  assert.equal(canRestore(record(agents, 1), now), true);
  assert.equal(canRestore(record(agents, 2), now), false);
});

test('no default feed write before decision. Flush attempt before applying exactly once and reset only at 5s', async t => {
  const { store, prefs, launch, opened, writes, saved } = fixture(t, record(agents, 1));
  const gate = Promise.withResolvers();
  prefs.flush = () => gate.promise;
  store.remember(feed);
  await launch(() => false);
  assert.deepEqual(writes, []);
  const restoring = launch();
  await settle();
  assert.equal(saved().attempts, 2);
  assert.deepEqual(opened, []);
  await launch();
  gate.resolve();
  await restoring;
  await launch();
  assert.equal(opened.length, 1);
  store.remember(agents);
  t.mock.timers.tick(4999);
  await settle();
  assert.equal(writes.length, 1);
  t.mock.timers.tick(1);
  await settle();
  assert.deepEqual(saved(), { ...record(agents), leftAt: now + 5000 });
  assert.equal(writes.length, 2);
});

test('background refreshes the timestamp and clears the crash counter, stale timer cannot overwrite a new choice', async t => {
  const { store, launch, saved, writes } = fixture(t);
  await launch();
  t.mock.timers.tick(50);
  store.background();
  await settle();
  assert.deepEqual(saved(), { ...record(agents), leftAt: now + 50 });
  store.remember(chat);
  store.remember(chat);
  await settle();
  t.mock.timers.tick(6000);
  await settle();
  assert.equal(writes.length, 3);
  assert.deepEqual(saved(), { ...record(chat), leftAt: now + 50 });
});

test('two abrupt deaths cannot lead to a third restore, bad JSON and expiry fail closed', async t => {
  const { store, launch, prefs, saved } = fixture(t);
  await launch();
  store.dispose();
  assert.equal(saved().attempts, 1);
  const apply = [];
  for (const expected of [2, 0]) {
    const next = new LaunchPlaceStore({});
    await next.restore({}, () => true, Date.now, place => apply.push(place));
    await settle();
    next.dispose();
    assert.equal(saved().attempts, expected);
  }
  assert.equal(saved().tab, 'feed');
  assert.equal(apply.length, 1);
  for (const raw of ['{', JSON.stringify({ ...record(agents), leftAt: now - 86_400_001 })]) {
    prefs.get = async () => raw;
    await new LaunchPlaceStore({}).restore({}, () => true, Date.now, place => apply.push(place));
  }
  assert.equal(apply.length, 1);
});

test('serializes slow writes through flush, recovers from failure, and removes only matching hosts', async t => {
  const { store, prefs, writes, saved } = fixture(t);
  store.cancel();
  const gate = Promise.withResolvers();
  let count = 0;
  prefs.flush = async () => {
    if (++count === 1) await gate.promise;
    if (count === 2) throw Error('disk');
  };
  store.remember(chat);
  store.remember(agents);
  store.remember(session);
  store.removeHost(chat.hostId);
  await settle();
  assert.equal(writes.length, 1);
  gate.resolve();
  await settle();
  assert.deepEqual(saved(), record(session));
  store.removeHost(session.hostId);
  store.remember(session);
  await settle();
  assert.equal(saved(), undefined);
  assert.equal(writes.at(-1), '');
});

test('failed read, put or flush never opens the route', async t => {
  const { prefs } = fixture(t);
  const opened = [];
  for (const method of ['get', 'put', 'flush']) {
    const prior = prefs[method];
    await prefs.put(key, JSON.stringify(record(agents)));
    prefs[method] = async () => { throw Error('I/O'); };
    const store = new LaunchPlaceStore({});
    await store.restore({}, () => true, Date.now, place => opened.push(place));
    await settle();
    assert.equal(store.decided, true);
    prefs[method] = prior;
  }
  assert.deepEqual(opened, []);
});

test('background or a manual choice during the attempt write supersedes the in-flight counter', async t => {
  const { store, launch, prefs, saved, opened } = fixture(t);
  const gate = Promise.withResolvers();
  prefs.flush = () => gate.promise;
  const restoring = launch();
  await settle();
  assert.equal(saved().attempts, 1);
  store.background();
  store.remember(chat);
  gate.resolve();
  await restoring;
  await settle();
  assert.deepEqual(opened, []);
  assert.deepEqual(saved(), record(chat));
});

test('expired navigation resets only the location and never reads or evicts an independent chat tail', async t => {
  const { store, writes } = fixture(t, { ...record(session), leftAt: now - 86_400_001 });
  const client = { get chatTails() { assert.fail('must not touch chat cache'); } };
  await store.restore(client, () => true, Date.now, () => assert.fail('expired'));
  await settle();
  assert.deepEqual(writes.map(JSON.parse), [record(feed)]);
});

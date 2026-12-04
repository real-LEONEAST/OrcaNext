import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import nacl from 'tweetnacl';
import { WebSocketServer } from 'ws';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { LanWebSocketTransport } from '../entry/src/main/ets/transport/LanWebSocketTransport.ets';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { AssetCredentialStore, PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { desktopSession } from './desktop-wire.mjs';

const firstTicket = ['fixture', 'initial', 'ticket'].join('-');
const worktree = 'id:fixture-worktree';
const tabs = {
  type: 'snapshot', worktree: 'fixture-worktree', publicationEpoch: 'mock-epoch', snapshotVersion: 1,
  activeTabId: 'chat', activeTabType: 'agent-session',
  tabs: [{ type: 'agent-session', id: 'chat', sessionId: 'fixture-chat', title: 'Mock', isActive: true }]
};

function stores() {
  const hosts = [];
  const secrets = new Map();
  const pins = new Set();
  return {
    profiles: {
      list: () => hosts.slice(),
      version: pin => pins.has(pin) ? 2 : 1,
      async latchV2(pin) { pins.add(pin); },
      async put(host) {
        const index = hosts.findIndex(existing => existing.profile.hostId === host.profile.hostId);
        if (index < 0) hosts.push(host);
        else hosts[index] = host;
      },
      async remove(hostId) {
        const index = hosts.findIndex(existing => existing.profile.hostId === hostId);
        if (index >= 0) hosts.splice(index, 1);
      }
    },
    credentials: {
      async get(slot) { return secrets.get(slot); },
      async put(slot, value) { secrets.set(slot, value); },
      async remove(slot) { secrets.delete(slot); }
    },
    secrets, pins
  };
}

async function until(predicate, timeout = 3000) {
  const deadline = Date.now() + timeout;
  while (!predicate() && Date.now() < deadline) await delay(10);
  assert.ok(predicate(), 'expected server or client event');
}

async function mock(t, options = {}) {
  const server = new WebSocketServer({ host: 'localhost', port: 0 });
  await once(server, 'listening');
  const endpoint = 'ws://localhost:' + server.address().port;
  const pair = nacl.box.keyPair();
  const pinned = Buffer.from(pair.publicKey).toString('base64');
  const errors = [];
  const requests = [];
  const versions = [];
  const authenticating = [];
  const bySocket = new Map();
  const subscriptions = new Map();
  const endStreams = new Map();
  let nextTicket;
  let initialValid = true;
  let newest;
  server.on('connection', socket => {
    newest = socket;
    let channel;
    let socketToken;
    const send = value => socket.send(channel.seal(value));
    socket.on('message', raw => {
      try {
        if (!channel) {
          const hello = JSON.parse(raw);
          versions.push(hello.v ?? 1);
          if (hello.v === 2 && options.legacy) return socket.close(4001, 'unsupported hello');
          channel = desktopSession(hello, pair);
          socket.send(JSON.stringify(channel.ready));
          return;
        }
        const request = JSON.parse(channel.open(raw.toString()));
        if (!socketToken) {
          assert.equal(request.type, 'e2ee_auth');
          if (channel.ready.v === 2) {
            assert.equal(request.v, 2);
            assert.equal(request.transcriptHashB64, channel.authenticated.transcriptHashB64);
          }
          assert.ok(request.deviceToken === firstTicket && initialValid || request.deviceToken === nextTicket);
          socketToken = request.deviceToken;
          authenticating.push(socketToken);
          if (socketToken === nextTicket) initialValid = false;
          const confirmed = options.badTranscript ? { ...channel.authenticated, transcriptHashB64: 'incorrect' }
            : channel.authenticated;
          send(confirmed);
          return;
        }
        assert.equal(request.deviceToken, socketToken);
        assert.equal(typeof request.id, 'string');
        requests.push(request);
        const params = request.params;
        const ok = (result, streaming) => send({ id: request.id, ok: true, result, streaming, _meta: { runtimeId: 'mock' } });
        const fail = code => send({ id: request.id, ok: false, error: { code, message: 'Fixture refusal' } });
        switch (request.method) {
          case 'status.get':
            ok(params.probe ? { runtimeId: 'mock', graphStatus: {} } : {
              runtimeId: 'mock', machineName: 'Mock desktop', capabilities: ['pairing.ticket-exchange.v1']
            });
            return;
          case 'pairing.exchangeTicket':
            assert.match(params.deviceToken, /^[0-9a-f]{48}$/);
            if (options.failExchange) return fail('ticket_conflict');
            nextTicket = params.deviceToken;
            return ok({ deviceId: 'fixture-device' });
          case 'runtime.clientCapabilities.update':
            assert.deepEqual(params.clientCapabilities, ['agent-session.structured.v1', 'agent-session.structured.claude.v1']);
            return ok(params);
          case 'repo.list':
            send({ _keepalive: true });
            if (channel.sealBinary) socket.send(channel.sealBinary([0, 255, 42]));
            return ok({ repos: [{ id: 'fixture-repo', path: '/fixture/repo', displayName: 'Mock repo' }] });
          case 'worktree.list':
            assert.equal(params.repo, 'id:fixture-repo');
            return ok({ worktrees: [{ id: 'fixture-worktree' }], totalCount: 1, truncated: false });
          case 'session.tabs.list':
            assert.equal(params.worktree, worktree);
            return ok(tabs);
          case 'session.tabs.subscribe':
            assert.equal(params.worktree, worktree);
            bySocket.set(socket, request.id);
            endStreams.set(socket, () => ok({ type: 'end' }, true));
            ok(tabs, true);
            return ok({ ...tabs, type: 'updated', snapshotVersion: 2 }, true);
          case 'session.tabs.unsubscribe':
            assert.equal(params.subscriptionId, bySocket.get(socket));
            assert.equal(params.worktree, worktree);
            return ok({ unsubscribed: true });
          case 'terminal.read':
            assert.equal(params.terminal, 'mock-terminal');
            return ok({ terminal: { tail: ['mock output'], truncated: false, nextCursor: null } });
          case 'terminal.subscribe':
            assert.equal(params.terminal, 'mock-terminal');
            subscriptions.set('terminal', request.id);
            ok({ type: 'scrollback', lines: ['mock output'] }, true);
            return ok({ type: 'data', chunk: '\r\nfixture' }, true);
          case 'terminal.unsubscribe':
            assert.equal(params.subscriptionId, 'mock-terminal');
            assert.equal(params.requestId, subscriptions.get('terminal'));
            return ok({ unsubscribed: true });
          case 'terminal.send':
            return ok({ send: { handle: params.terminal, accepted: true, bytesWritten: params.text?.length ?? 1 } });
          case 'agentSession.history':
            assert.ok(params.direction === 'tail' || params.direction === 'before');
            return ok({ ok: true, page: {
              sessionId: params.sessionId, items: [], fence: 12, epoch: 'fixture-journal',
              liveCursor: { epoch: 'fixture-journal', sequence: 7 }
            } });
          case 'agentSession.subscribe':
            assert.deepEqual(params.cursor, { epoch: 'fixture-journal', sequence: 7 });
            subscriptions.set('chat', request.id);
            return ok({
              type: 'batch', fence: 12,
              batch: { cursor: { epoch: 'fixture-journal', sequence: 8 }, items: [], removedItemIds: [] }
            }, true);
          case 'agentSession.unsubscribe':
            assert.equal(params.sessionId, 'fixture-chat');
            assert.equal(params.subscriptionId, subscriptions.get('chat'));
            return ok({ unsubscribed: true });
          case 'agentSession.send': {
            const sort = value => Array.isArray(value) ? value.map(sort)
              : value && typeof value === 'object'
                ? Object.fromEntries(Object.keys(value).sort().map(key => [key, sort(value[key])]))
                : value;
            const fingerprint = createHash('sha256').update(JSON.stringify(sort({
              method: request.method, sessionId: params.envelope.sessionId, fields: { body: params.body }
            }))).digest('hex');
            assert.equal(fingerprint, params.envelope.payloadFingerprint);
            assert.equal(params.envelope.expectedRuntimeFence, 12);
            if (params.body.blocks[0].text === 'pending') return socket.close(1012, 'restart');
            return ok({ ok: true, value: { clientMessageId: 'mock-message' } });
          }
          default:
            return fail('method_not_found');
        }
      } catch (error) {
        errors.push(error);
        socket.close(1011);
      }
    });
  });
  t.after(async () => {
    for (const socket of server.clients) socket.terminate();
    await new Promise(resolve => server.close(resolve));
    assert.deepEqual(errors, []);
  });
  const offer = {
    v: 2, publicKeyB64: pinned, endpoint, deviceToken: firstTicket, scope: 'mobile'
  };
  return {
    url: 'orca://pair?code=' + Buffer.from(JSON.stringify(offer)).toString('base64url'),
    offer, requests, versions, authenticating,
    endTabs: () => endStreams.get(newest)()
  };
}

test('actual loopback WebSocket pairs, exchanges the ticket, restores a stream and never replays a write', async t => {
  const desktop = await mock(t);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  const profile = await client.pair(desktop.url);
  assert.equal(profile.name, 'Mock desktop');
  assert.equal(profile.e2eeVersion, 2);
  assert.equal(profile.pairedDeviceId, 'fixture-device');
  const rotated = Array.from(store.secrets.values())[0];
  assert.notEqual(rotated, firstTicket);
  assert.ok(!JSON.stringify(client.listHosts()).includes(rotated));
  const [repo, workspace, tabsList] = await Promise.all([
    client.rpc.listRepos(), client.rpc.listWorktrees('id:fixture-repo'), client.rpc.listTabs(worktree)
  ]);
  assert.equal(repo.repos[0].displayName, 'Mock repo');
  assert.equal(workspace.worktrees[0].id, 'fixture-worktree');
  assert.equal(tabsList.tabs[0].sessionId, 'fixture-chat');
  assert.equal((await client.rpc.status(true)).runtimeId, 'mock');
  assert.deepEqual((await client.rpc.readTerminal({ terminal: 'mock-terminal' })).terminal.tail, ['mock output']);
  assert.equal((await client.rpc.sendTerminal({ terminal: 'mock-terminal', text: 'fixture' })).send.accepted, true);
  const { page: history } = await client.rpc.readChat({ sessionId: 'fixture-chat', direction: 'tail' });
  const message = client.rpc.prepareChatMessage(history.sessionId, history.fence, 'hello mock');
  assert.equal((await client.rpc.sendChat(message)).value.clientMessageId, 'mock-message');

  const received = [];
  const subscription = client.rpc.subscribeTabs(worktree, (event, error) => {
    received.push(error ?? event.type);
  });
  await until(() => received.length === 2);
  const pending = client.rpc.prepareChatMessage(history.sessionId, history.fence, 'pending');
  await assert.rejects(client.rpc.sendChat(pending), { code: 'disconnected' });
  await until(() => received.length === 4);
  assert.deepEqual(desktop.versions, [2, 2]);
  assert.deepEqual(desktop.authenticating, [firstTicket, rotated]);
  assert.deepEqual(received, ['snapshot', 'updated', 'snapshot', 'updated']);
  assert.equal(desktop.requests.filter(request => request.params?.envelope?.clientOperationId ===
    pending.envelope.clientOperationId).length, 1);
  await subscription.unsubscribe();
  assert.equal(desktop.requests.at(-1).method, 'session.tabs.unsubscribe');

  const complete = [];
  const shortStream = client.rpc.subscribeTabs(worktree, event => complete.push(event.type));
  await until(() => complete.length === 2);
  desktop.endTabs();
  await until(() => complete.length === 3);
  await shortStream.unsubscribe();
  assert.deepEqual(complete, ['snapshot', 'updated', 'end']);
  assert.equal(desktop.requests.at(-1).method, 'session.tabs.subscribe');

  // The only status probe on the reconnected socket is the session's own timer.
  await until(() => desktop.requests.some(request => request.deviceToken === rotated &&
    request.method === 'status.get' && request.params?.probe === true), 18000);
});

test('legacy 4001 fallback is allowed only before ready and token exchange errors preserve the ticket', async t => {
  const desktop = await mock(t, { legacy: true, failExchange: true });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  const profile = await client.pair(desktop.url);
  assert.equal(profile.e2eeVersion, 1);
  assert.deepEqual(desktop.versions, [2, 1]);
  assert.deepEqual(Array.from(store.secrets.values()), [firstTicket]);
  client.disconnect();
  await store.profiles.latchV2(profile.publicKeyB64);
  await assert.rejects(client.connect(profile.hostId), { kind: 'auth' });
  assert.deepEqual(desktop.versions, [2, 1, 2]);
  assert.equal(client.state, 'failed');
});

test('wrong authenticated transcript is rejected before persisting a profile or issuing RPCs', async t => {
  const desktop = await mock(t, { badTranscript: true });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  await assert.rejects(client.pair(desktop.url), /transcript confirmation mismatch/);
  assert.deepEqual(client.listHosts(), []);
  assert.equal(store.secrets.size, 0);
  assert.equal(store.pins.size, 0);
  assert.equal(desktop.requests.length, 0);
});

test('foreground probes the active host and removal disconnects it and erases both stores', async t => {
  const desktop = await mock(t);
  const hostStore = await PreferencesHostStore.open({});
  const credentials = new AssetCredentialStore();
  const client = new OrcaClientService(hostStore, credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  const host = await client.pair(desktop.url, '测试电脑');
  const [{ credentialSlot }] = hostStore.list();
  const states = [];
  const dispose = client.observeConnection(state => states.push([state, client.activeHostId]));
  assert.equal(client.activeHost.name, '测试电脑');
  assert.ok(await credentials.get(credentialSlot));
  client.onForeground();
  await until(() => desktop.requests.some(request => request.method === 'status.get' && request.params.probe));
  await client.removeHost(host.hostId);
  assert.deepEqual(states, [['connected', host.hostId], ['idle', undefined]]);
  assert.equal(client.activeHost, undefined);
  assert.equal(await credentials.get(credentialSlot), undefined);
  const restored = await PreferencesHostStore.open({});
  assert.deepEqual(restored.list(), []);
  assert.equal(restored.version(host.publicKeyB64), 2);
  await client.removeHost(host.hostId);
  dispose();
});

test('removing an inactive host leaves the active session usable and a failed removal can be retried', async t => {
  const desktop = await mock(t);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  const active = await client.pair(desktop.url);
  const spare = { ...active, hostId: 'fixture-spare-host', name: 'Spare' };
  await store.profiles.put({ profile: spare, credentialSlot: 'fixture-spare-slot' });
  await store.credentials.put('fixture-spare-slot', 'fixture-spare-credential');
  const erase = store.credentials.remove;
  store.credentials.remove = async () => { throw new Error('fixture storage failure'); };
  await assert.rejects(client.removeHost(spare.hostId), /fixture storage failure/);
  assert.equal(client.listHosts().length, 2);
  store.credentials.remove = erase;
  await client.removeHost(spare.hostId);
  assert.deepEqual(client.listHosts(), [active]);
  assert.equal(store.secrets.has('fixture-spare-slot'), false);
  assert.equal(client.activeHostId, active.hostId);
  assert.equal((await client.rpc.status()).runtimeId, 'mock');
});

test('session detail RPCs resume at the chat cursor and explicitly release chat and terminal streams', async t => {
  const desktop = await mock(t);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  await client.pair(desktop.url);
  const sessionId = 'fixture-chat';
  const terminal = 'mock-terminal';
  const { page } = await client.rpc.readChat({ sessionId, direction: 'tail' });
  const events = [];
  const chat = client.rpc.subscribeChat(sessionId, event => events.push(event), page.liveCursor);
  const shell = client.rpc.subscribeTerminal(terminal, event => events.push(event));
  await until(() => events.length === 3);
  assert.equal(events.find(event => event.type === 'batch').batch.cursor.sequence, 8);
  assert.equal(events.find(event => event.type === 'data').chunk, '\r\nfixture');
  await client.rpc.readChat({ sessionId, direction: 'before', cursor: page.liveCursor });
  await client.rpc.sendTerminal({ terminal, text: 'fixture', enter: true });
  await client.rpc.sendTerminal({ terminal, interrupt: true });
  assert.deepEqual(desktop.requests.filter(request => request.method === 'terminal.send').map(request => request.params),
    [{ terminal, text: 'fixture', enter: true }, { terminal, interrupt: true }]);
  await chat.unsubscribe();
  await shell.unsubscribe();
  assert.deepEqual(desktop.requests.slice(-2).map(request => request.method),
    ['agentSession.unsubscribe', 'terminal.unsubscribe']);
});

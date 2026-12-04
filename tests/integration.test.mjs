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
      async remove(slot) { secrets.delete(slot); },
      async removeRelay() {}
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
  const uploads = new Map();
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
          if (options.handshakeTimeout) return socket.close(4002, 'E2EE handshake timeout');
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
          if (options.closeDuringAuth) return socket.close(4001, 'Unauthorized');
          if (options.authError) {
            send({ type: 'e2ee_error', error: { code: options.authError } });
            return socket.close(4001, 'Unauthorized');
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
        const runtimeId = options.runtimeId ?? 'mock';
        const ok = (result, streaming) => send({ id: request.id, ok: true, result, streaming, _meta: { runtimeId } });
        const fail = code => send({ id: request.id, ok: false, error: { code, message: 'Fixture refusal' } });
        switch (request.method) {
          case 'status.get':
            ok(params.probe ? { runtimeId, graphStatus: {} } : {
              runtimeId, machineName: 'Mock desktop', capabilities: ['pairing.ticket-exchange.v1']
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
            if (options.failRepos) return fail('repo_unavailable');
            if (options.deferRepos) {
              options.finishRepos = () => ok({ repos: [{ id: 'fixture-repo', path: '/fixture/repo', displayName: 'Mock repo' }] });
              return;
            }
            send({ _keepalive: true });
            if (channel.sealBinary) socket.send(channel.sealBinary([0, 255, 42]));
            return ok({ repos: [{ id: options.repoId ?? 'fixture-repo', path: '/fixture/repo', displayName: 'Mock repo' }] });
          case 'worktree.list':
            assert.ok(params.repo === undefined || params.repo === 'id:fixture-repo');
            if (options.failWorktrees) return fail('fixture_unavailable');
            return ok({
              worktrees: options.worktrees ?? [{ id: 'fixture-worktree' }],
              totalCount: options.worktrees?.length ?? 1, truncated: false
            });
          case 'bots.list':
            return ok({ botsEnabled: true, bots: [{ id: 'fixture-bot', name: 'Fixture bot' }] });
          case 'bots.chats':
            assert.equal(params.botId, 'fixture-bot');
            return ok({ chats: [{ id: 'fixture-chat', title: 'Fixture bot chat', home: true }] });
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
          case 'agentSession.options':
            assert.equal(params.sessionId, 'fixture-chat');
            return ok({
              models: [{ id: 'fixture-model', label: 'Fixture model' }],
              current: { model: 'fixture-model', permissionMode: 'ask' }, acceptsImages: true
            });
          case 'agentSession.setOption': {
            assert.match(params.envelope.clientOperationId, /^\d{13}-[0-9a-f]{32}$/);
            assert.equal(params.envelope.expectedRuntimeFence, 12);
            const expected = JSON.stringify({
              fields: { key: params.key, value: params.value }, method: request.method, sessionId: params.envelope.sessionId
            });
            assert.equal(params.envelope.payloadFingerprint, createHash('sha256').update(expected).digest('hex'));
            return ok({ ok: true, value: { key: params.key, value: params.value }, fence: 12 });
          }
          case 'agentSessionAttachment.uploadStart': {
            assert.equal(params.sessionId, 'fixture-chat');
            const uploadId = 'upload-' + request.id;
            uploads.set(uploadId, { ...params, received: 0 });
            return ok({ uploadId });
          }
          case 'agentSessionAttachment.uploadAppend': {
            const upload = uploads.get(params.uploadId);
            assert.equal(params.offset, upload.received);
            const chunk = Buffer.from(params.contentBase64, 'base64');
            assert.ok(chunk.length <= 384 * 1024 && chunk.every(byte => byte === 0x61));
            upload.received += chunk.length;
            return ok({ receivedBytes: upload.received });
          }
          case 'agentSessionAttachment.uploadCommit': {
            const upload = uploads.get(params.uploadId);
            assert.equal(upload.received, upload.byteLength);
            uploads.delete(params.uploadId);
            return ok({ name: upload.name, byteLength: upload.byteLength, path: '/fixture/' + upload.name });
          }
          case 'agentSessionAttachment.uploadAbort':
            assert.ok(uploads.delete(params.uploadId));
            return ok({ ok: true });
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
            assert.match(params.envelope.clientOperationId, /^\d{13}-[0-9a-f]{32}$/);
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
            ok({ ok: true, value: { clientMessageId: 'mock-message' } });
            if (options.publishSentChat) {
              send({
                id: subscriptions.get('chat'), ok: true, streaming: true, result: {
                  type: 'batch', fence: 12, batch: {
                    cursor: { epoch: 'fixture-journal', sequence: 9 },
                    items: [{ itemId: 'sent-message', sequence: 9, revision: 1, body: params.body }],
                    removedItemIds: []
                  }
                }
              });
            }
            return;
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

test('workspace catalog is available while refreshing and keeps its last snapshot after a failed read', async t => {
  const options = {};
  const desktop = await mock(t, options);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  await client.pair(desktop.url);
  const repo = 'id:fixture-repo';
  const firstRead = client.rpc.readWorktrees(repo);
  assert.equal(client.rpc.readWorktrees(repo), firstRead);
  const first = await firstRead;
  assert.equal(client.rpc.cachedWorktrees(repo), first);
  assert.equal(client.rpc.cachedWorktrees(), undefined);
  assert.equal(desktop.requests.filter(request => request.method === 'worktree.list').length, 1);

  options.worktrees = [{ id: 'fixture-new-worktree' }];
  const refresh = client.rpc.readWorktrees(repo);
  assert.equal(client.rpc.cachedWorktrees(repo), first);
  const latest = await refresh;
  assert.equal(latest.worktrees[0].id, 'fixture-new-worktree');
  assert.equal(client.rpc.cachedWorktrees(repo), latest);

  options.failWorktrees = true;
  await assert.rejects(client.rpc.readWorktrees(repo), { code: 'fixture_unavailable' });
  assert.equal(client.rpc.cachedWorktrees(repo), latest);
});

test('worktree list arrives while the encrypted repo request is pending and survives a repo failure', async t => {
  const options = { deferRepos: true };
  const desktop = await mock(t, options);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  await client.pair(desktop.url);
  const initialEpoch = client.getHostSnapshot(client.activeHostId).connectionEpoch;
  assert.ok(initialEpoch > 0);
  const repos = client.rpc.readRepos();
  const worktrees = await client.rpc.readWorktrees();
  assert.equal(worktrees.worktrees[0].id, 'fixture-worktree');
  assert.equal(client.rpc.cachedWorktrees(), worktrees);
  assert.equal(client.rpc.cachedRepos(), undefined);
  await until(() => !!options.finishRepos);
  options.finishRepos();
  assert.equal((await repos).repos[0].displayName, 'Mock repo');

  options.failRepos = true;
  await assert.rejects(client.rpc.readRepos(), { code: 'repo_unavailable' });
  assert.equal(client.rpc.cachedRepos().repos.length, 1);
  assert.equal(client.rpc.cachedWorktrees(), worktrees);
  assert.equal((await client.rpc.readWorktrees()).worktrees.length, 1);
  const host = client.activeHostId;
  client.disconnectHost(host);
  await client.connect(host);
  assert.ok(client.getHostSnapshot(host).connectionEpoch > initialEpoch);
});

test('local Bots conversations open by session id without a workspace tab', async t => {
  const desktop = await mock(t);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  await client.pair(desktop.url);
  const listing = await client.rpc.listBots();
  assert.equal(listing.botsEnabled, true);
  const threads = await client.rpc.listBotConversations(listing.bots[0].id);
  const history = await client.rpc.readChat({ sessionId: threads.chats[0].id, direction: 'tail' });
  assert.equal(history.page.sessionId, threads.chats[0].id);
  assert.ok(!desktop.requests.some(request => request.method.startsWith('session.tabs.')));
});

test('chat composer uses scoped options and uploads ordered attachment chunks before sending', async t => {
  const desktop = await mock(t);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnect());
  await client.pair(desktop.url);
  const sessionId = 'fixture-chat';
  const catalog = await client.rpc.readChatOptions(sessionId);
  assert.equal(catalog.acceptsImages, true);
  assert.equal((await client.rpc.setChatOption(sessionId, 12, 'model', catalog.models[0].id)).ok, true);
  assert.equal((await client.rpc.setChatOption(sessionId, 12, 'permissionMode', 'ask')).ok, true);

  const progress = [];
  const image = await client.rpc.uploadChatAttachment(sessionId, 'fixture.png', 400000,
    async length => new Uint8Array(length).fill(0x61), () => true,
    (received, total) => progress.push([received, total]));
  assert.deepEqual(progress, [[384 * 1024, 400000], [400000, 400000]]);
  const chunks = desktop.requests.filter(request => request.method === 'agentSessionAttachment.uploadAppend');
  assert.deepEqual(chunks.map(request => request.params.offset), [0, 384 * 1024]);
  const message = client.rpc.prepareChatMessage(sessionId, 12, '附件测试', [image.path], ['/fixture/setup notes.txt']);
  assert.deepEqual(message.body.blocks, [
    { text: '附件测试\n@"/fixture/setup notes.txt"', type: 'text' },
    { path: '/fixture/fixture.png', type: 'image-ref' }
  ]);
  assert.equal((await client.rpc.sendChat(message)).ok, true);

  await assert.rejects(client.rpc.uploadChatAttachment(sessionId, 'unreadable.txt', 15, async () => {
    throw new Error('fixture read failure');
  }, () => true), /fixture read failure/);
  assert.equal(desktop.requests.at(-1).method, 'agentSessionAttachment.uploadAbort');

  const requestStart = desktop.requests.length;
  let active = true;
  await assert.rejects(client.rpc.uploadChatAttachment(sessionId, 'removed.txt', 15, async length => {
    active = false;
    return new Uint8Array(length);
  }, () => active), /Attachment upload canceled/);
  assert.deepEqual(desktop.requests.slice(requestStart).map(request => request.method), [
    'agentSessionAttachment.uploadStart', 'agentSessionAttachment.uploadAbort'
  ]);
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
  await assert.rejects(client.connect(profile.hostId), { kind: 'downgrade' });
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

test('only an encrypted credential rejection identifies a refused ticket', async t => {
  for (const [options, kind] of [
    [{ authError: 'unauthorized' }, 'auth'],
    [{ authError: 'bad_auth' }, 'protocol'],
    [{ authError: 'registry_unavailable' }, 'desktop_storage'],
    [{ closeDuringAuth: true }, 'auth_unconfirmed']
  ]) {
    const desktop = await mock(t, options);
    const store = stores();
    const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
      endpoint => new LanWebSocketTransport(endpoint));
    await assert.rejects(client.pair(desktop.url), { kind });
    assert.deepEqual(desktop.versions, [2]);
    assert.deepEqual(client.listHosts(), []);
    assert.equal(store.secrets.size, 0);
  }
});

test('failure to open a WebSocket is distinct from a desktop handshake timeout', async t => {
  const desktop = await mock(t, { handshakeTimeout: true });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  await assert.rejects(client.pair(desktop.url), { code: 'handshake_timeout' });

  const inactive = new WebSocketServer({ host: 'localhost', port: 0 });
  await once(inactive, 'listening');
  const endpoint = 'ws://localhost:' + inactive.address().port;
  await new Promise(resolve => inactive.close(resolve));
  const code = Buffer.from(JSON.stringify({ ...desktop.offer, endpoint })).toString('base64url');
  await assert.rejects(client.pair(code), { code: 'connect' });
});

test('local key generation and writes are reported separately and failed pairing leaves no profile', async t => {
  const desktop = await mock(t);
  const store = stores();
  const connect = endpoint => new LanWebSocketTransport(endpoint);
  const random = new SystemRandom();
  const unavailableRandom = { bytes: size => {
    if (size === 32) throw new Error('fixture secure random failure');
    return random.bytes(size);
  } };
  const cryptoClient = new OrcaClientService(store.profiles, store.credentials, unavailableRandom, connect);
  await assert.rejects(cryptoClient.pair(desktop.url), { kind: 'crypto' });
  assert.deepEqual(desktop.versions, []);

  const client = new OrcaClientService(store.profiles, store.credentials, random, connect);
  const latchV2 = store.profiles.latchV2;
  store.profiles.latchV2 = async () => { throw new Error('fixture disk write failure'); };
  await assert.rejects(client.pair(desktop.url), { kind: 'storage' });
  assert.equal(desktop.requests.length, 0);

  store.profiles.latchV2 = latchV2;
  store.profiles.put = async () => { throw new Error('fixture catalog write failure'); };
  await assert.rejects(client.pair(desktop.url), { message: 'Could not save the paired host' });
  assert.deepEqual(client.listHosts(), []);
  assert.equal(store.secrets.size, 0);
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

test('pairing and connecting two desktops keeps both online with independent RPCs', async t => {
  const [desktopA, desktopB] = await Promise.all([
    mock(t, { runtimeId: 'host-a', repoId: 'repo-a' }), mock(t, { runtimeId: 'host-b', repoId: 'repo-b' })
  ]);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  const a = await client.pair(desktopA.url);
  const pairedRpcA = client.rpc;
  const b = await client.pair(desktopB.url);
  assert.equal(client.activeHostId, b.hostId);
  assert.equal(client.rpcFor(a.hostId), pairedRpcA);
  assert.equal(client.getHostSnapshot(a.hostId).state, 'connected');
  assert.deepEqual(desktopA.versions, [2]);
  client.disconnectAll();

  const states = [];
  const stop = client.observeHosts(() => states.push(client.listHostSnapshots().map(host => host.state)));
  t.after(stop);
  const [rpcA, rpcB, repeatedB] = await Promise.all([
    client.connect(a.hostId), client.connect(b.hostId), client.connect(b.hostId)
  ]);
  assert.ok(states.some(([first, second]) => first === 'connecting' && second === 'connecting'));
  assert.deepEqual(states.at(-1), ['connected', 'connected']);
  assert.equal(rpcB, repeatedB);
  assert.deepEqual(desktopB.versions, [2, 2]);

  client.selectHost(a.hostId);
  assert.equal(client.rpc, rpcA);
  assert.equal(await client.connect(b.hostId), rpcB);
  assert.deepEqual(desktopA.versions, [2, 2]);
  assert.deepEqual(desktopB.versions, [2, 2]);
  assert.equal(client.activeHostId, b.hostId);
  const [statusA, statusB, reposA, reposB] = await Promise.all([
    rpcA.status(), rpcB.status(), rpcA.listRepos(), rpcB.listRepos()
  ]);
  assert.deepEqual([statusA.runtimeId, statusB.runtimeId, reposA.repos[0].id, reposB.repos[0].id],
    ['host-a', 'host-b', 'repo-a', 'repo-b']);

  client.onForeground();
  const probed = desktop => desktop.requests.some(request => request.method === 'status.get' && request.params.probe);
  await until(() => probed(desktopA) && probed(desktopB));
});

test('background connection attempts isolate a failed host and keep selection unchanged', async t => {
  const optionsB = {};
  const [desktopA, desktopB] = await Promise.all([mock(t), mock(t, optionsB)]);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  const a = await client.pair(desktopA.url);
  const b = await client.pair(desktopB.url);
  client.disconnectAll();
  client.selectHost(a.hostId);
  optionsB.authError = 'unauthorized';

  await client.connectSavedHosts();
  assert.equal(client.activeHostId, a.hostId);
  assert.equal(client.getHostSnapshot(a.hostId).state, 'connected');
  assert.equal(client.getHostSnapshot(a.hostId).lastError, undefined);
  assert.equal(client.getHostSnapshot(b.hostId).state, 'failed');
  assert.equal(client.getHostSnapshot(b.hostId).lastError.kind, 'auth');
  assert.equal((await client.rpc.status()).runtimeId, 'mock');
});

test('disconnecting a pending host prevents a late credential read from reopening it', async t => {
  const [desktopA, desktopB] = await Promise.all([mock(t), mock(t)]);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  const a = await client.pair(desktopA.url);
  const b = await client.pair(desktopB.url);
  client.disconnectHost(b.hostId);
  const { credentialSlot } = store.profiles.list().find(host => host.profile.hostId === b.hostId);
  const read = store.credentials.get;
  const reading = Promise.withResolvers();
  const unblock = Promise.withResolvers();
  store.credentials.get = async slot => {
    if (slot === credentialSlot) {
      reading.resolve();
      await unblock.promise;
    }
    return read(slot);
  };
  const pending = client.connect(b.hostId);
  await reading.promise;
  client.disconnectHost(b.hostId);
  assert.equal(client.getHostSnapshot(b.hostId).state, 'idle');
  assert.equal((await client.rpcFor(a.hostId).status()).runtimeId, 'mock');
  unblock.resolve();
  await assert.rejects(pending, { code: 'disconnected' });
  assert.deepEqual(desktopB.versions, [2]);
  assert.equal(client.getHostSnapshot(b.hostId).state, 'idle');
  await client.connect(b.hostId);
  assert.equal(client.getHostSnapshot(b.hostId).state, 'connected');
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
  const desktop = await mock(t, { publishSentChat: true });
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
  const draft = client.rpc.prepareChatMessage(sessionId, page.fence, '手机发出的测试消息');
  assert.equal((await client.rpc.sendChat(draft)).ok, true);
  await until(() => events.some(event => event.batch?.items[0]?.body.blocks[0].text === '手机发出的测试消息'));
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

import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import nacl from 'tweetnacl';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { ClientHandshake } from '../entry/src/main/ets/crypto/ClientHandshake.ets';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { AssetCredentialStore, PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { RelayWebSocketTransport } from '../entry/src/main/ets/transport/relay/RelayWebSocketTransport.ets';
import { relayCloseError, relayRetryDelay, updatedRoute } from '../entry/src/main/ets/transport/relay/RelayProtocol.ets';
import { desktopSession } from './desktop-wire.mjs';
import { relayNetwork } from './platform/websocket.mjs';

const relayHostId = 'AbCdEf0123_-xyZ9';
const initialCell = 'https://cell-a.example.test';
const nextCell = 'https://cell-b.example.test';
const directorUrl = 'https://director.example.test';
const inviteToken = Buffer.alloc(32, 1).toString('base64url');
const deviceToken = 'synthetic-desktop-ticket';
const hash = token => createHash('sha256').update(token, 'utf8').digest('base64url');
const days = 86400000;
const wire = route => JSON.stringify({
  type: 'relay-moved', v: 1, cellUrl: route.cellUrl, assignmentEpoch: route.assignmentEpoch
});
const route = {
  v: 1, directorUrl, cellUrl: initialCell, assignmentEpoch: 1, relayHostId, e2eeFraming: 2
};

async function fixture(t, options = {}) {
  const keys = nacl.box.keyPair();
  const publicKeyB64 = Buffer.from(keys.publicKey).toString('base64');
  const random = new SystemRandom();
  const credentials = new AssetCredentialStore();
  const catalog = await PreferencesHostStore.open({});
  const state = {
    lan: options.lan ?? false, lanDials: 0, helloCount: 0, events: [], dials: [], installCalls: [],
    endpoint: route, receipts: new Map(), current: undefined, grace: undefined, consumed: false,
    lostInstallReply: false, confirmations: 0, dropLan: undefined, resolveCalls: 0
  };
  const expiry = () => Date.now() + 30 * days;
  const offer = {
    v: 2, endpoint: 'ws://desktop.example.test:6768', deviceToken, publicKeyB64,
    relay: { ...route, inviteToken, inviteExpiresAt: Date.now() + 60000 }
  };
  const pairingCode = Buffer.from(JSON.stringify(offer)).toString('base64url');

  function makeDesktop(peer, mode, lease) {
    let channel;
    let authenticated = false;
    return frame => {
      if (!channel) {
        const hello = JSON.parse(frame);
        assert.equal(hello.type, 'e2ee_hello');
        state.helloCount++;
        channel = desktopSession(hello, keys, mode === 'lan' ? undefined : relayHostId);
        peer.send(JSON.stringify(channel.ready));
        return;
      }
      const request = JSON.parse(channel.open(frame));
      assert.equal(request.deviceToken, deviceToken);
      if (!authenticated) {
        assert.equal(request.type, 'e2ee_auth');
        assert.equal(request.transcriptHashB64, channel.authenticated.transcriptHashB64);
        authenticated = true;
        peer.send(channel.seal(channel.authenticated));
        return;
      }
      const respond = result => peer.send(channel.seal({ id: request.id, ok: true, result }));
      state.events.push([mode, request.method]);
      switch (request.method) {
        case 'status.get':
          respond({ runtimeId: 'fixture', machineName: '测试电脑' });
          break;
        case 'runtime.clientCapabilities.update':
          respond({});
          break;
        case 'pairing.provisionRelay': {
          assert.notEqual(mode, 'resume');
          const { reqId, newResumeTokenHash, expectedCurrentHash } = request.params;
          const stored = catalog.list().find(row => row.profile.publicKeyB64 === publicKeyB64);
          void credentials.getRelay(stored.credentialSlot).then(raw => {
            const journal = JSON.parse(raw);
            assert.equal(journal.pending.reqId, reqId);
            assert.equal(hash(journal.pending.token), newResumeTokenHash);
            assert.equal(expectedCurrentHash, state.current?.hash);
            if (!state.current) assert.equal(journal.invite.token, inviteToken);
            state.installCalls.push(request.params);
            state.grace = state.current ? { ...state.current, expiresAt: Date.now() + days } : undefined;
            state.current = { hash: newResumeTokenHash, version: (state.current?.version ?? 0) + 1, expiresAt: expiry() };
            state.consumed = true;
            const receipt = {
              v: 1, reqId, currentVersion: state.current.version, resumeExpiresAt: state.current.expiresAt,
              authorizationMode: mode === 'lan' ? 'authenticated-direct' : 'relay-basis',
              graceExpiresAt: state.grace?.expiresAt
            };
            state.receipts.set(reqId, receipt);
            if (options.loseInstallReply && !state.lostInstallReply) {
              state.lostInstallReply = true;
              peer.close(4408, 'fixture interrupted install');
            } else {
              respond(receipt);
            }
          });
          break;
        }
        case 'pairing.getEndpoints': {
          const { installReqId, resumeConfirmReqId } = request.params;
          const receipt = state.receipts.get(installReqId);
          const result = { v: 1, relay: state.endpoint };
          if (installReqId) {
            result.installStatus = receipt && !options.uncommitted
              ? { v: 1, reqId: installReqId, state: 'committed', result: receipt }
              : { v: 1, reqId: installReqId, state: 'not-found' };
          }
          if (resumeConfirmReqId) {
            assert.equal(mode, 'resume');
            state.confirmations++;
            if (lease === state.current) {
              state.current.expiresAt += 1000;
            }
            result.resumeConfirmation = {
              v: 1, reqId: resumeConfirmReqId, currentVersion: state.current.version,
              acceptedAs: lease === state.current ? 'current' : 'grace',
              renewed: lease === state.current, resumeExpiresAt: state.current.expiresAt,
              graceExpiresAt: state.grace?.expiresAt
            };
          }
          respond(result);
          break;
        }
        default:
          assert.fail('Unexpected RPC ' + request.method);
      }
    };
  }

  relayNetwork.dial = (endpoint, options, peer) => {
    const address = new URL(endpoint);
    const origin = 'https://' + address.host;
    const token = options.header.Authorization.slice('Bearer '.length);
    assert.equal(address.pathname, '/v1/connect/' + relayHostId);
    assert.equal(options.proxy, undefined);
    const header = options.header['x-orca-e2ee-hello'];
    state.dials.push({ origin, token, header });
    let receive;
    return {
      receive(frame) {
        if (receive) {
          receive(frame);
          return;
        }
        assert.deepEqual(JSON.parse(frame), { type: 'relay-auth', v: 1, mode: 'connect', credential: token });
        if (origin !== state.endpoint.cellUrl) {
          if (origin !== directorUrl && state.wrongCell) {
            peer.close(4409, 'wrong cell');
          } else {
            peer.send(wire(state.endpoint));
          }
          return;
        }
        if (state.refusal) {
          peer.send(JSON.stringify({ type: 'relay-hello', ok: false, code: state.refusal }));
          peer.close(state.refusal, 'fixture refused');
          return;
        }
        const invite = token === inviteToken && !state.consumed;
        const lease = [state.current, state.grace].find(lease => lease?.hash === hash(token));
        if (!invite && !lease) {
          peer.close(4401, 'bad credential');
          return;
        }
        const hello = { type: 'relay-hello', ok: true, credentialKind: invite ? 'invite' : 'resume',
          leaseExpiresAt: Date.now() + 10000 };
        if (lease) {
          hello.acceptedCredentialVersion = lease.version;
          hello.acceptedAs = lease === state.current ? 'current' : 'grace';
          hello.resumeExpiresAt = state.current.expiresAt;
          hello.graceExpiresAt = state.grace?.expiresAt;
        }
        if (header) assert.match(header, /^[A-Za-z0-9_-]+$/);
        receive = makeDesktop(peer, hello.credentialKind, lease);
        if (state.forwardHello) hello.e2eeHelloForwarded = true;
        peer.send(JSON.stringify(hello));
        if (hello.e2eeHelloForwarded) receive(Buffer.from(header, 'base64url').toString('utf8'));
      }
    };
  };
  relayNetwork.resolve = (endpoint, options) => {
    state.resolveCalls++;
    assert.equal(endpoint, directorUrl + '/v1/resolve');
    assert.equal(options.method, 'POST');
    assert.equal(options.maxRedirects, 0);
    assert.deepEqual(JSON.parse(options.extraData), {
      v: 1, relayHostId, resumeToken: state.dials.at(-1).token
    });
    return {
      responseCode: 200, header: {}, result: JSON.stringify({
        v: 1, cellUrl: state.endpoint.cellUrl, assignmentEpoch: state.endpoint.assignmentEpoch, leaseExpiresAt: expiry()
      })
    };
  };

  const clients = [];
  function client(store = catalog) {
    const result = new OrcaClientService(store, credentials, random, () => {
      state.lanDials++;
      let desktop;
      return {
        type: 'lan',
        async connect(listener) {
          if (!state.lan) throw new Error('LAN unavailable');
          state.dropLan = () => listener.onClose(1006, '');
          desktop = makeDesktop({
            send: frame => queueMicrotask(() => listener.onFrame(frame)),
            close: code => queueMicrotask(() => listener.onClose(code, ''))
          }, 'lan');
        },
        async send(frame) { desktop(frame); },
        async close() {}
      };
    });
    clients.push(result);
    return result;
  }

  t.after(async () => {
    for (const client of clients) client.disconnect();
    for (const stored of catalog.list()) {
      if (stored.profile.publicKeyB64 === publicKeyB64) {
        await credentials.remove(stored.credentialSlot);
        await credentials.removeRelay(stored.credentialSlot);
        await catalog.remove(stored.profile.hostId);
      }
    }
    delete relayNetwork.dial;
    delete relayNetwork.resolve;
  });
  const row = () => catalog.list().find(row => row.profile.publicKeyB64 === publicKeyB64);
  return { client, state, credentials, pairingCode, row, publicKeyB64 };
}

test('LAN failure pairs through Relay with forwarded v2 hello, installs durably, and resumes after reopening', async t => {
  const mock = await fixture(t);
  mock.state.forwardHello = true;
  const first = mock.client();
  const paired = await first.pair(mock.pairingCode);
  assert.equal(first.activeTransport, 'relay');
  assert.equal(mock.state.lanDials, 1);
  assert.equal(mock.state.helloCount, 1);
  assert.deepEqual(mock.state.events.map(([, method]) => method), [
    'status.get', 'runtime.clientCapabilities.update', 'pairing.provisionRelay', 'pairing.getEndpoints'
  ]);
  const slot = mock.row().credentialSlot;
  const record = JSON.parse(await mock.credentials.getRelay(slot));
  assert.deepEqual(Object.keys(record).sort(), ['current', 'v']);
  assert.equal(record.current.version, 1);
  assert.equal(hash(record.current.token), mock.state.current.hash);
  assert.ok(!JSON.stringify(mock.row()).includes(record.current.token));

  first.disconnect();
  const second = mock.client(await PreferencesHostStore.open({}));
  await second.connect(paired.hostId);
  assert.equal(second.activeTransport, 'relay');
  assert.equal(mock.state.dials.at(-1).token, record.current.token);
  assert.equal(mock.state.confirmations, 1);
  assert.equal(JSON.parse(await mock.credentials.getRelay(slot)).current.expiresAt, record.current.expiresAt + 1000);

  await second.removeHost(paired.hostId);
  assert.equal(await mock.credentials.get(slot), undefined);
  assert.equal(await mock.credentials.getRelay(slot), undefined);
  assert.equal(second.listHosts().some(host => host.hostId === paired.hostId), false);
});

test('LAN-first pairing installs Relay, manual preferences switch, and LAN loss triggers automatic fallback', async t => {
  const mock = await fixture(t, { lan: true });
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  assert.equal(client.activeTransport, 'lan');
  assert.equal(mock.state.dials.length, 0);
  assert.equal(client.getTransportPreference(host.hostId), 'auto');

  await client.setTransportPreference(host.hostId, 'relay');
  assert.equal(client.activeTransport, 'relay');
  assert.equal(mock.state.lanDials, 1);
  await client.setTransportPreference(host.hostId, 'lan');
  assert.equal(client.activeTransport, 'lan');
  assert.equal(mock.state.dials.length, 1);
  await client.setTransportPreference(host.hostId, 'auto');
  assert.equal(client.activeTransport, 'lan');
  mock.state.lan = false;
  mock.state.dropLan();
  for (let i = 0; client.activeTransport !== 'relay' && i < 100; i++) await delay(20);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(mock.state.dials.length, 2);
});

test('lost install reply recovers the same pending credential via resume and removes the consumed invitation', async t => {
  const mock = await fixture(t, { loseInstallReply: true });
  const first = mock.client();
  await assert.rejects(first.pair(mock.pairingCode), { code: 'disconnected' });
  const { profile, credentialSlot } = mock.row();
  const staged = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(staged.invite.token, inviteToken);
  assert.equal(staged.pending.reqId, mock.state.installCalls[0].reqId);
  first.disconnect();
  const second = mock.client(await PreferencesHostStore.open({}));
  await second.connect(profile.hostId);
  assert.equal(mock.state.dials.at(-1).token, staged.pending.token);
  assert.equal(mock.state.installCalls.length, 1);
  assert.equal(mock.state.confirmations, 1);
  const installed = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(installed.current.token, staged.pending.token);
  assert.equal(installed.pending, undefined);
  assert.equal(installed.invite, undefined);
});

test('install without a matching committed receipt keeps the pending token for recovery and deletion clears it', async t => {
  const mock = await fixture(t, { uncommitted: true });
  const client = mock.client();
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'install' });
  const { profile, credentialSlot } = mock.row();
  const staged = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.ok(staged.invite && staged.pending);
  assert.equal(staged.current, undefined);
  await client.removeHost(profile.hostId);
  assert.equal(await mock.credentials.getRelay(credentialSlot), undefined);
  assert.equal(await mock.credentials.get(credentialSlot), undefined);
});

test('LAN rotation sends expected current hash, retains grace, and resumes with grace when current is refused', async t => {
  const mock = await fixture(t, { lan: true });
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  const slot = mock.row().credentialSlot;
  const original = JSON.parse(await mock.credentials.getRelay(slot));
  original.current.expiresAt = Date.now() + days;
  await mock.credentials.putRelay(slot, JSON.stringify(original));
  await client.connect(host.hostId);
  assert.equal(mock.state.installCalls[1].expectedCurrentHash, hash(original.current.token));
  const rotated = JSON.parse(await mock.credentials.getRelay(slot));
  assert.equal(rotated.current.version, 2);
  assert.equal(rotated.grace.token, original.current.token);
  // Simulate refusal by the cell while retaining the current generation named in its authenticated confirmation.
  mock.state.current.hash = hash('another fixture');
  await client.setTransportPreference(host.hostId, 'relay');
  assert.equal(client.activeTransport, 'relay');
  assert.deepEqual(mock.state.dials.slice(-2).map(dial => dial.token), [rotated.current.token, rotated.grace.token]);
  await client.removeHost(host.hostId);
  assert.equal(await mock.credentials.getRelay(slot), undefined);
});

test('adopts a newer relay-moved assignment, then persists a resume Director assignment before dialing', async t => {
  const mock = await fixture(t);
  mock.state.endpoint = { ...route, cellUrl: nextCell, assignmentEpoch: 2 };
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  assert.deepEqual(mock.state.dials.map(dial => dial.origin), [initialCell, nextCell]);
  assert.equal(host.relay.assignmentEpoch, 2);
  client.disconnect();
  mock.state.endpoint = { ...route, assignmentEpoch: 3 };
  mock.state.wrongCell = true;
  const reloaded = mock.client(await PreferencesHostStore.open({}));
  await reloaded.connect(host.hostId);
  assert.equal(mock.state.resolveCalls, 1);
  assert.deepEqual(mock.state.dials.slice(-2).map(dial => dial.origin), [nextCell, initialCell]);
  assert.equal((await PreferencesHostStore.open({})).list()
    .find(row => row.profile.hostId === host.hostId).profile.relay.assignmentEpoch, 3);
});

test('looks up a wrong-cell invitation through the Director using first-frame authentication', async t => {
  const mock = await fixture(t);
  mock.state.endpoint = { ...route, cellUrl: nextCell, assignmentEpoch: 2 };
  mock.state.wrongCell = true;
  const host = await mock.client().pair(mock.pairingCode);
  assert.deepEqual(mock.state.dials.map(dial => dial.origin), [initialCell, directorUrl, nextCell]);
  assert.equal(mock.state.dials[1].header, undefined);
  assert.equal(host.relay.cellUrl, nextCell);
});

test('rejects older and unsafe routes, distinguishes close codes, and bounds jittered backoff', async t => {
  for (const cellUrl of ['http://cell.example.test', 'https://cell.example.test/path', 'https://user@cell.example.test']) {
    assert.throws(() => updatedRoute(route, { ...route, cellUrl, assignmentEpoch: 2 }), { kind: 'route' });
  }
  assert.throws(() => updatedRoute(route, { ...route, cellUrl: nextCell }), { kind: 'route' });

  const mock = await fixture(t);
  const credential = { kind: 'invite', token: inviteToken, expiresAt: Date.now() + 10000 };
  for (const [code, kind] of [[4401, 'invite_expired'], [4404, 'offline'], [4429, 'rate_limit']]) {
    mock.state.refusal = code;
    const transport = new RelayWebSocketTransport(route, credential, async () => assert.fail('Unexpected move'));
    await assert.rejects(transport.connect({ onFrame() {}, onClose() {} }, '{}'), { kind });
    await transport.close();
  }
  assert.equal(relayRetryDelay(undefined, 99, 0.5), 15000);
  assert.equal(relayRetryDelay(relayCloseError(4404, 'resume'), 99, 0.5), 45000);
  assert.equal(relayRetryDelay(relayCloseError(4429, 'resume'), 99, 0.5), 90000);
  assert.equal(relayRetryDelay(relayCloseError(4404, 'resume', 'attach-timeout'), 0, 0.5), 1500);
});

test('Relay handshake refuses legacy and validates both parts of the context against the pinned conversation', () => {
  const keys = nacl.box.keyPair();
  const pinned = Buffer.from(keys.publicKey).toString('base64');
  const latch = { version: () => 1, async latchV2() {} };
  const random = new SystemRandom();
  assert.throws(() => new ClientHandshake(pinned, 1, latch, random, relayHostId), { kind: 'downgrade' });
  const hello = new ClientHandshake(pinned, 2, latch, random, relayHostId);
  const mock = desktopSession(JSON.parse(hello.helloText()), keys, relayHostId);
  assert.throws(() => hello.acceptReady('{"type":"e2ee_ready"}', deviceToken), { kind: 'downgrade' });
  for (const context of [
    { ...mock.ready.context, relayHostId: 'XbCdEf0123_-xyZ9' },
    { ...mock.ready.context, transport: 'direct' }
  ]) {
    assert.throws(() => hello.acceptReady(JSON.stringify({ ...mock.ready, context }), deviceToken), { kind: 'protocol' });
  }
  const auth = JSON.parse(mock.open(hello.acceptReady(JSON.stringify(mock.ready), deviceToken)));
  assert.equal(auth.transcriptHashB64, mock.authenticated.transcriptHashB64);
  hello.destroy();
});

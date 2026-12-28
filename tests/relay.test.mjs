import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { setImmediate as flush, setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import nacl from 'tweetnacl';
import { pairingScope } from '../entry/src/main/ets/storage/EncryptedSnapshotCache.ets';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { ClientHandshake } from '../entry/src/main/ets/crypto/ClientHandshake.ets';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import {
  DiagnosticChannel, DiagnosticCode, DiagnosticPreference, DiagnosticStage, DiagnosticStatus, setDiagnosticsRecording
} from '../entry/src/main/ets/session/ConnectionDiagnostics.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { RecoveryTrigger } from '../entry/src/main/ets/session/RecoveryMetrics.ets';
import { RelaySession } from '../entry/src/main/ets/session/RelaySession.ets';
import { DefaultNetworkMonitor } from '../entry/src/main/ets/transport/DefaultNetworkMonitor.ets';
import { pairingAttemptId } from '../entry/src/main/ets/session/PairingRecovery.ets';
import { AssetCredentialStore, PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { resolveRelayResume } from '../entry/src/main/ets/transport/relay/RelayDirector.ets';
import { RelayWebSocketTransport } from '../entry/src/main/ets/transport/relay/RelayWebSocketTransport.ets';
import { relayCloseError, relayRetryDelay, updatedRoute } from '../entry/src/main/ets/transport/relay/RelayProtocol.ets';
import { connectionLabel, friendlyError } from '../entry/src/main/ets/ui/models/Presentation.ets';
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
  const catalog = options.catalog ?? await PreferencesHostStore.open({});
  const state = {
    lan: options.lan ?? false, lanDials: 0, helloCount: 0, events: [], dials: [], installCalls: [],
    endpoint: route, receipts: new Map(), current: undefined, grace: undefined, consumed: false,
    lostInstallReply: false, confirmations: 0, dropLan: undefined, resolveCalls: 0, probes: []
  };
  const expiry = () => Date.now() + 30 * days;
  const offer = {
    v: 2, endpoint: options.endpoint ?? 'ws://desktop.example.test:6768', deviceToken, publicKeyB64,
    relay: { ...route, inviteToken, inviteExpiresAt: Date.now() + 60000 }
  };
  const pairingCode = Buffer.from(JSON.stringify(offer)).toString('base64url');
  const attemptId = pairingAttemptId(offer);
  const attempt = async () => JSON.parse(await credentials.getPairing(attemptId) ?? 'null');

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
        if (mode !== 'lan') state.dropRelay = (code = 4408) => peer.close(code, '');
        peer.send(channel.seal(channel.authenticated));
        return;
      }
      const respond = result => peer.send(channel.seal({ id: request.id, ok: true, result }));
      state.events.push([mode, request.method]);
      switch (request.method) {
        case 'status.get': {
          const status = { runtimeId: options.runtimeId ?? 'fixture', machineName: '测试电脑' };
          if (request.params?.probe && (mode !== 'lan' || state.trackLan)) {
            const reply = () => respond(status);
            state.probes.push({
              mode, reply, keepalive: () => peer.send(channel.seal({ _keepalive: true })),
              binary: () => peer.send(Uint8Array.from(channel.sealBinary([1, 2])).buffer)
            });
            if (state.holdProbes) break;
            if (state.probeDelay) setTimeout(reply, state.probeDelay);
            else reply();
          } else {
            respond(status);
          }
          break;
        }
        case 'terminal.send':
        case 'agentSession.respondToApproval':
        case 'agentSessionAttachment.uploadAppend':
          // Deliberately leave delivery uncertain when the socket is replaced.
          break;
        case 'agentSession.send':
          if (state.replyChat) respond({ value: { clientMessageId: 'fixture' } });
          break;
        case 'session.tabs.subscribe':
        case 'notifications.subscribe':
          peer.send(channel.seal({ id: request.id, ok: true, streaming: true,
            result: { type: 'ready', subscriptionId: request.id, epoch: 'fixture' } }));
          break;
        case 'notifications.getMissedSince':
          respond({ epoch: 'fixture', notifications: [] });
          break;
        case 'notifications.unsubscribe':
        case 'session.tabs.unsubscribe':
          respond({});
          break;
        case 'worktree.ps':
          if (state.holdRows) state.releaseRows = respond;
          else respond({ snapshotId: 'initial', worktrees: [{ worktreeId: 'tree',
            agents: [{ paneKey: 'pane', state: 'working', updatedAt: Date.now() }] }] });
          break;
        case 'runtime.clientCapabilities.update':
          respond({});
          break;
        case 'pairing.provisionRelay': {
          assert.notEqual(mode, 'resume');
          const { reqId, newResumeTokenHash, expectedCurrentHash } = request.params;
          const stored = catalog.list().find(row => row.profile.publicKeyB64 === publicKeyB64);
          void (async () => credentials.getRelay(stored?.credentialSlot ?? (await attempt()).slot))().then(raw => {
            const journal = JSON.parse(raw);
            assert.equal(journal.pending.reqId, reqId);
            assert.equal(hash(journal.pending.token), newResumeTokenHash);
            assert.equal(expectedCurrentHash, state.current?.hash);
            if (!state.current) assert.equal(journal.invite.token, inviteToken);
            state.installCalls.push(request.params);
            if (options.rejectProvision) {
              peer.send(channel.seal({ id: request.id, ok: false,
                error: { code: options.rejectProvision, message: 'Fixture Relay rejected installation' } }));
              return;
            }
            if (options.cutBeforeInstall) {
              options.cutBeforeInstall = false;
              peer.close(4408, 'fixture interrupted before commit');
              return;
            }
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
            const reqId = options.wrongInstallStatusId ? 'unexpected-request-id' : installReqId;
            result.installStatus = options.unknownInstall ? { v: 1, reqId, state: 'unknown' } :
              receipt && !options.uncommitted
              ? { v: 1, reqId, state: 'committed', result: receipt }
              : { v: 1, reqId, state: 'not-found' };
          }
          if (resumeConfirmReqId) {
            assert.equal(mode, 'resume');
            state.confirmations++;
            if (lease === state.current) {
              state.current.expiresAt += 1000;
            }
            result.resumeConfirmation = {
              v: 1, reqId: resumeConfirmReqId, currentVersion: state.current.version,
              acceptedAs: lease === state.current && !options.wrongResumeBasis ? 'current' : 'grace',
              renewed: lease === state.current, resumeExpiresAt: state.current.expiresAt,
              graceExpiresAt: state.grace?.expiresAt
            };
            if (state.holdConfirmation) {
              state.confirm = () => respond(result);
              break;
            }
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
    const token = options.header.Authorization?.slice('Bearer '.length);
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
        assert.deepEqual(JSON.parse(frame), {
          type: 'relay-auth', v: 1, mode: 'connect', credential: origin === directorUrl ? inviteToken : token
        });
        if (origin !== state.endpoint.cellUrl) {
          if (origin !== directorUrl && state.wrongCell) {
            peer.close(4409, 'wrong cell');
          } else if (state.directorDelay && origin === directorUrl) {
            setTimeout(() => peer.send(wire(state.endpoint)), state.directorDelay);
          } else {
            peer.send(wire(state.endpoint));
          }
          return;
        }
        if (state.failCellOnce) {
          const failure = state.failCellOnce;
          state.failCellOnce = undefined;
          if (failure === 'close') peer.close(1006, '');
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
        const attach = () => {
          receive = makeDesktop(peer, hello.credentialKind, lease);
          if (state.forwardHello) hello.e2eeHelloForwarded = true;
          peer.send(JSON.stringify(hello));
          if (hello.e2eeHelloForwarded) receive(Buffer.from(header, 'base64url').toString('utf8'));
        };
        if (state.holdAttach) state.attach = attach;
        else if (state.cellDelay) setTimeout(attach, state.cellDelay);
        else attach();
      }
    };
  };
  relayNetwork.resolve = async (endpoint, options) => {
    state.resolveCalls++;
    assert.equal(endpoint, directorUrl + '/v1/resolve');
    assert.equal(options.method, 'POST');
    assert.equal(options.maxRedirects, 0);
    assert.deepEqual(JSON.parse(options.extraData), {
      v: 1, relayHostId, resumeToken: state.dials.at(-1).token
    });
    if (state.failResolveOnce) {
      state.failResolveOnce = false;
      throw { code: 2300028, message: 'synthetic diagnostic data' };
    }
    return {
      responseCode: 200, header: {}, result: JSON.stringify({
        v: 1, cellUrl: state.endpoint.cellUrl, assignmentEpoch: state.endpoint.assignmentEpoch, leaseExpiresAt: expiry()
      })
    };
  };

  const clients = [];
  function lanTransport() {
    state.lanDials++;
    let desktop;
    return {
      type: 'lan',
      async connect(listener) {
        if (state.lanHang) return new Promise(() => {});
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
  }

  function client(store = catalog, makeTransport = lanTransport) {
    const result = new OrcaClientService(store, credentials, random, makeTransport);
    clients.push(result);
    return result;
  }

  t.after(async () => {
    for (const client of clients) client.disconnectAll();
    for (const stored of catalog.list()) {
      if (stored.profile.publicKeyB64 === publicKeyB64) {
        await credentials.remove(stored.credentialSlot);
        await credentials.removeRelay(stored.credentialSlot);
        await catalog.remove(stored.profile.hostId);
      }
    }
    const staged = await attempt();
    if (staged) {
      await credentials.remove(staged.slot);
      await credentials.removeRelay(staged.slot);
    }
    delete relayNetwork.dial;
    delete relayNetwork.resolve;
  });
  const row = () => catalog.list().find(row => row.profile.publicKeyB64 === publicKeyB64);
  return { client, state, credentials, pairingCode, row, publicKeyB64, catalog, lanTransport, attempt };
}

test('LAN failure pairs through Relay with forwarded v2 hello, installs durably, and resumes after reopening', async t => {
  const mock = await fixture(t);
  mock.state.forwardHello = true;
  const first = mock.client();
  const phases = [];
  const paired = await first.pair(mock.pairingCode, undefined, (state, _error, transport) => {
    phases.push([state, transport, connectionLabel(state, transport)]);
  });
  assert.deepEqual(phases.slice(1), [
    [ConnectionState.Connecting, 'lan', '连接中'],
    [ConnectionState.Connecting, 'relay', '正在通过官方中转连接…'],
    [ConnectionState.Connected, 'relay', '官方中转'],
  ]);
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

test('live connection diagnostics capture LAN fallback through Relay and survive a manual reconnect', async t => {
  setDiagnosticsRecording(true);
  const mock = await fixture(t, { endpoint: 'ws://192.0.2.18:6768/fixture?key=synthetic' });
  const client = mock.client();
  const host = await client.pair(mock.pairingCode, 'Q:\\fixture\\private.txt');
  const log = client.diagnosticsFor(host.hostId);
  assert.deepEqual(log.entries.map(event => [event.channel, event.stage]), [
    [DiagnosticChannel.Lan, DiagnosticStage.Dial],
    [DiagnosticChannel.Lan, DiagnosticStage.Error],
    [DiagnosticChannel.Relay, DiagnosticStage.Route],
    [DiagnosticChannel.Relay, DiagnosticStage.Dial],
    [DiagnosticChannel.Relay, DiagnosticStage.Handshake],
    [DiagnosticChannel.Relay, DiagnosticStage.Ready]
  ]);
  const stored = JSON.parse(await mock.credentials.getRelay(mock.row().credentialSlot));
  await client.reconnectHost(host.hostId);
  assert.equal(client.diagnosticsFor(host.hostId), log);
  assert.ok(log.entries.some(event => event.stage === DiagnosticStage.Reconnect && event.code === DiagnosticCode.Manual));
  assert.equal(log.entries.at(-1).stage, DiagnosticStage.Ready);
  const report = log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto, DiagnosticChannel.Relay);
  for (const marker of [mock.pairingCode, host.name, host.endpoint, '192.0.2.18', inviteToken, deviceToken,
    stored.current.token, mock.publicKeyB64, directorUrl, relayHostId]) {
    assert.ok(!report.includes(marker));
  }
  await client.removeHost(host.hostId);
  assert.throws(() => client.diagnosticsFor(host.hostId), /Unknown paired host/);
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
  const phases = [];
  const stop = client.observeHosts(() => {
    const snapshot = client.getHostSnapshot(host.hostId);
    phases.push([snapshot.state, snapshot.connectionTransport, snapshot.activeTransport]);
  });
  t.after(stop);
  mock.state.lan = false;
  mock.state.dropLan();
  for (let i = 0; client.activeTransport !== 'relay' && i < 100; i++) await delay(20);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(mock.state.dials.length, 2);
  const lanRetry = phases.findIndex(([state, route]) => state === ConnectionState.Reconnecting && route === 'lan');
  const relayRetry = phases.findIndex(([state, route]) => state === ConnectionState.Reconnecting && route === 'relay');
  assert.ok(lanRetry >= 0 && relayRetry > lanRetry);
  assert.equal(phases[relayRetry][2], undefined);
  assert.equal(connectionLabel(phases[relayRetry][0], phases[relayRetry][1]), '正在通过官方中转重连…');
  assert.deepEqual(phases.at(-1), [ConnectionState.Connected, 'relay', 'relay']);
  assert.equal(connectionLabel(ConnectionState.Connected, 'lan'), '局域网');
});

test('switching, disconnecting and removing a background host leaves the focused host and both its credentials intact', async t => {
  const endpointA = 'ws://host-a.example.test:6768';
  const desktopA = await fixture(t, { lan: true, runtimeId: 'host-a', endpoint: endpointA });
  const desktopB = await fixture(t, { lan: true, runtimeId: 'host-b', catalog: desktopA.catalog });
  const client = desktopB.client(desktopA.catalog,
    endpoint => endpoint === endpointA ? desktopA.lanTransport() : desktopB.lanTransport());
  const a = await client.pair(desktopA.pairingCode);
  const b = await client.pair(desktopB.pairingCode);
  const slotA = desktopA.row().credentialSlot;
  const slotB = desktopB.row().credentialSlot;
  const lanA = await desktopA.credentials.get(slotA);
  const relayA = await desktopA.credentials.getRelay(slotA);
  assert.ok(lanA && relayA);
  client.selectHost(a.hostId);
  const rpcA = client.rpc;
  const observed = [];
  const stop = client.observeConnection(state => observed.push(state));
  t.after(stop);

  await client.setTransportPreference(b.hostId, 'relay');
  assert.equal(client.getHostSnapshot(b.hostId).activeTransport, 'relay');
  assert.equal(client.getHostSnapshot(b.hostId).transportPreference, 'relay');
  assert.equal((await client.rpcFor(b.hostId).status()).runtimeId, 'host-b');
  await client.setTransportPreference(b.hostId, 'lan');
  assert.equal(client.getHostSnapshot(b.hostId).activeTransport, 'lan');
  assert.equal(client.getHostSnapshot(a.hostId).transportPreference, 'auto');

  const rpcB = client.rpcFor(b.hostId);
  client.disconnectHost(b.hostId);
  assert.equal(client.getHostSnapshot(b.hostId).state, ConnectionState.Idle);
  await assert.rejects(rpcB.status(), { code: 'disconnected' });
  assert.ok(await desktopB.credentials.get(slotB));
  assert.ok(await desktopB.credentials.getRelay(slotB));
  assert.deepEqual(observed, ['connected']);
  await client.connect(b.hostId);
  client.selectHost(a.hostId);
  const notifications = observed.length;
  await client.removeHost(b.hostId);
  assert.equal(client.getHostSnapshot(b.hostId), undefined);
  assert.equal(await desktopB.credentials.get(slotB), undefined);
  assert.equal(await desktopB.credentials.getRelay(slotB), undefined);

  assert.equal(client.activeHostId, a.hostId);
  assert.equal(client.rpc, rpcA);
  assert.equal(client.state, ConnectionState.Connected);
  assert.equal(client.activeTransport, 'lan');
  assert.equal(desktopA.state.lanDials, 1);
  assert.equal(await desktopA.credentials.get(slotA), lanA);
  assert.equal(await desktopA.credentials.getRelay(slotA), relayA);
  assert.equal((await rpcA.status()).runtimeId, 'host-a');
  assert.equal(observed.length, notifications);
});

test('lost install reply recovers the same pending credential via resume and removes the consumed invitation', async t => {
  const mock = await fixture(t, { loseInstallReply: true });
  const first = mock.client();
  await assert.rejects(first.pair(mock.pairingCode), { code: 'disconnected' });
  assert.equal(mock.row(), undefined);
  const { slot: credentialSlot, hostId } = await mock.attempt();
  const staged = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(staged.invite.token, inviteToken);
  assert.equal(staged.pending.reqId, mock.state.installCalls[0].reqId);
  first.disconnect();
  const second = mock.client(await PreferencesHostStore.open({}));
  assert.equal((await second.pair(mock.pairingCode)).hostId, hostId);
  assert.equal(mock.state.dials.at(-1).token, staged.pending.token);
  assert.equal(mock.state.installCalls.length, 1);
  assert.equal(mock.state.confirmations, 1);
  const installed = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(installed.current.token, staged.pending.token);
  assert.equal(installed.pending, undefined);
  assert.equal(installed.invite, undefined);
});

test('a live verified LAN pairs when Relay is unavailable and later retries the same request ID', async t => {
  const options = { lan: true, rejectProvision: 'relay_unavailable' };
  const mock = await fixture(t, options);
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  const { credentialSlot } = mock.row();
  const staged = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(client.activeTransport, 'lan');
  assert.equal((await client.rpc.status()).runtimeId, 'fixture');
  assert.ok(await mock.credentials.get(credentialSlot));
  assert.equal(staged.current, undefined);
  assert.equal(staged.pending.reqId, mock.state.installCalls[0].reqId);
  assert.equal(mock.state.dials.length, 0);

  options.rejectProvision = undefined;
  client.disconnectHost(host.hostId);
  await client.connect(host.hostId);
  assert.deepEqual(mock.state.installCalls.map(call => call.reqId), [staged.pending.reqId, staged.pending.reqId]);
  const installed = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(installed.current.token, staged.pending.token);
  assert.equal(installed.pending, undefined);
});

test('an unknown Relay receipt preserves the pending request on a paired LAN and recovers without a new install', async t => {
  const options = { lan: true, unknownInstall: true };
  const mock = await fixture(t, options);
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  const { credentialSlot } = mock.row();
  const staged = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.equal(staged.current, undefined);
  assert.equal(staged.pending.reqId, mock.state.installCalls[0].reqId);
  assert.equal(client.activeTransport, 'lan');
  client.disconnectAll();

  mock.state.lan = false;
  options.unknownInstall = false;
  const reopened = mock.client(await PreferencesHostStore.open({}));
  await reopened.connect(host.hostId);
  assert.equal(reopened.activeTransport, 'relay');
  assert.equal(mock.state.installCalls.length, 1);
  assert.equal(JSON.parse(await mock.credentials.getRelay(credentialSlot)).current.token, staged.pending.token);
});

test('a bad pending install receipt still blocks saved LAN and cannot publish a different route', async t => {
  const options = { lan: true, unknownInstall: true };
  const mock = await fixture(t, options);
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  const { credentialSlot } = mock.row();
  const journal = await mock.credentials.getRelay(credentialSlot);
  options.wrongInstallStatusId = true;
  client.disconnectHost(host.hostId);
  await assert.rejects(client.connect(host.hostId), { kind: 'install' });
  assert.equal(client.activeTransport, undefined);
  assert.equal(mock.state.dials.length, 0);
  assert.equal(mock.state.installCalls.length, 1);
  assert.equal(await mock.credentials.getRelay(credentialSlot), journal);
});

test('Relay-first pairing still requires install confirmation when the service refuses it', async t => {
  const mock = await fixture(t, { rejectProvision: 'relay_unavailable' });
  await assert.rejects(mock.client().pair(mock.pairingCode), { kind: 'install' });
  assert.equal(mock.row(), undefined);
  const { slot } = await mock.attempt();
  assert.equal(JSON.parse(await mock.credentials.getRelay(slot)).pending.reqId, mock.state.installCalls[0].reqId);
});

test('authorization failures and mismatched request IDs still block first pairing over LAN', async t => {
  const options = { lan: true, rejectProvision: 'permission_denied' };
  const mock = await fixture(t, options);
  const client = mock.client();
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'install' });
  assert.equal(mock.row(), undefined);
  const { slot } = await mock.attempt();
  const staged = await mock.credentials.getRelay(slot);
  assert.equal(await mock.credentials.get(slot), undefined);

  options.rejectProvision = undefined;
  options.unknownInstall = true;
  options.wrongInstallStatusId = true;
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'install' });
  assert.equal(mock.row(), undefined);
  assert.equal(await mock.credentials.getRelay(slot), staged);
  assert.equal(mock.state.installCalls.length, 1);
});

test('a secure storage write failure blocks an otherwise verified LAN pairing', async t => {
  const mock = await fixture(t, { lan: true });
  const putRelay = mock.credentials.putRelay.bind(mock.credentials);
  mock.credentials.putRelay = async (slot, value) => {
    if (JSON.parse(value).current) throw new Error('Fixture credential storage failure');
    await putRelay(slot, value);
  };
  await assert.rejects(mock.client().pair(mock.pairingCode), { message: 'Could not save the Relay credentials' });
  assert.equal(mock.row(), undefined);
  const { slot } = await mock.attempt();
  assert.equal(JSON.parse(await mock.credentials.getRelay(slot)).pending.reqId, mock.state.installCalls[0].reqId);
  assert.equal(await mock.credentials.get(slot), undefined);
});

test('an expired invitation with unknown install status stays unpublished on LAN and keeps its request ID', async t => {
  const options = { lan: true, loseInstallReply: true, unknownInstall: true };
  const mock = await fixture(t, options);
  await assert.rejects(mock.client().pair(mock.pairingCode), { code: 'disconnected' });
  const { slot } = await mock.attempt();
  const staged = await mock.credentials.getRelay(slot);
  const afterExpiry = Date.now() + 61000;
  t.mock.method(Date, 'now', () => afterExpiry);
  const client = mock.client(await PreferencesHostStore.open({}));
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'install' });
  assert.equal(mock.row(), undefined);
  assert.equal(await mock.credentials.getRelay(slot), staged);

  options.unknownInstall = false;
  await client.pair(mock.pairingCode);
  assert.equal(mock.state.installCalls.length, 1);
  assert.equal(JSON.parse(await mock.credentials.getRelay(slot)).current.token, JSON.parse(staged).pending.token);
});

test('install without a matching committed receipt keeps the pending token for recovery and deletion clears it', async t => {
  const mock = await fixture(t, { uncommitted: true });
  const client = mock.client();
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'install' });
  assert.equal(mock.row(), undefined);
  const { slot: credentialSlot } = await mock.attempt();
  const staged = JSON.parse(await mock.credentials.getRelay(credentialSlot));
  assert.ok(staged.invite && staged.pending);
  assert.equal(staged.current, undefined);
  await client.cancelPairing(mock.pairingCode);
  assert.equal(await mock.credentials.getRelay(credentialSlot), undefined);
  assert.equal(await mock.credentials.get(credentialSlot), undefined);
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'canceled' });
  assert.equal(mock.state.installCalls.length, 1);
});

test('after invitation expiry a committed install can recover, but an unknown or mismatched receipt stays unpublished', async t => {
  const options = { loseInstallReply: true, unknownInstall: true };
  const mock = await fixture(t, options);
  const first = mock.client();
  await assert.rejects(first.pair(mock.pairingCode), { code: 'disconnected' });
  assert.equal(mock.row(), undefined);
  const { slot } = await mock.attempt();
  const staged = await mock.credentials.getRelay(slot);
  const afterExpiry = Date.now() + 61000;
  t.mock.method(Date, 'now', () => afterExpiry);
  const reopened = mock.client(await PreferencesHostStore.open({}));
  await assert.rejects(reopened.pair(mock.pairingCode), { kind: 'confirmation' });
  assert.equal(await mock.credentials.getRelay(slot), staged);
  options.unknownInstall = false;
  options.wrongResumeBasis = true;
  await assert.rejects(reopened.pair(mock.pairingCode), { kind: 'confirmation' });
  assert.equal(await mock.credentials.getRelay(slot), staged);
  assert.deepEqual(reopened.listHosts().filter(host => host.publicKeyB64 === mock.publicKeyB64), []);
  options.wrongResumeBasis = false;
  await reopened.pair(mock.pairingCode);
  assert.equal(mock.state.installCalls.length, 1);
  assert.equal(mock.state.dials.filter(dial => dial.token === inviteToken).length, 1);
  assert.equal(JSON.parse(await mock.credentials.getRelay(slot)).invite, undefined);
  assert.equal((await mock.attempt()).state, 'paired');
});

test('a known expired offer without a staged install opens neither path', async t => {
  const mock = await fixture(t, { lan: true });
  const afterExpiry = Date.now() + 61000;
  t.mock.method(Date, 'now', () => afterExpiry);
  await assert.rejects(mock.client().pair(mock.pairingCode), { kind: 'invite_expired' });
  assert.equal(mock.state.lanDials, 0);
  assert.equal(mock.state.dials.length, 0);
  assert.equal(await mock.attempt(), null);
});

test('authenticated not-found after the invitation expires clears the pending attempt without a second install', async t => {
  const mock = await fixture(t, { lan: true, cutBeforeInstall: true });
  await assert.rejects(mock.client().pair(mock.pairingCode), { code: 'disconnected' });
  const { slot } = await mock.attempt();
  assert.ok(JSON.parse(await mock.credentials.getRelay(slot)).pending);
  const afterExpiry = Date.now() + 61000;
  t.mock.method(Date, 'now', () => afterExpiry);
  const client = mock.client(await PreferencesHostStore.open({}));
  await assert.rejects(client.pair(mock.pairingCode), { kind: 'invite_expired' });
  assert.equal(mock.row(), undefined);
  assert.equal(await mock.credentials.getRelay(slot), undefined);
  assert.equal(await mock.credentials.get(slot), undefined);
  assert.equal(mock.state.installCalls.length, 1);
});

test('LAN rotation sends expected current hash, retains grace, and resumes with grace when current is refused', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const mock = await fixture(t, { lan: true });
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  const slot = mock.row().credentialSlot;
  const original = JSON.parse(await mock.credentials.getRelay(slot));
  original.current.expiresAt = Date.now() + days;
  await mock.credentials.putRelay(slot, JSON.stringify(original));
  client.disconnectHost(host.hostId);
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
  const before = mock.state.dials.length;
  client.onBackground();
  mock.state.holdProbes = true;
  client.onForeground();
  t.mock.timers.tick(500);
  await flush();
  assert.deepEqual(mock.state.dials.slice(before).map(dial => dial.token), [rotated.grace.token]);
  assert.equal(mock.state.confirmations, 2);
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
  assert.equal(mock.state.dials[1].token, undefined);
  assert.equal(host.relay.cellUrl, nextCell);
});

test('retries the saved cell after its first timeout and a Director confirmation of the same assignment', async t => {
  const mock = await fixture(t);
  const client = mock.client();
  const host = await client.pair(mock.pairingCode);
  client.disconnect();
  t.mock.timers.enable({ apis: ['setTimeout'] });
  mock.state.failCellOnce = 'silent';
  const resumed = mock.client();
  const connecting = resumed.connect(host.hostId);
  await flush();
  t.mock.timers.tick(25000);
  await flush();
  assert.equal(mock.state.resolveCalls, 1);
  t.mock.timers.tick(500);
  await connecting;
  assert.equal(resumed.state, ConnectionState.Connected);
  assert.equal(resumed.activeTransport, 'relay');
  assert.deepEqual(mock.state.dials.map(dial => dial.origin), [initialCell, initialCell, initialCell]);
  assert.deepEqual(mock.row().profile.relay, route);
});

test('Director distinguishes native failures, deadlines and invalid assignments without exposing credentials', async t => {
  let respond = () => {};
  relayNetwork.resolve = () => respond();
  t.after(() => { delete relayNetwork.resolve; });
  for (const [code, kind, diagnostic] of [
    [2300028, 'director_timeout', 'R03'],
    [2300006, 'director_connect', 'R07'],
    [2300060, 'director_connect', 'R07'],
    [2300047, 'route', 'R04']
  ]) {
    respond = () => { throw { code, message: inviteToken }; };
    await assert.rejects(resolveRelayResume(route, inviteToken), error => {
      assert.equal(error.kind, kind);
      assert.equal(error.nativeCode, code);
      assert.equal(error.director, true);
      assert.ok(!error.message.includes(inviteToken));
      const message = friendlyError(error, '');
      assert.match(message, new RegExp(diagnostic + '$'));
      assert.ok(!message.includes(inviteToken));
      return true;
    });
  }
  for (const [responseCode, kind, header = {}] of [
    [401, 'credential'], [403, 'director_connect'], [429, 'rate_limit'],
    [503, 'director_connect'], [503, 'rate_limit', { 'retry-after': '3' }],
    [408, 'director_timeout'], [504, 'director_timeout']
  ]) {
    respond = () => ({ responseCode, header, result: 'secret' });
    await assert.rejects(resolveRelayResume(route, inviteToken), { kind, director: true, nativeCode: responseCode });
  }
  respond = () => ({ responseCode: 200, header: {}, result: '<portal>' });
  await assert.rejects(resolveRelayResume(route, inviteToken), { kind: 'route' });
  respond = () => ({ responseCode: 429, header: { 'Retry-After': '12' }, result: '' });
  await assert.rejects(resolveRelayResume(route, inviteToken), { kind: 'rate_limit', retryAfterMs: 12000 });
  t.mock.timers.enable({ apis: ['setTimeout'] });
  respond = () => new Promise(() => {});
  const pending = assert.rejects(resolveRelayResume(route, inviteToken), { kind: 'director_timeout' });
  t.mock.timers.tick(15000);
  await pending;
});

test('isolated LAN falls back to slow Relay for pairing and retries a transient Director failure on connect', async t => {
  const mock = await fixture(t);
  const first = mock.client();
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const advance = async ms => {
    t.mock.timers.tick(ms);
    await flush();
  };
  mock.state.lanHang = true;
  mock.state.failCellOnce = 'silent';
  mock.state.directorDelay = 8000;
  mock.state.cellDelay = 13000;
  const paired = first.pair(mock.pairingCode);
  const pairedResult = assert.doesNotReject(paired);
  await flush();
  await advance(10000);
  await advance(25000);
  await advance(8000);
  await advance(500);
  await advance(13000);
  await pairedResult;
  const host = await paired;
  assert.equal(first.activeTransport, 'relay');
  assert.equal(mock.state.installCalls.length, 1);
  assert.deepEqual(mock.state.dials.map(dial => dial.origin), [initialCell, directorUrl, initialCell]);
  assert.equal(host.relay.assignmentEpoch, 1);
  first.disconnect();

  mock.state.failCellOnce = 'close';
  mock.state.failResolveOnce = true;
  const resumed = mock.client();
  const connected = assert.doesNotReject(resumed.connect(host.hostId));
  await flush();
  await advance(10000);
  await advance(500);
  await advance(13000);
  await connected;
  assert.equal(mock.state.resolveCalls, 1);
  assert.equal(mock.state.lanDials, 2);
  assert.equal(resumed.activeTransport, 'relay');
  mock.state.probeDelay = 9000;
  await advance(15000);
  await advance(9000);
  assert.equal(resumed.state, ConnectionState.Connected);
  assert.equal(mock.state.lanDials, 2);
});

async function foregroundFixture(t, preference = 'auto', options = {}) {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'], now: Date.now() });
  t.mock.method(Math, 'random', () => 0);
  const advance = async ms => {
    t.mock.timers.tick(ms);
    await flush();
  };
  const mock = await fixture(t, options);
  const client = mock.client();
  const { hostId } = await client.pair(mock.pairingCode);
  if (preference !== 'auto') await client.setTransportPreference(hostId, preference);
  const { state } = mock;
  state.lanHang = true;
  state.holdProbes = true;
  const epoch = () => client.getHostSnapshot(hostId).connectionEpoch;
  const calls = method => state.events.filter(([, name]) => name === method).length;
  const session = client.connections.get(hostId).session;
  const change = (available = true, trigger = RecoveryTrigger.Network) => session.onNetworkChanged(available, trigger);
  return { mock, client, hostId, state, session, change, advance, epoch, initial: epoch(), calls, dials: state.dials.length };
}

for (const preference of ['relay', 'auto']) {
  test(preference + ' replaces a half-open Relay at 500 ms despite a pending probe and a dead LAN', async t => {
    const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t, preference);
    await advance(15000);
    assert.equal(state.probes.length, 1);
    client.onBackground();
    await advance(60000);
    assert.equal(state.probes.length, 1);
    assert.equal(client.state, ConnectionState.Connected);
    client.onForeground();
    await flush();
    assert.equal(state.probes.length, 2);
    state.probes[0].reply(); // Retired request on the same authenticated socket.
    await advance(499);
    assert.equal(state.dials.length, dials);
    assert.equal(epoch(), initial);
    await advance(1);
    assert.equal(state.dials.length, dials + 1);
    assert.equal(state.lanDials, 1);
    assert.equal(client.activeTransport, 'relay');
    const next = epoch();
    assert.ok(next > initial);
    state.probes[1].reply();
    await advance(9000);
    assert.equal(epoch(), next);
    assert.equal(client.state, ConnectionState.Connected);
    assert.equal(state.probes.length, 2);
    if (preference === 'auto') {
      state.lanHang = false;
      state.lan = true;
      state.dropRelay();
      await flush();
      await advance(500);
      assert.equal(client.activeTransport, 'lan');
    }
  });
}

test('a healthy foreground reply bypasses the previous 9 s probe without replacing the socket', async t => {
  const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  state.holdProbes = false;
  state.probeDelay = 9000;
  await advance(15000);
  client.onBackground();
  state.probeDelay = 100;
  client.onForeground();
  await flush();
  assert.equal(state.probes.length, 2);
  await advance(100);
  await advance(8900);
  assert.equal(state.dials.length, dials);
  assert.equal(epoch(), initial);
  assert.equal(client.activeTransport, 'relay');
  await advance(6100);
  assert.equal(state.probes.length, 3);
});

test('a 9 s Relay dial survives the 4 s probe deadline without another dial or keepalive extension', async t => {
  const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  state.cellDelay = 9000;
  client.onBackground();
  client.onForeground();
  await flush();
  state.probes[0].keepalive();
  await advance(500);
  assert.equal(state.dials.length, dials + 1);
  await advance(3499);
  assert.equal(client.state, ConnectionState.Connected);
  state.probes[0].keepalive();
  await flush();
  await advance(1);
  assert.equal(client.state, ConnectionState.Reconnecting);
  assert.equal(epoch(), initial);
  await advance(5499);
  assert.equal(state.dials.length, dials + 1);
  assert.equal(state.lanDials, 1);
  await advance(1);
  assert.equal(client.activeTransport, 'relay');
  assert.ok(epoch() > initial);
  assert.equal(state.confirmations, 1);
});

test('an ordinary reply or binary frame retires a foreground probe and its redundant candidate', async t => {
  const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  client.onBackground();
  client.onForeground();
  await flush();
  assert.equal((await client.rpc.status()).runtimeId, 'fixture');
  await advance(4000);
  assert.equal(state.dials.length, dials);
  state.holdConfirmation = true;
  client.onBackground();
  client.onForeground();
  await advance(500);
  assert.equal(state.confirmations, 1);
  state.probes.at(-1).binary();
  await flush();
  state.confirm();
  await advance(20000);
  assert.equal(epoch(), initial);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(state.dials.length, dials + 1);
});

test('foreground handover waits for the confirmed lease, restores streams once and never replays writes', async t => {
  const { client, state, advance, epoch, initial, calls } = await foregroundFixture(t);
  state.holdConfirmation = true;
  const updates = [];
  const tabs = client.rpc.subscribeTabs('tree', event => updates.push(event.type));
  const pending = assert.rejects(client.rpc.sendTerminal({ terminal: 'term', text: 'once' }), { code: 'disconnected' });
  await flush();
  client.onBackground();
  client.onForeground();
  await advance(500);
  assert.equal(state.confirmations, 1);
  assert.equal(epoch(), initial);
  assert.equal(calls('session.tabs.subscribe'), 1);
  assert.equal(client.activeTransport, 'relay');
  state.confirm();
  await flush();
  await pending;
  assert.ok(epoch() > initial);
  assert.deepEqual(updates, ['ready', 'ready']);
  assert.equal(calls('session.tabs.subscribe'), 2);
  assert.equal(calls('terminal.send'), 1);
  assert.equal(state.installCalls.length, 1);
  await tabs.unsubscribe();
  assert.equal(calls('session.tabs.unsubscribe'), 1);
});

test('a rejected confirmation cannot supersede the live socket or replay a subscription', async t => {
  const { client, state, advance, epoch, initial, calls } = await foregroundFixture(t, 'auto', { wrongResumeBasis: true });
  client.rpc.subscribeTabs('tree', () => {});
  await flush();
  client.onBackground();
  client.onForeground();
  await advance(500);
  assert.equal(state.confirmations, 1);
  state.probes[0].reply();
  await flush();
  await advance(4000);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(epoch(), initial);
  assert.equal(calls('session.tabs.subscribe'), 1);
});

test('background cancels a pending retry, then a disconnected host resumes immediately on its last Relay', async t => {
  const { client, hostId, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  state.dropRelay();
  await flush();
  client.onBackground();
  await client.connect(hostId);
  await advance(60000);
  assert.equal(client.state, ConnectionState.Reconnecting);
  assert.equal(state.dials.length, dials);
  client.onForeground();
  await flush();
  assert.equal(state.dials.length, dials + 1);
  assert.equal(state.lanDials, 1);
  assert.ok(epoch() > initial);
  assert.equal(client.activeTransport, 'relay');
});

test('foreground recovery without an incumbent also lets a working LAN overtake a silent previous Relay', async t => {
  const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  client.onBackground();
  state.dropRelay();
  await flush();
  state.holdAttach = true;
  state.lan = true;
  state.lanHang = false;
  client.onForeground();
  await flush();
  assert.equal(state.dials.length, dials + 1);
  await advance(199);
  assert.equal(state.lanDials, 1);
  await advance(1);
  assert.equal(client.activeTransport, 'lan');
  assert.equal(epoch(), initial + 1);
  state.attach();
  await advance(10000);
  assert.equal(client.activeTransport, 'lan');
  assert.equal(state.confirmations, 0);
});

test('a losing Relay redirect never rewrites the saved address when LAN wins', async t => {
  const { mock, client, state, advance, hostId } = await foregroundFixture(t);
  await client.disconnectAll();
  state.endpoint = { ...route, cellUrl: nextCell, assignmentEpoch: 2 };
  state.holdAttach = true;
  state.lan = true;
  state.lanHang = false;
  const cold = mock.client();
  const opening = cold.connectSavedHosts();
  await flush();
  assert.deepEqual(state.dials.slice(-2).map(item => item.origin), [initialCell, nextCell]);
  assert.equal(mock.row().profile.relay.assignmentEpoch, 1);
  await advance(200);
  await opening;
  assert.equal(cold.getHostSnapshot(hostId).activeTransport, 'lan');
  assert.equal(mock.row().profile.relay.assignmentEpoch, 1);
  assert.equal(state.confirmations, 0);
});

test('a LAN retry already stalled at background entry cannot hold up or overwrite foreground Relay recovery', async t => {
  const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  state.dropRelay();
  await flush();
  await advance(250);
  assert.equal(state.lanDials, 2);
  client.onBackground();
  client.onForeground();
  await flush();
  const resumed = epoch();
  assert.ok(resumed > initial);
  assert.equal(client.activeTransport, 'relay');
  await advance(10000);
  assert.equal(epoch(), resumed);
  assert.equal(state.dials.length, dials + 1);
  assert.equal(state.lanDials, 2);
});

test('rapid lifecycle changes invalidate old confirmations and manual disconnect wins over outstanding work', async t => {
  const { client, state, advance, epoch, initial, dials } = await foregroundFixture(t);
  state.holdConfirmation = true;
  client.onForeground();
  await advance(499);
  client.onBackground();
  await advance(1000);
  assert.equal(state.dials.length, dials);
  client.onForeground();
  await advance(500);
  const stale = state.confirm;
  client.onBackground();
  client.onForeground();
  stale();
  await flush();
  assert.equal(epoch(), initial);
  await advance(500);
  assert.equal(state.confirmations, 2);
  client.disconnect();
  state.confirm();
  client.onForeground();
  await advance(120000);
  assert.equal(client.state, ConnectionState.Idle);
  assert.equal(state.dials.length, dials + 2);
  assert.equal(state.lanDials, 1);
});

test('a speculative 4429 survives incumbent loss and repeated foreground events until retry is allowed', async t => {
  const { client, state, advance, dials } = await foregroundFixture(t);
  state.refusal = 4429;
  client.onForeground();
  await advance(500);
  assert.equal(state.dials.length, dials + 1);
  state.refusal = undefined;
  client.onBackground();
  state.dropRelay();
  await flush();
  client.onForeground();
  await advance(1000);
  client.onBackground();
  client.onForeground();
  await advance(3999);
  assert.equal(state.dials.length, dials + 1);
  assert.equal(client.state, ConnectionState.Reconnecting);
  await advance(1);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(state.dials.length, dials + 2);
  assert.equal(state.lanDials, 1);
});

test('a disconnected resume observes the Director Retry-After across sleep and repeated foreground events', async t => {
  const { client, state, advance, dials } = await foregroundFixture(t);
  state.failCellOnce = 'close';
  relayNetwork.resolve = async () => ({ responseCode: 429, header: { 'Retry-After': '12' } });
  client.onBackground();
  state.dropRelay();
  await flush();
  client.onForeground();
  await flush();
  assert.equal(client.state, ConnectionState.Reconnecting);
  assert.equal(state.dials.length, dials + 1);
  assert.equal(client.getHostSnapshot(client.activeHostId).lastError.retryAfterMs, 12000);
  client.onBackground();
  await advance(11000);
  client.onForeground();
  client.onForeground();
  await advance(999);
  assert.equal(state.dials.length, dials + 1);
  await advance(1);
  assert.equal(state.dials.length, dials + 2);
  assert.equal(client.activeTransport, 'relay');
});

test('network switch probes LAN first, then resumes a saved lease at 500 ms and hands over once', async t => {
  setDiagnosticsRecording(true);
  t.after(() => setDiagnosticsRecording(false));
  const { client, hostId, session, change, state, advance, epoch, initial, calls } =
    await foregroundFixture(t, 'auto', { lan: true });
  state.trackLan = true;
  state.holdConfirmation = true;
  const retained = client.rpc.subscribeTabs('tree', () => {});
  const removed = client.rpc.subscribeTabs('old', () => {});
  const originalRpc = client.rpc;
  const message = originalRpc.prepareChatMessage('session', 1, 'private-fixture-text');
  const writes = [
    originalRpc.sendChat(message), originalRpc.sendTerminal({ terminal: 'term', text: 'only-once' }),
    session.call('agentSession.respondToApproval', {}), session.call('agentSessionAttachment.uploadAppend', {})
  ].map(work => assert.rejects(work, { code: 'disconnected' }));
  await flush();
  change(true, RecoveryTrigger.WifiToCell);
  await flush();
  assert.equal(state.probes[0].mode, 'lan');
  await advance(499);
  assert.equal(state.dials.length, 0);
  await advance(1);
  assert.equal(state.dials.length, 1);
  assert.notEqual(state.dials[0].token, inviteToken);
  assert.equal(state.confirmations, 1);
  assert.equal(epoch(), initial);
  // A real response retires speculation, even during lease confirmation.
  await removed.unsubscribe();
  state.confirm();
  await flush();
  assert.equal(epoch(), initial);
  assert.equal(calls('session.tabs.subscribe'), 2);
  change(true, RecoveryTrigger.WifiToCell);
  await advance(500);
  const late = state.probes.at(-1);
  state.confirm();
  await flush();
  await Promise.all(writes);
  late.reply();
  await advance(5000);
  assert.equal(epoch(), initial + 1);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(client.rpc, originalRpc);
  assert.equal(calls('session.tabs.subscribe'), 3);
  for (const method of ['agentSession.send', 'terminal.send', 'agentSession.respondToApproval',
    'agentSessionAttachment.uploadAppend']) assert.equal(calls(method), 1, method);
  const log = client.diagnosticsFor(hostId);
  const recovery = log.recovery.summary();
  assert.equal(recovery.count, 2);
  assert.equal(recovery.latest.replaced, true);
  assert.equal(recovery.latest.channel, 'relay');
  assert.equal(recovery.latest.elapsedMs, 500);
  assert.equal(recovery.duplicates, 0);
  state.replyChat = true;
  await originalRpc.sendChat(message); // Only the explicit manual retry sends again.
  assert.equal(log.recovery.summary().duplicates, 1);
  assert.equal(calls('agentSession.send'), 2);
  const report = log.report(DiagnosticStatus.Ready, DiagnosticPreference.Auto);
  for (const secret of [hostId, message.envelope.clientOperationId, 'private-fixture-text', deviceToken,
    state.dials[0].token, relayHostId, 'desktop.example.test']) assert.ok(!report.includes(secret));
  await retained.unsubscribe();
});

test('a queued chat abandoned before transport dispatch never counts as an actual send', async t => {
  setDiagnosticsRecording(true);
  t.after(() => setDiagnosticsRecording(false));
  const { client, hostId, state, calls } = await foregroundFixture(t, 'auto', { lan: true });
  const message = client.rpc.prepareChatMessage('session', 1, 'never dispatched');
  const abandoned = client.rpc.sendChat(message);
  client.disconnectHost(hostId);
  await assert.rejects(abandoned, { code: 'disconnected' });
  assert.equal(calls('agentSession.send'), 0);
  state.replyChat = true;
  state.lanHang = false;
  await client.connect(hostId);
  await client.rpc.sendChat(message);
  assert.equal(calls('agentSession.send'), 1);
  assert.equal(client.diagnosticsFor(hostId).recovery.summary().duplicates, 0);
});

test('cold saved hosts wait for an offline baseline and resume once without changing the selection', async t => {
  const { mock, client, state, advance, hostId } = await foregroundFixture(t, 'auto', { lan: true });
  client.disconnectAll();
  const initial = Promise.withResolvers();
  const source = {
    current: initial.promise,
    async read() { return await this.current; },
    watch(signal) { this.signal = signal; return () => {}; }
  };
  const saved = new OrcaClientService(mock.catalog, mock.credentials, new SystemRandom(), mock.lanTransport,
    undefined, undefined, new DefaultNetworkMonitor(source));
  t.after(() => saved.disconnectAll());
  const opening = saved.connectSavedHosts();
  await flush();
  assert.equal(state.lanDials, 1);
  initial.resolve({ id: 0, bearers: [] });
  await opening;
  await advance(30000);
  assert.equal(state.lanDials, 1);
  assert.equal(saved.getHostSnapshot(hostId).state, ConnectionState.Reconnecting);
  state.lanHang = false;
  source.current = { id: 12, bearers: [1] };
  source.signal();
  source.signal();
  await flush();
  await advance(150);
  assert.equal(state.lanDials, 2);
  assert.equal(saved.activeHostId, undefined);
  assert.equal(saved.getHostSnapshot(hostId).activeTransport, 'lan');
  assert.equal(state.dials.length, 0);
});

test('healthy LAN and stale probes never create a replacement; foreground alone keeps LAN behavior', async t => {
  const { client, change, state, advance, epoch, initial } = await foregroundFixture(t, 'auto', { lan: true });
  state.trackLan = true;
  client.onForeground();
  await advance(500);
  assert.equal(state.dials.length, 0);
  change();
  await flush();
  const stale = state.probes.at(-1);
  await advance(300);
  change();
  await flush();
  stale.reply();
  await advance(499);
  state.probes.at(-1).reply();
  await flush();
  await advance(5000);
  assert.equal(epoch(), initial);
  assert.equal(state.dials.length, 0);
  assert.equal(state.probes.length, 3);
});

test('a silent Relay can switch to a validated LAN; immediate loss releases LAN without waiting', async t => {
  const { client, state, change, advance, epoch, initial, dials } = await foregroundFixture(t);
  state.lanHang = false;
  state.lan = true;
  const firstLan = state.lanDials;
  change(true, RecoveryTrigger.CellToWifi);
  await advance(499);
  assert.equal(state.lanDials, firstLan);
  await advance(1);
  assert.equal(client.activeTransport, 'lan');
  assert.equal(epoch(), initial + 1);
  assert.equal(state.dials.length, dials);
  state.trackLan = true;
  change();
  await flush();
  state.dropLan();
  await flush();
  assert.equal(client.activeTransport, 'relay');
  change();
  state.dropRelay();
  state.trackLan = false;
  await flush();
  assert.equal(client.activeTransport, 'lan');
  assert.equal(epoch(), initial + 3);
});

test('loss of the original Relay releases its replacement while the LAN candidate is still stalled', async t => {
  const { client, state, change, advance, epoch, initial, dials } = await foregroundFixture(t);
  const firstLan = state.lanDials;
  change();
  await advance(500);
  assert.equal(state.lanDials, firstLan + 1);
  await advance(3499);
  assert.equal(state.dials.length, dials);
  await advance(1);
  assert.equal(state.dials.length, dials + 1);
  assert.equal(epoch(), initial + 1);
  assert.equal(client.activeTransport, 'relay');
  await advance(10000);
  assert.equal(state.lanDials, firstLan + 1);
  assert.equal(epoch(), initial + 1);
});

test('a failed shared framing latch fails both candidates and a new generation retries the durable write', async t => {
  const { mock, client, state, advance, hostId, calls } = await foregroundFixture(t, 'auto', { lan: true });
  await client.disconnectAll();
  state.lanHang = false;
  const original = mock.catalog.latchV2.bind(mock.catalog);
  const gate = Promise.withResolvers();
  const pin = t.mock.method(mock.catalog, 'latchV2', () => gate.promise);
  const cold = mock.client();
  const announced = calls('runtime.clientCapabilities.update');
  const opening = cold.connectSavedHosts();
  await flush();
  await advance(400);
  assert.equal(state.dials.length, 1);
  assert.equal(pin.mock.callCount(), 1);
  gate.reject(new Error('catalog flush failed'));
  await opening;
  assert.equal(cold.getHostSnapshot(hostId).lastError.kind, 'storage');
  assert.equal(cold.getHostSnapshot(hostId).state, 'failed');
  assert.equal(calls('runtime.clientCapabilities.update'), announced);
  pin.mock.mockImplementation(original);
  await cold.reconnectHost(hostId);
  assert.equal(pin.mock.callCount(), 2);
  assert.equal(cold.getHostSnapshot(hostId).activeTransport, 'lan');
});

test('switch with no incumbent starts LAN and staggers a single Relay; simultaneous successes prepare just once', async t => {
  const { client, state, change, advance, epoch, initial, calls, dials } = await foregroundFixture(t);
  const updates = [];
  client.rpc.subscribeTabs('tree', event => updates.push(event.type));
  await flush();
  state.dropRelay();
  await flush();
  state.lan = true;
  state.trackLan = true;
  state.lanHang = false;
  state.holdAttach = true;
  const announced = calls('runtime.clientCapabilities.update');
  change();
  await flush();
  assert.equal(state.probes.at(-1).mode, 'lan');
  await advance(499);
  assert.equal(state.dials.length, dials);
  await advance(1);
  assert.equal(state.dials.length, dials + 1);
  state.attach();
  state.probes.at(-1).reply();
  await flush();
  await advance(10000);
  assert.equal(epoch(), initial + 1);
  assert.equal(calls('runtime.clientCapabilities.update'), announced + 1);
  assert.equal(calls('session.tabs.subscribe'), 2);
  assert.deepEqual(updates, ['ready', 'ready']);
  assert.equal(state.installCalls.length, 1);
  assert.equal(state.confirmations, client.activeTransport === 'relay' ? 1 : 0);
});

test('offline suppresses attempts, background changes merge on foreground and a stale lease cannot take over', async t => {
  const { client, state, change, advance, epoch, initial, dials, hostId } = await foregroundFixture(t, 'auto', { lan: true });
  state.trackLan = true;
  state.holdConfirmation = true;
  change();
  await advance(500);
  const stale = state.confirm;
  change(false);
  client.onBackground();
  change(true, RecoveryTrigger.Available);
  change(true, RecoveryTrigger.CellToWifi);
  stale();
  await advance(10000);
  assert.equal(epoch(), initial);
  assert.equal(state.probes.length, 1);
  client.onForeground();
  await flush();
  assert.equal(state.probes.length, 2);
  change(false);
  state.dropLan();
  client.onForeground();
  await advance(60000);
  assert.equal(state.dials.length, dials + 1);
  assert.equal(state.lanDials, 1);
  state.holdConfirmation = false;
  change(true, RecoveryTrigger.Available);
  await advance(500);
  assert.equal(epoch(), initial + 1);
  assert.equal(state.lanDials, 2);
  assert.equal(client.activeTransport, 'relay');
  client.disconnectHost(hostId);
  change();
  await advance(60000);
  assert.equal(state.dials.length, dials + 2);
});

test('canceled lease lookup cannot dial late or clear its replacement task; an invitation alone never speculates', async t => {
  const { mock, session, state, change, advance, epoch, initial } = await foregroundFixture(t, 'auto', { lan: true });
  const slot = mock.row().credentialSlot;
  const saved = await mock.credentials.getRelay(slot);
  const first = Promise.withResolvers();
  const get = mock.credentials.getRelay.bind(mock.credentials);
  let once = true;
  t.mock.method(mock.credentials, 'getRelay', key => {
    if (once) {
      once = false;
      return first.promise;
    }
    return get(key);
  });
  state.trackLan = true;
  state.holdConfirmation = true;
  change();
  await advance(500);
  change();
  await advance(500);
  assert.equal(state.dials.length, 1);
  const active = session.dialWork;
  first.resolve(saved);
  await flush();
  assert.equal(session.dialWork, active);
  assert.equal(state.dials.length, 1);
  state.probes.at(-1).reply();
  await flush();
  await mock.credentials.putRelay(slot, JSON.stringify({ v: 1, invite: { token: inviteToken, expiresAt: Date.now() + days },
    pending: { token: 'p'.repeat(43), reqId: 'q'.repeat(22) } }));
  change();
  await advance(500);
  assert.equal(state.dials.length, 1);
  assert.equal(epoch(), initial);
});

test('network changes preserve Relay 4429 and Director Retry-After deadlines', async t => {
  const { client, state, change, advance, dials } = await foregroundFixture(t, 'relay');
  state.refusal = 4429;
  change();
  await advance(500);
  assert.equal(state.dials.length, dials + 1);
  state.refusal = undefined;
  state.dropRelay();
  await flush();
  change();
  await advance(4000);
  change();
  await advance(999);
  assert.equal(state.dials.length, dials + 1);
  state.failCellOnce = 'close';
  relayNetwork.resolve = async () => ({ responseCode: 429, header: { 'Retry-After': '12' } });
  await advance(1);
  assert.equal(state.dials.length, dials + 2);
  change(false);
  await advance(11000);
  change();
  await advance(999);
  assert.equal(state.dials.length, dials + 2);
  await advance(1);
  assert.equal(state.dials.length, dials + 3);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(state.lanDials, 1);
});

test('LAN-only never speculates over Relay even with a valid lease', async t => {
  const { state, change, advance, dials } = await foregroundFixture(t, 'lan', { lan: true });
  state.trackLan = true;
  change();
  await advance(500);
  assert.equal(state.dials.length, dials);
  state.dropLan();
  await advance(10000);
  assert.equal(state.dials.length, dials);
  assert.ok(state.lanDials >= 3);
});

for (const store of ['route', 'lease']) {
  test('handover waits for an already issued ' + store + ' save across a second network change', async t => {
    const { mock, state, change, advance, epoch, initial, calls } = await foregroundFixture(t, 'auto', { lan: true });
    state.trackLan = true;
    const latch = Promise.withResolvers();
    const target = store === 'route' ? mock.catalog : mock.credentials;
    const method = store === 'route' ? 'put' : 'putRelay';
    const save = target[method].bind(target);
    let count = 0;
    t.mock.method(target, method, async (...args) => {
      count++;
      if (count === 1) await latch.promise;
      await save(...args);
    });
    if (store === 'route') state.endpoint = { ...route, cellUrl: nextCell, assignmentEpoch: 2 };
    change();
    await advance(500);
    assert.equal(count, 1);
    const announced = calls('runtime.clientCapabilities.update');
    change();
    await advance(500);
    assert.equal(epoch(), initial);
    assert.equal(count, 1);
    assert.equal(calls('runtime.clientCapabilities.update'), announced);
    latch.resolve();
    await flush();
    assert.equal(epoch(), initial + 1);
    assert.equal(calls('runtime.clientCapabilities.update'), announced + 1);
    assert.equal(mock.row().profile.relay.assignmentEpoch, state.endpoint.assignmentEpoch);
    if (store === 'route') assert.equal(count, 1);
  });
}

for (const delay of [200, 400]) {
  test('saved automatic host starts Relay after ' + delay + ' ms without retiring a slower working LAN', async t => {
    const { mock, client, state, advance, hostId, calls } = await foregroundFixture(t, 'auto', { lan: true });
    await client.disconnectAll();
    if (delay === 200) mock.catalog.pathMemory.clear();
    state.lanHang = false;
    state.trackLan = true;
    state.refusal = 4404;
    const announced = calls('runtime.clientCapabilities.update');
    const cold = mock.client();
    const opening = cold.connectSavedHosts();
    await flush();
    assert.equal(state.lanDials, 2);
    const slow = state.probes.at(-1);
    assert.equal(slow.mode, 'lan');
    await advance(delay - 1);
    assert.equal(state.dials.length, 0);
    await advance(1);
    assert.equal(state.dials.length, 1);
    await advance(1000);
    slow.reply();
    await opening;
    assert.equal(cold.getHostSnapshot(hostId).activeTransport, 'lan');
    assert.equal(calls('runtime.clientCapabilities.update'), announced + 1);
    assert.equal(state.confirmations, 0);
  });
}

test('saved Relay starts immediately and gives LAN a delayed chance, or releases it on explicit failure', async t => {
  const { mock, client, state, advance, hostId, dials } = await foregroundFixture(t);
  await client.disconnectAll();
  const saved = await PreferencesHostStore.open({});
  const cold = mock.client(saved);
  state.lanHang = false;
  state.lan = true;
  state.holdAttach = true;
  const opening = cold.connectSavedHosts();
  await flush();
  assert.equal(state.dials.length, dials + 1);
  assert.equal(state.lanDials, 1);
  await advance(199);
  assert.equal(state.lanDials, 1);
  await advance(1);
  await opening;
  assert.equal(cold.getHostSnapshot(hostId).activeTransport, 'lan');
  assert.equal(state.lanDials, 2);
  state.attach();
  await advance(10000);
  assert.equal(state.confirmations, 0);
  await cold.disconnectAll();
  state.holdAttach = false;
  state.refusal = 4404;
  // The first store still holds the independent pre-restart Relay hint.
  const again = mock.client();
  await again.connectSavedHosts();
  assert.equal(state.dials.length, dials + 2);
  assert.equal(state.lanDials, 3);
  assert.equal(again.getHostSnapshot(hostId).activeTransport, 'lan');
});

test('an unresponsive LAN no longer consumes ten seconds before a saved Relay can win', async t => {
  const { mock, client, state, advance, hostId, calls } = await foregroundFixture(t, 'auto', { lan: true });
  await client.disconnectAll();
  const cold = mock.client();
  const announced = calls('runtime.clientCapabilities.update');
  const opening = cold.connectSavedHosts();
  await flush();
  await advance(400);
  await opening;
  const next = cold.getHostSnapshot(hostId);
  assert.equal(next.activeTransport, 'relay');
  await advance(10000);
  assert.equal(cold.getHostSnapshot(hostId).connectionEpoch, next.connectionEpoch);
  assert.equal(state.confirmations, 1);
  assert.equal(calls('runtime.clientCapabilities.update'), announced + 1);
  assert.equal(state.installCalls.length, 1);
});

test('an unconfirmed invite or pending install never joins a slow LAN race', async t => {
  const { mock, client, state, advance } = await foregroundFixture(t, 'auto', { lan: true });
  await client.disconnectAll();
  await mock.credentials.putRelay(mock.row().credentialSlot, JSON.stringify({
    v: 1, invite: { token: inviteToken, expiresAt: Date.now() + days },
    pending: { token: 'p'.repeat(43), reqId: 'q'.repeat(22) }
  }));
  const cold = mock.client();
  const opening = cold.connectSavedHosts();
  await flush();
  await advance(9999);
  assert.equal(state.dials.length, 0);
  await cold.disconnectAll();
  await opening;
});

for (const duringPrepare of [false, true]) {
  test('#85408 canceled ' + (duringPrepare ? 'preparation' : 'selection') +
    ' read cannot delay the next foreground Relay or erase its lease', async t => {
    const { mock, client, state, advance, epoch, initial, dials } = await foregroundFixture(t, 'relay');
    const late = Promise.withResolvers();
    const get = mock.credentials.getRelay.bind(mock.credentials);
    let reads = 0;
    t.mock.method(mock.credentials, 'getRelay', key => ++reads === (duringPrepare ? 2 : 1) ? late.promise : get(key));
    const slot = mock.row().credentialSlot;
    client.onForeground();
    await advance(500);
    assert.equal(reads, duringPrepare ? 2 : 1);
    client.onBackground();
    client.onForeground();
    await advance(500);
    assert.equal(state.dials.length, dials + (duringPrepare ? 2 : 1));
    assert.ok(epoch() > initial);
    const fresh = epoch();
    const renewed = await get(slot);
    late.reject(Object.assign(new Error('stale read'), { code: 24000002 }));
    await advance(5000);
    assert.equal(epoch(), fresh);
    assert.equal(client.activeTransport, 'relay');
    assert.equal(await get(slot), renewed);
    assert.ok(await mock.credentials.get(slot));
    assert.equal(client.getHostSnapshot(client.activeHostId).fault, undefined);
  });
}

test('#85408 a late Relay keychain miss does not retire a healthy foreground LAN', async t => {
  const { mock, client, state, change, advance, epoch, initial } = await foregroundFixture(t, 'auto', { lan: true });
  state.trackLan = true;
  const late = Promise.withResolvers();
  const get = mock.credentials.getRelay.bind(mock.credentials);
  const slot = mock.row().credentialSlot;
  const original = await get(slot);
  const stale = t.mock.method(mock.credentials, 'getRelay', () => late.promise);
  change();
  await advance(500);
  assert.equal(stale.mock.callCount(), 1);
  client.onBackground();
  client.onForeground();
  await flush();
  state.probes.at(-1).reply();
  await flush();
  late.reject(new Error('stale lease read'));
  await advance(5000);
  assert.equal(client.activeTransport, 'lan');
  assert.equal(client.getHostSnapshot(client.activeHostId).fault, undefined);
  assert.equal(epoch(), initial);
  assert.equal(await get(slot), original);
  assert.equal(state.dials.length, 0);
});

test('route saves serialize, reject a retired generation, and never regress assignment epoch', async () => {
  const saving = Promise.withResolvers();
  const writes = [];
  const relay = new RelaySession(route, {}, {}, {}, async next => {
    writes.push(next.assignmentEpoch);
    if (next.assignmentEpoch === 3) await saving.promise;
  });
  let valid = true;
  const move = (epoch, current = () => true) => relay.move({ ...route, assignmentEpoch: epoch }, current);
  const first = move(3);
  await flush();
  const retired = assert.rejects(move(4, () => valid), { kind: 'peer_dropped' });
  const older = assert.rejects(move(2), { kind: 'route' });
  const last = move(5);
  valid = false;
  await flush();
  assert.deepEqual(writes, [3]);
  saving.resolve();
  await Promise.all([first, retired, older, last, relay.settled()]);
  assert.deepEqual(writes, [3, 5]);
  assert.equal(relay.endpoint.assignmentEpoch, 5);
});

test('AgentFeed keeps same-host rows read-only through reconnect until the new epoch returns its own snapshot', async t => {
  const { client, state, advance, calls, hostId } = await foregroundFixture(t);
  const snapshots = [];
  const feed = new AgentFeed(client, snapshot => snapshots.push(snapshot));
  feed.start();
  t.after(() => feed.stop());
  await flush();
  const row = snapshots.at(-1).rows[0];
  assert.equal(row.hostId, hostId);
  const before = snapshots.length;
  state.holdRows = true;
  client.onBackground();
  state.dropRelay();
  await flush();
  assert.equal(client.state, ConnectionState.Reconnecting);
  await assert.rejects(feed.markRead(row, row.time), { code: 'disconnected' });
  feed.refresh();
  assert.equal(calls('worktree.ps'), 1);
  client.onForeground();
  await advance(0);
  assert.equal(client.activeTransport, 'relay');
  assert.equal(calls('notifications.subscribe'), 2);
  assert.equal(calls('worktree.ps'), 2);
  await assert.rejects(feed.markRead(row, row.time), { code: 'disconnected' });
  assert.ok(snapshots.length > before);
  const stale = { ...row, status: 'unverifiable', paneKey: '', parentPaneKey: undefined,
    previewPairing: pairingScope(client.getHostSnapshot(hostId).profile) };
  assert.ok(stale.previewPairing);
  for (const snapshot of snapshots.slice(before)) {
    assert.deepEqual(snapshot.rows, [stale]);
    assert.deepEqual(snapshot.worktreeRows, [stale]);
  }
  await assert.rejects(feed.markRead(stale, row.time), { code: 'disconnected' });
  state.releaseRows({ snapshotId: 'fresh', worktrees: [] });
  await flush();
  assert.deepEqual(snapshots.at(-1).rows, []);
  await assert.rejects(feed.markRead({ ...stale, paneKey: row.paneKey }, row.time), { code: 'disconnected' });
});

test('AgentFeed retains read-only rows after 30 seconds and manual disconnect, and erases on unpair', async t => {
  const { client, state, advance } = await foregroundFixture(t);
  let snapshot;
  const feed = new AgentFeed(client, value => snapshot = value);
  feed.start();
  t.after(() => feed.stop());
  await flush();
  for (const expire of [true, false]) {
    client.onBackground();
    state.dropRelay();
    await flush();
    assert.equal(snapshot.rows.length, 1);
    if (expire) {
      await advance(30000);
      feed.refresh();
    } else {
      client.disconnect();
    }
    assert.equal(snapshot.rows.length, 1);
    assert.equal(snapshot.rows[0].status, 'unverifiable');
    assert.equal(snapshot.rows[0].paneKey, '');
    assert.deepEqual(snapshot.worktreeRows, snapshot.rows);
    await assert.rejects(feed.markRead(snapshot.rows[0], snapshot.rows[0].time), { code: 'disconnected' });
    client.onForeground();
    await flush();
  }
  await client.removeHost(snapshot.rows[0].hostId);
  assert.deepEqual(snapshot.rows, []);
  assert.deepEqual(snapshot.worktreeRows, []);
});

test('saved Relay session keeps reconnecting after the initial attempt reports the desktop offline', async t => {
  const mock = await fixture(t);
  const first = mock.client();
  const host = await first.pair(mock.pairingCode);
  first.disconnect();
  t.mock.timers.enable({ apis: ['setTimeout'] });
  mock.state.refusal = 4404;
  const client = mock.client();
  await assert.rejects(client.connect(host.hostId), { kind: 'offline' });
  assert.equal(client.state, ConnectionState.Reconnecting);
  const unobserve = client.observeConnection((state, error) => {
    assert.equal(state, ConnectionState.Reconnecting);
    assert.match(friendlyError(error, ''), /R05$/);
  });
  unobserve();
  mock.state.refusal = undefined;
  t.mock.timers.tick(10000);
  await flush();
  assert.equal(client.state, ConnectionState.Connected);
  assert.equal(client.activeTransport, 'relay');
});

test('rejects older and unsafe routes, distinguishes close codes, and bounds jittered backoff', async t => {
  for (const cellUrl of ['http://cell.example.test', 'https://cell.example.test/path', 'https://user@cell.example.test']) {
    assert.throws(() => updatedRoute(route, { ...route, cellUrl, assignmentEpoch: 2 }), { kind: 'route' });
  }
  assert.throws(() => updatedRoute(route, { ...route, cellUrl: nextCell }), { kind: 'route' });
  assert.throws(() => updatedRoute(route, { ...route, cellUrl: nextCell }, true), { kind: 'route' });
  assert.throws(() => updatedRoute(route, { ...route, assignmentEpoch: 0 }, true), { kind: 'route' });
  assert.throws(() => updatedRoute(route, route), { kind: 'route' });
  assert.equal(updatedRoute(route, { ...route }, true), route);

  const mock = await fixture(t);
  const credential = { kind: 'invite', token: inviteToken, expiresAt: Date.now() + 10000 };
  for (const [code, kind] of [[4401, 'invite_expired'], [4404, 'offline'], [4429, 'rate_limit']]) {
    mock.state.refusal = code;
    const transport = new RelayWebSocketTransport(route, credential, async () => assert.fail('Unexpected move'));
    await assert.rejects(transport.connect({ onFrame() {}, onClose() {} }, '{}'), { kind, nativeCode: code });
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

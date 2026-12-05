import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { once } from 'node:events';
import { setImmediate as flush } from 'node:timers/promises';
import { pathToFileURL } from 'node:url';
import nacl from 'tweetnacl';
import WebSocket, { WebSocketServer } from 'ws';
import * as clientModule from '../entry/src/main/ets/app/OrcaClientService.ets';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { LanWebSocketTransport } from '../entry/src/main/ets/transport/LanWebSocketTransport.ets';
import { desktopSession } from './desktop-wire.mjs';
import { relayNetwork } from './platform/websocket.mjs';

const scenarios = {
  'good-lan': { lan: 12, relay: 75 },
  'slow-lan': { lan: 180, relay: 35 },
  'lost-lan-status': { lan: null, relay: 35 },
  'relay-only': { lanCutoff: 30, relay: 35 },
  'slow-relay': { lan: 15, relay: 180 },
  'lan-relay-install-unavailable': { lan: 12, relay: 75, installRefusal: 'relay_unavailable' },
  'slow-relay-only': { lanCutoff: 30, relay: 180 },
  'both-down': { lanCutoff: 30, relayCutoff: 40 },
  'committed-then-cut': { lan: 100, relay: 28, cutAfterInstall: true }
};
const { OrcaClientService, PairingPathPolicy } = clientModule;
const strategies = PairingPathPolicy ? [PairingPathPolicy.LanFirst, PairingPathPolicy.FirstVerified] : ['lan-first'];
const route = {
  v: 1, directorUrl: 'https://director.pairing-fixture.invalid', cellUrl: 'https://cell.pairing-fixture.invalid',
  assignmentEpoch: 1, relayHostId: 'PairingFixture01', e2eeFraming: 2
};
const relayUrl = 'wss://' + new URL(route.cellUrl).host + '/v1/connect/' + route.relayHostId;
const resumeHash = token => createHash('sha256').update(token).digest('base64url');
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

function desktop(plan, sample) {
  const keys = nacl.box.keyPair.fromSecretKey(new Uint8Array(32).fill(1 + sample % 250));
  const ticket = 'synthetic-test-ticket';
  const invitation = Buffer.alloc(32, 33).toString('base64url');
  const state = { writes: [], statusRequests: [], interrupted: false, ticketAccepted: false };
  const offset = sample % 5 * 2;
  const makeOffer = endpoint => Buffer.from(JSON.stringify({
    v: 2, endpoint, scope: 'mobile', deviceToken: ticket,
    publicKeyB64: Buffer.from(keys.publicKey).toString('base64'),
    relay: { ...route, inviteToken: invitation, inviteExpiresAt: Date.now() + 120000 }
  })).toString('base64url');

  function attach(lane, peer) {
    let basis;
    let channel;
    let principal;
    let startedClosing = false;
    let gaveStatus = false;
    return frame => {
      if (startedClosing) return;
      if (lane === 'lan' && (plan.lanCutoff !== undefined || state.interrupted)) {
        startedClosing = true;
        setTimeout(() => peer.close(1011), (plan.lanCutoff ?? 12) + offset);
        return;
      }
      if (lane === 'relay' && basis === undefined) {
        const auth = JSON.parse(frame);
        assert.equal(auth.type, 'relay-auth');
        if (plan.relayCutoff !== undefined) {
          startedClosing = true;
          setTimeout(() => peer.close(4404), plan.relayCutoff + offset);
          return;
        }
        const invite = !state.install && auth.credential === invitation;
        const resume = !!state.install && resumeHash(auth.credential) === state.install.hash;
        if (!invite && !resume) return peer.close(4401);
        basis = invite ? 'invite' : 'resume';
        const lease = resume ? {
          acceptedCredentialVersion: 1, acceptedAs: 'current', resumeExpiresAt: state.install.receipt.resumeExpiresAt
        } : {};
        peer.send(JSON.stringify({ type: 'relay-hello', ok: true, credentialKind: basis,
          leaseExpiresAt: Date.now() + 120000, ...lease }));
        return;
      }
      if (!channel) {
        channel = desktopSession(JSON.parse(frame), keys, lane === 'relay' ? route.relayHostId : undefined);
        peer.send(JSON.stringify(channel.ready));
        return;
      }
      const request = JSON.parse(channel.open(frame));
      if (!principal) {
        assert.equal(request.type, 'e2ee_auth');
        assert.equal(request.transcriptHashB64, channel.authenticated.transcriptHashB64);
        const token = request.deviceToken;
        if (!(token === ticket && !state.ticketAccepted || token === state.newTicket)) {
          peer.send(channel.seal({ type: 'e2ee_error', error: { code: 'unauthorized' } }));
          return peer.close(4001);
        }
        principal = token;
        if (token === state.newTicket) state.ticketAccepted = true;
        peer.send(channel.seal(channel.authenticated));
        return;
      }
      assert.ok(request.deviceToken === principal);
      const respond = result => peer.send(channel.seal({ id: request.id, ok: true, result }));
      const params = request.params;
      switch (request.method) {
        case 'status.get':
          state.statusRequests.push(lane);
          if (plan[lane] !== null) {
            setTimeout(() => {
              gaveStatus = true;
              respond({ runtimeId: 'loopback-fixture', capabilities: ['pairing.ticket-exchange.v1'],
                pairedDeviceId: principal === state.newTicket ? 'test-device' : undefined });
            }, plan[lane] + offset);
          }
          break;
        case 'runtime.clientCapabilities.update':
          assert.ok(gaveStatus);
          respond({});
          break;
        case 'pairing.exchangeTicket':
          assert.ok(gaveStatus);
          state.writes.push(['exchange', lane]);
          state.newTicket = params.deviceToken;
          respond({ deviceId: 'test-device' });
          break;
        case 'pairing.provisionRelay': {
          assert.ok(gaveStatus);
          assert.notEqual(basis, 'resume');
          state.writes.push(['install', lane]);
          if (plan.installRefusal) {
            peer.send(channel.seal({ id: request.id, ok: false,
              error: { code: plan.installRefusal, message: 'Fixture Relay unavailable' } }));
            break;
          }
          const receipt = { v: 1, reqId: params.reqId, currentVersion: 1, resumeExpiresAt: Date.now() + 86400000,
            authorizationMode: lane === 'lan' ? 'authenticated-direct' : 'relay-basis' };
          state.install = { hash: params.newResumeTokenHash, receipt };
          if (plan.cutAfterInstall && !state.interrupted) {
            state.interrupted = true;
            peer.close(lane === 'lan' ? 1011 : 4408);
          } else {
            respond(receipt);
          }
          break;
        }
        case 'pairing.getEndpoints': {
          const result = { v: 1, relay: route };
          const receipt = state.install?.receipt;
          if (params.installReqId) {
            result.installStatus = receipt?.reqId === params.installReqId
              ? { v: 1, reqId: params.installReqId, state: 'committed', result: receipt }
              : { v: 1, reqId: params.installReqId, state: 'not-found' };
          }
          if (params.resumeConfirmReqId) {
            assert.equal(basis, 'resume');
            result.resumeConfirmation = { v: 1, reqId: params.resumeConfirmReqId, currentVersion: 1,
              acceptedAs: 'current', renewed: false, resumeExpiresAt: receipt.resumeExpiresAt };
          }
          respond(result);
          break;
        }
        default: assert.fail('Unexpected fixture RPC');
      }
    };
  }
  return { attach, makeOffer, state };
}

async function network(mode, mock) {
  relayNetwork.resolve = () => { throw new Error('The comparison has no external Director'); };
  if (mode === 'model') {
    relayNetwork.dial = (endpoint, _options, peer) => {
      assert.equal(endpoint, relayUrl);
      return { receive: mock.attach('relay', peer) };
    };
    const endpoint = 'ws://127.0.0.1:1/virtual';
    return {
      endpoint, async close() {}, makeTransport(address) {
        assert.equal(address, endpoint);
        let receive;
        let closed = false;
        return {
          type: 'lan',
          async connect(listener) {
            receive = mock.attach('lan', {
              send: frame => { if (!closed) queueMicrotask(() => listener.onFrame(frame)); },
              close: code => { if (!closed) queueMicrotask(() => listener.onClose(code, '')); }
            });
          },
          async send(frame) { if (!closed) receive(frame); },
          async close() { closed = true; }
        };
      }
    };
  }

  const server = new WebSocketServer({ host: '127.0.0.1', port: 0 });
  await once(server, 'listening');
  const base = 'ws://127.0.0.1:' + server.address().port;
  const endpoint = base + '/lan';
  server.on('connection', (socket, request) => {
    assert.ok(request.url === '/lan' || request.url === '/relay');
    socket.on('error', () => {});
    const receive = mock.attach(request.url === '/lan' ? 'lan' : 'relay', {
      send: frame => { if (socket.readyState === WebSocket.OPEN) socket.send(frame); },
      close: code => socket.close(code, 'fixture')
    });
    socket.on('message', frame => receive(frame.toString()));
  });
  relayNetwork.dial = (address, _options, peer) => {
    assert.equal(address, relayUrl);
    const socket = new WebSocket(base + '/relay');
    const queued = [];
    socket.on('open', () => queued.splice(0).forEach(frame => socket.send(frame)));
    socket.on('message', frame => peer.send(frame.toString()));
    socket.on('error', () => peer.close(1006, 'fixture'));
    socket.on('close', (code, reason) => peer.close(code, reason.toString()));
    return {
      receive(frame) {
        if (socket.readyState === WebSocket.OPEN) socket.send(frame);
        else if (socket.readyState === WebSocket.CONNECTING) queued.push(frame);
      },
      close: () => socket.close()
    };
  };
  return {
    endpoint,
    makeTransport(address) {
      assert.equal(address, endpoint);
      return new LanWebSocketTransport(address);
    },
    async close() {
      for (const socket of server.clients) socket.terminate();
      await new Promise(resolve => server.close(resolve));
    }
  };
}

function memoryStores() {
  const rows = new Map();
  const pins = new Set();
  const attempts = new Map();
  const relay = new Map();
  const device = new Map();
  const writes = { catalog: 0, device: 0 };
  return {
    writes,
    catalog: {
      list: () => [...rows.values()], version: key => pins.has(key) ? 2 : 1,
      async put(row) { writes.catalog++; rows.set(row.profile.hostId, row); },
      async latchV2(key) { pins.add(key); }
    },
    credentials: {
      async get(slot) { return device.get(slot); },
      async put(slot, token) { writes.device++; device.set(slot, token); },
      async getPairing(id) { return attempts.get(id); },
      async putPairing(id, attempt) { attempts.set(id, attempt); },
      async getRelay(slot) { return relay.get(slot); },
      async putRelay(slot, value) { relay.set(slot, value); }
    }
  };
}

async function virtualTime(work) {
  const real = { setTimeout, clearTimeout, now: Date.now };
  const tasks = new Map();
  let now = 1_800_000_000_000;
  let id = 0;
  globalThis.setTimeout = (callback, ms = 0) => {
    tasks.set(++id, { time: now + ms, callback });
    return id;
  };
  globalThis.clearTimeout = timer => tasks.delete(timer);
  Date.now = () => now;
  try {
    let done = false;
    const result = work(Date.now).finally(() => { done = true; });
    result.catch(() => {});
    while (!done) {
      await flush();
      if (done) break;
      const next = [...tasks].sort((a, b) => a[1].time - b[1].time)[0];
      assert.ok(next && next[1].time - 1_800_000_000_000 < 300000, 'Virtual comparison stopped making progress');
      tasks.delete(next[0]);
      now = next[1].time;
      next[1].callback();
    }
    return await result;
  } finally {
    globalThis.setTimeout = real.setTimeout;
    globalThis.clearTimeout = real.clearTimeout;
    Date.now = real.now;
  }
}

function errorCode(error) {
  return error.kind ? 'relay/' + error.kind : 'rpc/' + (error.code ?? 'unexpected');
}

async function trial(mode, policy, plan, sample, now) {
  const mock = desktop(plan, sample);
  const link = await network(mode, mock);
  const stores = memoryStores();
  const makeClient = () => new OrcaClientService(stores.catalog, stores.credentials, new SystemRandom(),
    link.makeTransport, undefined, policy);
  const code = mock.makeOffer(link.endpoint);
  let client = makeClient();
  let recoveredFrom;
  let error;
  let host;
  const start = now();
  try {
    try {
      host = await client.pair(code);
    } catch (fault) {
      if (mock.state.interrupted) {
        recoveredFrom = errorCode(fault);
        assert.equal(client.listHosts().length, 0);
        client.disconnectAll();
        await pause(30);
        client = makeClient();
        try { host = await client.pair(code); } catch (retryFault) { error = errorCode(retryFault); }
      } else {
        error = errorCode(fault);
      }
    }
    const elapsed = now() - start;
    const exchange = mock.state.writes.filter(([kind]) => kind === 'exchange');
    const install = mock.state.writes.filter(([kind]) => kind === 'install');
    const duplicate = [exchange.length, install.length, stores.writes.device, stores.writes.catalog]
      .some(count => count > 1);
    const writeLane = exchange[0]?.[1];
    assert.equal(install[0]?.[1], writeLane, 'A losing path wrote credentials');
    assert.equal(duplicate, false, 'A write was repeated');
    assert.equal(client.listHosts().length, host ? 1 : 0);
    assert.equal(stores.writes.device, host ? 1 : 0);
    if (host) assert.ok(writeLane && install.length === 1);
    if (plan.installRefusal) assert.equal(mock.state.install, undefined);
    if (plan.relayCutoff) assert.equal(mock.state.writes.length, 0);
    return { elapsed, ok: !!host, error, recoveredFrom, duplicate, writeLane, statusPaths: mock.state.statusRequests };
  } finally {
    client.disconnectAll();
    await link.close();
    delete relayNetwork.dial;
    delete relayNetwork.resolve;
  }
}

export async function comparePairing(mode, samples, onlyScenario) {
  assert.ok(mode === 'model' || mode === 'loopback');
  assert.ok(Number.isInteger(samples) && samples >= 1);
  assert.ok(onlyScenario === undefined || Object.hasOwn(scenarios, onlyScenario), 'Unknown scenario');
  const results = [];
  for (const [scenario, plan] of Object.entries(scenarios)) {
    if (onlyScenario !== undefined && scenario !== onlyScenario) continue;
    for (let sample = 0; sample < samples; sample++) {
      const order = sample % 2 ? strategies.toReversed() : strategies;
      for (const policy of order) {
        const run = now => trial(mode, policy, plan, sample, now);
        const result = mode === 'model' ? await virtualTime(run) : await run(() => performance.now());
        results.push({ scenario, policy, ...result });
      }
    }
  }
  return results;
}

function countBy(values) {
  const counts = new Map();
  for (const value of values.filter(Boolean)) counts.set(value, (counts.get(value) ?? 0) + 1);
  return [...counts].map(([code, count]) => `${code}=${count}`).join(', ') || '-';
}

function percentile(values, p) {
  if (values.length === 0) return '-';
  return values.toSorted((a, b) => a - b)[Math.ceil(p * values.length) - 1].toFixed(1);
}

function printResults(mode, samples, results) {
  console.log(`${mode}, ${samples} samples per scenario and policy, milliseconds`);
  console.log('| Scenario | Policy | Success | Success P50 / P95 | Failure P50 / P95 | Failure / recovered from | LAN / Relay write wins | Duplicate trials |');
  console.log('|---|---|---:|---:|---:|---|---|---:|');
  for (const scenario of new Set(results.map(row => row.scenario))) {
    for (const policy of strategies) {
      const set = results.filter(row => row.scenario === scenario && row.policy === policy);
      const success = set.filter(row => row.ok).map(row => row.elapsed);
      const failure = set.filter(row => !row.ok).map(row => row.elapsed);
      const times = values => `${percentile(values, 0.5)} / ${percentile(values, 0.95)}`;
      const errors = countBy(set.map(row => row.error ?? row.recoveredFrom));
      const wins = countBy(set.map(row => row.writeLane));
      console.log(`| ${scenario} | ${policy} | ${success.length}/${samples} | ${times(success)} | ${times(failure)} | ${errors} | ${wins} | ${set.filter(row => row.duplicate).length} |`);
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [mode = 'model', count = mode === 'model' ? '30' : '8', scenario] = process.argv.slice(2);
  const samples = Number(count);
  printResults(mode, samples, await comparePairing(mode, samples, scenario));
}

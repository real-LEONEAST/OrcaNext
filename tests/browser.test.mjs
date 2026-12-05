import assert from 'node:assert/strict';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';
import { crc32, deflateSync, inflateSync } from 'node:zlib';
import test from 'node:test';
import nacl from 'tweetnacl';
import { WebSocketServer } from 'ws';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { BROWSER_SCREENCAST, browserFrameImageBytes, readBrowserBridgeFrame,
  readBrowserFrame } from '../entry/src/main/ets/rpc/BrowserProtocol.ets';
import { browserAddress } from '../entry/src/main/ets/rpc/BrowserRpc.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState, HostSession } from '../entry/src/main/ets/session/HostSession.ets';
import { LanWebSocketTransport } from '../entry/src/main/ets/transport/LanWebSocketTransport.ets';
import { browserGeometry, browserPoint, browserWheelDelta } from '../entry/src/main/ets/ui/models/BrowserViewport.ets';
import { desktopSession } from './desktop-wire.mjs';

const WORKTREE = 'fixture-tree';
const PAGE = 'fixture-page';
const METADATA = { deviceWidth: 1600, deviceHeight: 960, pageScaleFactor: 2, zoomFactor: 1.25,
  imageWidth: 1, imageHeight: 1, scrollOffsetY: 900 };

function png(pixel) {
  const chunk = (type, data) => {
    const output = Buffer.alloc(12 + data.length);
    output.writeUInt32BE(data.length);
    output.write(type, 4);
    data.copy(output, 8);
    output.writeUInt32BE(crc32(output.subarray(4, -4)), output.length - 4);
    return output;
  };
  const size = Buffer.alloc(13);
  size.writeUInt32BE(1, 0);
  size.writeUInt32BE(1, 4);
  size[8] = 8;
  size[9] = 2;
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', size),
    chunk('IDAT', deflateSync(Buffer.from([0, ...pixel]))), chunk('IEND', Buffer.alloc(0))]);
}

const red = png([230, 15, 0]);
const blue = png([0, 15, 230]);

function binary(seq, image = red, metadata = METADATA, format = 2) {
  const json = Buffer.from(JSON.stringify(metadata));
  const header = Buffer.alloc(16);
  header.set([0x62, 1, 1, format]);
  header.writeUInt32LE(seq, 4);
  header.writeUInt32LE(json.length, 8);
  return Buffer.concat([header, json, image]);
}

function pixel(frame) {
  const bytes = Buffer.from(browserFrameImageBytes(frame));
  assert.equal(bytes.readUInt32BE(16), 1);
  assert.equal(bytes.readUInt32BE(20), 1);
  assert.equal(bytes.toString('ascii', 37, 41), 'IDAT');
  return [...inflateSync(bytes.subarray(41, 41 + bytes.readUInt32BE(33))).subarray(1)];
}

function viewer() {
  const events = [];
  const frames = [];
  const errors = [];
  return { events, frames, errors, observer: {
    onEvent: event => events.push(event), onFrame: frame => frames.push(frame), onError: error => errors.push(error)
  } };
}

async function until(read) {
  const end = Date.now() + 5000;
  while (!read() && Date.now() < end) await delay(5);
  const result = read();
  assert.ok(result, 'expected fixture event');
  return result;
}

async function fixture(t, options = {}) {
  const server = new WebSocketServer({ host: '127.0.0.1', port: 0 });
  await once(server, 'listening');
  const key = nacl.box.keyPair();
  const ticket = Buffer.from(nacl.randomBytes(16)).toString('hex');
  const requests = [];
  const casts = [];
  const failures = [];
  let latest;
  const tab = { id: 'workspace-tab', type: 'browser', title: 'Loopback fixture', isActive: true,
    browserPageId: PAGE, url: 'https://fixture.invalid/' };
  const published = [tab];
  server.on('connection', socket => {
    let channel;
    let legacyKey;
    let authenticated = false;
    latest = socket;
    socket.on('message', wire => {
      try {
        if (!channel) {
          const hello = JSON.parse(wire);
          if (options.legacy && hello.v === 2) return socket.close(4001, 'Legacy hello only');
          if (hello.v !== 2) legacyKey = nacl.box.before(Buffer.from(hello.publicKeyB64, 'base64'), key.secretKey);
          channel = desktopSession(hello, key);
          socket.send(JSON.stringify(channel.ready));
          return;
        }
        const request = JSON.parse(channel.open(wire.toString()));
        const send = value => socket.send(channel.seal(value));
        if (!authenticated) {
          assert.equal(request.type, 'e2ee_auth');
          assert.equal(request.deviceToken, ticket);
          authenticated = true;
          return send(channel.authenticated);
        }
        assert.equal(request.deviceToken, ticket);
        const { method, params } = request;
        requests.push(request);
        const ok = (result, streaming = false) => send({ id: request.id, ok: true, streaming, result });
        const error = code => send({ id: request.id, ok: false, error: { code, message: 'Fixture refusal' } });
        if (method === 'browser.screencast') {
          if (options.refuse) return error('method_not_found');
          const subscriptionId = `browser-screencast:${params.page}:${casts.length + 1}`;
          const event = value => ok(value, true);
          casts.push({ params, subscriptionId, event, retired: false,
            ready: (page = params.page) => event({ type: 'ready', subscriptionId, browserPageId: page,
              frameAck: options.noCredit ? undefined : true, format: 'jpeg', tab: { ...tab, browserPageId: page } }),
            binary: value => {
              if (channel.sealBinary) {
                socket.send(channel.sealBinary(value));
              } else {
                // Legacy E2EE uses the same nonce and secretbox framing for binary.
                const nonce = nacl.randomBytes(24);
                socket.send(Buffer.concat([nonce, nacl.secretbox(value, nonce, legacyKey)]));
              }
            } });
          return;
        }
        if (method === 'browser.screencast.unsubscribe') {
          const closing = casts.find(cast => cast.subscriptionId === params.subscriptionId);
          assert.ok(closing);
          closing.release = () => {
            closing.retired = true;
            closing.event({ type: 'end', subscriptionId: closing.subscriptionId });
            ok({ unsubscribed: true });
          };
          if (!options.deferTeardown) closing.release();
          return;
        }
        switch (method) {
          case 'status.get':
            return ok({ runtimeId: 'fixture-runtime', capabilities: options.refuse ? [] : [BROWSER_SCREENCAST] });
          case 'runtime.clientCapabilities.update': return ok(params);
          case 'session.tabs.list': return ok({ worktree: WORKTREE, publicationEpoch: 'fixture-publication',
            snapshotVersion: published.length, activeTabId: published.at(-1).id, activeTabType: 'browser', tabs: published });
          case 'browser.tabCreate':
            published.push({ ...tab, id: 'new-tab', browserPageId: 'new-page', url: 'about:blank' });
            return ok({ browserPageId: 'new-page' });
          case 'browser.screencast.ack': return ok({ credited: true });
          case 'browser.goto': return ok({ url: params.url });
          case 'browser.pagePromptAnswer': return ok({ result: 'answered' });
          default:
            if (['browser.mouseClick', 'browser.mouseWheel', 'browser.back', 'browser.forward', 'browser.reload',
              'browser.stop', 'browser.keypress', 'browser.keyboardInsertText', 'browser.dialogAccept',
              'browser.dialogDismiss'].includes(method)) return ok({});
            return error('unknown_method');
        }
      } catch (error) {
        failures.push(error);
        socket.close(1011, 'Fixture validation failed');
      }
    });
  });
  const random = new SystemRandom();
  let framingVersion = 1;
  const session = new HostSession({ endpoint: `ws://127.0.0.1:${server.address().port}`,
    publicKeyB64: Buffer.from(key.publicKey).toString('base64'), deviceToken: ticket },
  endpoint => new LanWebSocketTransport(endpoint), {
    version: () => framingVersion, latchV2: async () => { framingVersion = 2; }
  }, random);
  t.after(async () => {
    session.disconnect();
    for (const socket of server.clients) socket.terminate();
    await new Promise(resolve => server.close(resolve));
    assert.deepEqual(failures, []);
  });
  await session.start(options.automatic === true, async connection => {
    assert.equal((await connection.call('status.get')).runtimeId, 'fixture-runtime');
  });
  const runtime = new RuntimeRpc(session, random);
  return { session, runtime, requests, casts, disconnect: () => latest.terminate(),
    view: (page, view, pagePrompts = true) => runtime.browser.view(WORKTREE, page, session.connectionEpoch,
      pagePrompts, view.observer) };
}

test('browser v1 and the documented bridge frame preserve pixels, sequence and metadata', () => {
  const frame = readBrowserFrame(Buffer.concat([Buffer.alloc(8), binary(17)]).subarray(8));
  assert.equal(frame.seq, 17);
  assert.deepEqual(frame.metadata, METADATA);
  assert.deepEqual(pixel(frame), [230, 15, 0]);
  assert.equal(readBrowserFrame(binary(1, Buffer.from([0xff, 0xd8, 0xff, 0xd9]), {}, 1)).format, 'jpeg');
  assert.equal(readBrowserFrame(binary(1).subarray(0, 16)), undefined);
  assert.equal(readBrowserFrame(binary(1, red, null)), undefined);
  const bad = binary(1);
  bad.writeUInt32LE(1, 12);
  assert.equal(readBrowserFrame(bad), undefined);
  bad[0] = 0x74;
  assert.equal(readBrowserFrame(bad), undefined);
  assert.equal(readBrowserFrame(binary(1, Buffer.alloc(2 * 1024 * 1024 + 1))), undefined);
  const bridge = { type: 'event', seq: 888, binary: { b64: blue.toString('base64'), frameSeq: 7,
    metadata: METADATA, format: 'png' } };
  assert.equal(readBrowserBridgeFrame(bridge).seq, 7);
  assert.deepEqual(pixel(readBrowserBridgeFrame(bridge)), [0, 15, 230]);
  bridge.binary.b64 = '!!!!';
  assert.equal(readBrowserBridgeFrame(bridge), undefined);
});

test('browser coordinates use the visible raster fit, local zoom and host CSS scale', () => {
  const metadata = { ...METADATA, imageWidth: 800, imageHeight: 480 };
  const pane = { width: 400, height: 600 };
  const image = { width: 800, height: 480 };
  const normal = browserGeometry(pane, image, metadata, 1);
  assert.deepEqual(normal, { left: 0, top: 180, width: 400, height: 240, cssWidth: 640, cssHeight: 384 });
  assert.equal(browserPoint(normal, { x: 200, y: 179 }), undefined);
  assert.deepEqual(browserPoint(normal, { x: 100, y: 240 }), { x: 160, y: 96 });
  const zoomed = browserGeometry(pane, image, metadata, 2);
  assert.deepEqual(browserPoint(zoomed, { x: 100, y: 240 }), { x: 240, y: 144 });
  assert.deepEqual(browserWheelDelta(zoomed, 20, -30), { x: -16, y: 24 });
  const legacy = browserGeometry(pane, image, { deviceWidth: NaN, zoomFactor: 0 }, 1);
  assert.deepEqual(browserPoint(legacy, { x: 100, y: 240 }), { x: 200, y: 120 });
});

test('address entry admits web navigation without activating external schemes or embedded credentials', () => {
  assert.equal(browserAddress('example.invalid/docs'), 'https://example.invalid/docs');
  assert.equal(browserAddress('http://127.0.0.1:8123/'), 'http://127.0.0.1:8123/');
  assert.equal(browserAddress('about:blank'), 'about:blank');
  for (const input of ['file:///a', 'chrome://settings', 'orca://pair?code=a', 'https://a:b@host.invalid',
    'data:text/html,hi', 'javascript:alert(1)', 'javascript:42', 'https://a.invalid/\npage']) {
    assert.equal(browserAddress(input), '', input);
  }
});

test('paired mock publishes browser tabs, streams a drawable frame and verifies manual RPC parameters', async t => {
  const host = await fixture(t);
  const { runtime, session, requests } = host;
  const tabs = await runtime.listTabs('id:' + WORKTREE);
  assert.equal(tabs.tabs[0].browserPageId, PAGE);
  assert.equal(await runtime.browser.createTab(WORKTREE, session.connectionEpoch), 'new-page');
  assert.equal((await runtime.listTabs('id:' + WORKTREE)).tabs[1].browserPageId, 'new-page');
  assert.deepEqual(requests.find(r => r.method === 'browser.tabCreate').params, {
    worktree: 'id:' + WORKTREE, url: 'about:blank', activate: true, waitForRegistration: true, navigation: 'caller'
  });
  const view = viewer();
  assert.throws(() => runtime.browser.view(WORKTREE, '', session.connectionEpoch, false, view.observer),
    { code: 'browser_scope' });
  const cast = host.view(tabs.tabs[0].browserPageId, view);
  const stream = await until(() => host.casts[0]);
  assert.equal(stream.params.frameAck, 1);
  assert.equal(stream.params.pagePrompts, 1);
  await assert.rejects(cast.click(10, 20), { code: 'disconnected' });
  stream.binary(binary(45));
  stream.ready();
  stream.binary(binary(1));
  stream.binary(binary(2));
  stream.binary(binary(4, blue));
  stream.binary(binary(4));
  await until(() => view.frames.length === 3);
  assert.deepEqual(view.frames.map(pixel), [[230, 15, 0], [230, 15, 0], [0, 15, 230]]);
  await until(() => requests.some(r => r.method === 'browser.screencast.ack' && r.params.seq === 4));
  assert.deepEqual(requests.filter(r => r.method === 'browser.screencast.ack').map(r => r.params), [
    { subscriptionId: stream.subscriptionId, seq: 1 }, { subscriptionId: stream.subscriptionId, seq: 4 }
  ]);

  await cast.click(34, 58);
  await cast.scroll(34, 58, 0, 72);
  await cast.insert('手机输入');
  await cast.keypress('Enter');
  await assert.rejects(cast.navigate('file:///fixture'), { code: 'browser_address' });
  await cast.navigate('https://next.invalid/');
  for (const nav of ['back', 'forward', 'reload', 'stop']) await cast.navigation(nav);
  const targets = requests.filter(r => r.params?.page === PAGE);
  assert.ok(targets.every(r => r.params.worktree === 'id:' + WORKTREE));
  const fields = method => {
    const { page, worktree, ...rest } = targets.find(r => r.method === method).params;
    return rest;
  };
  assert.deepEqual(fields('browser.mouseClick'), { x: 34, y: 58, button: 'left', fileChooserRefusal: 1 });
  assert.deepEqual(fields('browser.mouseWheel'), { x: 34, y: 58, dx: 0, dy: 72 });
  assert.deepEqual(fields('browser.keyboardInsertText'), { text: '手机输入' });
  assert.deepEqual(fields('browser.keypress'), { key: 'Enter' });
  assert.deepEqual(fields('browser.goto'), { url: 'https://next.invalid/' });

  stream.event({ type: 'dialog', dialogType: 'prompt', message: 'Fixture dialog' });
  const dialog = await until(() => view.events.find(event => event.type === 'dialog'));
  await cast.answerDialog(dialog, true, 'Answer');
  assert.deepEqual(requests.find(r => r.method === 'browser.dialogAccept').params,
    { worktree: 'id:' + WORKTREE, page: PAGE, text: 'Answer' });
  stream.event({ type: 'pagePrompt', request: { requestId: 'permission', kind: 'site-permission',
    details: { origin: 'https://fixture.invalid', permissions: ['camera'] } } });
  const prompt = await until(() => view.events.find(event => event.type === 'pagePrompt'));
  await cast.answerPrompt(prompt, 'block');
  assert.deepEqual(requests.find(r => r.method === 'browser.pagePromptAnswer').params,
    { requestId: 'permission', answer: 'block' });
  stream.event({ type: 'pagePromptClosed', requestId: 'permission' });
  await until(() => view.events.find(event => event.type === 'pagePromptClosed'));
  await assert.rejects(cast.answerPrompt(prompt, 'allow'), { code: 'browser_prompt' });
  await cast.close();
  assert.ok(stream.retired);
  assert.deepEqual(view.errors, []);
});

test('late ready is released before replacement and no old frame or command reaches the next tab', async t => {
  const host = await fixture(t, { deferTeardown: true });
  const old = viewer();
  const first = host.view(PAGE, old);
  const previous = await until(() => host.casts[0]);
  const skipped = viewer();
  host.view('skipped-page', skipped);
  const next = viewer();
  const replacement = host.view('next-page', next);
  previous.ready();
  previous.binary(binary(99, red));
  await until(() => previous.release);
  assert.equal(host.casts.length, 1);
  assert.deepEqual(old.events, []);
  assert.deepEqual(old.frames, []);
  previous.release();
  const stream = await until(() => host.casts[1]);
  assert.equal(stream.params.page, 'next-page');
  assert.deepEqual(skipped.events, []);
  stream.ready();
  stream.binary(binary(1, blue));
  await until(() => next.frames.length);
  assert.deepEqual(next.frames.map(pixel), [[0, 15, 230]]);
  await assert.rejects(first.keypress('Enter'), { code: 'disconnected' });
  const finished = replacement.close();
  await until(() => stream.release);
  stream.release();
  await finished;
});

test('old host without credit still renders and unsupported RPC leaves the pairing available', async t => {
  const old = await fixture(t, { noCredit: true, legacy: true });
  assert.equal(old.session.e2eeVersion, 1);
  const view = viewer();
  const cast = old.view(PAGE, view, false);
  const stream = await until(() => old.casts[0]);
  assert.equal(Object.hasOwn(stream.params, 'pagePrompts'), false);
  stream.ready();
  stream.binary(binary(1));
  stream.event({ type: 'event', binary: { b64: blue.toString('base64'), frameSeq: 2, metadata: METADATA,
    format: 'png' } });
  await until(() => view.frames.length === 2);
  await cast.close();
  assert.deepEqual(view.frames.map(pixel), [[230, 15, 0], [0, 15, 230]]);
  assert.ok(!old.requests.some(r => r.method === 'browser.screencast.ack'));

  const unsupported = await fixture(t, { refuse: true });
  assert.deepEqual((await unsupported.runtime.status()).capabilities, []);
  const refused = viewer();
  const unavailable = unsupported.view(PAGE, refused);
  await until(() => refused.errors.length);
  assert.equal(refused.errors[0].code, 'method_not_found');
  await unavailable.close();
  assert.equal(unsupported.session.state, ConnectionState.Connected);
});

test('mismatched ready and old epochs cannot dispatch a frame or page operation', async t => {
  const host = await fixture(t, { automatic: true });
  const epoch = host.session.connectionEpoch;
  const refused = viewer();
  host.view(PAGE, refused);
  const stream = await until(() => host.casts[0]);
  stream.ready('other-page');
  stream.binary(binary(1));
  await until(() => stream.retired);
  assert.equal(refused.errors[0].code, 'protocol');
  assert.deepEqual(refused.frames, []);

  const initial = viewer();
  const old = host.view(PAGE, initial);
  const before = await until(() => host.casts[1]);
  before.ready();
  before.binary(binary(55));
  await until(() => initial.frames.length);
  host.disconnect();
  await until(() => initial.errors.length);
  await until(() => host.session.state === ConnectionState.Connected && host.session.connectionEpoch !== epoch);
  assert.throws(() => host.runtime.browser.view(WORKTREE, PAGE, epoch, false, initial.observer), { code: 'disconnected' });
  await assert.rejects(old.insert('old input'), { code: 'disconnected' });
  await delay(50);
  assert.equal(host.casts.length, 2, 'a hidden or unsupported view may not replay');
  const restored = viewer();
  const active = host.view(PAGE, restored);
  const after = await until(() => host.casts[2]);
  after.ready();
  after.binary(binary(1, blue));
  await until(() => restored.frames.length);
  assert.deepEqual(restored.frames.map(pixel), [[0, 15, 230]]);
  assert.equal(initial.frames.length, 1);
  await active.close();
});

test('changing computers isolates identical browser page ids while the old host is still releasing', async t => {
  const first = await fixture(t, { deferTeardown: true });
  const second = await fixture(t);
  const previous = viewer();
  const left = first.view(PAGE, previous);
  const leftWire = await until(() => first.casts[0]);
  leftWire.ready();
  leftWire.binary(binary(1, red));
  await until(() => previous.frames.length);
  const finishing = left.close();

  const current = viewer();
  const right = second.view(PAGE, current);
  const rightWire = await until(() => second.casts[0]);
  assert.equal(rightWire.subscriptionId, leftWire.subscriptionId);
  rightWire.ready();
  leftWire.binary(binary(2, red));
  rightWire.binary(binary(1, blue));
  await until(() => current.frames.length);
  assert.deepEqual(current.frames.map(pixel), [[0, 15, 230]]);
  assert.equal(previous.frames.length, 1);
  await right.click(17, 25);
  assert.ok(second.requests.some(request => request.method === 'browser.mouseClick'));
  assert.ok(!first.requests.some(request => request.method === 'browser.mouseClick'));
  await right.close();
  await until(() => leftWire.release);
  leftWire.release();
  await finishing;
});

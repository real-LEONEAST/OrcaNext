import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { DEFAULT_KEYS, parseKeys, keyBytes, isTerminalReply } from '../entry/src/main/ets/ui/models/TerminalKeys.ets';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { TerminalStreamDecoder } from '../entry/src/main/ets/rpc/TerminalStream.ets';

const root = new URL('../entry/src/main/resources/rawfile/terminal/', import.meta.url);
const { Terminal } = createRequire(root)('./xterm.js');
const script = readFileSync(new URL('terminal.js', root), 'utf8');
const esc = '\x1b';

// Run the packaged parser and screen buffers. Only replace DOM attachment and geometry.
function screen() {
  const calls = [];
  const window = { terminalNative: new Proxy({}, { get: (_, method) => (...args) => calls.push([method, ...args]) }) };
  const events = {};
  window.addEventListener = (event, fn) => { events[event] = fn; };
  window.visualViewport = { height: 262, scale: 1, addEventListener(event, fn) { events['visual-' + event] = fn; } };
  let term;
  class Screen extends Terminal {
    open() {
      term = this;
      Object.defineProperty(this, 'textarea', { value: { setAttribute() {} } });
    }
    attachCustomKeyEventHandler() {}
  }
  const container = { clientWidth: 360, clientHeight: 250, style: {} };
  runInNewContext(script, {
    Terminal: Screen, window, document: { getElementById: () => container },
    FitAddon: { FitAddon: class {
      activate() {}
      dispose() {}
      proposeDimensions() {
        const limit = parseFloat(container.style.maxHeight.slice(5)) - 12;
        const height = Math.min(container.clientHeight, limit || Infinity);
        return { cols: Math.floor(container.clientWidth / 9), rows: Math.floor(height / 20) };
      }
    } },
    ResizeObserver: class { constructor(fn) { events.native = fn; } observe() {} }, requestAnimationFrame: callback => callback()
  });
  return { api: window.orcaTerminal, term, calls, container, events, visual: window.visualViewport };
}

const size = { cols: 40, rows: 12 };
test('keyboard open and close converge across visual and native resizes without double subtraction', () => {
  const { calls, container, events, visual } = screen();
  visual.height = 182;
  events['visual-resize']();
  assert.deepEqual(calls.at(-1), ['viewport', 40, 8]);
  container.clientHeight = 170;
  events.native();
  assert.deepEqual(calls.at(-1), ['viewport', 40, 8]);
  visual.height = 262;
  events['visual-resize']();
  container.clientHeight = 250;
  events.resize();
  assert.deepEqual(calls.at(-1), ['viewport', 40, 12]);
  const count = calls.length;
  container.clientHeight = 0;
  events.native();
  assert.equal(calls.length, count);
});

test('Kitty queries and mode changes stay silent while VT restore cursor and DSR still work', async () => {
  const { api, term, calls } = screen();
  await api.reset(9, size, '');
  const replies = [];
  term.onData(data => replies.push(data));
  await api.write(9, `${esc}[2;3H${esc}[s${esc}[4;5H${esc}[?u${esc}[>1u${esc}[=3;1u${esc}[?u${esc}[<u`, false);
  assert.deepEqual(replies, []);
  await api.write(9, `${esc}[u${esc}[6n`, false);
  assert.deepEqual(calls.at(-1), ['reply', 9, `${esc}[2;3R`]);
  assert.equal(isTerminalReply(`${esc}[?1u`), false);
});

test('offline xterm renders split SGR, cursor addressing, alternate screen and ordered resize', async () => {
  const { api, term, calls, container } = screen();
  assert.deepEqual(calls.shift(), ['viewport', 40, 12]);
  container.clientWidth = 450;
  api.measure();
  assert.deepEqual(calls.shift(), ['viewport', 50, 12]);
  await api.reset(1, size, 'shell> ');
  api.write(1, `${esc}[?1049h${esc}[?1h${esc}[2J${esc}[4;7H${esc}[3`, true);
  await api.write(1, `1mX${esc}[0m`, true);
  assert.equal(term.buffer.active.type, 'alternate');
  const cell = term.buffer.active.getLine(3).getCell(6);
  assert.equal(cell.getChars(), 'X');
  assert.equal(cell.getFgColor(), 1);
  assert.equal(term.buffer.active.cursorX, 7);
  assert.deepEqual(calls.filter(c => c[0] === 'cursorMode'), [['cursorMode', 1, false], ['cursorMode', 1, true]]);
  await api.write(1, `${esc}[?1l${esc}[?1049l`, false);
  assert.equal(term.buffer.active.type, 'normal');
  assert.equal(term.buffer.active.getLine(0).translateToString(true), 'shell> ');
  await api.resize(1, { cols: 50, rows: 14 });
  assert.deepEqual([term.cols, term.rows], [50, 14]);
  assert.equal(calls.filter(c => c[0] === 'applied').length, 2);
});

test('replay and stale streams stay silent, OSC and HTML remain inert, live DSR is scoped', async () => {
  const a = screen(), b = screen();
  await b.api.reset(1, size, 'second');
  await a.api.reset(2, size, `${esc}[6n`);
  await a.api.reset(1, size, 'stale');
  await a.api.write(1, 'stale', true);
  await a.api.resize(1, { cols: 60, rows: 18 });
  const text = `${esc}]52;c;YQ==\x07${esc}]8;;javascript:alert(1)\x07<img onerror=bad>${esc}]8;;\x07中文`;
  await a.api.write(2, text, true);
  assert.equal(a.term.cols, 40);
  assert.equal(a.term.buffer.active.getLine(0).translateToString(true), '<img onerror=bad>中文');
  assert.equal(b.term.buffer.active.getLine(0).translateToString(true), 'second');
  assert.deepEqual(a.calls, [['viewport', 40, 12], ['cursorMode', 2, false], ['applied', 2, text.length]]);
  await a.api.write(2, `${esc}[6n`, false);
  assert.deepEqual(a.calls.at(-1), ['reply', 2, `${esc}[1;22R`]);
  assert.ok(isTerminalReply(a.calls.at(-1)[2]));
  for (const invalid of ['ls\r', `${esc}[1;2R\r`, `${esc}[?1c${esc}[0n`, `${esc}]52;c;?\x07`, `${esc}[99999999;1R`, null]) {
    assert.equal(isTerminalReply(invalid), false);
  }
});

test('mobile keys support DECCKM, editable order, bounded named keys and no command macros', () => {
  assert.equal(parseKeys(DEFAULT_KEYS).join(' '), DEFAULT_KEYS);
  assert.deepEqual(parseKeys('Ctrl+C,Alt+X，↑ Tab'), ['Ctrl+C', 'Alt+X', '↑', 'Tab']);
  assert.equal(keyBytes('↑', true), `${esc}OA`);
  assert.equal(keyBytes('Home', true), `${esc}OH`);
  assert.equal(keyBytes('↓', false), `${esc}[B`);
  assert.equal(keyBytes('Ctrl+C', false), '\x03');
  assert.equal(keyBytes('Alt+X', false), `${esc}x`);
  for (const value of ['', 'Tab Tab', 'constructor', 'rm -rf', 'Ctrl+AA', 'Ctrl+A\rhello',
    Array.from({ length: 25 }, (_, i) => 'Ctrl+' + String.fromCharCode(65 + i)).join(' ')]) {
    assert.deepEqual(parseKeys(value), []);
  }
});

test('binary snapshot joins UTF-8 split inside wide characters and emoji', () => {
  const decoder = new TerminalStreamDecoder(3);
  function frame(kind, bytes) {
    const result = new Uint8Array(16 + bytes.length);
    result.set([0x74, 1, kind, 0, 3]);
    result.set(bytes, 16);
    return decoder.accept(result);
  }
  frame(2, Buffer.from(JSON.stringify(size)));
  const text = '终端😀';
  for (const byte of Buffer.from(text)) frame(3, [byte]);
  assert.equal(frame(4, []).serialized, text);
});

test('fitted RPC isolates simultaneous PTYs, scoped replies, viewport changes and unsubscribe', async () => {
  const callbacks = new Map(), observers = new Set(), calls = [];
  const client = { id: 'fixture', type: 'mobile' };
  const rpc = new RuntimeRpc({
    terminalClient: () => client,
    async call(method, params) {
      calls.push([method, JSON.parse(JSON.stringify(params))]);
      return { applied: true, send: { accepted: true } };
    },
    subscribe(method, params, stop, release, receive) {
      assert.equal(method, 'terminal.subscribe');
      assert.equal(stop, 'terminal.unsubscribe');
      assert.equal(params.client, client);
      assert.equal(params.viewport, size);
      assert.deepEqual(params.capabilities, { terminalBinaryStream: 1, outputAck: 1 });
      callbacks.set(params.terminal, receive);
      return { unsubscribe: async () => callbacks.delete(release('request').subscriptionId) };
    },
    observeBinary(fn) { observers.add(fn); return () => observers.delete(fn); }
  }, {});
  const output = [];
  const subscriptions = ['a', 'b'].map((terminal, index) => {
    const sub = rpc.subscribeFittedTerminal(terminal, size, event => {
      if (event.type === 'data') output.push([terminal, event.chunk]);
    });
    callbacks.get(terminal)({ type: 'subscribed', streamId: index + 1 });
    return sub;
  });
  function emit(id) {
    const frame = Buffer.alloc(17);
    frame.set([0x74, 1, 1, 0, id]);
    frame[16] = 64 + id;
    for (const fn of observers) fn(frame);
  }
  emit(1);
  emit(2);
  await subscriptions[0].unsubscribe();
  emit(1);
  emit(2);
  assert.deepEqual(output, [['a', 'A'], ['b', 'B'], ['b', 'B']]);
  await rpc.fitTerminalViewport('b', size);
  await rpc.sendFittedTerminal({ terminal: 'b', text: `${esc}[0n`, inputKind: 'query-reply' });
  await rpc.acknowledgeTerminalOutput('token-b', 2);
  assert.deepEqual(calls, [
    ['terminal.setDisplayMode', { terminal: 'b', client, viewport: size, mode: 'auto' }],
    ['terminal.updateViewport', { terminal: 'b', client, viewport: size }],
    ['terminal.send', { terminal: 'b', client, text: `${esc}[0n`, inputKind: 'query-reply' }],
    ['terminal.ackOutput', { streamToken: 'token-b', units: 2 }]
  ]);
  await subscriptions[1].unsubscribe();
  assert.equal(observers.size, 0);
  assert.equal(callbacks.size, 0);
});

test('offline assets have licenses, deny network and frames and expose no generic input bridge', () => {
  for (const name of ['xterm', 'addon-fit']) {
    assert.match(readFileSync(new URL(`${name}.LICENSE`, root), 'utf8'), /Permission is hereby granted/);
  }
  const html = readFileSync(new URL('index.html', root), 'utf8');
  assert.match(html, /connect-src 'none'/);
  assert.match(html, /frame-src 'none'/);
  assert.doesNotMatch(html, /https?:|unsafe-eval/);
  const pane = readFileSync(new URL('../../../ets/ui/TerminalPane.ets', root), 'utf8');
  assert.match(pane, /blockNetwork\(true\)\.fileAccess\(false\)/);
  assert.match(pane, /methodList: \['viewport', 'reply', 'cursorMode', 'applied', 'failed'\]/);
  const strings = locale => JSON.parse(readFileSync(new URL(`../../${locale}/element/terminal.json`, root))).string.map(s => s.name);
  assert.deepEqual(strings('base'), strings('en_US'));
});

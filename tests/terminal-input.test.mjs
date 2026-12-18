import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { setTimeout as nextTurn } from 'node:timers/promises';
import { InputPause, TerminalComposition, TerminalInputQueue } from '../entry/src/main/ets/ui/models/TerminalInput.ets';

function fixture() {
  const paused = [], sent = [], confirmed = [];
  const queue = new TerminalInputQueue(reason => paused.push(reason));
  function put(text, rpc = async () => true) {
    return queue.enqueue(text.length, async () => {
      sent.push(text);
      return rpc();
    }, () => confirmed.push(text));
  }
  return { queue, put, paused, sent, confirmed };
}

for (const [name, rpc, reason] of [
  ['rejection', async () => false, InputPause.Rejected],
  ['missing confirmation', async () => undefined, InputPause.Unconfirmed],
  ['malformed confirmation', async () => 'true', InputPause.Unconfirmed],
  ['transport failure', async () => { throw new Error('disconnected'); }, InputPause.Unconfirmed]
]) {
  test(`${name} drops following input including Enter and requires explicit resume`, async () => {
    const { queue, put, paused, sent, confirmed } = fixture();
    put('a');
    put('b', rpc);
    put('c');
    await put('\r');
    await put('ignored');
    assert.deepEqual(paused, [reason]);
    assert.deepEqual(sent, ['a', 'b']);
    assert.deepEqual(confirmed, ['a']);
    queue.resume();
    await put('fresh');
    assert.deepEqual(sent, ['a', 'b', 'fresh']);
  });
}

test('disconnect invalidates in-flight receipt even after resume and leaves the other pane intact', async () => {
  const a = fixture(), b = fixture();
  const pending = Promise.withResolvers();
  a.put('old', () => pending.promise);
  const old = a.put('\r');
  await b.put('other');
  a.queue.disconnect();
  await a.put('ignored');
  a.queue.resume();
  await a.put('new');
  pending.resolve(true);
  await old;
  assert.deepEqual(a.paused, [InputPause.Unconfirmed]);
  assert.deepEqual(a.sent, ['old', 'new']);
  assert.deepEqual(a.confirmed, ['new']);
  assert.deepEqual(b.confirmed, ['other']);
});

test('overflow invalidates already admitted Enter even if resume happens before draining', async () => {
  const { put, queue, paused, sent } = fixture();
  put('x'.repeat(65535));
  put('\r');
  put('x');
  queue.resume();
  await put('fresh');
  assert.deepEqual(paused, [InputPause.Overflow]);
  assert.deepEqual(sent, ['fresh']);
});

test('IME preview, candidate backspace, cancellation and duplicated commits never become extra PTY input', async () => {
  const ime = new TerminalComposition();
  const seed = ime.seed;
  assert.equal(ime.change(seed, 'zhong'), '');
  assert.equal(ime.submit(), '');
  assert.equal(ime.change(seed, 'zhon'), '');
  assert.equal(ime.change(seed, ''), '');
  assert.equal(ime.change(seed, 'zhong'), '');
  assert.equal(ime.change(seed + '中', ''), '中');
  assert.equal(ime.change(seed + '中', ''), '');
  assert.equal(ime.submit(), '');
  await nextTurn(1);
  assert.equal(ime.submit(), '\r');
  assert.equal(ime.submit(), '');
  assert.equal(ime.change(ime.seed + '中', ''), '中');
  assert.equal(ime.change('', ''), '\x7f');
  assert.equal(ime.change('', ''), '\x7f');
});

test('IME callbacks before the native reset send each committed suffix once', () => {
  const ime = new TerminalComposition();
  const seed = ime.seed;
  assert.equal(ime.change(seed + 'a', ''), 'a');
  assert.equal(ime.change(seed + 'ab', ''), 'b');
  assert.equal(ime.change(seed + 'a', ''), '\x7f');
  assert.equal(ime.change(ime.seed, ''), '');
  const next = ime.seed;
  assert.equal(ime.change('文😀' + next, ''), '文😀');
  assert.equal(ime.change('文😀' + next, ''), '');
  assert.equal(ime.change('测试', ''), '测试');
  assert.equal(ime.change('测试', ''), '');
});

test('ArkUI binds the shared layout after persistence and has a single IME commit path', () => {
  const pane = readFileSync(new URL('../entry/src/main/ets/ui/TerminalPane.ets', import.meta.url), 'utf8');
  assert.match(pane, /@StorageLink\('orcaTerminalKeys'\) private keyLayout/);
  assert.match(pane, /await this\.prefs!\.flush\(\);\s*this\.keyLayout = keys\.join/);
  assert.match(pane, /ForEach\(parseKeys\(this\.keyLayout/);
  assert.match(pane, /enablePreviewText\(true\)/);
  assert.doesNotMatch(pane, /\.onWillInsert|\.onDidInsert/);
  assert.match(pane, /this\.queueInput\(this\.composition\.submit\(\)\)/);
  assert.match(pane, /this\.inputQueue\.disconnect\(\)/);
});

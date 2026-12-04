import assert from 'node:assert/strict';
import { createHash, hkdfSync, randomBytes } from 'node:crypto';
import nacl from 'tweetnacl';

const b64 = bytes => Buffer.from(bytes).toString('base64');
const bytes = value => Buffer.from(value, 'base64');
const hash = data => createHash('sha256').update(data).digest();
const u32 = value => {
  const out = Buffer.alloc(4);
  out.writeUInt32BE(value);
  return out;
};
const field = (name, value) => Buffer.concat([u32(Buffer.byteLength(name)), Buffer.from(name),
  u32(value.length), value]);
const fields = (prefix, entries) => entries.map(([name, value]) => field(prefix + '.' + name, Buffer.from(value)));

function transcriptContext(context) {
  return [['protocol', context.protocol], ['initiator', context.initiator], ['responder', context.responder],
    ['transport', context.transport], ['relay-host-id', context.relayHostId ?? '']]
    .map(([name, value]) => ['context.' + name, value]);
}

function transcript(hello, ready, desktopNonce) {
  const kinds = Buffer.concat([u32(2), u32(4), Buffer.from('text'), u32(6), Buffer.from('binary')]);
  return Buffer.concat([
    field('domain', Buffer.from('orca-mobile-e2ee/v2/transcript')),
    ...fields('mobile-to-desktop', [
      ['type', 'e2ee_hello'], ['version', u32(2)], ['client-public-key', bytes(hello.clientPublicKeyB64)],
      ['client-nonce', bytes(hello.clientNonceB64)], ['capabilities.framing', Buffer.concat([u32(1), u32(2)])],
      ['capabilities.payload-kinds', kinds], ...transcriptContext(hello.context)
    ]),
    ...fields('desktop-to-mobile', [
      ['type', 'e2ee_ready'], ['version', u32(2)], ['desktop-public-key', bytes(ready.desktopPublicKeyB64)],
      ['client-nonce-echo', bytes(hello.clientNonceB64)], ['desktop-nonce', desktopNonce],
      ['selection.framing', u32(2)], ['selection.payload-kinds', kinds],
      ...transcriptContext(ready.context)
    ])
  ]);
}

function framing(key, sessionId, direction) {
  let counter = 0n;
  const parameters = kind => {
    const header = Buffer.alloc(42);
    sessionId.copy(header);
    header[32] = direction;
    header[33] = kind;
    header.writeBigUInt64BE(counter++, 34);
    const nonce = Buffer.concat([sessionId.subarray(0, 12), Buffer.from([2, direction, kind, 0]), header.subarray(34)]);
    return { header, nonce };
  };
  return {
    seal(payload, kind) {
      const { header, nonce } = parameters(kind);
      return Buffer.concat([nonce, nacl.secretbox(Buffer.concat([header, payload]), nonce, key)]);
    },
    open(frame, kind) {
      const { header, nonce } = parameters(kind);
      assert.deepEqual(frame.subarray(0, 24), nonce);
      const body = Buffer.from(nacl.secretbox.open(frame.subarray(24), nonce, key));
      assert.deepEqual(body.subarray(0, 42), header);
      return body.subarray(42);
    }
  };
}

export function desktopSession(hello, keyPair, relayHostId) {
  if (hello.v !== 2) {
    const key = nacl.box.before(bytes(hello.publicKeyB64), keyPair.secretKey);
    return {
      ready: { type: 'e2ee_ready' },
      authenticated: { type: 'e2ee_authenticated' },
      open(frame) {
        const message = bytes(frame);
        return Buffer.from(nacl.secretbox.open(message.subarray(24), message.subarray(0, 24), key));
      },
      seal(value) {
        const nonce = randomBytes(24);
        return b64(Buffer.concat([nonce, nacl.secretbox(Buffer.from(JSON.stringify(value)), nonce, key)]));
      }
    };
  }
  assert.deepEqual(hello.capabilities, { framing: [2], payloadKinds: ['text', 'binary'] });
  assert.deepEqual(hello.context, {
    protocol: 'orca-mobile-e2ee', initiator: 'mobile', responder: 'desktop',
    ...(relayHostId ? { transport: 'relay', relayHostId } : { transport: 'direct' })
  });
  const nonce = randomBytes(32);
  const ready = {
    type: 'e2ee_ready', v: 2, desktopPublicKeyB64: b64(keyPair.publicKey), clientNonceB64: hello.clientNonceB64,
    desktopNonceB64: b64(nonce), selection: { framing: 2, payloadKinds: ['text', 'binary'] }, context: hello.context
  };
  const digest = hash(transcript(hello, ready, nonce));
  const secret = nacl.box.before(bytes(hello.clientPublicKeyB64), keyPair.secretKey);
  const salt = hash(Buffer.concat([Buffer.from('orca-mobile-e2ee/v2/salt\0'), bytes(hello.clientNonceB64), nonce]));
  const info = Buffer.concat([Buffer.from('orca-mobile-e2ee/v2/session\0'), digest]);
  const expanded = Buffer.from(hkdfSync('sha256', secret, salt, info, 96));
  const incoming = framing(expanded.subarray(0, 32), expanded.subarray(64), 0);
  const outgoing = framing(expanded.subarray(32, 64), expanded.subarray(64), 1);
  return {
    ready,
    authenticated: { type: 'e2ee_authenticated', v: 2, transcriptHashB64: b64(digest) },
    open: frame => incoming.open(bytes(frame), 0),
    seal: value => b64(outgoing.seal(Buffer.from(JSON.stringify(value)), 0)),
    sealBinary: value => outgoing.seal(Buffer.from(value), 1)
  };
}

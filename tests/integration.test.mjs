import assert from 'node:assert/strict';
import { constants, createHash, generateKeyPairSync, verify } from 'node:crypto';
import { once } from 'node:events';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import nacl from 'tweetnacl';
import { WebSocketServer } from 'ws';
import { AgentFeed } from '../entry/src/main/ets/app/AgentFeed.ets';
import { HarmonyPush } from '../entry/src/main/ets/app/HarmonyPush.ets';
import { OrcaClientService } from '../entry/src/main/ets/app/OrcaClientService.ets';
import { chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { interruptedTurnToContinue, latestChatTurn, sessionTabForPane } from '../entry/src/main/ets/ui/models/ChatActions.ets';
import { canAnswerQuestions, legacyQuestionAnswer, questionFields } from '../entry/src/main/ets/rpc/AgentControl.ets';
import { BotGroupPrompts } from '../entry/src/main/ets/ui/models/BotGroupPrompts.ets';
import {
  groupAcceptsAttachments, groupContacts, groupPostText, groupTranscriptText, uploadGroupAttachments
} from '../entry/src/main/ets/ui/models/BotGroupRoom.ets';
import { LanWebSocketTransport } from '../entry/src/main/ets/transport/LanWebSocketTransport.ets';
import { SystemRandom } from '../entry/src/main/ets/crypto/Random.ets';
import { AssetCredentialStore, PreferencesHostStore } from '../entry/src/main/ets/storage/HarmonyStores.ets';
import { HarmonyPushSettings } from '../entry/src/main/ets/storage/HarmonyPushSettings.ets';
import {
  callHarmonyPush, createHuaweiSender, HarmonyPushBridge, harmonyPushStatus, startHarmonyPush
} from '../host/harmony-push/harmony-push.mjs';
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
  const pairing = new Map();
  const pins = new Set();
  const cursors = new Map();
  return {
    profiles: {
      list: () => hosts.slice(),
      version: pin => pins.has(pin) ? 2 : 1,
      notificationCursor: id => cursors.get(id),
      async saveNotificationCursor(id, cursor) { cursors.set(id, cursor); },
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
      async getPairing(id) { return pairing.get(id); },
      async putPairing(id, value) { pairing.set(id, value); },
      async removeRelay() {}
    },
    secrets, pairing, pins, cursors
  };
}

async function until(predicate, timeout = 3000) {
  const deadline = Date.now() + timeout;
  while (!predicate() && Date.now() < deadline) await delay(10);
  assert.ok(predicate(), 'expected server or client event');
}

function verifyFingerprint(params, method, fence) {
  const { envelope, ...fields } = params;
  const ordered = value => Array.isArray(value) ? value.map(ordered) : value && typeof value === 'object'
    ? Object.fromEntries(Object.keys(value).sort().map(key => [key, ordered(value[key])])) : value;
  const canonical = ordered({ method, sessionId: envelope.sessionId, fields });
  assert.match(envelope.clientOperationId, /^\d{13}-[0-9a-f]{32}$/);
  assert.equal(envelope.expectedRuntimeFence, fence);
  assert.equal(envelope.payloadFingerprint, createHash('sha256').update(JSON.stringify(canonical)).digest('hex'));
}

test('group topics pin image transport and federated mentions to their owning host', async t => {
  const capabilities = ['bots.groups.v1', 'bots.group-attachments.v1', 'agent-session.attachments.phone.v1'];
  const local = [{ botId: 'same-id', sessionId: 'main-member' }];
  const topic = { id: 'topic', members: [{ ...local[0], sessionId: 'topic-member' }] };
  const remote = { botId: 'same-id', environmentId: 'peer-1', chatSessionId: 'home-1',
    computer: 'Peer 1', name: '远程甲' };
  const other = { ...remote, environmentId: 'peer-2', chatSessionId: 'home-2', computer: 'Peer 2', name: '远程乙' };
  const group = { id: 'shared-id', name: 'Fixture group', revision: 2, members: local,
    remoteMembers: [remote, other], threads: [topic] };
  const bots = [{ id: 'same-id', name: '本机 Bot' }];
  const images = [{ uri: 'fixture-photo-uri', name: 'fixture.png', image: true }];
  const files = [{ uri: 'fixture-file-uri', name: 'fixture notes.txt', image: false }];
  const imageId = '11111111-1111-4111-8111-111111111111';
  const fileId = '22222222-2222-4222-8222-222222222222';
  const imagePath = '/fixture-a/agent-session-attachments/' + imageId + '/fixture.png';
  const filePath = '/fixture-a/agent-session-attachments/' + fileId + '/fixture notes.txt';
  const imageData = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  const photoBytes = Buffer.from(imageData, 'base64');
  const fileBytes = Buffer.from('fixture notes');
  const posts = [];
  const deliveries = [];
  const uploads = [];
  let loseReceipt = true;
  let wrongRead = false;
  let wrongRoster = false;
  const desktopA = await mock(t, {
    runtimeId: 'fixture-group-a', capabilities,
    handle({ method, params }, ok, fail, socket) {
      switch (method) {
        case 'bots.groups.list':
          ok({ groups: [group] });
          return true;
        case 'bots.groups.update':
          assert.deepEqual(params, { groupId: group.id, revision: 2, name: 'Edited', botIds: ['same-id'] });
          ok({ group: { ...group, name: 'Edited' } });
          return true;
        case 'bots.groups.read':
          assert.equal(params.groupId, group.id);
          ok({
            group: params.threadId && !wrongRoster ? { ...group, members: topic.members } : group,
            messages: posts.filter(post => wrongRead || post.threadId === params.threadId), hasEarlier: false
          });
          return true;
        case 'agentSessionAttachment.uploadStart':
          assert.equal(params.sessionId, 'topic-member');
          assert.ok([images[0].name, files[0].name].includes(params.name));
          assert.equal(params.byteLength, params.name === images[0].name ? photoBytes.length : fileBytes.length);
          ok({ uploadId: params.name === images[0].name ? imageId : fileId });
          return true;
        case 'agentSessionAttachment.uploadAppend':
          assert.ok([imageId, fileId].includes(params.uploadId));
          assert.equal(params.offset, 0);
          const expected = params.uploadId === imageId ? photoBytes : fileBytes;
          assert.deepEqual(Buffer.from(params.contentBase64, 'base64'), expected);
          uploads.push(params);
          ok({ receivedBytes: expected.length });
          return true;
        case 'agentSessionAttachment.uploadCommit':
          assert.ok([imageId, fileId].includes(params.uploadId));
          ok({ path: params.uploadId === imageId ? imagePath : filePath,
            name: params.uploadId === imageId ? images[0].name : files[0].name,
            byteLength: params.uploadId === imageId ? photoBytes.length : fileBytes.length });
          return true;
        case 'agentSessionAttachment.uploadAbort':
          assert.equal(params.uploadId, imageId);
          ok({ ok: true });
          return true;
        case 'agentSessionAttachment.read':
          assert.deepEqual(params, { path: imagePath });
          ok({ isImage: true, isBinary: true, mimeType: 'image/png', content: imageData });
          return true;
        case 'bots.groups.send': {
          assert.equal(params.groupId, group.id);
          const replay = posts.find(post => post.id === params.messageId);
          if (replay) {
            assert.deepEqual(params.images, [imagePath]);
            assert.equal(params.text, '@远程乙\n请检查测试文字');
            ok({ message: replay });
            return true;
          }
          assert.equal(params.revision, 2);
          const post = { id: params.messageId, groupId: group.id, threadId: params.threadId,
            sequence: posts.length + 1, author: { kind: 'owner' }, text: params.text, turns: [] };
          if (params.text.startsWith('@远程乙\n')) {
            assert.equal(params.threadId, topic.id);
            assert.deepEqual(params.images, [imagePath]);
            const recipient = group.remoteMembers.find(row => row.name === params.text.split('\n')[0].slice(1));
            deliveries.push({ environment: recipient.environmentId, chat: recipient.chatSessionId,
              text: params.text, imageCount: params.images.length });
            post.remoteAsks = [{ ...recipient, state: 'sent' }];
          } else if (params.images) {
            assert.equal(params.threadId, topic.id);
            assert.equal(params.text, '');
            assert.deepEqual(params.images, [imagePath]);
          } else if (params.text.includes(filePath)) {
            assert.equal(params.threadId, topic.id);
            assert.equal(params.text, '@本机 Bot\n@"' + filePath + '"');
          } else {
            assert.equal(params.threadId, undefined);
            assert.equal(params.text, '主话题文字');
          }
          if (params.images) post.images = [{ path: imagePath, bytes: photoBytes.length, name: 'fixture.png' }];
          posts.push(post);
          if (loseReceipt) {
            loseReceipt = false;
            socket.close(1012, 'fixture reconnect');
          } else {
            ok({ message: post });
          }
          return true;
        }
        default: return false;
      }
    }
  });
  const legacyGroup = { ...group, remoteMembers: undefined };
  const desktopB = await mock(t, {
    runtimeId: 'fixture-group-b', capabilities: ['bots.groups.v1'],
    handle({ method, params }, ok) {
      if (method === 'bots.groups.read') {
        ok({ group: legacyGroup, messages: [], hasEarlier: false });
        return true;
      }
      if (method === 'bots.groups.send') {
        assert.equal(params.text, '旧主机文字');
        assert.equal(Object.hasOwn(params, 'images'), false);
        ok({ message: { id: params.messageId, groupId: group.id } });
        return true;
      }
      return false;
    }
  });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  const hostA = await client.pair(desktopA.url);
  const hostB = await client.pair(desktopB.url);
  client.selectHost(hostB.hostId);
  const rpc = client.rpcFor(hostA.hostId);
  const available = (await rpc.status()).capabilities;
  const main = (await rpc.groups.list())[0];
  const room = (await rpc.groups.read(main.id, topic.id)).group;
  assert.deepEqual((await rpc.groups.save('Edited', ['same-id'], main)).remoteMembers, [remote, other]);
  const contacts = groupContacts(room, bots);
  assert.equal(new Set(contacts.map(row => row.key)).size, 3);
  const target = contacts.find(row => row.computer === 'Peer 2');
  const body = groupPostText(room, bots, '请检查测试文字', target);
  assert.equal(body, '@远程乙\n请检查测试文字');
  const replaced = { ...room, remoteMembers: [remote, { ...other, chatSessionId: 'new-home' }] };
  assert.throws(() => groupPostText(replaced, bots, 'test', target), { code: 'group_contact_changed' });

  const upload = (transport, session, item, active) => {
    const bytes = item.image ? photoBytes : fileBytes;
    return transport.uploadChatAttachment(session, item.name, bytes.length, async () => bytes, active);
  };
  const paths = await uploadGroupAttachments(rpc, room, available, images, () => true, upload);
  const post = rpc.groups.preparePost(room, topic.id, body, paths.images, paths.files);
  await assert.rejects(rpc.groups.send(post), { code: 'disconnected' });
  await until(() => client.getHostSnapshot(hostA.hostId)?.state === 'connected');
  const receipt = (await rpc.groups.read(room.id, topic.id)).messages[0];
  assert.equal(receipt.id, post.messageId);
  assert.equal(await rpc.groups.readImage(receipt.images[0]), 'data:image/png;base64,' + imageData);
  await assert.rejects(rpc.groups.readImage({ path: '/fixture-b/personal.png' }), { code: 'protocol' });
  await rpc.groups.send(post);
  assert.deepEqual(deliveries, [{ environment: 'peer-2', chat: 'home-2', text: body, imageCount: 1 }]);
  assert.equal(uploads.length, 1);

  let active = true;
  const cancel = (transport, session, image, current) => transport.uploadChatAttachment(
    session, image.name, photoBytes.length, async () => { active = false; return photoBytes; }, current);
  await assert.rejects(uploadGroupAttachments(rpc, room, available, images, () => active, cancel),
    { code: 'disconnected' });
  assert.equal(uploads.length, 1);
  assert.ok(desktopA.requests.some(request => request.method === 'agentSessionAttachment.uploadAbort'));
  await rpc.groups.send(rpc.groups.preparePost(room, topic.id, '', paths.images));
  const file = await uploadGroupAttachments(rpc, room, available, files, () => true, upload);
  const filePost = rpc.groups.preparePost(room, topic.id, '@本机 Bot', file.images, file.files);
  assert.equal(filePost.images, undefined);
  assert.equal(groupTranscriptText(filePost.text), '@本机 Bot\n附件 · fixture notes.txt');
  await rpc.groups.send(filePost);
  assert.deepEqual(uploads.map(chunk => chunk.uploadId), [imageId, fileId]);
  await rpc.groups.send(rpc.groups.preparePost(main, undefined, '主话题文字'));
  assert.equal((await rpc.groups.read(main.id)).messages[0].text, '主话题文字');
  wrongRead = true;
  await assert.rejects(rpc.groups.read(main.id), { code: 'protocol' });
  wrongRoster = true;
  wrongRead = false;
  await assert.rejects(rpc.groups.read(main.id, topic.id), { code: 'protocol' });

  const legacy = client.rpcFor(hostB.hostId);
  const oldRoom = (await legacy.groups.read(group.id)).group;
  const oldCaps = (await legacy.status()).capabilities;
  assert.equal(groupAcceptsAttachments(oldCaps, oldRoom), false);
  await assert.rejects(uploadGroupAttachments(legacy, oldRoom, oldCaps, images, () => true, upload),
    { code: 'group_attachments_unavailable' });
  await legacy.groups.send(legacy.groups.preparePost(oldRoom, undefined, '旧主机文字'));
  assert.deepEqual(desktopB.requests.filter(row => row.method.startsWith('bots.groups.') ||
    row.method.startsWith('agentSession')).map(row => row.method), ['bots.groups.read', 'bots.groups.send']);
});

test('a group answers the selected member and scope, even with equal request ids and another host selected', async t => {
  const capabilities = ['agent-session.structured.v1', 'agent-session.current-requests.v1',
    'agent-session.question-answers.v1'];
  const first = { botId: 'first', sessionId: 'same-session-id' };
  const second = { botId: 'second', sessionId: 'second-session' };
  const topic = { botId: 'second', sessionId: 'topic-session' };
  const members = [first, second, topic];
  const approval = { itemId: 'same-item-id', sequence: 2, revision: 4, body: {
    kind: 'approval', options: [{ id: 'once', label: '允许一次' }], resolution: { state: 'pending' }
  } };
  const question = { ...approval, body: { kind: 'question', resolution: { state: 'pending' }, questions: [
    { id: 'color', question: 'Color?', options: [{ id: 'blue', label: 'Blue' }] }
  ] } };
  const answered = [];
  const active = new Map();
  const a = await mock(t, {
    runtimeId: 'fixture-prompts-a', capabilities,
    handle({ method, id, params }, ok) {
      const member = members.find(row => row.sessionId === (params?.sessionId ?? params?.envelope?.sessionId));
      const epoch = 'fixture-journal';
      const fence = member ? members.indexOf(member) + 10 : 0;
      const cursor = { epoch, sequence: 2 };
      const marker = { contract: capabilities[1], sessionId: member?.sessionId, epoch,
        version: 'snapshot', owner: 'fixture-owner', publisher: 'fixture-publisher', revision: 1 };
      switch (method) {
        case 'agentSession.history':
          assert.ok(member);
          ok({ ok: true, page: { sessionId: member.sessionId, epoch, fence, liveCursor: cursor, items: [] } });
          return true;
        case 'agentSession.subscribe':
          assert.ok(member);
          assert.deepEqual(params.cursor, cursor);
          active.set(member.sessionId, id);
          ok({ type: 'batch', sessionId: member.sessionId, fence, currentRequests: marker,
            batch: { cursor, items: [], removedItemIds: [] } }, true);
          return true;
        case 'agentSession.currentRequests':
          assert.ok(member);
          assert.equal(params.version, marker.version);
          ok({ marker, json: JSON.stringify([member === topic ? question : approval]), nextCursor: null });
          return true;
        case 'agentSession.respondToApproval':
        case 'agentSession.respondToQuestion':
          assert.equal(params.itemId, approval.itemId);
          assert.equal(params.expectedRevision, approval.revision);
          if (method.endsWith('Approval')) {
            assert.equal(member, second);
            assert.equal(params.optionId, 'once');
            verifyFingerprint(params, 'agentSession.respondTo:approval', fence);
          } else {
            assert.equal(member, topic);
            assert.deepEqual(params.answers, [{ questionId: 'color', optionIds: ['blue'] }]);
            verifyFingerprint(params, 'agentSession.respondTo:question', fence);
          }
          answered.push(member.sessionId);
          ok({ ok: true, fence, value: { itemId: approval.itemId, revision: 5, resolution: { state: 'resolved' } } });
          return true;
        case 'agentSession.unsubscribe':
          assert.equal(params.subscriptionId, active.get(member.sessionId));
          ok({ unsubscribed: true });
          return true;
        default: return false;
      }
    }
  });
  const b = await mock(t, { runtimeId: 'fixture-prompts-b', capabilities });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  const owner = await client.pair(a.url);
  const other = await client.pair(b.url);
  client.selectHost(other.hostId);
  let prompts = [];
  const feed = new BotGroupPrompts(client.rpcFor(owner.hostId), capabilities, owner.hostId,
    current => { prompts = current; });
  feed.sync([first, second]);
  await until(() => prompts.length === 2);
  const held = prompts.find(prompt => prompt.sessionId === first.sessionId);
  const selected = prompts.find(prompt => prompt.sessionId === second.sessionId);
  await assert.rejects(feed.respond(selected, 'invalid'), { code: 'invalid_argument' });
  await feed.respond(selected, 'once');
  await assert.rejects(feed.respond(selected, 'once'), { code: 'group_prompt_changed' });
  assert.deepEqual(prompts.map(prompt => prompt.sessionId), [first.sessionId]);

  feed.sync([topic]);
  await until(() => prompts.length === 1 && prompts[0].sessionId === topic.sessionId);
  await assert.rejects(feed.respond(held, 'once'), { code: 'group_prompt_changed' });
  await feed.respond(prompts[0], undefined, [{ questionId: 'color', optionIds: ['blue'] }]);
  feed.close();
  await until(() => a.requests.filter(request => request.method === 'agentSession.unsubscribe').length === 3);
  assert.deepEqual(answered, [second.sessionId, topic.sessionId]);
  assert.deepEqual(prompts, []);
  assert.equal(b.requests.some(request => request.method.startsWith('agentSession.')), false);
});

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
          if (!(request.deviceToken === firstTicket && initialValid || request.deviceToken === nextTicket ||
            request.deviceToken === options.additionalTicket)) {
            send({ type: 'e2ee_error', error: { code: 'unauthorized' } });
            return socket.close(4001, 'Unauthorized');
          }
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
        if (options.handle?.(request, ok, fail, socket)) return;
        switch (request.method) {
          case 'status.get':
            ok(options.statusUnknown ? {} : params.probe ? { runtimeId, graphStatus: {} } : {
              runtimeId, machineName: options.machineName ?? 'Mock desktop',
              pairedDeviceId: socketToken === nextTicket ? 'fixture-device' : undefined,
              capabilities: ['pairing.ticket-exchange.v1', ...(options.capabilities ?? [])]
            });
            return;
          case 'pairing.exchangeTicket':
            assert.match(params.deviceToken, /^[0-9a-f]{48}$/);
            if (options.failExchange) return fail('ticket_conflict');
            if (options.dropBeforeExchange) return socket.close(1011, 'Fixture disconnect');
            nextTicket = params.deviceToken;
            if (options.loseExchangeReply) return socket.close(1011, 'Fixture lost reply');
            return ok({ deviceId: 'fixture-device' });
          case 'runtime.clientCapabilities.update':
            assert.deepEqual(params.clientCapabilities, [
              'agent-session.structured.v1', 'agent-session.structured.claude.v1',
              'agent-session.structured.registered-agents.v1', 'agent-session.current-requests.v1',
              'agent-session.turn-item.v1', 'agent-session.structured.client-launch-mode.v1',
              'bots.item-waiting.v1', 'bots.persistent-needs-you.v1',
              'agent-session.queued-image-cards.v1', 'agent-session.commands-on-request.v1'
            ]);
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

test('mobile launches a chat and creates a workspace with stable identities after lost responses', async t => {
  let chat;
  let workspaceRequest;
  const desktop = await mock(t, {
    handle(request, ok, _fail, socket) {
      const { method, params } = request;
      switch (method) {
        case 'agentSession.agents':
          ok({ agents: [{ agent: 'codex' }] });
          return true;
        case 'agentSession.createSupport':
          assert.deepEqual(params, { agent: 'codex', worktree });
          ok({ supported: true });
          return true;
        case 'agentSession.create':
          verifyFingerprint(params, method, null);
          assert.match(params.envelope.sessionId, /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/);
          assert.deepEqual(Object.keys(params).sort(), ['agent', 'envelope', 'worktree']);
          if (!chat) {
            chat = params;
            socket.close(1012, 'reconnect');
          } else {
            assert.deepEqual(params, chat);
            ok({ ok: true, replayed: true, value: { sessionId: chat.envelope.sessionId } });
          }
          return true;
        case 'session.tabs.list':
          ok({ ...tabs, tabs: [{ ...tabs.tabs[0], sessionId: chat.envelope.sessionId }] });
          return true;
        case 'worktree.create':
          assert.equal(params.repo, 'id:fixture-repo');
          assert.equal(params.setupDecision, 'skip');
          assert.equal(params.runHooks, false);
          assert.equal(params.startupCommand, undefined);
          if (!workspaceRequest) {
            workspaceRequest = params;
            socket.close(1012, 'reconnect');
          } else {
            assert.deepEqual(params, { ...workspaceRequest, clientMutationReplayOnly: true });
            ok({ worktree: { id: 'new-tree', repoId: 'fixture-repo', displayName: 'New workspace' } });
          }
          return true;
        default:
          return false;
      }
    }
  });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  await client.pair(desktop.url);
  const rpc = client.rpc;
  assert.deepEqual((await rpc.agentCatalog()).agents, [{ agent: 'codex' }]);
  assert.equal((await rpc.readAgentCreateSupport(worktree, 'codex')).supported, true);
  const prepared = rpc.prepareAgentCreate(worktree, 'codex');
  await assert.rejects(rpc.createAgent(prepared), { code: 'disconnected' });
  await until(() => client.state === 'connected');
  const sessionId = prepared.envelope.sessionId;
  assert.equal((await rpc.listTabs(worktree)).tabs[0].sessionId, sessionId);
  assert.equal((await rpc.createAgent(prepared)).value.sessionId, sessionId);
  const { page } = await rpc.readChat({ sessionId, direction: 'tail' });
  assert.equal((await rpc.sendChat(rpc.prepareChatMessage(sessionId, page.fence, 'First task'))).ok, true);

  const workspace = rpc.prepareWorktreeCreate('fixture-repo', '  New workspace  ');
  await assert.rejects(rpc.createWorktree(workspace, false), { code: 'disconnected' });
  await until(() => client.state === 'connected');
  assert.equal((await rpc.createWorktree(workspace, true)).worktree.id, 'new-tree');
});

test('pending approval and grouped question RPCs use host revision and the current owner snapshot', async t => {
  const marker = { contract: 'agent-session.current-requests.v1', sessionId: 'fixture-chat',
    epoch: 'fixture-journal', publisher: 'publisher', owner: 'owner', revision: 1, version: 'first' };
  const next = { ...marker, revision: 2, version: 'second' };
  const approval = { itemId: 'approval', sequence: 3, revision: 4,
    body: { kind: 'approval', resolution: { state: 'pending' } } };
  const question = { itemId: 'question', sequence: 4, revision: 1,
    body: { kind: 'question', resolution: { state: 'pending' } } };
  let prompts = [approval, question];
  let questionRefused = false;
  let continueSupported = true;
  const desktop = await mock(t, {
    handle(request, ok, fail) {
      const { method, params } = request;
      switch (method) {
        case 'agentSession.currentRequests': {
          assert.equal(params.sessionId, marker.sessionId);
          if (params.version === 'first') {
            ok({ marker: next, restart: true, json: '', nextCursor: null });
          } else {
            const json = JSON.stringify(prompts);
            ok(params.cursor === 0 ? { marker: next, json: json.slice(0, 10), nextCursor: 10 } :
              { marker: next, json: json.slice(10), nextCursor: null });
          }
          return true;
        }
        case 'agentSession.respondToApproval':
          verifyFingerprint(params, 'agentSession.respondTo:approval', 12);
          assert.equal(params.expectedRevision, approval.revision);
          assert.equal(params.optionId, 'reject-once');
          prompts = [question];
          ok({ ok: true, value: { itemId: 'approval', revision: 5, resolution: { state: 'resolved' } } });
          return true;
        case 'agentSession.respondToQuestion':
          verifyFingerprint(params, 'agentSession.respondTo:question', 12);
          assert.equal(params.expectedRevision, question.revision);
          if (questionRefused) {
            ok({ ok: false, refusal: { code: 'agent_session_operation_invalid' } });
          } else {
            assert.deepEqual(params.answers, [
              { questionId: 'colors', optionIds: ['blue', 'green'] },
              { questionId: 'details', optionIds: [], other: 'Unicode 回答 100%' }
            ]);
            assert.equal(params.optionId, undefined);
            prompts = [];
            questionRefused = true;
            ok({ ok: true, value: { itemId: 'question', revision: 2, resolution: { state: 'resolved' } } });
          }
          return true;
        case 'agentSession.cancel':
          verifyFingerprint(params, method, 12);
          assert.equal(params.turnId, 'current-turn');
          ok({ ok: true, fence: 12 });
          return true;
        case 'agentSession.continueInterrupted':
          assert.deepEqual(params, { sessionId: marker.sessionId, turnItemId: 'finished-turn-row' });
          if (continueSupported) ok({ outcome: 'continued' });
          else fail('method_not_found');
          return true;
        default:
          return false;
      }
    }
  });
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  await client.pair(desktop.url);
  const rpc = client.rpc;
  const id = marker.sessionId;
  assert.deepEqual((await rpc.readCurrentRequests(marker, () => true)).items, [approval, question]);
  assert.equal((await rpc.respondToPrompt(id, 12, 'approval', 'approval', 4, 'reject-once')).ok, true);
  assert.deepEqual((await rpc.readCurrentRequests(next, () => true)).items, [question]);
  assert.equal((await rpc.respondToPrompt(id, 12, 'question', 'question', 1, undefined, [
    { questionId: 'colors', optionIds: ['blue', 'green'] },
    { questionId: 'details', optionIds: [], other: 'Unicode 回答 100%' }
  ])).ok, true);
  assert.equal((await rpc.respondToPrompt(id, 12, 'question', 'question', 1, 'already-resolved')).ok, false);
  assert.deepEqual((await rpc.readCurrentRequests(next, () => true)).items, []);
  assert.equal((await rpc.cancelChat(id, 12, 'current-turn')).ok, true);
  assert.equal((await rpc.continueChat(id, 'finished-turn-row')).outcome, 'continued');
  continueSupported = false;
  await assert.rejects(rpc.continueChat(id, 'finished-turn-row'), { code: 'method_not_found' });
});

test('only a matching Orca interruption can be offered for continuation', () => {
  const turn = { itemId: 'cut-turn', sequence: 1, revision: 2,
    body: { kind: 'turn', turnId: 'turn-id', state: 'interrupted' } };
  const cut = { itemId: 'cut-warning', sequence: 2, revision: 1,
    turnScope: { kind: 'turn', turnItemId: turn.itemId }, body: { kind: 'status', orcaStop: { cause: 'quit' } } };
  const newer = { itemId: 'next-message', sequence: 3, revision: 1,
    body: { kind: 'message', role: 'user' } };
  const latest = latestChatTurn([turn, cut], {});
  assert.equal(interruptedTurnToContinue([turn, cut], latest, []), 'cut-turn');
  assert.equal(interruptedTurnToContinue([turn], latest, []), '');
  assert.equal(interruptedTurnToContinue([turn, cut, newer], latest, []), '');
  assert.equal(interruptedTurnToContinue([turn, cut], latest, [{ dispatchState: 'pending' }]), '');
  assert.equal(interruptedTurnToContinue([turn, cut], latestChatTurn([turn, cut], { latestTurn: null }), []), '');
});

test('question input validates single, multi, text and skippable answers and packs legacy replies', () => {
  const question = { question: 'Details please', options: [{ id: 'preset', label: 'Preset' }],
    freeTextQuestionId: 'details', freeTextInput: {} };
  const text = { questionId: 'details', optionIds: [], other: '  中文 100%  ' };
  const invalid = { ...text, optionIds: ['preset'] };
  assert.equal(canAnswerQuestions(questionFields(question), [text]), true);
  assert.equal(canAnswerQuestions(questionFields(question), [invalid]), false);
  assert.equal(legacyQuestionAnswer(question, [text]), 'details:%E4%B8%AD%E6%96%87%20100%25');
  const questions = [questionFields(question)[0],
    { id: 'colors', question: 'Colors?', multiSelect: true, skippable: true,
      options: [{ id: 'blue', label: 'Blue' }, { id: 'green', label: 'Green' }] }];
  assert.equal(canAnswerQuestions(questions, [text]), true);
  const answers = [text, { questionId: 'colors', optionIds: ['blue', 'green'] }];
  assert.equal(canAnswerQuestions(questions, answers), true);
  const packed = legacyQuestionAnswer({ questions }, answers).slice('question-group:'.length);
  assert.deepEqual(JSON.parse(decodeURIComponent(packed)), answers);
});

test('agent feed reads two paired hosts and reconciles live, missed and dismissed notifications', async t => {
  const paneKey = chatPaneKey('fixture-chat');
  function host(name, state, sendLive) {
    let snapshot = 0;
    let unread = true;
    let progress = sendLive ? 'working' : 'done';
    let unavailable = false;
    let emit;
    const now = Date.now();
    const notice = { type: 'notification', source: 'agent-task-complete', title: name, body: 'Ready',
      worktreeId: 'fixture-worktree', paneKey, notificationSeq: 1, notificationEpoch: 'epoch', emittedAt: now,
      notificationId: 'same-id' };
    return {
      options: {
        machineName: name,
        handle(request, ok, fail) {
          const { method, params } = request;
          switch (method) {
            case 'worktree.ps':
              if (unavailable) {
                fail('fixture_unavailable');
                return true;
              }
              if (params.afterSnapshotId === 'version-' + snapshot) {
                ok({ unchanged: true, snapshotId: params.afterSnapshotId });
              } else {
                ok({ snapshotId: 'version-' + snapshot, worktrees: [{
                  worktreeId: 'fixture-worktree', repoId: 'fixture-repo', displayName: 'Shared name', path: '/fixture',
                  agents: [
                    { paneKey, state, activity: { listed: true, unread, sortAt: now } },
                    { paneKey: chatPaneKey('other-chat'), state: progress }
                  ]
                }] });
              }
              return true;
            case 'notifications.subscribe':
              emit = event => ok(event, true);
              emit({ type: 'ready', subscriptionId: 'host-stream-' + name, epoch: 'epoch' });
              if (sendLive) emit(notice);
              return true;
            case 'notifications.getMissedSince':
              ok({ epoch: 'epoch', notifications: [notice] });
              return true;
            case 'notifications.unsubscribe':
              assert.equal(params.subscriptionId, 'host-stream-' + name);
              ok({ unsubscribed: true });
              return true;
            case 'agentActivity.setRead':
              assert.deepEqual(params, { paneKeys: [paneKey], read: true, upToTimestamp: now });
              unread = false;
              snapshot++;
              ok({ applied: true });
              return true;
            default:
              return false;
          }
        }
      },
      failRead: () => unavailable = true,
      finish: () => { progress = 'done'; snapshot++; },
      next: sequence => emit({ ...notice, notificationSeq: sequence, notificationId: `notice-${sequence}` }),
      dismiss: () => emit({ type: 'dismiss', notificationId: 'same-id', notificationSeq: 2,
        notificationEpoch: 'epoch' })
    };
  }
  const hostA = host('Host A', 'blocked', false);
  const hostB = host('Host B', 'waiting', true);
  const a = await mock(t, hostA.options);
  const b = await mock(t, hostB.options);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  const first = await client.pair(a.url);
  const second = await client.pair(b.url);
  let snapshot;
  const feed = new AgentFeed(client, next => snapshot = next);
  feed.start();
  t.after(() => { feed.stop(); client.disconnectAll(); });
  await until(() => snapshot.rows.length === 4 && snapshot.notices.length === 2);
  assert.equal(new Set(snapshot.rows.map(row => row.key)).size, 4);
  assert.deepEqual(snapshot.rows.filter(row => row.hostId === first.hostId).map(row => row.status), ['blocked', 'done']);
  assert.deepEqual(snapshot.rows.filter(row => row.hostId === second.hostId).map(row => row.status), ['waiting', 'working']);
  const ready = snapshot.rows.find(row => row.hostId === second.hostId);
  assert.equal(ready.status, 'waiting');
  const target = await client.rpcFor(second.hostId).listTabs('id:' + ready.worktreeId);
  assert.equal(sessionTabForPane(target.tabs, ready.paneKey).sessionId, 'fixture-chat');
  await feed.markRead(ready, ready.time);
  await until(() => !snapshot.rows.find(row => row.hostId === second.hostId).unread);
  assert.equal(snapshot.rows.find(row => row.hostId === first.hostId).unread, true);
  assert.equal(snapshot.notices.length, 1);
  assert.equal(a.requests.some(request => request.method === 'agentActivity.setRead'), false);
  hostA.dismiss();
  await until(() => snapshot.notices.length === 0);
  assert.deepEqual(store.cursors.get(first.hostId), { epoch: 'epoch', sequence: 2 });
  assert.deepEqual(store.cursors.get(second.hostId), { epoch: 'epoch', sequence: 1 });
  feed.openedPush(first.hostId, 'epoch', 4);
  hostA.next(3);
  hostA.next(4);
  await until(() => store.cursors.get(first.hostId)?.sequence === 4);
  assert.deepEqual(snapshot.notices.map(item => item.notificationId), ['notice-3']);
  feed.openedPush(first.hostId, 'epoch', 3);
  assert.equal(snapshot.notices.length, 0);
  assert.equal(snapshot.activeRows.at(-1).status, 'working');
  hostA.failRead();
  feed.refreshHost(first.hostId);
  await until(() => snapshot.errors === 1);
  assert.ok(snapshot.activeRows.every(row => row.hostId === second.hostId));
  assert.ok(snapshot.rows.some(row => row.hostId === first.hostId && row.status === 'unverifiable' && row.unread));
  assert.ok(snapshot.rows.some(row => row.hostId === first.hostId && row.status === 'done'));
  hostB.finish();
  feed.refreshHost(second.hostId);
  await until(() => snapshot.activeRows.length === 1);
  assert.equal(snapshot.activeRows[0].status, 'waiting');
  assert.equal(snapshot.rows.find(row => row.hostId === second.hostId &&
    row.paneKey === chatPaneKey('other-chat')).status, 'done');
  feed.stop();
  await until(() => a.requests.some(request => request.method === 'notifications.unsubscribe') &&
    b.requests.some(request => request.method === 'notifications.unsubscribe'));
});

async function mockHuawei(t) {
  const key = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const requests = [];
  const replies = [];
  const server = createServer(async (request, response) => {
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    requests.push({ method: request.method, url: request.url, headers: request.headers,
      body: JSON.parse(Buffer.concat(chunks)) });
    const reply = replies.shift() ?? { status: 200, code: '80000000' };
    response.writeHead(reply.status, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify({ code: reply.code, msg: 'fixture response with internal diagnostics' }));
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => new Promise(resolve => server.close(resolve)));
  const scratch = await mkdtemp(join(tmpdir(), 'orcanext-push-test-'));
  t.after(() => rm(scratch, { recursive: true, force: true }));
  let time = Date.now();
  const now = () => time;
  const endpoint = `http://127.0.0.1:${server.address().port}`;
  const serviceAccount = {
    key_id: 'fixture-key', sub_account: 'fixture-service-account',
    private_key: key.privateKey.export({ format: 'pem', type: 'pkcs8' })
  };
  const send = createHuaweiSender({ projectId: '12345', serviceAccount, endpoint, now });
  return { requests, replies, send, now, publicKey: key.publicKey, serviceAccount, endpoint, scratch,
    stateFile: join(scratch, 'state.json'),
    advance: milliseconds => time += milliseconds };
}

test('HarmonyOS push negotiates over paired E2EE and opens a private route from mock Huawei V3', async t => {
  const huawei = await mockHuawei(t);
  const bridge = new HarmonyPushBridge({ mode: 'work', stateFile: huawei.stateFile, send: huawei.send,
    now: huawei.now, isPairedMobile: id => ['fixture-device', 'another-phone'].includes(id) });
  const stock = await mock(t, { runtimeId: 'stock-push-host' });
  const desktop = await mock(t, {
    runtimeId: 'harmony-push-host',
    handle(request, ok) {
      if (request.method === 'status.get' && request.params.probe) {
        ok({ runtimeId: 'harmony-push-host', orcanextHarmonyPushV1: bridge.status('fixture-device') });
        return true;
      }
      if (request.method === 'notifications.orcaNextHarmonyPush') {
        assert.equal(request.params.deviceId, undefined);
        bridge.call('fixture-device', request.params).then(reply => ok(reply));
        return true;
      }
      return false;
    }
  });
  const store = stores();
  const preferences = await HarmonyPushSettings.open({});
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  const supported = await client.pair(desktop.url);
  const unsupported = await client.pair(stock.url);
  const fakeToken = 'harmony-push-fixture-device';
  let allowed = false;
  let tokenReads = 0;
  let rotation;
  let currentToken = fakeToken;
  const push = new HarmonyPush(client, {
    watchToken(listener) { rotation = listener; return () => {}; },
    async prepare() {
      if (!allowed) return { phase: 'permission' };
      tokenReads++;
      return { phase: 'registered', token: currentToken };
    }
  });
  t.after(() => { push.stop(); client.disconnectAll(); bridge.stop(); });
  const view = profile => push.rows().find(row => row.hostId === profile.hostId);
  await push.start(Promise.resolve(preferences));
  push.inspect();
  await until(() => view(supported)?.canEnable && view(unsupported)?.phase === 'unsupported');
  assert.equal(view(supported).phase, 'off');
  await push.enable(unsupported.hostId);
  assert.equal(stock.requests.filter(request => request.method.startsWith('notifications.')).length, 0);
  assert.equal(tokenReads, 0);
  assert.equal(huawei.requests.length, 0);
  await push.enable(supported.hostId);
  assert.equal(view(supported).phase, 'permission');
  assert.equal(huawei.requests.length, 0);
  assert.equal(desktop.requests.filter(request => request.method === 'notifications.orcaNextHarmonyPush').length, 0);

  allowed = true;
  await push.retry(supported.hostId);
  assert.equal(view(supported).phase, 'registered');
  assert.equal(huawei.requests.length, 0);
  assert.equal(preferences.get(supported.hostId, supported.pairedDeviceId), 'enabled');
  assert.equal(preferences.get(supported.hostId, 'a-new-pairing'), undefined);
  assert.equal(await push.test(supported.hostId), '华为已受理测试，送达请查看系统通知。');
  assert.equal(view(supported).phase, 'accepted');
  assert.equal(await push.test(supported.hostId), '测试间隔至少 30 秒。');
  assert.equal(huawei.requests.length, 1);
  const testRequest = huawei.requests[0];
  assert.equal(testRequest.method, 'POST');
  assert.equal(testRequest.url, '/v3/12345/messages:send');
  assert.equal(testRequest.headers['push-type'], '0');
  assert.deepEqual(testRequest.body.pushOptions, { testMessage: true, ttl: 300 });
  assert.deepEqual(testRequest.body.payload.notification.clickAction, { actionType: 0 });
  assert.equal(testRequest.body.payload.notification.foregroundShow, true);
  const [header, claims, signature] = testRequest.headers.authorization.slice('Bearer '.length).split('.');
  assert.deepEqual(JSON.parse(Buffer.from(header, 'base64url')), { alg: 'PS256', typ: 'JWT', kid: 'fixture-key' });
  const iat = Math.floor(huawei.now() / 1000);
  assert.deepEqual(JSON.parse(Buffer.from(claims, 'base64url')), {
    iss: 'fixture-service-account', aud: 'https://oauth-login.cloud.huawei.com/oauth2/v3/token', iat, exp: iat + 3600
  });
  assert.equal(verify('sha256', Buffer.from(`${header}.${claims}`), {
    key: huawei.publicKey, padding: constants.RSA_PKCS1_PSS_PADDING, saltLength: 32
  }, Buffer.from(signature, 'base64url')), true);

  currentToken = 'rotated-harmony-push-fixture-device';
  rotation();
  await until(() => !view(supported).busy && view(supported).phase === 'registered');
  const event = {
    type: 'notification', source: 'agent-task-complete', title: 'Private fixture title', body: 'Private fixture body',
    worktreeId: 'private-fixture-worktree', structuredOrigin: { sessionId: 'private-fixture-session' },
    notificationId: 'private-fixture-notification', notificationEpoch: 'private-fixture-epoch', notificationSeq: 3,
    emittedAt: huawei.now()
  };
  bridge.notice({ ...event, executionHost: 'remote-fixture' });
  bridge.notice({ ...event, desktopAllowed: false });
  assert.equal(huawei.requests.length, 1);
  bridge.notice(event);
  bridge.notice(event);
  await bridge.drain;
  assert.equal(huawei.requests.length, 2);
  const alert = huawei.requests[1].body;
  const hint = alert.payload.notification.clickAction.data.orcanextPush;
  assert.match(hint, /^[A-Za-z0-9_-]{22}$/);
  assert.equal(alert.payload.notification.appMessageId, hint);
  assert.equal(alert.payload.notification.foregroundShow, false);
  assert.equal(alert.payload.notification.category, 'WORK');
  assert.deepEqual(alert.pushOptions, { testMessage: false, ttl: 86400 });
  assert.deepEqual(alert.target.token, [currentToken]);
  assert.doesNotMatch(JSON.stringify(alert), /Private fixture|private-fixture|harmony-push-host/);

  const lookup = await push.resolve(hint);
  assert.deepEqual(lookup, { waiting: false, target: {
    hostId: supported.hostId, worktreeId: event.worktreeId, paneKey: chatPaneKey(event.structuredOrigin.sessionId),
    epoch: event.notificationEpoch, sequence: event.notificationSeq, time: event.emittedAt
  } });
  await bridge.call('another-phone', { op: 'register', token: 'fixture-other-device' });
  assert.deepEqual(await bridge.call('another-phone', { op: 'resolve', hint }), { ok: false, reason: 'missing' });
  assert.deepEqual(await bridge.call('not-paired', { op: 'register', token: fakeToken }), { ok: false, reason: 'denied' });
  await bridge.call('another-phone', { op: 'unregister' });
  bridge.notice({ type: 'dismiss', notificationId: event.notificationId, notificationEpoch: event.notificationEpoch });
  assert.equal((await push.resolve(hint)).target, undefined);
  assert.equal(huawei.requests.length, 2);

  huawei.advance(31000);
  huawei.replies.push({ status: 200, code: '80300007' });
  assert.equal(await push.test(supported.hostId), '华为拒绝了测试请求。');
  assert.equal(view(supported).phase, 'rejected');
  assert.equal(view(supported).providerCode, '80300007');
  client.disconnectHost(supported.hostId);
  await push.disable(supported.hostId);
  assert.equal(view(supported).phase, 'removing');
  assert.equal((await HarmonyPushSettings.open({})).get(supported.hostId, supported.pairedDeviceId), 'removing');
  await client.connect(supported.hostId);
  await until(() => view(supported).phase === 'off');
  assert.equal((await HarmonyPushSettings.open({})).get(supported.hostId, supported.pairedDeviceId), undefined);
  bridge.notice({ ...event, notificationSeq: 4 });
  assert.equal(huawei.requests.length, 3);
});

test('HarmonyOS push keeps host state across restart and expires or revokes offline registrations', async t => {
  const huawei = await mockHuawei(t);
  const runtime = {};
  startHarmonyPush(runtime, () => true, {});
  assert.equal(harmonyPushStatus(runtime, 'phone'), 'disabled');
  const paired = new Set(['phone']);
  const options = { mode: 'work', stateFile: huawei.stateFile, send: huawei.send,
    now: huawei.now, isPairedMobile: id => paired.has(id) };
  const first = new HarmonyPushBridge(options);
  assert.equal((await first.call('phone', { op: 'register', token: 'fixture-only' })).outcome, 'unverified');
  first.stop();
  const restarted = new HarmonyPushBridge(options);
  t.after(() => restarted.stop());
  const event = { type: 'notification', source: 'agent-task-complete', notificationEpoch: 'fixture-epoch',
    notificationSeq: 1, worktreeId: 'id:fixture-worktree', paneKey: 'fixture-terminal' };
  huawei.replies.push({ status: 503 });
  restarted.notice(event);
  await restarted.drain;
  assert.equal(huawei.requests.length, 2);
  assert.equal(huawei.requests[0].body.payload.notification.appMessageId,
    huawei.requests[1].body.payload.notification.appMessageId);
  const key = huawei.requests[1].body.payload.notification.appMessageId;
  assert.equal((await restarted.call('phone', { op: 'resolve', hint: key })).target.paneKey, 'fixture-terminal');
  paired.delete('phone');
  assert.deepEqual(await restarted.call('phone', { op: 'resolve', hint: key }), { ok: false, reason: 'denied' });
  restarted.notice({ ...event, notificationSeq: 2 });
  assert.equal(huawei.requests.length, 2);
  paired.add('phone');
  huawei.advance(8 * 86400000);
  restarted.notice({ ...event, notificationSeq: 3 });
  assert.equal(huawei.requests.length, 2);
  assert.deepEqual(await restarted.call('phone', { op: 'test' }), { ok: false, reason: 'unregistered' });
  restarted.stop();
  const testing = new HarmonyPushBridge({ ...options, mode: 'test' });
  t.after(() => testing.stop());
  assert.equal(testing.status('phone'), 'test-only');
  await testing.call('phone', { op: 'register', token: 'test-mode-token' });
  testing.notice({ ...event, notificationSeq: 4 });
  assert.equal(huawei.requests.length, 2);
  assert.deepEqual(await testing.call('phone', { op: 'test' }), { ok: true, outcome: 'accepted' });
  assert.equal(huawei.requests[2].body.pushOptions.testMessage, true);
});

test('HarmonyOS push deploys from an external host config and attaches to the runtime event source', async t => {
  const huawei = await mockHuawei(t);
  const configFile = join(huawei.scratch, 'settings.json');
  const serviceAccountFile = join(huawei.scratch, 'fixture-service-account.json');
  await writeFile(serviceAccountFile, JSON.stringify(huawei.serviceAccount), { mode: 0o600 });
  await writeFile(configFile, JSON.stringify({ mode: 'work', projectId: '12345', serviceAccountFile,
    stateFile: huawei.stateFile }), { mode: 0o600 });
  const hostFetch = globalThis.fetch;
  t.mock.method(globalThis, 'fetch', (url, init) => {
    assert.equal(url.origin, 'https://push-api.cloud.huawei.com');
    return hostFetch(new URL(url.pathname, huawei.endpoint), init);
  });
  let listener;
  const runtime = {
    onNotificationDispatched(callback) {
      listener = callback;
      return () => { listener = undefined; };
    }
  };
  const stop = startHarmonyPush(runtime, id => id === 'phone', { ORCANEXT_HARMONY_PUSH_CONFIG: configFile });
  t.after(() => { if (listener) stop(); });
  assert.equal(harmonyPushStatus(runtime, 'phone'), 'ready');
  assert.equal(harmonyPushStatus(runtime, 'unknown'), undefined);
  assert.equal((await callHarmonyPush(runtime, 'phone', { op: 'register', token: 'host-boot-fixture' })).ok, true);
  listener({ type: 'notification', source: 'agent-task-complete', notificationEpoch: 'fresh', notificationSeq: 1,
    worktreeId: worktree, paneKey: 'fixture-pane' });
  await until(() => huawei.requests.length === 1);
  const hint = huawei.requests[0].body.payload.notification.clickAction.data.orcanextPush;
  assert.equal((await callHarmonyPush(runtime, 'phone', { op: 'resolve', hint })).target.worktreeId, worktree);
  stop();
  assert.equal(listener, undefined);
  assert.equal(harmonyPushStatus(runtime, 'phone'), 'disabled');
});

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

test('the same code resumes a committed ticket after a lost reply and uncertain status, with one exchange', async t => {
  const options = { loseExchangeReply: true, runtimeId: 'ticket-recovery-fixture' };
  const desktop = await mock(t, options);
  const independent = await mock(t, { runtimeId: 'other-host-fixture' });
  const store = stores();
  const makeClient = () => new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  const first = makeClient();
  const reopened = makeClient();
  t.after(() => { first.disconnectAll(); reopened.disconnectAll(); });
  const other = await first.pair(independent.url);
  const otherSlot = store.profiles.list()[0].credentialSlot;
  const otherToken = await store.credentials.get(otherSlot);
  const wrapped = 'orca://pair?code=' + Buffer.from(JSON.stringify(desktop.offer)).toString('base64url');
  const duplicates = await Promise.allSettled([first.pair(desktop.url), first.pair(wrapped)]);
  assert.deepEqual(duplicates.map(result => result.reason?.code), ['disconnected', 'disconnected']);
  assert.deepEqual(first.listHosts().map(host => host.hostId), [other.hostId]);
  assert.equal(desktop.requests.filter(request => request.method === 'pairing.exchangeTicket').length, 1);
  const staged = [...store.pairing.values()].map(raw => JSON.parse(raw)).find(record => record.state === 'pending');
  assert.match(staged.ticket, /^[0-9a-f]{48}$/);
  assert.equal(await store.credentials.get(staged.slot), undefined);
  assert.equal((await first.rpcFor(other.hostId).status()).runtimeId, 'other-host-fixture');
  first.disconnectAll();

  options.statusUnknown = true;
  await assert.rejects(reopened.pair(wrapped), { code: 'protocol' });
  assert.equal(reopened.listHosts().length, 1);
  assert.equal(await store.credentials.get(staged.slot), undefined);
  options.statusUnknown = false;
  const host = await reopened.pair(wrapped);
  assert.equal(host.hostId, staged.hostId);
  assert.equal(host.pairedDeviceId, 'fixture-device');
  assert.equal(await store.credentials.get(staged.slot), staged.ticket);
  assert.equal(await store.credentials.get(otherSlot), otherToken);
  const dials = desktop.versions.length;
  assert.deepEqual(await reopened.pair(desktop.url), host);
  assert.equal(desktop.versions.length, dials);
  assert.equal(desktop.requests.filter(request => request.method === 'pairing.exchangeTicket').length, 1);
  assert.equal([...store.pairing.values()].some(value => value.includes(staged.ticket)), false);
});

test('an explicitly refused staged ticket keeps the verified original and never sends the exchange again', async t => {
  const desktop = await mock(t, { dropBeforeExchange: true });
  const store = stores();
  const makeClient = () => new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  await assert.rejects(makeClient().pair(desktop.url), { code: 'disconnected' });
  const client = makeClient();
  t.after(() => client.disconnectAll());
  await client.pair(desktop.url);
  assert.equal([...store.secrets.values()][0], firstTicket);
  assert.equal(desktop.requests.filter(request => request.method === 'pairing.exchangeTicket').length, 1);
});

test('cancel while an exchange response is in flight scrubs the attempt and prevents a repeat of that offer', async t => {
  const desktop = await mock(t, { handle: request => request.method === 'pairing.exchangeTicket' });
  const store = stores();
  const makeClient = () => new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  const client = makeClient();
  const pairing = assert.rejects(client.pair(desktop.url), { code: 'disconnected' });
  await until(() => desktop.requests.some(request => request.method === 'pairing.exchangeTicket'));
  await client.cancelPairing(desktop.url);
  await pairing;
  assert.deepEqual(client.listHosts(), []);
  assert.equal(store.secrets.size, 0);
  const [entry] = [...store.pairing.values()].map(raw => JSON.parse(raw));
  assert.equal(entry.state, 'canceled');
  assert.equal(entry.ticket, undefined);
  await assert.rejects(makeClient().pair(desktop.url), { kind: 'canceled' });
  assert.equal(desktop.requests.filter(request => request.method === 'pairing.exchangeTicket').length, 1);
});

test('a failed replacement keeps the existing host connected and cancellation clears only the new slot', async t => {
  const options = { additionalTicket: 'synthetic-fresh-offer' };
  const desktop = await mock(t, options);
  const store = stores();
  const client = new OrcaClientService(store.profiles, store.credentials, new SystemRandom(),
    endpoint => new LanWebSocketTransport(endpoint));
  t.after(() => client.disconnectAll());
  const host = await client.pair(desktop.url);
  const original = store.profiles.list()[0];
  const token = await store.credentials.get(original.credentialSlot);
  options.failExchange = true;
  const code = Buffer.from(JSON.stringify({ ...desktop.offer, deviceToken: options.additionalTicket })).toString('base64url');
  store.profiles.put = async () => { throw new Error('fixture catalog write failure'); };
  await assert.rejects(client.pair(code), { message: 'Could not save the paired host' });
  assert.equal(client.activeHostId, host.hostId);
  assert.equal((await client.rpc.status()).runtimeId, 'mock');
  assert.equal(store.profiles.list()[0].credentialSlot, original.credentialSlot);
  assert.equal(store.secrets.size, 2);
  await client.cancelPairing(code);
  assert.equal(store.secrets.size, 1);
  assert.equal(await store.credentials.get(original.credentialSlot), token);
  assert.equal((await client.rpc.status()).runtimeId, 'mock');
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
  const put = store.profiles.put;
  store.profiles.put = async () => { throw new Error('fixture catalog write failure'); };
  await assert.rejects(client.pair(desktop.url), { message: 'Could not save the paired host' });
  assert.deepEqual(client.listHosts(), []);
  assert.equal(store.secrets.size, 1);
  assert.equal(JSON.parse([...store.pairing.values()][0]).state, 'pending');
  store.profiles.put = put;
  const reopened = new OrcaClientService(store.profiles, store.credentials, random, connect);
  t.after(() => reopened.disconnectAll());
  assert.equal((await reopened.pair(desktop.url)).pairedDeviceId, 'fixture-device');
  assert.equal(desktop.requests.filter(request => request.method === 'pairing.exchangeTicket').length, 1);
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

import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { botAvatarAppearance } from '../entry/src/main/ets/ui/models/BotAvatar.ets';

test('Bot avatar selects the host mascot, contrast rim and outfit and preserves legacy symbols', () => {
  const bot = { id: 'shared', name: 'Builder' };
  const mascot = botAvatarAppearance({
    ...bot, avatar: 'mascot:G1', avatarColor: '#1f2126', avatarOutfit: 'hard-hat'
  }, 'desktop-a');
  assert.equal(mascot.mascot, 'G1');
  assert.equal(mascot.dark, true);
  assert.equal(mascot.color, '#1f2126');
  assert.equal(mascot.outfitColumn, -0.125);
  assert.equal(mascot.outfitRow, 1);
  assert.equal(mascot.outfit, 'hard-hat');

  const assets = new URL('../entry/src/main/resources/rawfile/bot-avatars/', import.meta.url);
  for (const file of ['G1.webp', 'G1-rim.webp', 'outfit-hard-hat.webp', 'S2.webp']) {
    assert.ok(existsSync(new URL(file, assets)), file);
  }
  assert.equal(botAvatarAppearance({ ...bot, avatar: 'mascot:S2' }, 'desktop-a').mascot, 'S2');
  assert.equal(botAvatarAppearance({ ...bot, avatar: '🧪' }, 'desktop-a').text, '🧪');
  const old = botAvatarAppearance({ ...bot, avatar: 'mascot:future' }, 'desktop-a');
  assert.equal(old.text, 'B');
  assert.notEqual(old.color, botAvatarAppearance(bot, 'desktop-b').color);
  assert.equal(botAvatarAppearance({ ...bot, avatar: 'upload:2' }, 'desktop-a').upload, 'upload:2');
  assert.equal(botAvatarAppearance({ ...bot, avatar: 'upload:' }, 'desktop-a').upload, '');
});

test('uploaded Bot avatars are read from the owning host and cache only its current revision and connection', async () => {
  const calls = [];
  const pngA = 'iVBORw0KGgoA';
  const pngB = 'iVBORw0KGgoB';
  function makeHost(png) {
    const session = {
      connectionEpoch: 1,
      async call(method, params) {
        calls.push([png, method, params.botId]);
        return { png };
      }
    };
    return { session, rpc: new RuntimeRpc(session, {}) };
  }
  const a = makeHost(pngA);
  const b = makeHost(pngB);

  assert.deepEqual(await Promise.all([
    a.rpc.readBotAvatar('shared', 'upload:1'),
    a.rpc.readBotAvatar('shared', 'upload:1'),
    b.rpc.readBotAvatar('shared', 'upload:1')
  ]), [pngA, pngA, pngB]);
  assert.deepEqual(calls, [[pngA, 'bots.avatar.read', 'shared'], [pngB, 'bots.avatar.read', 'shared']]);
  await a.rpc.readBotAvatar('shared', 'upload:2');
  a.session.connectionEpoch++;
  await a.rpc.readBotAvatar('shared', 'upload:2');
  assert.equal(calls.length, 4);
});

test('an unavailable Bot upload can be read on a later attempt', async () => {
  let tries = 0;
  const rpc = new RuntimeRpc({
    async call() {
      tries++;
      if (tries === 1) throw new Error('disconnected');
      return { png: tries === 2 ? null : 'iVBORw0KGgoA' };
    }
  }, {});
  await assert.rejects(rpc.readBotAvatar('bot', 'upload:1'), /disconnected/);
  assert.equal(await rpc.readBotAvatar('bot', 'upload:1'), undefined);
  assert.equal(await rpc.readBotAvatar('bot', 'upload:1'), 'iVBORw0KGgoA');
});

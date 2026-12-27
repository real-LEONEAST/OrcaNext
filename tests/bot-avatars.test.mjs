import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { RuntimeRpc } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { botAvatarAppearance } from '../entry/src/main/ets/ui/models/BotAvatar.ets';
import { resolveSessionBot } from '../entry/src/main/ets/ui/models/SessionIdentity.ets';

test('a late catalog or changed upload on another desktop cannot supply the session avatar', () => {
  const row = { hostId: 'a', worktreeId: 'folder:room' };
  const bot = { id: 'same', name: 'Builder', folderWorkspaceId: 'room' };
  const other = { hostId: 'b', bot: { ...bot, avatar: 'upload:other' } };
  assert.equal(resolveSessionBot(row, [other]), undefined);
  for (const avatar of ['upload:1', 'upload:2']) {
    const selected = resolveSessionBot(row, [other, { hostId: 'a', bot: { ...bot, avatar } }]);
    assert.equal(botAvatarAppearance(selected, row.hostId).upload, avatar);
  }
});

test('project and monochrome harness tints refresh with the theme without recoloring avatar photos', () => {
  const read = file => readFileSync(new URL('../entry/src/main/ets/ui/' + file + '.ets', import.meta.url), 'utf8');
  const project = read('WorkspaceIdentity');
  const icon = read('primitives/HarnessIcon');
  assert.match(project, /projectGlyphColor\(this\.repo\?\.badgeColor, this\.theme === 'dark'\)/);
  assert.doesNotMatch(project.match(/Image\(this\.avatar\).*/)[0], /colorFilter/);
  assert.match(icon, /@StorageProp\('orcaEffectiveTheme'\)/);
  for (const pair of [['orca_ink', 'orca_chat_ink'], ['orca_secondary', 'orca_muted'], ['orca_accent', 'orca_brand_accent']]) {
    assert.ok(icon.includes("this.theme === 'dark' ? $r('app.color." + pair[0] + "') : $r('app.color." + pair[1] + "')"));
  }
  assert.match(icon, /UiIcon\(\{ glyph: harnessGlyph\(this\.kind\(\)\).*tint: this\.vectorTint\(this\.kind\(\)\)/);
  assert.match(icon, /if \(harnessBrandColored\(this\.kind\(\)\)\) \{[\s\S]*?Image\(harnessGlyph\(this\.kind\(\)\)\)/);
  assert.doesNotMatch(icon.match(/if \(harnessBrandColored[\s\S]*?\.accessibilityLevel\('no'\)/)[0], /colorFilter|fillColor/);
  assert.match(project, /HarnessIcon\(\{ harness: this\.agent, model: this\.model/);
});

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

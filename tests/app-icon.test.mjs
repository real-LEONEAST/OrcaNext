import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const read = path => readFileSync(new URL('../' + path, import.meta.url));
const json = path => JSON.parse(read(path).toString('utf8'));
const media = 'AppScope/resources/base/media/';
const { module } = json('entry/src/main/module.json5');
const entry = module.abilities.find(ability => ability.name === module.mainElement);

function checkPng(path, size, colorType) {
  const bytes = read(path);
  assert.equal(bytes.toString('hex', 0, 8), '89504e470d0a1a0a', path);
  assert.equal(bytes.toString('ascii', 12, 16), 'IHDR', path);
  assert.equal(bytes.readUInt32BE(16), size, path);
  assert.equal(bytes.readUInt32BE(20), size, path);
  assert.equal(bytes[25], colorType, path);
  // Truecolour RGB (type 2) has no alpha, but tRNS can still mark a colour transparent.
  const chunks = [];
  for (let pos = 8; pos < bytes.length; pos += bytes.readUInt32BE(pos) + 12) {
    chunks.push(bytes.toString('ascii', pos + 4, pos + 8));
  }
  assert.ok(chunks.includes('IDAT'), path);
  assert.equal(chunks.at(-1), 'IEND', path);
  assert.ok(!chunks.includes('tRNS'), path);
}

test('the home ability uses the AppScope layered launcher icon', () => {
  const { app } = json('AppScope/app.json5');
  assert.equal(app.icon, '$media:layered_image');
  assert.equal(entry.icon ?? app.icon, app.icon);
  assert.deepEqual(json(media + 'layered_image.json')['layered-image'], {
    background: '$media:background_1024',
    foreground: '$media:foreground_1024'
  });
  checkPng(media + 'foreground_1024.png', 1024, 6); // RGBA
  checkPng(media + 'background_1024.png', 1024, 2); // RGB
  checkPng(media + 'app_icon.png', 1024, 2); // Pairing sheet and README
});

test('the simple start window keeps its own intrinsic-size icon', () => {
  assert.equal(entry.startWindowIcon, '$media:start_window_icon');
  checkPng('entry/src/main/resources/base/media/start_window_icon.png', 256, 6);
});

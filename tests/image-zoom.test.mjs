import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { setImmediate as settle } from 'node:timers/promises';
import ts from 'typescript';
import {
  MIN_SCALE, MAX_SCALE, DOUBLE_TAP_SCALE, clampPanOffset, clampScale, doubleTapZoom, pinchZoom
} from '../entry/src/main/ets/ui/models/ImageZoom.ets';

const fit = { scale: 1, offsetX: 0, offsetY: 0 };
const origin = { offsetX: 0, offsetY: 0 };

test('zoom limits reject non-finite, non-positive and out-of-range scales', () => {
  assert.deepEqual([MIN_SCALE, MAX_SCALE, DOUBLE_TAP_SCALE], [1, 4, 2.5]);
  for (const value of [NaN, Infinity, -Infinity, -3, 0, 0.9]) {
    assert.equal(clampScale(value), 1);
    assert.deepEqual(clampPanOffset(23, -50, value, 300, 200), origin);
  }
  assert.equal(clampScale(1.75), 1.75);
  assert.equal(clampScale(42), 4);
});

test('pan bounds use only overflow of the contained image in each dimension', () => {
  assert.deepEqual(clampPanOffset(-1200, 900, 1, 300, 200), origin);
  assert.deepEqual(clampPanOffset(-1200, 900, 2, 300, 200), { offsetX: -150, offsetY: 100 });
  assert.deepEqual(clampPanOffset(1200, -900, 4, 300, 200), { offsetX: 450, offsetY: -300 });
  assert.deepEqual(clampPanOffset(66, -88, 2, 300, 200), { offsetX: 66, offsetY: -88 });
  assert.deepEqual(clampPanOffset(900, -900, 2, 300, 200, 1200, 300), { offsetX: 150, offsetY: 0 });
  assert.deepEqual(clampPanOffset(900, -900, 4, 300, 200, 1200, 300), { offsetX: 450, offsetY: -50 });
  assert.deepEqual(clampPanOffset(900, -900, 4, 300, 200, 300, 1200), { offsetX: 0, offsetY: -300 });
  assert.deepEqual(clampPanOffset(NaN, Infinity, 4, 300, 200), origin);
  assert.deepEqual(clampPanOffset(40, 90, 4, 0, 200), origin);
});

test('double tap keeps the tapped pixel in place, clamps corners and toggles back to fit', () => {
  assert.deepEqual(doubleTapZoom(1, 150, 100, 300, 200), { scale: 2.5, ...origin });
  assert.deepEqual(doubleTapZoom(1, 50, 40, 300, 200), { scale: 2.5, offsetX: 150, offsetY: 90 });
  assert.deepEqual(doubleTapZoom(1, 0, 200, 300, 200), { scale: 2.5, offsetX: 225, offsetY: -150 });
  assert.deepEqual(doubleTapZoom(1, -3, 220, 300, 200), { scale: 2.5, offsetX: 225, offsetY: -150 });
  assert.deepEqual(doubleTapZoom(1, 298, 1, 300, 200, 900, 300), { scale: 2.5, offsetX: -222, offsetY: 25 });
  for (const scale of [1.01, 2.5, 4]) assert.deepEqual(doubleTapZoom(scale, 30, 190, 300, 200), fit);
});

test('pinch uses cumulative scale from a fixed base and follows the moving midpoint', () => {
  const frame = factor => pinchZoom(2, 12, -8, factor);
  assert.deepEqual(frame(1.25), { scale: 2.5, offsetX: 15, offsetY: -10 });
  assert.deepEqual(frame(1.5), { scale: 3, offsetX: 18, offsetY: -12 });
  assert.deepEqual(frame(8), { scale: 4, offsetX: 24, offsetY: -16 });
  assert.deepEqual(frame(1), { scale: 2, offsetX: 12, offsetY: -8 });
  assert.deepEqual(pinchZoom(2, 12, -8, 1.5, 20, -10, 27, -15), { scale: 3, offsetX: 15, offsetY: -12 });
  for (const value of [0.5, 0.1, 0, -1, Infinity, NaN]) assert.deepEqual(frame(value), fit);
});

// Run the sheet's actual event handlers with the same device boundary as the attachment tests.
const ui = name => readFileSync(new URL('../entry/src/main/ets/ui/' + name + '.ets', import.meta.url), 'utf8');
const source = ui('ChatMediaSheet');
const sheet = source.split('export struct ChatMediaSheet {')[1].split('export struct BotItemPicture')[0];
const methods = sheet.split('  build() {')[0].replace(/@\w+(?:\('[^']+'\))?\s+/g, '');
const deps = {
  MIN_SCALE, clampPanOffset, doubleTapZoom, pinchZoom,
  GestureControl: { GestureType: { PAN_GESTURE: 'pan' } },
  GestureJudgeResult: { CONTINUE: 'allow', REJECT: 'reject' },
  AppStorage: { get: () => false }, REDUCED_EFFECTS_STORAGE_KEY: 'orcaReducedEffects',
  DISCLOSURE_MS: 160, motionAnimateParam: duration => ({ duration }),
  webview: { WebviewController: class {} }, localized: key => key, $r: key => key,
  readScopedChatImage: (rpc, _, path) => rpc.read(path),
  decodeChatImage: async picture => ({ picture, width: 600, height: 400 })
};
const code = ts.transpile('class Sheet {\n' + methods + '\n}', { target: ts.ScriptTarget.ES2022 });
const Sheet = Function(...Object.keys(deps), code + '\nreturn Sheet;')(...Object.values(deps));
function viewer() {
  const view = Object.assign(new Sheet(), {
    visible: true, online: true, imageW: 600, imageH: 400,
    getUIContext: () => ({ animateTo: (_, apply) => apply() })
  });
  view.resizeViewport({ width: 300, height: 200 });
  return view;
}

test('one-finger dismiss at fit, pan when zoomed, then pinch takes over without stale pan updates', () => {
  const view = viewer();
  const judge = type => view.judgeGesture({ type });
  assert.equal(judge('pan'), 'reject');
  assert.equal(judge('pinch'), 'allow');
  assert.equal(judge('tap'), 'allow');
  view.doubleTap({ fingerList: [, { localX: 50, localY: 40 }] });
  assert.deepEqual(view.zoom, { scale: 2.5, offsetX: 150, offsetY: 90 });
  assert.equal(judge('pan'), 'allow');
  view.panStart = view.zoom;
  view.updatePan({ offsetX: 900, offsetY: -900 });
  assert.deepEqual(view.zoom, { scale: 2.5, offsetX: 225, offsetY: -150 });
  view.updatePan({ offsetX: -50, offsetY: -60 });
  assert.deepEqual(view.zoom, { scale: 2.5, offsetX: 100, offsetY: 30 });
  const pinch = scale => ({ scale, pinchCenterX: 150, pinchCenterY: 100 });
  view.beginPinch(pinch(1));
  assert.equal(judge('pan'), 'reject');
  view.updatePinch(pinch(2));
  view.updatePinch(pinch(1.2));
  view.updatePan({ offsetX: 500, offsetY: 500 });
  assert.deepEqual(view.zoom, { scale: 3, offsetX: 120, offsetY: 36 });
  view.resizeViewport({ width: 80, height: 200 });
  assert.deepEqual(view.zoom, { scale: 3, offsetX: 80, offsetY: 0 });
  view.updatePinch(pinch(0.3));
  assert.deepEqual(view.zoom, fit);
});

test('source replacement, retry and dismissal reset transforms, cancel old gestures and release pixels', async () => {
  const view = viewer();
  const released = [];
  view.rpc = { read: async path => ({ path, release: async () => released.push(path) }) };
  view.media = { kind: 'image', source: 'a.png' };
  await view.load();
  view.doubleTap({ fingerList: [] });
  view.media.title = 'new label';
  view.onMediaChanged();
  assert.equal(view.zoom.scale, 2.5);
  view.beginPinch({ scale: 1, pinchCenterX: 100, pinchCenterY: 60 });
  // A watched media object can be updated in place as well as replaced.
  view.media.source = 'b.png';
  view.onMediaChanged();
  view.updatePinch({ scale: 2, pinchCenterX: 110, pinchCenterY: 60 });
  assert.deepEqual(view.zoom, fit);
  await settle();
  assert.equal(view.picture.path, 'b.png');
  view.doubleTap({ fingerList: [] });
  await view.load();
  assert.deepEqual(view.zoom, fit);
  view.doubleTap({ fingerList: [] });
  view.aboutToDisappear();
  assert.deepEqual(view.zoom, fit);
  assert.deepEqual(released, ['a.png', 'b.png', 'b.png']);
  assert.equal(view.picture, undefined);
});

test('stale reads cannot replace or reset a newer image', async () => {
  const view = viewer();
  const late = Promise.withResolvers();
  view.rpc = { read: path => path === 'old' ? late.promise : { path } };
  view.media = { kind: 'image', source: 'old' };
  const loading = view.load();
  view.media = { kind: 'image', source: 'new' };
  view.onMediaChanged();
  await settle();
  view.doubleTap({ fingerList: [] });
  late.resolve({ path: 'old' });
  await loading;
  assert.equal(view.picture.path, 'new');
  assert.equal(view.zoom.scale, 2.5);
});

test('BotGroupsPage standalone group image preview reuses bounded zoom and clips the viewport', () => {
  const groups = ui('BotGroupsPage');
  assert.match(groups, /import \{ clampPanOffset, doubleTapZoom, ImageZoom, MIN_SCALE, pinchZoom \} from '\.\/models\/ImageZoom';/);
  const sheet = groups.slice(groups.indexOf('  imageSheet()'), groups.indexOf('  attachmentSheet()'));
  assert.match(sheet, /Stack\(\) \{\s*Image\(this\.imageSource\)[\s\S]*?\.scale\(\{ x: this\.zoom\.scale, y: this\.zoom\.scale \}\)\s*\.translate\(\{ x: this\.zoom\.offsetX, y: this\.zoom\.offsetY \}\)\s*\}\.width\('100%'\)\.layoutWeight\(1\)\.clip\(true\)/);
  assert.match(sheet, /\.onSizeChange\([\s\S]*?\.priorityGesture\(GestureGroup\(GestureMode\.Parallel/);
  assert.match(sheet, /TapGesture\(\{ count: 2 \}\)[\s\S]*?PinchGesture\(\{ fingers: 2[\s\S]*?this\.beginPinch\(event\)[\s\S]*?this\.updatePinch\(event\)/);
  assert.match(sheet, /PanGesture\(\{ fingers: 1[\s\S]*?this\.panStart = this\.zoom;[\s\S]*?this\.updatePan\(event\)/);
  assert.match(sheet, /\.onGestureJudgeBegin\(.*this\.judgeGesture\(info\)/);
  assert.match(groups, /@Watch\('onImageSourceChanged'\) private imageSource/);
  assert.match(groups, /private resetZoom\(\): void \{[\s\S]*?this\.zoom = \{ scale: 1, offsetX: 0, offsetY: 0 \};/);
  assert.match(groups, /private judgeGesture\(info: GestureInfo\): GestureJudgeResult \{[\s\S]*?PAN_GESTURE[\s\S]*?this\.zoom\.scale <= MIN_SCALE/);
  assert.match(groups, /sheetOptions\(batch: number\)[\s\S]*?onDisappear: \(\) => \{[\s\S]*?this\.resetZoom\(\)/);
  assert.match(groups, /previewImage\(image: GroupImage\)[\s\S]*?this\.resetZoom\(\);[\s\S]*?this\.showSheet\('image'\)/);
});

test('the fixed, clipped viewport owns gestures and the title, close button and thumbnails stay outside', () => {
  const build = sheet.split('  build() {')[1];
  const viewport = build.slice(build.indexOf('Stack()'), build.indexOf('Notice('));
  assert.match(build, /Text\(this\.mediaTitle\(\)\)[\s\S]*?CHAT_THUMBNAIL_LIMIT[\s\S]*?Stack\(\)/);
  assert.match(viewport, /Stack\(\) \{\s*if \(this\.picture \|\| this\.preview\) \{\s*Image\(this\.picture \?\? this\.preview!\)[\s\S]*?\.scale\([\s\S]*?\.translate\([\s\S]*?\}\.width\('100%'\)\.layoutWeight\(1\)\.clip\(true\)/);
  assert.match(viewport, /\.onSizeChange\([\s\S]*?\.priorityGesture\(GestureGroup\(GestureMode\.Parallel/);
  assert.match(viewport, /TapGesture\(\{ count: 2 \}\)/);
  assert.match(viewport, /PinchGesture\(\{ fingers: 2[\s\S]*?this\.beginPinch\(event\)[\s\S]*?this\.updatePinch\(event\)/);
  assert.match(viewport, /PanGesture\(\{ fingers: 1[\s\S]*?this\.panStart = this\.zoom;[\s\S]*?this\.updatePan\(event\)/);
  assert.match(viewport, /\.onGestureJudgeBegin\(.*this\.judgeGesture\(info, event\)/);
  assert.doesNotMatch(viewport, /onClick|dismiss|showClose|mediaTitle\(\)\)\.fontSize/);
  assert.match(sheet, /@Watch\('onMediaChanged'\) media\?/);
  assert.match(sheet, /aboutToDisappear\(\)[\s\S]*?this\.resetImage\(\)/);
  assert.match(source, /\.bindSheet\(\$\$this\.expanded, this\.preview\(\), \{\s*title: .*showClose: true/);
  assert.match(ui('ChatPane'), /\.bindSheet\(\$\$this\.mediaOpen, this\.mediaSheet\(\), \{\s*title: .*showClose: true/);
});

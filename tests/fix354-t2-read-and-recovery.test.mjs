import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import ts from 'typescript';
import { CHAT_ATTACHMENT_MAX_BYTES } from '../entry/src/main/ets/rpc/RuntimeRpc.ets';
import { ConnectionState } from '../entry/src/main/ets/session/HostSession.ets';
import { ChatDraft } from '../entry/src/main/ets/ui/models/DetailState.ets';
import { DelayedReveal, PageRead } from '../entry/src/main/ets/ui/models/PageRead.ets';
import { CONNECTION_BANNER_DELAY_MS, shouldDelayConnectionBanner } from '../entry/src/main/ets/ui/models/Presentation.ets';

const read = path => readFileSync(new URL('../entry/src/main/' + path, import.meta.url), 'utf8');
const source = name => read('ets/ui/' + name + '.ets');
const chrome = source('Chrome'), pane = source('ChatPane'), detail = source('SessionDetailPage');
const workspace = source('WorkspaceListPage'), bots = source('BotConversationsPage');
const banner = chrome.slice(chrome.indexOf('export struct ConnectionBanner'), chrome.indexOf('export struct CenteredLoadingState'));

// Execute the production handlers without the ArkUI view DSL.
function handlers(text, names, deps = {}) {
  const methods = names.map(name => {
    const match = text.match(new RegExp('^  (?:private )?(?:async )?' + name + '\\([^]*?^  }', 'm'));
    assert.ok(match, name);
    return match[0];
  });
  const js = ts.transpile('class Page {\n' + methods.join('\n') + '\n}', { target: ts.ScriptTarget.ES2022 });
  return Function(...Object.keys(deps), js + '\nreturn new Page();')(...Object.values(deps));
}

test('pending reads stay quiet beyond four seconds and a real failure offers retry', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const pending = Promise.withResolvers(), states = [];
  const task = new PageRead().ensure(1, 'bots.chats', 1, false, false, () => pending.promise,
    assert.fail, state => states.push(state), error => error.message);
  t.mock.timers.tick(8000);
  assert.deepEqual(states.map(state => state.phase), ['loading']);
  pending.reject(Error('failed to read'));
  await task;
  assert.deepEqual(states.map(state => state.phase), ['loading', 'failed']);
  assert.equal(states.at(-1).problem, 'failed to read');
  const notice = chrome.slice(chrome.indexOf('export struct ReadNotice'), chrome.indexOf('export struct ConnectionBanner'));
  assert.match(notice, /if \(this\.read\.phase === 'failed'\) \{\s*Row[^]*Text\(this\.read\.problem\)[^]*action_retry[^]*this\.retry\(\)/);
  for (const page of [workspace, bots]) {
    assert.equal(page.match(/ReadNotice\(\{ read: this\.\w+, retry: /g).length, 2);
    assert.match(page, /phase === 'loading'\) \{\s*LoadingSkeleton/);
  }
  assert.match(pane, /if \(this\.problem && this\.online\) \{\s*Notice\([^\n]*action_retry[^\n]*this\.load\(\)/);
  assert.match(pane, /if \(this\.loading\) \{\s*LoadingSkeleton\([^\n]*loading_chat/);
});

test('slow notices and their exclusive strings are gone from both catalogs', () => {
  for (const text of [source('models/PageRead'), chrome, workspace, bots, pane, detail]) {
    assert.doesNotMatch(text, /read_slow|this\.slow\b|slowTimer|'slow'/);
  }
  for (const locale of ['base', 'en_US']) {
    const keys = JSON.parse(read('resources/' + locale + '/element/string.json')).string.map(entry => entry.name);
    for (const key of ['read_slow', 'retry_chat', 'ws_repo', 'bot_chats']) assert.ok(!keys.includes(key), key);
  }
});

test('empty session keeps centered loading until a snapshot or an actionable error', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const pending = Promise.withResolvers();
  let publish;
  const rpc = { listTabs: () => pending.promise, subscribeTabs: (_, callback) => { publish = callback; } };
  const page = Object.assign(handlers(detail, ['stopTabs', 'loadTabs'], {
    ConnectionState, isPublishedTabSnapshot: () => true, friendlyError: error => error.message, localized: String, $r: String
  }), {
    present: true, isCurrentRoute: () => true, connectedTo: () => true, state: ConnectionState.Connected,
    generation: 0, worktree: { id: 'tree' }, views: [], service: { rpcFor: () => rpc },
    publishView() {}, applyTabs() { this.tabsReady = true; }
  });
  const task = page.loadTabs();
  t.mock.timers.tick(8000);
  assert.equal(page.loading, true);
  assert.equal(page.problem, '');
  assert.match(detail, /else if \(this\.loading && !this\.problem\) \{\s*(?:\/\/[^\n]*\s*)?CenteredLoadingState/);
  publish({ type: 'snapshot' });
  assert.equal(page.loading, false);
  assert.equal(page.tabsReady, true);
  pending.reject(Error('late list failure'));
  await task;
  assert.equal(page.problem, '');
  await page.loadTabs();
  assert.equal(page.loading, false);
  assert.equal(page.problem, 'late list failure');
  assert.match(detail, /else if \(this\.problem\) \{\s*Notice\([^]*?session_sync_problem[^]*?action_retry[^]*?this\.refresh\(\)/);
  assert.match(detail, /Connected && !this\.tabsReady && !this\.problem\) \{\s*Notice\([^\n]*session_wait_tabs_publish/);
  assert.match(detail, /Connected && !this\.problem\) \{\s*Column[^\n]*\s*Text\([^\n]*session_empty/);
});

function mount(phase) {
  assert.match(banner, /@Prop @Watch\('syncReveal'\) phase:/);
  const page = Object.assign(handlers(banner, ['aboutToAppear', 'syncReveal', 'aboutToDisappear', 'build'], {
    CONNECTION_BANNER_DELAY_MS, shouldDelayConnectionBanner
  }), {
    phase, reveal: new DelayedReveal(), bannerRow() { this.rendered = true; }
  });
  page.aboutToAppear();
  return {
    change(next) { page.phase = next; page.syncReveal(); },
    visible() { page.rendered = false; page.build(); return page.rendered; },
    leave() { page.aboutToDisappear(); },
    revealed: () => page.reveal.isVisible
  };
}

test('short connections never show a banner, continuous recovery shows at 700 ms, departure cancels', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const ui = mount('connecting');
  t.mock.timers.tick(699);
  assert.equal(ui.visible(), false);
  ui.change('connected');
  t.mock.timers.tick(1000);
  assert.equal(ui.visible(), false);
  ui.change('reconnecting');
  t.mock.timers.tick(500);
  ui.change('connecting');
  t.mock.timers.tick(199);
  assert.equal(ui.visible(), false);
  t.mock.timers.tick(1);
  assert.equal(ui.visible(), true);
  ui.change('connected');
  assert.equal(ui.visible(), false);
  ui.change('reconnecting');
  t.mock.timers.tick(699);
  ui.leave();
  t.mock.timers.tick(1000);
  assert.equal(ui.revealed(), false);
  assert.equal(ui.visible(), false);
});

test('actionable connection states interrupt the delay immediately and cancel the pending reveal', t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  for (const phase of ['manual_disconnected', 'no_network', 'pair_required', 'unlock_required', 'failed', 'offline']) {
    const ui = mount('reconnecting');
    t.mock.timers.tick(699);
    assert.equal(ui.visible(), false);
    ui.change(phase);
    assert.equal(ui.visible(), true, phase);
    t.mock.timers.tick(1);
    assert.equal(ui.revealed(), false, phase);
    ui.change('connecting');
    assert.equal(ui.visible(), false);
    ui.leave();
  }
});

test('wide workspace applies the gesture inset only to the footer below the list', () => {
  const wide = workspace.match(/if \(this\.wide\) \{\s*List\(\) \{([^]*?)\} else \{\s*Stack/)[1];
  assert.match(wide, /\.padding\(\{ bottom: 8 \}\)\s*Row\(/);
  assert.equal(wide.match(/withGestureBottom\(/g).length, 1);
  assert.match(wide, /bottom: withGestureBottom\(8, this\.gestureBottom, this\.keyboardVisible\)/);
});

test('retrying a non-image over 50 MiB reports its size limit and keeps generic upload errors distinct', async () => {
  const fileIo = {
    OpenMode: {}, open: async () => ({ fd: 1 }), close: async () => {},
    stat: async () => ({ size: 50 * 1024 * 1024 + 1 })
  };
  const upload = source('ChatAttachmentPicker').match(/export (async function uploadPickedChatAttachment[^]*?^})/m)[1];
  const uploadPickedChatAttachment = Function('fileIo', 'CHAT_ATTACHMENT_MAX_BYTES',
    ts.transpile(upload, { target: ts.ScriptTarget.ES2022 }) + '\nreturn uploadPickedChatAttachment;')(fileIo, CHAT_ATTACHMENT_MAX_BYTES);
  const rpc = { uploadChatAttachment: async () => { throw Error('upload failed'); } };
  const page = Object.assign(handlers(pane, ['retryAttachment', 'transferAttachment'], {
    uploadPickedChatAttachment, friendlyError: (_, fallback) => fallback, localized: String, $r: String
  }), {
    active: true, visible: true, online: true, canWrite: true, phoneAttachments: true,
    draft: new ChatDraft(), service: { rpcFor: () => rpc }
  });
  page.draft.attachments = [{ uri: 'file', image: false, transfer: { phase: 'failed' } }];
  await page.retryAttachment(structuredClone(page.draft.attachments[0]));
  assert.match(page.sendProblem, /50 MiB/);
  assert.equal(page.draft.busy, false);
  fileIo.stat = async () => ({ size: 50 * 1024 * 1024 });
  await page.retryAttachment(structuredClone(page.draft.attachments[0]));
  assert.equal(page.sendProblem, 'app.string.attach_upload_failed');
  assert.equal(page.draft.busy, false);
});

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { agentActivityRows, chatPaneKey } from '../entry/src/main/ets/rpc/AgentActivity.ets';
import { groupBotItems } from '../entry/src/main/ets/rpc/BotRpc.ets';
import {
  activeTurnStartedAt, formatElapsedClock, runningSubtasksForChat
} from '../entry/src/main/ets/ui/models/ChatActions.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('agentActivityRows preserves real stateStartedAt and omits invalid values', () => {
  const rows = agentActivityRows('host-a', 'Desktop A', {
    worktrees: [{
      worktreeId: 'folder:home',
      repoId: 'repo-1',
      displayName: 'Home',
      path: '/home',
      agents: [
        { paneKey: 'p1', state: 'working', stateStartedAt: 1700000000000, updatedAt: 1700000005000 },
        { paneKey: 'p2', state: 'working', stateStartedAt: 0, updatedAt: 1700000006000 },
        { paneKey: 'p3', state: 'working', updatedAt: 1700000007000 }
      ]
    }]
  });
  const byPane = new Map(rows.map(row => [row.paneKey, row]));
  assert.equal(byPane.get('p1').stateStartedAt, 1700000000000);
  assert.equal(byPane.get('p2').stateStartedAt, undefined);
  assert.equal(byPane.get('p3').stateStartedAt, undefined);
});

test('turn elapsed helpers and running subtask filter use real timestamps and exclude self', () => {
  assert.equal(formatElapsedClock(0), '');
  assert.equal(formatElapsedClock(59999), '');
  assert.equal(formatElapsedClock(60000), '1:00');
  assert.equal(formatElapsedClock(78000), '1:18');
  assert.equal(formatElapsedClock(3661000), '1:01:01');

  const items = [
    { itemId: 'u1', sequence: 1, revision: 1, observedAt: 1000, body: { kind: 'message', role: 'user' } },
    { itemId: 't1', sequence: 2, revision: 1, observedAt: 2000, body: { kind: 'turn', state: 'running', userItemId: 'u1' } },
    { itemId: 't2', sequence: 3, revision: 1, body: { kind: 'turn', state: 'running', userItemId: 'u1' } }
  ];
  assert.equal(activeTurnStartedAt(items, { itemId: 't1', turn: { turnId: 'r1', state: 'running' } }, 9999), 2000);
  assert.equal(activeTurnStartedAt(items, { itemId: 't2', turn: { turnId: 'r2', state: 'running' } }, 9999), 1000);
  assert.equal(activeTurnStartedAt(items, { itemId: 'missing', turn: { turnId: 'r3', state: 'running' } }, 9999), 9999);
  assert.equal(activeTurnStartedAt(items, { itemId: 't1', turn: { turnId: 'r1', state: 'completed' } }, 0), 0);

  const selfPane = chatPaneKey('bot-home');
  const rows = [
    { hostId: 'h1', key: 'self', paneKey: selfPane, worktreeId: 'folder:home', status: 'working', title: 'Self' },
    { hostId: 'h1', key: 'child', paneKey: 'child-1', parentPaneKey: selfPane, worktreeId: 'wt-other', status: 'working', title: 'Child' },
    { hostId: 'h1', key: 'folder', paneKey: 'worker-1', worktreeId: 'folder:home', status: 'working', title: 'Folder worker' },
    { hostId: 'h1', key: 'idle', paneKey: 'idle-1', worktreeId: 'folder:home', status: 'done', title: 'Done' },
    { hostId: 'h2', key: 'other-host', paneKey: 'other-1', worktreeId: 'folder:home', status: 'working', title: 'Other host' },
    { hostId: 'h1', key: 'extra', paneKey: 'extra-1', worktreeId: 'folder:home', status: 'working', title: 'Extra' }
  ];
  const matched = runningSubtasksForChat(rows, 'h1', 'bot-home', '', 'home');
  assert.deepEqual(matched.map(row => row.key), ['child', 'folder']);

  const chatPane = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(chatPane, /turnElapsedBar\(/);
  assert.match(chatPane, /runningSubtasksBar\(/);
  assert.match(chatPane, /stopElapsedTimer\(/);
});

test('ChatComposer keeps idle bar minimal while preserving settings in the + menu and expanded bar', () => {
  const composer = read('entry/src/main/ets/ui/ChatComposer.ets');
  assert.doesNotMatch(composer, /this\.modelControl\(true\)/);
  assert.match(composer, /this\.modelOnlyControl\(\)/);
  assert.match(composer, /this\.effortControl\(\)/);
  assert.match(composer, /surfaceBlurStyle\('capsule'\)/);
  assert.match(composer, /surfaceBorder\('capsule'/);

  const chatPane = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(chatPane, /this\.optionRow\(localized\(\$r\('app\.string\.composer_settings'\)\)[\s\S]*?this\.openOptionPage\('settings'\)/);
});

test('BotItemsPage groups items into collapsible sections and highlights needs_you questions cleanly', () => {
  const items = [
    { uid: '1', number: 1, status: 'needs_you', title: '需要确认', question: { eventId: 'e1', text: '选 A 还是 B？' } },
    { uid: '2', number: 2, status: 'working', title: '隐式提问', question: { eventId: 'e2', text: '路径是否正确？' } },
    { uid: '3', number: 3, status: 'working', title: '进行中', question: null },
    { uid: '4', number: 4, status: 'planned', title: '待办', question: null },
    { uid: '5', number: 5, status: 'waiting', title: '等待', question: null },
    { uid: '6', number: 6, status: 'done', title: '完成', question: null },
    { uid: '7', number: 7, status: 'canceled', title: '取消', question: null }
  ];
  const grouped = groupBotItems(items);
  assert.deepEqual(grouped.needsYou.map(item => item.uid), ['1', '2']);
  assert.deepEqual(grouped.active.map(item => item.uid), ['3', '4', '5']);
  assert.deepEqual(grouped.closed.map(item => item.uid), ['6', '7']);

  const page = read('entry/src/main/ets/ui/BotItemsPage.ets');
  assert.match(page, /@State private needsYouOpen: boolean = true;/);
  assert.match(page, /@State private activeOpen: boolean = true;/);
  assert.match(page, /@State private closedOpen: boolean = false;/);
  assert.match(page, /bot_items_group_needs_you/);
  assert.match(page, /bot_items_group_active/);
  assert.match(page, /bot_items_group_closed/);
  assert.match(page, /app\.media\.ui_help_circle/);
  assert.match(page, /item\.question\.text/);

  const botRpc = read('entry/src/main/ets/rpc/BotRpc.ets');
  assert.doesNotMatch(botRpc, /interface BotItemQuestion \{[^}]*options/);
});

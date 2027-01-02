import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  firstUserMessageTitle,
  isGenericSessionTitle,
  isHighlightedTabState,
  sessionHeaderSubtitle,
  sessionHeaderTitle,
  sessionProjectName
} from '../entry/src/main/ets/ui/models/SessionHeader.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('isGenericSessionTitle identifies placeholder agent titles without hiding real conversation names', () => {
  for (const title of [
    '',
    '   ',
    'Antigravity Chat',
    'antigravity chat',
    'Antigravity',
    'Codex Chat',
    'Claude Code Chat',
    'Claude Session',
    'Agent',
    'New chat',
    'Untitled',
    '新对话',
    '新会话',
    '未命名会话',
    '未命名对话'
  ]) {
    assert.equal(isGenericSessionTitle(title), true, `expected generic: ${JSON.stringify(title)}`);
  }

  for (const title of [
    '修复登录页跳转问题',
    'Refactor DetailHeader layout',
    'Antigravity 标题优化',
    'Codex PR #123 review'
  ]) {
    assert.equal(isGenericSessionTitle(title), false, `expected real title: ${JSON.stringify(title)}`);
  }
});

test('firstUserMessageTitle extracts a concise opener only when loaded from the start of the conversation', () => {
  const rows = [
    { key: 'a0', role: 'user', automation: { runId: 'r1' }, sections: [{ kind: 'markdown', detail: 'Automated task' }] },
    { key: 'a1', role: 'user', sections: [{ kind: 'attachment', title: 'Image attachment', image: true }] },
    { key: 'a2', role: 'user', sections: [{ kind: 'markdown', detail: '  帮我看看\n这个标题栏为什么显示空闲  ' }] },
    { key: 'a3', role: 'assistant', sections: [{ kind: 'markdown', detail: '好的' }] }
  ];

  assert.equal(firstUserMessageTitle(rows, false), '');
  assert.equal(firstUserMessageTitle(rows, true), '帮我看看 这个标题栏为什么显示空闲');

  const longRows = [
    { key: 'l1', role: 'user', sections: [{ kind: 'markdown', detail: 'A'.repeat(60) }] }
  ];
  assert.equal(firstUserMessageTitle(longRows, true, 12), 'AAAAAAAAAAAA…');
});

test('sessionProjectName prefers repo displayName, handles folder workspaces and path fallbacks', () => {
  assert.equal(
    sessionProjectName(
      { id: 'wt-1', repoId: 'r1', displayName: 'main', path: 'D:\\Project\\OrcaNext', isMainWorktree: true },
      { id: 'r1', displayName: 'OrcaNext' }
    ),
    'OrcaNext'
  );
  assert.equal(
    sessionProjectName(
      { id: 'wt-1', repoId: 'r1', displayName: 'main', path: 'D:\\Project\\OrcaNext', isMainWorktree: true }
    ),
    'OrcaNext'
  );
  assert.equal(
    sessionProjectName(
      { id: 'wt-2', repoId: 'r1', displayName: 'feat-ui', path: 'D:\\Project\\OrcaNext\\feat-ui', isMainWorktree: false }
    ),
    'OrcaNext'
  );
  assert.equal(
    sessionProjectName(
      { id: 'folder:D:\\Notes', repoId: '', displayName: 'My Notes', path: 'D:\\Notes' }
    ),
    'My Notes'
  );
  assert.equal(
    sessionProjectName({ id: 'global-floating-terminal', repoId: '', displayName: 'Floating' }),
    ''
  );
});

test('sessionHeaderSubtitle shows project name instead of idle/desktop-active state while preserving active states', () => {
  assert.equal(isHighlightedTabState('idle'), false);
  assert.equal(isHighlightedTabState(''), false);
  assert.equal(isHighlightedTabState('done'), false);
  assert.equal(isHighlightedTabState('ready'), false);
  assert.equal(isHighlightedTabState('working'), true);
  assert.equal(isHighlightedTabState('permission'), true);
  assert.equal(isHighlightedTabState('waiting'), true);
  assert.equal(isHighlightedTabState('interrupted'), true);
  assert.equal(isHighlightedTabState('failed'), true);

  assert.equal(sessionHeaderSubtitle('OrcaNext', 'idle', '空闲', true), 'OrcaNext');
  assert.equal(sessionHeaderSubtitle('OrcaNext', '', '桌面当前标签', true), 'OrcaNext');
  assert.equal(sessionHeaderSubtitle('OrcaNext', 'done', '已完成', true), 'OrcaNext');
  assert.equal(sessionHeaderSubtitle('OrcaNext', 'working', '工作中', true), 'OrcaNext · 工作中');
  assert.equal(sessionHeaderSubtitle('OrcaNext', 'permission', '等待权限', true), 'OrcaNext · 等待权限');
  assert.equal(sessionHeaderSubtitle('OrcaNext', 'working', '工作中', false), '');
  assert.equal(sessionHeaderSubtitle('', 'idle', '空闲', true), '空闲');
});

test('sessionHeaderTitle resolves real conversation title from tab, activity, and first user message', () => {
  const tree = { id: 'wt-1', repoId: 'r1', displayName: 'OrcaNext' };
  assert.equal(sessionHeaderTitle(undefined, tree, 'chat', '终端', 'Agent'), 'OrcaNext');

  const renamed = { id: 't1', type: 'agent-session', sessionId: 's1', title: 'Antigravity Chat', customTitle: '我的自定义标题', isActive: true };
  assert.equal(sessionHeaderTitle(renamed, tree, 'chat', '终端', 'Agent', '活动标题', '首条消息'), '我的自定义标题');

  const titled = { id: 't2', type: 'agent-session', sessionId: 's2', title: '优化会话标题栏', isActive: true };
  assert.equal(sessionHeaderTitle(titled, tree, 'chat', '终端', 'Agent', '活动标题', '首条消息'), '优化会话标题栏');

  const generic = { id: 't3', type: 'agent-session', sessionId: 's3', title: 'Antigravity Chat', isActive: true };
  assert.equal(sessionHeaderTitle(generic, tree, 'chat', '终端', 'Agent', '修复导航栏显示', '首条消息'), '修复导航栏显示');
  assert.equal(sessionHeaderTitle(generic, tree, 'chat', '终端', 'Agent', 'Antigravity Chat', '首条用户消息'), '首条用户消息');
  assert.equal(sessionHeaderTitle(generic, tree, 'chat', '终端', 'Agent', '', ''), 'Antigravity Chat');
  assert.equal(sessionHeaderTitle(generic, tree, 'terminal', '终端', 'Agent', '修复导航栏显示', ''), '修复导航栏显示 · 终端');

  const terminal = { id: 't4', type: 'terminal', title: 'Agent', isActive: true };
  assert.equal(sessionHeaderTitle(terminal, tree, 'terminal', '终端', '终端', '不应该覆盖终端', ''), 'Agent');
});

test('SessionDetailPage, ChatPane, and Index wire conversation title and project name into DetailHeader', () => {
  const session = read('entry/src/main/ets/ui/SessionDetailPage.ets');
  assert.match(session, /@Prop activityRows: AgentActivityRow\[\] = \[\];/);
  assert.match(session, /this\.resolveProjectRepo\(\)/);
  assert.match(session, /title:\s*this\.headerTitleText\(\)/);
  assert.match(session, /status:\s*this\.headerSubtitleText\(\)/);
  assert.match(session, /onFirstUserMessage:/);

  const chat = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(chat, /onFirstUserMessage\?: \(sessionId: string, title: string\) => void;/);
  assert.match(chat, /firstUserMessageTitle\(display, !this\.hasOlder\)/);

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /SessionDetailPage\(\{[\s\S]*?activityRows:\s*this\.agentRows/);
});

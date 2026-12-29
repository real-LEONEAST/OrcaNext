import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
  botFolderWorktreeTarget, botItemTimestamp, formatDecisionAnswer, formatRelativeTime,
  stripMarkdownPreview, summarizeBotLive
} from '../entry/src/main/ets/rpc/BotRpc.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('botItemTimestamp picks the right verified timestamp for active and closed items', () => {
  assert.equal(botItemTimestamp({ status: 'working', lastActivityAt: 300, updatedAt: 200, createdAt: 100 }), 300);
  assert.equal(botItemTimestamp({ status: 'working', updatedAt: 200, createdAt: 100 }), 200);
  assert.equal(botItemTimestamp({ status: 'planned', createdAt: 100 }), 100);
  assert.equal(botItemTimestamp({ status: 'done', closedAt: 400, lastActivityAt: 300 }), 400);
  assert.equal(botItemTimestamp({ status: 'canceled', lastActivityAt: 300 }), 300);
  assert.equal(botItemTimestamp({ status: 'planned' }), 0);
});

test('formatRelativeTime formats real timestamps into concise labels and ignores invalid values', () => {
  const now = 1700000000000;
  assert.equal(formatRelativeTime(0, now), '');
  assert.equal(formatRelativeTime(undefined, now), '');
  assert.equal(formatRelativeTime(now - 10000, now), '刚刚');
  assert.equal(formatRelativeTime(now - 10 * 60000, now), '10 分钟');
  assert.equal(formatRelativeTime(now - 7 * 3600000, now), '7 小时');
  assert.equal(formatRelativeTime(now - 3 * 86400000, now), '3 天');
});

test('stripMarkdownPreview cleans markdown syntax for Bot list previews', () => {
  assert.equal(stripMarkdownPreview('**重点** `src/index.ts` 已更新'), '重点 src/index.ts 已更新');
  assert.equal(stripMarkdownPreview('# 标题\n- 查看 [PR #12](https://example.com/12)\n```js\nconst a=1\n```'), '标题 查看 PR #12');
  assert.equal(stripMarkdownPreview('> 引用 *斜体* ~~旧内容~~'), '引用 斜体 旧内容');
  assert.equal(stripMarkdownPreview(null), '');
});

test('summarizeBotLive maps chatTree live state, running workers, and clean previews', () => {
  const idle = summarizeBotLive([
    { chatId: 'c1', title: 'Main', origin: 'home', closed: false, live: 'idle', lastActiveAt: 2000, preview: '**已完成** `构建`' },
    { chatId: 'c2', title: 'Old', origin: 'chat', closed: false, live: 'idle', lastActiveAt: 1000, preview: '旧消息' }
  ], 0);
  assert.deepEqual(idle, { state: 'idle', needsYouCount: 0, workingCount: 0, workerCount: 0, unread: false,
    preview: '已完成 构建', lastActiveAt: 2000 });

  const dispatchedOnly = summarizeBotLive([
    { chatId: 'c1', title: 'Main', origin: 'home', closed: false, live: 'idle', runningTotal: 2,
      running: [{ state: 'running' }, { state: 'running' }], unread: true, lastActiveAt: 2600 }
  ], 0);
  assert.equal(dispatchedOnly.state, 'idle');
  assert.equal(dispatchedOnly.workingCount, 0);
  assert.equal(dispatchedOnly.workerCount, 2);
  assert.equal(dispatchedOnly.unread, true);

  const workerNeedsYou = summarizeBotLive([
    { chatId: 'c1', title: 'Main', origin: 'home', closed: false, live: 'idle', runningTotal: 1,
      running: [{ state: 'needs-you' }], unread: false }
  ], 0);
  assert.equal(workerNeedsYou.state, 'needs-you');
  assert.equal(workerNeedsYou.workingCount, 0);
  assert.equal(workerNeedsYou.workerCount, 0);

  const working = summarizeBotLive([
    { chatId: 'c1', title: 'Main', origin: 'home', closed: false, live: 'replying', runningTotal: 2, lastActiveAt: 3000 },
    { chatId: 'c2', title: 'Side', origin: 'chat', closed: false, live: 'replying', lastActiveAt: 2500 }
  ], 0);
  assert.equal(working.state, 'replying');
  assert.equal(working.workingCount, 2);
  assert.equal(working.workerCount, 2);

  const needsYou = summarizeBotLive([
    { chatId: 'c1', title: 'Main', origin: 'home', closed: false, live: 'needs-you', runningTotal: 1 }
  ], 1);
  assert.equal(needsYou.state, 'needs-you');
  assert.equal(needsYou.needsYouCount, 1);
  assert.equal(needsYou.workingCount, 0);
  assert.equal(needsYou.workerCount, 1);
});

test('formatDecisionAnswer uses bare single answers and headed lines only for multi-question asks', () => {
  const decision = {
    question: '如何处理测试包？',
    replies: [{ label: '重新生成', recommended: true }, { label: '直接看 PR' }],
    multi: false
  };
  assert.equal(formatDecisionAnswer(decision, ['重新生成']), '重新生成');
  assert.equal(formatDecisionAnswer(decision, ['重新生成'], true), '如何处理测试包？ → 重新生成');
  assert.equal(formatDecisionAnswer({ question: '', replies: [] }, ['方案 A', '方案 B']), '方案 A, 方案 B');
  assert.equal(formatDecisionAnswer(decision, ['  ']), '');

  assert.equal(botFolderWorktreeTarget('home'), 'id:folder:home');
  assert.equal(botFolderWorktreeTarget('folder:abc'), 'id:folder:abc');
  assert.equal(botFolderWorktreeTarget('id:folder:xyz'), 'id:folder:xyz');
  assert.equal(botFolderWorktreeTarget('   '), '');
  assert.equal(botFolderWorktreeTarget(undefined), '');
});

test('P2 UI components wire decisions, read-only Bot files, segmented shell, expanded usage, and single-page automations', () => {
  const itemsPage = read('entry/src/main/ets/ui/BotItemsPage.ets');
  const listCard = itemsPage.slice(itemsPage.indexOf('  needsYouCard('), itemsPage.indexOf('  compactItemRow('));
  const detail = itemsPage.slice(itemsPage.indexOf('  itemDetail() {'), itemsPage.indexOf('  build() {'));
  const listAsk = itemsPage.slice(itemsPage.indexOf('struct BotListAsk'));
  assert.match(listCard, /BotListAsk\(\{[^]*?onSubmit: .*this\.submitDecisionReply\(card, false\)/);
  assert.doesNotMatch(listCard, /BotItemDecisionCard\(\{/);
  assert.match(listAsk, /onSubmit: \(\) => this\.onSubmit\(card\)/);
  assert.match(detail, /onSubmit: .*this\.submitDecisionReply\(card, true\)/);
  const card = read('entry/src/main/ets/ui/BotItemDecisionCard.ets');
  const chat = read('entry/src/main/ets/ui/BotItemChatCard.ets');
  for (const builder of [listAsk, detail, chat]) {
    assert.match(builder, /BotItemDecisionCard\(\{/);
    assert.match(builder, /ask: card\.ask,[^]*?answers: card\.answers/);
    assert.match(builder, /isCurrent: \(\) =>/);
    assert.doesNotMatch(builder, /\.ask!|ask: (?:this\.detailAsk|this\.answers\.ask)/);
  }
  assert.match(itemsPage, /struct BotListAsk[^]*?@ObjectLink answers: BotAskState[^]*?ForEach\(askCards\([^]*?=> card\.key/);
  assert.match(detail, /ForEach\(askCards\([^]*?=> card\.key/);
  assert.match(chat, /ForEach\(this\.showAnswer\(\) \? askCards\([^]*?=> card\.key/);
  assert.doesNotMatch(card, /@Prop ask:|this\.ask[.!]|\.maxLines\(/);
  assert.match(card, /ForEach\(this\.questions\(\)/);
  assert.match(card, /Text\(decision\.question\)/);
  assert.match(card, /bot_reply_other/);
  assert.match(card, /bot_reply_recommended/);
  assert.match(card, /canSendDecision\(/);
  assert.doesNotMatch(card, /TextOverflow\.Ellipsis/);
  assert.match(itemsPage, /itemAutomationsSection\(/);
  assert.match(itemsPage, /bot_view_automations[^]*?this\.onAutomations\(this\.bot\)/);
  assert.match(itemsPage, /this\.canCreateAutomation && this\.online\(\)[^]*?auto_new[^]*?this\.onCreateAutomation\(\)/);
  assert.match(itemsPage, /groupBotItems\(this\.items\)\.needsYou[^]*?filterMode === 'unread'/);

  const filesPane = read('entry/src/main/ets/ui/BotFilesPane.ets');
  assert.match(filesPane, /botFolderWorktreeTarget\(this\.folderWorkspaceId\)/);
  assert.match(filesPane, /\.workspace\.readDir\(/);
  assert.match(filesPane, /\.workspace\.readFile\(/);
  assert.match(filesPane, /\.workspace\.searchFiles\(/);
  assert.doesNotMatch(filesPane, /\.files\(|mutate\(|save\(|upload\(|delete/i);

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /botSegmentBar\(/);
  assert.match(index, /BotFilesPane\(/);
  assert.match(index, /embedded: true/);

  const usage = read('entry/src/main/ets/ui/AccountUsageSheet.ets');
  assert.match(usage, /@State private expanded: boolean = true;/);
  assert.match(usage, /SegmentedControl\(/);
  assert.match(usage, /usage_mode_used/);
  assert.match(usage, /usage_mode_remaining/);
  assert.match(usage, /aux_usage_percent_used/);
  assert.match(usage, /aux_usage_percent_remaining/);
  assert.match(usage, /aux_usage_active/);
  assert.doesNotMatch(usage, /%d%/);

  const autos = read('entry/src/main/ets/ui/AutomationsPage.ets');
  assert.match(autos, /auto_recent_runs/);
  assert.match(autos, /ButtonType\.Circle/);
  assert.doesNotMatch(autos, /app\.media\.ui_plus/);
});

test('bottom navigation aligns to 5 official tabs with More sheet and no placeholder buttons', () => {
  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /\$r\('app\.string\.nav_activity'\)/);
  assert.match(index, /\$r\('app\.string\.nav_bots'\)/);
  assert.match(index, /\$r\('app\.string\.nav_sessions'\)/);
  assert.match(index, /\$r\('app\.string\.nav_usage_full'\)/);
  assert.match(index, /\$r\('app\.string\.nav_more'\)/);
  assert.match(index, /this\.botsBadgeCount/);
  assert.match(index, /moreSheet\(/);
  assert.match(index, /this\.changeSection\('automation'\)/);
  assert.match(index, /this\.openDetail\('settings'\)/);
  assert.match(index, /this\.openDetail\('artifacts'\)/);
  assert.match(index, /this\.openDetail\('tasks'\)/);
  assert.doesNotMatch(index, /任务中心/);
});

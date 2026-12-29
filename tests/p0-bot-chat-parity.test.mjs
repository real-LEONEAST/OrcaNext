import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { agentMail } from '../entry/src/main/ets/rpc/AgentMail.ets';
import { filterAutomationsByBot, preferredBotIndex } from '../entry/src/main/ets/rpc/AutomationRpc.ets';
import { botItemMailUpdate, botItemNoteUpdate } from '../entry/src/main/ets/rpc/BotItemMail.ets';
import { ChatTailCache } from '../entry/src/main/ets/storage/ChatTailCache.ets';
import { formatQuoteDraft, streamingAssistantKey } from '../entry/src/main/ets/ui/models/ChatActions.ets';
import { canRouteBotItem } from '../entry/src/main/ets/ui/models/BotTurnEffects.ets';
import { chatSections } from '../entry/src/main/ets/ui/models/ChatMarkdown.ets';
import { sameTranscriptMessage, transcriptRows } from '../entry/src/main/ets/ui/models/ChatTranscript.ets';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');

test('DetailHeader supports optional avatar and up to two quick actions with ellipsis truncation', () => {
  const header = read('entry/src/main/ets/ui/DetailHeader.ets');
  assert.match(header, /export interface HeaderQuickAction/);
  assert.match(header, /@Prop avatarBot\?: DesktopBot = undefined;/);
  assert.match(header, /@Prop quickActions: HeaderQuickAction\[\] = \[\];/);
  assert.match(header, /this\.quickActions\.slice\(0, 2\)/);
  assert.match(header, /@Prop tabAction\?: HeaderQuickAction/);
  assert.match(header, /if \(this\.tabAction && this\.quickActions\.length\) \{\s+Row\(\{ space: 2 \}\) \{\s+ForEach\(this\.quickActions\.slice\(0, 1\)/);
  assert.match(header, /if \(!this\.tabAction \|\| !this\.quickActions\.length\) \{\s+if \(this\.actions\.length\)/);
  assert.ok(header.indexOf('.bindMenu(this.moreActions())') < header.indexOf('this.tabCountButton()'));
  assert.doesNotMatch(header, /this\.quickActionButton\(this\.tabAction\)/);
  assert.doesNotMatch(header, /this\.quickActionButton\(this\.quickActions\[0\]\)/);
  assert.match(header, /\.accessibilityText\(item\.label\)/);
  assert.match(header, /this\.onRefresh\(\)/);
  assert.match(header, /action: this\.onBack/);
  const session = read('entry/src/main/ets/ui/SessionDetailPage.ets');
  assert.match(session, /publishedTabCount\(this\.publishedTabs, this\.tabsReady\)/);
  assert.match(session, /localizedArgs\(\$r\('app.string.bot_tab_count'\), count\), badgeText: tabBadgeText\(count\)/);
  assert.match(session, /infoTitle: worktreeTitle\(this\.worktree!\)/);
  assert.match(session, /actions: this\.sessionActions\(\)/);
  assert.match(session, /tabAction: this\.tabsAction\(\)/);
  assert.match(session, /if \(this\.launchOnOpen && !this\.createdSessionId && !this\.launchSuggested && this\.canLaunch\(\)\)/);
  assert.match(session, /NewTabSheet\(\{\s+mode: 'workspace'[\s\S]+onOpenWorkspaceAgent: [\s\S]+onCreateTerminal:[\s\S]+onCreateBlankWeb:/);
  assert.match(header, /BotAvatar\(\{ bot: this\.avatarBot, hostId: this\.avatarHostId, avatarSize: 28/);
  assert.match(header, /\.maxLines\(1\)\.textOverflow\(\{ overflow: TextOverflow\.Ellipsis \}\)/);

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /avatarBot: this\.route!\.bot, avatarHostId: this\.route!\.hostId/);
  assert.match(index, /quickActions: this\.headerQuickActions\(\)/);
  assert.match(index, /localizedArgs\(\$r\('app\.string\.bot_tab_count'\), count\)/);
  assert.match(index, /this\.paths\.replacePath\(\{ name: routeName, param: new BotRoute/);
  assert.match(index, /private openBotItems\(/);
  assert.match(index, /private openBotItemChat\(/);
});

test('quote formatter and streaming assistant detection support the minimal assistant action bar', () => {
  assert.equal(formatQuoteDraft('', '   '), '');
  assert.equal(formatQuoteDraft('已有草稿', ''), '已有草稿');
  assert.equal(formatQuoteDraft('', '第一行\n第二行'), '> 第一行\n> 第二行\n\n');
  assert.equal(formatQuoteDraft('补充：', '结论如下'), '补充：\n\n> 结论如下\n\n');
  const huge = 'a'.repeat(5000);
  const clipped = formatQuoteDraft('', huge);
  assert.ok(clipped.startsWith('> '));
  assert.ok(clipped.length < 4020);
  assert.ok(clipped.endsWith('…\n\n'));

  const rows = [
    { key: 'u1', role: 'user' },
    { key: 'a1', role: 'assistant' },
    { key: 't1', role: '' },
    { key: 'a2', role: 'assistant' }
  ];
  assert.equal(streamingAssistantKey(rows, false), '');
  assert.equal(streamingAssistantKey(rows, true), 'a2');
  assert.equal(streamingAssistantKey([...rows, { key: 'u2', role: 'user' }], true), '');

  const chat = read('entry/src/main/ets/ui/ChatMessage.ets');
  assert.match(chat, /if \(this\.row\.value\.role === 'assistant'\) \{\s*return '';\s*\}/);
  assert.match(chat, /chat_copy_message/);
  assert.match(chat, /chat_more_actions/);
  assert.match(chat, /chat_copy_full/);
  assert.match(chat, /chat_quote_reply/);
  assert.match(chat, /this\.row\.value\.role === 'assistant' && !this\.streaming &&\s*\(!!this\.row\.value\.copyText\?\.trim\(\) \|\| !!this\.row\.value\.turnEffects\?\.length\)/);
  assert.match(chat, /if \(this\.row\.value\.copyText\?\.trim\(\)\) \{\s*this\.copyActions\(\)\s*\}\s*if \(this\.row\.value\.turnEffects\?\.length\)/);
});

test('Bot item updates expose card metadata, survive tail cache, and wire item navigation', async () => {
  const note = botItemNoteUpdate(
    [{ event: 'status', number: 42, title: '对齐顶栏', from: 'planned', to: 'working' }],
    'bot',
    'm100',
    'OrcaNext开发总监'
  );
  assert.equal(note.items.length, 1);
  const [moved] = note.items;
  assert.equal(moved.number, 42);
  assert.equal(moved.title, '对齐顶栏');
  assert.equal(moved.status, 'working');
  assert.equal(moved.action, '待办 → 进行中');
  assert.match(moved.detail, /OrcaNext开发总监 变更了状态/);

  const mail = botItemMailUpdate(
    'Your owner updated (item 7 "检查兼容")',
    '- item 7 "检查兼容": moved it to Done (event e12)',
    [{ number: 7, eventId: 'e12' }],
    'msg_item_e12'
  );
  assert.equal(mail.items.length, 1);
  const [done] = mail.items;
  assert.equal(done.number, 7);
  assert.equal(done.title, '检查兼容');
  assert.equal(done.status, 'done');
  assert.equal(done.action, '已完成');
  assert.match(done.detail, /你变更了状态/);

  const rawItem = {
    itemId: 'note-42',
    sequence: 1,
    revision: 1,
    observedAt: 1796465560891,
    body: {
      kind: 'bot-item-note',
      by: 'bot',
      noteId: 'm100',
      owner: { name: '开发总监' },
      entries: [{ event: 'status', number: 42, title: '对齐顶栏', from: 'planned', to: 'working' }]
    }
  };
  const parsed = agentMail(rawItem);
  assert.equal(parsed.items[0].number, 42);
  assert.equal(parsed.items[0].status, 'working');

  let saved = '';
  const cache = new ChatTailCache('', async value => { saved = value; });
  cache.write('host', 'bot-home', 'epoch', [rawItem]);
  await cache.flush();
  const cached = new ChatTailCache(saved).read('host', 'bot-home');
  const rows = transcriptRows(cached.items.map(item => ({ item, sections: chatSections(item.body) })), true);
  assert.equal(rows[0].mail.items[0].number, 42);
  assert.equal(rows[0].mail.items[0].title, '对齐顶栏');
  assert.equal(rows[0].mail.items[0].status, 'working');

  const changed = {
    ...rows[0],
    mail: { ...rows[0].mail, items: [{ ...rows[0].mail.items[0], status: 'done' }] }
  };
  assert.equal(sameTranscriptMessage(rows[0], changed), false);

  const itemsPage = read('entry/src/main/ets/ui/BotItemsPage.ets');
  assert.match(itemsPage, /@Prop initialItemNumber: number = 0;/);
  assert.match(itemsPage, /this\.items\.find\(item => item\.number === this\.initialItemNumber\)/);
  assert.match(itemsPage, /bot_item_not_found/);

  const chat = read('entry/src/main/ets/ui/ChatMessage.ets');
  assert.match(chat, /if \(this\.summaries\(\)\.length\) \{\s*this\.itemCards\(\)/);
  assert.match(chat, /BotItemChatCard\(\{ summary,/);
  const card = read('entry/src/main/ets/ui/BotItemChatCard.ets');
  assert.match(card, /this\.onOpenItem\(this\.summary\.number, this\.summary\.itemEventId \?\? this\.itemEventId,\s*this\.summary\.uid, this\.summary\.ownerBotId, this\.summary\.questionId\)/);
  const pane = read('entry/src/main/ets/ui/ChatPane.ets');
  assert.match(pane, /canOpenItem: this\.online && this\.canOpenBotItem, botChat: !!this\.botId,\s*onOpenItem: this\.onOpenItem/);
  assert.match(chat, /canOpenItem: canRouteBotItem\(this\.canOpenItem, this\.botChat, summary\.ownerBotId\)/);
  assert.equal(canRouteBotItem(true, true), true, 'Bot chat can supply the current owner');
  assert.equal(canRouteBotItem(true, false), false, 'ordinary chat without an owner stays local');
  assert.equal(canRouteBotItem(true, false, '   '), false);
  assert.equal(canRouteBotItem(true, false, 'bot-A'), true, 'explicit owner can be verified via listBots');
  for (const botChat of [true, false]) {
    assert.equal(canRouteBotItem(false, botChat, 'bot-A'), false, 'offline or unsupported host');
  }
});

test('automations filter by bot id, prefill selected bot on create, and keep global tab unchanged', () => {
  const rows = [
    { id: 'a1', bot: { botId: 'bot-a', runsIn: 'new', resultsTo: 'none' } },
    { id: 'a2', bot: { botId: 'bot-b', runsIn: 'new', resultsTo: 'none' } },
    { id: 'a3', bot: null }
  ];
  assert.deepEqual(filterAutomationsByBot(rows, '').map(row => row.id), ['a1', 'a2', 'a3']);
  assert.deepEqual(filterAutomationsByBot(rows, '  ').map(row => row.id), ['a1', 'a2', 'a3']);
  assert.deepEqual(filterAutomationsByBot(rows, 'bot-a').map(row => row.id), ['a1']);
  assert.deepEqual(filterAutomationsByBot(rows, 'bot-missing'), []);

  const bots = [{ id: 'bot-a' }, { id: 'bot-b' }, { id: 'bot-c' }];
  assert.equal(preferredBotIndex(bots, 'bot-b'), 1);
  assert.equal(preferredBotIndex(bots, 'bot-missing'), 0);
  assert.equal(preferredBotIndex(bots, ''), 0);

  const page = read('entry/src/main/ets/ui/AutomationsPage.ets');
  assert.match(page, /@Prop initialBotId: string = '';/);
  assert.match(page, /filterAutomationsByBot\(this\.automations, this\.activeBotFilterId\)/);
  assert.match(page, /this\.formBot = !!prefillBotId;/);
  assert.match(page, /preferredBotIndex\(this\.bots, prefillBotId\)/);
  assert.match(page, /auto_show_all/);
  assert.match(page, /auto_filtered_by_bot/);

  const index = read('entry/src/main/ets/pages/Index.ets');
  assert.match(index, /class HostToolsRoute \{[\s\S]*?readonly initialBotId: string;/);
  assert.match(index, /AutomationsPage\(\{ service: this\.client, hostId: this\.hostId, root: true,\s*bottomInset: this\.bottomInset\(\),\s*gestureBottom: this\.metrics\.gestureBottom \?\? 0, keyboardVisible: this\.metrics\.keyboardVisible,\s*onSwitchHost:/);
  assert.match(index, /AutomationsPage\(\{ service: this\.client, hostId: \(param as HostToolsRoute\)\.hostId,\s*gestureBottom: this\.metrics\.gestureBottom \?\? 0, keyboardVisible: this\.metrics\.keyboardVisible,\s*initialBotId: \(param as HostToolsRoute\)\.initialBotId/);

  // A2 moves Bot-scoped automations out of the root overflow. Keep checking the
  // reachable Items action and its original host instead of requiring that duplicate.
  const items = read('entry/src/main/ets/ui/BotItemsPage.ets');
  assert.match(items, /this\.onAutomations\(this\.bot\)/);
  assert.match(index, /new HostToolsRoute\(\(param as BotItemsRoute\)\.hostId, bot\.id, bot\.name\)/);
});

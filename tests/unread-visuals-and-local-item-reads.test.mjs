import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { BotItemReadStore } from '../entry/src/main/ets/storage/BotItemReadStore.ets';
import { isChatActivityUnread } from '../entry/src/main/ets/ui/models/BotChatGroups.ets';

const read = rel => readFileSync(new URL('../entry/src/main/ets/' + rel, import.meta.url), 'utf8');

test('BotItemReadStore isolates by pairingIdentity, hostId, botId, itemUid, enforces capacity & TTL, re-lights on newer events, and never clears siblings', () => {
  let clock = 10_000;
  const store = new BotItemReadStore(() => clock, 3, 60_000, false);

  const itemA = { uid: 'item-a', lastEventId: 'e10', othersLastEventId: 'e10' };
  const itemB = { uid: 'item-b', lastEventId: 'e12', othersLastEventId: 'e12' };

  assert.equal(store.isUnread('pair-1', 'h1', 'bot-1', itemA.uid, itemA, 'e5'), true);
  assert.equal(store.isUnread('pair-1', 'h1', 'bot-1', itemB.uid, itemB, 'e5'), true);

  // Viewing itemA clears ONLY itemA at e10, leaving sibling itemB unread
  assert.equal(store.recordViewed('pair-1', 'h1', 'bot-1', itemA.uid, itemA.othersLastEventId, itemA.lastEventId), true);
  assert.equal(store.isUnread('pair-1', 'h1', 'bot-1', itemA.uid, itemA, 'e5'), false);
  assert.equal(store.isUnread('pair-1', 'h1', 'bot-1', itemB.uid, itemB, 'e5'), true);

  // Isolation across pairing identity, host, and bot
  assert.equal(store.isUnread('pair-2', 'h1', 'bot-1', itemA.uid, itemA, 'e5'), true);
  assert.equal(store.isUnread('pair-1', 'h2', 'bot-1', itemA.uid, itemA, 'e5'), true);
  assert.equal(store.isUnread('pair-1', 'h1', 'bot-2', itemA.uid, itemA, 'e5'), true);

  // Newer event from others lights itemA back up immediately!
  const itemANewer = { uid: 'item-a', lastEventId: 'e11', othersLastEventId: 'e11' };
  assert.equal(store.isUnread('pair-1', 'h1', 'bot-1', itemA.uid, itemANewer, 'e5'), true);
  // Owner-only event (othersLastEventId stays e10) does NOT falsely re-light unread
  const itemAOwnerOnly = { uid: 'item-a', lastEventId: 'e15', othersLastEventId: 'e10' };
  assert.equal(store.isUnread('pair-1', 'h1', 'bot-1', itemA.uid, itemAOwnerOnly, 'e5'), false);

  // Bounded capacity evicts oldest entries
  clock += 100;
  store.recordViewed('pair-1', 'h1', 'bot-1', 'item-2', 'e2');
  clock += 100;
  store.recordViewed('pair-1', 'h1', 'bot-1', 'item-3', 'e3');
  clock += 100;
  store.recordViewed('pair-1', 'h1', 'bot-1', 'item-4', 'e4');
  assert.equal(store.size(), 3);
  assert.equal(store.seenEventNumber('pair-1', 'h1', 'bot-1', itemA.uid), 0, 'oldest entry evicted when cap exceeded');
  assert.equal(store.seenEventNumber('pair-1', 'h1', 'bot-1', 'item-4'), 4);

  // Host forget removes ONLY that host
  store.recordViewed('pair-1', 'h2', 'bot-1', 'item-h2', 'e7');
  store.forgetHost('h1');
  assert.equal(store.seenEventNumber('pair-1', 'h1', 'bot-1', 'item-4'), 0);
  assert.equal(store.seenEventNumber('pair-1', 'h2', 'bot-1', 'item-h2'), 7);

  // Age expiry clears stale local records
  clock += 60_001;
  assert.equal(store.seenEventNumber('pair-1', 'h2', 'bot-1', 'item-h2'), 0);
});

test('List surfaces eliminate unread text labels, use bell/dot icons + bold titles, keep a11y/filters/menus, and avoid rebuilding spinner rings on unread-only updates', () => {
  const feed = read('ui/AgentFeedSection.ets');
  const activity = read('ui/ActivityPage.ets');
  const workspaces = read('ui/WorkspaceListPage.ets');
  const items = read('ui/BotItemsPage.ets');
  const index = read('pages/Index.ets');
  const botConv = read('ui/BotConversationsPage.ets');

  // Feed uses bell icon + SemiBold title and stable row key (no ring rebuild on unread flip)
  assert.match(feed, /UnreadBellIcon\(/);
  assert.match(feed, /this\.row\.unread \? FontWeight\.Bold : FontWeight\.Medium/);
  assert.match(feed, /ForEach\(rows\.map\(row => row\.key\),[\s\S]*?\(key: string\) => key\)/);

  // Sessions use SessionActivityRowItem with stable sessionRowKey (omits unread) + dot/check + Bold/Regular title (no bell icon)
  const keyFn = index.slice(index.indexOf('private sessionRowKey('), index.indexOf('sessionActivityRow('));
  assert.doesNotMatch(keyFn, /unread/, 'sessionRowKey must stay stable across unread-only changes so WorkingSpinnerRing is not rebuilt');
  const sessionRowItem = index.slice(index.indexOf('struct SessionActivityRowItem'), index.indexOf('@Entry({ useSharedStorage: true })'));
  assert.doesNotMatch(sessionRowItem, /UnreadBellIcon\(/);
  assert.match(sessionRowItem, /this\.row\.unread \? FontWeight\.Bold : FontWeight\.Regular/);

  // ActivityPage uses ActivityRowItem with stable key + bell icon + SemiBold title + preserves unread filter & menu
  assert.match(activity, /struct ActivityRowItem[\s\S]*?UnreadBellIcon\(/);
  assert.match(activity, /row\.unread \? FontWeight\.Bold : FontWeight\.Regular/);
  assert.match(activity, /ForEach\(this\.visibleRows\(\),[\s\S]*?\(row: AgentActivityRow\) => row\.key\)/);
  assert.match(activity, /activity_mark_all/);
  assert.match(activity, /read_state_unread_only/);

  // WorkspaceListPage removes ws_unread / ws_has_unread text from visible details(), keeps bell icon + SemiBold + a11y + filter/menu
  const detailsBody = workspaces.slice(workspaces.indexOf('private details()'), workspaces.indexOf('private activityLabel()'));
  assert.doesNotMatch(detailsBody, /ws_unread|ws_has_unread/, 'visible workspace row details must not print 未读/有未读 text');
  assert.match(workspaces, /UnreadBellIcon\(/);
  assert.match(workspaces, /this\.hasUnreadMarker\(\) \? FontWeight\.Bold : FontWeight\.Regular/);
  assert.match(workspaces, /this\.hasUnreadMarker\(\) \? localized\(\$r\('app\.string\.read_state_unread'\)\)/);
  assert.match(workspaces, /ws_mark_read/);

  // BotItemsPage removes bot_unread_prefix ("未读 · "), uses UnreadItemDot + SemiBold + BotItemReadStore (never calls markBotItemsOpened on single item open!)
  assert.doesNotMatch(items, /bot_unread_prefix/, 'BotItemsPage must not prefix titles with 未读 · ');
  assert.match(items, /UnreadItemDot\(/);
  assert.match(items, /itemReads\?\.recordViewed\(/);
  const publishBody = items.slice(items.indexOf('private publishItem('), items.indexOf('private async readItem('));
  assert.doesNotMatch(publishBody, /markBotItemsOpened/, 'opening one item must NEVER advance shared Bot seenEventId cursor');
  assert.match(items, /ForEach\(sliceGroupOverflow\(this\.activeItems\(group\)[\s\S]*?\(uid: string\) => 'ac:' \+ uid\)/);

  // Bot chats distinguish activityUnread bolding from selected/unseen/needs-you
  assert.equal(isChatActivityUnread({ unread: true, activityUnread: true, unseen: false }), true);
  assert.equal(isChatActivityUnread({ unread: true, activityUnread: false, unseen: true }), false);
  assert.match(botConv, /isChatActivityUnread\(chat\) \? FontWeight\.Bold : FontWeight\.Regular/);
  assert.match(index, /isChatActivityUnread\(item\) \? FontWeight\.Bold : FontWeight\.Regular/);

  // Both light and dark color tokens define orca_unread_bell
  const lightColors = read('../resources/base/element/color.json');
  const darkColors = read('../resources/dark/element/color.json');
  assert.match(lightColors, /"orca_unread_bell"/);
  assert.match(darkColors, /"orca_unread_bell"/);
});

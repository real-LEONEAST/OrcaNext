import { url } from '@kit.ArkTS';
import { verifiedBotChat } from '../../app/ViewedActivity';
import { agentNeedsYou } from '../../rpc/AgentActivity';
import { BotConversation, botFolderWorktreeTarget } from '../../rpc/BotRpc';
import type { DesktopBot, SessionTab, SessionTabs } from '../../rpc/RuntimeRpc';
import { isPublishedTabSnapshot } from './SessionManagement';

export interface DrawerWebTab {
  browserPageId: string;
  title: string;
  url: string;
  active: boolean;
  index: number;
}

export interface DrawerHomeEntry {
  id: string;
  title: string;
}

export interface DrawerSessionTabSource {
  id: string;
  type: string;
  title?: string;
  url?: string;
  browserPageId?: string | null;
  isActive?: boolean;
}

export type DrawerTabKind = 'home' | 'web' | 'related';

export interface DrawerTabEntry {
  key: string;
  kind: DrawerTabKind;
  title: string;
  subtitle: string;
  active: boolean;
  closable: boolean;
  browserPageId: string;
  url: string;
}

export interface DrawerOtherWorkspace {
  key: string;
  title: string;
  subtitle: string;
}

export interface DrawerTabsMergeInput {
  home?: DrawerHomeEntry;
  homeActive: boolean;
  webTabs: DrawerWebTab[];
  relatedPages?: DrawerWebTab[];
  activePageId: string;
  otherWorkspaces?: DrawerOtherWorkspace[];
  workspaceLimit?: number;
}

export interface DrawerTabsMerged {
  tabs: DrawerTabEntry[];
  workspaces: DrawerOtherWorkspace[];
  count: number;
}

export function drawerTabCount(hasHome: boolean, webTabCount: number, relatedCount: number = 0): number {
  const home = hasHome ? 1 : 0;
  const web = Number.isFinite(webTabCount) ? Math.max(0, Math.floor(webTabCount)) : 0;
  const related = Number.isFinite(relatedCount) ? Math.max(0, Math.floor(relatedCount)) : 0;
  return home + web + related;
}

export function tabBadgeText(count: number): string {
  return count > 99 ? '99+' : count.toString();
}

export function safeGestureInset(gestureInset: number): number {
  return Number.isFinite(gestureInset) && gestureInset > 0 ? gestureInset : 0;
}

export function sheetGestureInset(gestureInset: number, bottomDocked: boolean): number {
  return bottomDocked ? safeGestureInset(gestureInset) : 0;
}

export function drawerFabBottomPadding(gestureInset: number): number {
  return 12 + safeGestureInset(gestureInset);
}

export function drawerScrollBottomPadding(hasFab: boolean, gestureInset: number): number {
  return (hasFab ? 84 : 16) + safeGestureInset(gestureInset);
}

// A terminal split has several selectable leaves but only one header tab.
// Browser listings use page IDs, while session snapshots also carry tab IDs.
export function visibleTabCount(tabs: SessionTab[], webTabs: DrawerWebTab[] = []): number {
  const ids = new Set<string>();
  const pages = new Set<string>();
  for (const tab of tabs) {
    if (!tab?.id || tab.closed) {
      continue;
    }
    const id = tab.type === 'terminal' ? tab.parentTabId ?? tab.id : tab.id;
    if (tab.type === 'browser' && tab.browserPageId) {
      if (pages.has(tab.browserPageId)) {
        continue;
      }
      pages.add(tab.browserPageId);
    }
    ids.add(id);
  }
  let count = ids.size;
  for (const web of webTabs) {
    if (web.browserPageId && !pages.has(web.browserPageId)) {
      pages.add(web.browserPageId);
      count++;
    }
  }
  return count;
}

export interface BotTabOwner {
  hostId: string;
  folderWorkspaceId: string;
  connectionEpoch: number;
}

export function sameBotTabOwner(previous: BotTabOwner | undefined, current: BotTabOwner): boolean {
  const folder = botFolderWorktreeTarget(current.folderWorkspaceId);
  return !!previous && !!current.hostId && !!folder && previous.hostId === current.hostId &&
    previous.connectionEpoch === current.connectionEpoch && botFolderWorktreeTarget(previous.folderWorkspaceId) === folder;
}

function publishedBotTabs(workspaceId: string, snapshot?: SessionTabs): SessionTab[] | undefined {
  const folder = botFolderWorktreeTarget(workspaceId);
  if (!folder || !snapshot || botFolderWorktreeTarget(snapshot.worktree) !== folder || !isPublishedTabSnapshot(snapshot)) {
    return undefined;
  }
  return snapshot.tabs.filter(tab => !!tab?.id && !tab.closed &&
    (!tab.worktreeId || botFolderWorktreeTarget(tab.worktreeId) === folder));
}

function closedBotChatIds(chats: BotConversation[]): Set<string> {
  const openIds = new Set<string>();
  const closedIds = new Set<string>();
  for (const chat of chats) {
    if (!chat || chat.closed) {
      continue;
    }
    if (chat.id) openIds.add(chat.id);
    if (chat.liveSessionId) openIds.add(chat.liveSessionId);
    if (chat.sessionId) openIds.add(chat.sessionId);
  }
  for (const chat of chats) {
    if (!chat?.closed) {
      continue;
    }
    if (chat.id && !openIds.has(chat.id)) closedIds.add(chat.id);
    if (chat.liveSessionId && !openIds.has(chat.liveSessionId)) closedIds.add(chat.liveSessionId);
    if (chat.sessionId && !openIds.has(chat.sessionId)) closedIds.add(chat.sessionId);
  }
  return closedIds;
}

function effectivePublishedBotTabs(workspaceId: string, snapshot?: SessionTabs,
  chats: BotConversation[] = [], closedWebPages: string[] = [],
  webTabs: DrawerWebTab[] = []): SessionTab[] | undefined {
  const tabs = publishedBotTabs(workspaceId, snapshot);
  if (!tabs) {
    return undefined;
  }
  const closedChats = closedBotChatIds(chats);
  const liveWebIds = new Set(mergeDrawerWebTabs(webTabs).map(tab => tab.browserPageId));
  const closedWeb = new Set<string>();
  for (const pageId of closedWebPages) {
    if (typeof pageId === 'string' && pageId && !liveWebIds.has(pageId)) {
      closedWeb.add(pageId);
    }
  }
  return tabs.filter(tab => {
    if (tab.type === 'agent-session' && tab.sessionId && closedChats.has(tab.sessionId)) {
      return false;
    }
    if (tab.type === 'browser' && tab.browserPageId && closedWeb.has(tab.browserPageId)) {
      return false;
    }
    return true;
  });
}

export function botChatTab(workspaceId: string, snapshot: SessionTabs | undefined,
  chat: BotConversation): SessionTab | undefined {
  if (chat.closed || (chat.worktreeId && botFolderWorktreeTarget(chat.worktreeId) !== botFolderWorktreeTarget(workspaceId))) {
    return undefined;
  }
  const tabs = publishedBotTabs(workspaceId, snapshot)?.filter(tab => tab.type === 'agent-session' && !!tab.sessionId);
  return tabs?.find(tab => tab.sessionId === chat.liveSessionId) ?? tabs?.find(tab => tab.sessionId === chat.id);
}

interface TerminalStatus {
  restoredUnconfirmed?: boolean;
  state: string;
}

export function botTabsNeedingYou(workspaceId: string, snapshot?: SessionTabs,
  chats: BotConversation[] = [], closedWebPages: string[] = [], webTabs: DrawerWebTab[] = []): number {
  const tabs = effectivePublishedBotTabs(workspaceId, snapshot, chats, closedWebPages, webTabs) ?? [];
  return visibleTabCount(tabs.filter(tab => {
    if ((snapshot?.activeTabId ? tab.id === snapshot.activeTabId : tab.isActive) ||
      (tab.type !== 'terminal' && tab.type !== 'agent-session')) {
      return false;
    }
    const status = tab.type === 'terminal' ? tab.agentStatus : tab.chatStatus;
    if (status?.interrupted || (tab.type === 'terminal' && (status as TerminalStatus)?.restoredUnconfirmed)) {
      return false;
    }
    const state = status?.state ?? tab.status ?? '';
    return state === 'needs-you' || agentNeedsYou(state);
  }));
}

export interface BotDrawerChatPartition {
  active: BotConversation[];
  history: BotConversation[];
}

export interface BotDrawerOtherTab {
  id: string;
  tabId: string;
  type: string;
  title: string;
  terminal?: string;
  paneCount: number;
  active: boolean;
  supported: boolean;
  reason: 'pending-terminal' | 'unsupported' | '';
}

export interface BotDrawerInventory {
  activeChats: BotConversation[];
  historyChats: BotConversation[];
  webTabs: DrawerWebTab[];
  otherTabs: BotDrawerOtherTab[];
  count: number;
  hasActiveEntries: boolean;
}

export function isCurrentBotChat(bot: DesktopBot, current: BotConversation | undefined,
  candidate: BotConversation | undefined, directory: BotConversation[] = []): boolean {
  if (!current?.id || !candidate?.id) {
    return false;
  }
  const folder = botFolderWorktreeTarget(bot.folderWorkspaceId);
  if (folder) {
    if (current.worktreeId && botFolderWorktreeTarget(current.worktreeId) !== folder) {
      return false;
    }
    if (candidate.worktreeId && botFolderWorktreeTarget(candidate.worktreeId) !== folder) {
      return false;
    }
  }
  if (candidate.id === current.id) {
    if (candidate.closed || current.closed) {
      return !!candidate.closed === !!current.closed;
    }
    return !candidate.liveSessionId || !current.liveSessionId || candidate.liveSessionId === current.liveSessionId;
  }
  if (candidate.closed || current.closed) {
    return false;
  }
  const verified = directory.length ? verifiedBotChat(bot, current, directory) : undefined;
  if (verified) {
    return candidate.id === verified.id && candidate.liveSessionId === verified.liveSessionId;
  }
  return !!current.liveSessionId && !!candidate.liveSessionId &&
    current.liveSessionId === candidate.liveSessionId && current.id === current.liveSessionId;
}

export function partitionBotDrawerChats(workspaceId: string, snapshot: SessionTabs | undefined,
  chats: BotConversation[], current?: BotConversation): BotDrawerChatPartition {
  const folder = botFolderWorktreeTarget(workspaceId);
  const source: BotConversation[] = chats.length ? chats.slice() : (current?.id ? [current] : []);
  const tabs = publishedBotTabs(workspaceId, snapshot);
  const active: BotConversation[] = [];
  const history: BotConversation[] = [];
  const claimedTabIds = new Set<string>();
  const matchesCurrent = (chat: BotConversation): boolean => {
    if (!current?.id || current.closed) {
      return false;
    }
    if (current.worktreeId && folder && botFolderWorktreeTarget(current.worktreeId) !== folder) {
      return false;
    }
    return chat.id === current.id ||
      (!!current.liveSessionId && (chat.liveSessionId === current.liveSessionId || chat.id === current.liveSessionId));
  };
  for (const chat of source) {
    if (!chat?.id) {
      continue;
    }
    if (chat.closed) {
      history.push(chat);
      continue;
    }
    if (tabs) {
      const tab = botChatTab(workspaceId, snapshot, chat);
      if (tab && !claimedTabIds.has(tab.id)) {
        claimedTabIds.add(tab.id);
        active.push(chat);
      } else {
        history.push(chat);
      }
    } else if (matchesCurrent(chat) && !active.length) {
      active.push(chat);
    } else {
      history.push(chat);
    }
  }
  if (current?.id && !source.some(chat => chat.id === current.id ||
    (!!current.liveSessionId && chat.liveSessionId === current.liveSessionId))) {
    if (current.closed) {
      history.unshift(current);
    } else if (tabs) {
      const tab = botChatTab(workspaceId, snapshot, current);
      if (tab && !claimedTabIds.has(tab.id)) {
        active.unshift(current);
      } else {
        history.unshift(current);
      }
    } else if (!active.length && (!current.worktreeId || !folder ||
      botFolderWorktreeTarget(current.worktreeId) === folder)) {
      active.push(current);
    }
  }
  return { active, history };
}

export function buildBotDrawerInventory(workspaceId: string, snapshot: SessionTabs | undefined,
  webTabs: DrawerWebTab[], chats: BotConversation[] = [], current?: BotConversation,
  closedWebPages: string[] = []): BotDrawerInventory {
  const mergedWeb = mergeDrawerWebTabs(webTabs);
  const tabs = effectivePublishedBotTabs(workspaceId, snapshot, chats, closedWebPages, mergedWeb);
  if (!tabs) {
    const partition = partitionBotDrawerChats(workspaceId, undefined, chats, current);
    const folder = botFolderWorktreeTarget(workspaceId);
    const open = !!current?.id && !current.closed &&
      (!current.worktreeId || !folder || botFolderWorktreeTarget(current.worktreeId) === folder);
    const count = drawerTabCount(open, mergedWeb.length);
    return {
      activeChats: partition.active,
      historyChats: partition.history,
      webTabs: mergedWeb,
      otherTabs: [],
      count,
      hasActiveEntries: count > 0
    };
  }
  const effectiveSnapshot: SessionTabs = {
    worktree: snapshot!.worktree,
    publicationEpoch: snapshot!.publicationEpoch,
    snapshotVersion: snapshot!.snapshotVersion,
    activeTabId: snapshot!.activeTabId,
    activeTabType: snapshot!.activeTabType,
    tabs,
    agentSessionsUnverifiable: snapshot!.agentSessionsUnverifiable,
    clientHostedPagesUnreconciled: snapshot!.clientHostedPagesUnreconciled
  };
  const partition = partitionBotDrawerChats(workspaceId, effectiveSnapshot, chats, current);
  const claimedChatTabIds = new Set<string>();
  for (const chat of partition.active) {
    const matched = botChatTab(workspaceId, effectiveSnapshot, chat);
    if (matched) {
      claimedChatTabIds.add(matched.id);
    }
  }
  const effectiveWeb: DrawerWebTab[] = mergedWeb.slice();
  const seenPages = new Set<string>(effectiveWeb.map(tab => tab.browserPageId));
  const otherTabs: BotDrawerOtherTab[] = [];
  const seenOtherIds = new Set<string>();
  const terminalGroups = new Map<string, BotDrawerOtherTab>();
  for (const tab of tabs) {
    if (tab.type === 'browser' && tab.browserPageId) {
      if (!seenPages.has(tab.browserPageId)) {
        seenPages.add(tab.browserPageId);
        effectiveWeb.push({
          browserPageId: tab.browserPageId,
          title: typeof tab.title === 'string' ? tab.title : '',
          url: typeof tab.url === 'string' ? tab.url : '',
          active: tab.isActive === true,
          index: effectiveWeb.length
        });
      }
      continue;
    }
    if (tab.type === 'agent-session' && claimedChatTabIds.has(tab.id)) {
      continue;
    }
    if (tab.type === 'terminal') {
      const groupId = tab.parentTabId ?? tab.id;
      const handle = typeof tab.terminal === 'string' && tab.terminal.trim() ? tab.terminal.trim() : undefined;
      const existing = terminalGroups.get(groupId);
      if (existing) {
        existing.paneCount += 1;
        existing.active = existing.active || tab.isActive === true;
        if (!existing.terminal && handle) {
          existing.terminal = handle;
          existing.supported = true;
          existing.reason = '';
          existing.tabId = tab.id;
        }
        continue;
      }
      const entry: BotDrawerOtherTab = {
        id: groupId,
        tabId: tab.id,
        type: 'terminal',
        title: (tab.customTitle || tab.title || '').trim(),
        terminal: handle,
        paneCount: 1,
        active: tab.isActive === true,
        supported: !!handle,
        reason: handle ? '' : 'pending-terminal'
      };
      terminalGroups.set(groupId, entry);
      otherTabs.push(entry);
      continue;
    }
    if (seenOtherIds.has(tab.id)) {
      continue;
    }
    seenOtherIds.add(tab.id);
    otherTabs.push({
      id: tab.id,
      tabId: tab.id,
      type: tab.type,
      title: (tab.customTitle || tab.title || '').trim(),
      paneCount: 1,
      active: tab.isActive === true,
      supported: false,
      reason: 'unsupported'
    });
  }
  const count = partition.active.length + effectiveWeb.length + otherTabs.length;
  return {
    activeChats: partition.active,
    historyChats: partition.history,
    webTabs: effectiveWeb,
    otherTabs,
    count,
    hasActiveEntries: count > 0
  };
}

export function botDrawerTabCount(workspaceId: string, snapshot: SessionTabs | undefined,
  webTabs: DrawerWebTab[], current?: BotConversation, chats: BotConversation[] = [],
  closedWebPages: string[] = []): number {
  return buildBotDrawerInventory(workspaceId, snapshot, webTabs, chats, current, closedWebPages).count;
}

function safeHttpHref(raw: string): string {
  const text = raw.trim();
  if (!text || text.length > 8192 || /[\s\x00-\x1f\x7f\\]/.test(text) || text.startsWith('/')) {
    return '';
  }
  if (/^[a-z][a-z0-9+.-]*:/i.test(text) && !/^https?:\/\//i.test(text) &&
    !/^(?:localhost|[\w-]+(?:\.[\w-]+)+):\d+(?:[/?#]|$)/i.test(text)) {
    return '';
  }
  try {
    const parsed = url.URL.parseURL(/^https?:\/\//i.test(text) ? text : 'https://' + text);
    if ((parsed.protocol !== 'http:' && parsed.protocol !== 'https:') || !parsed.hostname ||
      parsed.username || parsed.password) {
      return '';
    }
    return parsed.href;
  } catch (_) {
    return '';
  }
}

export function normalizeNewTabUrl(input: string): string {
  if (typeof input !== 'string') {
    return '';
  }
  const text = input.trim();
  if (!text || text === 'about:blank') {
    return '';
  }
  return safeHttpHref(text);
}

export function compactHost(value: string): string {
  const text = typeof value === 'string' ? value.trim() : '';
  if (!text || text === 'about:blank') {
    return '';
  }
  const href = safeHttpHref(text);
  if (!href) {
    return '';
  }
  try {
    const parsed = url.URL.parseURL(href);
    const host = (parsed.hostname ?? '').replace(/^www\./i, '');
    if (!host) {
      return '';
    }
    return parsed.port ? host + ':' + parsed.port : host;
  } catch (_) {
    return '';
  }
}

export function compactAddress(value: string): string {
  const text = typeof value === 'string' ? value.trim() : '';
  if (!text || text === 'about:blank') {
    return '';
  }
  const href = safeHttpHref(text);
  if (!href) {
    return '';
  }
  const host = compactHost(href);
  if (!host) {
    return '';
  }
  const withoutScheme = href.replace(/^https?:\/\//i, '');
  const slash = withoutScheme.indexOf('/');
  let rest = slash >= 0 ? withoutScheme.substring(slash) : '';
  if (rest === '/' || rest === '') {
    rest = '';
  } else if (rest.endsWith('/')) {
    rest = rest.substring(0, rest.length - 1);
  }
  return host + rest;
}

export function drawerTabTitle(tab: DrawerWebTab): string {
  const title = typeof tab.title === 'string' ? tab.title.trim() : '';
  if (title) {
    return title;
  }
  const host = compactHost(typeof tab.url === 'string' ? tab.url : '');
  return host || '新标签页';
}

export function drawerTabSubtitle(tab: DrawerWebTab): string {
  const value = typeof tab.url === 'string' ? tab.url : '';
  const address = compactAddress(value);
  if (address) {
    return address;
  }
  return value.trim() === 'about:blank' ? 'about:blank' : '';
}

export function mergeDrawerWebTabs(tabs: DrawerWebTab[]): DrawerWebTab[] {
  const seen = new Set<string>();
  const result: DrawerWebTab[] = [];
  if (!Array.isArray(tabs)) {
    return result;
  }
  for (let i = 0; i < tabs.length; i++) {
    const tab = tabs[i];
    if (!tab || typeof tab.browserPageId !== 'string' || !tab.browserPageId || seen.has(tab.browserPageId)) {
      continue;
    }
    seen.add(tab.browserPageId);
    const index = typeof tab.index === 'number' && Number.isFinite(tab.index) ? tab.index : result.length;
    result.push({
      browserPageId: tab.browserPageId,
      title: typeof tab.title === 'string' ? tab.title : '',
      url: typeof tab.url === 'string' ? tab.url : '',
      active: tab.active === true,
      index
    });
  }
  return result.sort((left: DrawerWebTab, right: DrawerWebTab) => left.index - right.index);
}

export function sessionBrowserTabs(tabs: DrawerSessionTabSource[]): DrawerWebTab[] {
  const result: DrawerWebTab[] = [];
  if (!Array.isArray(tabs)) {
    return result;
  }
  for (let i = 0; i < tabs.length; i++) {
    const tab = tabs[i];
    if (!tab || tab.type !== 'browser' || typeof tab.browserPageId !== 'string' || !tab.browserPageId) {
      continue;
    }
    result.push({
      browserPageId: tab.browserPageId,
      title: typeof tab.title === 'string' ? tab.title : '',
      url: typeof tab.url === 'string' ? tab.url : '',
      active: tab.isActive === true,
      index: result.length
    });
  }
  return mergeDrawerWebTabs(result);
}

export function closeFallbackTarget(tabs: DrawerWebTab[], closingId: string, activeId: string): DrawerWebTab | undefined {
  const ordered = mergeDrawerWebTabs(tabs);
  const remaining: DrawerWebTab[] = [];
  for (let i = 0; i < ordered.length; i++) {
    if (ordered[i].browserPageId !== closingId) {
      remaining.push(ordered[i]);
    }
  }
  if (!remaining.length) {
    return undefined;
  }
  if (activeId && activeId !== closingId) {
    for (let i = 0; i < remaining.length; i++) {
      if (remaining[i].browserPageId === activeId) {
        return remaining[i];
      }
    }
  }
  let closingIndex = -1;
  for (let i = 0; i < ordered.length; i++) {
    if (ordered[i].browserPageId === closingId) {
      closingIndex = i;
      break;
    }
  }
  if (closingIndex < 0) {
    return remaining[0];
  }
  for (let i = closingIndex + 1; i < ordered.length; i++) {
    if (ordered[i].browserPageId !== closingId) {
      return ordered[i];
    }
  }
  for (let i = closingIndex - 1; i >= 0; i--) {
    if (ordered[i].browserPageId !== closingId) {
      return ordered[i];
    }
  }
  return remaining[0];
}

function mergeWorkspaces(rows: DrawerOtherWorkspace[], limit: number): DrawerOtherWorkspace[] {
  const max = Number.isFinite(limit) ? Math.max(0, Math.floor(limit)) : 6;
  const seen = new Set<string>();
  const result: DrawerOtherWorkspace[] = [];
  if (!Array.isArray(rows)) {
    return result;
  }
  for (let i = 0; i < rows.length && result.length < max; i++) {
    const row = rows[i];
    if (!row || !row.key || seen.has(row.key)) {
      continue;
    }
    seen.add(row.key);
    result.push({
      key: row.key,
      title: typeof row.title === 'string' ? row.title : '',
      subtitle: typeof row.subtitle === 'string' ? row.subtitle : ''
    });
  }
  return result;
}

export function mergeDrawerTabs(input: DrawerTabsMergeInput): DrawerTabsMerged {
  const entries: DrawerTabEntry[] = [];
  const home = input.home;
  if (home && home.id) {
    entries.push({
      key: 'home:' + home.id,
      kind: 'home',
      title: typeof home.title === 'string' && home.title.trim() ? home.title.trim() : '主聊天',
      subtitle: '',
      active: input.homeActive === true,
      closable: false,
      browserPageId: '',
      url: ''
    });
  }
  const webTabs = mergeDrawerWebTabs(input.webTabs);
  for (let i = 0; i < webTabs.length; i++) {
    const tab = webTabs[i];
    entries.push({
      key: 'web:' + tab.browserPageId,
      kind: 'web',
      title: drawerTabTitle(tab),
      subtitle: drawerTabSubtitle(tab),
      active: !!input.activePageId && tab.browserPageId === input.activePageId,
      closable: true,
      browserPageId: tab.browserPageId,
      url: tab.url
    });
  }
  const pageIds = new Set(webTabs.map(tab => tab.browserPageId));
  const related = mergeDrawerWebTabs(Array.isArray(input.relatedPages) ? input.relatedPages : [])
    .filter(tab => !pageIds.has(tab.browserPageId));
  for (let i = 0; i < related.length; i++) {
    const tab = related[i];
    entries.push({
      key: 'related:' + tab.browserPageId,
      kind: 'related',
      title: drawerTabTitle(tab),
      subtitle: drawerTabSubtitle(tab),
      active: !!input.activePageId && tab.browserPageId === input.activePageId,
      closable: false,
      browserPageId: tab.browserPageId,
      url: tab.url
    });
  }
  const workspaces = mergeWorkspaces(Array.isArray(input.otherWorkspaces) ? input.otherWorkspaces : [],
    input.workspaceLimit ?? 6);
  return {
    tabs: entries,
    workspaces,
    count: drawerTabCount(home !== undefined && !!home.id, webTabs.length, related.length)
  };
}

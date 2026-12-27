import { AgentTarget, sessionIdForPane } from '../rpc/AgentActivity';
import { BOTS_MOBILE, botFolderWorktreeTarget } from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot, RuntimeBotChatTreeRow, RuntimeRpc } from '../rpc/RuntimeRpc';
import { ChatTailCache } from '../storage/ChatTailCache';

export function cachedBotHome(cache: ChatTailCache, hostId: string, bot: DesktopBot,
  chat?: BotConversation): BotConversation | undefined {
  if (chat) {
    return chat.home && !chat.closed && chat.liveSessionId && cache.read(hostId, chat.liveSessionId) ? chat : undefined;
  }
  const page = cache.botHome(hostId, bot.id);
  return page ? { id: page.sessionId, liveSessionId: page.sessionId, title: null, home: true,
    agent: bot.agent, worktreeId: bot.folderWorkspaceId } : undefined;
}

export async function readBotConversations(rpc: RuntimeRpc, bot: DesktopBot, mobile: boolean): Promise<BotConversation[]> {
  if (!mobile) {
    return (await rpc.listBotConversations(bot.id)).chats;
  }
  const tree = await rpc.readBotChatTree(bot.id);
  // "run" addresses a terminal. Only the desktop can certify a successful,
  // run-only conversation via foldableRunOf.
  return tree.chats.filter(row => !row.run).map((row: RuntimeBotChatTreeRow): BotConversation => {
    const workers = row.running ?? [];
    return {
      id: row.chatId, title: row.title, home: row.origin === 'home', closed: row.closed,
      liveSessionId: row.liveSessionId ?? row.chatId, agent: bot.agent, worktreeId: bot.folderWorkspaceId,
      origin: row.origin, originLabel: row.originLabel, foldableRunOf: row.foldableRunOf,
      lastActiveAt: row.lastActiveAt, unread: !!row.unread || !!row.unseen,
      activityUnread: row.activityUnread ?? row.unread, unseen: row.unseen, turnDone: row.turnDone,
      needsYou: row.live === 'needs-you' || workers.some(worker => worker.state === 'needs-you'),
      working: row.live === 'replying' || (row.runningTotal ?? 0) > workers.length ||
        workers.some(worker => worker.state === 'running')
    };
  });
}

export interface BotConversationMatch {
  bot: DesktopBot;
  chat: BotConversation;
}

export async function findBotConversation(rpc: RuntimeRpc, hostId: string, target: AgentTarget,
  current: () => boolean): Promise<BotConversationMatch | undefined> {
  const sessionId = sessionIdForPane(target.paneKey);
  const folder = target.worktreeId.startsWith('id:') ? target.worktreeId.slice(3) : target.worktreeId;
  if (!hostId || hostId !== target.hostId || !sessionId || !folder.startsWith('folder:') || !current()) {
    return undefined;
  }
  const listing = await rpc.listBots();
  if (!current() || listing.botsEnabled === false) {
    return undefined;
  }
  const candidates = listing.bots.filter(bot => botFolderWorktreeTarget(bot.folderWorkspaceId) === 'id:' + folder);
  if (!candidates.length) {
    return undefined;
  }
  const status = await rpc.status().catch(() => undefined);
  const mobile = status?.capabilities?.includes(BOTS_MOBILE) === true;
  let match: BotConversationMatch | undefined;
  for (const bot of candidates) {
    if (!current()) {
      return undefined;
    }
    const chats = await readBotConversations(rpc, bot, mobile);
    for (const chat of chats) {
      if (chat.id === sessionId || chat.liveSessionId === sessionId) {
        if (match || (chat.worktreeId && botFolderWorktreeTarget(chat.worktreeId) !== 'id:' + folder)) {
          return undefined;
        }
        match = { bot, chat };
      }
    }
  }
  return current() ? match : undefined;
}

export async function openBotHomeConversation(rpc: RuntimeRpc, bot: DesktopBot,
  chat?: BotConversation): Promise<BotConversation> {
  const opened = await rpc.openBotHome(bot.id);
  if (!opened.sessionId) {
    throw new Error('Missing Bot session');
  }
  return { id: chat?.id ?? opened.sessionId, liveSessionId: opened.sessionId,
    title: chat?.title ?? '主对话', home: true, agent: bot.agent, worktreeId: bot.folderWorkspaceId };
}

function missingBotMethod(error: Error): boolean {
  return error instanceof RpcError && ['method_not_found', 'method_not_supported', 'unknown_method'].includes(error.code);
}

export async function readOrOpenBotHome(rpc: RuntimeRpc, bot: DesktopBot,
  current: () => boolean): Promise<BotConversation | undefined> {
  const status = await rpc.status().catch(() => undefined);
  if (!current()) {
    return undefined;
  }
  if (status?.capabilities?.includes(BOTS_MOBILE)) {
    try {
      return await openBotHomeConversation(rpc, bot);
    } catch (error) {
      if (!missingBotMethod(error as Error)) {
        throw error as Error;
      }
    }
  }
  if (!current()) {
    return undefined;
  }
  try {
    const chats = await readBotConversations(rpc, bot, false);
    return chats.find(chat => chat.home && !chat.closed) ?? chats.find(chat => chat.home);
  } catch (error) {
    if (!missingBotMethod(error as Error)) {
      throw error as Error;
    }
    return undefined;
  }
}

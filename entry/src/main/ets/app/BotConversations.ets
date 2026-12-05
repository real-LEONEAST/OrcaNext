import { BOTS_MOBILE } from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot, RuntimeRpc } from '../rpc/RuntimeRpc';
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
  return tree.chats.filter(row => !row.run).map((row): BotConversation => ({
    id: row.chatId, title: row.title, home: row.origin === 'home', closed: row.closed,
    liveSessionId: row.liveSessionId ?? row.chatId, agent: bot.agent, worktreeId: bot.folderWorkspaceId
  }));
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

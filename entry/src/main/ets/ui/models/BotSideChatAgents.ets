import { BotDirectory, readBotDirectory } from '../../app/BotConversations';
import { agentTitle } from '../../rpc/AgentControl';
import { BotAgentChoice, BotAgentChoicesResult, BotConversation, isBotAgent, customBotId } from '../../rpc/BotRpc';
import type { DesktopBot, RuntimeRpc } from '../../rpc/RuntimeRpc';
import { uncertainCreateError } from './OfficialParity';

export function botSideChatAgents(own: string, result?: BotAgentChoicesResult): BotAgentChoice[] {
  const choices: BotAgentChoice[] = [];
  const modern = result?.newChatAgents !== undefined;
  const ids = !result || result.failed ? [] : result.newChatAgents ?? result.agents;
  const seen = new Set<string>();
  for (const id of ids) {
    const isSelf = id === own;
    const custom = modern && customBotId(id) && result?.agents.includes(id);
    if (!id || seen.has(id) || (!isSelf && !isBotAgent(id) && !custom)) {
      continue;
    }
    seen.add(id);
    const unavailable = result?.unavailable.includes(id) === true;
    const reason = modern && result?.newChatUnavailable !== undefined ? result.newChatUnavailable[id] :
      result?.unavailableReasons?.[id] ?? (unavailable ? 'unavailable' : undefined);
    // Older hosts mix install-first agents into New bot. They cannot start a side chat.
    if (!modern && reason && (!isSelf || reason === 'off')) {
      continue;
    }
    const row: BotAgentChoice = { id, isSelf, label: agentTitle(id), available: isSelf || !reason,
      unavailableReason: reason };
    if (isSelf) {
      choices.unshift(row);
    } else {
      choices.push(row);
    }
  }
  if (own && !choices.some(row => row.available)) {
    choices.unshift({ id: own, label: agentTitle(own), isSelf: true, available: true });
  }
  return choices;
}

export type BotTabAction = 'side' | 'reset' | 'open';

export interface BotTabRequest {
  client: RuntimeRpc;
  hostId: string;
  connectionGeneration: number;
  workspaceId: string;
  botId: string;
  botAgent: string;
  activeTabId: string;
  requestSeq: number;
}

export function sameBotTabRequest(request: BotTabRequest, current?: BotTabRequest): boolean {
  return !!current && request.client === current.client && request.hostId === current.hostId &&
    request.connectionGeneration === current.connectionGeneration && request.botId === current.botId &&
    request.workspaceId === current.workspaceId && request.botAgent === current.botAgent &&
    request.activeTabId === current.activeTabId && request.requestSeq === current.requestSeq;
}

export interface BotTabResult {
  action: BotTabAction;
  sessionId?: string;
  agent?: string;
  chat?: BotConversation;
  directory?: BotDirectory;
  bot?: DesktopBot;
}

// Only a receipt can choose a tab. A new row in a refreshed tree may belong to another client.
export async function launchBotTab(request: BotTabRequest, action: BotTabAction, agent: string,
  current: () => boolean): Promise<BotTabResult | undefined> {
  if (!current() || !request.hostId || !request.botId ||
    (action === 'side' && (!agent || (agent !== request.botAgent && !isBotAgent(agent) && !customBotId(agent))))) {
    return undefined;
  }
  const rpc = request.client;
  const botId = request.botId;
  let sessionId: string | undefined;
  let updated: DesktopBot | undefined;
  try {
    if (action === 'side') {
      const started = await rpc.startBotConversation(botId, agent === request.botAgent ? undefined : agent);
      sessionId = started.liveSessionId ?? started.sessionId;
    } else if (action === 'reset') {
      const reset = await rpc.resetBotHome(botId);
      sessionId = reset.sessionId;
      updated = reset.bot;
    } else {
      sessionId = (await rpc.openBotHome(botId)).sessionId;
    }
  } catch (error) {
    if (!current()) {
      return undefined;
    }
    if (!uncertainCreateError(error as Error)) {
      throw error as Error;
    }
  }
  if (!current()) {
    return undefined;
  }
  if (action === 'reset') {
    const listing = await rpc.listBots().catch(() => undefined);
    updated = listing?.bots.find(bot => bot.id === botId) ?? updated;
    if (!current()) {
      return undefined;
    }
  }
  const bot: DesktopBot = { id: botId, name: updated?.name ?? '', agent: updated?.agent ?? request.botAgent,
    folderWorkspaceId: updated?.folderWorkspaceId ?? request.workspaceId };
  const side = action === 'side';
  const receipt: BotConversation | undefined = typeof sessionId === 'string' && sessionId.trim() ?
    { id: sessionId, sessionId, liveSessionId: sessionId, title: null, home: !side,
      worktreeId: bot.folderWorkspaceId, agent: side ? agent : bot.agent ?? '', agentSource: side ? 'selected' : 'bot' } :
    undefined;
  const directory = await readBotDirectory(rpc, bot, true, receipt).catch(() => undefined);
  if (!current()) {
    return undefined;
  }
  const matches = directory?.chats.filter(chat => !chat.closed && chat.home === !side &&
    (chat.liveSessionId ?? chat.id) === sessionId) ?? [];
  const chat = receipt && matches.length === 1 ? matches[0] : receipt;
  return { action, sessionId: receipt?.sessionId, agent: chat?.agent, chat, directory, bot: updated };
}

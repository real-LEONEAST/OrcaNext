import type { BotChatFlags, BotConversation } from '../../rpc/RuntimeRpc';

export interface BotChatGroup extends BotChatFlags {
  automationId: string;
  chats: BotConversation[];
  latest: BotConversation;
}

// Keep the host's order (home, needs-you, active, recent, closed). Do not
// join across another conversation, across closed/open or by title alone.
export function groupBotChats(chats: BotConversation[]): BotChatGroup[] {
  const groups: BotChatGroup[] = [];
  for (const chat of chats) {
    const id = !chat.home && chat.origin === 'automation' && typeof chat.foldableRunOf === 'string' ?
      chat.foldableRunOf.trim() : '';
    const last = groups[groups.length - 1];
    if (id && last && last.automationId === id && !!last.latest.closed === !!chat.closed) {
      last.chats.push(chat);
      if ((chat.lastActiveAt ?? 0) > (last.latest.lastActiveAt ?? 0)) {
        last.latest = chat;
      }
      last.working = last.working || chat.working;
      last.replying = last.replying || chat.replying;
      last.runningWorkers = (last.runningWorkers ?? 0) + (chat.runningWorkers ?? 0);
      last.needsYou = last.needsYou || chat.needsYou;
      last.unread = last.unread || chat.unread;
    } else {
      groups.push({ automationId: id, chats: [chat], latest: chat, working: chat.working,
        replying: chat.replying, runningWorkers: chat.runningWorkers ?? 0,
        needsYou: chat.needsYou, unread: chat.unread });
    }
  }
  return groups;
}

// Anchor a consecutive block at its oldest member so a new run at the top
// doesn't close the history the user is reading.
export function botChatGroupKey(hostId: string, botId: string, group: BotChatGroup): string {
  return JSON.stringify([hostId, botId, group.automationId, !!group.latest.closed,
    group.chats[group.chats.length - 1].id]);
}

export function isChatActivityUnread(flags: BotChatFlags): boolean {
  const members: BotConversation[] = (flags as BotChatGroup).chats ?? [flags as BotConversation];
  return members.some(chat => chat.activityUnread ?? (!!chat.unread && !chat.unseen));
}

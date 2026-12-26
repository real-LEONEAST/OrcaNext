import type { BotConversation, DesktopBot } from '../../rpc/RuntimeRpc';

export interface BotSearchRow {
  bot: DesktopBot;
  chat?: BotConversation;
}

export function conversationTitle(chat: BotConversation): string {
  return chat.title || (chat.home ? '主对话' : '未命名对话');
}

export class BotSearchCatalog {
  private readonly chats = new Map<string, BotConversation[]>();
  private generation = 0;

  reset(): void {
    this.generation++;
    this.chats.clear();
  }

  setChats(botId: string, chats: BotConversation[]): void {
    this.chats.set(botId, chats);
  }

  matchingChats(key: string, term: string): BotConversation[] {
    return (this.chats.get(key) ?? []).filter(chat => conversationTitle(chat).toLowerCase().includes(term) ||
      chat.originLabel?.toLowerCase().includes(term));
  }

  matches(bots: DesktopBot[], query: string): BotSearchRow[] {
    const term = query.trim().toLowerCase();
    if (!term) {
      return [];
    }
    const matches: BotSearchRow[] = [];
    for (const bot of bots) {
      const chats = this.chats.get(bot.id) ?? [];
      const nameMatches = bot.name.toLowerCase().includes(term);
      const matchingChats = nameMatches ? chats : this.matchingChats(bot.id, term);
      if (nameMatches || matchingChats.length) {
        matches.push({ bot });
        matchingChats.forEach(chat => matches.push({ bot, chat }));
      }
    }
    return matches;
  }

  async readMissing(bots: DesktopBot[], fetch: (bot: DesktopBot) => Promise<BotConversation[]>,
    onChats: () => void, onDone: (incomplete: boolean) => void): Promise<void> {
    await this.readRows(bots, bot => bot.id, fetch, onChats, onDone);
  }

  async readRows<T>(bots: T[], key: (bot: T) => string, fetch: (bot: T) => Promise<BotConversation[]>,
    onChats: () => void, onDone: (incomplete: boolean) => void): Promise<void> {
    const generation = ++this.generation;
    for (const bot of bots) {
      if (generation !== this.generation) {
        return;
      }
      if (this.chats.has(key(bot))) {
        continue;
      }
      let chats: BotConversation[];
      try {
        chats = await fetch(bot);
      } catch {
        continue;
      }
      if (generation === this.generation && !this.chats.has(key(bot))) {
        this.setChats(key(bot), chats);
        onChats();
      }
    }
    if (generation === this.generation) {
      onDone(bots.some(bot => !this.chats.has(key(bot))));
    }
  }
}

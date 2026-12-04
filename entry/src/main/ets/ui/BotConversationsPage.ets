import { OrcaClientService } from '../app/OrcaClientService';
import { BotConversation, DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { ChatPane } from './ChatPane';
import { ACCENT, BACKGROUND, ConnectionBadge, INK, MUTED, Notice, PANEL, PageTitle, SOFT_ACCENT } from './Chrome';
import { friendlyError } from './models/Presentation';

function conversationTitle(chat: BotConversation): string {
  return chat.title || (chat.home ? '主对话' : '未命名对话');
}

@Component
export struct BotConversationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Link openChat: BotConversation | undefined;
  onBack: () => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private bots: DesktopBot[] = [];
  @State private botId: string = '';
  @State private chats: BotConversation[] = [];
  @State private botsEnabled: boolean = true;
  @State private loading: boolean = false;
  @State private problem: string = '';
  private stopObserving?: () => void;
  private generation = 0;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      const previous = this.state;
      this.state = this.service!.getHostSnapshot(this.hostId)?.state ?? ConnectionState.Idle;
      if (this.state === ConnectionState.Connected) {
        if (previous !== ConnectionState.Connected) {
          this.load();
        }
      } else if (previous === ConnectionState.Connected) {
        this.generation++;
        this.loading = false;
      }
    });
  }

  aboutToDisappear(): void {
    this.generation++;
    this.stopObserving?.();
  }

  private async load(botId?: string): Promise<void> {
    const generation = ++this.generation;
    this.loading = true;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (botId === undefined) {
        const listing = await rpc.listBots();
        if (generation !== this.generation) {
          return;
        }
        this.botsEnabled = listing.botsEnabled !== false;
        this.bots = listing.bots;
        botId = this.bots.find(bot => bot.id === this.botId)?.id ?? this.bots[0]?.id;
      }
      this.botId = botId ?? '';
      if (botId && this.botsEnabled) {
        const listing = await rpc.listBotConversations(botId);
        if (generation === this.generation) {
          this.chats = listing.chats;
        }
      } else {
        this.chats = [];
      }
    } catch (error) {
      if (generation === this.generation) {
        this.problem = friendlyError(error as Error, '无法读取 Bots 对话。请稍后重试。');
      }
    } finally {
      if (generation === this.generation) {
        this.loading = false;
      }
    }
  }

  private selectBot(botId: string): void {
    if (botId !== this.botId) {
      this.chats = [];
      this.load(botId);
    }
  }

  private back(): void {
    if (this.openChat) {
      this.openChat = undefined;
    } else {
      this.onBack();
    }
  }

  build() {
    Column({ space: 12 }) {
      PageTitle({ title: this.openChat ? conversationTitle(this.openChat) : 'Bots', onBack: () => this.back() })
      if (this.openChat) {
        ConnectionBadge({ state: this.state })
        ChatPane({
          service: this.service, hostId: this.hostId, sessionId: this.openChat.id, readOnly: true,
          online: this.state === ConnectionState.Connected
        }).layoutWeight(1)
      } else if (this.state !== ConnectionState.Connected) {
        Notice({ title: '等待连接电脑' })
      } else {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.bots, (bot: DesktopBot) => {
              Button(bot.name).height(38)
                .fontColor(bot.id === this.botId ? PANEL : INK)
                .backgroundColor(bot.id === this.botId ? ACCENT : SOFT_ACCENT)
                .onClick(() => this.selectBot(bot.id))
            }, (bot: DesktopBot) => bot.id + '/' + bot.name)
          }
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        if (this.problem) {
          Notice({ title: '读取失败', detail: this.problem, action: '重试', onAction: () => this.load() })
        } else if (this.loading && this.chats.length === 0) {
          Text('正在读取 Bots 对话…').fontSize(14).fontColor(MUTED)
        } else if (!this.botsEnabled) {
          Notice({ title: '电脑上的 Bots 已关闭' })
        } else if (this.chats.length === 0) {
          Notice({ title: this.bots.length === 0 ? '还没有 Bot' : '还没有对话' })
        } else {
          List({ space: 8 }) {
            ForEach(this.chats, (chat: BotConversation) => {
              ListItem() {
                Row({ space: 10 }) {
                  Text(conversationTitle(chat)).fontColor(INK).layoutWeight(1)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (chat.closed) {
                    Text('已关闭').fontSize(12).fontColor(MUTED)
                  }
                }
                .width('100%').padding(14).backgroundColor(PANEL).borderRadius(12)
                .onClick(() => this.openChat = chat)
              }
            }, (chat: BotConversation) => JSON.stringify([chat.id, chat.title, chat.closed]))
          }
          .width('100%').layoutWeight(1).scrollBar(BarState.Off)
        }
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').height('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 12 }).backgroundColor(BACKGROUND)
  }
}

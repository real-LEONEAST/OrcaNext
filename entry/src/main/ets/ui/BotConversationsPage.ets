import { OrcaClientService } from '../app/OrcaClientService';
import { BotConversation, DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { ChatPane } from './ChatPane';
import { ConnectionBadge, HostSwitcher, Notice, PageTitle } from './Chrome';
import { friendlyError } from './models/Presentation';
import { CARD_PADDING, CARD_RADIUS } from './theme/Theme';

function conversationTitle(chat: BotConversation): string {
  return chat.title || (chat.home ? '主对话' : '未命名对话');
}

@Component
export struct BotConversationsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Link openChat: BotConversation | undefined;
  onBack: () => void = () => {};
  onSwitchHost: (host: HostProfile) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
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
      const host = this.service!.getHostSnapshot(this.hostId);
      this.state = host?.state ?? ConnectionState.Idle;
      this.transport = host?.activeTransport;
      if (this.state === ConnectionState.Connected) {
        if (previous !== ConnectionState.Connected) {
          this.load();
        }
      } else if (previous === ConnectionState.Connected) {
        this.generation++;
        this.loading = false;
      }
      if (host?.lastError && this.state !== ConnectionState.Connected) {
        this.problem = friendlyError(host.lastError, '重连失败，请确认桌面 Orca 正在运行。');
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
      PageTitle({ title: this.openChat ? conversationTitle(this.openChat) : 'Bot 对话', onBack: () => this.back() })
      HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
      ConnectionBadge({ state: this.state, transport: this.transport })
      if (this.openChat) {
        ChatPane({
          service: this.service, hostId: this.hostId, sessionId: this.openChat.id, readOnly: true,
          online: this.state === ConnectionState.Connected
        }).layoutWeight(1)
      } else if (this.state !== ConnectionState.Connected) {
        Notice({ title: '等待连接电脑', detail: this.problem,
          action: this.state === ConnectionState.Idle || this.state === ConnectionState.Failed ? '重连' : '',
          onAction: () => this.service!.connect(this.hostId).catch(() => {})
        })
      } else {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.bots, (bot: DesktopBot) => {
              Button(bot.name).height(40).constraintSize({ maxWidth: 200 })
                .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                .fontColor(bot.id === this.botId ? $r('app.color.orca_on_primary') : $r('app.color.orca_ink'))
                .backgroundColor(bot.id === this.botId ? $r('app.color.orca_primary') : $r('app.color.orca_panel'))
                .onClick(() => this.selectBot(bot.id))
            }, (bot: DesktopBot) => bot.id + '/' + bot.name)
          }
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
        if (this.problem) {
          Notice({ title: '读取失败', detail: this.problem, action: '重试', onAction: () => this.load() })
        } else if (this.loading && this.chats.length === 0) {
          Text('正在读取 Bots 对话…').fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (!this.botsEnabled) {
          Notice({ title: '电脑上的 Bots 已关闭' })
        } else if (this.chats.length === 0) {
          Notice({ title: this.bots.length === 0 ? '还没有 Bot' : '还没有对话' })
        } else {
          List({ space: 8 }) {
            ForEach(this.chats, (chat: BotConversation) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Text(conversationTitle(chat)).fontColor($r('app.color.orca_ink'))
                      .fontSize(16).fontWeight(FontWeight.Medium)
                      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (chat.closed || chat.home) {
                      Text(chat.closed ? '已关闭' : '主对话').fontSize(12).fontColor($r('app.color.orca_weak'))
                    }
                  }
                  .alignItems(HorizontalAlign.Start).layoutWeight(1)
                  Text('›').fontSize(22).fontColor($r('app.color.orca_weak'))
                }
                .width('100%').padding(CARD_PADDING).backgroundColor($r('app.color.orca_panel'))
                .borderRadius(CARD_RADIUS).border({ width: 1, color: $r('app.color.orca_outline') })
                .onClick(() => this.openChat = chat)
              }
            }, (chat: BotConversation) => JSON.stringify([chat.id, chat.title, chat.closed, chat.home]))
          }
          .width('100%').layoutWeight(1).scrollBar(BarState.Off)
        }
      }
    }
    .alignItems(HorizontalAlign.Start).width('100%').height('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 12 }).backgroundColor($r('app.color.orca_background'))
  }
}

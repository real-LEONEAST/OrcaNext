import { common } from '@kit.AbilityKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { AgentFeed } from '../app/AgentFeed';
import { AgentNotify } from '../app/AgentNotify';
import { decodeAgentNotifyTarget } from '../app/AgentNotifyHint';
import { cachedBotHome, readBotConversations, readOrOpenBotHome } from '../app/BotConversations';
import { HomeBotRow } from '../app/HomeBots';
import { AgentActivityRow, AgentNotice, AgentTarget, agentNeedsYou, agentRunning } from '../rpc/AgentActivity';
import { BOTS_ITEMS, BOTS_MOBILE } from '../rpc/BotRpc';
import { BotConversation, DesktopBot, SessionTab, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { AppLock } from '../security/AppLock';
import { SecurityPreferences } from '../security/SecurityPreferences';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { AccountUsagePage } from '../ui/AccountUsageSheet';
import { AppLockPage } from '../ui/AppLockPage';
import { BotConversationsPage } from '../ui/BotConversationsPage';
import { BotFilesPane } from '../ui/BotFilesPane';
import { BotItemsPage } from '../ui/BotItemsPage';
import { BotGroupsPage } from '../ui/BotGroupsPage';
import { AutomationsPage } from '../ui/AutomationsPage';
import { AgentFeedSection, AgentNoticeBanner } from '../ui/AgentFeedSection';
import { ChatPane } from '../ui/ChatPane';
import { ActionIcon, HostSwitcher, Notice, PageTitle, actionFocus } from '../ui/Chrome';
import { UiIcon } from '../ui/IconControls';
import { ConnectionDiagnosticsSheet } from '../ui/ConnectionDiagnosticsSheet';
import { DetailHeader, HeaderQuickAction } from '../ui/DetailHeader';
import { HomePage } from '../ui/HomePage';
import { conversationTitle } from '../ui/models/BotSearch';
import { agentClearedKey, drawerWorkspaceRows, partitionAgentSessions } from '../ui/models/AgentSessionFilter';
import { worktreeTitle } from '../ui/models/RecentWorktrees';
import {
  activeSection, BotListPosition, ChatDraft, detailKey, DisclosureState, Drafts, PrimarySection, replaceTopDetail,
  SessionSelection
} from '../ui/models/DetailState';
import { localized, localizedArgs } from '../ui/models/Localized';
import { connectionLabel, friendlyError } from '../ui/models/Presentation';
import { PairingSheet } from '../ui/PairingSheet';
import { PrivacyConsentPage } from '../ui/PrivacyConsentPage';
import { SessionDetailPage } from '../ui/SessionDetailPage';
import { SettingsPage } from '../ui/SettingsPage';
import { WorkspaceFilters, WorkspaceListPage } from '../ui/WorkspaceListPage';
import { ThemeStore } from '../ui/theme/ThemeStore';
import { CARD_RADIUS } from '../ui/theme/Theme';
import {
  BOTTOM_NAV_HEIGHT, resolveSurfaceMaterial, surfaceBlurOptions, surfaceBlurStyle, surfaceBorder,
  surfaceSheetBackground, surfaceSheetBlurStyle
} from '../ui/theme/SurfaceMaterial';
import { WindowMetrics, widthClass } from '../ui/theme/WindowLayout';
import { WindowSafeArea } from '../ui/theme/WindowSafeArea';

@Component
struct DetailPlaceholder {
  build() {
    Column({ space: 8 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.folder')).fontSize(28).fontColor([$r('app.color.orca_muted')])
      }.width(60).height(60).borderRadius(18).backgroundColor($r('app.color.orca_list_surface'))
        .margin({ bottom: 8 })
      Text($r('app.string.home_hint_title')).fontSize(18).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).textAlign(TextAlign.Center)
      Text($r('app.string.home_hint_body'))
        .fontSize(13).lineHeight(20).fontColor($r('app.color.orca_muted')).textAlign(TextAlign.Center)
        .constraintSize({ maxWidth: 320 })
    }.width('100%').height('100%').padding(24).justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.orca_background'))
  }
}

class SessionRoute {
  hostId: string;
  tree: Worktree;
  selection: SessionSelection = new SessionSelection();
  launchOnOpen: boolean = false;
  fromNotice: boolean = false;
  target?: AgentTarget;
  targetTime?: number;
  createdSessionId: string = '';
  createdAgent: string = '';

  constructor(hostId: string, tree: Worktree) {
    this.hostId = hostId;
    this.tree = tree;
  }
}

class BotRoute {
  hostId: string;
  chat: BotConversation;
  bot: DesktopBot;
  verifyHome: boolean;

  constructor(hostId: string, chat: BotConversation, bot: DesktopBot, verifyHome: boolean = false) {
    this.hostId = hostId;
    this.chat = chat;
    this.bot = bot;
    this.verifyHome = verifyHome;
  }
}

function isBotChatRoute(name: string): boolean {
  return name === 'bot-chat' || name === 'home-bot-chat';
}

class HostToolsRoute {
  readonly hostId: string;
  readonly initialBotId: string;
  readonly initialBotName: string;

  constructor(hostId: string, initialBotId: string = '', initialBotName: string = '') {
    this.hostId = hostId;
    this.initialBotId = initialBotId;
    this.initialBotName = initialBotName;
  }
}

class BotItemsRoute {
  hostId: string;
  bot: DesktopBot;
  itemNumber: number;
  itemEventId: string;
  initialTab: string;

  constructor(hostId: string, bot: DesktopBot, itemNumber: number = 0, itemEventId: string = '',
    initialTab: string = 'items') {
    this.hostId = hostId;
    this.bot = bot;
    this.itemNumber = itemNumber;
    this.itemEventId = itemEventId;
    this.initialTab = initialTab;
  }
}

@Component
struct BotDetailPage {
  @Require service?: OrcaClientService = undefined;
  @Require route?: BotItemsRoute = undefined;
  onBack: () => void = () => {};
  onChat: (chat: BotConversation) => void = () => {};
  onAutomations: (bot: DesktopBot) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private epoch: number = 0;
  @State private activeTab: string = 'items';
  @State private botChats: BotConversation[] = [];
  @State private chatsLoading: boolean = false;
  @State private needsYouCount: number = 0;
  private chatsEpoch = -1;
  private visible = false;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.activeTab = this.route!.initialTab || 'items';
    this.chatsEpoch = -1;
    this.stopObserving = this.service!.observeHosts(() => {
      const snapshot = this.service!.getHostSnapshot(this.route!.hostId);
      this.epoch = snapshot?.connectionEpoch ?? 0;
      this.state = snapshot?.state ?? ConnectionState.Idle;
      this.transport = snapshot?.connectionTransport;
      this.loadMeta();
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
  }

  private async loadMeta(): Promise<void> {
    if (!this.visible || this.state !== ConnectionState.Connected || this.chatsEpoch === this.epoch) {
      return;
    }
    const route = this.route!;
    const epoch = this.epoch;
    this.chatsEpoch = epoch;
    this.chatsLoading = true;
    const current = (): boolean => this.visible && this.route === route &&
      this.state === ConnectionState.Connected && this.epoch === epoch;
    try {
      const rpc = this.service!.rpcFor(route.hostId);
      const status = await rpc.status().catch(() => undefined);
      const caps = status?.capabilities;
      const mobile = Array.isArray(caps) && caps.includes(BOTS_MOBILE);
      const chats = await readBotConversations(rpc, route.bot, mobile);
      const listing = await rpc.listBots().catch(() => undefined);
      if (current()) {
        this.botChats = chats;
        this.needsYouCount = listing?.needsYou?.[route.bot.id] ?? 0;
      }
    } catch {
      // Keep items and files usable even if sibling chat listing fails.
    } finally {
      if (current()) {
        this.chatsLoading = false;
      }
    }
  }

  @Builder
  segmentButton(key: string, label: Resource, badge: number = 0) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        Text(label).fontSize(14).fontWeight(this.activeTab === key ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.activeTab === key ? $r('app.color.orca_ink') : $r('app.color.orca_muted'))
        if (badge > 0) {
          Stack({ alignContent: Alignment.Center }) {
            Text(badge.toString()).fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').maxLines(1)
          }.constraintSize({ minWidth: 18 }).height(18).padding({ left: 5, right: 5 }).borderRadius(9)
            .backgroundColor($r('app.color.orca_badge_red'))
        }
      }.justifyContent(FlexAlign.Center)
    }.layoutWeight(1).height(34).padding(0).borderRadius(9)
      .backgroundColor(this.activeTab === key ? $r('app.color.orca_panel') : Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .onClick(() => this.activeTab = key)
  }

  @Builder
  botSegmentBar() {
    Row({ space: 2 }) {
      this.segmentButton('items', $r('app.string.bot_tab_items'), this.needsYouCount)
      this.segmentButton('chat', $r('app.string.bot_tab_chat'))
      this.segmentButton('files', $r('app.string.bot_tab_files'))
    }.width('100%').padding(3).borderRadius(12).backgroundColor($r('app.color.orca_raised'))
  }

  @Builder
  chatsTab() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.chatsLoading && !this.botChats.length) {
          Notice({ title: localized($r('app.string.bot_loading_chats')) })
        } else if (!this.botChats.length) {
          Notice({ title: localized($r('app.string.bot_no_chats')) })
        } else {
          Column() {
            ForEach(this.botChats, (item: BotConversation, index: number) => {
              if (index > 0) {
                Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 42, right: 12 })
              }
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  SymbolGlyph(item.home ? $r('sys.symbol.house') : $r('sys.symbol.message'))
                    .fontSize(17).fontColor([item.home ? $r('app.color.orca_accent') : $r('app.color.orca_muted')])
                  Text(conversationTitle(item)).fontSize(15).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_ink'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  if (item.closed) {
                    Text(localized($r('app.string.bot_closed'))).fontSize(12).fontColor($r('app.color.orca_muted'))
                  }
                  SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
                }.width('100%')
              }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 14, right: 12 })
                .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .onClick(() => this.onChat(item))
            }, (item: BotConversation) => item.id + ':' + (item.title ?? '') + ':' + (item.closed ? '1' : '0'))
          }.width('100%').borderRadius(CARD_RADIUS).backgroundColor($r('app.color.orca_panel')).clip(true)
        }
      }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, top: 12, bottom: 16 })
    }.width('100%').layoutWeight(1).align(Alignment.Top).backgroundColor($r('app.color.orca_grouped'))
  }

  build() {
    Column() {
      DetailHeader({
        title: this.route!.bot.name,
        state: this.state,
        status: this.route!.bot.paused ? localized($r('app.string.queue_paused')) : '',
        transport: this.transport,
        showBack: true,
        onBack: this.onBack,
        avatarBot: this.route!.bot,
        avatarHostId: this.route!.hostId,
        avatarService: this.service
      })
      Column() {
        this.botSegmentBar()
      }.width('100%').padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
      if (this.activeTab === 'files') {
        BotFilesPane({
          service: this.service,
          hostId: this.route!.hostId,
          folderWorkspaceId: this.route!.bot.folderWorkspaceId ?? '',
          online: this.state === ConnectionState.Connected,
          epoch: this.epoch
        }).layoutWeight(1)
      } else if (this.activeTab === 'chat') {
        this.chatsTab()
      } else {
        BotItemsPage({
          service: this.service,
          hostId: this.route!.hostId,
          bot: this.route!.bot,
          embedded: true,
          initialItemNumber: this.route!.itemNumber,
          onAutomations: (bot: DesktopBot) => this.onAutomations(bot),
          onChat: (chat: BotConversation) => this.onChat(chat),
          onBack: this.onBack
        }).layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}

@Component
struct HomeBotCatalogPage {
  @Require service?: OrcaClientService = undefined;
  @Require row?: HomeBotRow = undefined;
  @Require scrollPosition: BotListPosition = new BotListPosition();
  onBack: () => void = () => {};
  onDetail: (name: string, param: Object) => void = () => {};
  @State private hostId: string = '';
  @State private botId: string = '';

  aboutToAppear(): void {
    this.hostId = this.row!.hostId;
    this.botId = this.row!.bot.id;
  }

  private switchHost(host: HostProfile): void {
    if (host.hostId !== this.hostId) {
      this.hostId = host.hostId;
      this.botId = '';
    }
    const state = this.service!.getHostSnapshot(host.hostId)?.state;
    if (state === ConnectionState.Idle || state === ConnectionState.Failed) {
      this.service!.connect(host.hostId).catch(() => {});
    }
  }

  build() {
    BotConversationsPage({ service: this.service, hostId: this.hostId, active: true, botId: this.$botId,
      scrollPosition: this.scrollPosition, showBack: true, onBack: this.onBack,
      onSwitchHost: (host: HostProfile) => this.switchHost(host),
      onOpen: (chat: BotConversation, bot: DesktopBot, verify: boolean) =>
        this.onDetail('home-bot-chat', new BotRoute(this.hostId, chat, bot, verify)),
      onItems: (bot: DesktopBot) => this.onDetail('bot-items', new BotItemsRoute(this.hostId, bot)),
      onGroups: () => this.onDetail('bot-groups', new HostToolsRoute(this.hostId)),
      onAutomations: (bot?: DesktopBot) => this.onDetail('automations', new HostToolsRoute(this.hostId, bot?.id ?? '', bot?.name ?? ''))
    })
  }
}

@Component
struct BotDetail {
  @Require service?: OrcaClientService = undefined;
  @Require route?: BotRoute = undefined;
  onBack: () => void = () => {};
  onReplace: (id: string) => void = () => {};
  onResolved: () => void = () => {};
  onItems: (bot: DesktopBot, itemNumber?: number, itemEventId?: string, initialTab?: string) => void = () => {};
  onSwitchChat: (chat: BotConversation) => void = () => {};
  onAutomations: (bot: DesktopBot) => void = () => {};
  @Require disclosures: DisclosureState = new DisclosureState();
  @Require drafts: Drafts = new Drafts();
  @Prop showBack: boolean = true;
  @Prop activeTasks: AgentActivityRow[] = [];
  onOpenTask: (row: AgentActivityRow) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private epoch: number = 0;
  @State private draft: ChatDraft = new ChatDraft();
  @State private chat: BotConversation = { id: '', title: null, home: false };
  @State private homeReady: boolean = true;
  @State private homeProblem: string = '';
  @State private botChats: BotConversation[] = [];
  @State private supportsItems: boolean = true;
  @State private chatsOpen: boolean = false;
  @State private chatsLoading: boolean = false;
  @State private needsYouCount: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  private homeEpoch = -1;
  private chatsEpoch = -1;
  private visible = false;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.visible = true;
    this.homeEpoch = -1;
    this.chatsEpoch = -1;
    this.homeReady = !this.route!.verifyHome;
    this.setChat(this.route!.chat);
    this.stopObserving = this.service!.observeHosts(() => {
      const snapshot = this.service!.getHostSnapshot(this.route!.hostId);
      this.epoch = snapshot?.connectionEpoch ?? 0;
      this.state = snapshot?.state ?? ConnectionState.Idle;
      this.transport = snapshot?.connectionTransport;
      this.verifyHome();
      this.loadBotChats();
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
  }

  private setChat(chat: BotConversation): void {
    this.draft = this.drafts.chat(this.route!.hostId, chat.liveSessionId ?? chat.id);
    this.chat = chat;
  }

  private async verifyHome(): Promise<void> {
    if (this.homeReady || !this.visible || this.state !== ConnectionState.Connected || this.homeEpoch === this.epoch) {
      return;
    }
    const route = this.route!;
    const epoch = this.epoch;
    this.homeEpoch = epoch;
    this.homeProblem = '';
    const current = (): boolean => this.visible && this.route === route &&
      this.state === ConnectionState.Connected && this.epoch === epoch;
    try {
      const chat = await readOrOpenBotHome(this.service!.rpcFor(route.hostId), route.bot, current);
      if (current()) {
        if (chat) {
          this.setChat(chat);
          route.chat = chat;
          route.verifyHome = false;
          this.homeReady = true;
          this.onResolved();
        } else {
          this.homeProblem = localized($r('app.string.bot_home_missing'));
        }
      }
    } catch (error) {
      if (current()) {
        this.homeProblem = friendlyError(error as Error, localized($r('app.string.bot_home_sync_failed')));
      }
    }
  }

  private async loadBotChats(force: boolean = false): Promise<void> {
    if (!this.visible || this.state !== ConnectionState.Connected || (!force && this.chatsEpoch === this.epoch)) {
      return;
    }
    const route = this.route!;
    const epoch = this.epoch;
    this.chatsEpoch = epoch;
    this.chatsLoading = true;
    const current = (): boolean => this.visible && this.route === route &&
      this.state === ConnectionState.Connected && this.epoch === epoch;
    try {
      const rpc = this.service!.rpcFor(route.hostId);
      const status = await rpc.status().catch(() => undefined);
      if (!current()) {
        return;
      }
      const caps = status?.capabilities;
      if (Array.isArray(caps)) {
        this.supportsItems = caps.includes(BOTS_ITEMS);
      }
      const mobile = Array.isArray(caps) && caps.includes(BOTS_MOBILE);
      const chats = await readBotConversations(rpc, route.bot, mobile);
      const listing = await rpc.listBots().catch(() => undefined);
      if (current()) {
        this.botChats = chats;
        this.needsYouCount = listing?.needsYou?.[route.bot.id] ?? 0;
      }
    } catch {
      // Keep the header usable even if the host fails to list sibling chats.
    } finally {
      if (current()) {
        this.chatsLoading = false;
      }
    }
  }

  private headerQuickActions(): HeaderQuickAction[] {
    const actions: HeaderQuickAction[] = [];
    if (this.supportsItems) {
      actions.push({
        label: localized($r('app.string.bot_items')),
        glyph: $r('app.media.ui_clipboard_list'),
        action: () => this.onItems(this.route!.bot, 0, '', 'items')
      });
    }
    const count = Math.max(this.botChats.length, this.chat.id ? 1 : 0);
    actions.push({
      label: localizedArgs($r('app.string.bot_tab_count'), count),
      badgeText: count.toString(),
      action: () => {
        if (!this.botChats.length && this.state === ConnectionState.Connected) {
          this.loadBotChats(true);
        }
        this.chatsOpen = true;
      }
    });
    return actions;
  }

  private switcherRows(): BotConversation[] {
    if (this.botChats.length) {
      return this.botChats;
    }
    return this.chat.id ? [this.chat] : [];
  }

  @Builder
  chatSwitcherDrawer() {
    Stack({ alignContent: Alignment.End }) {
      Column()
        .width('100%').height('100%')
        .backgroundColor(this.theme === 'dark' ? 'rgba(0, 0, 0, 0.52)' : 'rgba(0, 0, 0, 0.28)')
        .onClick(() => this.chatsOpen = false)
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(this.route!.bot.name).fontSize(17).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          ActionIcon({ glyph: $r('sys.symbol.xmark'), label: localized($r('app.string.action_close')),
            action: () => this.chatsOpen = false })
        }.width('100%').padding({ left: 16, right: 6, top: 8 })

        Scroll() {
          Column({ space: 14 }) {
            if (this.supportsItems) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  UiIcon({ glyph: $r('app.media.ui_clipboard_list'), iconSize: 18, tint: $r('app.color.orca_ink') })
                  Text($r('app.string.bot_tab_items')).fontSize(15).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_ink')).layoutWeight(1)
                  if (this.needsYouCount > 0) {
                    Stack({ alignContent: Alignment.Center }) {
                      Text(this.needsYouCount.toString()).fontSize(11).fontWeight(FontWeight.Medium)
                        .fontColor('#FFFFFF').maxLines(1)
                    }.constraintSize({ minWidth: 20 }).height(20).padding({ left: 6, right: 6 }).borderRadius(10)
                      .backgroundColor($r('app.color.orca_badge_red'))
                  }
                  SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
                }.width('100%')
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 12 })
                .borderRadius(12).backgroundColor($r('app.color.orca_panel'))
                .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                .onClick(() => {
                  this.chatsOpen = false;
                  this.onItems(this.route!.bot, 0, '', 'items');
                })
            }

            Column({ space: 4 }) {
              Text($r('app.string.bot_drawer_chats')).fontSize(12).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted')).padding({ left: 4 })
              if (this.chatsLoading && !this.botChats.length) {
                Notice({ title: localized($r('app.string.bot_loading_chats')) })
              }
              Column() {
                ForEach(this.switcherRows(), (item: BotConversation, index: number) => {
                  if (index > 0) {
                    Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 38, right: 12 })
                  }
                  Button({ type: ButtonType.Normal }) {
                    Row({ space: 10 }) {
                      SymbolGlyph(item.home ? $r('sys.symbol.house') : $r('sys.symbol.message'))
                        .fontSize(16).fontColor([item.id === this.chat.id ? $r('app.color.orca_accent') : $r('app.color.orca_muted')])
                      Text(conversationTitle(item)).fontSize(14)
                        .fontWeight(item.id === this.chat.id ? FontWeight.Medium : FontWeight.Regular)
                        .fontColor(item.id === this.chat.id ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                      if (item.closed) {
                        Text(localized($r('app.string.bot_closed'))).fontSize(11).fontColor($r('app.color.orca_muted'))
                      }
                      if (item.id === this.chat.id) {
                        UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 15, tint: $r('app.color.orca_accent') })
                      }
                    }.width('100%')
                  }.width('100%').constraintSize({ minHeight: 46 }).padding({ left: 12, right: 12 })
                    .backgroundColor(item.id === this.chat.id ? $r('app.color.orca_list_selected') : Color.Transparent)
                    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                    .onClick(() => {
                      this.chatsOpen = false;
                      if (item.id !== this.chat.id) {
                        this.onSwitchChat(item);
                      }
                    })
                }, (item: BotConversation) => item.id + ':' + (item.title ?? '') + ':' + (item.closed ? '1' : '0'))
              }.width('100%').borderRadius(12).backgroundColor($r('app.color.orca_panel')).clip(true)
            }.width('100%').alignItems(HorizontalAlign.Start)

            if (drawerWorkspaceRows(this.activeTasks, this.route!.hostId, this.chat.worktreeId ?? '', 6).length) {
              Column({ space: 4 }) {
                Text($r('app.string.bot_drawer_other_workspaces')).fontSize(12).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_muted')).padding({ left: 4 })
                Column() {
                  ForEach(drawerWorkspaceRows(this.activeTasks, this.route!.hostId, this.chat.worktreeId ?? '', 6),
                    (row: AgentActivityRow, index: number) => {
                      if (index > 0) {
                        Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 30, right: 12 })
                      }
                      Button({ type: ButtonType.Normal }) {
                        Row({ space: 10 }) {
                          Blank().width(7).height(7).borderRadius(4)
                            .backgroundColor(agentNeedsYou(row.status) ? $r('app.color.orca_danger') :
                              agentRunning(row.status) ? $r('app.color.orca_warning') : $r('app.color.orca_muted'))
                          Column({ space: 2 }) {
                            Text(worktreeTitle(row.tree)).fontSize(14).fontColor($r('app.color.orca_ink'))
                              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                            Text(row.hostName).fontSize(11).fontColor($r('app.color.orca_muted'))
                              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([$r('app.color.orca_muted')])
                        }.width('100%')
                      }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 12, top: 4, bottom: 4 })
                        .backgroundColor(Color.Transparent)
                        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                        .onClick(() => {
                          this.chatsOpen = false;
                          this.onOpenTask(row);
                        })
                    }, (row: AgentActivityRow) => row.hostId + ':' + row.worktreeId)
                }.width('100%').borderRadius(12).backgroundColor($r('app.color.orca_panel')).clip(true)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
          }.width('100%').padding({ left: 12, right: 12, bottom: 20 }).alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
      .width('82%').constraintSize({ maxWidth: 320 }).height('100%')
      .backgroundColor(resolveSurfaceMaterial('sheet', this.theme === 'dark').backgroundColor)
      .backgroundBlurStyle(surfaceBlurStyle('sheet'), surfaceBlurOptions())
      .border({ width: { left: 0.5 }, color: this.theme === 'dark' ? 'rgba(255, 255, 255, 0.12)' : 'rgba(255, 255, 255, 0.72)' })
    }.width('100%').height('100%')
  }

  private readOnly(): boolean {
    return this.chat.closed === true || !this.chat.liveSessionId;
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Column() {
        DetailHeader({ title: conversationTitle(this.chat), state: this.state, status: this.route!.bot.name + (this.route!.bot.paused ? ' · ' + localized($r('app.string.queue_paused')) : ''),
          transport: this.transport, showBack: this.showBack, onBack: this.onBack, readOnly: this.readOnly(),
          avatarBot: this.route!.bot, avatarHostId: this.route!.hostId, avatarService: this.service,
          quickActions: this.headerQuickActions() })
        if (this.state !== ConnectionState.Connected) {
          Notice({ title: this.state === ConnectionState.Connecting || this.state === ConnectionState.Reconnecting ?
            connectionLabel(this.state, this.transport) : localized($r('app.string.state_waiting_computer')), action: localized($r('app.string.action_reconnect')),
            onAction: () => this.service!.connect(this.route!.hostId).catch(() => {}) })
        } else if (this.homeProblem) {
          Notice({ title: this.homeProblem, action: localized($r('app.string.action_retry')), onAction: () => {
            this.homeEpoch = -1;
            this.verifyHome();
          } })
        }
        ForEach([this.chat.liveSessionId ?? this.chat.id], (sessionId: string) => {
          ChatPane({ service: this.service, hostId: this.route!.hostId,
            sessionId, agent: this.chat.agent ?? '', onReplace: this.onReplace, botId: this.route!.bot.id,
            botHome: this.chat.home, botFolderWorkspaceId: this.route!.bot.folderWorkspaceId ?? '',
            worktreeId: this.chat.worktreeId ?? '', draft: this.draft, readOnly: this.readOnly(),
            disclosures: this.disclosures, online: this.homeReady && this.state === ConnectionState.Connected,
            connectionEpoch: this.epoch,
            activeTasks: this.activeTasks,
            canOpenTask: true,
            onOpenTask: (row: AgentActivityRow) => this.onOpenTask(row),
            canOpenBotItem: this.supportsItems,
            onOpenItem: (itemNumber?: number, itemEventId?: string) =>
              this.onItems(this.route!.bot, itemNumber ?? 0, itemEventId ?? '', 'items') }).layoutWeight(1)
        }, (sessionId: string) => detailKey(this.route!.hostId, sessionId))
      }.width('100%').height('100%')
      if (this.chatsOpen) {
        this.chatSwitcherDrawer()
      }
    }.width('100%').height('100%')
  }
}

@Entry({ useSharedStorage: true })
@Component
struct Index {
  @LocalStorageProp('clientReady') @Watch('clientAvailable') clientReady: boolean = false;
  @LocalStorageProp('clientFailed') clientFailed: boolean = false;
  @LocalStorageProp('orcaForeground') @Watch('resumeAgentFeed') foreground: number = 0;
  @LocalStorageLink('pairingUri') @Watch('receivePairing') pairingUri: string = '';
  @LocalStorageLink('orcaAgentClick') @Watch('receiveAgentClick') agentClick: string = '';
  @LocalStorageProp('orcaIsForeground') private isForeground: boolean = false;
  @StorageProp('orcaLanguageEpoch') private languageEpoch: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @LocalStorageProp('orcaSecurityReady') @Watch('securityLoaded') private securityReady: boolean = false;
  @LocalStorageLink('orcaLocked') private locked: boolean = false;
  @State private privacyChecked: boolean = false;
  @State private privacyAgreed: boolean = false;
  @LocalStorageProp('orcaWindow') private metrics: WindowMetrics = {
    width: 0, height: 0, top: 0, bottom: 0, left: 0, right: 0, bottomSafeArea: 0, keyboardVisible: false
  };
  @State private hostId: string = '';
  @State private selectedTree: string = '';
  @State private detailHost: string = '';
  @State private filters: WorkspaceFilters = new WorkspaceFilters();
  @State private botId: string = '';
  @State private section: PrimarySection = 'feed';
  @State private agentFilterHost: string = '';
  @State private agentSortMode: string = 'recent';
  @State private sessionSubTab: string = 'sessions';
  @State private clearedDoneKeys: string[] = [];
  @State private clearingDone: boolean = false;
  @State private topRoute: string = '';
  @State private selectedBotChat: string = '';
  @State private railExpanded: boolean = false;
  @State private preferredListWidth?: number = undefined;
  @State private sheetOpen: boolean = false;
  @State private moreOpen: boolean = false;
  @State private botsBadgeCount: number = 0;
  @State private diagnosticsOpen: boolean = false;
  @State private diagnosticHost: string = '';
  @State private pairing: boolean = false;
  @State private pairingSeed: string = '';
  @State private shown: number = 0;
  @State private agentRows: AgentActivityRow[] = [];
  @State private activeAgentRows: AgentActivityRow[] = [];
  @State private workspaceAgents: AgentActivityRow[] = [];
  @State private agentNotices: AgentNotice[] = [];
  @State private agentErrors: number = 0;
  @State private agentTruncated: boolean = false;
  @State private agentProblem: string = '';
  private readonly paths = new NavPathStack();
  private readonly drafts = new Drafts();
  private readonly disclosures = new DisclosureState();
  private readonly botScroll = new BotListPosition();
  private client?: OrcaClientService;
  private stopObserving?: () => void;
  private agentFeed?: AgentFeed;
  private security?: SecurityPreferences;
  private appLock?: AppLock;
  private navigationRequest = 0;
  private openingBotKey = '';
  private openingBotRequest = 0;
  private dragStartWidth: number = 0;

  aboutToAppear(): void {
    this.readSecurity();
    this.clientAvailable();
  }

  private securityLoaded(): void {
    this.readSecurity();
  }

  private readSecurity(): void {
    if (!this.securityReady) {
      return;
    }
    const storage = this.getUIContext().getSharedLocalStorage();
    const prefs = storage?.get<SecurityPreferences>('orcaSecurity');
    if (!prefs) {
      // Storage failure already falls back to the normal app; never trap the user behind a gate.
      this.privacyChecked = true;
      this.privacyAgreed = true;
      return;
    }
    this.security = prefs;
    this.appLock = storage?.get<AppLock>('orcaAppLock');
    this.privacyAgreed = prefs.privacyAccepted();
    this.privacyChecked = true;
    this.locked = this.appLock?.isLocked() ?? false;
  }

  private acceptPrivacy(): void {
    if (!this.security) {
      this.privacyAgreed = true;
      return;
    }
    this.security.acceptPrivacy().then(() => {
      this.privacyAgreed = true;
    }).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_save_privacy_failed')) });
    });
  }

  private declinePrivacy(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    context.terminateSelf().catch(() => {});
  }

  private unlockCompleted(): void {
    this.locked = false;
  }

  aboutToDisappear(): void {
    this.navigationRequest++;
    this.stopObserving?.();
    this.agentFeed?.stop();
  }

  onPageShow(): void {
    this.pageReturned();
  }

  onBackPress(): boolean {
    if (this.moreOpen) {
      this.moreOpen = false;
      return true;
    }
    if (this.diagnosticsOpen) {
      this.diagnosticsOpen = false;
      return true;
    }
    if (this.sheetOpen) {
      if (!this.pairing) {
        this.sheetOpen = false;
      }
      return true;
    }
    if (!this.paths.size() && this.compact() && this.section !== 'feed') {
      this.section = 'feed';
      return true;
    }
    return false;
  }

  private compact(): boolean {
    return widthClass(this.metrics.width, this.metrics.height) === 'compact';
  }

  private expanded(): boolean {
    return widthClass(this.metrics.width, this.metrics.height) === 'expanded';
  }

  private bottomInset(): number {
    return this.compact() && !this.metrics.keyboardVisible ? BOTTOM_NAV_HEIGHT : 0;
  }

  private listWidth(preferred: number | undefined = this.preferredListWidth): number {
    const railWidth = this.expanded() ? (this.railExpanded ? 168 : 72) : 0;
    const minDetail = this.expanded() ? 440 : 400;
    const maxList = this.expanded() ? 340 : 320;
    const minList = this.expanded() ? 256 : 248;
    const limit = Math.min(maxList, this.metrics.width - railWidth - minDetail - 0.5);
    return Math.max(minList, Math.min(limit, preferred ?? (this.expanded() ? 320 : 280)));
  }

  private windowSafeArea(): WindowSafeArea | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<WindowSafeArea>('orcaWindowSafeArea');
  }

  private clientAvailable(): void {
    if (this.clientReady && !this.client) {
      this.client = this.getUIContext().getSharedLocalStorage()?.get<OrcaClientService>('orcaClient');
      this.stopObserving = this.client?.observeHosts(() => {
        if (!this.client!.getHostSnapshot(this.hostId)) {
          this.hostId = this.client!.activeHostId ?? this.client!.listHosts()[0]?.hostId ?? '';
          this.filters = new WorkspaceFilters();
          this.botId = '';
        }
      });
      if (this.client) {
        this.agentFeed = new AgentFeed(this.client, snapshot => {
          this.agentRows = snapshot.rows;
          this.activeAgentRows = snapshot.activeRows;
          this.workspaceAgents = snapshot.worktreeRows;
          this.agentNotices = snapshot.notices;
          this.agentErrors = snapshot.errors;
          this.agentTruncated = snapshot.truncated;
          this.syncAgentStatus(snapshot.rows);
        }, (notice: AgentNotice) => this.deliverNotice(notice));
        this.agentFeed.start();
      }
      this.receivePairing();
      this.receiveAgentClick();
    }
  }

  private notifier(): AgentNotify | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<AgentNotify>('orcaAgentNotify');
  }

  private syncAgentStatus(rows: AgentActivityRow[]): void {
    const needsYou = rows.filter(row => row.unread && agentNeedsYou(row.status));
    const running = rows.filter(row => agentRunning(row.status));
    this.notifier()?.syncStatus(running.length, needsYou.length, needsYou[0] ?? running[0]).catch(() => {});
  }

  private deliverNotice(notice: AgentNotice): void {
    if (this.isForeground) {
      return;
    }
    this.notifier()?.post(notice);
  }

  private receiveAgentClick(): void {
    if (!this.client || !this.agentClick) {
      return;
    }
    const hint = this.agentClick;
    this.agentClick = '';
    const target = decodeAgentNotifyTarget(hint);
    if (target) {
      this.openAgentClick(target, ++this.navigationRequest);
    }
  }

  private async openAgentClick(target: AgentTarget, request: number): Promise<void> {
    const deadline = Date.now() + 20000;
    while (request === this.navigationRequest && Date.now() < deadline) {
      const host = this.client?.getHostSnapshot(target.hostId);
      if (host?.state === ConnectionState.Connected) {
        await this.openAgent(target, undefined, undefined, true);
        return;
      }
      await new Promise<void>(resolve => { setTimeout(resolve, 700); });
    }
    if (request === this.navigationRequest) {
      this.agentProblem = localized($r('app.string.agent_problem_not_connected'));
    }
  }

  private receivePairing(): void {
    if (this.client && this.pairingUri && !this.pairing) {
      this.pairingSeed = this.pairingUri;
      this.pairingUri = '';
      this.sheetOpen = true;
    }
  }

  private syncRoute(): void {
    this.topRoute = this.paths.getAllPathName().pop() ?? '';
    const session = this.topRoute === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    const bot = isBotChatRoute(this.topRoute) ?
      this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute : undefined;
    const items = this.topRoute === 'bot-items' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as BotItemsRoute : undefined;
    this.detailHost = session?.hostId ?? bot?.hostId ?? items?.hostId ?? '';
    this.selectedTree = session?.tree.id ?? '';
    this.selectedBotChat = bot?.chat.id ?? '';
  }

  private pageReturned(): void {
    this.syncRoute();
    this.shown++;
    this.agentFeed?.refresh();
    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.syncBars();
  }

  private replaceBotChat(route: BotRoute, sessionId: string): void {
    const current = this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute | undefined;
    if (!isBotChatRoute(this.topRoute) || current !== route) {
      return;
    }
    const chat: BotConversation = {
      id: route.chat.id, liveSessionId: sessionId, title: route.chat.title, home: route.chat.home,
      agent: route.chat.agent, worktreeId: route.chat.worktreeId
    };
    this.paths.replacePath({ name: this.topRoute, param: new BotRoute(route.hostId, chat, route.bot) }, false);
    this.syncRoute();
  }

  private switchBotChat(routeName: string, route: BotRoute, chat: BotConversation): void {
    const current = this.paths.getParamByIndex(this.paths.size() - 1) as BotRoute | undefined;
    if (!isBotChatRoute(this.topRoute) || current !== route) {
      return;
    }
    this.paths.replacePath({ name: routeName, param: new BotRoute(route.hostId, chat, route.bot, false) }, false);
    this.syncRoute();
  }

  private openBotItems(hostId: string, bot: DesktopBot, itemNumber: number = 0, itemEventId: string = '',
    initialTab: string = 'items'): void {
    if (this.paths.size() >= 2) {
      const prevName = this.paths.getAllPathName()[this.paths.size() - 2];
      const prevParam = prevName === 'bot-items' ?
        this.paths.getParamByIndex(this.paths.size() - 2) as BotItemsRoute : undefined;
      if (prevParam && prevParam.hostId === hostId && prevParam.bot.id === bot.id) {
        if (!itemNumber || prevParam.itemNumber === itemNumber) {
          this.paths.pop();
          this.syncRoute();
          return;
        }
        this.paths.pop(false);
      }
    }
    this.paths.pushPathByName('bot-items', new BotItemsRoute(hostId, bot, itemNumber, itemEventId, initialTab));
    this.syncRoute();
  }

  private openBotItemChat(itemsRoute: BotItemsRoute, chat: BotConversation): void {
    if (this.paths.size() >= 2) {
      const prevName = this.paths.getAllPathName()[this.paths.size() - 2];
      const prevParam = isBotChatRoute(prevName) ?
        this.paths.getParamByIndex(this.paths.size() - 2) as BotRoute : undefined;
      if (prevParam && prevParam.hostId === itemsRoute.hostId &&
        prevParam.bot.id === itemsRoute.bot.id && prevParam.chat.id === chat.id) {
        this.paths.pop();
        this.syncRoute();
        return;
      }
    }
    this.paths.pushPathByName('bot-chat', new BotRoute(itemsRoute.hostId, chat, itemsRoute.bot));
    this.syncRoute();
  }

  private resumeAgentFeed(): void {
    this.agentFeed?.refresh();
    this.syncAgentStatus(this.agentRows);
  }

  private selectHost(host: HostProfile): void {
    if (host.hostId !== this.hostId) {
      this.hostId = host.hostId;
      this.filters = new WorkspaceFilters();
      this.botId = '';
    }
    this.client!.selectHost(host.hostId);
    const state = this.client!.getHostSnapshot(host.hostId)?.state;
    if (state === ConnectionState.Idle || state === ConnectionState.Failed) {
      this.client!.connect(host.hostId).catch(() => {});
    }
  }

  private openHost(host: HostProfile): void {
    this.navigationRequest++;
    this.selectHost(host);
    if (!this.compact()) {
      this.section = 'workspace';
      this.paths.clear(false);
    }
    this.paths.pushPath({ name: 'workspace' }, this.compact());
    this.syncRoute();
  }

  private openTree(tree: Worktree, launchOnOpen: boolean = false, createdSessionId: string = '',
    createdAgent: string = ''): void {
    const current = this.paths.getAllPathName().pop() === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    if (!launchOnOpen && current?.hostId === this.hostId && current.tree.id === tree.id &&
      current.createdSessionId === createdSessionId) {
      return;
    }
    const route = new SessionRoute(this.hostId, tree);
    route.launchOnOpen = launchOnOpen;
    route.createdSessionId = createdSessionId;
    route.createdAgent = createdAgent;
    this.openDetail('session', route);
  }

  private async openHomeBot(row: HomeBotRow): Promise<void> {
    if (this.openingBotKey === row.key && this.openingBotRequest === this.navigationRequest) {
      return;
    }
    const request = ++this.navigationRequest;
    const host = this.client!.getHostSnapshot(row.hostId);
    if (host?.state !== ConnectionState.Connected) {
      this.agentProblem = localized($r('app.string.agent_problem_target_not_connected'));
      return;
    }
    const cached = cachedBotHome(this.client!.chatTails, row.hostId, row.bot);
    if (cached) {
      this.agentProblem = '';
      this.showHomeBot(row, cached, true);
      return;
    }
    this.openingBotKey = row.key;
    this.openingBotRequest = request;
    this.agentProblem = '';
    const current = (): boolean => {
      const next = this.client!.getHostSnapshot(row.hostId);
      return request === this.navigationRequest && next?.state === ConnectionState.Connected &&
        next.connectionEpoch === host.connectionEpoch;
    };
    try {
      const chat = await readOrOpenBotHome(this.client!.rpcFor(row.hostId), row.bot, current);
      if (current()) {
        this.showHomeBot(row, chat);
      } else if (request === this.navigationRequest) {
        this.agentProblem = localized($r('app.string.agent_problem_target_changed'));
      }
    } catch (error) {
      if (request === this.navigationRequest) {
        this.agentProblem = friendlyError(error as Error, localized($r('app.string.agent_problem_open_bot_failed')));
      }
    } finally {
      if (this.openingBotRequest === request) {
        this.openingBotKey = '';
      }
    }
  }

  private showHomeBot(row: HomeBotRow, chat?: BotConversation, verifyHome: boolean = false): void {
    const name = chat ? 'home-bot-chat' : 'home-bot-catalog';
    const param: Object = chat ? new BotRoute(row.hostId, chat, row.bot, verifyHome) : row;
    if (!this.compact() && (this.topRoute === 'home-bot-chat' || this.topRoute === 'home-bot-catalog')) {
      this.paths.replacePath({ name, param }, false);
    } else {
      this.paths.pushPath({ name, param }, this.compact());
    }
    this.syncRoute();
  }

  private async openAgent(target: AgentTarget, tree?: Worktree, time?: number, fromNotice: boolean = false): Promise<void> {
    const request = ++this.navigationRequest;
    const host = this.client!.getHostSnapshot(target.hostId);
    if (host?.state !== ConnectionState.Connected) {
      this.agentProblem = localized($r('app.string.agent_problem_target_not_connected'));
      return;
    }
    try {
      const workspace = tree ?? await this.client!.rpcFor(target.hostId).readWorktree(target.worktreeId);
      if (request !== this.navigationRequest) {
        return;
      }
      this.agentProblem = '';
      this.selectHost(host.profile);
      const route = new SessionRoute(target.hostId, workspace);
      route.target = target;
      route.targetTime = time;
      route.fromNotice = fromNotice;
      this.notifier()?.cancel(target);
      this.agentFeed?.dismissTarget(target);
      this.openDetail('session', route, fromNotice);
    } catch {
      if (request === this.navigationRequest) {
        this.agentProblem = localized($r('app.string.agent_problem_open_workspace_failed'));
      }
    }
  }

  private async markRead(target: AgentTarget, time: number): Promise<void> {
    this.agentProblem = '';
    try {
      await this.agentFeed?.markRead(target, time);
    } catch {
      this.agentProblem = localized($r('app.string.agent_problem_read_unconfirmed'));
    }
  }

  private agentOpened(route: SessionRoute, tab: SessionTab): void {
    const current = this.topRoute === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    if (route.target && current?.hostId === route.hostId && current.tree.id === route.tree.id &&
      current.target?.paneKey === route.target.paneKey) {
      const time = route.targetTime ?? tab.unreadAt ?? this.agentFeed?.latestTime(route.target);
      if (time && time > 0) {
        this.markRead(route.target, time);
      }
    }
  }

  private openDetail(name: string, param?: Object, fromNotice: boolean = false): void {
    this.navigationRequest++;
    const top = this.paths.getAllPathName().pop() ?? '';
    const current = fromNotice && top === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    if (replaceTopDetail(this.compact(), top, fromNotice, current?.fromNotice === true)) {
      this.paths.replacePath({ name, param }, this.compact());
    } else if (top !== name || name === 'session' || name === 'bot-chat') {
      this.paths.pushPath({ name, param }, this.compact());
    }
    this.syncRoute();
  }

  private changeSection(section: PrimarySection): void {
    this.navigationRequest++;
    if (this.compact()) {
      this.section = section;
      this.paths.clear(false);
      this.syncRoute();
    } else if (section === 'settings') {
      this.openDetail('settings');
    } else {
      this.paths.clear(false);
      if (section === 'workspace') {
        this.paths.pushPath({ name: 'workspace' }, false);
      }
      this.section = section;
      this.syncRoute();
    }
  }

  private openDiagnostics(hostId: string): void {
    this.diagnosticHost = hostId;
    this.diagnosticsOpen = true;
  }

  @Builder
  diagnosticsContent() {
    ConnectionDiagnosticsSheet({ service: this.client, hostId: this.diagnosticHost })
  }

  @Builder
  pairingContent() {
    if (this.client) {
      PairingSheet({ service: this.client, seed: this.pairingSeed, pairing: this.$pairing,
        onPaired: (host: HostProfile) => {
          this.sheetOpen = false;
          this.openHost(host);
        }
      })
    }
  }

  @Builder
  feed() {
    HomePage({ service: this.client, shown: this.shown, wide: !this.compact(), bottomInset: this.bottomInset(),
      pairing: this.$pairing,
      agentRows: this.agentRows, activeRows: this.activeAgentRows,
      onBotOpen: (row: HomeBotRow) => this.openHomeBot(row),
      onAllBots: () => this.changeSection('bot'),
      onAgentOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
      onAllActivity: () => this.openDetail('agent-activity'),
      onSettings: () => this.openDetail('settings'),
      onDiagnostics: (id: string) => this.openDiagnostics(id),
      onNeedsYouCount: (count: number) => this.botsBadgeCount = count,
      onAdd: () => this.sheetOpen = true,
      onOpen: (host: HostProfile) => this.openHost(host)
    })
  }

  @Builder
  allActivity() {
    Column() {
      PageTitle({ title: localized($r('app.string.agent_feed_title')), onBack: () => { this.paths.pop(); } })
      Scroll() {
        AgentFeedSection({ rows: this.agentRows, errors: this.agentErrors, truncated: this.agentTruncated,
          onOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
          onRead: (row: AgentActivityRow) => this.markRead(row, row.time)
        }).width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, bottom: 16 })
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%')
  }

  private async clearDoneSessions(): Promise<void> {
    if (this.clearingDone) {
      return;
    }
    const doneRows = partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).done;
    if (!doneRows.length) {
      return;
    }
    this.clearingDone = true;
    const nextCleared: string[] = this.clearedDoneKeys.slice();
    let failed = 0;
    try {
      for (const row of doneRows) {
        if (row.unread && row.time > 0) {
          try {
            await this.agentFeed?.markRead(row, row.time);
            nextCleared.push(agentClearedKey(row));
          } catch {
            failed++;
          }
        } else {
          nextCleared.push(agentClearedKey(row));
        }
      }
      this.clearedDoneKeys = nextCleared;
      if (failed > 0) {
        try {
          this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.sessions_clear_done_failed')) });
        } catch {
          // Toast display is best-effort when the page is tearing down.
        }
      }
    } finally {
      this.clearingDone = false;
    }
  }

  @Builder
  sessionSegmentButton(key: string, label: Resource) {
    Button({ type: ButtonType.Normal }) {
      Text(label).fontSize(14).fontWeight(this.sessionSubTab === key ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.sessionSubTab === key ? $r('app.color.orca_ink') : $r('app.color.orca_muted'))
    }.layoutWeight(1).height(34).padding(0).borderRadius(9)
      .backgroundColor(this.sessionSubTab === key ? $r('app.color.orca_panel') : Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .onClick(() => this.sessionSubTab = key)
  }

  @Builder
  sessionSegmentBar() {
    Row({ space: 2 }) {
      this.sessionSegmentButton('sessions', $r('app.string.sessions_tab_sessions'))
      this.sessionSegmentButton('workspaces', $r('app.string.sessions_tab_workspaces'))
    }.width('100%').padding(3).borderRadius(12).backgroundColor($r('app.color.orca_raised'))
  }

  @Builder
  sessionActivityRow(row: AgentActivityRow) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(row.title).fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(row.hostName + ' · ' + row.tree.displayName).fontSize(12).fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(this.agentStatusText(row.status)).fontSize(12)
        .fontColor(agentNeedsYou(row.status) ? $r('app.color.orca_accent') : $r('app.color.orca_muted'))
    }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor(Color.Transparent)
    .onClick(() => this.openAgent(row, row.tree, row.time || undefined)).focusBox(actionFocus())
  }

  @Builder
  agentsSection(bottomInset: number = 0) {
    Column() {
      PageTitle({ title: localized($r('app.string.nav_sessions')), showBack: false })
      Column() {
        this.sessionSegmentBar()
      }.width('100%').padding({ left: 12, right: 12, bottom: 8 })
      if (this.sessionSubTab === 'workspaces') {
        Column() {
          this.workspace(false, true)
        }.width('100%').layoutWeight(1)
      } else {
        Row({ space: 8 }) {
          Select([{ value: localized($r('app.string.agents_all_computers')) },
            ...this.agentHosts().map((host): SelectOption => ({ value: host.name }))])
            .selected(this.agentFilterHost ? this.agentHosts().findIndex(host => host.hostId === this.agentFilterHost) + 1 : 0)
            .value(this.agentFilterHost ?
              (this.agentHosts().find(host => host.hostId === this.agentFilterHost)?.name ??
                localized($r('app.string.agents_all_computers'))) :
              localized($r('app.string.agents_all_computers')))
            .layoutWeight(1).height(40)
            .onSelect(index => this.agentFilterHost = index === 0 ? '' : this.agentHosts()[index - 1]?.hostId ?? '')
          if (this.agentFilterHost) {
            Button(localized($r('app.string.agents_clear_filter')), { type: ButtonType.Normal }).height(40)
              .fontSize(13).backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_accent'))
              .onClick(() => this.agentFilterHost = '')
          }
          Select([{ value: localized($r('app.string.agents_sort_recent')) },
            { value: localized($r('app.string.agents_sort_name')) }])
            .selected(this.agentSortMode === 'recent' ? 0 : 1)
            .value(this.agentSortMode === 'recent' ? localized($r('app.string.agents_sort_recent')) :
              localized($r('app.string.agents_sort_name')))
            .width(118).height(40).onSelect(index => this.agentSortMode = index === 0 ? 'recent' : 'name')
        }.width('100%').padding({ left: 12, right: 12, bottom: 6 })
        Scroll() {
          Column({ space: 12 }) {
            if (partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).working.length) {
              Column({ space: 6 }) {
                Row({ space: 6 }) {
                  Text($r('app.string.agent_status_working')).fontSize(13).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                  Text(partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).working.length.toString())
                    .fontSize(12).fontColor($r('app.color.orca_muted'))
                }.padding({ left: 4 })
                Column() {
                  ForEach(partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).working,
                    (row: AgentActivityRow, index: number) => {
                      if (index > 0) {
                        Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 12, right: 12 })
                      }
                      this.sessionActivityRow(row)
                    }, (row: AgentActivityRow) => row.hostId + ':' + row.key)
                }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(CARD_RADIUS).clip(true)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            if (partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).done.length) {
              Column({ space: 6 }) {
                Row({ space: 6 }) {
                  Text($r('app.string.agent_section_done')).fontSize(13).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                  Text(partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).done.length.toString())
                    .fontSize(12).fontColor($r('app.color.orca_muted'))
                  Blank()
                  Button($r('app.string.sessions_clear_done'), { type: ButtonType.Normal })
                    .height(30).padding({ left: 8, right: 8 }).fontSize(13)
                    .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                    .enabled(!this.clearingDone)
                    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                    .onClick(() => { this.clearDoneSessions(); })
                }.width('100%').padding({ left: 4 })
                Column() {
                  ForEach(partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).done,
                    (row: AgentActivityRow, index: number) => {
                      if (index > 0) {
                        Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 12, right: 12 })
                      }
                      this.sessionActivityRow(row)
                    }, (row: AgentActivityRow) => row.hostId + ':' + row.key)
                }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(CARD_RADIUS).clip(true)
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
            if (!partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).working.length &&
              !partitionAgentSessions(this.agentsListed(), this.clearedDoneKeys).done.length) {
              Notice({ title: localized($r('app.string.agent_empty')) })
            }
          }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, bottom: 16 + bottomInset })
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }

  @Builder
  bots(active: boolean) {
    BotConversationsPage({ service: this.client, hostId: this.hostId, active, wide: !this.compact(),
      bottomInset: this.bottomInset(), botId: this.$botId,
      selectedChat: this.selectedBotChat, selectedHost: this.detailHost, scrollPosition: this.botScroll,
      onSwitchHost: (host: HostProfile) => this.selectHost(host),
      onOpen: (chat: BotConversation, bot: DesktopBot, verify: boolean) => {
        this.openDetail('bot-chat', new BotRoute(this.hostId, chat, bot, verify));
      },
      onItems: (bot: DesktopBot) => this.openDetail('bot-items', new BotItemsRoute(this.hostId, bot)),
      onGroups: () => this.openDetail('bot-groups', new HostToolsRoute(this.hostId)),
      onAutomations: (bot?: DesktopBot) => bot ?
        this.openDetail('automations', new HostToolsRoute(this.hostId, bot.id, bot.name)) :
        this.changeSection('automation')
    })
  }

  @Builder
  accountUsage() {
    AccountUsagePage({ service: this.client, hostId: this.hostId, bottomInset: this.bottomInset(),
      onSwitchHost: (host: HostProfile) => this.selectHost(host) })
  }

  @Builder
  automation() {
    AutomationsPage({ service: this.client, hostId: this.hostId, root: true, bottomInset: this.bottomInset(),
      onSwitchHost: (host: HostProfile) => this.selectHost(host) })
  }

  @Builder
  workspace(back: boolean, embedded: boolean = false) {
    WorkspaceListPage({ service: this.client, hostId: this.hostId, filters: this.filters, shown: this.shown,
      showBack: back, embedded, bottomInset: back ? 0 : this.bottomInset(),
      selectedHost: this.detailHost, selectedWorktree: this.selectedTree, agents: this.workspaceAgents,
      onBack: () => { this.paths.pop(); },
      wide: !this.compact(),
      onSwitchHost: (host: HostProfile) => {
        if (this.hostId !== host.hostId) {
          this.selectHost(host);
          if (!back && !this.compact()) {
            this.paths.popToName('workspace', false);
            this.syncRoute();
          }
        }
      },
      onOpen: (tree: Worktree) => this.openTree(tree),
      onNewTab: (tree: Worktree) => this.openTree(tree, true),
      onAgentOpen: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
      onChanged: (hostId: string) => this.agentFeed?.refreshHost(hostId),
      onCreated: (tree: Worktree, sessionId: string, agent: string) => {
        this.agentFeed?.refreshHost(this.hostId);
        this.openTree(tree, !sessionId, sessionId, agent);
      }
    })
  }

  private isBottomTabActive(tabKey: string): boolean {
    if (tabKey === 'more') {
      return this.moreOpen || this.isSectionActive('automation') || this.isSectionActive('settings');
    }
    return this.isSectionActive(tabKey as PrimarySection);
  }

  private bottomTabBadge(tabKey: string): number {
    return tabKey === 'bot' ? this.botsBadgeCount : 0;
  }

  @Builder
  bottomNavButton(title: Resource, tabKey: string, glyph: Resource, selectedGlyph: Resource,
    action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 3 }) {
        Stack({ alignContent: Alignment.TopEnd }) {
          Stack({ alignContent: Alignment.Center }) {
            UiIcon({ glyph: this.isBottomTabActive(tabKey) ? selectedGlyph : glyph, iconSize: 23,
              tint: this.isBottomTabActive(tabKey) ? $r('app.color.orca_ink') : $r('app.color.orca_muted') })
          }.width(30).height(24)
          if (this.bottomTabBadge(tabKey) > 0) {
            Stack({ alignContent: Alignment.Center }) {
              Text(this.bottomTabBadge(tabKey) > 99 ? '99+' : this.bottomTabBadge(tabKey).toString())
                .fontSize(10).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').maxLines(1)
            }.constraintSize({ minWidth: 16 }).height(16).padding({ left: 4, right: 4 }).borderRadius(8)
              .backgroundColor($r('app.color.orca_badge_red'))
              .offset({ x: 4, y: -3 })
          }
        }.width(32).height(24)
        Text(title).fontSize(11).fontWeight(this.isBottomTabActive(tabKey) ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.isBottomTabActive(tabKey) ? $r('app.color.orca_ink') : $r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%')
    }.layoutWeight(1).height(49).padding(0).borderRadius(10)
    .backgroundColor(Color.Transparent)
    .accessibilityText(localized(title) +
      (this.bottomTabBadge(tabKey) > 0 ? '，' + this.bottomTabBadge(tabKey).toString() : '') +
      (this.isBottomTabActive(tabKey) ? localized($r('app.string.a11y_selected')) : ''))
    .onClick(action)
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
  }

  @Builder
  moreSheet() {
    Column({ space: 10 }) {
      Column() {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            UiIcon({ glyph: $r('app.media.ui_zap'), iconSize: 20, tint: $r('app.color.orca_ink') })
            Text($r('app.string.nav_automation')).fontSize(16).fontColor($r('app.color.orca_ink'))
              .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
          }.width('100%')
        }.width('100%').height(52).padding({ left: 16, right: 16 }).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => {
            this.moreOpen = false;
            this.changeSection('automation');
          })
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 48, right: 16 })
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            UiIcon({ glyph: $r('app.media.ui_settings'), iconSize: 20, tint: $r('app.color.orca_ink') })
            Text($r('app.string.nav_settings')).fontSize(16).fontColor($r('app.color.orca_ink'))
              .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
          }.width('100%')
        }.width('100%').height(52).padding({ left: 16, right: 16 }).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .onClick(() => {
            this.moreOpen = false;
            this.openDetail('settings');
          })
      }.width('100%').borderRadius(CARD_RADIUS).backgroundColor($r('app.color.orca_panel')).clip(true)
    }.width('100%').height('100%').padding({ left: 14, right: 14, top: 4, bottom: 16 })
  }

  @Builder
  sideNavButton(title: Resource, section: PrimarySection, glyph: Resource) {
    Button({ type: ButtonType.Normal }) {
      if (this.railExpanded) {
        Row({ space: 8 }) {
          UiIcon({ glyph, iconSize: 22, tint: this.isSectionActive(section) ?
            $r('app.color.orca_rail_active') : $r('app.color.orca_muted') })
          Text(title).fontSize(15).fontColor(this.isSectionActive(section) ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
        }.width('100%')
      } else {
        Column({ space: 3 }) {
          UiIcon({ glyph, iconSize: 22, tint: this.isSectionActive(section) ?
            $r('app.color.orca_rail_active') : $r('app.color.orca_muted') })
          Text(title).fontSize(11).fontWeight(this.isSectionActive(section) ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.isSectionActive(section) ? $r('app.color.orca_rail_active') : $r('app.color.orca_muted'))
        }
      }
    }
    .width('100%').height(this.railExpanded ? 48 : 54).padding(8).borderRadius(10).accessibilityText(localized(title))
    .backgroundColor(this.isSectionActive(section) ? $r('app.color.orca_rail_selection') : Color.Transparent)
    .onClick(() => this.changeSection(section))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
  }

  @Builder
  primaryNavItems() {
    this.bottomNavButton($r('app.string.nav_activity'), 'feed',
      $r('app.media.nav_feed'), $r('app.media.nav_feed_solid'), () => this.changeSection('feed'))
    this.bottomNavButton($r('app.string.nav_bots'), 'bot',
      $r('app.media.nav_bots'), $r('app.media.nav_bots_solid'), () => this.changeSection('bot'))
    this.bottomNavButton($r('app.string.nav_sessions'), 'agents',
      $r('app.media.nav_agents'), $r('app.media.nav_agents_solid'), () => this.changeSection('agents'))
    this.bottomNavButton($r('app.string.nav_usage_full'), 'usage',
      $r('app.media.nav_usage'), $r('app.media.nav_usage_solid'), () => this.changeSection('usage'))
    this.bottomNavButton($r('app.string.nav_more'), 'more',
      $r('app.media.ui_ellipsis'), $r('app.media.ui_ellipsis'), () => this.moreOpen = true)
  }

  private agentHosts(): HostProfile[] {
    return this.client?.listHosts() ?? [];
  }

  private agentsListed(): AgentActivityRow[] {
    const rows = this.agentRows.filter(row => !this.agentFilterHost || row.hostId === this.agentFilterHost);
    return rows.sort((left, right) => this.agentSortMode === 'name' ?
      left.title.localeCompare(right.title) : (right.time || 0) - (left.time || 0));
  }

  private agentStatusText(status: string): string {
    switch (status) {
      case 'blocked': return localized($r('app.string.agent_status_blocked'));
      case 'waiting': return localized($r('app.string.agent_status_waiting'));
      case 'permission': return localized($r('app.string.agent_status_permission'));
      case 'working': return localized($r('app.string.agent_status_working'));
      case 'monitoring': return localized($r('app.string.agent_status_monitoring'));
      default: return localized($r('app.string.agent_status_unknown'));
    }
  }
  private fullWidthSection(): boolean {
    return this.section === 'usage' || this.section === 'automation';
  }

  private isSectionActive(section: PrimarySection): boolean {
    return activeSection(this.section, this.topRoute) === section;
  }

  @Builder
  nativeRoot() {
    if (this.compact()) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          if (this.section === 'agents') {
            this.agentsSection(this.bottomInset())
          } else if (this.section === 'workspace') {
            this.workspace(false)
          } else if (this.section === 'bot') {
            this.bots(true)
          } else if (this.section === 'usage') {
            this.accountUsage()
          } else if (this.section === 'automation') {
            this.automation()
          } else {
            this.feed()
          }
        }.width('100%').height('100%')
        if (!this.metrics.keyboardVisible) {
          Row() {
            this.primaryNavItems()
          }.width('100%').padding({ left: 8, right: 8, top: 5, bottom: 3 })
          .backgroundColor(resolveSurfaceMaterial('navBar', this.theme === 'dark').backgroundColor)
          .backgroundBlurStyle(surfaceBlurStyle('navBar'), surfaceBlurOptions())
          .border(surfaceBorder('navBar', this.theme === 'dark'))
        }
      }.height('100%').width('100%')
    } else if (this.fullWidthSection()) {
      Column() {
        if (this.section === 'usage') {
          this.accountUsage()
        } else {
          this.automation()
        }
      }.width('100%').height('100%')
    } else {
      DetailPlaceholder()
    }
  }

  @Builder
  wideList() {
    Column() {
      if (!this.expanded()) {
        Row() {
          this.primaryNavItems()
        }.width('100%').padding({ left: 4, right: 4, top: 2, bottom: 2 })
          .backgroundColor($r('app.color.orca_sidebar'))
          .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
      }
      Column() {
        if (activeSection(this.section, this.topRoute) === 'settings') {
          SettingsPage({ service: this.client, wide: true, onDiagnostics: (id: string) => this.openDiagnostics(id) })
        } else if (activeSection(this.section, this.topRoute) === 'agents') {
          this.agentsSection()
        } else if (activeSection(this.section, this.topRoute) === 'workspace') {
          this.workspace(false)
        } else if (activeSection(this.section, this.topRoute) === 'bot') {
          this.bots(true)
        } else if (activeSection(this.section, this.topRoute) === 'usage') {
          this.accountUsage()
        } else if (activeSection(this.section, this.topRoute) === 'automation') {
          this.automation()
        } else {
          this.feed()
        }
      }.width('100%').layoutWeight(1)
    }.width(this.listWidth()).height('100%').backgroundColor($r('app.color.orca_list_surface'))
  }

  @Builder
  listDivider() {
    Column().width(0.5).height('100%').backgroundColor($r('app.color.orca_outline'))
      .responseRegion({ x: -4, width: 8.5, height: '100%' })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart(() => this.dragStartWidth = this.listWidth())
        .onActionUpdate(event => {
          this.preferredListWidth = this.listWidth(this.dragStartWidth + event.offsetX);
        }))
  }

  @Builder
  destination(name: string, param: Object) {
    NavDestination() {
      if (name === 'session') {
        SessionDetailPage({ service: this.client, hostId: (param as SessionRoute).hostId,
          worktree: (param as SessionRoute).tree, selection: (param as SessionRoute).selection, drafts: this.drafts,
          showBack: this.compact() || this.paths.getAllPathName()[this.paths.size() - 2] === 'agent-activity',
          disclosures: this.disclosures,
          targetPane: (param as SessionRoute).target?.paneKey ?? '', launchOnOpen: (param as SessionRoute).launchOnOpen,
          createdSessionId: (param as SessionRoute).createdSessionId,
          createdAgent: (param as SessionRoute).createdAgent,
          onTargetReady: (tab: SessionTab) => this.agentOpened(param as SessionRoute, tab),
          onBack: () => { this.paths.pop(); } })
      } else if (isBotChatRoute(name)) {
        BotDetail({ service: this.client, route: param as BotRoute, showBack: this.compact() || name === 'home-bot-chat',
          drafts: this.drafts, disclosures: this.disclosures, activeTasks: this.agentRows,
          onOpenTask: (row: AgentActivityRow) => this.openAgent(row, row.tree, row.time || undefined),
          onAutomations: (bot: DesktopBot) => this.openDetail('automations',
            new HostToolsRoute((param as BotRoute).hostId, bot.id, bot.name)),
          onBack: () => { this.paths.pop(); },
          onReplace: (id: string) => this.replaceBotChat(param as BotRoute, id), onResolved: () => this.syncRoute(),
          onItems: (bot: DesktopBot, itemNumber?: number, itemEventId?: string, initialTab?: string) =>
            this.openBotItems((param as BotRoute).hostId, bot, itemNumber ?? 0, itemEventId ?? '', initialTab ?? 'items'),
          onSwitchChat: (chat: BotConversation) => this.switchBotChat(name, param as BotRoute, chat) })
      } else if (name === 'home-bot-catalog') {
        HomeBotCatalogPage({ service: this.client, row: param as HomeBotRow, scrollPosition: this.botScroll,
          onBack: () => { this.paths.pop(); },
          onDetail: (routeName: string, routeParam: Object) => this.openDetail(routeName, routeParam) })
      } else if (name === 'agent-activity') {
        this.allActivity()
      } else if (name === 'bot-items') {
        BotDetailPage({ service: this.client, route: param as BotItemsRoute,
          onAutomations: (bot: DesktopBot) => this.openDetail('automations',
            new HostToolsRoute((param as BotItemsRoute).hostId, bot.id, bot.name)),
          onChat: (chat: BotConversation) => this.openBotItemChat(param as BotItemsRoute, chat),
          onBack: () => { this.paths.pop(); } })
      } else if (name === 'bot-groups') {
        BotGroupsPage({ service: this.client, hostId: (param as HostToolsRoute).hostId,
          onBack: () => { this.paths.pop(); } })
      } else if (name === 'automations') {
        AutomationsPage({ service: this.client, hostId: (param as HostToolsRoute).hostId,
          initialBotId: (param as HostToolsRoute).initialBotId,
          initialBotName: (param as HostToolsRoute).initialBotName,
          onBack: () => { this.paths.pop(); } })
      } else if (name === 'settings' && this.compact()) {
        SettingsPage({ service: this.client, onBack: () => { this.paths.pop(); },
          onDiagnostics: (id: string) => this.openDiagnostics(id) })
      } else if (this.compact()) {
        this.workspace(true)
      } else {
        DetailPlaceholder()
      }
    }.hideTitleBar(true).backgroundColor($r('app.color.orca_background'))
    .onShown(() => this.pageReturned())
  }

  @Builder
  desktopTitle() {
    Row() {
      Row() {
        Image($r('app.media.desktop_title_icon')).width(20).height(20).objectFit(ImageFit.Contain).accessibilityLevel('no')
        Text($r('app.string.app_name')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).margin({ left: 8 })
      }.height('100%').layoutWeight(1).padding({ left: 16, right: 12 })
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) {
          this.windowSafeArea()?.startTitleMove();
        }
      })
      Blank().width(this.metrics.desktopTitle?.rightInset ?? 0).hitTestBehavior(HitTestMode.None)
    }.width('100%').height(this.metrics.desktopTitle?.height ?? 0).hitTestBehavior(HitTestMode.Transparent)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
  }

  @Builder
  pageBody() {
    Row() {
      if (this.clientReady && this.client) {
        if (this.expanded()) {
          Column({ space: 4 }) {
            ActionIcon({ glyph: $r('sys.symbol.line_3_horizontal'), label: this.railExpanded ? localized($r('app.string.nav_collapse')) : localized($r('app.string.nav_expand')),
              action: () => this.railExpanded = !this.railExpanded })
            this.sideNavButton($r('app.string.nav_home'), 'feed', $r('app.media.nav_feed'))
            this.sideNavButton($r('app.string.nav_bots'), 'bot', $r('app.media.nav_bots'))
            this.sideNavButton($r('app.string.nav_agents'), 'agents', $r('app.media.nav_agents'))
            this.sideNavButton($r('app.string.nav_usage'), 'usage', $r('app.media.nav_usage'))
            this.sideNavButton($r('app.string.nav_automation'), 'automation', $r('app.media.nav_automation'))
            Blank()
            this.sideNavButton($r('app.string.nav_settings'), 'settings', $r('app.media.ui_settings'))
          }.width(this.railExpanded ? 168 : 72).height('100%').padding(8)
            .backgroundColor($r('app.color.orca_sidebar'))
            .border({ width: { right: 0.5 }, color: $r('app.color.orca_outline') })
        }
        if (!this.compact() && !this.fullWidthSection()) {
          this.wideList()
          this.listDivider()
        }
        Navigation(this.paths) {
          this.nativeRoot()
        }
        .hideTitleBar(true).mode(NavigationMode.Stack)
        .navDestination(this.destination).height('100%').layoutWeight(1)
        .onNavBarStateChange(visible => {
          if (visible) {
            this.pageReturned();
          }
        })
      } else {
        Notice({ title: this.clientFailed ? localized($r('app.string.home_hosts_failed')) : localized($r('app.string.home_hosts_loading')),
          detail: this.clientFailed ? localized($r('app.string.home_hosts_failed_hint')) : '' })
      }
    }.width('100%').layoutWeight(1)
    .bindSheet($$this.diagnosticsOpen, this.diagnosticsContent(), {
      height: SheetSize.LARGE, showClose: true, backgroundColor: $r('app.color.orca_grouped')
    })
    .bindSheet($$this.moreOpen, this.moreSheet(), {
      title: { title: localized($r('app.string.nav_more')) }, height: 220, showClose: true,
      preferType: SheetType.BOTTOM, blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark')
    })
  }

  @Builder
  agentFeedback() {
    if (this.agentProblem) {
      Notice({ title: this.agentProblem, action: localized($r('app.string.action_close')), onAction: () => this.agentProblem = '' })
        .constraintSize({ maxWidth: 460 }).backgroundColor($r('app.color.orca_panel')).borderRadius(12)
    } else if (this.agentNotices.length) {
      AgentNoticeBanner({ notice: this.agentNotices[0],
        onOpen: (notice: AgentNotice) => this.openAgent(notice, undefined, notice.time, true),
        onDismiss: (notice: AgentNotice) => this.agentFeed?.dismiss(notice.key)
      })
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
        .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM,
          SafeAreaEdge.START, SafeAreaEdge.END])
      Column() {
        if (this.metrics.desktopTitle) {
          this.desktopTitle()
        }
        this.pageBody()
        if (this.compact() && !this.metrics.keyboardVisible && !this.sheetOpen && !this.diagnosticsOpen &&
          (this.agentProblem || this.agentNotices.length)) {
          Column() {
            this.agentFeedback()
          }.width('100%').padding({ left: 12, right: 12, top: 6, bottom: 6 })
        }
      }.width('100%').height('100%').padding({ top: this.metrics.top, bottom: this.metrics.bottomSafeArea,
        left: this.metrics.left, right: this.metrics.right })
      if (!this.compact() && (this.agentProblem || (this.agentNotices.length && !this.sheetOpen && !this.diagnosticsOpen))) {
        Column() {
          this.agentFeedback()
        }.constraintSize({ maxWidth: 460 })
          .margin({ top: this.metrics.top + (this.metrics.desktopTitle?.height ?? 0) + 6, left: 12, right: 12 })
      }
      if (this.privacyChecked && !this.privacyAgreed) {
        PrivacyConsentPage({ onAgree: () => this.acceptPrivacy(), onDecline: () => this.declinePrivacy() })
      }
      if (this.locked && this.appLock) {
        AppLockPage({ appLock: this.appLock, onUnlocked: () => this.unlockCompleted() })
      }
    }
    .width('100%').height('100%')
    .onSizeChange(() => this.windowSafeArea()?.contentResized())
    .bindSheet($$this.sheetOpen, this.pairingContent(), {
      height: SheetSize.LARGE, showClose: true, backgroundColor: $r('app.color.orca_grouped'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.pairing) {
          action.dismiss();
        }
      },
      onDisappear: () => {
        this.pairingSeed = '';
        this.receivePairing();
        this.pageReturned();
      }
    })
  }
}

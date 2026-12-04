import { OrcaClientService } from '../app/OrcaClientService';
import { BotConversation, Worktree } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { BotConversationsPage, conversationTitle } from '../ui/BotConversationsPage';
import { ChatPane } from '../ui/ChatPane';
import { ActionIcon, Notice, PageTitle } from '../ui/Chrome';
import { HomePage } from '../ui/HomePage';
import { Drafts, SessionSelection } from '../ui/models/DetailState';
import { PairingSheet } from '../ui/PairingSheet';
import { SessionDetailPage } from '../ui/SessionDetailPage';
import { SettingsPage } from '../ui/SettingsPage';
import { WorkspaceFilters, WorkspaceListPage } from '../ui/WorkspaceListPage';
import { ThemeStore } from '../ui/theme/ThemeStore';
import { WindowMetrics, widthClass } from '../ui/theme/WindowLayout';

@Component
struct DetailPlaceholder {
  build() {
    Column({ space: 8 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.folder')).fontSize(28).fontColor([$r('app.color.orca_muted')])
      }.width(60).height(60).borderRadius(18).backgroundColor($r('app.color.orca_list_surface'))
        .margin({ bottom: 8 })
      Text('选择一个工作区或会话开始').fontSize(18).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).textAlign(TextAlign.Center)
      Text('从左侧选择最近活跃工作区，或打开一台电脑查看全部项目。')
        .fontSize(13).lineHeight(20).fontColor($r('app.color.orca_muted')).textAlign(TextAlign.Center)
        .constraintSize({ maxWidth: 300 })
    }.width('100%').height('100%').padding(24).justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.orca_background'))
  }
}

class SessionRoute {
  hostId: string;
  tree: Worktree;
  selection: SessionSelection = new SessionSelection();

  constructor(hostId: string, tree: Worktree) {
    this.hostId = hostId;
    this.tree = tree;
  }
}

class BotRoute {
  hostId: string;
  chat: BotConversation;

  constructor(hostId: string, chat: BotConversation) {
    this.hostId = hostId;
    this.chat = chat;
  }
}

@Component
struct BotDetail {
  @Require service?: OrcaClientService = undefined;
  @Require route?: BotRoute = undefined;
  onBack: () => void = () => {};
  @State private online: boolean = false;
  @State private epoch: number = 0;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      const snapshot = this.service!.getHostSnapshot(this.route!.hostId);
      this.epoch = snapshot?.connectionEpoch ?? 0;
      this.online = snapshot?.state === ConnectionState.Connected;
    });
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  build() {
    Column() {
      PageTitle({ title: conversationTitle(this.route!.chat), onBack: this.onBack })
      if (!this.online) {
        Notice({ title: '等待电脑连接', action: '重连',
          onAction: () => this.service!.connect(this.route!.hostId).catch(() => {}) })
      }
      ChatPane({ service: this.service, hostId: this.route!.hostId, sessionId: this.route!.chat.id, readOnly: true,
        online: this.online, connectionEpoch: this.epoch }).layoutWeight(1)
    }.width('100%').height('100%')
  }
}

@Entry({ useSharedStorage: true })
@Component
struct Index {
  @LocalStorageProp('clientReady') @Watch('clientAvailable') clientReady: boolean = false;
  @LocalStorageProp('clientFailed') clientFailed: boolean = false;
  @LocalStorageLink('pairingUri') @Watch('receivePairing') pairingUri: string = '';
  @LocalStorageProp('orcaWindow') private metrics: WindowMetrics = {
    width: 0, height: 0, top: 0, bottom: 0, left: 0, right: 0, bottomSafeArea: 0, keyboardVisible: false
  };
  @State private hostId: string = '';
  @State private selectedTree: string = '';
  @State private filters: WorkspaceFilters = new WorkspaceFilters();
  @State private botId: string = '';
  @State private phoneTab: number = 0;
  @State private section: string = 'feed';
  @State private settingsActive: boolean = false;
  @State private railExpanded: boolean = false;
  @State private preferredListWidth?: number = undefined;
  @State private sheetOpen: boolean = false;
  @State private pairing: boolean = false;
  @State private autoScan: boolean = false;
  @State private pairingSeed: string = '';
  @State private shown: number = 0;
  private readonly paths = new NavPathStack();
  private readonly drafts = new Drafts();
  private client?: OrcaClientService;
  private stopObserving?: () => void;
  private dragStartWidth: number = 0;

  aboutToAppear(): void {
    this.clientAvailable();
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  onPageShow(): void {
    this.pageReturned();
  }

  onBackPress(): boolean {
    if (this.sheetOpen) {
      if (!this.pairing) {
        this.sheetOpen = false;
      }
      return true;
    }
    if (!this.paths.size() && this.compact() && this.phoneTab !== 0) {
      this.phoneTab = 0;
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

  private listWidth(preferred: number | undefined = this.preferredListWidth): number {
    const railWidth = this.expanded() ? (this.railExpanded ? 168 : 72) : 0;
    const minDetail = this.expanded() ? 440 : 400;
    const maxList = this.expanded() ? 340 : 320;
    const minList = this.expanded() ? 256 : 248;
    const limit = Math.min(maxList, this.metrics.width - railWidth - minDetail - 0.5);
    return Math.max(minList, Math.min(limit, preferred ?? (this.expanded() ? 320 : 280)));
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
      this.receivePairing();
    }
  }

  private receivePairing(): void {
    if (this.client && this.pairingUri && !this.pairing) {
      this.pairingSeed = this.pairingUri;
      this.pairingUri = '';
      this.autoScan = false;
      this.sheetOpen = true;
    }
  }

  private pageReturned(): void {
    this.settingsActive = this.paths.getAllPathName().pop() === 'settings';
    this.shown++;
    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.syncBars();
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
    this.selectHost(host);
    this.selectedTree = '';
    this.section = 'workspace';
    this.settingsActive = false;
    if (!this.compact()) {
      this.paths.clear(false);
    }
    this.paths.pushPath({ name: 'workspace' }, this.compact());
  }

  private openTree(tree: Worktree): void {
    const current = this.paths.getAllPathName().pop() === 'session' ?
      this.paths.getParamByIndex(this.paths.size() - 1) as SessionRoute : undefined;
    if (current?.hostId === this.hostId && current.tree.id === tree.id) {
      return;
    }
    this.selectedTree = tree.id;
    this.openDetail('session', new SessionRoute(this.hostId, tree));
  }

  private openDetail(name: string, param?: Object): void {
    const top = this.paths.getAllPathName().pop();
    if (!this.compact() && top && top !== 'workspace') {
      this.paths.replacePath({ name, param }, false);
    } else if (top !== name || name === 'session' || name === 'bot-chat') {
      this.paths.pushPath({ name, param }, this.compact());
    }
  }

  private changeSection(section: string): void {
    if (section === 'settings') {
      this.openDetail('settings');
    } else {
      this.section = section;
      this.settingsActive = false;
      this.selectedTree = '';
      this.paths.clear(false);
      if (section === 'workspace') {
        this.paths.pushPath({ name: 'workspace' }, false);
      }
    }
  }

  private beginPairing(scan: boolean): void {
    this.autoScan = scan;
    this.sheetOpen = true;
  }

  @Builder
  pairingContent() {
    if (this.client) {
      PairingSheet({ service: this.client, seed: this.pairingSeed, startScan: this.autoScan, pairing: this.$pairing,
        onPaired: (host: HostProfile) => {
          this.sheetOpen = false;
          this.openHost(host);
        }
      })
    }
  }

  @Builder
  feed() {
    HomePage({ service: this.client, shown: this.shown, wide: !this.compact(),
      onAdd: (scan: boolean) => this.beginPairing(scan),
      onSettings: () => this.openDetail('settings'), onOpen: (host: HostProfile) => this.openHost(host),
      onRecent: (host: HostProfile, tree: Worktree) => {
        this.selectHost(host);
        this.openTree(tree);
      }
    })
  }

  @Builder
  bots(active: boolean) {
    BotConversationsPage({ service: this.client, hostId: this.hostId, active, wide: !this.compact(), botId: this.$botId,
      onSwitchHost: (host: HostProfile) => this.selectHost(host),
      onOpen: (chat: BotConversation) => this.openDetail('bot-chat', new BotRoute(this.hostId, chat))
    })
  }

  @Builder
  workspace(back: boolean) {
    WorkspaceListPage({ service: this.client, hostId: this.hostId, filters: this.filters, shown: this.shown,
      showBack: back, selectedWorktree: this.selectedTree, onBack: () => { this.paths.pop(); },
      wide: !this.compact(),
      onSwitchHost: (host: HostProfile) => {
        if (this.hostId !== host.hostId) {
          this.selectHost(host);
          this.selectedTree = '';
          if (!back) {
            this.paths.popToName('workspace', false);
          }
        }
      },
      onOpen: (tree: Worktree) => this.openTree(tree)
    })
  }

  @Builder
  phoneTabIcon(title: string, glyph: Resource, selected: boolean) {
    Column({ space: 2 }) {
      SymbolGlyph(glyph).fontSize(22)
        .fontColor([selected ? $r('app.color.orca_accent') : $r('app.color.orca_muted')])
      Text(title).fontSize(12).fontColor(selected ? $r('app.color.orca_accent') : $r('app.color.orca_muted'))
    }.width('100%').height(52).justifyContent(FlexAlign.Center).accessibilityText(title)
  }

  @Builder
  sideNavButton(title: string, section: string, glyph: Resource, selected: boolean) {
    Button({ type: ButtonType.Normal }) {
      if (this.railExpanded) {
        Row({ space: 8 }) {
          SymbolGlyph(glyph).fontSize(22)
            .fontColor([selected ? $r('app.color.orca_rail_active') : $r('app.color.orca_muted')])
          Text(title).fontSize(15).fontColor(selected ? $r('app.color.orca_rail_active') : $r('app.color.orca_ink'))
        }.width('100%')
      } else {
        Column({ space: 3 }) {
          SymbolGlyph(glyph).fontSize(22)
            .fontColor([selected ? $r('app.color.orca_rail_active') : $r('app.color.orca_muted')])
          Text(title).fontSize(11).fontWeight(selected ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(selected ? $r('app.color.orca_rail_active') : $r('app.color.orca_muted'))
        }
      }
    }
    .width('100%').height(this.railExpanded ? 48 : 54).padding(8).borderRadius(10).accessibilityText(title)
    .backgroundColor(selected ? $r('app.color.orca_rail_selection') : Color.Transparent)
    .onClick(() => this.changeSection(section))
  }

  @Builder
  smallNavButton(title: string, section: string, selected: boolean) {
    Button(title, { type: ButtonType.Normal }).height(48).layoutWeight(1).fontSize(13)
      .padding(0).fontColor(selected ? $r('app.color.orca_rail_active') : $r('app.color.orca_muted'))
      .backgroundColor(selected ? $r('app.color.orca_rail_selection') : Color.Transparent)
      .onClick(() => this.changeSection(section))
  }

  @Builder
  nativeRoot() {
    if (this.compact()) {
      Tabs({ barPosition: BarPosition.End, index: this.phoneTab }) {
        TabContent() { this.feed() }
          .tabBar(this.phoneTabIcon('首页', $r('sys.symbol.house'), this.phoneTab === 0))
        TabContent() { this.bots(this.phoneTab === 1) }
          .tabBar(this.phoneTabIcon('Bot', $r('sys.symbol.message'), this.phoneTab === 1))
      }.barHeight(52).barBackgroundColor($r('app.color.orca_background')).scrollable(false)
      .height('100%').width('100%').onChange(index => {
        this.phoneTab = index;
        this.section = index === 1 ? 'bot' : 'feed';
      })
    } else {
      DetailPlaceholder()
    }
  }

  @Builder
  wideList() {
    Column() {
      if (!this.expanded()) {
        Row() {
          this.smallNavButton('首页', 'feed', this.section === 'feed' && !this.settingsActive)
          this.smallNavButton('工作区', 'workspace', this.section === 'workspace' && !this.settingsActive)
          this.smallNavButton('Bot', 'bot', this.section === 'bot' && !this.settingsActive)
          this.smallNavButton('设置', 'settings', this.settingsActive)
        }.width('100%').height(48).backgroundColor($r('app.color.orca_sidebar'))
      }
      Column() {
        if (this.settingsActive) {
          SettingsPage({ service: this.client, wide: true })
        } else if (this.section === 'workspace') {
          this.workspace(false)
        } else if (this.section === 'bot') {
          this.bots(true)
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
          onBack: () => { this.paths.pop(); } })
      } else if (name === 'bot-chat') {
        BotDetail({ service: this.client, route: param as BotRoute, onBack: () => { this.paths.pop(); } })
      } else if (name === 'settings' && this.compact()) {
        SettingsPage({ service: this.client, onBack: () => { this.paths.pop(); } })
      } else if (this.compact()) {
        this.workspace(true)
      } else {
        DetailPlaceholder()
      }
    }.hideTitleBar(true).backgroundColor($r('app.color.orca_background'))
    .onShown(() => {
      if (name === 'workspace') {
        this.selectedTree = '';
      }
      this.pageReturned();
    })
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
        .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM,
          SafeAreaEdge.START, SafeAreaEdge.END])
      Row() {
        if (this.clientReady && this.client) {
          if (this.expanded()) {
            Column({ space: 4 }) {
              ActionIcon({ glyph: $r('sys.symbol.line_3_horizontal'), label: this.railExpanded ? '收起导航' : '展开导航',
                action: () => this.railExpanded = !this.railExpanded })
              this.sideNavButton('首页', 'feed', $r('sys.symbol.house'), this.section === 'feed' && !this.settingsActive)
              this.sideNavButton('工作区', 'workspace', $r('sys.symbol.folder'),
                this.section === 'workspace' && !this.settingsActive)
              this.sideNavButton('Bot', 'bot', $r('sys.symbol.message'), this.section === 'bot' && !this.settingsActive)
              Blank()
              this.sideNavButton('设置', 'settings', $r('sys.symbol.gearshape'), this.settingsActive)
            }.width(this.railExpanded ? 168 : 72).height('100%').padding(8)
              .backgroundColor($r('app.color.orca_sidebar'))
              .border({ width: { right: 0.5 }, color: $r('app.color.orca_outline') })
          }
          if (!this.compact()) {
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
          Notice({ title: this.clientFailed ? '无法读取电脑列表' : '正在读取电脑列表…',
            detail: this.clientFailed ? '请退出并重新打开应用。' : '' })
        }
      }
      .width('100%').height('100%')
      .padding({ top: this.metrics.top, bottom: this.metrics.bottomSafeArea,
        left: this.metrics.left, right: this.metrics.right })
    }
    .width('100%').height('100%')
    .bindSheet($$this.sheetOpen, this.pairingContent(), {
      height: SheetSize.LARGE, showClose: true, backgroundColor: $r('app.color.orca_grouped'),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.pairing) {
          action.dismiss();
        }
      },
      onDisappear: () => {
        this.autoScan = false;
        this.pairingSeed = '';
        this.receivePairing();
        this.pageReturned();
      }
    })
  }
}

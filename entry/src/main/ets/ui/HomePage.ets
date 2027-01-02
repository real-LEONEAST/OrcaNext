import { BotSyncChange, SharedNeedsYou } from '../app/BotItemCounts';
import { HomeBotHost, HomeBotRow, HomeBots } from '../app/HomeBots';
import { BotViewport, HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { affectsBot, ReadChange, ReadChanges } from '../app/ViewedActivity';
import { AgentActivityRow } from '../rpc/AgentActivity';
import { ConnectionState } from '../session/HostSession';
import { HomePinState } from '../storage/HomeBotPins';
import { HostProfile } from '../storage/HostStores';
import { SectionHeader, actionFocus } from './Chrome';
import { BotCreateSheet } from './BotCreateSheet';
import { createTargets } from './models/BotCreateTargets';
import { surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { ActiveConversationRow } from './AgentFeedSection';
import { FloatingSearchBar } from './FloatingSearchBar';
import { watchHomePins } from './HomeBotList';
import { HomeBotStrip } from './HomeBotStrip';
import { IconButton, UiIcon } from './IconControls';
import {
  filterAgentSessions,
  homeCompactBottomPadding,
  hostSemanticStatus,
  hostSummarySubtitle,
  withGestureBottom
} from './models/Batch1Polish';
import { homeBotStrip, StripItem } from './models/HomeBotStrip';
import {
  hasPendingHostConnection, resolveHostActiveCount, resolveTotalActiveCount, showActivitySkeleton
} from './models/HomeFeedSkeleton';
import { localized } from './models/Localized';
import { connectionLabel, friendlyError, transportLabel, hostConnectionDisplay, visibleConnectionError } from './models/Presentation';
import { PairingSheet } from './PairingSheet';
import {
  DIVIDER_INSET_ICON,
  GroupedCard,
  GroupedDivider
} from './primitives/GroupedCard';
import { SemanticStatusDot } from './primitives/StatusIndicator';
import { PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import {
  HOME_TITLE,
  ROW_SUBTITLE,
  ROW_TITLE_MEDIUM,
  SECTION_HEADER,
  lineHeightFp
} from './theme/Typography';

@Component
export struct HostRow {
  @Require service?: OrcaClientService = undefined;
  @Require @Prop host: HostSnapshot;
  @Prop settings: boolean = false;
  @Prop activeCount: number = 0;
  onOpen: (profile: HostProfile) => void = () => {};
  onPairAgain: (id: string) => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  @State private problem: string = '';

  private async manage(action: () => Promise<Object | void>): Promise<void> {
    this.problem = '';
    try {
      await action();
    } catch (error) {
      this.problem = friendlyError(error as Error, '操作未完成，请重试。');
    }
  }

  private confirmRemoval(): void {
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.host_delete_title')),
      message: localized($r('app.string.host_delete_message')),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.action_delete')), fontColor: $r('app.color.orca_danger'),
        action: () => this.manage(() => this.service!.removeHost(this.host.profile.hostId)) }
    });
  }

  private actions(): MenuElement[] {
    const id = this.host.profile.hostId;
    const actions: MenuElement[] = [];
    if (this.host.profile.relay) {
      actions.push({ value: localized($r('app.string.host_connect_auto')), action: () =>
        this.manage(() => this.service!.setTransportPreference(id, 'auto')) });
    }
    actions.push({ value: localized($r('app.string.host_connect_lan')), action: () =>
      this.manage(() => this.service!.setTransportPreference(id, 'lan')) });
    if (this.host.profile.relay) {
      actions.push({ value: localized($r('app.string.host_connect_relay')), action: () =>
        this.manage(() => this.service!.setTransportPreference(id, 'relay')) });
    }
    actions.push({ value: localized($r('app.string.host_connect_diagnostics')), action: () => this.onDiagnostics(id) });
    actions.push({ value: localized($r('app.string.host_reconnect')), action: () => this.manage(() => this.service!.reconnectHost(id)) });
    if (this.host.state !== ConnectionState.Idle) {
      actions.push({ value: localized($r('app.string.host_disconnect')), action: () => this.service!.disconnectHost(id) });
    }
    actions.push({ value: localized($r('app.string.host_delete')), action: () => this.confirmRemoval() });
    return actions;
  }

  private summarySubtitle(): string {
    return hostSummarySubtitle(
      this.host.state,
      this.activeCount,
      connectionLabel(this.host.state, this.host.connectionTransport)
    );
  }

  private showFault(): boolean {
    return this.faultText().length > 0;
  }

  private faultText(): string {
    return visibleConnectionError(this.host, localized($r('app.string.ws_connect_failed')));
  }

  private faultWarning(): boolean {
    return this.host.fault?.warning === true;
  }

  private faultNeedsPairing(): boolean {
    return this.showFault() && this.host.fault?.action === 'pair';
  }

  build() {
    Column() {
      if (this.settings) {
        Row({ space: 8 }) {
          Row({ space: 10 }) {
            SemanticStatusDot({ status: hostSemanticStatus(this.host.state), dotSize: 8 })
            Text(this.host.profile.name)
              .fontSize(ROW_TITLE_MEDIUM.fontSize)
              .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text(transportLabel(this.host.transportPreference))
              .fontSize(ROW_SUBTITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_secondary'))
          }.constraintSize({ minHeight: 56 }).layoutWeight(1).padding({ left: 16, top: 8, bottom: 8 })
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 19, tint: $r('app.color.orca_ink') })
          }.width(46).height(46).padding(0).borderRadius(23).backgroundColor(Color.Transparent)
            .accessibilityText(this.host.profile.name + ' · ' + localized($r('app.string.host_actions')))
            .bindMenu(this.actions())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        }.width('100%').alignItems(VerticalAlign.Center)
      } else {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 12 }) {
            Stack({ alignContent: Alignment.Center }) {
              SemanticStatusDot({ status: hostSemanticStatus(this.host.state), dotSize: 9 })
            }.width(16).height(21).flexShrink(0)
            Column({ space: 3 }) {
              Text(this.host.profile.name)
                .fontSize(ROW_TITLE_MEDIUM.fontSize)
                .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_ink'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.summarySubtitle())
                .fontSize(ROW_SUBTITLE.fontSize)
                .lineHeight(lineHeightFp(ROW_SUBTITLE))
                .fontColor($r('app.color.orca_secondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_muted') })
          }.width('100%').alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .constraintSize({ minHeight: 62 })
        .padding({ left: 16, right: 14, top: 11, bottom: 11 })
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent)
        .accessibilityText(this.host.profile.name + ' · ' +
          connectionLabel(this.host.state, this.host.connectionTransport) + ' · ' +
          localized($r('app.string.host_open_workspace')))
        .onClick(() => this.onOpen(this.host.profile))
        .bindContextMenu(this.hostContextMenu(), ResponseType.LongPress)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      }
      if (this.showFault()) {
        Text(this.faultText())
          .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
          .fontColor(this.faultWarning() ? $r('app.color.orca_secondary') : $r('app.color.orca_danger'))
          .padding({ left: 16, right: 16, bottom: 8 })
        if (this.faultNeedsPairing()) {
          Button(localized($r('app.string.pairing_again')), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .onClick(() => this.onPairAgain(this.host.profile.hostId)).focusBox(actionFocus())
        }
      }
      if (this.problem && !this.showFault() && !hostConnectionDisplay(this.host).suppressError) {
        Text(this.problem).fontSize(13).fontColor($r('app.color.orca_danger')).padding({ left: 16, bottom: 8 })
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  private hostContextMenu() {
    Menu() {
      ForEach(this.actions(), (item: MenuElement, index: number) => {
        MenuItem({ content: item.value }).onClick(() => item.action())
      }, (_item: MenuElement, index: number) => index.toString())
    }
  }
}

@Component
export struct HomePage {
  viewport?: BotViewport;
  @Prop selectedBotId: string = '';
  @Prop selectedHostId: string = '';
  @Require service?: OrcaClientService = undefined;
  readChanges?: ReadChanges;
  private stopReads?: () => void;
  @Prop @Watch('visibilityChanged') inactive: boolean = false;
  @Prop @Watch('shownChanged') shown: number = 0;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @Prop @Watch('rebuildStrip') agentRows: AgentActivityRow[] = [];
  @Prop @Watch('rebuildStrip') stripAgentRows?: AgentActivityRow[] = undefined;
  @Prop activeRows: AgentActivityRow[] = [];
  @Prop hostActiveCounts: Record<string, number> = {};
  @Prop activeTotalCount: number = 0;
  @Prop feedSettled: boolean = false;
  @Link pairing: boolean;
  onAdd: () => void = () => {};
  onPairAgain: (id: string) => void = () => {};
  onOpen: (host: HostProfile) => void = () => {};
  onPaired: (host: HostProfile) => void = () => {};
  onBotOpen: (row: HomeBotRow) => void = () => {};
  onGroupOpen?: (hostId: string, groupId: string) => void;
  onAllBots: () => void = () => {};
  onAgentOpen: (row: AgentActivityRow) => void = () => {};
  onAllActivity: () => void = () => {};
  onWorkspace: () => void = () => {};
  onSideChat: (row: HomeBotRow, epoch: number) => void = () => {};
  @State private query: string = '';
  @State private startOpen: boolean = false;
  @State private creatingBot: boolean = false;
  @StorageProp('orcaLastSentBot') private lastSentBot: string = '';
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  private createBusy = false;
  private afterStart?: 'bot' | 'workspace';
  onSettings: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  @Prop @Watch('syncCounts') sharedNeedsYou: SharedNeedsYou = {};
  @Prop @Watch('syncChats') chatRefreshSignal?: BotSyncChange = undefined;
  onOpenTasks: (() => void) | undefined = undefined;
  onRefresh?: () => Promise<void> | void;
  @State private pullRefreshing: boolean = false;
  @State private hosts: HostSnapshot[] = [];
  @State private stripItems: StripItem[] = [];
  @State private catalogReady: boolean = false;
  @State private botHosts: HomeBotHost[] = [];
  private pins: HomePinState = { keys: [], folded: [] };
  private stopPins?: () => void;
  @State private showFirstPairing: boolean = false;
  @State private showPairingCode: boolean = false;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  private botCatalog?: HomeBots;
  @State private catalogRows: HomeBotRow[] = [];
  private stopObserving?: () => void;
  private refreshPending = false;
  private stripPending = false;
  private pullTimer = -1;
  private pullGeneration = 0;

  aboutToAppear(): void {
    this.stopPins = watchHomePins(this.getUIContext(), state => {
      this.pins = state;
      this.rebuildStrip();
    });
    let initialized = false;
    this.botCatalog = new HomeBots(this.service!, (rows, hosts, settled) => {
      if (!initialized) return;
      this.catalogRows = rows;
      this.botHosts = hosts;
      // Saved computers can still be connecting when the first host snapshot arrives.
      if (rows.length || hosts.some(host => host.groups.length && host.lastSyncedAt) ||
        (settled && !this.hosts.some(host => host.state === ConnectionState.Connecting))) {
        this.catalogReady = true;
      }
      this.rebuildStrip();
    });
    // Seeding counts publishes an empty catalog before the first host snapshot.
    this.syncCounts();
    initialized = true;
    this.stopObserving = this.service!.observeHosts(() => {
      this.hosts = this.service!.listHostSnapshots();
      if (!this.hosts.length && !this.showFirstPairing) {
        this.showPairingCode = false;
        this.showFirstPairing = true;
      }
      if (this.inactive) this.refreshPending = true;
      else this.botCatalog?.sync(this.hosts, false, true, !!this.onGroupOpen, true, undefined,
        this.viewport?.options(this.selectedBotId, this.selectedHostId));
    });
    this.stopReads = this.readChanges?.observe(change => this.refreshRead(change));
  }

  aboutToDisappear(): void {
    this.viewport?.clear();
    this.stopPins?.();
    this.stopReads?.();
    this.stopObserving?.();
    this.botCatalog?.stop();
    this.botCatalog = undefined;
  }

  private botVisibility(hostId: string, botId: string, visible: boolean): void {
    if (!this.botCatalog || !this.service) return;
    this.viewport?.change(hostId, botId, visible, this.selectedBotId, this.botCatalog, this.service,
      () => !this.inactive && !!this.botCatalog, this.selectedHostId);
  }

  private refreshRead(change: ReadChange): void {
    if (!this.botCatalog) return;
    if (this.inactive) {
      this.refreshPending = true;
      return;
    }
    const host = this.hosts.find(row => row.profile.hostId === change.hostId);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== change.epoch) return;
    const ids = this.catalogRows.filter(row => affectsBot(change, row.hostId, row.bot)).map(row => row.bot.id);
    if (ids.length) {
      this.botCatalog.refreshLive(change.hostId, ids);
    }
  }

  private syncCounts(): void {
    this.botCatalog?.setSharedNeedsYou(this.sharedNeedsYou);
  }

  private syncChats(): void {
    const change = this.chatRefreshSignal;
    if (!change || !this.botCatalog) return;
    if (this.inactive) {
      this.refreshPending = true;
      return;
    }
    const host = this.hosts.find(row => row.profile.hostId === change.hostId);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== change.epoch) return;
    if (change.catalog) {
      this.botCatalog.sync(this.hosts, true, true, !!this.onGroupOpen, true, change.hostId,
        this.viewport?.options(this.selectedBotId, this.selectedHostId));
    } else if (!change.chatBotIds || change.chatBotIds.length) {
      this.botCatalog.refreshLive(change.hostId, change.chatBotIds);
    }
  }

  private shownChanged(): void {
    if (this.inactive) {
      this.refreshPending = true;
      return;
    }
    if (this.refreshPending || !this.catalogReady || this.botHosts.some(host => host.stale)) {
      this.refreshBots();
    } else {
      this.botCatalog?.sync(this.hosts, false, true, !!this.onGroupOpen, true, undefined,
        this.viewport?.options(this.selectedBotId, this.selectedHostId));
    }
  }

  private refreshBots(): void {
    if (this.inactive) {
      this.refreshPending = true;
      return;
    }
    this.refreshPending = false;
    this.botCatalog?.sync(this.hosts, true, true, !!this.onGroupOpen, true, undefined,
      this.viewport?.options(this.selectedBotId, this.selectedHostId));
  }

  private visibilityChanged(): void {
    if (this.inactive) return;
    if (this.refreshPending) this.refreshBots();
    if (this.stripPending) this.rebuildStrip();
  }

  private finishPullRefresh(): void {
    if (this.pullTimer !== -1) {
      clearTimeout(this.pullTimer);
      this.pullTimer = -1;
    }
    this.pullRefreshing = false;
  }

  private async runPullRefresh(): Promise<void> {
    this.pullRefreshing = true;
    const generation = ++this.pullGeneration;
    if (this.pullTimer !== -1) {
      clearTimeout(this.pullTimer);
    }
    this.pullTimer = setTimeout(() => {
      if (this.pullGeneration === generation) {
        this.pullTimer = -1;
        this.pullRefreshing = false;
      }
    }, 10000);
    try {
      if (this.inactive) {
        this.refreshPending = true;
        try {
          await this.onRefresh?.();
        } catch {
        }
        return;
      }
      this.refreshPending = false;
      try {
        this.botCatalog?.sync(this.hosts, true, true, !!this.onGroupOpen, true, undefined,
          this.viewport?.options(this.selectedBotId, this.selectedHostId));
      } catch {
      }
      try {
        await this.onRefresh?.();
      } catch {
      }
      const reads: Promise<void>[] = [];
      for (const host of this.hosts) {
        const request = this.botCatalog?.listingFor(host.profile.hostId);
        if (request) {
          reads.push(request.then(() => {}, () => {}));
        }
      }
      await Promise.all(reads);
    } finally {
      if (this.pullGeneration === generation) {
        this.finishPullRefresh();
      }
    }
  }

  private rebuildStrip(): void {
    this.stripPending = this.inactive;
    if (this.inactive) return;
    const offline = new Set(this.hosts.filter(host => host.state !== ConnectionState.Connected)
      .map(host => host.profile.hostId));
    this.botHosts.filter(host => host.stale).forEach(host => offline.add(host.hostId));
    this.stripItems = homeBotStrip(this.catalogRows, this.botHosts,
      this.stripAgentRows ?? this.agentRows, this.pins, offline);
  }

  private showReadOnlyHint(): boolean {
    return this.stripItems.length > 0 && this.botHosts.some(host =>
      !host.syncing && (host.stale || (host.groupsStale === true && host.groups.length > 0)));
  }

  private openStripItem(key: string): void {
    const item = this.stripItems.find(current => current.key === key);
    const host = this.botHosts.find(value => value.hostId === item?.hostId);
    if (item?.row?.stale || (!item?.row && host?.groupsStale)) return;
    if (item?.row) {
      this.onBotOpen(item.row);
    } else if (item) {
      this.onGroupOpen?.(item.hostId, item.id);
    }
  }

  private addComputer(): void {
    if (this.showFirstPairing) {
      this.showPairingCode = true;
    } else {
      this.onAdd();
    }
  }

  private online(): boolean {
    return this.hosts.some(host => host.state === ConnectionState.Connected);
  }

  private sideChats(): HomeBotRow[] {
    const rows = this.catalogRows.filter(row => !row.stale && !row.bot.paused &&
      this.botHosts.some(host => host.hostId === row.hostId && host.creation?.mobile));
    const recent = rows.findIndex(row => row.key === this.lastSentBot);
    if (recent > 0) rows.unshift(rows.splice(recent, 1)[0]);
    return rows;
  }

  private start(): void {
    if (!this.online()) return;
    if (!this.sideChats().length) {
      this.onWorkspace();
      return;
    }
    this.afterStart = undefined;
    this.startOpen = true;
  }

  private sideChatLabel(row: HomeBotRow): string {
    const duplicate = this.botHosts.some(host => host.hostName === row.hostName && host.hostId !== row.hostId);
    const prefix = row.key === this.lastSentBot ? localized($r('app.string.bot_recent_chat')) + ' · ' : '';
    return prefix + row.bot.name + ' · ' + row.hostName + (duplicate ? ' · ' + row.hostId.slice(-6) : '');
  }

  private startSideChat(row: HomeBotRow): void {
    const target = this.botHosts.find(host => host.hostId === row.hostId)?.creation;
    const current = this.sideChats().find(item => item.key === row.key);
    if (!this.startOpen || !current || !target?.mobile) return;
    this.startOpen = false;
    this.onSideChat(current, target.epoch);
  }

  private matchingAgents(): AgentActivityRow[] {
    return filterAgentSessions(this.agentRows, '', this.query, 'recent');
  }

  private matchingBots(): StripItem[] {
    const term = this.query.trim().toLowerCase();
    return this.stripItems.filter(item => [item.name, item.source, item.row?.preview ?? '']
      .join(' ').toLowerCase().includes(term));
  }

  private matchingHosts(): HostSnapshot[] {
    return this.hosts.filter(host => host.profile.name.toLowerCase().includes(this.query.trim().toLowerCase()));
  }

  @Builder
  private startButton(label: string, action: () => void, preferred: boolean = false) {
    Button(label, { type: ButtonType.Normal }).width('100%').constraintSize({ minHeight: 52 })
      .borderRadius(RADIUS.control).fontColor(preferred ? $r('app.color.orca_on_primary') : $r('app.color.orca_ink'))
      .backgroundColor(preferred ? $r('app.color.orca_accent') : $r('app.color.orca_raised'))
      .defaultFocus(preferred).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).onClick(action)
  }

  @Builder
  private startSheet() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.online()) {
          this.startButton(localized($r('app.string.ws_new')), () => {
            this.afterStart = 'workspace';
            this.startOpen = false;
          })
        }
        if (createTargets(this.botHosts, 'bot').length) {
          this.startButton(localized($r('app.string.bot_create_new')), () => {
            this.afterStart = 'bot';
            this.startOpen = false;
          })
        }
        if (this.sideChats().length) {
          Text($r('app.string.home_start_side')).fontSize(14).fontColor($r('app.color.orca_secondary'))
          ForEach(this.sideChats(), (row: HomeBotRow) => {
            this.startButton(this.sideChatLabel(row), () => this.startSideChat(row), row.key === this.lastSentBot)
          }, (row: HomeBotRow) => JSON.stringify([row.key, row.bot.name, row.hostName, row.key === this.lastSentBot]))
        }
      }.width('100%').constraintSize({ maxWidth: 640 }).padding(SCREEN_INSET)
        .alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  private createBotSheet() {
    BotCreateSheet({ service: this.service, hosts: this.botHosts, onCancel: () => this.creatingBot = false,
      onBusy: (busy: boolean) => this.createBusy = busy,
      onCreated: (row: HomeBotRow) => {
        this.creatingBot = false;
        this.refreshBots();
        this.onBotOpen(row);
      } })
  }

  @Builder
  private searchResults() {
    Column({ space: 10 }) {
      if (this.matchingBots().length) {
        HomeBotStrip({ items: this.matchingBots(), loaded: true, paused: this.inactive, service: this.service,
          onBotVisibility: (host, bot, visible) => this.botVisibility(host, bot, visible),
          onOpen: (key: string) => this.openStripItem(key) })
      }
      if (this.matchingAgents().length) {
        GroupedCard() {
          ForEach(this.matchingAgents().map(row => row.key), (key: string) => {
            ActiveConversationRow({ row: this.agentRows.find(row => row.key === key)!, paused: this.inactive,
              onOpen: (target: AgentActivityRow) => this.openAgent(target) })
          }, (key: string) => key)
        }
      }
      if (this.matchingHosts().length) {
        GroupedCard() {
          ForEach(this.matchingHosts(), (host: HostSnapshot) => {
            HostRow({ host, service: this.service, onOpen: this.onOpen, onPairAgain: this.onPairAgain,
              onDiagnostics: this.onDiagnostics, activeCount: this.activeCountForHost(host.profile.hostId) })
          }, (host: HostSnapshot) => JSON.stringify([host.profile.hostId, host.state, host.profile.name]))
        }
      }
      if (!this.matchingHosts().length && !this.matchingAgents().length && !this.matchingBots().length) {
        Text($r('app.string.home_search_empty')).fontSize(14).fontColor($r('app.color.orca_muted'))
      }
    }.width('100%').padding(SCREEN_INSET)
  }

  private openAgent(row: AgentActivityRow): void {
    if (row.paneKey && row.status !== 'unverifiable') this.onAgentOpen(row);
  }

  private anyHostLoading(): boolean {
    return hasPendingHostConnection(this.hosts.map(host => host.state));
  }

  private activeCountForHost(hostId: string): number {
    return resolveHostActiveCount(hostId, this.hostActiveCounts, this.agentRows);
  }

  @Builder
  private activitySkeletonRow(index: number) {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Row().width(10).height(10).borderRadius(5).backgroundColor($r('app.color.orca_skeleton'))
      }.width(18).height(21).flexShrink(0)
      Column({ space: 8 }) {
        Blank().width(index % 2 === 0 ? '68%' : '56%').height(13).borderRadius(6.5)
          .backgroundColor($r('app.color.orca_skeleton'))
        Blank().width(index % 2 === 0 ? '42%' : '34%').height(10).borderRadius(5)
          .backgroundColor($r('app.color.orca_skeleton'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .constraintSize({ minHeight: 74 })
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Center)
    .accessibilityLevel('no-hide-descendants')
  }

  @Builder
  sectionAction(label: string, action: () => void) {
    Button(label, { type: ButtonType.Normal }).constraintSize({ minHeight: 44 }).fontSize(SECTION_HEADER.fontSize)
      .fontWeight(FontWeight.Medium)
      .padding({ left: 8, right: 8 }).borderRadius(RADIUS.control).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
      .onClick(action).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  build() {
    Column() {
      Row() {
        Text($r('app.string.nav_activity'))
          .fontSize(HOME_TITLE.fontSize)
          .lineHeight(lineHeightFp(HOME_TITLE))
          .fontWeight(HOME_TITLE.fontWeight)
          .letterSpacing(HOME_TITLE.letterSpacing)
          .fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
          .padding({ left: SCREEN_INSET })
        IconButton({ glyph: $r('app.media.ui_settings'), label: localized($r('app.string.action_settings')), action: this.onSettings })
      }.height(56).width('100%').padding({ right: 8 }).alignItems(VerticalAlign.Center)
        // Keep the creation form on a separate target so no system title survives the transition.
        .bindSheet($$this.creatingBot, this.createBotSheet(), {
          height: SheetSize.LARGE, showClose: false, preferType: SheetType.BOTTOM,
          blurStyle: surfaceSheetBlurStyle(), backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
          onWillDismiss: (action: DismissSheetAction) => { if (!this.createBusy) action.dismiss(); }
        })
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle'))
      }
      if (this.showFirstPairing) {
        Column() {
          PairingSheet({ service: this.service, inline: true, showInput: this.showPairingCode, pairing: this.$pairing,
            onPaired: (host: HostProfile) => {
              this.showFirstPairing = false;
              this.onPaired(host);
            }
          }).layoutWeight(1)
          // Relay setup can fail after the computer is saved. Keep the pairing error on screen until the user leaves it.
          if (this.hosts.length && !this.pairing) {
            Row() {
              this.sectionAction(localized($r('app.string.pairing_back_hosts')), () => this.showFirstPairing = false)
            }.padding({ top: 6, bottom: 10 })
          }
        }.width('100%').layoutWeight(1)
          .padding({ bottom: withGestureBottom(this.bottomInset, this.gestureBottom, this.keyboardVisible) })
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          Refresh({ refreshing: $$this.pullRefreshing }) {
            Scroll() {
              Column() {
              if (this.query.trim()) {
                this.searchResults()
              } else {
                if (this.catalogReady && !this.stripItems.length && this.botHosts.some(host => host.stale && !host.syncing)) {
                  Text($r('app.string.cache_sync_unavailable')).fontSize(12).fontColor($r('app.color.orca_muted'))
                    .padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 4 })
                } else if (this.showReadOnlyHint()) {
                  Text($r('app.string.cache_sync_read_only')).fontSize(12).fontColor($r('app.color.orca_muted'))
                    .padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 4 })
                }
                if (!this.catalogReady || this.stripItems.length) {
                  HomeBotStrip({ items: this.stripItems, loaded: this.catalogReady || this.stripItems.length > 0,
                    onBotVisibility: (host, bot, visible) => this.botVisibility(host, bot, visible),
                    paused: this.inactive, service: this.service,
                    onOpen: (key: string) => this.openStripItem(key) })
                }
                Column() {
                  if (this.onOpenTasks) {
                    Column() {
                      GroupedCard() {
                        Button({ type: ButtonType.Normal }) {
                          Row({ space: 12 }) {
                            Stack({ alignContent: Alignment.Center }) {
                              UiIcon({ glyph: $r('app.media.ui_list_checks'), iconSize: 19, tint: $r('app.color.orca_accent') })
                            }.width(20).height(22).flexShrink(0)
                            Column({ space: 2 }) {
                              Text($r('app.string.nav_tasks'))
                                .fontSize(ROW_TITLE_MEDIUM.fontSize)
                                .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                                .fontWeight(FontWeight.Medium)
                                .fontColor($r('app.color.orca_ink'))
                                .width('100%')
                              Text($r('app.string.home_tasks_hint'))
                                .fontSize(ROW_SUBTITLE.fontSize)
                                .lineHeight(lineHeightFp(ROW_SUBTITLE))
                                .fontColor($r('app.color.orca_muted'))
                                .width('100%')
                            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                            SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14)
                              .fontColor([$r('app.color.orca_muted')]).accessibilityLevel('no')
                          }.width('100%').alignItems(VerticalAlign.Center)
                        }
                        .width('100%')
                        .constraintSize({ minHeight: 62 })
                        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                        .borderRadius(RADIUS.control)
                        .backgroundColor(Color.Transparent)
                        .focusBox(actionFocus())
                        .hoverEffect(HoverEffect.Highlight)
                        .stateStyles({
                          pressed: {
                            .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
                            .opacity(PRESS_OPACITY)
                          },
                          normal: { .scale({ x: 1, y: 1 }).opacity(1) }
                        })
                        .accessibilityText($r('app.string.nav_tasks'))
                        .onClick(() => {
                          if (this.onOpenTasks) {
                            this.onOpenTasks();
                          }
                        })
                      }
                    }
                    .width('100%')
                    .margin({ bottom: 12 })
                  }
                  if (this.activeRows.length) {
                    SectionHeader({
                      title: localized($r('app.string.home_active')),
                      count: resolveTotalActiveCount(this.activeTotalCount, this.activeRows, this.agentRows),
                      actionLabel: localized($r('app.string.home_view_all_activity')),
                      onAction: this.onAllActivity
                    })
                    GroupedCard() {
                      ForEach(this.activeRows.map(row => row.key), (key: string) => {
                        if (this.activeRows[0]?.key !== key) {
                          GroupedDivider({ insetStart: 44 })
                        }
                        ActiveConversationRow({ row: this.activeRows.find(row => row.key === key)!, paused: this.inactive, onOpen: (target: AgentActivityRow) => this.openAgent(target) })
                      }, (key: string) => key)
                    }
                  } else if (showActivitySkeleton(this.hosts.length, this.feedSettled, this.activeRows.length,
                    this.agentRows.length, this.anyHostLoading())) {
                    SectionHeader({
                      title: localized($r('app.string.home_active')),
                      actionLabel: localized($r('app.string.home_view_all_activity')),
                      onAction: this.onAllActivity
                    })
                    GroupedCard() {
                      ForEach([0, 1, 2], (index: number) => {
                        if (index > 0) {
                          GroupedDivider({ insetStart: 44 })
                        }
                        this.activitySkeletonRow(index)
                      }, (index: number) => 'activity-skeleton-' + index.toString())
                    }
                  }
                  SectionHeader({ title: localized($r('app.string.home_computers')) })
                  GroupedCard() {
                    ForEach(this.hosts.map(host => host.profile.hostId), (id: string, index: number) => {
                      if (index > 0) {
                        GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                      }
                      HostRow({
                        host: this.hosts.find(host => host.profile.hostId === id)!,
                        service: this.service,
                        activeCount: this.activeCountForHost(id),
                        onOpen: this.onOpen,
                        onPairAgain: this.onPairAgain,
                        onDiagnostics: this.onDiagnostics
                      })
                    }, (id: string) => id)
                    if (this.hosts.length) {
                      GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                    }
                    Button({ type: ButtonType.Normal }) {
                      Row({ space: 12 }) {
                        Stack({ alignContent: Alignment.Center }) {
                          UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 17, tint: $r('app.color.orca_accent') })
                        }.width(16).height(21).flexShrink(0)
                        Text($r('app.string.home_pair_computer'))
                          .fontSize(ROW_TITLE_MEDIUM.fontSize)
                          .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_accent'))
                          .layoutWeight(1)
                      }.width('100%').alignItems(VerticalAlign.Center)
                    }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
                      .borderRadius(RADIUS.control)
                      .backgroundColor(Color.Transparent)
                      .accessibilityText(localized($r('app.string.home_pair_computer')))
                      .onClick(() => this.addComputer())
                      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
                  }
                  if (!this.activeRows.length) {
                    Row() {
                      this.sectionAction(localized($r('app.string.home_view_all_activity')), this.onAllActivity)
                    }.width('100%').padding({ top: 6 })
                  }
                }.width('100%').alignItems(HorizontalAlign.Start)
                  .padding({ left: SCREEN_INSET, right: SCREEN_INSET })
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: 640 })
            .padding({ bottom: homeCompactBottomPadding(this.bottomInset, false,
              this.gestureBottom, this.keyboardVisible) })
            .alignItems(HorizontalAlign.Start)
          }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
          }.width('100%').height('100%').onRefreshing(() => {
            this.runPullRefresh();
          })

          FloatingSearchBar({
            query: this.query,
            placeholder: localized($r('app.string.home_search_all')),
            searchA11y: localized($r('app.string.home_search_all')),
            showFilter: false, showAdd: this.online(),
            addLabel: localized(this.sideChats().length ? $r('app.string.home_start') : $r('app.string.ws_new')),
            bottomInset: this.bottomInset,
            gestureBottom: this.gestureBottom,
            keyboardVisible: this.keyboardVisible,
            onQueryChange: (value: string) => this.query = value,
            onAdd: () => this.start()
          }).constraintSize({ maxWidth: 640 })
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
      .bindSheet($$this.startOpen, this.startSheet(), {
        title: { title: localized($r('app.string.home_start')) },
        height: SheetSize.LARGE, showClose: true, preferType: SheetType.BOTTOM,
        blurStyle: surfaceSheetBlurStyle(), backgroundColor: surfaceSheetBackground(this.theme === 'dark'),
        onDisappear: () => {
          const next = this.afterStart;
          this.afterStart = undefined;
          if (this.inactive || this.startOpen) return;
          if (next === 'bot') {
            this.createBusy = false;
            this.creatingBot = true;
          } else if (next === 'workspace') {
            this.onWorkspace();
          }
        }
      })
  }
}

import { HomeBotHost, HomeBotRow, HomeBots, rankHomeBots } from '../app/HomeBots';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { AgentActivityRow } from '../rpc/AgentActivity';
import { formatRelativeTime, stripMarkdownPreview } from '../rpc/BotRpc';
import { ConnectionState } from '../session/HostSession';
import { homePinKey, HomePinState } from '../storage/HomeBotPins';
import { HostProfile } from '../storage/HostStores';
import { SectionHeader, actionFocus } from './Chrome';
import { ActiveConversationRow } from './AgentFeedSection';
import { BotAvatar } from './BotAvatar';
import { FloatingSearchBar } from './FloatingSearchBar';
import { HomeBotList, homePinMenu, watchHomePins } from './HomeBotList';
import { IconButton, UiIcon } from './IconControls';
import {
  homeCompactBottomPadding,
  hostSemanticStatus,
  hostSummarySubtitle
} from './models/Batch1Polish';
import { localized, localizedArgs } from './models/Localized';
import { HomeListItem } from './models/HomeBotList';
import { connectionLabel, friendlyError, transportLabel } from './models/Presentation';
import { PairingSheet } from './PairingSheet';
import {
  DIVIDER_INSET_AVATAR,
  DIVIDER_INSET_ICON,
  GroupedCard,
  GroupedDivider
} from './primitives/GroupedCard';
import { SemanticStatusDot, UnreadDotBadge, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, resolvePressScale } from './theme/Motion';
import { CARD_RADIUS, SCREEN_INSET } from './theme/Theme';
import {
  HOME_TITLE,
  META,
  ROW_SUBTITLE,
  ROW_TITLE_MEDIUM,
  SECTION_HEADER,
  TABULAR_NUMS_FEATURE,
  lineHeightFp
} from './theme/Typography';

@Component
export struct HostRow {
  @Require service?: OrcaClientService = undefined;
  @Require @Prop host: HostSnapshot;
  @Prop settings: boolean = false;
  @Prop activeCount: number = 0;
  onOpen: (profile: HostProfile) => void = () => {};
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
          }.width(46).height(46).padding(0).backgroundColor(Color.Transparent)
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
        .backgroundColor(Color.Transparent)
        .accessibilityText(this.host.profile.name + ' · ' +
          connectionLabel(this.host.state, this.host.connectionTransport) + ' · ' +
          localized($r('app.string.host_open_workspace')))
        .onClick(() => this.onOpen(this.host.profile))
        .bindContextMenu(this.hostContextMenu(), ResponseType.LongPress)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      }
      if (this.problem) {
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
struct BotSummaryRow {
  @Require @Prop row: HomeBotRow;
  @Prop pinned: boolean = false;
  service?: OrcaClientService;
  onOpen: (row: HomeBotRow) => void = () => {};

  private subtitle(): string {
    if (this.row.needsYouCount > 0) {
      return localizedArgs($r('app.string.bot_items_count'), this.row.needsYouCount);
    }
    if (this.row.workingCount > 0) {
      return localizedArgs($r('app.string.bot_working_count'), this.row.workingCount);
    }
    const clean = stripMarkdownPreview(this.row.preview);
    return clean;
  }

  private timeText(): string {
    if (this.row.needsYouCount > 0 || this.row.workingCount > 0) {
      return '';
    }
    return formatRelativeTime(this.row.lastActiveAt);
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          BotAvatar({ bot: this.row.bot, hostId: this.row.hostId, avatarSize: 40, service: this.service })
          if (this.row.workingCount > 0) {
            Stack({ alignContent: Alignment.Center }) {
              WorkingSpinnerRing({ ringSize: 12 })
            }
            .width(16).height(16).borderRadius(8)
            .backgroundColor($r('app.color.orca_panel'))
            .offset({ x: 3, y: 3 })
          }
        }.width(40).height(40).flexShrink(0)

        Column({ space: 3 }) {
          Text(this.row.bot.name)
            .fontSize(ROW_TITLE_MEDIUM.fontSize)
            .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 8 }) {
            Text(this.row.hostName + (this.subtitle() ? ' · ' + this.subtitle() : ''))
              .fontSize(ROW_SUBTITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor(this.row.needsYouCount > 0 ? $r('app.color.orca_status_question') : $r('app.color.orca_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (this.timeText()) {
              Text(this.timeText())
                .fontSize(META.fontSize)
                .lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1).flexShrink(0)
            }
          }.width('100%').alignItems(VerticalAlign.Center)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)

        if (this.row.needsYouCount > 0) {
          UnreadDotBadge({ count: this.row.needsYouCount, showCount: true, tone: 'danger' })
        } else {
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .backgroundColor(Color.Transparent)
    .accessibilityText(localized($r('app.string.bot_open')) + ' ' + this.row.bot.name + ' · ' +
      this.row.hostName + ' · ' + this.subtitle())
    .onClick(() => this.onOpen(this.row))
    .bindContextMenu(homePinMenu(homePinKey(this.row.hostId, 'bot', this.row.bot.id), this.pinned,
      this.getUIContext()), ResponseType.LongPress)
    .focusBox(actionFocus())
    .hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }
}

@Component
export struct HomePage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('refreshBots') shown: number = 0;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop @Watch('rankBots') agentRows: AgentActivityRow[] = [];
  @Prop activeRows: AgentActivityRow[] = [];
  @Link pairing: boolean;
  onAdd: () => void = () => {};
  onOpen: (host: HostProfile) => void = () => {};
  onBotOpen: (row: HomeBotRow) => void = () => {};
  onGroupOpen?: (hostId: string, groupId: string) => void;
  onAllBots: () => void = () => {};
  onAgentOpen: (row: AgentActivityRow) => void = () => {};
  onAllActivity: () => void = () => {};
  onSearch: () => void = () => {};
  onSettings: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  onNeedsYouCount: (count: number) => void = () => {};
  onOpenTasks: (() => void) | undefined = undefined;
  @State private hosts: HostSnapshot[] = [];
  @State private bots: HomeBotRow[] = [];
  @State private botHosts: HomeBotHost[] = [];
  @State private botQuery: string = '';
  @State private pins: HomePinState = { keys: [], folded: [] };
  private stopPins?: () => void;
  @State private showFirstPairing: boolean = false;
  @State private showPairingCode: boolean = false;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  private botCatalog?: HomeBots;
  private catalogRows: HomeBotRow[] = [];
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopPins = watchHomePins(this.getUIContext(), state => this.pins = state);
    this.botCatalog = new HomeBots(this.service!, (rows, hosts) => {
      this.catalogRows = rows;
      this.botHosts = hosts;
      this.rankBots();
    });
    this.stopObserving = this.service!.observeHosts(() => {
      this.hosts = this.service!.listHostSnapshots();
      if (!this.hosts.length && !this.showFirstPairing) {
        this.showPairingCode = false;
        this.showFirstPairing = true;
      }
      this.botCatalog?.sync(this.hosts, false, true, !!this.onGroupOpen);
    });
  }

  aboutToDisappear(): void {
    this.stopPins?.();
    this.stopObserving?.();
    this.botCatalog?.stop();
    this.botCatalog = undefined;
  }

  private refreshBots(): void {
    this.botCatalog?.sync(this.hosts, true, true, !!this.onGroupOpen);
  }

  private rankBots(): void {
    this.bots = rankHomeBots(this.catalogRows, this.agentRows);
    const totalNeeds = this.catalogRows.reduce((sum, row) => sum + Math.max(0, row.needsYouCount), 0);
    this.onNeedsYouCount(totalNeeds);
  }

  private addComputer(): void {
    if (this.showFirstPairing) {
      this.showPairingCode = true;
    } else {
      this.onAdd();
    }
  }

  private activeCountForHost(hostId: string): number {
    return this.activeRows.filter((row: AgentActivityRow) => row.hostId === hostId).length;
  }

  private hasBotRows(): boolean {
    return this.bots.length > 0 || this.botHosts.some(host => host.groups.length > 0);
  }

  @LocalBuilder
  private summary(item: HomeListItem, divided: boolean) {
    if (divided) {
      GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
    }
    BotSummaryRow({ row: item.row!, pinned: this.pins.keys.includes(item.key),
      service: this.service, onOpen: this.onBotOpen })
  }

  @Builder
  sectionAction(label: string, action: () => void) {
    Button(label, { type: ButtonType.Normal }).constraintSize({ minHeight: 40 }).fontSize(SECTION_HEADER.fontSize)
      .fontWeight(FontWeight.Medium)
      .padding({ left: 8, right: 8 }).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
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
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_border_subtle'))
      }
      if (this.showFirstPairing) {
        PairingSheet({ service: this.service, inline: true, showInput: this.showPairingCode, pairing: this.$pairing,
          onPaired: (host: HostProfile) => {
            this.showFirstPairing = false;
            this.onOpen(host);
          }
        }).layoutWeight(1).padding({ bottom: this.bottomInset })
        // Relay setup can fail after the computer is saved. Keep the pairing error on screen until the user leaves it.
        if (this.hosts.length && !this.pairing) {
          Row() {
            this.sectionAction(localized($r('app.string.home_back_hosts')), () => this.showFirstPairing = false)
          }.margin({ bottom: this.bottomInset })
        }
      } else {
        Stack({ alignContent: Alignment.Bottom }) {
          Scroll() {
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
                        Text('任务')
                          .fontSize(ROW_TITLE_MEDIUM.fontSize)
                          .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_ink'))
                          .width('100%')
                        Text('查看 GitHub PR 与 Issue 只读列表')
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
                  .accessibilityText('任务')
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
              if (this.hasBotRows()) {
                SectionHeader({
                  title: 'Bots',
                  count: this.bots.length + this.botHosts.reduce((sum, host) => sum + host.groups.length, 0),
                  actionLabel: localized($r('app.string.home_view_all_bots')),
                  onAction: this.onAllBots
                })
                Search({ value: this.botQuery, placeholder: localized($r('app.string.home_bot_search')) })
                  .width('100%').height(42).borderRadius(CARD_RADIUS).margin({ bottom: 8 })
                  .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
                  .placeholderColor($r('app.color.orca_muted')).textFont({ size: 15 })
                  .accessibilityText(localized($r('app.string.home_bot_search'))).focusBox(actionFocus())
                  .onChange(value => this.botQuery = value)
                HomeBotList({ rows: this.bots, hosts: this.botHosts, query: this.botQuery, pins: this.pins,
                  preview: true, onGroupOpen: this.onGroupOpen, botContent: this.summary })
              }
              if (this.activeRows.length) {
                SectionHeader({
                  title: localized($r('app.string.home_active')),
                  count: this.activeRows.length,
                  actionLabel: localized($r('app.string.home_view_all_activity')),
                  onAction: this.onAllActivity
                })
                GroupedCard() {
                  ForEach(this.activeRows.map(row => row.key), (key: string, index: number) => {
                    if (index > 0) {
                      GroupedDivider({ insetStart: 44 })
                    }
                    ActiveConversationRow({ row: this.activeRows.find(row => row.key === key)!, onOpen: this.onAgentOpen })
                  }, (key: string) => key)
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
                  .backgroundColor(Color.Transparent)
                  .accessibilityText(localized($r('app.string.home_pair_computer')))
                  .onClick(() => this.addComputer())
                  .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                  .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              }
              if (!this.hasBotRows() || !this.activeRows.length) {
                Flex({ wrap: FlexWrap.Wrap }) {
                  if (!this.hasBotRows()) {
                    this.sectionAction(localized($r('app.string.home_view_all_bots')), this.onAllBots)
                  }
                  if (!this.activeRows.length) {
                    this.sectionAction(localized($r('app.string.home_view_all_activity')), this.onAllActivity)
                  }
                }.width('100%').padding({ top: 6 })
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: 640 })
            .padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: homeCompactBottomPadding(this.bottomInset, this.wide) })
            .alignItems(HorizontalAlign.Start)
          }.width('100%').height('100%').align(Alignment.Top)

          if (!this.wide) {
            FloatingSearchBar({
              placeholder: localized($r('app.string.home_search_sessions')),
              searchA11y: localized($r('app.string.home_search_sessions')),
              showFilter: false,
              showAdd: true,
              addLabel: localized($r('app.string.action_add_computer')),
              readOnlyTrigger: true,
              bottomInset: this.bottomInset,
              onSearchTap: () => this.onSearch(),
              onAdd: () => this.addComputer()
            })
          }
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}

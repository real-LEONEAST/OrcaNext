import { HomeBotRow, HomeBots, previewBots } from '../app/HomeBots';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { AgentActivityRow } from '../rpc/AgentActivity';
import { formatRelativeTime, stripMarkdownPreview } from '../rpc/BotRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, ConnectionBadge, actionFocus } from './Chrome';
import { localized, localizedArgs } from './models/Localized';
import { connectionLabel, friendlyError, transportLabel } from './models/Presentation';
import { ActiveConversationRow } from './AgentFeedSection';
import { BotAvatar } from './BotAvatar';
import { IconButton } from './IconControls';
import { PairingSheet } from './PairingSheet';
import { CARD_RADIUS } from './theme/Theme';

@Component
export struct HostRow {
  @Require service?: OrcaClientService = undefined;
  @Require @Prop host: HostSnapshot;
  @Prop settings: boolean = false;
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

  @Builder
  hostName() {
    Text(this.host.profile.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
  }

  build() {
    Column() {
      Row() {
        if (this.settings) {
          Row({ space: 8 }) {
            this.hostName()
            Text(transportLabel(this.host.transportPreference)).fontSize(13).fontColor($r('app.color.orca_muted'))
          }.constraintSize({ minHeight: 56 }).layoutWeight(1).padding({ left: 16, top: 8, bottom: 8 })
        } else {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.folder')).fontSize(17).fontColor([$r('app.color.orca_muted')])
              this.hostName()
              ConnectionBadge({ state: this.host.state, transport: this.host.connectionTransport })
            }.width('100%')
          }.constraintSize({ minHeight: 50 }).layoutWeight(1).padding({ left: 12, top: 6, bottom: 6 })
            .backgroundColor(Color.Transparent)
            .accessibilityText(this.host.profile.name + ' · ' +
              connectionLabel(this.host.state, this.host.connectionTransport) + ' · ' +
              localized($r('app.string.host_open_workspace')))
            .onClick(() => this.onOpen(this.host.profile))
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(22).fontColor([$r('app.color.orca_ink')])
        }.width(48).height(48).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(this.host.profile.name + ' · ' + localized($r('app.string.host_actions'))).bindMenu(this.actions())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%')
      if (this.problem) {
        Text(this.problem).fontSize(13).fontColor($r('app.color.orca_danger')).padding({ left: 16, bottom: 8 })
      }
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 16, right: 16 })
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}

@Component
struct BotSummaryRow {
  @Require @Prop row: HomeBotRow;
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
    return clean || this.row.hostName;
  }

  private timeText(): string {
    if (this.row.needsYouCount > 0 || this.row.workingCount > 0) {
      return '';
    }
    return formatRelativeTime(this.row.lastActiveAt);
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        BotAvatar({ bot: this.row.bot, hostId: this.row.hostId, service: this.service })
        Column({ space: 3 }) {
          Text(this.row.bot.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(this.subtitle()).fontSize(13)
              .fontColor(this.row.needsYouCount > 0 ? $r('app.color.orca_warning') : $r('app.color.orca_muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (this.timeText()) {
              Text(this.timeText()).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
            }
          }.width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.row.needsYouCount > 0) {
          Stack({ alignContent: Alignment.Center }) {
            Text(this.row.needsYouCount.toString()).fontSize(12).fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF').maxLines(1)
          }.constraintSize({ minWidth: 22 }).height(22).padding({ left: 6, right: 6 }).borderRadius(11)
            .backgroundColor($r('app.color.orca_badge_red'))
        } else {
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(Color.Transparent)
    .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
    .accessibilityText(localized($r('app.string.bot_open')) + ' ' + this.row.bot.name + ' · ' + this.subtitle())
    .onClick(() => this.onOpen(this.row)).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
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
  onAllBots: () => void = () => {};
  onAgentOpen: (row: AgentActivityRow) => void = () => {};
  onAllActivity: () => void = () => {};
  onSettings: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  onNeedsYouCount: (count: number) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  @State private bots: HomeBotRow[] = [];
  @State private showFirstPairing: boolean = false;
  @State private showPairingCode: boolean = false;
  private botCatalog?: HomeBots;
  private catalogRows: HomeBotRow[] = [];
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.botCatalog = new HomeBots(this.service!, rows => {
      this.catalogRows = rows;
      this.rankBots();
    });
    this.stopObserving = this.service!.observeHosts(() => {
      this.hosts = this.service!.listHostSnapshots();
      if (!this.hosts.length && !this.showFirstPairing) {
        this.showPairingCode = false;
        this.showFirstPairing = true;
      }
      this.botCatalog?.sync(this.hosts, false, true);
    });
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
    this.botCatalog?.stop();
    this.botCatalog = undefined;
  }

  private refreshBots(): void {
    this.botCatalog?.sync(this.hosts, true, true);
  }

  private rankBots(): void {
    this.bots = previewBots(this.catalogRows, this.agentRows);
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

  @Builder
  sectionAction(label: string, action: () => void) {
    Button(label, { type: ButtonType.Normal }).constraintSize({ minHeight: 44 }).fontSize(13)
      .padding({ left: 8, right: 8 }).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
      .onClick(action).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
  }

  @Builder
  sectionHeading(title: string, count: number, label: string, action: () => void) {
    Row({ space: 6 }) {
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      if (count > 0) {
        Text(count.toString()).fontSize(14).fontColor($r('app.color.orca_muted'))
      }
      Blank()
      this.sectionAction(label, action)
    }.width('100%').padding({ left: 4, top: 6 })
  }

  build() {
    Column() {
      Row() {
        Text($r('app.string.nav_home')).fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).padding({ left: 16 })
        IconButton({ glyph: $r('app.media.ui_plus'), label: localized($r('app.string.action_add_computer')), action: () => this.addComputer() })
        IconButton({ glyph: $r('app.media.ui_settings'), label: localized($r('app.string.action_settings')), action: this.onSettings })
      }.height(52).width('100%').padding({ right: 6 })
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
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
        Scroll() {
          Column() {
            if (this.bots.length) {
              this.sectionHeading('Bots', this.catalogRows.length || this.bots.length,
                localized($r('app.string.home_view_all_bots')), this.onAllBots)
              Column() {
                ForEach(this.bots.map(row => row.key), (key: string) => {
                  BotSummaryRow({ row: this.bots.find(row => row.key === key)!, service: this.service, onOpen: this.onBotOpen })
                }, (key: string) => key)
              }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(CARD_RADIUS).clip(true)
            }
            if (this.activeRows.length) {
              this.sectionHeading(localized($r('app.string.home_active')), this.activeRows.length,
                localized($r('app.string.home_view_all_activity')), this.onAllActivity)
              Column() {
                ForEach(this.activeRows.map(row => row.key), (key: string) => {
                  ActiveConversationRow({ row: this.activeRows.find(row => row.key === key)!, onOpen: this.onAgentOpen })
                }, (key: string) => key)
              }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(CARD_RADIUS).clip(true)
            }
            Text($r('app.string.home_computers')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
              .padding({ left: 4, top: 16, bottom: 6 })
            Column() {
              ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
                HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!, service: this.service,
                  onOpen: this.onOpen, onDiagnostics: this.onDiagnostics })
              }, (id: string) => id)
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.plus')).fontSize(17).fontColor([$r('app.color.orca_accent')])
                  Text($r('app.string.home_pair_computer')).fontSize(15).fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_accent')).layoutWeight(1)
                }.width('100%')
              }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 12, right: 16, top: 6, bottom: 6 })
                .backgroundColor(Color.Transparent)
                .accessibilityText(localized($r('app.string.home_pair_computer')))
                .onClick(() => this.addComputer())
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(CARD_RADIUS).clip(true)
            if (!this.bots.length || !this.activeRows.length) {
              Flex({ wrap: FlexWrap.Wrap }) {
                if (!this.bots.length) {
                  this.sectionAction(localized($r('app.string.home_view_all_bots')), this.onAllBots)
                }
                if (!this.activeRows.length) {
                  this.sectionAction(localized($r('app.string.home_view_all_activity')), this.onAllActivity)
                }
              }.width('100%').padding({ top: 4 })
            }
          }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, bottom: 16 + this.bottomInset })
          .alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}

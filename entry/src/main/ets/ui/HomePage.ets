import { HomeBotRow, HomeBots, previewBots } from '../app/HomeBots';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { AgentActivityRow } from '../rpc/AgentActivity';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, ConnectionBadge, actionFocus } from './Chrome';
import { connectionLabel, friendlyError, transportLabel } from './models/Presentation';
import { ActiveConversationRow } from './AgentFeedSection';
import { BotAvatar } from './BotAvatar';
import { IconButton } from './IconControls';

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
      title: '删除这台电脑？',
      message: '凭证将从本机移除。再次连接时需要重新配对。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.orca_danger'),
        action: () => this.manage(() => this.service!.removeHost(this.host.profile.hostId)) }
    });
  }

  private actions(): MenuElement[] {
    const id = this.host.profile.hostId;
    const actions: MenuElement[] = [];
    if (this.host.profile.relay) {
      actions.push({ value: '连接方式 · 自动', action: () =>
        this.manage(() => this.service!.setTransportPreference(id, 'auto')) });
    }
    actions.push({ value: '连接方式 · 仅局域网', action: () =>
      this.manage(() => this.service!.setTransportPreference(id, 'lan')) });
    if (this.host.profile.relay) {
      actions.push({ value: '连接方式 · 仅中转', action: () =>
        this.manage(() => this.service!.setTransportPreference(id, 'relay')) });
    }
    actions.push({ value: '连接诊断', action: () => this.onDiagnostics(id) });
    actions.push({ value: '重新连接', action: () => this.manage(() => this.service!.reconnectHost(id)) });
    if (this.host.state !== ConnectionState.Idle) {
      actions.push({ value: '断开', action: () => this.service!.disconnectHost(id) });
    }
    actions.push({ value: '删除电脑', action: () => this.confirmRemoval() });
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
              ConnectionBadge({ state: this.host.state, transport: this.host.activeTransport })
            }.width('100%')
          }.constraintSize({ minHeight: 50 }).layoutWeight(1).padding({ left: 12, top: 6, bottom: 6 })
            .backgroundColor(Color.Transparent)
            .accessibilityText(this.host.profile.name + '，' + connectionLabel(this.host.state) + '，打开工作区')
            .onClick(() => this.onOpen(this.host.profile))
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(22).fontColor([$r('app.color.orca_ink')])
        }.width(48).height(48).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(this.host.profile.name + '，电脑操作').bindMenu(this.actions())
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

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        BotAvatar({ bot: this.row.bot, hostId: this.row.hostId, service: this.service })
        Column({ space: 3 }) {
          Text(this.row.bot.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.row.hostName).fontSize(12).fontColor($r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor(Color.Transparent)
    .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
    .accessibilityText('打开 Bot ' + this.row.bot.name + '，' + this.row.hostName)
    .onClick(() => this.onOpen(this.row)).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
  }
}

@Component
export struct HomePage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('refreshBots') shown: number = 0;
  @Prop wide: boolean = false;
  @Prop @Watch('rankBots') agentRows: AgentActivityRow[] = [];
  @Prop activeRows: AgentActivityRow[] = [];
  onAdd: (scan: boolean) => void = () => {};
  onOpen: (host: HostProfile) => void = () => {};
  onBotOpen: (row: HomeBotRow) => void = () => {};
  onAllBots: () => void = () => {};
  onAgentOpen: (row: AgentActivityRow) => void = () => {};
  onAllActivity: () => void = () => {};
  onSettings: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  @State private bots: HomeBotRow[] = [];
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
      this.botCatalog?.sync(this.hosts);
    });
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
    this.botCatalog?.stop();
    this.botCatalog = undefined;
  }

  private refreshBots(): void {
    this.botCatalog?.sync(this.hosts, true);
  }

  private rankBots(): void {
    this.bots = previewBots(this.catalogRows, this.agentRows);
  }

  @Builder
  sectionAction(label: string, action: () => void) {
    Button(label, { type: ButtonType.Normal }).constraintSize({ minHeight: 44 }).fontSize(13)
      .padding({ left: 8, right: 8 }).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
      .onClick(action).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
  }

  @Builder
  sectionHeading(title: string, label: string, action: () => void) {
    Row({ space: 4 }) {
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        .layoutWeight(1)
      this.sectionAction(label, action)
    }.width('100%').padding({ left: 4, top: 6 })
  }

  build() {
    Column() {
      Row() {
        Text('首页').fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).padding({ left: 16 })
        IconButton({ glyph: $r('app.media.ui_plus'), label: '添加电脑', action: () => this.onAdd(false) })
        IconButton({ glyph: $r('app.media.ui_settings'), label: '设置', action: this.onSettings })
      }.height(52).width('100%').padding({ right: 6 })
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      }
      if (this.hosts.length === 0) {
        Scroll() {
          Column({ space: 12 }) {
            Image($r('app.media.app_icon')).width(56).height(56).borderRadius(14).accessibilityLevel('no')
            Text('连接你的电脑').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            Text('在电脑的 Orca 设置中打开移动端配对。扫码，或复制配对码后在这里粘贴。')
              .fontSize(14).fontColor($r('app.color.orca_muted')).textAlign(TextAlign.Center)
              .constraintSize({ maxWidth: 280 })
            Button('扫码配对').constraintSize({ minHeight: 48 }).backgroundColor($r('app.color.orca_primary'))
              .fontColor($r('app.color.orca_on_primary')).onClick(() => this.onAdd(true))
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
              .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            Button('粘贴配对码', { type: ButtonType.Normal }).constraintSize({ minHeight: 48 })
              .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.onAdd(false))
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
              .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          }.width('100%').padding(24)
        }.width('100%').layoutWeight(1).align(Alignment.Center)
      } else {
        Scroll() {
          Column() {
            if (this.bots.length) {
              this.sectionHeading('Bots', '查看全部 Bots', this.onAllBots)
              Column() {
                ForEach(this.bots.map(row => row.key), (key: string) => {
                  BotSummaryRow({ row: this.bots.find(row => row.key === key)!, service: this.service, onOpen: this.onBotOpen })
                }, (key: string) => key)
              }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
            }
            if (this.activeRows.length) {
              this.sectionHeading('活跃对话', '查看全部活动', this.onAllActivity)
              Column() {
                ForEach(this.activeRows.map(row => row.key), (key: string) => {
                  ActiveConversationRow({ row: this.activeRows.find(row => row.key === key)!, onOpen: this.onAgentOpen })
                }, (key: string) => key)
              }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
            }
            Text('电脑').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
              .padding({ left: 4, top: 16, bottom: 6 })
            Column() {
              ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
                HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!, service: this.service,
                  onOpen: this.onOpen, onDiagnostics: this.onDiagnostics })
              }, (id: string) => id)
            }.width('100%').backgroundColor($r('app.color.orca_panel')).borderRadius(12).clip(true)
            if (!this.bots.length || !this.activeRows.length) {
              Flex({ wrap: FlexWrap.Wrap }) {
                if (!this.bots.length) {
                  this.sectionAction('查看全部 Bots', this.onAllBots)
                }
                if (!this.activeRows.length) {
                  this.sectionAction('查看全部活动', this.onAllActivity)
                }
              }.width('100%').padding({ top: 4 })
            }
          }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, bottom: 16 })
          .alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%')
  }
}

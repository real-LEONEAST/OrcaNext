import { BotFactsToolsRpc } from '../rpc/BotFactsToolsRpc';
import { LoadingSkeleton, Notice, actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import {
  BotToolRow, BotToolStatus, BotToolsController, BotToolsView
} from './models/BotToolList';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';
import {
  CHAT_META, META, NAV_SUBTITLE, NAV_TITLE, ROW_TITLE
} from './theme/Typography';

@Component
export struct BotToolsPane {
  @Require @Prop rpc: BotFactsToolsRpc;
  @Prop @Watch('onTargetChanged') hostId: string = '';
  @Prop @Watch('onTargetChanged') botId: string = '';
  @Prop botName: string = '';
  @Prop @Watch('onTargetChanged') epoch: number = 0;
  @Prop @Watch('onlineChanged') online: boolean = false;
  @Prop locked: boolean = false;
  @Prop @Watch('revisionChanged') revision: number = 0;
  @Prop @Watch('onTargetChanged') capabilities: string[] = [];
  @Require active: () => boolean = () => false;
  onBack: () => void = () => {};

  @State private view?: BotToolsView = undefined;
  @State private stale: boolean = false;
  @State private loading: boolean = false;
  @State private checking: boolean = false;
  @State private problem: string = '';
  @State private hint: string = '';
  @State private loaded: boolean = false;

  private controller?: BotToolsController = undefined;
  private visible = false;
  private lastTarget = '';

  aboutToAppear(): void {
    this.visible = true;
    this.controller = new BotToolsController(this.rpc, () => this.syncState(), this.active);
    this.lastTarget = this.targetKey();
    this.controller.setTarget(this.botId, this.capabilities);
    if (this.online) {
      this.controller.load();
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    const controller = this.controller;
    this.controller = undefined;
    controller?.setTarget('', []);
  }

  private targetKey(): string {
    return this.hostId + '|' + this.botId + '|' + this.epoch.toString() + '|' + this.capabilities.join(',');
  }

  private syncState(): void {
    if (!this.visible || !this.active()) {
      return;
    }
    const controller = this.controller;
    if (!controller) {
      return;
    }
    const snap = controller.snapshot();
    this.view = snap.view;
    this.stale = snap.stale;
    this.loading = snap.loading;
    this.checking = snap.checking;
    this.problem = snap.problem;
    this.hint = snap.hint;
    this.loaded = snap.loaded;
  }

  private onTargetChanged(): void {
    if (!this.visible || !this.controller) {
      return;
    }
    const key = this.targetKey();
    if (key !== this.lastTarget) {
      this.lastTarget = key;
      this.controller.setTarget(this.botId, this.capabilities);
      if (this.online) {
        this.controller.load();
      }
    } else if (this.online) {
      this.controller.load();
    }
  }

  private onlineChanged(): void {
    if (!this.visible || !this.controller) {
      return;
    }
    if (!this.online) {
      this.controller.markOffline();
      return;
    }
    const key = this.targetKey();
    if (key !== this.lastTarget) {
      this.lastTarget = key;
      this.controller.setTarget(this.botId, this.capabilities);
    }
    this.controller.load();
  }

  private revisionChanged(): void {
    if (!this.visible || !this.online || !this.controller) {
      return;
    }
    this.controller.load();
  }

  private reload(): void {
    if (!this.online || !this.controller) {
      return;
    }
    this.controller.load();
  }

  private confirmCheck(): void {
    if (!this.checkEnabled()) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: t('bot_tools_check_title', '检查连接问题？'),
      message: t('bot_tools_check_warning', '检查可能启动主机进程或联网探测工具，是否继续？'),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: {
        value: t('bot_tools_check_confirm', '开始检查'),
        action: () => { this.startCheck(); }
      }
    });
  }

  private startCheck(): void {
    if (!this.checkEnabled() || !this.controller) {
      return;
    }
    this.controller.requestCheck('all');
  }

  private cancelCheck(): void {
    if (!this.controller) {
      return;
    }
    this.controller.cancelCheck().catch(() => {});
  }

  private ownRows(): BotToolRow[] {
    const view = this.view;
    return view ? view.own : [];
  }

  private inheritedRows(): BotToolRow[] {
    const view = this.view;
    return view ? view.inherited : [];
  }

  private hostMcpVisible(): boolean {
    const view = this.view;
    return view ? view.hostMcpVisible : false;
  }

  private hostMcpEnabled(): boolean {
    const view = this.view;
    return view ? view.hostMcpEnabled : false;
  }

  private agentName(): string {
    const view = this.view;
    return view ? view.agent : '';
  }

  private checkEnabled(): boolean {
    return this.visible && this.active() && this.online && !this.locked && this.loaded && !this.checking && !this.loading;
  }

  private statusColor(status: BotToolStatus): Resource {
    if (status === 'problem-failed' || status === 'sign-in-lost' || status === 'unreachable') {
      return $r('app.color.orca_danger');
    }
    return $r('app.color.orca_warning');
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 4 }) {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(16).fontColor([$r('app.color.orca_accent')])
          Text(localized($r('app.string.action_back'))).fontSize(15).fontColor($r('app.color.orca_accent'))
        }
      }
      .height(48).padding({ left: 8, right: 10 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .enabled(!this.locked).focusBox(actionFocus()).onClick(() => this.onBack())
      Column({ space: 1 }) {
        Text(t('bot_tools_title', '工具')).fontSize(NAV_TITLE.fontSize)
          .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text(this.botName).fontSize(NAV_SUBTITLE.fontSize).fontColor($r('app.color.orca_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_refresh_cw'), iconSize: 20, tint: $r('app.color.orca_ink') })
      }
      .width(48).height(48).padding(0).borderRadius(RADIUS.floating).backgroundColor(Color.Transparent)
      .enabled(this.online && !this.loading).opacity(this.online && !this.loading ? 1 : 0.4)
      .accessibilityText(t('bot_tools_refresh', '刷新工具清单')).focusBox(actionFocus())
      .onClick(() => { this.reload(); })
    }
    .width('100%').padding({ left: 8, right: 8, top: 4, bottom: 4 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  toolRow(row: BotToolRow) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(row.name).fontSize(ROW_TITLE.fontSize).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_ALL)
          .layoutWeight(1).textAlign(TextAlign.Start)
        if (row.statusText) {
          Text(row.statusText).fontSize(META.fontSize).fontColor(this.statusColor(row.status))
        }
      }
      .width('100%').alignItems(VerticalAlign.Top)
      if (row.group === 'inherited') {
        Text(row.plugin ? t('bot_tools_inherited_plugin', '来自 Agent · 插件') : t('bot_tools_inherited_agent', '来自 Agent'))
          .fontSize(META.fontSize).fontColor($r('app.color.orca_secondary')).width('100%')
      } else if (row.origin) {
        Text(row.origin).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }
    }
    .width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  hostMcpCard() {
    GroupedCard() {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(t('bot_tools_host_mcp', '主机 MCP 服务')).fontSize(ROW_TITLE.fontSize)
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).layoutWeight(1)
          Text(this.hostMcpEnabled() ? t('bot_tools_host_mcp_on', '已启用') : t('bot_tools_host_mcp_off', '未启用'))
            .fontSize(META.fontSize).fontColor(this.hostMcpEnabled() ?
              $r('app.color.orca_secondary') : $r('app.color.orca_warning'))
        }
        .width('100%')
        Text(t('bot_tools_host_mcp_note', '只读状态；如需开关主机 MCP，请在电脑端操作。'))
          .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
          .wordBreak(WordBreak.BREAK_WORD).width('100%')
      }
      .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  sectionTitle(title: string, count: number) {
    Row({ space: 6 }) {
      Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_secondary'))
      Text(count.toString()).fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
    }
    .width('100%').padding({ left: 4, right: 4, top: 4 })
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: 10 }) {
          if (!this.online) {
            Text(t('bot_tools_offline', '等待连接电脑。')).fontSize(CHAT_META.fontSize)
              .fontColor($r('app.color.orca_warning')).width('100%').padding({ left: 4, right: 4 })
          }
          if (this.stale) {
            Text(t('bot_tools_stale', '工具清单可能已过期，请刷新核对。')).fontSize(CHAT_META.fontSize)
              .fontColor($r('app.color.orca_warning')).width('100%').padding({ left: 4, right: 4 })
          }
          if (this.problem) {
            Notice({
              title: this.problem,
              action: this.online ? localized($r('app.string.action_retry')) : '',
              onAction: () => { this.reload(); }
            })
          }
          if (this.hint) {
            Text(this.hint).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
              .wordBreak(WordBreak.BREAK_WORD).width('100%').padding({ left: 4, right: 4 })
              .accessibilityText(this.hint)
          }
          if (this.checking) {
            Row({ space: 8 }) {
              Text(t('bot_tools_checking', '正在检查连接问题…')).fontSize(CHAT_META.fontSize)
                .fontColor($r('app.color.orca_secondary')).layoutWeight(1)
              Button(localized($r('app.string.action_cancel')))
                .height(48).fontSize(15).backgroundColor(Color.Transparent)
                .fontColor($r('app.color.orca_accent')).focusBox(actionFocus())
                .onClick(() => { this.cancelCheck(); })
            }
            .width('100%').padding({ left: 4, right: 4 }).alignItems(VerticalAlign.Center)
          } else {
            Button(t('bot_tools_check_action', '检查连接问题'))
              .width('100%').height(48).fontSize(15).enabled(this.checkEnabled())
              .opacity(this.checkEnabled() ? 1 : 0.4)
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
              .focusBox(actionFocus()).onClick(() => { this.confirmCheck(); })
          }
          if (this.loading && !this.loaded) {
            LoadingSkeleton({ label: localized($r('app.string.loading')), rows: [0, 1, 2] })
          } else if (this.view) {
            if (this.agentName()) {
              Text(t('bot_tools_agent_prefix', 'Agent：') + this.agentName()).fontSize(META.fontSize)
                .fontColor($r('app.color.orca_muted')).width('100%').padding({ left: 4, right: 4 })
            }
            if (this.hostMcpVisible()) {
              this.hostMcpCard()
            }
            this.sectionTitle(t('bot_tools_own', '自有工具'), this.ownRows().length)
            if (this.ownRows().length > 0) {
              GroupedCard() {
                ForEach(this.ownRows(), (row: BotToolRow, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: 14 })
                  }
                  this.toolRow(row)
                }, (row: BotToolRow) => row.key)
              }
            } else {
              Notice({ title: t('bot_tools_own_empty', '这个 Bot 还没有自有工具。') })
            }
            if (this.inheritedRows().length > 0) {
              this.sectionTitle(t('bot_tools_inherited', '来自 Agent 的工具'), this.inheritedRows().length)
              GroupedCard() {
                ForEach(this.inheritedRows(), (row: BotToolRow, index: number) => {
                  if (index > 0) {
                    GroupedDivider({ insetStart: 14 })
                  }
                  this.toolRow(row)
                }, (row: BotToolRow) => row.key)
              }
            }
            Text(t('bot_tools_readonly_note', '工具的新增、修改、删除、主机 MCP 开关和登录均请在电脑端操作。'))
              .fontSize(META.fontSize).fontColor($r('app.color.orca_muted'))
              .wordBreak(WordBreak.BREAK_WORD).width('100%').padding({ left: 4, right: 4, top: 4 })
          } else if (!this.loading && !this.problem && !this.stale && this.online) {
            Notice({ title: t('bot_tools_empty', '没有可显示的工具信息。') })
          }
        }
        .width('100%').padding({ left: 12, right: 12, top: 4, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .scrollBar(BarState.Off)
      .width('100%').layoutWeight(1).align(Alignment.Top)
    }
    .width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}

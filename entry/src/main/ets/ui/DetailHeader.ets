import { OrcaClientService } from '../app/OrcaClientService';
import { DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { BotAvatar } from './BotAvatar';
import { ActionIcon, connectionColor, actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { localized } from './models/Localized';
import { connectionLabel } from './models/Presentation';

export interface HeaderQuickAction {
  label: string;
  glyph?: Resource;
  badgeText?: string;
  enabled?: boolean;
  action: () => void;
}

@Component
export struct DetailHeader {
  @Prop title: string = '';
  @Prop hostName: string = '';
  @Prop state: ConnectionState = ConnectionState.Idle;
  @Prop status: string = '';
  @Prop transport?: TransportType = undefined;
  @Prop tabState: string = '';
  @Prop readOnly: boolean = false;
  @Prop showBack: boolean = true;
  @Prop infoTitle: string = '';
  @Prop branch: string = '';
  @Prop path: string = '';
  @Prop actions: MenuElement[] = [];
  @Prop avatarBot?: DesktopBot = undefined;
  @Prop avatarHostId: string = '';
  avatarService?: OrcaClientService = undefined;
  @Prop quickActions: HeaderQuickAction[] = [];
  onBack: () => void = () => {};
  onRefresh: () => void = () => {};
  @State private infoOpen: boolean = false;

  private statusColor(): Resource {
    if (this.state !== ConnectionState.Connected) {
      return connectionColor(this.state);
    }
    switch (this.tabState) {
      case 'working': return $r('app.color.orca_warning');
      case 'waiting':
      case 'blocked': return $r('app.color.orca_warning');
      case 'error':
      case 'failed':
      case 'interrupted': return $r('app.color.orca_danger');
      default: return connectionColor(this.state);
    }
  }

  private moreActions(): MenuElement[] {
    return this.actions.concat([{ value: localized($r('app.string.detail_workspace_info')), action: () => this.infoOpen = true }]);
  }

  @Builder
  titleTextBlock(alignStart: boolean) {
    Column({ space: 2 }) {
      Text(this.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(alignStart ? TextAlign.Start : TextAlign.Center)
      Row({ space: 5 }) {
        Blank().width(6).height(6).borderRadius(3).backgroundColor(this.statusColor())
        Text(this.hostName ? this.hostName + ' · ' + (this.status || connectionLabel(this.state, this.transport)) :
          (this.status || connectionLabel(this.state, this.transport)))
          .fontSize(11).fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.status && this.state === ConnectionState.Connected && this.transport) {
          Text('· ' + connectionLabel(this.state, this.transport)).fontSize(11)
            .fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
        }
      }.constraintSize({ maxWidth: '100%' })
    }.layoutWeight(1).constraintSize({ minWidth: 0 })
      .alignItems(alignStart ? HorizontalAlign.Start : HorizontalAlign.Center)
  }

  @Builder
  titleContent() {
    if (this.avatarBot && this.avatarHostId) {
      Row({ space: 8 }) {
        BotAvatar({ bot: this.avatarBot, hostId: this.avatarHostId, avatarSize: 28, service: this.avatarService })
        this.titleTextBlock(true)
      }.layoutWeight(1).constraintSize({ minWidth: 0 }).padding({ left: 2, right: 6 })
    } else {
      Row() {
        this.titleTextBlock(false)
      }.layoutWeight(1).constraintSize({ minWidth: 0 }).padding({ left: 6, right: 6 })
    }
  }

  @Builder
  quickActionButton(item: HeaderQuickAction) {
    Button({ type: ButtonType.Normal }) {
      if (item.badgeText !== undefined && item.badgeText !== '') {
        Stack({ alignContent: Alignment.Center }) {
          Text(item.badgeText).fontSize(11).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(1)
        }.width(22).height(22).borderRadius(6)
          .border({ width: 1.2, color: $r('app.color.orca_muted') })
      } else if (item.glyph) {
        UiIcon({ glyph: item.glyph, iconSize: 19, tint: $r('app.color.orca_ink') })
      }
    }.width(38).height(44).padding(0).borderRadius(10).backgroundColor(Color.Transparent)
      .enabled(item.enabled !== false).opacity(item.enabled === false ? 0.45 : 1)
      .accessibilityText(item.label).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .scale({ x: 0.96, y: 0.96 }) } })
      .onClick(() => item.action())
  }

  @Builder
  workspaceInfo() {
    Column({ space: 10 }) {
      Text(this.infoTitle).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).width('100%')
      if (this.branch) {
        Text(this.branch).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
      }
      if (this.path) {
        Text(this.path).fontSize(13).fontColor($r('app.color.orca_ink')).fontFamily('monospace')
          .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice).width('100%')
      }
      Text(connectionLabel(this.state, this.transport)).fontSize(12).fontColor($r('app.color.orca_muted'))
      Button(this.state === ConnectionState.Connected ? localized($r('app.string.detail_refresh_session')) :
      localized($r('app.string.action_reconnect')), { type: ButtonType.Normal })
        .height(36).fontSize(13).onClick(() => {
          this.infoOpen = false;
          this.onRefresh();
        })
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
    }.width(272).padding(16).alignItems(HorizontalAlign.Start)
  }

  build() {
    Row() {
      if (this.showBack) {
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
      } else {
        Blank().width(44)
      }
      this.titleContent()
      if (this.readOnly) {
        Text($r('app.string.detail_read_only')).fontSize(12).fontColor($r('app.color.orca_muted')).margin({ right: 8 })
      }
      if (this.quickActions.length) {
        Row({ space: 2 }) {
          ForEach(this.quickActions.slice(0, 2), (item: HeaderQuickAction, index: number) => {
            this.quickActionButton(item)
          }, (item: HeaderQuickAction, index: number) => index.toString() + ':' + item.label + ':' + (item.badgeText ?? ''))
        }.flexShrink(0)
      }
      if (this.actions.length) {
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(21).fontColor([$r('app.color.orca_ink')])
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(localized($r('app.string.detail_more_actions'))).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .bindMenu(this.moreActions())
      } else if (this.infoTitle) {
        ActionIcon({ glyph: $r('sys.symbol.ellipsis_circle'), label: localized($r('app.string.detail_workspace_info')),
          action: () => this.infoOpen = !this.infoOpen })
      } else if (!this.readOnly && !this.quickActions.length) {
        Blank().width(44)
      }
    }.width('100%').height(52).padding({ left: 4, right: 4 }).backgroundColor($r('app.color.orca_panel'))
      .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
      .bindPopup(this.infoOpen, {
        builder: this.workspaceInfo(), placement: Placement.BottomRight,
        onStateChange: event => this.infoOpen = event.isVisible
      })
  }
}

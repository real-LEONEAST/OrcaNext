import { ConnectionState } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { ActionIcon, connectionColor, actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { connectionLabel } from './models/Presentation';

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
  titleContent() {
    Column({ space: 2 }) {
      Text(this.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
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
    }.layoutWeight(1).constraintSize({ minWidth: 0 }).padding({ left: 6, right: 6 })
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
        Text($r('app.string.detail_read_only')).fontSize(12).fontColor($r('app.color.orca_muted')).margin({ right: 16 })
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
      } else if (!this.readOnly) {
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

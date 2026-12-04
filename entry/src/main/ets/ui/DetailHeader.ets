import { ConnectionState } from '../session/HostSession';
import { ActionIcon, connectionColor, actionFocus } from './Chrome';
import { connectionLabel } from './models/Presentation';

@Component
export struct DetailHeader {
  @Prop title: string = '';
  @Prop state: ConnectionState = ConnectionState.Idle;
  @Prop status: string = '';
  @Prop tabState: string = '';
  @Prop readOnly: boolean = false;
  @Prop showBack: boolean = true;
  @Prop canSwitch: boolean = false;
  @Prop infoTitle: string = '';
  @Prop branch: string = '';
  @Prop path: string = '';
  onBack: () => void = () => {};
  onSwitch: () => void = () => {};
  onRefresh: () => void = () => {};
  @State private infoOpen: boolean = false;

  private statusColor(): Resource {
    if (this.state !== ConnectionState.Connected) {
      return connectionColor(this.state);
    }
    switch (this.tabState) {
      case 'working': return $r('app.color.orca_accent');
      case 'waiting':
      case 'blocked': return $r('app.color.orca_warning');
      case 'error':
      case 'failed':
      case 'interrupted': return $r('app.color.orca_danger');
      default: return connectionColor(this.state);
    }
  }

  @Builder
  titleContent() {
    Row({ space: 8 }) {
      Blank().width(7).height(7).borderRadius(4).backgroundColor(this.statusColor())
      Text(this.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      if (this.canSwitch) {
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(16).fontColor([$r('app.color.orca_muted')])
      }
    }.width('100%')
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
      Text(connectionLabel(this.state)).fontSize(12).fontColor($r('app.color.orca_muted'))
      Button(this.state === ConnectionState.Connected ? '刷新会话' : '重连', { type: ButtonType.Normal })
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
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: '返回', action: this.onBack })
      }
      if (this.canSwitch) {
        Button({ type: ButtonType.Normal }) {
          this.titleContent()
        }.layoutWeight(1).height(48).padding({ left: this.showBack ? 0 : 16, right: 8 })
          .backgroundColor(Color.Transparent).onClick(() => this.onSwitch())
          .accessibilityText(this.title + '，' + this.status + '，切换会话标签')
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      } else {
        Row() {
          this.titleContent()
        }.layoutWeight(1).padding({ left: this.showBack ? 0 : 16, right: 8 })
          .accessibilityText(this.title + '，' + this.status)
      }
      if (this.readOnly) {
        Text('只读').fontSize(12).fontColor($r('app.color.orca_muted')).margin({ right: 16 })
      }
      if (this.infoTitle) {
        ActionIcon({ glyph: $r('sys.symbol.ellipsis_circle'), label: '工作区信息',
          action: () => this.infoOpen = !this.infoOpen })
          .bindPopup(this.infoOpen, {
            builder: this.workspaceInfo(), placement: Placement.Bottom,
            onStateChange: event => this.infoOpen = event.isVisible
          })
      }
    }.width('100%').height(52).border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
  }
}

import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { connectionLabel, transportLabel } from './models/Presentation';
import { ReadState } from './models/PageRead';

export function connectionColor(state: ConnectionState): Resource {
  switch (state) {
    case ConnectionState.Connected: return $r('app.color.orca_online');
    case ConnectionState.Connecting:
    case ConnectionState.Reconnecting: return $r('app.color.orca_warning');
    case ConnectionState.Failed: return $r('app.color.orca_danger');
    default: return $r('app.color.orca_weak');
  }
}

@Component
export struct ActionIcon {
  @Require glyph?: Resource = undefined;
  @Prop label: string = '';
  action: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(this.glyph).fontSize(22).fontColor([$r('app.color.orca_ink')])
    }
    .width(48).height(48).padding(0).backgroundColor(Color.Transparent)
    .accessibilityText(this.label).onClick(() => this.action())
  }
}

@Component
export struct ConnectionBadge {
  @Prop state: ConnectionState = ConnectionState.Idle;
  @Prop transport?: TransportType = undefined;

  build() {
    Row({ space: 6 }) {
      Blank().width(7).height(7).borderRadius(4).backgroundColor(connectionColor(this.state))
      Text(this.transport && this.state === ConnectionState.Connected ? transportLabel(this.transport) :
        connectionLabel(this.state)).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
    }.accessibilityText(connectionLabel(this.state) + (this.transport ? '，' + transportLabel(this.transport) : ''))
  }
}

@Component
export struct HostSwitcher {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop placeholder: string = '选择电脑';
  onSelect: (host: HostProfile) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  @State private selected?: HostSnapshot = undefined;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      this.hosts = this.service!.listHostSnapshots();
      this.selected = this.hosts.find(host => host.profile.hostId === this.hostId);
    });
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private menu(): MenuElement[] {
    return this.hosts.map((host: HostSnapshot): MenuElement => ({
      value: host.profile.name + ' · ' + connectionLabel(host.state), action: () => this.onSelect(host.profile)
    }));
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        if (this.selected) {
          Blank().width(7).height(7).borderRadius(4).backgroundColor(connectionColor(this.selected.state))
        }
        Text(this.selected?.profile.name ?? this.placeholder).fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(20).fontColor([$r('app.color.orca_muted')])
      }
    }
    .height(48).padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent)
    .accessibilityText((this.selected?.profile.name ?? this.placeholder) + '，切换电脑').bindMenu(this.menu())
  }
}

@Component
export struct PageTitle {
  @Prop title: string = '';
  @Prop showBack: boolean = true;
  onBack: () => void = () => {};

  build() {
    Row() {
      if (this.showBack) {
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: '返回', action: this.onBack })
      }
      Text(this.title).fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        .padding({ left: this.showBack ? 0 : 16 })
    }.width('100%').height(52)
  }
}

@Component
export struct Notice {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop action: string = '';
  onAction: () => void = () => {};

  build() {
    Column({ space: 6 }) {
      Text(this.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      if (this.detail) {
        Text(this.detail).fontSize(13).fontColor($r('app.color.orca_muted')).lineHeight(19)
      }
      if (this.action) {
        Button(this.action, { type: ButtonType.Normal }).height(44).padding({ left: 8, right: 8 })
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.onAction())
      }
    }.alignItems(HorizontalAlign.Start).padding(12).width('100%')
  }
}

@Component
export struct ReadNotice {
  @Require @Prop read: ReadState = new ReadState();
  @Prop subject: string = '';
  retry: () => void = () => {};

  build() {
    if (this.read.phase === 'slow' || this.read.phase === 'failed') {
      Row({ space: 8 }) {
        Text(this.read.phase === 'slow' ? '电脑响应较慢 · ' + this.subject : this.read.problem)
          .fontSize(13).fontColor($r('app.color.orca_muted')).layoutWeight(1)
        Button('重试', { type: ButtonType.Normal }).height(44).fontSize(13)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.retry())
      }.width('100%').padding({ left: 16, right: 4 })
    }
  }
}

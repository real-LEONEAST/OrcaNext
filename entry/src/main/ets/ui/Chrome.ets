import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { connectionLabel, transportLabel } from './models/Presentation';
import { CARD_PADDING, CARD_RADIUS, CHIP_RADIUS } from './theme/Theme';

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
export struct ConnectionBadge {
  @Prop state: ConnectionState = ConnectionState.Idle;
  @Prop transport?: TransportType = undefined;

  build() {
    Row({ space: 6 }) {
      Row({ space: 5 }) {
        Blank().width(7).height(7).borderRadius(4).backgroundColor(connectionColor(this.state))
        Text(connectionLabel(this.state)).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(connectionColor(this.state)).maxLines(1)
      }
      if (this.transport && this.state === ConnectionState.Connected) {
        Text(transportLabel(this.transport)).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(this.transport === 'relay' ? $r('app.color.orca_relay') : $r('app.color.orca_lan'))
          .backgroundColor(this.transport === 'relay' ? $r('app.color.orca_relay_surface') :
            $r('app.color.orca_lan_surface'))
          .padding({ left: 8, right: 8, top: 4, bottom: 4 }).borderRadius(CHIP_RADIUS).maxLines(1)
      }
    }
  }
}

@Component
export struct HostSwitcher {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  onSelect: (host: HostProfile) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.hosts = this.service!.listHostSnapshots());
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  build() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.hosts, (host: HostSnapshot) => {
          Button({ type: ButtonType.Capsule }) {
            Row({ space: 6 }) {
              Blank().width(7).height(7).borderRadius(4).backgroundColor(connectionColor(host.state))
              Text(host.profile.name).fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor(this.hostId === host.profile.hostId ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.padding({ left: 12, right: 12 })
          }
          .height(40).constraintSize({ maxWidth: 184 })
          .backgroundColor(this.hostId === host.profile.hostId ? $r('app.color.orca_soft_accent') :
            $r('app.color.orca_panel'))
          .accessibilityText(host.profile.name + '，' + connectionLabel(host.state) +
            (this.hostId === host.profile.hostId ? '，当前电脑' : ''))
          .onClick(() => {
            if (this.hostId !== host.profile.hostId) {
              this.onSelect(host.profile);
            }
          })
        }, (host: HostSnapshot) => JSON.stringify([host.profile.hostId, host.profile.name, host.state]))
      }
    }
    .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
  }
}

@Component
export struct PageTitle {
  @Prop title: string = '';
  onBack: () => void = () => {};

  build() {
    Row({ space: 12 }) {
      Button('‹', { type: ButtonType.Normal })
        .accessibilityText('返回')
        .fontSize(27).fontColor($r('app.color.orca_ink'))
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(CHIP_RADIUS).width(44).height(44)
        .onClick(() => this.onBack())
      Text(this.title)
        .fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
    }
    .width('100%')
  }
}

@Component
export struct Notice {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop action: string = '';
  onAction: () => void = () => {};

  build() {
    Column({ space: 10 }) {
      Text(this.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_ink'))
      if (this.detail) {
        Text(this.detail).fontSize(14).fontColor($r('app.color.orca_muted')).lineHeight(22)
      }
      if (this.action) {
        Button(this.action)
          .backgroundColor($r('app.color.orca_soft_accent')).fontColor($r('app.color.orca_accent'))
          .onClick(() => this.onAction())
      }
    }
    .alignItems(HorizontalAlign.Start).padding(CARD_PADDING).width('100%').borderRadius(CARD_RADIUS)
    .backgroundColor($r('app.color.orca_panel')).border({ width: 1, color: $r('app.color.orca_outline') })
  }
}

import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { connectionLabel } from './models/Presentation';
import { localized } from './models/Localized';
import { ReadState } from './models/PageRead';
import { disclosureDirection } from './models/UiPolish';

export function actionFocus(primary: boolean = false): FocusBoxStyle {
  return { margin: LengthMetrics.vp(-2), strokeColor: ColorMetrics.resourceColor(primary ?
    $r('app.color.orca_on_primary') : $r('app.color.orca_rail_active')),
    strokeWidth: LengthMetrics.vp(2) };
}

@Component
export struct DisclosureArrow {
  @Prop expanded: boolean = false;

  build() {
    if (disclosureDirection(this.expanded) === 'down') {
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(16).fontColor([$r('app.color.orca_muted')])
        .accessibilityLevel('no')
    } else {
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.orca_muted')])
        .accessibilityLevel('no')
    }
  }
}

@Component
export struct LoadingSkeleton {
  @Prop label: string = '';
  @Prop chat: boolean = false;
  @Prop rows: number[] = [0, 1, 2];

  build() {
    Column({ space: this.chat ? 20 : 18 }) {
      ForEach(this.rows, (index: number) => {
        Column({ space: 8 }) {
          Blank().width(index % 2 === 0 ? '62%' : '44%').height(12).borderRadius(4)
            .backgroundColor($r('app.color.orca_skeleton'))
          Blank().width(index % 2 === 0 ? '39%' : '30%').height(9).borderRadius(4)
            .backgroundColor($r('app.color.orca_skeleton'))
        }.width(this.chat ? '87%' : '100%').alignItems(HorizontalAlign.Start)
          .alignSelf(this.chat && index % 2 === 1 ? ItemAlign.End : ItemAlign.Start)
      }, (index: number) => index.toString())
    }.width('100%').constraintSize({ maxWidth: 780 }).padding({ left: 16, right: 16, top: 16, bottom: 16 })
      .accessibilityGroup(true).accessibilityText(this.label)
  }
}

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
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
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
      Text(connectionLabel(this.state, this.transport)).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
    }.accessibilityText(connectionLabel(this.state, this.transport))
  }
}

@Component
export struct HostSwitcher {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('syncHosts') hostId: string = '';
  @Prop placeholder: string = '';
  @Prop showTransport: boolean = false;
  onSelect: (host: HostProfile) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  @State private selected?: HostSnapshot = undefined;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.syncHosts());
  }

  private syncHosts(): void {
    this.hosts = this.service!.listHostSnapshots();
    this.selected = this.hosts.find(host => host.profile.hostId === this.hostId);
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private menu(): MenuElement[] {
    return this.hosts.map((host: HostSnapshot): MenuElement => ({
      value: host.profile.name + ' · ' + connectionLabel(host.state, host.connectionTransport),
      action: () => this.onSelect(host.profile)
    }));
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        if (this.selected) {
          Blank().width(7).height(7).borderRadius(4).backgroundColor(connectionColor(this.selected.state))
        }
        Text(this.selected?.profile.name ?? (this.placeholder || localized($r('app.string.host_placeholder')))).fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.showTransport && this.selected?.activeTransport) {
          Text(connectionLabel(this.selected.state, this.selected.activeTransport)).fontSize(12)
            .fontColor($r('app.color.orca_muted')).maxLines(1)
        }
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(20).fontColor([$r('app.color.orca_muted')])
      }
    }
    .constraintSize({ minHeight: 48 }).padding({ left: 8, right: 8, top: 6, bottom: 6 })
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.selected ? this.selected.profile.name + ' · ' +
      connectionLabel(this.selected.state, this.selected.connectionTransport) + ' · ' +
      localized($r('app.string.host_switch')) : (this.placeholder || localized($r('app.string.host_placeholder'))))
    .bindMenu(this.menu())
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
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
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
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
        Text(this.detail).fontSize(13).fontColor($r('app.color.orca_muted')).lineHeight('19fp')
      }
      if (this.action) {
        Button(this.action, { type: ButtonType.Normal }).height(44).padding({ left: 8, right: 8 })
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.onAction())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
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
        Text(this.read.phase === 'slow' ? localized($r('app.string.read_slow')) + ' · ' + this.subject : this.read.problem)
          .fontSize(13).fontColor($r('app.color.orca_muted')).layoutWeight(1)
        Button(localized($r('app.string.action_retry')), { type: ButtonType.Normal }).height(44).fontSize(13)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.retry())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%').padding({ left: 16, right: 4 })
    }
  }
}

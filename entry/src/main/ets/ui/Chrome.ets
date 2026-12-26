import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportType } from '../transport/Transport';
import { connectionLabel } from './models/Presentation';
import { hostSemanticStatus } from './models/Batch1Polish';
import { localized } from './models/Localized';
import { ReadState } from './models/PageRead';
import { disclosureDirection } from './models/UiPolish';
import { SemanticStatusDot } from './primitives/StatusIndicator';
import {
  DISCLOSURE_MS,
  PRESS_OPACITY,
  REDUCED_EFFECTS_STORAGE_KEY,
  motionAnimateParam,
  resolveDisclosureAngle,
  resolvePressScale
} from './theme/Motion';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import {
  HOME_TITLE,
  META,
  NAV_TITLE,
  PAGE_TITLE,
  ROW_SUBTITLE,
  SECTION_HEADER,
  TABULAR_NUMS_FEATURE,
  lineHeightFp
} from './theme/Typography';

export function actionFocus(primary: boolean = false): FocusBoxStyle {
  return { margin: LengthMetrics.vp(-2), strokeColor: ColorMetrics.resourceColor(primary ?
    $r('app.color.orca_on_primary') : $r('app.color.orca_rail_active')),
    strokeWidth: LengthMetrics.vp(2) };
}

@Component
export struct DisclosureArrow {
  @Prop @Watch('syncRotation') expanded: boolean = false;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @State private angle: number = 0;

  aboutToAppear(): void {
    this.angle = resolveDisclosureAngle(disclosureDirection(this.expanded) === 'down');
  }

  private syncRotation(): void {
    const target = resolveDisclosureAngle(disclosureDirection(this.expanded) === 'down');
    if (this.reducedEffects) {
      this.angle = target;
      return;
    }
    try {
      this.getUIContext().animateTo(motionAnimateParam(DISCLOSURE_MS, this.reducedEffects, Curve.EaseOut), () => {
        this.angle = target;
      });
    } catch {
      this.angle = target;
    }
  }

  build() {
    SymbolGlyph($r('sys.symbol.chevron_right'))
      .fontSize(16)
      .fontColor([$r('app.color.orca_muted')])
      .rotate({ angle: this.angle })
      .accessibilityLevel('no')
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
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  action: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(this.glyph).fontSize(22).fontColor([$r('app.color.orca_ink')])
    }
    .width(48).height(48).padding(0).borderRadius(RADIUS.floating).backgroundColor(Color.Transparent)
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({
      pressed: {
        .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
        .opacity(PRESS_OPACITY)
      },
      normal: { .scale({ x: 1, y: 1 }).opacity(1) }
    })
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
  @Prop compact: boolean = false;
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
          SemanticStatusDot({ status: hostSemanticStatus(this.selected.state), dotSize: this.compact ? 8 : 7 })
        }
        Text(this.selected?.profile.name ?? (this.placeholder || localized($r('app.string.host_placeholder'))))
          .fontSize(this.compact ? ROW_SUBTITLE.fontSize : NAV_TITLE.fontSize)
          .lineHeight(lineHeightFp(this.compact ? ROW_SUBTITLE : NAV_TITLE))
          .fontWeight(this.compact ? FontWeight.Regular : FontWeight.Medium)
          .fontColor(this.compact ? $r('app.color.orca_secondary') : $r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.compact && this.showTransport && this.selected?.activeTransport) {
          Text(connectionLabel(this.selected.state, this.selected.activeTransport))
            .fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
        }
        if (this.hosts.length > 1 || !this.compact) {
          SymbolGlyph($r('sys.symbol.chevron_down'))
            .fontSize(this.compact ? 14 : 18)
            .fontColor([$r('app.color.orca_muted')])
        }
      }
    }
    .constraintSize({ minHeight: this.compact ? 30 : 44 })
    .padding(this.compact ? { left: 4, right: 8, top: 3, bottom: 3 } : { left: 8, right: 8, top: 6, bottom: 6 })
    .borderRadius(8)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.selected ? this.selected.profile.name + ' · ' +
      connectionLabel(this.selected.state, this.selected.connectionTransport) + ' · ' +
      localized($r('app.string.host_switch')) : (this.placeholder || localized($r('app.string.host_placeholder'))))
    .bindMenu(this.menu())
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }
}

@Component
export struct PageTitle {
  @Prop title: string = '';
  @Prop showBack: boolean = true;
  @Prop homeStyle: boolean = false;
  onBack: () => void = () => {};

  private titleSpec() {
    if (this.homeStyle) {
      return HOME_TITLE;
    }
    return this.showBack ? NAV_TITLE : PAGE_TITLE;
  }

  build() {
    Row() {
      if (this.showBack) {
        ActionIcon({ glyph: $r('sys.symbol.chevron_left'), label: localized($r('app.string.action_back')), action: this.onBack })
      }
      Text(this.title)
        .fontSize(this.titleSpec().fontSize)
        .lineHeight(lineHeightFp(this.titleSpec()))
        .fontWeight(this.titleSpec().fontWeight)
        .letterSpacing(this.titleSpec().letterSpacing)
        .fontColor($r('app.color.orca_ink'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        .padding({ left: this.showBack ? 0 : SCREEN_INSET, right: SCREEN_INSET })
    }.width('100%').constraintSize({ minHeight: this.showBack ? 52 : 56 }).alignItems(VerticalAlign.Center)
  }
}

@Component
export struct SectionHeader {
  @Prop title: string = '';
  @Prop count: number = 0;
  @Prop actionLabel: string = '';
  @Prop actionEnabled: boolean = true;
  onAction: () => void = () => {};

  build() {
    Row({ space: 6 }) {
      Text(this.title)
        .fontSize(SECTION_HEADER.fontSize)
        .lineHeight(lineHeightFp(SECTION_HEADER))
        .fontWeight(SECTION_HEADER.fontWeight)
        .fontColor($r('app.color.orca_secondary'))
        .maxLines(1)
      if (this.count > 0) {
        Text(this.count.toString())
          .fontSize(META.fontSize)
          .lineHeight(lineHeightFp(META))
          .fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor($r('app.color.orca_muted'))
          .maxLines(1)
      }
      Blank()
      if (this.actionLabel) {
        Button(this.actionLabel, { type: ButtonType.Normal })
          .constraintSize({ minHeight: 34 })
          .padding({ left: 8, right: 6 })
          .fontSize(SECTION_HEADER.fontSize)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_accent'))
          .borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent)
          .enabled(this.actionEnabled)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .hoverEffect(HoverEffect.Highlight)
          .focusBox(actionFocus())
          .onClick(() => this.onAction())
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 2, top: 14, bottom: 6 })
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
          .borderRadius(RADIUS.control)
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
          .borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.retry())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }.width('100%').padding({ left: 16, right: 4 })
    }
  }
}

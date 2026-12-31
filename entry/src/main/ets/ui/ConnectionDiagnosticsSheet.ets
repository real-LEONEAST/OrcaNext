import { actionFocus } from './Chrome';
import { RADIUS } from './theme/Theme';
import { pasteboard } from '@kit.BasicServicesKit';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import {
  DiagnosticChannel, DiagnosticEvent, DiagnosticPreference, DiagnosticStage, DiagnosticStatus, diagnosticChannel
} from '../session/ConnectionDiagnostics';
import { ConnectionState } from '../session/HostSession';
import { RecoveryFailure, RecoverySample, RecoverySummary, RecoveryTrigger } from '../session/RecoveryMetrics';
import { IconButton } from './IconControls';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { connectionLabel, faultMessage, friendlyError } from './models/Presentation';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import {
  META, ROW_SUBTITLE, SECTION_HEADER, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';

@Component
export struct ConnectionDiagnosticsSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostProvidesTitle: boolean = false;
  @Prop hostId: string = '';
  @LocalStorageLink('diagnosticPairRequest') diagnosticPairRequest: string = '';
  @State private host?: HostSnapshot = undefined;
  @State private events: DiagnosticEvent[] = [];
  @State private recovery: RecoverySummary = { count: 0, canceled: 0, duplicates: 0, reused: 0, reconnected: 0 };
  @State private reconnecting: boolean = false;
  @State private problem: string = '';
  private stopObserving?: () => void;
  private stopLog?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      this.host = this.service!.getHostSnapshot(this.hostId);
      if (this.host?.state === ConnectionState.Connected) this.problem = '';
    });
    if (this.host) {
      const log = this.service!.diagnosticsFor(this.hostId);
      this.stopLog = log.observe(() => {
        this.events = log.entries.reverse();
        this.recovery = log.recovery.summary();
      });
    }
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
    this.stopLog?.();
  }

  private status(): DiagnosticStatus {
    switch (this.host?.state) {
      case ConnectionState.Connected: return DiagnosticStatus.Ready;
      case ConnectionState.Connecting: return DiagnosticStatus.Connecting;
      case ConnectionState.Reconnecting: return DiagnosticStatus.Reconnecting;
      case ConnectionState.Failed: return DiagnosticStatus.Failed;
      default: return DiagnosticStatus.Idle;
    }
  }

  private channel(): DiagnosticChannel | undefined {
    return this.host?.connectionTransport ? diagnosticChannel(this.host.connectionTransport) : undefined;
  }

  private preference(): DiagnosticPreference {
    switch (this.host?.transportPreference) {
      case 'lan': return DiagnosticPreference.Lan;
      case 'relay': return DiagnosticPreference.Relay;
      default: return DiagnosticPreference.Auto;
    }
  }

  private channelText(channel?: DiagnosticChannel): string {
    switch (channel) {
      case DiagnosticChannel.Lan: return localized($r('app.string.diag_channel_lan'));
      case DiagnosticChannel.Relay: return localized($r('app.string.diag_channel_relay'));
      default: return localized($r('app.string.aux_none'));
    }
  }

  private stageText(stage: DiagnosticStage): string {
    switch (stage) {
      case DiagnosticStage.Dial: return localized($r('app.string.diag_stage_dial'));
      case DiagnosticStage.Route: return localized($r('app.string.diag_stage_route'));
      case DiagnosticStage.Handshake: return localized($r('app.string.diag_stage_handshake'));
      case DiagnosticStage.Ready: return localized($r('app.string.diag_stage_ready'));
      case DiagnosticStage.Reconnect: return localized($r('app.string.diag_stage_reconnect'));
      default: return localized($r('app.string.diag_stage_error'));
    }
  }

  private preferenceText(preference: DiagnosticPreference): string {
    switch (preference) {
      case DiagnosticPreference.Lan: return localized($r('app.string.diag_pref_lan'));
      case DiagnosticPreference.Relay: return localized($r('app.string.diag_pref_relay'));
      default: return localized($r('app.string.diag_pref_auto'));
    }
  }

  private triggerText(trigger: RecoveryTrigger): string {
    switch (trigger) {
      case RecoveryTrigger.Foreground: return localized($r('app.string.diag_recovery_foreground'));
      case RecoveryTrigger.Available: return localized($r('app.string.diag_recovery_available'));
      case RecoveryTrigger.WifiToCell: return localized($r('app.string.diag_recovery_wifi_cell'));
      case RecoveryTrigger.CellToWifi: return localized($r('app.string.diag_recovery_cell_wifi'));
      default: return localized($r('app.string.diag_recovery_changed'));
    }
  }

  private outcome(sample: RecoverySample): string {
    if (sample.channel) {
      return localizedArgs(sample.replaced ? $r('app.string.diag_recovery_replaced') :
        $r('app.string.diag_recovery_retained'), this.channelText(diagnosticChannel(sample.channel)));
    }
    switch (sample.failure) {
      case RecoveryFailure.Network: return localized($r('app.string.diag_recovery_network'));
      case RecoveryFailure.Timeout: return localized($r('app.string.diag_recovery_timeout'));
      case RecoveryFailure.RateLimit: return localized($r('app.string.diag_recovery_rate_limit'));
      case RecoveryFailure.Authentication: return localized($r('app.string.diag_recovery_auth'));
      case RecoveryFailure.Lease: return localized($r('app.string.diag_recovery_lease'));
      case RecoveryFailure.Storage: return localized($r('app.string.diag_recovery_storage'));
      case RecoveryFailure.Other: return localized($r('app.string.diag_recovery_other'));
      default: return localized($r('app.string.diag_recovery_canceled'));
    }
  }

  private duration(ms?: number): string {
    return ms === undefined ? '—' : localizedArgs($r('app.string.diag_recovery_duration'), ms);
  }

  private statusValue(): string {
    return connectionLabel(this.host!.state,
      this.host!.state === ConnectionState.Connected ? undefined : this.host!.connectionTransport);
  }

  private eventTime(time: number): string {
    const date = new Date(time);
    const month = date.getMonth() + 1;
    const day = date.getDate();
    const hour = date.getHours();
    const minute = date.getMinutes();
    return (month < 10 ? '0' + month.toString() : month.toString()) + '-' +
      (day < 10 ? '0' + day.toString() : day.toString()) + ' ' +
      (hour < 10 ? '0' + hour.toString() : hour.toString()) + ':' +
      (minute < 10 ? '0' + minute.toString() : minute.toString());
  }

  private eventTitle(event: DiagnosticEvent): string {
    return this.channelText(event.channel) + ' · ' + this.stageText(event.stage) + ' · ' + event.code +
      (event.nativeCode ? ' · ' + event.nativeCode : '');
  }

  @Builder
  infoRow(label: string, value: string, danger: boolean) {
    Row({ space: 12 }) {
      Text(label).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary')).width(92).flexShrink(0)
      Text(value).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor(danger ? $r('app.color.orca_danger') : $r('app.color.orca_ink'))
        .layoutWeight(1).wordBreak(WordBreak.BREAK_WORD)
    }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 }).alignItems(VerticalAlign.Top)
  }

  @Builder
  recoverySection() {
    GroupedCard() {
      Column({ space: 8 }) {
        Text(localized($r('app.string.diag_recovery_title'))).fontSize(SECTION_HEADER.fontSize)
          .lineHeight(lineHeightFp(SECTION_HEADER)).fontWeight(SECTION_HEADER.fontWeight)
          .fontColor($r('app.color.orca_secondary'))
        if (this.recovery.latest) {
          Text(localizedArgs($r('app.string.diag_recovery_latest'), this.triggerText(this.recovery.latest.trigger),
            this.duration(this.recovery.latest.elapsedMs), this.outcome(this.recovery.latest)))
            .fontSize(14).fontColor($r('app.color.orca_ink'))
          Text(localizedArgs($r('app.string.diag_recovery_business'), this.duration(this.recovery.latest.businessMs)))
            .fontSize(14).fontColor($r('app.color.orca_muted'))
          Text(localizedArgs($r('app.string.diag_recovery_samples'), this.recovery.count, this.recovery.canceled,
            this.recovery.failureRate === undefined ? '—' : (this.recovery.failureRate * 100).toFixed(1) + '%'))
            .fontSize(14).fontColor($r('app.color.orca_ink'))
          Text(localizedArgs($r('app.string.diag_recovery_percentiles'), this.duration(this.recovery.p50),
            this.duration(this.recovery.p95))).fontSize(14).fontColor($r('app.color.orca_ink'))
        } else {
          Text(localized($r('app.string.diag_recovery_empty'))).fontSize(14).fontColor($r('app.color.orca_muted'))
        }
        Text(localizedArgs($r('app.string.diag_recovery_duplicates'), this.recovery.duplicates))
          .fontSize(14).fontColor($r('app.color.orca_muted'))
        Text(localized($r('app.string.diag_recovery_window'))).fontSize(META.fontSize)
          .lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }
  }

  private async copy(): Promise<void> {
    try {
      const report = this.service!.diagnosticsFor(this.hostId).report(this.status(), this.preference(), this.channel());
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, report));
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.aux_copied_diagnostics')) });
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.aux_copy_failed')) });
    }
  }

  private async reconnect(): Promise<void> {
    this.reconnecting = true;
    this.problem = '';
    try {
      await this.service!.reconnectHost(this.hostId);
    } catch (error) {
      if (!this.host?.fault) {
        this.problem = friendlyError(error as Error, localized($r('app.string.aux_connect_failed_retry')));
      }
    } finally {
      this.reconnecting = false;
    }
  }

  private pair(): void {
    this.diagnosticPairRequest = this.hostId;
  }

  build() {
    Column() {
      if (!this.hostProvidesTitle || this.host) {
        Row({ space: 8 }) {
          if (!this.hostProvidesTitle) {
            Text(localized($r('app.string.aux_diagnostics_title')))
              .fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).layoutWeight(1)
          }
          if (this.host) {
            IconButton({ glyph: $r('app.media.ui_clipboard_list'), showLabel: this.hostProvidesTitle,
              label: localized($r('app.string.aux_copy_diagnostics')), action: () => this.copy() })
          }
        }.width('100%').constraintSize({ maxWidth: 560 }).padding({ left: 20, right: 20, top: 8 })
          .alignItems(VerticalAlign.Center).justifyContent(FlexAlign.Start)
      }
      this.details()
    }.width('100%').height('100%')
  }

  @Builder
  private details() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.host) {
          GroupedCard() {
            this.infoRow(t('chat_ui_diag_status', '状态'), this.statusValue(), false)
            GroupedDivider({ insetStart: 16 })
            this.infoRow(t('chat_ui_diag_channel', '当前通道'), this.channelText(this.channel()), false)
            GroupedDivider({ insetStart: 16 })
            this.infoRow(t('chat_ui_diag_preference', '连接偏好'), this.preferenceText(this.preference()), false)
            if (this.host.fault) {
              GroupedDivider({ insetStart: 16 })
              Column({ space: 4 }) {
                Text(faultMessage(this.host.fault, localized($r('app.string.ws_connect_failed'))))
                  .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                  .fontColor(this.host.fault.warning ? $r('app.color.orca_secondary') : $r('app.color.orca_danger'))
                  .width('100%')
                Text(this.host.fault.code + (this.host.fault.nativeCode ? ' · ' + this.host.fault.nativeCode : ''))
                  .fontSize(META.fontSize).lineHeight(lineHeightFp(META)).fontColor($r('app.color.orca_muted'))
                  .fontFeature(TABULAR_NUMS_FEATURE).width('100%')
              }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 }).alignItems(HorizontalAlign.Start)
            }
          }
          if (this.host.fault?.action === 'pair') {
            Button({ type: ButtonType.Normal }) {
              Text(localized($r('app.string.pairing_again')))
                .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_on_create_action'))
            }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
              .backgroundColor($r('app.color.orca_create_action'))
              .enabled(!this.reconnecting).onClick(() => this.pair())
              .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          } else {
            Button({ type: ButtonType.Normal }) {
              Text(this.reconnecting ? localized($r('app.string.aux_reconnecting')) :
                localized($r('app.string.host_reconnect')))
                .fontSize(16).fontWeight(FontWeight.Medium)
                .fontColor(this.reconnecting ? $r('app.color.orca_send_disabled_ink') : $r('app.color.orca_on_create_action'))
            }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
              .backgroundColor(this.reconnecting ? $r('app.color.orca_send_disabled') : $r('app.color.orca_create_action'))
              .enabled(!this.reconnecting).onClick(() => this.reconnect())
              .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          }
          if (this.problem) {
            Text(this.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
          }
          this.recoverySection()
          Text(localized($r('app.string.aux_recent_events')))
            .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary')).width('100%')
            .padding({ left: 4, top: 4 })
          if (!this.events.length) {
            Text(localized($r('app.string.aux_no_events'))).fontSize(14).fontColor($r('app.color.orca_muted'))
              .width('100%').padding({ left: 4 })
          } else {
            GroupedCard() {
              ForEach(this.events, (event: DiagnosticEvent, index: number) => {
                if (index > 0) {
                  GroupedDivider({ insetStart: 16 })
                }
                Row({ space: 12 }) {
                  Text(this.eventTime(event.time)).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                    .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_muted'))
                    .width(82).flexShrink(0).padding({ top: 1 })
                  Text(this.eventTitle(event)).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                    .fontColor($r('app.color.orca_ink')).layoutWeight(1).wordBreak(WordBreak.BREAK_WORD)
                }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 }).alignItems(VerticalAlign.Top)
                  .accessibilityText(this.eventTitle(event) + '，' +
                    localizedArgs($r('app.string.aux_event_ms'), new Date(event.time).toLocaleString(), event.elapsedMs))
              }, (event: DiagnosticEvent, index: number) => event.time.toString() + '/' + index)
            }
          }
        } else {
          Text(localized($r('app.string.aux_host_removed'))).fontSize(14).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').constraintSize({ maxWidth: 560 }).padding({ left: 20, right: 20, top: 8, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
  }
}

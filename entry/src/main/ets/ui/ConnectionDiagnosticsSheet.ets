import { actionFocus } from './Chrome';
import { RADIUS } from './theme/Theme';
import { pasteboard } from '@kit.BasicServicesKit';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import {
  DiagnosticChannel, DiagnosticEvent, DiagnosticPreference, DiagnosticStage, DiagnosticStatus, diagnosticChannel
} from '../session/ConnectionDiagnostics';
import { ConnectionState } from '../session/HostSession';
import { RecoveryFailure, RecoverySample, RecoverySummary, RecoveryTrigger } from '../session/RecoveryMetrics';
import { localized, localizedArgs } from './models/Localized';
import { connectionLabel, faultMessage, friendlyError } from './models/Presentation';

@Component
export struct ConnectionDiagnosticsSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @LocalStorageLink('diagnosticPairRequest') diagnosticPairRequest: string = '';
  @State private host?: HostSnapshot = undefined;
  @State private events: DiagnosticEvent[] = [];
  @State private recovery: RecoverySummary = { count: 0, canceled: 0, duplicates: 0 };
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

  @Builder
  recoverySection() {
    Column({ space: 8 }) {
      Text($r('app.string.diag_recovery_title')).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink'))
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
        Text($r('app.string.diag_recovery_empty')).fontSize(14).fontColor($r('app.color.orca_muted'))
      }
      Text(localizedArgs($r('app.string.diag_recovery_duplicates'), this.recovery.duplicates))
        .fontSize(14).fontColor($r('app.color.orca_muted'))
      Text($r('app.string.diag_recovery_window')).fontSize(13).fontColor($r('app.color.orca_muted'))
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(RADIUS.control)
      .backgroundColor($r('app.color.orca_raised'))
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

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text($r('app.string.aux_diagnostics_title')).fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        if (this.host) {
          Text(localizedArgs($r('app.string.aux_status_label'), connectionLabel(this.host.state,
            this.host.state === ConnectionState.Connected ? undefined : this.host.connectionTransport)))
            .fontSize(15).fontColor($r('app.color.orca_ink'))
          Text(localizedArgs($r('app.string.aux_channel_label'), this.channelText(this.channel()))).fontSize(14).fontColor($r('app.color.orca_muted'))
          Text(localizedArgs($r('app.string.aux_preference_label'), this.preferenceText(this.preference()))).fontSize(14).fontColor($r('app.color.orca_muted'))
          if (this.host.fault) {
            Text(faultMessage(this.host.fault, localized($r('app.string.ws_connect_failed'))))
              .fontSize(14).fontColor(this.host.fault.warning ? $r('app.color.orca_secondary') : $r('app.color.orca_danger'))
            Text(this.host.fault.code + (this.host.fault.nativeCode ? ' · ' + this.host.fault.nativeCode : ''))
              .fontSize(13).fontColor($r('app.color.orca_muted'))
            if (this.host.fault.action === 'pair') {
              Button(localized($r('app.string.pairing_again')), { type: ButtonType.Normal })
                .width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
                .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_accent'))
                .enabled(!this.reconnecting).onClick(() => this.diagnosticPairRequest = this.hostId)
                .focusBox(actionFocus())
            }
          }
          Button(localized($r('app.string.aux_copy_diagnostics'))).width('100%').constraintSize({ minHeight: 48 })
            .fontColor($r('app.color.orca_on_primary')).backgroundColor($r('app.color.orca_primary'))
            .onClick(() => this.copy())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          Button(this.reconnecting ? localized($r('app.string.aux_reconnecting')) :
      localized($r('app.string.host_reconnect')), { type: ButtonType.Normal })
            .width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_accent')).enabled(!this.reconnecting).onClick(() => this.reconnect())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          if (this.problem) {
            Text(this.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
          }
          this.recoverySection()
          Text($r('app.string.aux_recent_events')).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          if (!this.events.length) {
            Text($r('app.string.aux_no_events')).fontSize(14).fontColor($r('app.color.orca_muted'))
          }
          ForEach(this.events, (event: DiagnosticEvent) => {
            Column({ space: 4 }) {
              Text(this.channelText(event.channel) + ' · ' + this.stageText(event.stage) + ' · ' + event.code +
                (event.nativeCode ? ' · ' + event.nativeCode : ''))
                .fontSize(14).fontColor($r('app.color.orca_ink'))
              Text(localizedArgs($r('app.string.aux_event_ms'), new Date(event.time).toLocaleString(), event.elapsedMs))
                .fontSize(13).fontColor($r('app.color.orca_muted'))
            }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(8)
              .backgroundColor($r('app.color.orca_raised'))
          }, (event: DiagnosticEvent, index: number) => event.time.toString() + '/' + index)
        } else {
          Text($r('app.string.aux_host_removed')).fontSize(14).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').constraintSize({ maxWidth: 560 }).padding({ left: 20, right: 20, top: 8, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

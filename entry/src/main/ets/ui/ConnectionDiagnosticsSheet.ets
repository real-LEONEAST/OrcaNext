import { actionFocus } from './Chrome';
import { pasteboard } from '@kit.BasicServicesKit';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import {
  DiagnosticChannel, DiagnosticEvent, DiagnosticPreference, DiagnosticStatus, diagnosticChannel
} from '../session/ConnectionDiagnostics';
import { ConnectionState } from '../session/HostSession';
import { connectionLabel, friendlyError } from './models/Presentation';

@Component
export struct ConnectionDiagnosticsSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @State private host?: HostSnapshot = undefined;
  @State private events: DiagnosticEvent[] = [];
  @State private reconnecting: boolean = false;
  @State private problem: string = '';
  private stopObserving?: () => void;
  private stopLog?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.host = this.service!.getHostSnapshot(this.hostId));
    if (this.host) {
      const log = this.service!.diagnosticsFor(this.hostId);
      this.stopLog = log.observe(() => this.events = log.entries.reverse());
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

  private async copy(): Promise<void> {
    try {
      const report = this.service!.diagnosticsFor(this.hostId).report(this.status(), this.preference(), this.channel());
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, report));
      this.getUIContext().getPromptAction().showToast({ message: '已复制脱敏诊断' });
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '无法复制诊断' });
    }
  }

  private async reconnect(): Promise<void> {
    this.reconnecting = true;
    this.problem = '';
    try {
      await this.service!.reconnectHost(this.hostId);
    } catch (error) {
      this.problem = friendlyError(error as Error, '连接失败，请稍后重试。');
    } finally {
      this.reconnecting = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('连接诊断').fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        if (this.host) {
          Text('状态　' + connectionLabel(this.host.state, this.host.state === ConnectionState.Connected ?
            undefined : this.host.connectionTransport)).fontSize(15).fontColor($r('app.color.orca_ink'))
          Text('当前通道　' + (this.channel() ?? '无')).fontSize(14).fontColor($r('app.color.orca_muted'))
          Text('连接偏好　' + this.preference()).fontSize(14).fontColor($r('app.color.orca_muted'))
          Button('复制脱敏诊断').width('100%').constraintSize({ minHeight: 48 })
            .fontColor($r('app.color.orca_on_primary')).backgroundColor($r('app.color.orca_primary'))
            .onClick(() => this.copy())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          Button(this.reconnecting ? '正在重新连接…' : '重新连接', { type: ButtonType.Normal })
            .width('100%').constraintSize({ minHeight: 48 }).backgroundColor($r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_accent')).enabled(!this.reconnecting).onClick(() => this.reconnect())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
          if (this.problem) {
            Text(this.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
          }
          Text('最近连接记录').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          if (!this.events.length) {
            Text('暂无连接记录').fontSize(14).fontColor($r('app.color.orca_muted'))
          }
          ForEach(this.events, (event: DiagnosticEvent) => {
            Column({ space: 4 }) {
              Text(event.channel + ' · ' + event.stage + ' · ' + event.code)
                .fontSize(14).fontColor($r('app.color.orca_ink'))
              Text(new Date(event.time).toLocaleString() + ' · ' + event.elapsedMs + ' 毫秒')
                .fontSize(13).fontColor($r('app.color.orca_muted'))
            }.width('100%').padding(12).alignItems(HorizontalAlign.Start).borderRadius(8)
              .backgroundColor($r('app.color.orca_raised'))
          }, (event: DiagnosticEvent, index: number) => event.time.toString() + '/' + index)
        } else {
          Text('这台电脑已移除。').fontSize(14).fontColor($r('app.color.orca_muted'))
        }
      }.width('100%').constraintSize({ maxWidth: 560 }).padding({ left: 20, right: 20, top: 8, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top)
  }
}

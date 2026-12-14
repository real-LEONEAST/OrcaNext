import { bundleManager } from '@kit.AbilityKit';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { AgentLiveView } from '../app/AgentLiveView';
import { AgentNotify } from '../app/AgentNotify';
import { HarmonyPush } from '../app/HarmonyPush';
import { PageTitle } from './Chrome';
import { HostRow } from './HomePage';
import { ThemeMode, themeLabel } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';
import { AccountUsageSheet } from './AccountUsageSheet';
import { ConnectionState } from '../session/HostSession';
import { IconListRow } from './IconControls';
import { HarmonyPushSheet } from './HarmonyPushSheet';

const THEMES: ThemeMode[] = ['system', 'light', 'dark'];
type SettingsSheet = 'usage' | 'appearance' | 'computers' | 'about' | 'push';

@Component
export struct SettingsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop wide: boolean = false;
  @Prop showBack: boolean = true;
  onBack: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  @StorageProp('orcaThemeMode') private themeMode: ThemeMode = 'system';
  @State private hosts: HostSnapshot[] = [];
  @State private version: string = '';
  @State private usageHost: string = '';
  @State private sheetOpen: boolean = false;
  @State private sheetKind: SettingsSheet = 'appearance';
  @State private notifyEnabled: boolean = true;
  @State private notifyPermission: boolean = false;
  private openDiagnosticAfterClose: string = '';
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.hosts = this.service!.listHostSnapshots());
    this.notifyEnabled = this.notifier()?.enabled() ?? true;
    this.notifier()?.permissionGranted().then(granted => this.notifyPermission = granted).catch(() => {});
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      .then(info => this.version = info.versionName).catch(() => this.version = '无法读取');
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private setTheme(mode: ThemeMode): void {
    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.set(mode).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: '无法保存外观设置' });
    });
  }

  private push(): HarmonyPush | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<HarmonyPush>('orcaHarmonyPush');
  }

  private notifier(): AgentNotify | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<AgentNotify>('orcaAgentNotify');
  }

  private liveViewStatus(): string {
    return this.getUIContext().getSharedLocalStorage()?.get<AgentLiveView>('orcaAgentLiveView')?.statusLabel() ??
      '不可用';
  }

  private async toggleNotify(): Promise<void> {
    const notify = this.notifier();
    if (!notify) {
      return;
    }
    const next = !this.notifyEnabled;
    const changed = await notify.setEnabled(next);
    this.notifyEnabled = changed ? next : notify.enabled();
    this.notifyPermission = await notify.permissionGranted();
    if (next && !changed) {
      this.getUIContext().getPromptAction().showToast({ message: '请在系统设置中允许通知' });
    }
  }

  @Builder
  groupTitle(title: string) {
    Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_muted'))
      .padding({ left: 10, top: 16, bottom: 6 })
  }

  @Builder
  line() {
    Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 43, right: 12 })
  }

  @Builder
  appearance() {
    Column() {
      ForEach(THEMES, (mode: ThemeMode, index: number) => {
        if (index > 0) {
          this.line()
        }
        IconListRow({ glyph: $r('app.media.ui_sun'), label: themeLabel(mode), selected: mode === this.themeMode,
          arrow: false, action: () => this.setTheme(mode) })
      }, (mode: ThemeMode) => mode)
    }.width('100%').padding({ left: 12, right: 12 })
  }

  @Builder
  computers() {
    Scroll() {
      Column() {
        ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
          HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!,
            service: this.service, settings: true, onDiagnostics: (hostId: string) => {
              this.openDiagnosticAfterClose = hostId;
              this.sheetOpen = false;
            } })
        }, (id: string) => id)
        if (!this.hosts.length) {
          Text('配对电脑后可以选择连接方式。').fontSize(14).fontColor($r('app.color.orca_muted')).padding(16)
        }
      }.width('100%')
    }.width('100%').align(Alignment.Top)
  }

  @Builder
  about() {
    Column({ space: 8 }) {
      Text('OrcaNext').fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      Text('HarmonyOS NEXT 原生伴侣').fontSize(14).fontColor($r('app.color.orca_muted'))
      Text('版本 ' + this.version).fontSize(14).fontColor($r('app.color.orca_muted'))
      Text('MIT 开源协议').fontSize(14).fontColor($r('app.color.orca_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
  }

  private openSheet(kind: SettingsSheet): void {
    this.sheetKind = kind;
    this.sheetOpen = true;
  }

  private sheetTitle(): string {
    switch (this.sheetKind) {
      case 'usage': return '账号用量';
      case 'computers': return '电脑连接偏好';
      case 'about': return '关于 OrcaNext';
      case 'push': return '离线通知';
      default: return '外观';
    }
  }

  @Builder
  settingsSheet() {
    if (this.sheetKind === 'usage') {
      AccountUsageSheet({ service: this.service, hostId: this.usageHost })
    } else if (this.sheetKind === 'computers') {
      this.computers()
    } else if (this.sheetKind === 'about') {
      this.about()
    } else if (this.sheetKind === 'push') {
      HarmonyPushSheet({ push: this.push() })
    } else {
      this.appearance()
    }
  }

  build() {
    Column() {
      PageTitle({ title: '设置', showBack: !this.wide && this.showBack, onBack: this.onBack })
      Scroll() {
        Column() {
          this.groupTitle('偏好设置')
          Column() {
            IconListRow({ glyph: $r('app.media.ui_sun'), label: '外观', detail: themeLabel(this.themeMode),
              action: () => this.openSheet('appearance') })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_activity'), label: '系统通知',
              detail: this.notifyEnabled ? (this.notifyPermission ? '已开启' : '待系统授权') : '已关闭', arrow: false,
              action: () => this.toggleNotify() })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_activity'), label: '实况窗', detail: this.liveViewStatus(),
              arrow: false })
            this.line()
            IconListRow({ glyph: $r('app.media.nav_feed'), label: '离线通知', action: () => this.openSheet('push') })
          }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))

          this.groupTitle('电脑')
          Column() {
            IconListRow({ glyph: $r('app.media.ui_monitor'), label: '电脑连接偏好', action: () => this.openSheet('computers') })
            ForEach(this.hosts, (host: HostSnapshot) => {
              this.line()
              IconListRow({ glyph: $r('app.media.nav_usage'), label: '账号用量', detail: host.profile.name,
                available: host.state === ConnectionState.Connected, action: () => {
                  this.usageHost = host.profile.hostId;
                  this.openSheet('usage');
                } })
              this.line()
              IconListRow({ glyph: $r('app.media.ui_activity'), label: '连接诊断', detail: host.profile.name,
                action: () => this.onDiagnostics(host.profile.hostId) })
            }, (host: HostSnapshot) => host.profile.hostId + '/' + host.state + '/' + host.profile.name)
          }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))

          this.groupTitle('关于')
          Column() {
            IconListRow({ glyph: $r('app.media.ui_info'), label: '关于 OrcaNext', detail: this.version,
              action: () => this.openSheet('about') })
          }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))
        }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, bottom: 16 })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.wide ? $r('app.color.orca_list_surface') : $r('app.color.orca_grouped'))
    .bindSheet($$this.sheetOpen, this.settingsSheet(), { title: { title: this.sheetTitle() },
      height: this.sheetKind === 'usage' || this.sheetKind === 'push' ? SheetSize.LARGE : this.sheetKind === 'computers' ? '55%' : 235,
      showClose: true, preferType: SheetType.BOTTOM, backgroundColor: this.sheetKind === 'usage' || this.sheetKind === 'push' ?
        $r('app.color.orca_grouped') : $r('app.color.orca_panel'), onDisappear: () => {
        if (this.openDiagnosticAfterClose) {
          const id = this.openDiagnosticAfterClose;
          this.openDiagnosticAfterClose = '';
          this.onDiagnostics(id);
        }
      } })
  }
}

import { bundleManager } from '@kit.AbilityKit';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { PageTitle, actionFocus } from './Chrome';
import { HostRow } from './HomePage';
import { ThemeMode, themeLabel } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';
import { AccountUsageSheet } from './AccountUsageSheet';
import { ConnectionState } from '../session/HostSession';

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
  @State private usageOpen: boolean = false;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.hosts = this.service!.listHostSnapshots());
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      .then(info => this.version = info.versionName).catch(() => this.version = '无法读取');
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private setTheme(index: number): void {
    const mode: ThemeMode = index === 1 ? 'light' : index === 2 ? 'dark' : 'system';
    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.set(mode).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: '无法保存外观设置' });
    });
  }

  @Builder
  section(title: string) {
    Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_muted'))
      .padding({ left: 16, top: 20, bottom: 8 })
  }

  build() {
    Column() {
      PageTitle({ title: '设置', showBack: !this.wide && this.showBack, onBack: this.onBack })
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      }
      Scroll() {
        Column() {
          this.section('外观')
          Row() {
            Text('颜色模式').fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
            Select([{ value: '跟随系统' }, { value: '浅色' }, { value: '深色' }])
              .selected(this.themeMode === 'light' ? 1 : this.themeMode === 'dark' ? 2 : 0)
              .value(themeLabel(this.themeMode))
              .accessibilityText('颜色模式，' + themeLabel(this.themeMode)).focusBox(actionFocus())
              .onSelect(index => this.setTheme(index))
          }.constraintSize({ minHeight: 56 }).width('100%').padding({ left: 16, right: 16 })
            .backgroundColor($r('app.color.orca_panel'))
          this.section('电脑连接偏好')
          if (this.hosts.length) {
            Column() {
              ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
                HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!,
                  service: this.service, settings: true, onDiagnostics: this.onDiagnostics })
              }, (id: string) => id)
            }.backgroundColor($r('app.color.orca_panel'))
          } else {
            Text('配对电脑后可以选择连接方式。').fontSize(14).fontColor($r('app.color.orca_muted')).padding(16)
          }
          if (this.hosts.length) {
            this.section('账号用量')
            ForEach(this.hosts, (host: HostSnapshot) => {
              Button(host.profile.name + ' · 账号用量', { type: ButtonType.Normal })
                .width('100%').constraintSize({ minHeight: 44 }).backgroundColor($r('app.color.orca_panel'))
                .fontColor($r('app.color.orca_ink')).enabled(host.state === ConnectionState.Connected).onClick(() => {
                  this.usageHost = host.profile.hostId;
                  this.usageOpen = true;
                })
            }, (host: HostSnapshot) => host.profile.hostId + '/' + host.state)
          }
          this.section('连接诊断')
          if (this.hosts.length) {
            ForEach(this.hosts, (host: HostSnapshot) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  Text(host.profile.name).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.orca_muted')])
                }.width('100%')
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .backgroundColor($r('app.color.orca_panel')).accessibilityText(host.profile.name + '，连接诊断')
                .onClick(() => this.onDiagnostics(host.profile.hostId))
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
                .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
            }, (host: HostSnapshot) => host.profile.hostId + host.profile.name)
          } else {
            Text('配对电脑后可以查看连接记录。').fontSize(14).fontColor($r('app.color.orca_muted')).padding(16)
          }
          this.section('关于')
          Column({ space: 6 }) {
            Text('OrcaNext · HarmonyOS NEXT 原生伴侣').fontSize(15).fontColor($r('app.color.orca_ink'))
            Text('版本　' + (this.version || '正在读取')).fontSize(14).fontColor($r('app.color.orca_muted'))
            Text('本项目采用 MIT 开源协议。').fontSize(14).fontColor($r('app.color.orca_muted'))
          }.width('100%').padding(16).alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.orca_panel'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      .backgroundColor(this.wide ? $r('app.color.orca_list_surface') : $r('app.color.orca_grouped'))
    }.width('100%').height('100%')
    .bindSheet($$this.usageOpen, this.usageSheet(), {
      title: { title: '账号用量' }, height: SheetSize.LARGE, showClose: true
    })
  }

  @Builder
  usageSheet() {
    AccountUsageSheet({ service: this.service, hostId: this.usageHost })
  }
}

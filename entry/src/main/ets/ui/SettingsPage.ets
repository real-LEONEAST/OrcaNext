import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { PageTitle } from './Chrome';
import { HostRow } from './HomePage';
import { ThemeMode, themeLabel } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';

@Component
export struct SettingsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop wide: boolean = false;
  onBack: () => void = () => {};
  @StorageProp('orcaThemeMode') private themeMode: ThemeMode = 'system';
  @State private hosts: HostSnapshot[] = [];
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.hosts = this.service!.listHostSnapshots());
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
      PageTitle({ title: '设置', showBack: !this.wide, onBack: this.onBack })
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
              .onSelect(index => this.setTheme(index))
          }.height(56).width('100%').padding({ left: 16, right: 16 }).backgroundColor($r('app.color.orca_panel'))
          if (this.hosts.length) {
            this.section('电脑连接偏好')
            Column() {
              ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
                HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!,
                  service: this.service, settings: true })
              }, (id: string) => id)
            }.backgroundColor($r('app.color.orca_panel'))
          }
          this.section('关于')
          Text('OrcaNext · HarmonyOS NEXT 原生伴侣')
            .fontSize(15).fontColor($r('app.color.orca_ink')).height(56).width('100%')
            .padding({ left: 16 }).backgroundColor($r('app.color.orca_panel'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      .backgroundColor(this.wide ? $r('app.color.orca_list_surface') : $r('app.color.orca_grouped'))
    }.width('100%').height('100%')
  }
}

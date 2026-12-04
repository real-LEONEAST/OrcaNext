import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportPreference } from '../transport/Transport';
import { ConnectionBadge, Notice } from './Chrome';
import { friendlyError } from './models/Presentation';
import { CARD_PADDING, CARD_RADIUS, CHIP_RADIUS, PAGE_GAP, ThemeMode, themeLabel } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';

@Component
struct HostCard {
  @Require service?: OrcaClientService = undefined;
  @Prop host?: HostSnapshot = undefined;
  @Prop selected: boolean = false;
  onOpen: (host: HostProfile, bots: boolean) => void = () => {};
  @State private busy: boolean = false;
  @State private problem: string = '';

  private async reconnect(): Promise<void> {
    this.problem = '';
    this.busy = true;
    try {
      await this.service!.connect(this.host!.profile.hostId);
    } catch (error) {
      this.problem = friendlyError(error as Error, '重连失败，请确认桌面 Orca 正在运行。');
    } finally {
      this.busy = false;
    }
  }

  private confirmRemoval(): void {
    this.getUIContext().showAlertDialog({
      title: '删除这台电脑？',
      message: '将删除本机保存的配对凭证。再次使用时需要重新配对。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.orca_danger'), action: () => this.remove() }
    });
  }

  private async remove(): Promise<void> {
    this.busy = true;
    this.problem = '';
    try {
      await this.service!.removeHost(this.host!.profile.hostId);
    } catch (error) {
      this.problem = friendlyError(error as Error, '删除没有完成，请重试。');
    } finally {
      this.busy = false;
    }
  }

  private async changeTransport(preference: TransportPreference): Promise<void> {
    this.busy = true;
    this.problem = '';
    try {
      await this.service!.setTransportPreference(this.host!.profile.hostId, preference);
    } catch (error) {
      if (!this.host!.lastError) {
        this.problem = friendlyError(error as Error, '无法切换连接方式，请重试。');
      }
    } finally {
      this.busy = false;
    }
  }

  build() {
    if (this.host) {
      Column({ space: 12 }) {
        Row({ space: 10 }) {
          Column({ space: 6 }) {
            Text(this.host!.profile.name)
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.host!.profile.endpoint)
              .fontSize(13).fontColor($r('app.color.orca_muted'))
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          ConnectionBadge({ state: this.host!.state, transport: this.host!.activeTransport })
        }
        .width('100%')
        if (this.problem) {
          Text(this.problem).fontSize(14).fontColor($r('app.color.orca_danger')).width('100%').lineHeight(22)
        } else if (this.host!.lastError) {
          Text(friendlyError(this.host!.lastError, '无法连接电脑，请确认桌面 Orca 正在运行。'))
            .fontSize(14).fontColor($r('app.color.orca_danger')).width('100%').lineHeight(22)
        }
        Row({ space: 8 }) {
          Button('项目与工作区', { type: ButtonType.Normal }).layoutWeight(1).height(42)
            .borderRadius(CHIP_RADIUS).backgroundColor($r('app.color.orca_soft_accent'))
            .fontColor($r('app.color.orca_accent')).fontSize(14).enabled(!this.busy)
            .onClick(() => this.onOpen(this.host!.profile, false))
          Button('Bot 对话', { type: ButtonType.Normal }).layoutWeight(1).height(42)
            .borderRadius(CHIP_RADIUS).backgroundColor($r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_ink')).fontSize(14).enabled(!this.busy)
            .onClick(() => this.onOpen(this.host!.profile, true))
        }.width('100%')
        Row({ space: 8 }) {
          if (this.host!.profile.relay) {
            Select([{ value: '自动' }, { value: '仅局域网' }, { value: '仅中转' }])
              .selected(this.host!.transportPreference === 'relay' ? 2 :
                this.host!.transportPreference === 'lan' ? 1 : 0)
              .enabled(!this.busy)
              .accessibilityText('连接方式')
              .onSelect((index: number) => this.changeTransport(index === 2 ? 'relay' : index === 1 ? 'lan' : 'auto'))
          } else {
            Text('仅局域网').fontSize(13).fontColor($r('app.color.orca_weak'))
          }
          Blank()
          if (this.host!.state === ConnectionState.Connected ||
            this.host!.state === ConnectionState.Connecting ||
            this.host!.state === ConnectionState.Reconnecting) {
            Button('断开', { type: ButtonType.Normal })
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
              .borderRadius(CHIP_RADIUS).height(40).enabled(!this.busy)
              .onClick(() => {
                this.service!.disconnectHost(this.host!.profile.hostId);
                this.problem = '';
              })
          } else {
            Button('重连', { type: ButtonType.Normal })
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_ink'))
              .borderRadius(CHIP_RADIUS).height(40).enabled(!this.busy).onClick(() => this.reconnect())
          }
          Button('删除', { type: ButtonType.Normal })
            .backgroundColor($r('app.color.orca_danger_surface')).fontColor($r('app.color.orca_danger'))
            .borderRadius(CHIP_RADIUS).height(40)
            .enabled(!this.busy)
            .onClick(() => this.confirmRemoval())
        }
        .width('100%')
      }
      .padding(CARD_PADDING)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 1, color: this.selected ? $r('app.color.orca_accent') : $r('app.color.orca_outline') })
      .borderRadius(CARD_RADIUS)
      .width('100%')
    }
  }
}

@Component
export struct HomePage {
  @Require service?: OrcaClientService = undefined;
  onAdd: () => void = () => {};
  onOpen: (host: HostProfile, bots: boolean) => void = () => {};
  @StorageProp('orcaThemeMode') private themeMode: ThemeMode = 'system';
  @State private hosts: HostSnapshot[] = [];
  @State private activeId: string = '';
  @State private online: number = 0;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      this.activeId = this.service!.activeHostId ?? '';
      this.hosts = this.service!.listHostSnapshots();
      this.online = this.hosts.filter(host => host.state === ConnectionState.Connected).length;
    });
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private async setTheme(mode: ThemeMode): Promise<void> {
    try {
      await this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.set(mode);
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: '无法保存主题设置' });
    }
  }

  build() {
    Column({ space: PAGE_GAP }) {
      Row({ space: 8 }) {
        Text('OrcaNext').fontSize(30).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button(themeLabel(this.themeMode), { type: ButtonType.Capsule })
          .accessibilityText('主题，' + themeLabel(this.themeMode)).fontSize(13).height(44)
          .backgroundColor($r('app.color.orca_panel')).fontColor($r('app.color.orca_ink'))
          .bindMenu([
            { value: '跟随系统', action: () => this.setTheme('system') },
            { value: '浅色', action: () => this.setTheme('light') },
            { value: '深色', action: () => this.setTheme('dark') }
          ])
      }.width('100%')
      Row({ space: 8 }) {
        Text(this.online.toString() + ' / ' + this.hosts.length.toString() + ' 台在线')
          .fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_lan')).backgroundColor($r('app.color.orca_lan_surface'))
          .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(CHIP_RADIUS)
        Blank()
        Button('+ 添加电脑')
          .fontSize(14).fontWeight(FontWeight.Medium).height(44)
          .backgroundColor($r('app.color.orca_primary')).fontColor($r('app.color.orca_on_primary'))
          .onClick(() => this.onAdd())
      }
      .width('100%')
      if (this.hosts.length === 0) {
        Notice({ title: '添加第一台电脑', detail: '在电脑上打开 Orca 的移动端配对页面。扫描二维码，或复制配对码到这里。' })
      } else {
        List({ space: 12 }) {
          ForEach(this.hosts.map(host => host.profile.hostId), (hostId: string) => {
            ListItem() {
              HostCard({ host: this.hosts.find(item => item.profile.hostId === hostId), service: this.service,
                selected: this.activeId === hostId,
                onOpen: (profile: HostProfile, bots: boolean) => this.onOpen(profile, bots) })
            }
          }, (hostId: string) => hostId)
        }
        .scrollBar(BarState.Off)
        .width('100%')
        .layoutWeight(1)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 20, right: 20, top: 20, bottom: 12 })
    .width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
  }
}

import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportPreference } from '../transport/Transport';
import { ACCENT, BACKGROUND, ConnectionBadge, DANGER, INK, MUTED, Notice, OUTLINE, PANEL } from './Chrome';
import { friendlyError } from './models/Presentation';

@Component
struct HostCard {
  @Require service?: OrcaClientService = undefined;
  @Prop host?: HostSnapshot = undefined;
  @Prop selected: boolean = false;
  onOpen: (host: HostProfile) => void = () => {};
  @State private busy: boolean = false;
  @State private problem: string = '';

  private confirmRemoval(): void {
    this.getUIContext().showAlertDialog({
      title: '删除这台电脑？',
      message: '将删除本机保存的配对凭证。再次使用时需要重新配对。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: DANGER, action: () => this.remove() }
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
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.host!.profile.endpoint)
              .fontSize(13).fontColor(MUTED)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          ConnectionBadge({ state: this.host!.state, transport: this.host!.activeTransport })
        }
        .width('100%')
        .onClick(() => {
          if (!this.busy) {
            this.problem = '';
            this.onOpen(this.host!.profile);
          }
        })
        if (this.problem) {
          Text(this.problem).fontSize(14).fontColor(DANGER).width('100%').lineHeight(22)
        } else if (this.host!.lastError) {
          Text(friendlyError(this.host!.lastError, '无法连接电脑，请确认桌面 Orca 正在运行。'))
            .fontSize(14).fontColor(DANGER).width('100%').lineHeight(22)
        }
        Row({ space: 12 }) {
          if (this.host!.profile.relay) {
            Select([{ value: '自动' }, { value: '仅局域网' }, { value: '仅中转' }])
              .selected(this.host!.transportPreference === 'relay' ? 2 :
                this.host!.transportPreference === 'lan' ? 1 : 0)
              .enabled(!this.busy)
              .onSelect((index: number) => this.changeTransport(index === 2 ? 'relay' : index === 1 ? 'lan' : 'auto'))
          }
          if (this.host!.state === ConnectionState.Connected ||
            this.host!.state === ConnectionState.Connecting ||
            this.host!.state === ConnectionState.Reconnecting) {
            Button('断开', { type: ButtonType.Normal })
              .backgroundColor(BACKGROUND).fontColor(INK).borderRadius(10).height(38)
              .onClick(() => {
                this.service!.disconnectHost(this.host!.profile.hostId);
                this.problem = '';
              })
          }
          Button('删除', { type: ButtonType.Normal })
            .backgroundColor('#FCECEF').fontColor(DANGER).borderRadius(10).height(38)
            .enabled(!this.busy)
            .onClick(() => this.confirmRemoval())
        }
        .width('100%').justifyContent(FlexAlign.End)
      }
      .padding(16)
      .backgroundColor(PANEL)
      .border({ width: 1, color: this.selected ? ACCENT : OUTLINE })
      .borderRadius(18)
      .width('100%')
    }
  }
}

@Component
export struct HomePage {
  @Require service?: OrcaClientService = undefined;
  onAdd: () => void = () => {};
  onOpen: (host: HostProfile) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  @State private activeId: string = '';
  private stopObserving?: () => void;
  private opening = 0;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => {
      this.activeId = this.service!.activeHostId ?? '';
      this.hosts = this.service!.listHostSnapshots();
    });
  }

  aboutToDisappear(): void {
    this.opening++;
    this.stopObserving?.();
  }

  private async open(host: HostProfile): Promise<void> {
    const opening = ++this.opening;
    try {
      await this.service!.connect(host.hostId);
    } catch {
      // The card shows the host's error while the service handles retries.
    }
    const state = this.service!.getHostSnapshot(host.hostId)?.state;
    if (opening === this.opening && this.service!.activeHostId === host.hostId &&
      (state === ConnectionState.Connected || state === ConnectionState.Reconnecting)) {
      this.onOpen(host);
    }
  }

  build() {
    Column({ space: 18 }) {
      Row({ space: 8 }) {
        Text('OrcaNext').fontSize(30).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
        Button('+ 添加电脑')
          .fontSize(14).fontWeight(FontWeight.Medium).height(44).backgroundColor(ACCENT)
          .onClick(() => this.onAdd())
      }
      .width('100%')
      Text('我的电脑').fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK)
      if (this.hosts.length === 0) {
        Notice({ title: '添加第一台电脑', detail: '在电脑上打开 Orca 的移动端配对页面。扫描二维码，或复制配对码到这里。' })
      } else {
        List({ space: 12 }) {
          ForEach(this.hosts.map(host => host.profile.hostId), (hostId: string) => {
            ListItem() {
              HostCard({ host: this.hosts.find(item => item.profile.hostId === hostId), service: this.service,
                selected: this.activeId === hostId,
                onOpen: (profile: HostProfile) => this.open(profile) })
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
    .width('100%').height('100%').backgroundColor(BACKGROUND)
  }
}

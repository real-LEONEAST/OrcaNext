import { OrcaClientService } from '../app/OrcaClientService';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { TransportPreference, TransportType } from '../transport/Transport';
import { ACCENT, BACKGROUND, ConnectionBadge, DANGER, INK, MUTED, Notice, OUTLINE, PANEL } from './Chrome';
import { friendlyError } from './models/Presentation';

@Component
export struct HomePage {
  @Require service?: OrcaClientService = undefined;
  onAdd: () => void = () => {};
  onOpen: (host: HostProfile) => void = () => {};
  @State private hosts: HostProfile[] = [];
  @State private activeId: string = '';
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private transport?: TransportType = undefined;
  @State private busy: boolean = false;
  @State private problem: string = '';
  private stopObserving?: () => void;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.hosts = this.service!.listHosts();
    this.stopObserving = this.service!.observeConnection((state, error) => {
      this.state = state;
      this.transport = this.service!.activeTransport;
      this.activeId = this.service!.activeHostId ?? '';
      if (error && (state === ConnectionState.Failed || state === ConnectionState.Reconnecting)) {
        this.problem = friendlyError(error, '无法连接电脑，请确认桌面 Orca 正在运行。');
      } else if (state === ConnectionState.Connected) {
        this.problem = '';
      }
    });
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
  }

  private async open(host: HostProfile): Promise<void> {
    if (this.busy) {
      return;
    }
    this.problem = '';
    if (this.activeId === host.hostId && this.state !== ConnectionState.Failed) {
      this.onOpen(host);
      return;
    }
    this.busy = true;
    try {
      await this.service!.connect(host.hostId);
      if (this.visible) {
        this.onOpen(host);
      }
    } catch (error) {
      if (this.visible) {
        const state = this.service!.state;
        if (this.service!.activeHostId === host.hostId && state === ConnectionState.Reconnecting) {
          this.onOpen(host);
        } else {
          this.problem = friendlyError(error as Error, '无法连接电脑，请确认桌面 Orca 正在运行。');
        }
      }
    } finally {
      this.busy = false;
    }
  }

  private confirmRemoval(host: HostProfile): void {
    if (this.busy) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '删除这台电脑？',
      message: '将删除本机保存的配对凭证。再次使用时需要重新配对。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: DANGER, action: () => this.remove(host.hostId) }
    });
  }

  private async remove(hostId: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.problem = '';
    try {
      await this.service!.removeHost(hostId);
    } catch (error) {
      this.problem = friendlyError(error as Error, '删除没有完成，请重试。');
    } finally {
      this.hosts = this.service!.listHosts();
      this.busy = false;
    }
  }

  private async changeTransport(hostId: string, preference: TransportPreference): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.problem = '';
    try {
      await this.service!.setTransportPreference(hostId, preference);
    } catch (error) {
      this.problem = friendlyError(error as Error, '无法切换连接方式，请重试。');
    } finally {
      this.hosts = this.service!.listHosts();
      this.busy = false;
    }
  }

  @Builder
  hostCard(host: HostProfile) {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 6 }) {
          Text(host.name)
            .fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(host.endpoint)
            .fontSize(13).fontColor(MUTED)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start).layoutWeight(1)
        ConnectionBadge({
          state: host.hostId === this.activeId ? this.state : ConnectionState.Idle,
          transport: host.hostId === this.activeId ? this.transport : undefined
        })
      }
      .width('100%')
      Row({ space: 12 }) {
        if (host.relay) {
          Select([{ value: '自动' }, { value: '仅局域网' }, { value: '仅中转' }])
            .selected(host.transportPreference === 'relay' ? 2 : host.transportPreference === 'lan' ? 1 : 0)
            .enabled(!this.busy)
            .onSelect((index: number) => this.changeTransport(host.hostId, index === 2 ? 'relay' : index === 1 ? 'lan' : 'auto'))
        }
        if (this.activeId === host.hostId) {
          Button('断开', { type: ButtonType.Normal })
            .backgroundColor(BACKGROUND).fontColor(INK).borderRadius(10).height(38)
            .enabled(!this.busy)
            .onClick(() => {
              this.service!.disconnect();
              this.problem = '';
            })
        }
        Button('删除', { type: ButtonType.Normal })
          .backgroundColor('#FCECEF').fontColor(DANGER).borderRadius(10).height(38)
          .enabled(!this.busy)
          .onClick(() => this.confirmRemoval(host))
      }
      .width('100%').justifyContent(FlexAlign.End)
    }
    .padding(16)
    .backgroundColor(PANEL)
    .border({ width: 1, color: this.activeId === host.hostId ? ACCENT : OUTLINE })
    .borderRadius(18)
    .width('100%')
    .onClick(() => this.open(host))
  }

  build() {
    Column({ space: 18 }) {
      Row({ space: 8 }) {
        Text('OrcaNext').fontSize(30).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
        Button('+ 添加电脑')
          .fontSize(14).fontWeight(FontWeight.Medium).height(44).backgroundColor(ACCENT)
          .enabled(!this.busy).onClick(() => this.onAdd())
      }
      .width('100%')
      Row({ space: 10 }) {
        Text('我的电脑').fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
        ConnectionBadge({ state: this.state, transport: this.transport })
      }
      .width('100%')
      if (this.problem) {
        Text(this.problem).fontSize(14).fontColor(DANGER).width('100%').lineHeight(22)
      }
      if (this.hosts.length === 0) {
        Notice({ title: '添加第一台电脑', detail: '在电脑上打开 Orca 的移动端配对页面。扫描二维码，或复制配对码到这里。' })
      } else {
        List({ space: 12 }) {
          ForEach(this.hosts, (host: HostProfile) => {
            ListItem() { this.hostCard(host) }
          }, (host: HostProfile) => host.hostId)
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

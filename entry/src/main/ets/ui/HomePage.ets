import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { RepoList, Worktree, WorktreeList } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { ActionIcon, ConnectionBadge, Notice, ReadNotice } from './Chrome';
import { PageRead, ReadState, nextReadPage } from './models/PageRead';
import { friendlyError, transportLabel } from './models/Presentation';
import { FeedCatalog, RecentWorktree, recentWorktrees } from './models/RecentWorktrees';

@Component
export struct HostRow {
  @Require service?: OrcaClientService = undefined;
  @Require @Prop host: HostSnapshot;
  @Prop settings: boolean = false;
  onOpen: (profile: HostProfile) => void = () => {};
  @State private problem: string = '';

  private async manage(action: () => Promise<Object | void>): Promise<void> {
    this.problem = '';
    try {
      await action();
    } catch (error) {
      this.problem = friendlyError(error as Error, '操作未完成，请重试。');
    }
  }

  private confirmRemoval(): void {
    this.getUIContext().showAlertDialog({
      title: '删除这台电脑？',
      message: '凭证将从本机移除。再次连接时需要重新配对。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.orca_danger'),
        action: () => this.manage(() => this.service!.removeHost(this.host.profile.hostId)) }
    });
  }

  private actions(): MenuElement[] {
    const id = this.host.profile.hostId;
    const actions: MenuElement[] = [];
    if (this.host.profile.relay) {
      actions.push({ value: '连接方式 · 自动', action: () =>
        this.manage(() => this.service!.setTransportPreference(id, 'auto')) });
    }
    actions.push({ value: '连接方式 · 仅局域网', action: () =>
      this.manage(() => this.service!.setTransportPreference(id, 'lan')) });
    if (this.host.profile.relay) {
      actions.push({ value: '连接方式 · 仅中转', action: () =>
        this.manage(() => this.service!.setTransportPreference(id, 'relay')) });
    }
    actions.push({ value: '重连', action: () => {
      this.service!.disconnectHost(id);
      this.manage(() => this.service!.connect(id));
    } });
    if (this.host.state !== ConnectionState.Idle) {
      actions.push({ value: '断开', action: () => this.service!.disconnectHost(id) });
    }
    actions.push({ value: '删除电脑', action: () => this.confirmRemoval() });
    return actions;
  }

  build() {
    Column() {
      Row() {
        Row({ space: 8 }) {
          Text(this.host.profile.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.settings) {
            Text(transportLabel(this.host.transportPreference)).fontSize(13).fontColor($r('app.color.orca_muted'))
          } else {
            ConnectionBadge({ state: this.host.state, transport: this.host.activeTransport })
          }
        }.height(56).layoutWeight(1).padding({ left: 16 }).focusable(!this.settings)
        .onClick(() => {
          if (!this.settings) {
            this.onOpen(this.host.profile);
          }
        })
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(22).fontColor([$r('app.color.orca_ink')])
        }.width(48).height(48).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(this.host.profile.name + '，电脑操作').bindMenu(this.actions())
      }.width('100%')
      if (this.problem) {
        Text(this.problem).fontSize(13).fontColor($r('app.color.orca_danger')).padding({ left: 16, bottom: 8 })
      }
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 16, right: 16 })
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}

@Component
export struct HomePage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('syncFeed') shown: number = 0;
  @Prop wide: boolean = false;
  onAdd: (scan: boolean) => void = () => {};
  onSettings: () => void = () => {};
  onOpen: (host: HostProfile) => void = () => {};
  onRecent: (host: HostProfile, worktree: Worktree) => void = () => {};
  @State private hosts: HostSnapshot[] = [];
  @State private recent: RecentWorktree[] = [];
  @State private slowReads: number = 0;
  @State private failedReads: number = 0;
  private stopObserving?: () => void;
  private readonly reads = new Map<string, PageRead>();
  private readonly repoReads = new Map<string, PageRead>();
  private readonly states = new Map<string, ReadState>();
  private readonly pageId = nextReadPage();
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.stopObserving = this.service!.observeHosts(() => this.syncFeed());
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.stopObserving?.();
    this.reads.forEach(read => read.cancel());
    this.reads.clear();
    this.repoReads.forEach(read => read.cancel());
    this.repoReads.clear();
    this.states.clear();
  }

  private refreshRecent(): void {
    const catalogs = this.hosts.map((host: HostSnapshot): FeedCatalog => {
      const hostId = host.profile.hostId;
      const online = host.state === ConnectionState.Connected;
      const rpc = online ? this.service!.rpcFor(hostId) : undefined;
      return { hostId, hostName: host.profile.name, online, repos: rpc?.cachedRepos()?.repos,
        worktrees: rpc?.cachedWorktrees()?.worktrees ?? [] };
    });
    this.recent = recentWorktrees(catalogs);
    const states = Array.from(this.states.values());
    this.slowReads = states.filter(state => state.phase === 'slow').length;
    this.failedReads = states.filter(state => state.phase === 'failed').length;
  }

  private syncFeed(): void {
    if (!this.visible) {
      return;
    }
    this.hosts = this.service!.listHostSnapshots();
    const online = new Set(this.hosts.filter(host => host.state === ConnectionState.Connected)
      .map(host => host.profile.hostId));
    this.reads.forEach((read, id) => {
      if (!online.has(id)) {
        read.cancel();
        this.reads.delete(id);
        this.repoReads.get(id)?.cancel();
        this.repoReads.delete(id);
        this.states.delete(id);
      }
    });
    this.hosts.forEach(host => this.load(host, false));
    this.refreshRecent();
  }

  private load(host: HostSnapshot, force: boolean): void {
    if (host.state !== ConnectionState.Connected) {
      return;
    }
    const id = host.profile.hostId;
    const rpc = this.service!.rpcFor(id);
    const read = this.reads.get(id) ?? new PageRead();
    this.reads.set(id, read);
    // A mounted workspace view can satisfy the same in-flight request.
    read.ensure<WorktreeList>(this.pageId, 'worktree.list', host.connectionEpoch, true, force,
      () => rpc.readWorktrees(), () => {}, state => {
        this.states.set(id, state);
        this.refreshRecent();
      }, () => '无法读取部分电脑上的工作区。');

    const repoRead = this.repoReads.get(id) ?? new PageRead();
    this.repoReads.set(id, repoRead);
    repoRead.ensure<RepoList>(this.pageId, 'repo.list', host.connectionEpoch, true, force,
      () => rpc.readRepos(), () => this.refreshRecent(), () => {}, () => '无法读取仓库名称。');
  }

  build() {
    Column() {
      Row() {
        Text(this.wide ? '首页' : 'OrcaNext').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .layoutWeight(1).padding({ left: 16 })
        if (!this.wide) {
          ActionIcon({ glyph: $r('sys.symbol.gearshape'), label: '设置', action: this.onSettings })
        }
        ActionIcon({ glyph: $r('sys.symbol.plus'), label: '添加电脑', action: () => this.onAdd(false) })
      }.height(52).width('100%')
      if (this.wide) {
        Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      }
      if (this.hosts.length === 0) {
        Column({ space: 12 }) {
          Text('连接你的电脑').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          Text('在电脑上打开 Orca 的移动端配对页面。').fontSize(13).fontColor($r('app.color.orca_muted'))
            .textAlign(TextAlign.Center)
          Button('扫码配对').height(48).backgroundColor($r('app.color.orca_primary'))
            .fontColor($r('app.color.orca_on_primary')).onClick(() => this.onAdd(true))
          Button('粘贴配对码', { type: ButtonType.Normal }).height(48).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_accent')).onClick(() => this.onAdd(false))
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(16)
      } else {
        Scroll() {
          Column() {
            ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
              HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!, service: this.service,
                onOpen: this.onOpen })
            }, (id: string) => id)
            if (this.recent.length > 0) {
              Text('最近活跃工作区').fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted')).padding({ left: 16, top: 24, bottom: 6 })
              ForEach(this.recent, (item: RecentWorktree) => {
                Column({ space: 4 }) {
                  Text(item.title)
                    .fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text() {
                    Span(item.subtitle).fontColor($r('app.color.orca_list_secondary'))
                    Span(item.hostSuffix).fontColor($r('app.color.orca_muted'))
                  }.fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                }.height(64).width('100%').padding({ left: 16, right: 16 }).alignItems(HorizontalAlign.Start)
                .justifyContent(FlexAlign.Center).focusable(true).onClick(() => {
                  const host = this.hosts.find(host => host.profile.hostId === item.hostId);
                  if (host?.state === ConnectionState.Connected) {
                    this.onRecent(host.profile, item.worktree);
                  }
                })
                Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 16, right: 16 })
              }, (item: RecentWorktree) => item.key + JSON.stringify([item.title, item.subtitle, item.hostSuffix]))
            }
            if (this.slowReads || this.failedReads) {
              ReadNotice({ read: new ReadState(this.slowReads ? 'slow' : 'failed', '无法读取部分电脑上的工作区。'),
                subject: '最近活跃工作区', retry: () => this.hosts.forEach(host => this.load(host, true)) })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }
    }.width('100%').height('100%')
  }
}

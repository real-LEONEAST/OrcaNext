import { OrcaClientService } from '../app/OrcaClientService';
import { RateLimits, UsageMeter, UsageProvider, UsageReading, usageMeters, usageProviders } from '../rpc/ChatCommands';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { HostSwitcher, Notice, PageTitle, actionFocus } from './Chrome';
import { IconButton, UiIcon } from './IconControls';
import { connectionLabel, friendlyError } from './models/Presentation';

@Component
struct UsageReadingCard {
  @Require @Prop reading: UsageReading;
  @Prop showAccount: boolean = true;
  @Prop preview: boolean = false;

  private status(): string {
    if (this.reading.fetching || this.reading.rateLimits?.status === 'fetching') {
      return '电脑正在读取用量';
    }
    if (this.reading.rateLimits?.status === 'error') {
      return '电脑未能读取用量';
    }
    return '这台电脑暂未提供用量';
  }

  build() {
    Column({ space: 8 }) {
      if (this.showAccount) {
        Text(this.reading.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      }
      if (!usageMeters(this.reading.rateLimits).length) {
        Text(this.status()).fontSize(13).fontColor($r('app.color.orca_muted'))
      } else {
        if (this.reading.rateLimits?.status !== 'ok' && this.reading.rateLimits?.updatedAt) {
          Text('上次读取于 ' + new Date(this.reading.rateLimits.updatedAt).toLocaleString())
            .fontSize(12).fontColor($r('app.color.orca_muted'))
        }
        ForEach(usageMeters(this.reading.rateLimits).slice(0, this.preview ? 2 : undefined), (meter: UsageMeter) => {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Text(meter.label).fontSize(13).fontColor($r('app.color.orca_ink')).layoutWeight(1)
              Text('剩余 ' + Math.round(100 - meter.percent).toString() + '%')
                .fontSize(13).fontColor($r('app.color.orca_ink'))
            }.width('100%')
            Progress({ value: 100 - meter.percent, total: 100, type: ProgressType.Linear }).width('100%')
              .color($r('app.color.orca_primary'))
              .accessibilityText(meter.label + '剩余' + Math.round(100 - meter.percent).toString() + '%')
            if (meter.reset) {
              Text('重置于 ' + meter.reset).fontSize(12).fontColor($r('app.color.orca_muted'))
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (meter: UsageMeter, index: number) => meter.label + '/' + index.toString())
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
struct UsageProviderCard {
  @Require @Prop provider: UsageProvider;
  @State private expanded: boolean = false;

  private current(): UsageReading | undefined {
    return this.provider.readings.find(row => usageMeters(row.rateLimits).length > 0) ?? this.provider.readings[0];
  }

  private symbol(): Resource {
    if (this.provider.id === 'codex') {
      return $r('app.media.orca_harness_codex');
    }
    if (this.provider.id === 'claude') {
      return $r('app.media.orca_harness_claude');
    }
    return $r('app.media.nav_usage');
  }

  build() {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          UiIcon({ glyph: this.symbol(), iconSize: 19 })
          Text(this.provider.title).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          UiIcon({ glyph: this.expanded ? $r('app.media.ui_chevron_down') : $r('app.media.ui_chevron_right'),
            iconSize: 16, tint: $r('app.color.orca_muted') })
        }.width('100%')
      }.height(46).width('100%').padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent)
        .accessibilityText(this.provider.title + (this.expanded ? '，收起详情' : '，打开用量详情'))
        .onClick(() => this.expanded = !this.expanded).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      if (this.expanded) {
        ForEach(this.provider.readings, (row: UsageReading) => {
          Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 12, right: 12 })
          UsageReadingCard({ reading: row }).padding(12)
        }, (row: UsageReading) => row.key)
      } else if (this.current()) {
        UsageReadingCard({ reading: this.current()!, showAccount: false, preview: true })
          .padding({ left: 12, right: 12, bottom: 12 })
      }
    }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))
  }
}

@Component
export struct AccountUsageSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('targetChanged') hostId: string = '';
  sessionId: string = '';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private reading?: RateLimits = undefined;
  @State private providers: UsageProvider[] = [];
  @State private accountLabel: string = '';
  private visible = false;
  private request = 0;
  private streamRevision = 0;
  private streamUpdates = 0;
  private stream?: SessionSubscription;

  aboutToAppear(): void {
    this.visible = true;
    this.targetChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.stopStream();
  }

  private stopStream(): void {
    this.streamRevision++;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private targetChanged(): void {
    if (!this.visible) {
      return;
    }
    this.stopStream();
    this.reading = undefined;
    this.providers = [];
    this.accountLabel = '';
    if (!this.sessionId) {
      const revision = this.streamRevision;
      try {
        this.stream = this.service!.rpcFor(this.hostId).subscribeUsage(snapshot => {
          if (this.visible && this.streamRevision === revision) {
            this.streamUpdates++;
            this.providers = usageProviders(snapshot);
            this.problem = '';
          }
        });
      } catch {
        // Older hosts can still answer the one-shot usage read.
      }
    }
    this.load(false);
  }

  private async load(refresh: boolean): Promise<void> {
    const request = ++this.request;
    const streamUpdates = this.streamUpdates;
    const host = this.hostId;
    const current = (): boolean => this.visible && request === this.request && host === this.hostId;
    this.loading = true;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(host);
      if (this.sessionId) {
        const usage = await rpc.chatUsage(this.sessionId);
        if (current()) {
          if (usage.status === 'ok' && usage.rateLimits) {
            this.reading = usage.rateLimits;
            this.accountLabel = usage.account?.kind === 'managed' ? '会话使用托管账户' :
              usage.account?.kind === 'shared' ? '会话使用共享账户' : '会话使用系统账户';
          } else {
            this.problem = usage.reason === 'apiKeyAuth' ? '此会话使用 API 密钥计费，主机没有订阅额度。' :
              usage.reason === 'codexVersion' ? '此电脑的 Codex 版本暂不支持读取会话用量。' : '电脑未返回此会话的用量。';
          }
        }
      } else {
        const data = await rpc.hostUsage(refresh);
        if (current() && streamUpdates === this.streamUpdates) {
          this.providers = usageProviders(data);
        }
      }
    } catch (error) {
      if (current() && !this.providers.length) {
        this.problem = friendlyError(error as Error, '无法读取这台电脑的账号用量。');
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text(this.sessionId ? '当前会话' : '智能体用量').fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted')).layoutWeight(1)
          if (this.loading) {
            LoadingProgress().width(20).height(20).margin({ right: 12 }).accessibilityText('正在读取用量')
          } else {
            IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: '刷新用量', action: () => this.load(true) })
          }
        }.width('100%')
        if (this.problem) {
          Notice({ title: this.problem })
        }
        if (this.reading) {
          UsageReadingCard({ reading: { key: 'current', rateLimits: this.reading, label: this.accountLabel,
            fetching: false } }).padding(12).backgroundColor($r('app.color.orca_panel')).borderRadius(13)
        } else if (!this.sessionId) {
          ForEach(this.providers, (provider: UsageProvider) => {
            UsageProviderCard({ provider })
          }, (provider: UsageProvider) => provider.id)
        }
      }.width('100%').constraintSize({ maxWidth: 700 }).padding({ left: 14, right: 14, bottom: 14 })
        .alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).backgroundColor($r('app.color.orca_grouped'))
  }
}

@Component
export struct AccountUsagePage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('syncHost') hostId: string = '';
  onSwitchHost: (host: HostProfile) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private problem: string = '';
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private syncHost(): void {
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    this.problem = host?.lastError ? friendlyError(host.lastError, '无法连接电脑。') : '';
  }

  build() {
    Column() {
      PageTitle({ title: '用量', showBack: false })
      if (this.hostId) {
        HostSwitcher({ service: this.service, hostId: this.hostId, onSelect: this.onSwitchHost })
          .constraintSize({ maxWidth: '100%' }).alignSelf(ItemAlign.Start).margin({ left: 8, bottom: 4 })
      }
      if (!this.hostId) {
        Notice({ title: '配对电脑后可查看账号用量' })
      } else if (this.state === ConnectionState.Connected) {
        Column() {
          AccountUsageSheet({ service: this.service, hostId: this.hostId })
        }.width('100%').layoutWeight(1)
      } else {
        Notice({ title: this.state === ConnectionState.Failed ? '无法连接电脑' : connectionLabel(this.state),
          detail: this.problem,
          action: this.state === ConnectionState.Idle || this.state === ConnectionState.Failed ? '重连' : '',
          onAction: () => { this.service!.connect(this.hostId).catch(() => {}); } })
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.orca_grouped'))
  }
}

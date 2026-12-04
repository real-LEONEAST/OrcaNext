import { OrcaClientService } from '../app/OrcaClientService';
import { RateLimits, UsageMeter, usageMeters } from '../rpc/ChatCommands';
import { ConnectionState } from '../session/HostSession';
import { HostProfile } from '../storage/HostStores';
import { HostSwitcher, Notice, PageTitle } from './Chrome';
import { connectionLabel, friendlyError } from './models/Presentation';

@Component
struct UsageCard {
  @Prop title: string = '';
  @Prop usage?: RateLimits = undefined;

  build() {
    Column({ space: 8 }) {
      Text(this.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      if (!usageMeters(this.usage).length) {
        Text(this.usage?.status === 'fetching' ? '电脑正在读取用量' :
          this.usage?.status === 'error' ? '电脑未能读取用量' : '暂无用量数据')
          .fontSize(13).fontColor($r('app.color.orca_muted'))
      } else {
        if (this.usage?.status !== 'ok' && this.usage?.updatedAt) {
          Text('上次读取于 ' + new Date(this.usage.updatedAt).toLocaleString())
            .fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        ForEach(usageMeters(this.usage), (meter: UsageMeter) => {
          Column({ space: 3 }) {
            Row({ space: 8 }) {
              Text(meter.label).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
              Text('已用 ' + Math.round(meter.percent).toString() + '%')
                .fontSize(14).fontColor($r('app.color.orca_ink'))
            }.width('100%')
            Progress({ value: meter.percent, total: 100, type: ProgressType.Linear }).width('100%')
              .color($r('app.color.orca_primary')).accessibilityText(meter.label + '已用' + meter.percent.toString() + '%')
            if (meter.reset) {
              Text('重置时间 ' + meter.reset).fontSize(12).fontColor($r('app.color.orca_muted'))
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (meter: UsageMeter, index: number) => meter.label + '/' + index.toString())
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(10)
      .backgroundColor($r('app.color.orca_panel'))
  }
}

@Component
export struct AccountUsageSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('targetChanged') hostId: string = '';
  sessionId: string = '';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private codex?: RateLimits = undefined;
  @State private claude?: RateLimits = undefined;
  @State private other: RateLimits[] = [];
  @State private accountLabel: string = '';
  private visible = false;
  private request = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.load(false);
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
  }

  private targetChanged(): void {
    if (this.visible) {
      this.codex = undefined;
      this.claude = undefined;
      this.other = [];
      this.accountLabel = '';
      this.load(false);
    }
  }

  private async load(refresh: boolean): Promise<void> {
    const request = ++this.request;
    const host = this.hostId;
    const current = (): boolean => this.visible && request === this.request && host === this.hostId;
    this.loading = true;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(host);
      if (this.sessionId) {
        const usage = await rpc.chatUsage(this.sessionId);
        if (!current()) {
          return;
        }
        if (usage.status === 'ok' && usage.rateLimits?.provider === 'codex') {
          this.codex = usage.rateLimits;
          this.accountLabel = usage.account?.kind === 'managed' ? '会话使用托管账户' :
            usage.account?.kind === 'shared' ? '会话使用共享账户' : '会话使用系统账户';
        } else {
          this.problem = usage.reason === 'apiKeyAuth' ? '此会话使用 API 密钥计费，主机没有订阅额度。' :
            usage.reason === 'codexVersion' ? '此电脑的 Codex 版本暂不支持读取会话用量。' : '电脑未返回此会话的用量。';
        }
      } else {
        const data = await rpc.hostUsage(refresh);
        if (!current()) {
          return;
        }
        this.codex = data.rateLimits.codex?.provider === 'codex' ? data.rateLimits.codex : undefined;
        this.claude = data.rateLimits.claude?.provider === 'claude' ? data.rateLimits.claude : undefined;
        const other: RateLimits[] = [];
        data.rateLimits.inactiveCodexAccounts?.forEach(row => {
          if (row.rateLimits?.provider === 'codex') {
            other.push(row.rateLimits);
          }
        });
        data.rateLimits.inactiveClaudeAccounts?.forEach(row => {
          if (row.rateLimits?.provider === 'claude') {
            other.push(row.rateLimits);
          }
        });
        data.rateLimits.antigravityAccounts?.forEach(row => {
          if (row.rateLimits?.provider === 'antigravity') {
            other.push(row.rateLimits);
          }
        });
        this.other = other;
      }
    } catch (error) {
      if (current()) {
        this.problem = friendlyError(error as Error, '无法读取这台电脑的账号用量。');
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private providerLabel(provider: string): string {
    return provider === 'codex' ? 'Codex' : provider === 'claude' ? 'Claude Code' : 'Antigravity';
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Button(this.loading ? '正在读取…' : '刷新用量').enabled(!this.loading).onClick(() => this.load(true))
        if (this.problem) {
          Notice({ title: this.problem })
        }
        if (this.accountLabel) {
          Text(this.accountLabel).fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        if ((!this.sessionId && !this.loading) || this.codex) {
          UsageCard({ title: this.sessionId ? '当前会话 · Codex' : 'Codex · 当前账户', usage: this.codex })
        }
        if (!this.sessionId && (!this.loading || this.claude)) {
          UsageCard({ title: 'Claude Code · 当前账户', usage: this.claude })
          ForEach(this.other, (usage: RateLimits, index: number) => {
            UsageCard({ title: this.providerLabel(usage.provider) + ' · 账户 ' + (index + 1).toString(), usage })
          }, (usage: RateLimits, index: number) => usage.provider + '/' + index.toString())
        }
      }.width('100%').constraintSize({ maxWidth: 700 }).padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).backgroundColor($r('app.color.orca_background'))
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
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}

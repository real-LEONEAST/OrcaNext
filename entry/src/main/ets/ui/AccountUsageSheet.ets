import { OrcaClientService } from '../app/OrcaClientService';
import { formatRelativeTime } from '../rpc/BotRpc';
import { UsageSummary, usageSummaryLabels } from '../rpc/UsageStatsRpc';
import type { UsageSubscription } from '../rpc/RuntimeRpc';
import { RateLimits, UsageMeter, UsageProvider, UsageReading, usageMeters, usageProviders } from '../rpc/ChatCommands';
import { ConnectionState } from '../session/HostSession';
import { ConnectionDiagnostics, diagnosticsRecording, UsageTiming } from '../session/ConnectionDiagnostics';
import { pairingScope } from '../storage/EncryptedSnapshotCache';
import { HostProfile } from '../storage/HostStores';
import { DisclosureArrow, HostSwitcher, Notice, actionFocus } from './Chrome';
import { IconButton } from './IconControls';
import { usageMeterTone, withGestureBottom } from './models/Batch1Polish';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { connectionLabel, friendlyError, hostConnectionDisplay, visibleConnectionError } from './models/Presentation';
import {
  DEFAULT_USAGE_DISPLAY_MODE,
  UsageDisplayMode,
  UsageDisplayResult,
  USAGE_DISPLAY_STORAGE_KEY,
  formatResetCountdownText,
  parseUsageDisplayMode,
  resolveUsageDisplay,
  serializeUsageDisplayMode,
  visibleUsageProviders
} from './models/UsageDisplay';
import { DIVIDER_INSET_TEXT, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { HarnessIcon } from './primitives/HarnessIcon';
import { SegmentedControl, SegmentOption } from './primitives/SegmentedControl';
import { WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SCREEN_INSET } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';
import {
  BADGE,
  META,
  PAGE_TITLE,
  ROW_SUBTITLE,
  ROW_TITLE_MEDIUM,
  SECTION_HEADER,
  TABULAR_NUMS_FEATURE,
  lineHeightFp
} from './theme/Typography';

@Component
struct UsageReadingCard {
  @Require @Prop reading: UsageReading;
  @Prop providerId: string = '';
  @Prop showAccount: boolean = true;
  @Prop preview: boolean = false;
  @Prop displayMode: UsageDisplayMode = 'used';

  private status(): string {
    if (this.reading.fetching || this.reading.rateLimits?.status === 'fetching') {
      return localized($r('app.string.aux_usage_reading'));
    }
    if (this.reading.rateLimits?.status === 'error') {
      return localized($r('app.string.aux_usage_failed'));
    }
    return localized($r('app.string.aux_usage_unsupported'));
  }

  private displayValue(meter: UsageMeter): UsageDisplayResult {
    return resolveUsageDisplay(meter.percent, this.displayMode);
  }

  private percentLabel(value: UsageDisplayResult): string {
    const key: Resource = value.mode === 'remaining' ?
      $r('app.string.aux_usage_percent_remaining') : $r('app.string.aux_usage_percent_used');
    return localizedArgs(key, value.percent.toString());
  }

  private percentAccessibilityLabel(meter: UsageMeter, value: UsageDisplayResult): string {
    const key: Resource = value.mode === 'remaining' ?
      $r('app.string.aux_usage_percent_remaining_a11y') : $r('app.string.aux_usage_percent_used_a11y');
    return localizedArgs(key, meter.label, value.percent.toString());
  }

  private resetLabel(meter: UsageMeter): string {
    if (meter.resetsAt !== undefined) {
      const duration = formatResetCountdownText(
        meter.resetsAt,
        localized($r('app.string.time_days_unit')),
        localized($r('app.string.time_hours_unit')),
        localized($r('app.string.time_minutes_unit'))
      );
      if (duration === '') {
        return localized($r('app.string.aux_usage_reset_soon'));
      }
      if (duration !== undefined) {
        return localizedArgs($r('app.string.aux_usage_reset_in'), duration);
      }
    }
    return localizedArgs($r('app.string.aux_usage_reset'), meter.reset);
  }

  private meterColor(usedPercent: number): Resource {
    switch (usageMeterTone(usedPercent)) {
      case 'danger':
        return $r('app.color.orca_status_failed');
      case 'warning':
        return $r('app.color.orca_status_working');
      default:
        return $r('app.color.orca_status_done');
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.showAccount) {
        Row({ space: 10 }) {
          if (this.providerId) {
            Stack({ alignContent: Alignment.Center }) {
              HarnessIcon({ harness: this.providerId, iconSize: 22 })
            }
            .width(36).height(36).borderRadius(RADIUS.tile)
            .backgroundColor($r('app.color.orca_raised'))
            .flexShrink(0)
          }
          Text(this.reading.label)
            .fontSize(ROW_TITLE_MEDIUM.fontSize)
            .lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink'))
            .layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (usageMeters(this.reading.rateLimits).length) {
            Text(localized($r('app.string.aux_usage_active')))
              .fontSize(BADGE.fontSize)
              .lineHeight(lineHeightFp(BADGE))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_accent'))
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .borderRadius((BADGE.lineHeight + 8) / 2)
              .backgroundColor($r('app.color.orca_soft_accent'))
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      }
      if (!usageMeters(this.reading.rateLimits).length) {
        Text(this.status())
          .fontSize(ROW_SUBTITLE.fontSize)
          .lineHeight(lineHeightFp(ROW_SUBTITLE))
          .fontColor($r('app.color.orca_secondary'))
      } else {
        ForEach(usageMeters(this.reading.rateLimits).slice(0, this.preview ? 2 : undefined), (meter: UsageMeter) => {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text(meter.label)
                .fontSize(ROW_SUBTITLE.fontSize)
                .lineHeight(lineHeightFp(ROW_SUBTITLE))
                .fontColor($r('app.color.orca_ink'))
                .layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.percentLabel(this.displayValue(meter)))
                .fontSize(ROW_SUBTITLE.fontSize)
                .lineHeight(lineHeightFp(ROW_SUBTITLE))
                .fontWeight(FontWeight.Medium)
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_ink'))
                .flexShrink(0)
            }.width('100%').alignItems(VerticalAlign.Center)
            Stack({ alignContent: this.displayValue(meter).fillFromEnd ? Alignment.End : Alignment.Start }) {
              Row()
                .width(`${this.displayValue(meter).percent}%`)
                .height(6)
                .borderRadius(3)
                .backgroundColor(this.meterColor(meter.percent))
            }
            .width('100%')
            .height(6)
            .borderRadius(3)
            .clip(true)
            .backgroundColor($r('app.color.orca_raised'))
            .accessibilityGroup(true)
            .accessibilityText(this.percentAccessibilityLabel(meter, this.displayValue(meter)))
            if (meter.reset) {
              Text(this.resetLabel(meter))
                .fontSize(META.fontSize)
                .lineHeight(lineHeightFp(META))
                .fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted'))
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
  @Prop displayMode: UsageDisplayMode = 'used';
  @State private expanded: boolean = true;

  private updatedLabel(): string {
    const updatedAt = this.current()?.rateLimits?.updatedAt;
    const rel = formatRelativeTime(updatedAt);
    return rel ? localizedArgs($r('app.string.aux_usage_updated_rel'), rel) : '';
  }

  private current(): UsageReading | undefined {
    return this.provider.readings.find(row => usageMeters(row.rateLimits).length > 0) ?? this.provider.readings[0];
  }

  build() {
    Column({ space: 6 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text(this.provider.title)
            .fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_secondary'))
            .layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.updatedLabel()) {
            Text(this.updatedLabel())
              .fontSize(META.fontSize)
              .lineHeight(lineHeightFp(META))
              .fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .flexShrink(0)
          }
          DisclosureArrow({ expanded: this.expanded })
        }.width('100%').alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ minHeight: 28 })
      .borderRadius(RADIUS.control)
      .padding({ left: 4, right: 4, top: 6, bottom: 2 })
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.provider.title + (this.expanded ? ' · ' + localized($r('app.string.aux_collapse_details')) :
        ' · ' + localized($r('app.string.aux_expand_details'))))
      .onClick(() => this.expanded = !this.expanded)
      .focusBox(actionFocus())
      .hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })

      GroupedCard() {
        if (this.expanded) {
          ForEach(this.provider.readings, (row: UsageReading, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            UsageReadingCard({ reading: row, providerId: this.provider.id, displayMode: this.displayMode }).padding(16)
          }, (row: UsageReading) => row.key + ':' + (row.rateLimits?.updatedAt ?? 0).toString() + ':' +
            (row.rateLimits?.status ?? '') + ':' + (row.fetching ? '1' : '0') + ':' +
            usageMeters(row.rateLimits).map(m => m.percent.toString()).join(','))
        } else if (this.current()) {
          UsageReadingCard({ reading: this.current()!, providerId: this.provider.id, showAccount: true, preview: true,
            displayMode: this.displayMode }).padding(16)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct AccountUsageSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('bindTarget') hostId: string = '';
  @Prop @Watch('syncActivity') active: boolean = true;
  @StorageProp('orcaIsForeground') @Watch('syncActivity') foreground: boolean = true;
  @LocalStorageProp('orcaLocked') @Watch('syncActivity') locked: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @Prop showHeader: boolean = true;
  @Prop @Watch('externalRefresh') refreshToken: number = 0;
  onLoadingChange: (loading: boolean) => void = () => {};
  @Prop @Watch('bindTarget') sessionId: string = '';
  @StorageProp(USAGE_DISPLAY_STORAGE_KEY) private usageDisplayRaw: string = DEFAULT_USAGE_DISPLAY_MODE;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private reading?: RateLimits = undefined;
  @State private providers: UsageProvider[] = [];
  @State private accountLabel: string = '';
  @State private summary?: UsageSummary = undefined;
  private mounted = false;
  private areaVisible = false;
  private visible = false;
  private request = 0;
  private streamRevision = 0;
  private streamUpdates = 0;
  private targetIdentity = '';
  private stream?: UsageSubscription;
  private usageTiming?: UsageTiming;

  aboutToAppear(): void {
    this.mounted = true;
    this.syncActivity();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.syncActivity();
  }

  private syncActivity(): void {
    const visible = this.mounted && this.active && this.areaVisible && this.foreground && !this.locked;
    if (this.visible === visible) return;
    this.visible = visible;
    if (visible) {
      this.bindTarget();
    } else {
      this.request++;
      this.stopStream();
      this.loading = false;
      this.onLoadingChange(false);
    }
  }

  private bindTarget(): void {
    if (!this.visible) return;
    const host = this.service!.getHostSnapshot(this.hostId);
    const log = host && !this.sessionId && diagnosticsRecording() ? this.service!.diagnosticsFor(this.hostId) : undefined;
    this.targetChanged(pairingScope(host?.profile), log);
  }

  private externalRefresh(): void {
    if (this.visible && this.refreshToken > 0) {
      this.load(true);
    }
  }

  private stopStream(): void {
    this.streamRevision++;
    this.usageTiming?.mark('首帧前离开');
    this.usageTiming = undefined;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private targetChanged(pairing: string = '', log?: ConnectionDiagnostics): void {
    if (!this.visible) {
      return;
    }
    const identity = this.hostId + '\n' + this.sessionId + (pairing ? '\n' + pairing : '');
    const rebindSameTarget = identity === this.targetIdentity && this.targetIdentity !== '';
    this.targetIdentity = identity;
    this.stopStream();
    if (!rebindSameTarget) {
      // A real identity switch clears the previous host's usage; rebinding the same target keeps rows on screen.
      this.reading = undefined;
      this.providers = [];
      this.accountLabel = '';
      this.summary = undefined;
    }
    if (!this.sessionId) {
      const revision = this.streamRevision;
      this.usageTiming = log?.beginUsage();
      try {
        this.stream = this.service!.rpcFor(this.hostId).subscribeUsage(snapshot => {
          if (this.visible && this.streamRevision === revision) {
            this.usageTiming?.mark('用量首帧');
            this.usageTiming = undefined;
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

  private currentRequest(request: number, host: string): boolean {
    return this.visible && request === this.request && host === this.hostId;
  }

  // The summary and the usage meters are independent reads: start both before awaiting either.
  private async loadSummary(request: number, host: string): Promise<void> {
    try {
      const rpc = this.service!.rpcFor(host);
      const status = await (rpc.readHostCapabilities?.() ?? rpc.status());
      if (!this.currentRequest(request, host)) return;
      const summary = await rpc.readUsageSummary(status.capabilities);
      if (summary && this.currentRequest(request, host)) {
        this.summary = summary;
      }
    } catch {
      // The summary card is optional; keep showing the usage meters if it is unavailable.
    }
  }

  private async loadUsage(request: number, host: string, sessionId: string, refresh: boolean,
    streamUpdates: number): Promise<void> {
    try {
      const rpc = this.service!.rpcFor(host);
      if (sessionId) {
        const usage = await rpc.chatUsage(sessionId);
        if (this.currentRequest(request, host) && this.sessionId === sessionId) {
          if (usage.status === 'ok' && usage.rateLimits) {
            this.reading = usage.rateLimits;
            this.accountLabel = usage.account?.kind === 'managed' ? t('chat_ui_usage_account_managed', '会话使用托管账户') :
              usage.account?.kind === 'shared' ? t('chat_ui_usage_account_shared', '会话使用共享账户') :
                t('chat_ui_usage_account_system', '会话使用系统账户');
          } else {
            this.problem = usage.reason === 'apiKeyAuth' ? localized($r('app.string.aux_usage_apikey')) :
              usage.reason === 'codexVersion' ? localized($r('app.string.aux_usage_codex_version')) :
                localized($r('app.string.aux_usage_missing'));
          }
        }
      } else {
        if (!refresh) {
          const first = this.stream ? await this.stream.firstSnapshot : 'failed';
          if (first === 'snapshot' || first === 'closed' || !this.currentRequest(request, host) ||
            streamUpdates !== this.streamUpdates) return;
          this.usageTiming?.mark(first === 'timeout' ? '首帧超时，回退读取' :
            first === 'unsupported' ? '不支持订阅，回退读取' : '订阅失败，回退读取');
        }
        const data = await rpc.hostUsage(refresh);
        const next = usageProviders(data);
        const latestTs = (rows: UsageProvider[]): number => {
          let max = 0;
          for (const provider of rows) {
            for (const row of provider.readings) {
              const ts = row.rateLimits?.updatedAt;
              if (typeof ts === 'number' && Number.isFinite(ts) && ts > max) {
                max = ts;
              }
            }
          }
          return max;
        };
        if (this.currentRequest(request, host) &&
          (streamUpdates === this.streamUpdates ||
            (refresh && latestTs(next) > latestTs(this.providers)))) {
          this.providers = next;
        }
      }
    } catch (error) {
      if (this.currentRequest(request, host) && (refresh || !this.providers.length)) {
        this.problem = friendlyError(error as Error, localized($r('app.string.aux_usage_read_failed')));
      }
    }
  }

  private async load(refresh: boolean): Promise<void> {
    if (!this.visible) return;
    const request = ++this.request;
    const streamUpdates = this.streamUpdates;
    const host = this.hostId;
    const sessionId = this.sessionId;
    this.loading = true;
    this.onLoadingChange(true);
    this.problem = '';
    try {
      const summary = this.loadSummary(request, host);
      const usage = this.loadUsage(request, host, sessionId, refresh, streamUpdates);
      // The optional summary may still arrive later. Show the refresh action as soon as the first meters settle.
      if (!refresh && this.stream) await usage;
      else await Promise.all([summary, usage]);
    } finally {
      if (this.currentRequest(request, host)) {
        this.loading = false;
        this.onLoadingChange(false);
      }
    }
  }

  private providerRenderKey(provider: UsageProvider): string {
    const parts: string[] = [provider.id, this.displayMode()];
    for (const row of provider.readings) {
      const ts = row.rateLimits?.updatedAt ?? 0;
      const status = row.rateLimits?.status ?? '';
      const meters = usageMeters(row.rateLimits).map(m => m.percent.toString()).join(',');
      parts.push(row.key + ':' + ts.toString() + ':' + status + ':' + (row.fetching ? '1' : '0') + ':' + meters);
    }
    return parts.join('|');
  }

  private displayMode(): UsageDisplayMode {
    return parseUsageDisplayMode(this.usageDisplayRaw);
  }

  private displayOptions(): SegmentOption[] {
    return [
      { value: 'used', label: localized($r('app.string.usage_mode_used')) },
      { value: 'remaining', label: localized($r('app.string.usage_mode_remaining')) }
    ];
  }

  private setUsageDisplayMode(value: string): void {
    const next = parseUsageDisplayMode(value);
    AppStorage.setOrCreate<string>(USAGE_DISPLAY_STORAGE_KEY, serializeUsageDisplayMode(next));
    const store = this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore');
    if (store) {
      store.setUsageDisplayMode(next).catch(() => {});
    }
  }

  @Builder
  usageDisplayControl() {
    SegmentedControl({
      options: this.displayOptions(),
      selected: this.displayMode(),
      onSheet: this.showHeader,
      onChange: (value: string) => this.setUsageDisplayMode(value)
    })
  }

  @Builder
  summaryCard() {
    if (this.summary) {
      GroupedCard() {
        Row() {
          Column({ space: 3 }) {
            Text(usageSummaryLabels(this.summary!).agentsStarted).fontSize(20).fontWeight(FontWeight.Medium)
              .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_ink')).maxLines(1)
            Text(t('chat_ui_usage_agents_started', '已启动智能体')).fontSize(META.fontSize)
              .fontColor($r('app.color.orca_secondary')).maxLines(2).textAlign(TextAlign.Center)
              .wordBreak(WordBreak.BREAK_WORD)
          }.layoutWeight(1).constraintSize({ minWidth: 0 }).padding({ left: 4, right: 4 }).alignItems(HorizontalAlign.Center)
          Column({ space: 3 }) {
            Text(usageSummaryLabels(this.summary!).agentTime).fontSize(20).fontWeight(FontWeight.Medium)
              .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_ink')).maxLines(1)
            Text(t('chat_ui_usage_agent_time', '智能体时间')).fontSize(META.fontSize)
              .fontColor($r('app.color.orca_secondary')).maxLines(2).textAlign(TextAlign.Center)
              .wordBreak(WordBreak.BREAK_WORD)
          }.layoutWeight(1).constraintSize({ minWidth: 0 }).padding({ left: 4, right: 4 }).alignItems(HorizontalAlign.Center)
          Column({ space: 3 }) {
            Text(usageSummaryLabels(this.summary!).pullRequestsCreated).fontSize(20).fontWeight(FontWeight.Medium)
              .fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_ink')).maxLines(1)
            Text(t('chat_ui_usage_prs_created', '已创建 PR')).fontSize(META.fontSize)
              .fontColor($r('app.color.orca_secondary')).maxLines(2).textAlign(TextAlign.Center)
              .wordBreak(WordBreak.BREAK_WORD)
          }.layoutWeight(1).constraintSize({ minWidth: 0 }).padding({ left: 4, right: 4 }).alignItems(HorizontalAlign.Center)
        }.width('100%').padding({ top: 14, bottom: 14 })
      }
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.sessionId) {
          Row() {
            Text(localized($r('app.string.aux_current_session')))
              .fontSize(SECTION_HEADER.fontSize)
              .lineHeight(lineHeightFp(SECTION_HEADER))
              .fontWeight(SECTION_HEADER.fontWeight)
              .fontColor($r('app.color.orca_secondary'))
              .layoutWeight(1)
            if (this.loading) {
              WorkingSpinnerRing({ ringSize: 18, label: localized($r('app.string.aux_usage_reading')) })
                .margin({ right: 12 })
            } else {
              IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.aux_refresh_usage')), action: () => this.load(true) })
            }
          }.width('100%').alignItems(VerticalAlign.Center)
        } else if (this.showHeader) {
          Row() {
            Blank()
            if (this.loading) {
              WorkingSpinnerRing({ ringSize: 18, label: localized($r('app.string.aux_usage_reading')) })
                .margin({ right: 12 })
            } else {
              IconButton({ glyph: $r('app.media.ui_refresh_cw'), label: localized($r('app.string.aux_refresh_usage')), action: () => this.load(true) })
            }
          }.width('100%').alignItems(VerticalAlign.Center)
        }
        if (this.problem) {
          Notice({ title: this.problem })
        }
        this.summaryCard()
        this.usageDisplayControl()
        if (this.reading) {
          GroupedCard() {
            UsageReadingCard({
              reading: { key: 'current', rateLimits: this.reading, label: this.accountLabel, fetching: false },
              providerId: this.reading.provider,
              displayMode: this.displayMode()
            }).padding(16)
          }
        } else if (!this.sessionId) {
          ForEach(visibleUsageProviders(this.providers), (provider: UsageProvider) => {
            UsageProviderCard({ provider, displayMode: this.displayMode() })
          }, (provider: UsageProvider) => this.providerRenderKey(provider))
        }
      }.width('100%').constraintSize({ maxWidth: 700 })
        .padding({ left: SCREEN_INSET, right: SCREEN_INSET, top: this.showHeader ? 4 : 6,
          bottom: withGestureBottom(16 + this.bottomInset, this.gestureBottom, this.keyboardVisible) })
        .alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).backgroundColor($r('app.color.orca_grouped'))
    .scrollBar(BarState.Off)
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.areaVisible = visible;
      this.syncActivity();
    })
  }
}

@Component
export struct AccountUsagePage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('syncHost') hostId: string = '';
  @Prop @Watch('syncActivity') active: boolean = true;
  @Prop fromActivity: boolean = false;
  @StorageProp('orcaIsForeground') @Watch('syncActivity') foreground: boolean = true;
  @LocalStorageProp('orcaLocked') @Watch('syncActivity') locked: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  onSwitchHost: (host: HostProfile) => void = () => {};
  @State private state: ConnectionState = ConnectionState.Idle;
  @State private problem: string = '';
  @State private refreshing: boolean = false;
  @State private refreshToken: number = 0;
  @State private watching: boolean = false;
  private mounted = false;
  private areaVisible = false;
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.mounted = true;
    // Seed the first render without publishing an idle notice while ArkUI measures the visible area.
    if (this.active && this.foreground && !this.locked) this.syncHost();
    this.syncActivity();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.syncActivity();
  }

  private syncActivity(): void {
    const active = this.mounted && this.areaVisible && this.active && this.foreground && !this.locked;
    if (active === this.watching) return;
    this.watching = active;
    if (!active) {
      this.stopObserving?.();
      this.stopObserving = undefined;
      this.refreshing = false;
      return;
    }
    // Capture the selected host before creating the connected-only sheet or issuing a usage RPC.
    if (diagnosticsRecording() && this.hostId) {
      const host = this.service!.getHostSnapshot(this.hostId);
      if (host) this.service!.diagnosticsFor(this.hostId).usageEntered(hostConnectionDisplay(host).phase,
        this.fromActivity, host.connectionTransport);
    }
    this.stopObserving = this.service!.observeHosts(() => this.syncHost());
  }

  private syncHost(): void {
    if (!this.mounted) return;
    const host = this.service!.getHostSnapshot(this.hostId);
    this.state = host?.state ?? ConnectionState.Idle;
    this.problem = host ? visibleConnectionError(host, localized($r('app.string.bot_connect_failed'))) : '';
  }

  build() {
    Column() {
      Row() {
        Text(localized($r('app.string.aux_usage_title')))
          .fontSize(PAGE_TITLE.fontSize)
          .lineHeight(lineHeightFp(PAGE_TITLE))
          .fontWeight(PAGE_TITLE.fontWeight)
          .letterSpacing(PAGE_TITLE.letterSpacing)
          .fontColor($r('app.color.orca_ink'))
          .layoutWeight(1)
          .padding({ left: SCREEN_INSET })
        if (this.hostId && this.state === ConnectionState.Connected) {
          if (this.refreshing) {
            Stack({ alignContent: Alignment.Center }) {
              WorkingSpinnerRing({ ringSize: 18, label: localized($r('app.string.aux_usage_reading')) })
            }.width(44).height(44)
          } else {
            IconButton({
              glyph: $r('app.media.ui_refresh_cw'),
              label: localized($r('app.string.aux_refresh_usage')),
              action: () => { this.refreshToken++; }
            })
          }
        }
      }.height(56).width('100%').padding({ right: 8 }).alignItems(VerticalAlign.Center)
      if (this.hostId) {
        HostSwitcher({ service: this.service, hostId: this.hostId, compact: true, onSelect: this.onSwitchHost })
          .constraintSize({ maxWidth: '100%' }).alignSelf(ItemAlign.Start).margin({ left: 12, bottom: 4 })
      }
      if (!this.hostId) {
        Notice({ title: localized($r('app.string.aux_pair_for_usage')) })
      } else if (this.state === ConnectionState.Connected) {
        Column() {
          AccountUsageSheet({
            service: this.service,
            hostId: this.hostId,
            active: this.watching,
            bottomInset: this.bottomInset,
            gestureBottom: this.gestureBottom,
            keyboardVisible: this.keyboardVisible,
            showHeader: false,
            refreshToken: this.refreshToken,
            onLoadingChange: (loading: boolean) => this.refreshing = loading
          })
        }.width('100%').layoutWeight(1)
      } else {
        Notice({ title: this.state === ConnectionState.Failed ? localized($r('app.string.bot_connect_failed')) :
        connectionLabel(this.state),
          detail: this.problem,
          action: this.state === ConnectionState.Idle || this.state === ConnectionState.Failed ? localized($r('app.string.action_reconnect')) : '',
          onAction: () => { this.service!.connect(this.hostId).catch(() => {}); } })
      }
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.orca_grouped'))
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.areaVisible = visible;
      this.syncActivity();
    })
  }
}

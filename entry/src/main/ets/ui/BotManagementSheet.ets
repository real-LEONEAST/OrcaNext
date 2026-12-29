import { BOTS_MOBILE, BotTidyUpData, BotUpdatePatch } from '../rpc/BotRpc';
import { DesktopBot, RuntimeClientEvent } from '../rpc/RuntimeRpc';
import { SessionSubscription } from '../session/HostSession';
import { BotMemoryFactsPane } from './BotMemoryFactsPane';
import { BotMemoryHistoryPane } from './BotMemoryHistoryPane';
import { BotTidyUpPane } from './BotTidyUpPane';
import { BotToolsPane } from './BotToolsPane';
import { actionFocus, DisclosureArrow } from './Chrome';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import {
  affectsBot, BotUpkeepScope, formatUpkeep, identityPatch, tidyStatus, upkeepError, upkeepStamp, validTidyView
} from './models/BotUpkeep';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';

const MAX_TIDY_READS = 8;

// Only edits live in the detail page. Missing fields follow the latest verified Bot.
export interface BotSettingsDraft {
  hostId: string;
  botId: string;
  name?: string;
  agent?: string;
  paused?: boolean;
}

@Component
export struct BotManagementSheet {
  scope?: BotUpkeepScope = undefined;
  @Prop @Watch('presenceChanged') active: boolean = false;
  @Link page: string;
  @Link draft: BotSettingsDraft;
  @Prop readOnlyReason: string = '';
  @Prop hostName: string = '';
  onSaved: (scope: BotUpkeepScope, bot: DesktopBot) => void = () => {};
  @State private bot?: DesktopBot = undefined;
  @State private capabilities: string[] = [];
  @State private problem: string = '';
  @State private locked: boolean = false;
  @State private revision: number = 0;
  @State private view?: BotTidyUpData = undefined;
  @State private tidyProblem: string = '';
  @State private pendingStart: boolean = false;
  @State private reading: boolean = false;
  @State private snapshot: number = 0;
  private visible = false;
  private verification = 0;
  private stream?: SessionSubscription;
  private eventTimer = -1;
  private refreshPending = false;
  private pollTimer = -1;
  private polls = 0;
  private observing = false;
  private lifecycle = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.presenceChanged();
  }

  private presenceChanged(): void {
    if (!this.current()) {
      this.pause();
      return;
    }
    if (this.observing) return;
    this.observing = true;
    const cycle = ++this.lifecycle;
    if (!this.bot) this.verify();
    else if (this.refreshPending || this.pendingStart || this.view?.running) this.refresh();
    try {
      this.stream = this.scope!.rpc.subscribeClientEvents((event?: RuntimeClientEvent) => {
        if (event && cycle === this.lifecycle && this.current() && affectsBot(event, this.scope!.botId) && this.eventTimer === -1) {
          this.eventTimer = setTimeout(() => {
            if (cycle !== this.lifecycle) return;
            this.eventTimer = -1;
            if (!this.current() || !this.bot) return;
            if (this.locked) this.refreshPending = true;
            else this.refresh();
          }, 250);
        }
      });
    } catch {
      // Older hosts can still use manual refresh and bounded reads during a run.
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    if (this.locked) this.endWrite(false);
    this.pause();
    this.bot = undefined;
    this.view = undefined;
  }

  private pause(): void {
    if (!this.observing) return;
    this.observing = false;
    this.lifecycle++;
    this.verification++;
    this.snapshot++;
    if (this.eventTimer !== -1 || this.reading || this.locked) this.refreshPending = true;
    this.reading = false;
    clearTimeout(this.eventTimer);
    clearTimeout(this.pollTimer);
    this.eventTimer = -1;
    this.pollTimer = -1;
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
  }

  private current(): boolean {
    return this.visible && this.active && !this.readOnlyReason && this.scope?.current() === true;
  }

  private back(page: string): void {
    if (this.current() && this.page === page && !this.locked) this.page = 'home';
  }

  private async verify(): Promise<void> {
    if (!this.current() || this.locked) return;
    const scope = this.scope!;
    const request = ++this.verification;
    this.problem = '';
    try {
      const status = await scope.rpc.status();
      if (!this.visible || !scope.current(request, this.verification)) return;
      this.capabilities = status.capabilities ?? [];
      const list = await scope.rpc.listBots();
      if (!this.visible || !scope.current(request, this.verification)) return;
      const bot = list.bots.find(item => item.id === scope.botId);
      if (list.botsEnabled === false || !bot) {
        this.problem = list.botsEnabled === false ?
          t('bot_mgmt_disabled', '电脑端已禁用 Bot。') : t('bot_mgmt_missing', '找不到这个 Bot，请刷新列表。');
        return;
      }
      this.bot = bot;
      this.refresh();
    } catch (error) {
      if (this.visible && scope.current(request, this.verification)) this.problem = upkeepError(error as Error);
    }
  }

  private refresh(): void {
    if (!this.current() || this.locked) return;
    this.refreshPending = false;
    clearTimeout(this.eventTimer);
    this.eventTimer = -1;
    this.revision = ++this.scope!.revision;
    this.readTidy();
  }

  private async readTidy(): Promise<void> {
    if (!this.current() || this.locked) return;
    clearTimeout(this.pollTimer);
    this.pollTimer = -1;
    const cycle = this.lifecycle;
    const request = ++this.snapshot;
    const scope = this.scope!;
    this.reading = true;
    this.tidyProblem = '';
    try {
      const result = await scope.rpc.getBotTidyUp(scope.botId);
      if (!this.visible || !scope.current(request, this.snapshot)) return;
      const next = result?.tidyUp;
      if (!validTidyView(next)) {
        this.tidyProblem = t('bot_mgmt_failed', '操作失败，请刷新后再试。');
        return;
      }
      const wasRunning = this.pendingStart || this.view?.running === true;
      // Acknowledgement can precede running=true. An unchanged last is not proof of completion.
      if (next.running || next.last?.at !== this.view?.last?.at || next.last?.rowId !== this.view?.last?.rowId ||
        (next.error && next.error !== this.view?.error)) {
        this.pendingStart = false;
      }
      this.view = next;
      if (wasRunning && !next.running && !this.pendingStart) this.revision = ++scope.revision;
      if (next.running || this.pendingStart) {
        if (this.polls < MAX_TIDY_READS) {
          this.polls++;
          this.pollTimer = setTimeout(() => {
            if (cycle === this.lifecycle && this.current() && this.snapshot === request + 1) this.readTidy();
          }, this.polls <= 2 ? 3000 : 10000);
        } else if (this.pendingStart) {
          this.tidyProblem = t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
          this.pendingStart = false;
        }
      } else {
        this.polls = 0;
      }
    } catch (error) {
      if (this.visible && scope.current(request, this.snapshot)) this.tidyProblem = upkeepError(error as Error);
    } finally {
      if (this.visible && scope.current(request, this.snapshot)) {
        this.snapshot++;
        this.reading = false;
      }
    }
  }

  private beginWrite(): boolean {
    // A matching change event already invalidates confirmations during the coalescing delay.
    if (this.page !== 'home' && (this.eventTimer !== -1 || !this.capabilities.includes(BOTS_MOBILE))) return false;
    if (!this.current() || !this.bot || !this.scope!.beginWrite(this.revision)) return false;
    this.locked = true;
    this.snapshot++;
    this.reading = false;
    clearTimeout(this.pollTimer);
    return true;
  }

  private endWrite(changed: boolean): void {
    if (!this.locked) return;
    this.locked = false;
    if (!this.scope!.endWrite() || !this.visible) return;
    if (changed || this.refreshPending) {
      this.refresh();
    } else {
      this.readTidy();
    }
  }

  private editName(value: string): void {
    if (!this.current() || !this.bot || this.locked) return;
    this.draft.name = value === this.bot.name ? undefined : value;
  }

  private editAgent(value: string): void {
    if (!this.current() || !this.bot || this.locked) return;
    this.draft.agent = value === (this.bot.agent ?? '') ? undefined : value;
  }

  private editPaused(paused: boolean): void {
    if (!this.current() || !this.bot || this.locked) return;
    this.draft.paused = paused === (this.bot.paused === true) ? undefined : paused;
  }

  private identityChanges(): BotUpdatePatch {
    if (!this.bot) return {};
    return identityPatch(this.bot, this.draft.name ?? this.bot.name, this.draft.agent ?? this.bot.agent ?? '',
      this.draft.paused ?? (this.bot.paused === true));
  }

  private async saveIdentity(): Promise<void> {
    const patch = this.identityChanges();
    if (!Object.keys(patch).length || !this.beginWrite()) return;
    const scope = this.scope!;
    this.problem = '';
    try {
      const updated = await scope.rpc.updateBot(scope.botId, patch);
      if (!this.current()) return;
      if (updated?.id === scope.botId && updated.name) {
        this.onSaved(scope, updated);
      } else {
        this.problem = t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
      }
    } catch (error) {
      if (this.current()) this.problem = upkeepError(error as Error);
    } finally {
      this.endWrite(true);
    }
  }

  private summary(): string {
    if (this.tidyProblem) return this.tidyProblem;
    if (!this.view) return localized($r('app.string.loading'));
    const last = this.view.last;
    return tidyStatus(this.view, this.pendingStart) +
      (last?.at ? '\n' + formatUpkeep(t('bot_tidy_last', '上次有变更的整理 · %s'), upkeepStamp(last.at)) : '');
  }

  @Builder
  headerAction(glyph: Resource, label: Resource, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(glyph).fontSize(20).fontColor([$r('app.color.orca_ink')])
    }.width(48).height(48).padding(0).borderRadius(24).backgroundColor(Color.Transparent)
      .accessibilityText(localized(label)).focusBox(actionFocus()).enabled(!this.locked).onClick(action)
  }

  @Builder
  navigation(title: string, page: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Column({ space: 4 }) {
          Text(title).fontSize(16).fontColor($r('app.color.orca_ink'))
          if (page === 'tidy') {
            Text(this.summary()).fontSize(14).fontColor($r('app.color.orca_secondary'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        DisclosureArrow()
      }.width('100%').padding(16)
    }.width('100%').constraintSize({ minHeight: 48 }).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .enabled(!this.locked).focusBox(actionFocus()).onClick(() => {
        if (!this.current() || this.locked) return;
        this.page = page;
        if (page === 'tidy') this.readTidy();
      })
  }

  @Builder
  home() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.bot) {
          GroupedCard({ onSheet: true }) {
            Column({ space: 8 }) {
              Text(t('bot_mgmt_name', '名称')).fontSize(14).fontColor($r('app.color.orca_secondary'))
              TextInput({ text: this.draft.name ?? this.bot.name }).height(48).width('100%').enabled(!this.locked)
                .onChange(value => this.editName(value))
              Text(t('bot_mgmt_agent', 'Agent')).fontSize(14).fontColor($r('app.color.orca_secondary'))
              TextInput({ text: this.draft.agent ?? this.bot.agent ?? '' }).height(48).width('100%').enabled(!this.locked)
                .onChange(value => this.editAgent(value))
              Text(t('bot_mgmt_host', '所属电脑')).fontSize(14).fontColor($r('app.color.orca_secondary'))
              Text(this.hostName).fontSize(16).fontColor($r('app.color.orca_ink'))
              Row({ space: 8 }) {
                Text(t('bot_mgmt_enabled', '启用 Bot')).fontSize(16).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: !(this.draft.paused ?? this.bot.paused) }).enabled(!this.locked)
                  .flexShrink(0).accessibilityText(t('bot_mgmt_enabled', '启用 Bot'))
                  .responseRegion({ x: -6, y: -14, width: 48, height: 48 })
                  .onChange(value => this.editPaused(!value))
              }.width('100%').constraintSize({ minHeight: 48 }).alignItems(VerticalAlign.Center)
            }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
          }
          if (this.problem) {
            Text(this.problem).fontColor($r('app.color.orca_danger'))
          }
          Button(t('bot_mgmt_save', '保存 Bot 设置')).width('100%').constraintSize({ minHeight: 48 })
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .enabled(!this.locked && Object.keys(this.identityChanges()).length > 0)
            .onClick(() => this.saveIdentity())
          GroupedCard({ onSheet: true }) {
            this.navigation(t('bot_memory_fact_title', '当前事实'), 'facts')
            GroupedDivider()
            this.navigation(t('bot_memory_history_title', '记忆历史'), 'history')
            GroupedDivider()
            this.navigation(t('bot_tidy_title', '整理记忆'), 'tidy')
            GroupedDivider()
            this.navigation(t('bot_tools_title', '工具'), 'tools')
          }
        } else if (this.problem) {
          Text(this.problem).fontColor($r('app.color.orca_danger'))
          Button($r('app.string.action_retry')).constraintSize({ minHeight: 48 }).onClick(() => this.verify())
        } else {
          Text($r('app.string.loading')).fontColor($r('app.color.orca_secondary'))
        }
      }.width('100%').constraintSize({ maxWidth: 680 }).padding({ left: 16, right: 16, bottom: 24 })
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  build() {
    if (this.readOnlyReason) {
      Column({ space: 8 }) {
        Text($r('app.string.detail_read_only')).fontSize(16).fontColor($r('app.color.orca_ink'))
        Text(this.readOnlyReason).fontSize(14).fontColor($r('app.color.orca_secondary'))
      }.width('100%').padding(16)
    } else if (this.page === 'home') {
      this.home()
    } else if (this.page === 'facts') {
      BotMemoryFactsPane({
        rpc: this.scope!.rpc.botFactsTools, hostId: this.scope!.hostId, botId: this.scope!.botId,
        botName: this.bot?.name ?? '', epoch: this.scope!.epoch, online: this.current(),
        locked: this.locked, revision: this.revision, folderWorkspaceId: this.bot?.folderWorkspaceId ?? '',
        capabilities: this.capabilities, active: () => this.current() && this.page === 'facts',
        beginWrite: () => this.page === 'facts' && this.beginWrite(),
        endWrite: (changed: boolean) => this.endWrite(changed),
        onBack: () => this.back('facts')
      })
    } else if (this.page === 'tools') {
      BotToolsPane({
        rpc: this.scope!.rpc.botFactsTools, hostId: this.scope!.hostId, botId: this.scope!.botId,
        botName: this.bot?.name ?? '', epoch: this.scope!.epoch, online: this.current(),
        locked: this.locked, revision: this.revision, capabilities: this.capabilities,
        active: () => this.current() && this.page === 'tools',
        onBack: () => this.back('tools')
      })
    } else {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          this.headerAction($r('sys.symbol.chevron_left'), $r('app.string.action_back'), () => this.page = 'home')
          Text(this.page === 'history' ? t('bot_memory_history_title', '记忆历史') : t('bot_tidy_title', '整理记忆'))
            .textAlign(TextAlign.Center).fontSize(18).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          this.headerAction($r('sys.symbol.arrow_clockwise'), $r('app.string.action_refresh'), () => this.refresh())
        }.width('100%')
        Text(this.bot?.name ?? '').fontSize(15).fontColor($r('app.color.orca_secondary'))
        if (!this.capabilities.includes(BOTS_MOBILE)) {
          Text(t('bot_mgmt_upgrade', '此功能需要更新电脑端 Orca。')).fontColor($r('app.color.orca_ink'))
        }
        if (this.page === 'history') {
          BotMemoryHistoryPane({
            scope: this.scope, botName: this.bot?.name ?? '', revision: this.revision,
            locked: this.locked || !this.capabilities.includes(BOTS_MOBILE),
            beginWrite: () => this.page === 'history' && this.beginWrite(),
            endWrite: (changed: boolean) => this.endWrite(changed)
          }).layoutWeight(1)
        } else if (this.page === 'tidy') {
          BotTidyUpPane({
            scope: this.scope, botName: this.bot?.name ?? '', paused: this.bot?.paused === true,
            capabilities: this.capabilities, view: this.view, pending: this.pendingStart,
            reading: this.reading, problem: this.tidyProblem, snapshot: this.snapshot,
            locked: this.locked || !this.capabilities.includes(BOTS_MOBILE),
            beginWrite: (snapshot: number) => this.page === 'tidy' && snapshot === this.snapshot &&
              !this.reading && !this.tidyProblem && this.beginWrite(),
            onStarted: () => {
              this.pendingStart = true;
              this.polls = 0;
            },
            onUndo: (view: BotTidyUpData) => this.view = view,
            endWrite: (changed: boolean) => this.endWrite(changed)
          }).layoutWeight(1)
        }
      }.width('100%').height('100%').constraintSize({ maxWidth: 680 }).padding({ left: 16, right: 16 })
    }
  }
}

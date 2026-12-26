import { BOTS_MOBILE, BotTidyUpData } from '../rpc/BotRpc';
import { DesktopBot, RuntimeClientEvent } from '../rpc/RuntimeRpc';
import { SessionSubscription } from '../session/HostSession';
import { BotMemoryHistoryPane } from './BotMemoryHistoryPane';
import { BotTidyUpPane } from './BotTidyUpPane';
import { actionFocus, DisclosureArrow } from './Chrome';
import { localized } from './models/Localized';
import {
  affectsBot, BotUpkeepScope, identityPatch, tidyStatus, upkeep, upkeepError, upkeepStamp, validTidyView
} from './models/BotUpkeep';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';

const MAX_TIDY_READS = 8;

@Component
export struct BotManagementSheet {
  @Require scope?: BotUpkeepScope = undefined;
  @Link page: string;
  @Prop hostName: string = '';
  onSaved: (scope: BotUpkeepScope, bot: DesktopBot) => void = () => {};
  @State private bot?: DesktopBot = undefined;
  @State private name: string = '';
  @State private agent: string = '';
  @State private paused: boolean = false;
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
  private pollTimer = -1;
  private polls = 0;

  aboutToAppear(): void {
    this.visible = true;
    if (!this.current()) return;
    this.verify();
    try {
      this.stream = this.scope!.rpc.subscribeClientEvents((event?: RuntimeClientEvent) => {
        if (event && this.current() && affectsBot(event, this.scope!.botId) && this.eventTimer === -1) {
          this.eventTimer = setTimeout(() => {
            this.eventTimer = -1;
            if (this.current() && this.bot && !this.locked) this.refresh();
          }, 250);
        }
      });
    } catch {
      // Older hosts can still use manual refresh and bounded reads during a run.
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    clearTimeout(this.eventTimer);
    clearTimeout(this.pollTimer);
    this.stream?.unsubscribe().catch(() => {});
    this.stream = undefined;
    this.name = '';
    this.agent = '';
    this.bot = undefined;
    this.view = undefined;
  }

  private current(): boolean {
    return this.visible && this.scope!.current();
  }

  private async verify(): Promise<void> {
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
        this.problem = upkeep(list.botsEnabled === false ? 'bot_mgmt_disabled' : 'bot_mgmt_missing');
        return;
      }
      this.bot = bot;
      this.name = bot.name;
      this.agent = bot.agent ?? '';
      this.paused = bot.paused === true;
      this.refresh();
    } catch (error) {
      if (this.visible && scope.current(request, this.verification)) this.problem = upkeepError(error as Error);
    }
  }

  private refresh(): void {
    if (!this.current() || this.locked) return;
    clearTimeout(this.eventTimer);
    this.eventTimer = -1;
    this.revision = ++this.scope!.revision;
    this.readTidy();
  }

  private async readTidy(): Promise<void> {
    if (!this.current() || this.locked) return;
    clearTimeout(this.pollTimer);
    const request = ++this.snapshot;
    const scope = this.scope!;
    this.reading = true;
    this.tidyProblem = '';
    try {
      const result = await scope.rpc.getBotTidyUp(scope.botId);
      if (!this.visible || !scope.current(request, this.snapshot)) return;
      const next = result?.tidyUp;
      if (!validTidyView(next)) {
        this.tidyProblem = upkeep('bot_mgmt_failed');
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
          this.pollTimer = setTimeout(() => this.readTidy(), this.polls <= 2 ? 3000 : 10000);
        } else if (this.pendingStart) {
          this.tidyProblem = upkeep('bot_mgmt_unknown');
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
    if (!this.visible || !this.scope!.endWrite()) return;
    this.locked = false;
    if (changed) {
      this.refresh();
    } else {
      this.readTidy();
    }
  }

  private async saveIdentity(): Promise<void> {
    if (!this.bot) return;
    const patch = identityPatch(this.bot, this.name, this.agent, this.paused);
    if (!Object.keys(patch).length || !this.beginWrite()) return;
    const scope = this.scope!;
    this.problem = '';
    try {
      const updated = await scope.rpc.updateBot(scope.botId, patch);
      if (!this.current()) return;
      if (updated?.id === scope.botId && updated.name) {
        this.onSaved(scope, updated);
      } else {
        this.problem = upkeep('bot_mgmt_unknown');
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
    return tidyStatus(this.view, this.pendingStart) + (last?.at ? '\n' + upkeep('bot_tidy_last', upkeepStamp(last.at)) : '');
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
    }.width('100%').constraintSize({ minHeight: 48 }).padding(0).backgroundColor(Color.Transparent)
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
              Text(upkeep('bot_mgmt_name')).fontSize(14).fontColor($r('app.color.orca_secondary'))
              TextInput({ text: this.name }).height(48).width('100%').enabled(!this.locked)
                .onChange(value => this.name = value)
              Text(upkeep('bot_mgmt_agent')).fontSize(14).fontColor($r('app.color.orca_secondary'))
              TextInput({ text: this.agent }).height(48).width('100%').enabled(!this.locked)
                .onChange(value => this.agent = value)
              Text(upkeep('bot_mgmt_host')).fontSize(14).fontColor($r('app.color.orca_secondary'))
              Text(this.hostName).fontSize(16).fontColor($r('app.color.orca_ink'))
              Row({ space: 8 }) {
                Text(upkeep('bot_mgmt_enabled')).fontSize(16).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: !this.paused }).enabled(!this.locked)
                  .width(52).height(48).accessibilityText(upkeep('bot_mgmt_enabled'))
                  .onChange(value => this.paused = !value)
              }.width('100%')
            }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
          }
          if (this.problem) {
            Text(this.problem).fontColor($r('app.color.orca_danger'))
          }
          Button(upkeep('bot_mgmt_save')).width('100%').constraintSize({ minHeight: 48 })
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .enabled(!this.locked && Object.keys(identityPatch(this.bot, this.name, this.agent, this.paused)).length > 0)
            .onClick(() => this.saveIdentity())
          GroupedCard({ onSheet: true }) {
            this.navigation(upkeep('bot_memory_history_title'), 'history')
            GroupedDivider()
            this.navigation(upkeep('bot_tidy_title'), 'tidy')
          }
        } else if (this.problem) {
          Text(this.problem).fontColor($r('app.color.orca_danger'))
          Button($r('app.string.action_retry')).constraintSize({ minHeight: 48 }).onClick(() => this.verify())
        } else {
          Text($r('app.string.loading')).fontColor($r('app.color.orca_secondary'))
        }
      }.width('100%').constraintSize({ maxWidth: 680 }).padding({ left: 16, right: 16, bottom: 24 })
    }.width('100%').height('100%').align(Alignment.Top)
  }

  build() {
    if (this.page === 'home') {
      this.home()
    } else {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          this.headerAction($r('sys.symbol.chevron_left'), $r('app.string.action_back'), () => this.page = 'home')
          Text(upkeep(this.page === 'history' ? 'bot_memory_history_title' : 'bot_tidy_title'))
            .textAlign(TextAlign.Center).fontSize(18).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          this.headerAction($r('sys.symbol.arrow_clockwise'), $r('app.string.action_refresh'), () => this.refresh())
        }.width('100%')
        Text(this.bot?.name ?? '').fontSize(15).fontColor($r('app.color.orca_secondary'))
        if (!this.capabilities.includes(BOTS_MOBILE)) {
          Text(upkeep('bot_mgmt_upgrade')).fontColor($r('app.color.orca_ink'))
        }
        // TODO(C-mem2): 在 BotManagementSheet 中接入 BotMemoryFactsPane 和 BotToolsPane，绑定写锁和 revision。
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

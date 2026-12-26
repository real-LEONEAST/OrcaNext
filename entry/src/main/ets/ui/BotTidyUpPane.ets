import { BotTidyUpData, BotTidyUpFiled, BotTidyUpLast, BotTidyUpPatch } from '../rpc/BotRpc';
import { localized } from './models/Localized';
import {
  BotUpkeepScope, supportsTidyTime, tidyCounts, tidyFailure, tidyPatch, tidyStatus, tidyTimes, tidyUndoId,
  undoResult, upkeep, upkeepError, upkeepStamp, validTidyTime, validTidyView
} from './models/BotUpkeep';
import { GroupedCard } from './primitives/GroupedCard';

type TidyAction = 'save' | 'start' | 'undo';

@Component
export struct BotTidyUpPane {
  @Require scope?: BotUpkeepScope = undefined;
  @Prop botName: string = '';
  @Prop paused: boolean = false;
  @Prop capabilities: string[] = [];
  @Prop view?: BotTidyUpData = undefined;
  @Prop pending: boolean = false;
  @Prop reading: boolean = false;
  @Prop problem: string = '';
  @Prop snapshot: number = 0;
  @Prop locked: boolean = false;
  beginWrite: (snapshot: number) => boolean = () => false;
  onStarted: () => void = () => {};
  onUndo: (view: BotTidyUpData) => void = () => {};
  endWrite: (changed: boolean) => void = () => {};
  @State private draft: BotTidyUpPatch = {};
  @State private notice: string = '';
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.draft = {};
  }

  private current(): boolean {
    return this.visible && this.scope!.current();
  }

  private patch(): BotTidyUpPatch {
    return this.view ? tidyPatch(this.view.setting, this.draft, this.capabilities) : {};
  }

  private dirty(): boolean {
    return Object.keys(this.patch()).length > 0;
  }

  private setEnabled(on: boolean): void {
    this.notice = '';
    this.draft.on = on;
    this.draft = this.patch();
  }

  private setPeriod(index: number): void {
    this.notice = '';
    this.draft.every = index === 1 ? 'week' : 'night';
    this.draft = this.patch();
  }

  private setTime(value?: string): void {
    this.notice = '';
    this.draft.at = value;
    this.draft = this.patch();
  }

  private available(): boolean {
    return !!this.view && !this.reading && !this.problem && !this.locked && !this.pending && !this.view.running;
  }

  private canStart(): boolean {
    return this.available() && !this.dirty() && !this.paused && this.view?.setting.on === true;
  }

  private confirmStart(): void {
    if (!this.canStart() || !this.current()) return;
    const snapshot = this.snapshot;
    this.getUIContext().showAlertDialog({
      title: upkeep('bot_tidy_now'),
      message: this.botName + '\n\n' + upkeep('bot_tidy_confirm'),
      primaryButton: { value: localized($r('app.string.action_cancel')), defaultFocus: true, action: () => {} },
      secondaryButton: { value: upkeep('bot_tidy_now'), action: () => this.write('start', snapshot) }
    });
  }

  private confirmUndo(): void {
    const last = this.view?.last;
    const rowId = tidyUndoId(this.view);
    if (!last || !rowId || !this.available() || this.dirty() || !this.current()) return;
    const snapshot = this.snapshot;
    this.getUIContext().showAlertDialog({
      title: upkeep('bot_tidy_revert'),
      message: this.botName + ' · ' + upkeepStamp(last.at) + '\n' + tidyCounts(last) + '\n\n' + upkeep('bot_mgmt_restore'),
      primaryButton: { value: localized($r('app.string.action_cancel')), defaultFocus: true, action: () => {} },
      secondaryButton: { value: upkeep('bot_tidy_revert'), action: () => this.write('undo', snapshot, rowId) }
    });
  }

  private async write(action: TidyAction, snapshot: number, rowId: string = ''): Promise<void> {
    if (!this.current() || this.scope!.writing) return;
    if (action === 'undo' && (!rowId || rowId !== tidyUndoId(this.view) || snapshot !== this.snapshot)) {
      this.notice = upkeep('bot_tidy_stale');
      return;
    }
    if (snapshot !== this.snapshot) {
      this.notice = upkeep('bot_mgmt_reconfirm');
      return;
    }
    if (!this.available() || (action === 'start' && !this.canStart())) return;
    if (action === 'save' ? !this.dirty() : this.dirty()) return;
    const patch = this.patch();
    if (!this.beginWrite(snapshot)) {
      this.notice = upkeep('bot_mgmt_reconfirm');
      return;
    }
    const scope = this.scope!;
    this.notice = '';
    try {
      if (action === 'save') {
        const bot = await scope.rpc.updateBot(scope.botId, { tidyUp: patch });
        if (!this.current()) return;
        this.draft = {};
        this.notice = upkeep(bot?.id === scope.botId ? 'bot_tidy_saved' : 'bot_mgmt_unknown');
      } else if (action === 'start') {
        const reply = await scope.rpc.startBotTidyUp(scope.botId);
        if (!this.current()) return;
        if (reply?.started === true) {
          this.onStarted();
        } else {
          this.notice = upkeep('bot_mgmt_unknown');
        }
      } else {
        const reply = await scope.rpc.undoBotTidyUp(scope.botId, rowId);
        if (!this.current()) return;
        if (validTidyView(reply?.tidyUp)) this.onUndo(reply.tidyUp);
        this.notice = undoResult(reply?.undone);
      }
    } catch (error) {
      if (this.current()) {
        this.notice = upkeepError(error as Error);
        if (action === 'save') this.draft = {};
      }
    } finally {
      this.endWrite(true);
    }
  }

  private clockValue(): string {
    const at = this.draft.at ?? this.view?.setting.at;
    return at && validTidyTime(at) ? at : upkeep('bot_tidy_choose');
  }

  @Builder
  plan() {
    GroupedCard({ onSheet: true }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Text(upkeep('bot_tidy_schedule')).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.on ?? this.view!.setting.on })
            .width(52).height(48).accessibilityText(upkeep('bot_tidy_schedule')).enabled(this.available())
            .onChange(value => this.setEnabled(value))
        }.width('100%')
        Text(tidyStatus(this.view!, this.pending)).fontSize(15).fontColor($r('app.color.orca_ink'))
        if (this.view!.setting.on && (this.view!.failure || this.view!.error)) {
          Text(tidyFailure(this.view!.failure)).fontColor($r('app.color.orca_danger')).fontSize(15)
        }
        if (this.draft.on ?? this.view!.setting.on) {
          Select([{ value: upkeep('bot_tidy_night') }, { value: upkeep('bot_tidy_week') }])
            .selected((this.draft.every ?? this.view!.setting.every) === 'week' ? 1 : 0)
            .value(upkeep((this.draft.every ?? this.view!.setting.every) === 'week' ? 'bot_tidy_week' : 'bot_tidy_night'))
            .width('100%').height(48).enabled(this.available())
            .onSelect(index => this.setPeriod(index))
          if (supportsTidyTime(this.capabilities)) {
            Text(upkeep('bot_tidy_clock')).fontColor($r('app.color.orca_secondary')).fontSize(14)
            Select(tidyTimes(this.view!.setting.at).map((at): SelectOption => ({ value: at })))
              .selected(tidyTimes(this.view!.setting.at).indexOf(this.clockValue())).value(this.clockValue())
              .width('100%').height(48).enabled(this.available())
              .onSelect((_index, value) => this.setTime(value))
          }
        }
        if (this.dirty()) {
          Button(upkeep('bot_tidy_save')).width('100%').constraintSize({ minHeight: 48 })
            .enabled(this.available()).onClick(() => this.write('save', this.snapshot))
          Button($r('app.string.action_cancel')).width('100%').constraintSize({ minHeight: 48 })
            .enabled(!this.locked).onClick(() => this.draft = {})
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
    }
  }

  @Builder
  details(label: string, values: string[]) {
    if (values.length) {
      Text(label).fontWeight(FontWeight.Medium).fontSize(15).fontColor($r('app.color.orca_ink'))
      ForEach(values, (value: string) => {
        Text(value).fontSize(15).fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_ALL)
      }, (_value: string, index: number) => this.snapshot + '/' + index)
    }
  }

  @Builder
  summary(last: BotTidyUpLast) {
    GroupedCard({ onSheet: true }) {
      Column({ space: 10 }) {
        Text(upkeep('bot_tidy_last', upkeepStamp(last.at))).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
        Text(upkeep('bot_tidy_read', last.chats, Math.max(1, Math.round(last.tookMs / 60000))))
          .fontSize(14).fontColor($r('app.color.orca_secondary'))
        Text(tidyCounts(last)).fontSize(15).fontColor($r('app.color.orca_ink'))
        this.details(upkeep('bot_tidy_learned'), last.learned)
        this.details(upkeep('bot_tidy_replaced'), last.replaced)
        ForEach(last.filed, (item: BotTidyUpFiled) => {
          Text(upkeep('bot_tidy_filed', item.topic, item.count)).fontSize(15).fontColor($r('app.color.orca_secondary'))
        }, (_item: BotTidyUpFiled, index: number) => this.snapshot + '/' + index)
        if (last.undone) {
          Text(upkeep('bot_tidy_undone')).fontColor($r('app.color.orca_secondary'))
        } else if (tidyUndoId(this.view)) {
          Button(upkeep('bot_tidy_revert')).width('100%').constraintSize({ minHeight: 48 })
            .fontColor($r('app.color.orca_danger')).backgroundColor($r('app.color.orca_danger_surface'))
            .enabled(this.available() && !this.dirty()).onClick(() => this.confirmUndo())
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
    }
  }

  @Builder
  content() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.problem) {
          Text(this.problem).fontColor($r('app.color.orca_danger'))
        } else if (this.view) {
          this.plan()
          if (this.view.setting.on && !this.dirty()) {
            if (this.paused) {
              Text(upkeep('bot_tidy_paused')).fontColor($r('app.color.orca_secondary'))
            }
            Button(upkeep('bot_tidy_now')).width('100%').constraintSize({ minHeight: 48 })
              .enabled(this.canStart()).onClick(() => this.confirmStart())
          }
          if (this.view.last) {
            ForEach([this.view.last], (last: BotTidyUpLast) => {
              this.summary(last)
            }, (_last: BotTidyUpLast) => this.snapshot.toString())
          } else {
            Text(upkeep('bot_tidy_empty')).fontColor($r('app.color.orca_secondary'))
          }
        } else if (this.reading) {
          Text($r('app.string.loading')).fontColor($r('app.color.orca_secondary'))
        }
      }.width('100%').padding({ top: 8, bottom: 24 }).alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.Top)
  }

  build() {
    Column() {
      if (this.notice) {
        Text(this.notice).fontSize(15).fontColor($r('app.color.orca_ink')).width('100%').padding(8)
      }
      this.content()
    }.width('100%').height('100%')
  }
}

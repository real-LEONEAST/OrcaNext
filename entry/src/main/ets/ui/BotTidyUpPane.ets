import { BotTidyUpData, BotTidyUpFiled, BotTidyUpLast, BotTidyUpPatch } from '../rpc/BotRpc';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import {
  BotUpkeepScope, formatUpkeep, supportsTidyTime, tidyCounts, tidyFailure, tidyPatch, tidyStatus, tidyTimes, tidyUndoId,
  undoResult, upkeepError, upkeepStamp, validTidyTime, validTidyView
} from './models/BotUpkeep';
import { actionFocus } from './Chrome';
import { GroupedCard } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';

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
      title: t('bot_tidy_now', '立即整理'),
      message: this.botName + '\n\n' + t('bot_tidy_confirm', '将读取此 Bot 的聊天，可能改写主记忆文件、主题文件和归档。'),
      primaryButton: { value: localized($r('app.string.action_cancel')), defaultFocus: true, action: () => {} },
      secondaryButton: { value: t('bot_tidy_now', '立即整理'), action: () => this.write('start', snapshot) }
    });
  }

  private confirmUndo(): void {
    const last = this.view?.last;
    const rowId = tidyUndoId(this.view);
    if (!last || !rowId || !this.available() || this.dirty() || !this.current()) return;
    const snapshot = this.snapshot;
    this.getUIContext().showAlertDialog({
      title: t('bot_tidy_revert', '撤销上次整理'),
      message: this.botName + ' · ' + upkeepStamp(last.at) + '\n' + tidyCounts(last) +
        '\n\n' + t('bot_mgmt_restore', '仅尝试恢复主记忆文件中未被覆盖的部分。主题、归档和后续编辑不会回退。'),
      primaryButton: { value: localized($r('app.string.action_cancel')), defaultFocus: true, action: () => {} },
      secondaryButton: { value: t('bot_tidy_revert', '撤销上次整理'), action: () => this.write('undo', snapshot, rowId) }
    });
  }

  private async write(action: TidyAction, snapshot: number, rowId: string = ''): Promise<void> {
    if (!this.current() || this.scope!.writing) return;
    if (action === 'undo' && (!rowId || rowId !== tidyUndoId(this.view) || snapshot !== this.snapshot)) {
      this.notice = t('bot_tidy_stale', '上次整理已变化，请刷新后重新确认。');
      return;
    }
    if (snapshot !== this.snapshot) {
      this.notice = t('bot_mgmt_reconfirm', '内容已变化，请核对后重新确认。');
      return;
    }
    if (!this.available() || (action === 'start' && !this.canStart())) return;
    if (action === 'save' ? !this.dirty() : this.dirty()) return;
    const patch = this.patch();
    if (!this.beginWrite(snapshot)) {
      this.notice = t('bot_mgmt_reconfirm', '内容已变化，请核对后重新确认。');
      return;
    }
    const scope = this.scope!;
    this.notice = '';
    try {
      if (action === 'save') {
        const bot = await scope.rpc.updateBot(scope.botId, { tidyUp: patch });
        if (!this.current()) return;
        this.draft = {};
        this.notice = bot?.id === scope.botId ?
          t('bot_tidy_saved', '已保存整理计划。') : t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
      } else if (action === 'start') {
        const reply = await scope.rpc.startBotTidyUp(scope.botId);
        if (!this.current()) return;
        if (reply?.started === true) {
          this.onStarted();
        } else {
          this.notice = t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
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
    return at && validTidyTime(at) ? at : t('bot_tidy_choose', '选择时间');
  }

  @Builder
  plan() {
    GroupedCard({ onSheet: true }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Text(t('bot_tidy_schedule', '定期整理')).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.on ?? this.view!.setting.on })
            .flexShrink(0).accessibilityText(t('bot_tidy_schedule', '定期整理')).enabled(this.available())
            .responseRegion({ x: -6, y: -14, width: 48, height: 48 })
            .onChange(value => this.setEnabled(value))
        }.width('100%').constraintSize({ minHeight: 48 }).alignItems(VerticalAlign.Center)
        Text(tidyStatus(this.view!, this.pending)).fontSize(15).fontColor($r('app.color.orca_ink'))
        if (this.view!.setting.on && (this.view!.failure || this.view!.error)) {
          Text(tidyFailure(this.view!.failure)).fontColor($r('app.color.orca_danger')).fontSize(15)
        }
        if (this.draft.on ?? this.view!.setting.on) {
          Select([{ value: t('bot_tidy_night', '每晚') }, { value: t('bot_tidy_week', '每 7 天') }])
            .selected((this.draft.every ?? this.view!.setting.every) === 'week' ? 1 : 0)
            .value((this.draft.every ?? this.view!.setting.every) === 'week' ?
              t('bot_tidy_week', '每 7 天') : t('bot_tidy_night', '每晚'))
            .width('100%').height(48).enabled(this.available())
            .onSelect(index => this.setPeriod(index))
          if (supportsTidyTime(this.capabilities)) {
            Text(t('bot_tidy_clock', '电脑本地时间（此后运行）')).fontColor($r('app.color.orca_secondary')).fontSize(14)
            Select(tidyTimes(this.view!.setting.at).map((at): SelectOption => ({ value: at })))
              .selected(tidyTimes(this.view!.setting.at).indexOf(this.clockValue())).value(this.clockValue())
              .width('100%').height(48).enabled(this.available())
              .onSelect((_index, value) => this.setTime(value))
          }
        }
        if (this.dirty()) {
          Button({ type: ButtonType.Normal }) {
            Text(t('bot_tidy_save', '保存整理计划')).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_on_create_action'))
          }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
            .backgroundColor(this.available() ? $r('app.color.orca_create_action') : $r('app.color.orca_send_disabled'))
            .opacity(this.available() ? 1 : 0.55).enabled(this.available())
            .focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => this.write('save', this.snapshot))
          Button({ type: ButtonType.Normal }) {
            Text(localized($r('app.string.action_cancel'))).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_accent'))
          }.width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).enabled(!this.locked)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => this.draft = {})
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
        Text(formatUpkeep(t('bot_tidy_last', '上次有变更的整理 · %s'), upkeepStamp(last.at))).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
        Text(formatUpkeep(t('bot_tidy_read', '读取聊天 %d 个 · 耗时约 %d 分钟'), last.chats, Math.max(1, Math.round(last.tookMs / 60000))))
          .fontSize(14).fontColor($r('app.color.orca_secondary'))
        Text(tidyCounts(last)).fontSize(15).fontColor($r('app.color.orca_ink'))
        this.details(t('bot_tidy_learned', '学习'), last.learned)
        this.details(t('bot_tidy_replaced', '替换'), last.replaced)
        ForEach(last.filed, (item: BotTidyUpFiled) => {
          Text(formatUpkeep(t('bot_tidy_filed', '归入主题「%s」%d 条'), item.topic, item.count))
            .fontSize(15).fontColor($r('app.color.orca_secondary'))
        }, (_item: BotTidyUpFiled, index: number) => this.snapshot + '/' + index)
        if (last.undone) {
          Text(t('bot_tidy_undone', '这次整理已撤销。')).fontColor($r('app.color.orca_secondary'))
        } else if (tidyUndoId(this.view)) {
          Button({ type: ButtonType.Normal }) {
            Text(t('bot_tidy_revert', '撤销上次整理')).fontSize(15).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_danger'))
          }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
            .backgroundColor($r('app.color.orca_danger_surface'))
            .enabled(this.available() && !this.dirty()).opacity(this.available() && !this.dirty() ? 1 : 0.55)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .onClick(() => this.confirmUndo())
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
              Text(t('bot_tidy_paused', 'Bot 已暂停，请先恢复运行。')).fontColor($r('app.color.orca_secondary'))
            }
            Button({ type: ButtonType.Normal }) {
              Text(t('bot_tidy_now', '立即整理')).fontSize(16).fontWeight(FontWeight.Medium)
                .fontColor(this.canStart() ? $r('app.color.orca_on_create_action') : $r('app.color.orca_send_disabled_ink'))
            }.width('100%').constraintSize({ minHeight: 48 }).borderRadius(RADIUS.control)
              .backgroundColor(this.canStart() ? $r('app.color.orca_create_action') : $r('app.color.orca_send_disabled'))
              .enabled(this.canStart()).focusBox(actionFocus(true)).hoverEffect(HoverEffect.Highlight)
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => this.confirmStart())
          }
          if (this.view.last) {
            ForEach([this.view.last], (last: BotTidyUpLast) => {
              this.summary(last)
            }, (_last: BotTidyUpLast) => this.snapshot.toString())
          } else {
            Text(t('bot_tidy_empty', '暂无整理摘要。')).fontColor($r('app.color.orca_secondary'))
          }
        } else if (this.reading) {
          Text($r('app.string.loading')).fontColor($r('app.color.orca_secondary'))
        }
      }.width('100%').padding({ top: 8, bottom: 24 }).alignItems(HorizontalAlign.Start)
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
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

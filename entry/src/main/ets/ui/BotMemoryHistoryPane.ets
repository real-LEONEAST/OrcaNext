import { BotMemoryHistoryRow } from '../rpc/BotRpc';
import { actionFocus, DisclosureArrow } from './Chrome';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import {
  BotUpkeepScope, canUndoMemory, memoryAuthor, memoryCounts, MemoryDay, memoryDays, MemoryDiff, memoryDiff,
  undoResult, upkeepClock, upkeepError, upkeepStamp
} from './models/BotUpkeep';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';

const PAGE_SIZE = 40;

@Component
export struct BotMemoryHistoryPane {
  @Require scope?: BotUpkeepScope = undefined;
  @Prop botName: string = '';
  @Prop @Watch('load') revision: number = 0;
  @Prop locked: boolean = false;
  beginWrite: () => boolean = () => false;
  endWrite: (changed: boolean) => void = () => {};
  @State private rows: BotMemoryHistoryRow[] = [];
  @State private shown: number = PAGE_SIZE;
  @State private displayed: number = 0;
  @State private expanded: string = '';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private notice: string = '';
  private visible = false;
  private request = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.rows = [];
    this.expanded = '';
  }

  private current(request: number): boolean {
    return this.visible && this.scope!.current(request, this.request) && this.revision === this.scope!.revision;
  }

  private async load(): Promise<void> {
    if (!this.visible || !this.scope!.current()) return;
    const request = ++this.request;
    this.loading = true;
    this.problem = '';
    try {
      const result = await this.scope!.rpc.readBotMemoryHistory(this.scope!.botId);
      if (!this.current(request)) return;
      if (!Array.isArray(result?.rows) || result.rows.some(row => !row?.by?.kind || !Number.isFinite(row.at) ||
        typeof row.id !== 'string' || !row.id.trim() || !Array.isArray(row.change?.added) ||
        !Array.isArray(row.change?.removed) || row.change.added.some(delta => typeof delta?.line !== 'string') ||
        row.change.removed.some(delta => typeof delta?.line !== 'string'))) {
        this.problem = t('bot_mgmt_failed', '操作失败，请刷新后再试。');
        return;
      }
      this.rows = result.rows;
      this.displayed = request;
      if (!this.rows.some(row => row.id === this.expanded)) this.expanded = '';
    } catch (error) {
      if (this.current(request)) this.problem = upkeepError(error as Error);
    } finally {
      if (this.current(request)) this.loading = false;
    }
  }

  private canUndo(row: BotMemoryHistoryRow, request: number): boolean {
    return !this.locked && !this.loading && !this.problem && this.current(request) && canUndoMemory(row) &&
      this.expanded === row.id && this.rows.some(item => item.id === row.id && canUndoMemory(item));
  }

  private confirmUndo(row: BotMemoryHistoryRow): void {
    const request = this.request;
    if (!this.canUndo(row, request)) return;
    const id = row.id;
    this.getUIContext().showAlertDialog({
      title: t('bot_memory_history_revert', '撤销这次变更'),
      message: this.botName + ' · ' + upkeepStamp(row.at) + '\n' + memoryAuthor(row) + ' · ' + memoryCounts(row) +
        '\n\n' + t('bot_mgmt_restore', '仅尝试恢复主记忆文件中未被覆盖的部分。主题、归档和后续编辑不会回退。'),
      primaryButton: { value: localized($r('app.string.action_cancel')), defaultFocus: true, action: () => {} },
      secondaryButton: { value: t('bot_memory_history_revert', '撤销这次变更'), action: () => this.undo(id, request) }
    });
  }

  private async undo(id: string, request: number): Promise<void> {
    if (!this.visible || !this.scope!.current() || this.scope!.writing) return;
    const row = this.rows.find(item => item.id === id);
    if (!row || !this.canUndo(row, request) || !this.beginWrite()) {
      this.notice = t('bot_mgmt_reconfirm', '内容已变化，请核对后重新确认。');
      return;
    }
    const scope = this.scope!;
    this.notice = '';
    try {
      const result = await scope.rpc.undoBotMemory(scope.botId, id);
      if (this.current(request)) {
        this.notice = undoResult(result?.undone);
        this.expanded = '';
      }
    } catch (error) {
      if (this.current(request)) this.notice = upkeepError(error as Error);
    } finally {
      // A false result or lost response also invalidates the snapshot used for confirmation.
      this.endWrite(true);
    }
  }

  @Builder
  historyRow(row: BotMemoryHistoryRow) {
    Column({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 12 }) {
          Column({ space: 5 }) {
            Text(memoryAuthor(row) + ' · ' + upkeepClock(row.at)).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
            Text(memoryCounts(row)).fontSize(14).fontColor($r('app.color.orca_secondary'))
            if (row.chat) {
              Text(row.chat).fontSize(14).fontColor($r('app.color.orca_secondary')).wordBreak(WordBreak.BREAK_ALL)
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          DisclosureArrow({ expanded: this.expanded === row.id })
        }.width('100%')
      }.width('100%').constraintSize({ minHeight: 48 }).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .focusBox(actionFocus()).onClick(() => this.expanded = this.expanded === row.id ? '' : row.id)
      if (this.expanded === row.id) {
        ForEach(memoryDiff(row), (line: MemoryDiff) => {
          Text(line.text).fontSize(14).fontFamily('monospace').fontColor($r('app.color.orca_ink'))
            .wordBreak(WordBreak.BREAK_ALL).width('100%').padding(8)
            .backgroundColor(line.removed ? $r('app.color.orca_diff_remove') : $r('app.color.orca_diff_add'))
        }, (_line: MemoryDiff, index: number) => index.toString())
        if (row.undoable === false) {
          Text(t('bot_memory_history_private', '这次变更含敏感信息，无法撤销。')).fontSize(14).fontColor($r('app.color.orca_secondary'))
        } else if (canUndoMemory(row)) {
          Button(t('bot_memory_history_revert', '撤销这次变更')).width('100%').constraintSize({ minHeight: 48 })
            .fontColor($r('app.color.orca_danger')).backgroundColor($r('app.color.orca_danger_surface'))
            .enabled(!this.locked && !this.loading).onClick(() => this.confirmUndo(row))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14)
  }

  @Builder
  content() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.problem) {
          Text(this.problem).fontColor($r('app.color.orca_danger'))
        } else if (this.loading && !this.rows.length) {
          Text($r('app.string.loading')).fontColor($r('app.color.orca_secondary'))
        } else if (!this.rows.length) {
          Text(t('bot_memory_history_empty', '暂无记忆变更。')).fontColor($r('app.color.orca_secondary'))
        } else {
          ForEach(memoryDays(this.rows.slice(0, this.shown)), (day: MemoryDay) => {
            Text(day.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_secondary'))
            GroupedCard({ onSheet: true }) {
              ForEach(day.rows, (row: BotMemoryHistoryRow, index: number) => {
                if (index > 0) {
                  GroupedDivider()
                }
                this.historyRow(row)
              }, (_row: BotMemoryHistoryRow, index: number) => index.toString())
            }
          }, (_day: MemoryDay, index: number) => this.displayed + '/' + this.shown + '/' + index)
          if (this.rows.length > this.shown) {
            Button(t('bot_memory_history_more', '显示更多')).width('100%').constraintSize({ minHeight: 48 })
              .onClick(() => this.shown += PAGE_SIZE)
          }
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

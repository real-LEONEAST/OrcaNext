import type { OpenChatItem } from './BotItemChatCard';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { BotTurnEffect, BotTurnItem, canRouteBotItem } from './models/BotTurnEffects';
import { localized, localizedArgs } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { CHAT_META, CHAT_ROW, lineHeightFp } from './theme/Typography';

function effectLabel(effect: BotTurnEffect): string {
  const count = effect.items.length;
  switch (effect.kind) {
    case 'added':
      return localizedArgs(count === 1 ? $r('app.string.bot_turn_added_one') : $r('app.string.bot_turn_added'), count);
    case 'done':
      return localizedArgs(count === 1 ? $r('app.string.bot_turn_done_one') : $r('app.string.bot_turn_done'), count);
    default:
      return localizedArgs(count === 1 ? $r('app.string.bot_turn_updated_one') : $r('app.string.bot_turn_updated'), count);
  }
}

function statusLabel(status: string): string {
  switch (status) {
    case 'planned': return localized($r('app.string.bot_turn_planned'));
    case 'working': return localized($r('app.string.bot_turn_working'));
    case 'waiting': return localized($r('app.string.bot_turn_waiting'));
    case 'needs_you': return localized($r('app.string.bot_items_group_needs_you'));
    case 'done': return localized($r('app.string.session_state_done'));
    case 'canceled': return localized($r('app.string.bot_turn_canceled'));
    default: return status || localized($r('app.string.bot_turn_changes'));
  }
}

@Component
export struct BotTurnEffects {
  @Require @Prop effects: BotTurnEffect[] = [];
  @Prop canOpenItem: boolean = false;
  @Prop botChat: boolean = false;
  onOpenItem: OpenChatItem = () => {};
  @State private sheetOpen: boolean = false;
  private selected?: BotTurnItem;

  private label(): string {
    return this.effects.map(effectLabel).join(', ');
  }

  private items(): BotTurnItem[] {
    const items: BotTurnItem[] = [];
    this.effects.forEach(effect => items.push(...effect.items));
    return items;
  }

  private canOpen(item: BotTurnItem): boolean {
    return canRouteBotItem(this.canOpenItem, this.botChat, item.ownerBotId);
  }

  private selectItem(item: BotTurnItem): void {
    if (this.sheetOpen && this.canOpen(item)) {
      this.selected = item;
      this.sheetOpen = false;
    }
  }

  private sheetClosed(): void {
    const item = this.selected;
    this.selected = undefined;
    if (item && this.canOpen(item)) {
      this.onOpenItem(item.number, item.itemEventId, item.uid, item.ownerBotId, undefined);
    }
  }

  @Builder
  statusIcon(status: string) {
    if (status === 'done') {
      UiIcon({ glyph: $r('app.media.ui_check_circle'), iconSize: 18, tint: $r('app.color.orca_status_done') })
    } else if (status === 'needs_you') {
      Column().width(18).height(18).borderRadius(9).backgroundColor($r('app.color.orca_status_question'))
    } else {
      Stack() {
        Column().width(18).height(18).borderRadius(9).border({
          width: status === 'working' ? 2 : 1.5,
          color: status === 'working' ? $r('app.color.orca_status_working') : $r('app.color.orca_muted'),
          style: status === 'planned' ? BorderStyle.Dashed : BorderStyle.Solid
        })
        if (status === 'canceled') {
          Column().width(8).height(1.5).backgroundColor($r('app.color.orca_muted')).rotate({ angle: -45 })
        } else if (status === 'waiting') {
          Column().width(11).height(5.5).borderRadius({ bottomLeft: 6, bottomRight: 6 })
            .backgroundColor($r('app.color.orca_muted')).translate({ y: 2.75 })
        }
      }.width(18).height(18)
    }
  }

  @Builder
  changes() {
    List() {
      ForEach(this.items(), (item: BotTurnItem) => {
        ListItem() {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 12 }) {
              this.statusIcon(item.status)
              Column({ space: 2 }) {
                Text(item.title || localized($r('app.string.bot_items')))
                  .fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
                  .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_WORD).textAlign(TextAlign.Start)
                Text(statusLabel(item.status)).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                  .fontColor($r('app.color.orca_muted'))
              }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
              if (this.canOpen(item)) {
                UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_muted') })
              }
            }.width('100%')
          }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
            .borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).focusBox(actionFocus()).enabled(this.canOpen(item))
            .accessibilityText((item.title || localized($r('app.string.bot_items'))) + ', ' + statusLabel(item.status))
            .onClick(() => this.selectItem(item))
        }
      }, (item: BotTurnItem) => JSON.stringify(item))
    }.width('100%').height('100%').divider({ strokeWidth: 0.5, color: $r('app.color.orca_border_subtle'),
      startMargin: 46, endMargin: 16 })
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 2 }) {
        Text(this.label()).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
          .fontColor($r('app.color.orca_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1).constraintSize({ minWidth: 0 })
        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 14, tint: $r('app.color.orca_muted') })
      }.constraintSize({ maxWidth: '100%' })
    }.constraintSize({ maxWidth: '100%', minHeight: 44 }).padding({ left: 0, right: 0, top: 14, bottom: 14 })
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).accessibilityText(this.label())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => { this.sheetOpen = true; })
      .bindSheet($$this.sheetOpen, this.changes(), {
        title: { title: this.effects.length === 1 ? this.label() : localized($r('app.string.bot_turn_changes')) },
        preferType: SheetType.BOTTOM, height: SheetSize.MEDIUM, showClose: true,
        onDisappear: () => this.sheetClosed()
      })
  }
}

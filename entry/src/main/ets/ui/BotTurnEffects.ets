import type { OpenChatItem } from './BotItemChatCard';
import { actionFocus } from './Chrome';
import { botItemGlyph, botItemTint } from './BotItemIcon';
import { UiIcon } from './IconControls';
import { BotTurnEffect, BotTurnItem, canRouteBotItem } from './models/BotTurnEffects';
import { localized, localizedArgs } from './models/Localized';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { CHAT_META, CHAT_ROW, META, lineHeightFp } from './theme/Typography';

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
    const items = this.items();
    return items.length === 1 ? items[0].title || localized($r('app.string.bot_items')) :
      localizedArgs($r('app.string.bot_turn_updated'), items.length);
  }

  private action(): string {
    if (this.effects.length !== 1 || this.effects[0].items.length !== 1) return '';
    const item = this.effects[0].items[0];
    if (item.added) return localized($r('app.string.chat_compact_item_added'));
    if (item.event === 'commented') return localized($r('app.string.chat_compact_item_commented'));
    if (item.event === 'linked') return localized($r('app.string.mail_linked'));
    if (item.event === 'edited') return localized($r('app.string.mail_updated'));
    return statusLabel(item.status);
  }

  private sheetTitle(): string {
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

  private itemDetail(item: BotTurnItem): string {
    const lines = item.history?.slice() ?? [];
    if (item.status || !lines.length) lines.push(statusLabel(item.status));
    return lines.join('\n');
  }

  @Builder
  statusIcon(kind: string) {
    UiIcon({ glyph: botItemGlyph(kind), iconSize: 18, tint: botItemTint(kind) })
  }

  @Builder
  changes() {
    List() {
      ForEach(this.items(), (item: BotTurnItem) => {
        ListItem() {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 12 }) {
              this.statusIcon(item.event ?? item.status)
              Column({ space: 2 }) {
                Text(item.title || localized($r('app.string.bot_items')))
                  .fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
                  .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_WORD).textAlign(TextAlign.Start)
                Text(this.itemDetail(item)).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                  .fontColor($r('app.color.orca_muted'))
              }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
              if (this.canOpen(item)) {
                UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_muted') })
              }
            }.width('100%')
          }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
            .borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).focusBox(actionFocus()).enabled(this.canOpen(item))
            .accessibilityText((item.title || localized($r('app.string.bot_items'))) + ', ' + this.itemDetail(item))
            .onClick(() => this.selectItem(item))
        }
      }, (item: BotTurnItem) => JSON.stringify(item))
    }.width('100%').height('100%').divider({ strokeWidth: 0.5, color: $r('app.color.orca_border_subtle'),
      startMargin: 46, endMargin: 16 }).scrollBar(BarState.Off)
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 2 }) {
        Text(this.label()).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
          .fontColor($r('app.color.orca_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1).constraintSize({ minWidth: 0 })
        if (this.action()) {
          Text(' · ' + this.action()).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
            .fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
        }
        UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 12, tint: $r('app.color.orca_muted') })
      }.constraintSize({ maxWidth: '100%' })
    }.constraintSize({ maxWidth: '100%', minHeight: 30 }).padding(0)
      .borderRadius(RADIUS.tile)
      .backgroundColor(Color.Transparent).focusBox(actionFocus()).accessibilityText(this.label() + '，' + this.sheetTitle())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .onClick(() => { this.sheetOpen = true; })
      .bindSheet($$this.sheetOpen, this.changes(), {
        title: { title: (this.effects.length === 1 ? this.sheetTitle().trim() : '') || localized($r('app.string.bot_turn_changes')) },
        preferType: SheetType.BOTTOM, height: SheetSize.MEDIUM, showClose: true,
        onDisappear: () => this.sheetClosed()
      })
  }
}

import { i18n } from '@kit.LocalizationKit';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { localized } from './models/Localized';
import {
  BottomTabId,
  COMPACT_CUSTOM_SLOT_COUNT,
  DEFAULT_REORDERABLE_TABS,
  ReorderableTabId,
  isDefaultTabOrder,
  moveTabOrderItem,
  normalizeTabOrder
} from './models/TabOrder';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { META, ROW_SUBTITLE, ROW_TITLE, SECTION_HEADER, lineHeightFp } from './theme/Typography';

const ROW_HEIGHT = 52;
const SECTION_HEIGHT = 36;
const LAST_INDEX = DEFAULT_REORDERABLE_TABS.length - 1;

function rowTop(index: number): number {
  return index * ROW_HEIGHT + (index >= COMPACT_CUSTOM_SLOT_COUNT ? SECTION_HEIGHT : 0);
}

function tabTitle(id: BottomTabId): Resource {
  switch (id) {
    case 'feed': return $r('app.string.nav_activity');
    case 'bot': return $r('app.string.nav_bots');
    case 'agents': return $r('app.string.nav_sessions');
    case 'usage': return $r('app.string.nav_usage_full');
    case 'activity': return $r('app.string.nav_activity_feed');
    case 'automation': return $r('app.string.nav_automation');
    case 'tasks': return $r('app.string.nav_tasks');
    case 'artifacts': return $r('app.string.nav_artifacts');
    default: return $r('app.string.nav_more');
  }
}

function tabGlyph(id: BottomTabId): Resource {
  switch (id) {
    case 'feed': return $r('app.media.nav_feed');
    case 'bot': return $r('app.media.nav_bots');
    case 'agents': return $r('app.media.nav_agents');
    case 'usage': return $r('app.media.nav_usage');
    case 'activity': return $r('app.media.ui_bell');
    case 'automation': return $r('app.media.nav_automation');
    case 'tasks': return $r('app.media.ui_list_checks');
    case 'artifacts': return $r('app.media.ui_layers');
    default: return $r('app.media.ui_ellipsis');
  }
}

// The host owns scrolling and persistence. Keep the gesture node mounted until release.
@Component
export struct MoreTabReorderView {
  @Prop @Watch('cancelDrag') order: ReorderableTabId[] = normalizeTabOrder();
  @Prop @Watch('cancelDrag') editing: boolean = false;
  onChange: (order: ReorderableTabId[]) => void = () => {};
  onReset: () => void = () => {};
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @State private dragFrom: number = -1;
  @State private dragTo: number = -1;
  @State private dragOffset: number = 0;
  private english: boolean = i18n.System.getAppPreferredLanguage().startsWith('en');

  aboutToDisappear(): void {
    this.cancelDrag();
  }

  private cancelDrag(): void {
    this.dragFrom = -1;
    this.dragTo = -1;
    this.dragOffset = 0;
  }

  private move(from: number, to: number): void {
    if (this.editing && from !== to && from >= 0 && from <= LAST_INDEX && to >= 0 && to <= LAST_INDEX) {
      this.onChange(moveTabOrderItem(normalizeTabOrder(this.order), from, to));
    }
  }

  private trackDrag(index: number, offset: number): void {
    if (!this.editing || this.dragFrom !== index || !Number.isFinite(offset)) {
      return;
    }
    const top = Math.max(0, Math.min(rowTop(LAST_INDEX), rowTop(index) + offset));
    this.dragOffset = top - rowTop(index);
    // The "In More" header occupies space but is never a drop target.
    let target = 0;
    while (target < LAST_INDEX && top >= (rowTop(target) + rowTop(target + 1)) / 2) {
      target++;
    }
    this.dragTo = target;
  }

  private finishDrag(index: number, offset: number): void {
    if (this.dragFrom !== index) {
      return;
    }
    this.trackDrag(index, offset);
    const target = this.dragTo;
    this.cancelDrag();
    this.move(index, target);
  }

  private displacement(index: number): number {
    if (this.dragFrom < 0 || this.reducedEffects) {
      return 0;
    }
    if (index === this.dragFrom) {
      return this.dragOffset;
    }
    if (this.dragFrom < index && index <= this.dragTo) {
      return rowTop(index - 1) - rowTop(index);
    }
    if (this.dragTo <= index && index < this.dragFrom) {
      return rowTop(index + 1) - rowTop(index);
    }
    return 0;
  }

  @Builder
  label(id: BottomTabId) {
    UiIcon({ glyph: tabGlyph(id), iconSize: 20, tint: $r('app.color.orca_ink') })
    Text(tabTitle(id)).fontSize(ROW_TITLE.fontSize).lineHeight(lineHeightFp(ROW_TITLE))
      .fontColor($r('app.color.orca_ink')).layoutWeight(1)
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  @Builder
  lockedRow(id: BottomTabId, note: string) {
    Row({ space: 12 }) {
      this.label(id)
      Text(note).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
        .fontColor($r('app.color.orca_muted'))
      SymbolGlyph($r('sys.symbol.lock')).fontSize(15)
        .fontColor([$r('app.color.orca_muted')]).accessibilityLevel('no')
    }.width('100%').height(ROW_HEIGHT).padding({ left: 16, right: 16 })
      .accessibilityGroup(true).accessibilityText(localized(tabTitle(id)) + ' ' + note)
  }

  @Builder
  moveButton(id: ReorderableTabId, index: number, delta: number) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(delta < 0 ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
        .fontSize(15).fontColor([$r('app.color.orca_ink')]).accessibilityLevel('no')
    }
    .width(44).height(44).padding(0).borderRadius(RADIUS.tile)
    .backgroundColor(Color.Transparent)
    .enabled(this.dragFrom < 0 && index + delta >= 0 && index + delta <= LAST_INDEX)
    .opacity(index + delta < 0 || index + delta > LAST_INDEX ? DISABLED_OPACITY : 1)
    .accessibilityText(localized(delta < 0 ? $r('app.string.more_move_up') : $r('app.string.more_move_down')) +
      ' ' + localized(tabTitle(id)))
    .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .onClick(() => this.move(index, index + delta))
  }

  @Builder
  handle(index: number) {
    Column({ space: 2 }) {
      ForEach([0, 1, 2], (line: number) => {
        Row({ space: 2 }) {
          Row().width(3).height(3).borderRadius(2).backgroundColor($r('app.color.orca_muted'))
          Row().width(3).height(3).borderRadius(2).backgroundColor($r('app.color.orca_muted'))
        }
      }, (line: number) => line.toString())
    }
    .width(44).height(ROW_HEIGHT).justifyContent(FlexAlign.Center)
    .accessibilityLevel('no')
    .gesture(
      GestureGroup(GestureMode.Sequence,
        LongPressGesture({ duration: 350, repeat: false }),
        PanGesture({ direction: PanDirection.Vertical, distance: 2 })
          .onActionStart((event: GestureEvent) => {
            if (this.editing && this.dragFrom < 0) {
              this.dragFrom = index;
              this.trackDrag(index, event.offsetY);
            }
          })
          .onActionUpdate((event: GestureEvent) => this.trackDrag(index, event.offsetY))
          .onActionEnd((event: GestureEvent) => this.finishDrag(index, event.offsetY))
          .onActionCancel(() => this.cancelDrag())
      ).onCancel(() => this.cancelDrag())
    )
  }

  @Builder
  item(id: ReorderableTabId, index: number) {
    Stack({ alignContent: Alignment.Top }) {
      Row() {
        Row({ space: 12 }) {
          this.label(id)
        }.layoutWeight(1)
        if (this.editing) {
          this.moveButton(id, index, -1)
          this.moveButton(id, index, 1)
          this.handle(index)
        }
      }.width('100%').height(ROW_HEIGHT).padding({ left: 16, right: 4 })
      if (index !== COMPACT_CUSTOM_SLOT_COUNT) {
        GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
      }
    }.width('100%').height(ROW_HEIGHT)
      .borderRadius(RADIUS.control)
      .backgroundColor((this.reducedEffects ? this.dragTo : this.dragFrom) === index ?
        $r('app.color.orca_raised') : $r('app.color.orca_sheet_group'))
      .translate({ y: this.displacement(index) })
      .zIndex(this.dragFrom === index ? 1 : 0)
  }

  build() {
    Column({ space: 12 }) {
      if (this.editing) {
        Text(this.english ? 'Hold and drag a handle. The first 3 items appear in the tab bar.' :
          '长按右侧把手拖动排序，前 3 项显示在底部标签栏。')
          .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
          .fontColor($r('app.color.orca_secondary')).textAlign(TextAlign.Center)
      }
      GroupedCard({ onSheet: true }) {
        this.lockedRow('feed', localized($r('app.string.more_pinned_first')))
        ForEach(normalizeTabOrder(this.order), (id: ReorderableTabId, index: number) => {
          if (index === COMPACT_CUSTOM_SLOT_COUNT) {
            Text($r('app.string.more_in_more')).width('100%').height(SECTION_HEIGHT).padding({ left: 16 })
              .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
              .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
              .backgroundColor($r('app.color.orca_sheet_surface'))
          }
          this.item(id, index)
        }, (id: ReorderableTabId, index: number) => id + '/' + index)
        GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
        this.lockedRow('more', this.english ? 'Always last' : '始终在最后')
      }
      if (this.editing) {
        Button($r('app.string.more_reset_order'), { type: ButtonType.Normal })
          .height(44).fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_accent'))
          .backgroundColor(Color.Transparent).borderRadius(RADIUS.tile)
          .enabled(this.dragFrom < 0 && !isDefaultTabOrder(this.order))
          .opacity(isDefaultTabOrder(this.order) ? DISABLED_OPACITY : 1)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .onClick(() => this.onReset())
      }
    }.width('100%')
  }
}

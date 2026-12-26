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
import { UnreadDotBadge } from './primitives/StatusIndicator';
import { DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { META, ROW_SUBTITLE, ROW_TITLE, SECTION_HEADER, lineHeightFp } from './theme/Typography';

const ROW_HEIGHT = 52;
const SECTION_HEIGHT = 36;
const LAST_INDEX = DEFAULT_REORDERABLE_TABS.length - 1;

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
  @Prop @Watch('cancelDrag') rail: boolean = false;
  @Prop botBadge: number = 0;
  onOpen: (id: BottomTabId) => void = () => {};
  onDragging: (dragging: boolean) => void = () => {};
  onChange: (order: ReorderableTabId[]) => void = () => {};
  onReset: () => void = () => {};
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @State private dragFrom: number = -1;
  @State private dragTo: number = -1;
  @State private dragOffset: number = 0;
  private pressedHandle: number = -1;

  aboutToDisappear(): void {
    this.cancelDrag();
  }

  private cancelDrag(): void {
    this.pressedHandle = -1;
    if (this.dragFrom >= 0) {
      this.onDragging(false);
    }
    this.dragFrom = -1;
    this.dragTo = -1;
    this.dragOffset = 0;
  }

  private move(from: number, to: number): void {
    if (from !== to && from >= 0 && from <= LAST_INDEX && to >= 0 && to <= LAST_INDEX) {
      this.onChange(moveTabOrderItem(normalizeTabOrder(this.order), from, to));
    }
  }

  private rowTop(index: number): number {
    return index * ROW_HEIGHT + (!this.rail && index >= COMPACT_CUSTOM_SLOT_COUNT ? SECTION_HEIGHT : 0);
  }

  private mouseButton(index: number, event: MouseEvent): void {
    if (event.action === MouseAction.Press) {
      this.pressedHandle = event.button === MouseButton.Left ? index : -1;
    } else if (event.action === MouseAction.Release) {
      this.pressedHandle = -1;
    }
  }

  private judgeDrag(index: number, event: BaseGestureEvent): GestureJudgeResult {
    // ArkUI FingerInfo.id: button drag = 1001 (including touchpad click-drag),
    // wheel / two-finger scrolling = 0. Let Scroll handle the latter.
    if (event.source === SourceType.Mouse && this.pressedHandle !== index &&
      !event.fingerList.some(finger => finger?.id === 1001)) {
      return GestureJudgeResult.REJECT;
    }
    return GestureJudgeResult.CONTINUE;
  }

  private startDrag(index: number, offset: number): void {
    if (this.dragFrom < 0 && Number.isFinite(offset)) {
      this.dragFrom = index;
      this.onDragging(true);
      this.trackDrag(index, offset);
    }
  }

  private trackDrag(index: number, offset: number): void {
    if (this.dragFrom !== index || !Number.isFinite(offset)) {
      return;
    }
    const top = Math.max(0, Math.min(this.rowTop(LAST_INDEX), this.rowTop(index) + offset));
    this.dragOffset = top - this.rowTop(index);
    // The "In More" header occupies space but is never a drop target.
    let target = 0;
    while (target < LAST_INDEX && top >= (this.rowTop(target) + this.rowTop(target + 1)) / 2) {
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
      return this.rowTop(index - 1) - this.rowTop(index);
    }
    if (this.dragTo <= index && index < this.dragFrom) {
      return this.rowTop(index + 1) - this.rowTop(index);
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
  destination(id: BottomTabId) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        this.label(id)
        if (id === 'feed') {
          Text($r('app.string.more_pinned_first')).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
            .fontColor($r('app.color.orca_muted'))
          SymbolGlyph($r('sys.symbol.lock')).fontSize(15)
            .fontColor([$r('app.color.orca_muted')]).accessibilityLevel('no')
        } else if (id === 'bot' && this.botBadge > 0) {
          UnreadDotBadge({ count: this.botBadge, showCount: true, tone: 'danger' })
        }
      }.width('100%')
    }.layoutWeight(1).height(ROW_HEIGHT).padding({ left: 16, right: id === 'feed' ? 16 : 0 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .onClick(() => this.onOpen(id))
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
    .accessibilityLevel('no').hoverEffect(HoverEffect.Highlight)
    .hitTestBehavior(HitTestMode.Block)
    .onMouse((event: MouseEvent) => this.mouseButton(index, event))
    .priorityGesture(
      PanGesture({ direction: PanDirection.Vertical, distance: 1 })
        .onActionStart((event: GestureEvent) => this.startDrag(index, event.offsetY))
        .onActionUpdate((event: GestureEvent) => this.trackDrag(index, event.offsetY))
        .onActionEnd((event: GestureEvent) => this.finishDrag(index, event.offsetY))
        .onActionCancel(() => this.cancelDrag())
    )
    .onGestureJudgeBegin((_info: GestureInfo, event: BaseGestureEvent) => this.judgeDrag(index, event))
  }

  @Builder
  item(id: ReorderableTabId, index: number) {
    Stack({ alignContent: Alignment.Top }) {
      Row() {
        this.destination(id)
        this.moveButton(id, index, -1)
        this.moveButton(id, index, 1)
        this.handle(index)
      }.width('100%').height(ROW_HEIGHT).padding({ right: 4 })
      if (this.rail || index !== COMPACT_CUSTOM_SLOT_COUNT) {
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
      Text(this.rail ? $r('app.string.more_rail_hint') : $r('app.string.more_reorder_hint'))
        .fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
        .fontColor($r('app.color.orca_secondary')).textAlign(TextAlign.Center)
      GroupedCard({ onSheet: true }) {
        Row() {
          this.destination('feed')
        }.width('100%')
        ForEach(normalizeTabOrder(this.order), (id: ReorderableTabId, index: number) => {
          if (!this.rail && index === COMPACT_CUSTOM_SLOT_COUNT) {
            Text($r('app.string.more_in_more')).width('100%').height(SECTION_HEIGHT).padding({ left: 16 })
              .fontSize(SECTION_HEADER.fontSize).lineHeight(lineHeightFp(SECTION_HEADER))
              .fontWeight(SECTION_HEADER.fontWeight).fontColor($r('app.color.orca_secondary'))
              .backgroundColor($r('app.color.orca_sheet_surface'))
          }
          this.item(id, index)
        }, (id: ReorderableTabId, index: number) => id + '/' + index)
      }
      Button($r('app.string.more_reset_order'), { type: ButtonType.Normal })
        .height(44).fontSize(ROW_TITLE.fontSize).fontColor($r('app.color.orca_accent'))
        .backgroundColor(Color.Transparent).borderRadius(RADIUS.tile)
        .enabled(this.dragFrom < 0 && !isDefaultTabOrder(this.order))
        .opacity(isDefaultTabOrder(this.order) ? DISABLED_OPACITY : 1)
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .onClick(() => this.onReset())
    }.width('100%')
  }
}

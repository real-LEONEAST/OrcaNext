import { vibrator } from '@kit.SensorServiceKit';
import {
  ChatTurnAnchor,
  SCRUBBER_ARC_BOW_DEPTH,
  SCRUBBER_MAX_ARC_MARKS,
  ScrubberArcMark,
  ScrubberArcPoint,
  buildAnchoredArcMarks,
  scrubberAnchoredArcPoint,
  scrubberIndexForRatio,
  scrubberRatioForIndex,
  scrubberTickStep
} from './models/ChatTurnScrubber';
import { localized, localizedArgs } from './models/Localized';
import {
  PRESS_IN_MS,
  PRESS_OUT_MS,
  REDUCED_EFFECTS_STORAGE_KEY,
  motionAnimateParam
} from './theme/Motion';
import {
  resolveSurfaceMaterialForPreference,
  surfaceBlurOptions,
  surfaceBlurStyle,
  surfaceBorder,
  surfaceShadow
} from './theme/SurfaceMaterial';
import { RADIUS, SPACING } from './theme/Theme';
import { TABULAR_NUMS_FEATURE } from './theme/Typography';

const THUMB_TOUCH_SIZE = 44;
const THUMB_WIDTH = 32;
const THUMB_HEIGHT = 36;
const TICK_HIT_BOX = 24;
const TICK_MIN_WIDTH = 22;
const TICK_HEIGHT = 18;
const TICK_AVOID_RADIUS = 22;
const BUBBLE_EST_HEIGHT = 64;
const EDGE_MARGIN = 22;

@Component
export struct ChatTurnScrubber {
  @Prop anchors: ChatTurnAnchor[] = [];
  @Prop activeIndex: number = 0;
  @Prop topInset: number = 12;
  @Prop bottomInset: number = 80;
  onJump: (anchor: ChatTurnAnchor) => void = () => {};

  @State private containerHeight: number = 0;
  @State private dragging: boolean = false;
  @State private pressed: boolean = false;
  @State private dragStartIndex: number = 0;
  @State private dragIndex: number = 0;
  @State private dragOffsetY: number = 0;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;

  private dragMoved: boolean = false;
  private dragStep: number = 12;

  private trackHeight(): number {
    return Math.max(0, this.containerHeight - this.topInset - this.bottomInset);
  }

  private centerY(): number {
    return this.trackHeight() / 2;
  }

  private anchorHitTop(): number {
    return Math.round(Math.max(0, this.centerY() - THUMB_TOUCH_SIZE / 2));
  }

  private isExpanded(): boolean {
    return this.pressed || this.dragging;
  }

  private safeActiveIndex(): number {
    if (!this.anchors.length) {
      return 0;
    }
    return Math.max(0, Math.min(this.anchors.length - 1, this.activeIndex));
  }

  private anchorIdx(): number {
    return this.isExpanded() ? this.dragStartIndex : this.safeActiveIndex();
  }

  private mappedCount(): number {
    return Math.min(SCRUBBER_MAX_ARC_MARKS, this.anchors.length);
  }

  private mappedAnchorIndex(turnIndex: number): number {
    const total = this.anchors.length;
    const count = this.mappedCount();
    if (total <= 1 || count <= 1) {
      return 0;
    }
    if (total <= SCRUBBER_MAX_ARC_MARKS) {
      return Math.max(0, Math.min(count - 1, turnIndex));
    }
    return scrubberIndexForRatio(scrubberRatioForIndex(turnIndex, total), count);
  }

  private currentStep(): number {
    if (this.dragging && this.dragStep > 0) {
      return this.dragStep;
    }
    const upRoom = Math.max(24, this.centerY() - EDGE_MARGIN);
    const downRoom = Math.max(24, this.trackHeight() - this.centerY() - EDGE_MARGIN);
    const count = this.mappedCount();
    return scrubberTickStep(count, this.mappedAnchorIndex(this.anchorIdx()), upRoom, downRoom);
  }

  private currentIndex(): number {
    return this.isExpanded() ? this.dragIndex : this.safeActiveIndex();
  }

  private arcMarks(): ScrubberArcMark[] {
    if (!this.isExpanded() || this.anchors.length < 2) {
      return [];
    }
    return buildAnchoredArcMarks(
      this.anchors.length,
      this.dragStartIndex,
      this.currentStep(),
      SCRUBBER_ARC_BOW_DEPTH,
      SCRUBBER_MAX_ARC_MARKS
    );
  }

  private curveSpan(step: number): number {
    const count = this.mappedCount();
    const mappedStart = this.mappedAnchorIndex(this.dragStartIndex);
    return Math.max(
      Math.abs((0 - mappedStart) * step),
      Math.abs(((count - 1) - mappedStart) * step),
      56
    );
  }

  private activeArcPoint(): ScrubberArcPoint {
    if (!this.isExpanded()) {
      return { bowX: 0, dy: 0, angleDeg: 0 };
    }
    const step = this.currentStep();
    const count = this.mappedCount();
    const mappedStart = this.mappedAnchorIndex(this.dragStartIndex);
    const minDy = (0 - mappedStart) * step;
    const maxDy = (count - 1 - mappedStart) * step;
    const rawDy = this.dragging ?
      this.dragOffsetY :
      (this.mappedAnchorIndex(this.dragIndex) - mappedStart) * step;
    const dy = Math.max(minDy, Math.min(maxDy, rawDy));
    return scrubberAnchoredArcPoint(dy, this.curveSpan(step), SCRUBBER_ARC_BOW_DEPTH);
  }

  private thumbTranslateX(): number {
    return -Math.round(this.activeArcPoint().bowX);
  }

  private thumbTranslateY(): number {
    return Math.round(this.activeArcPoint().dy);
  }

  private bubbleTop(): number {
    const height = this.trackHeight();
    if (height <= BUBBLE_EST_HEIGHT) {
      return 0;
    }
    const desired = this.centerY() + this.activeArcPoint().dy - BUBBLE_EST_HEIGHT / 2;
    return Math.round(Math.max(0, Math.min(height - BUBBLE_EST_HEIGHT, desired)));
  }

  private bubbleRight(): number {
    const offset = Math.max(0, Math.round(this.activeArcPoint().bowX));
    return THUMB_TOUCH_SIZE + offset + SPACING.sm;
  }

  private markTop(mark: ScrubberArcMark): number {
    return Math.round(this.centerY() + mark.dy - TICK_HIT_BOX / 2);
  }

  private markRight(mark: ScrubberArcMark): number {
    return Math.round((THUMB_TOUCH_SIZE - TICK_HIT_BOX) / 2 + mark.bowX);
  }

  private isMarkHighlighted(mark: ScrubberArcMark): boolean {
    return mark.index === this.mappedAnchorIndex(this.currentIndex());
  }

  private isEndpointVisible(mark: ScrubberArcMark): boolean {
    if (this.anchors.length < 2) {
      return false;
    }
    const lastIdx = this.mappedCount() - 1;
    if (mark.index !== 0 && mark.index !== lastIdx) {
      return false;
    }
    return Math.abs(mark.dy - this.activeArcPoint().dy) >= TICK_AVOID_RADIUS;
  }

  private endpointLabel(mark: ScrubberArcMark): string {
    return mark.index === 0 ? '1' : this.anchors.length.toString();
  }

  private endpointTop(mark: ScrubberArcMark): number {
    const desired = this.centerY() + mark.dy - TICK_HEIGHT / 2;
    const maxTop = Math.max(0, this.trackHeight() - TICK_HEIGHT);
    return Math.round(Math.max(0, Math.min(maxTop, desired)));
  }

  private endpointRight(mark: ScrubberArcMark): number {
    return Math.round(THUMB_TOUCH_SIZE - 4 + mark.bowX);
  }

  private activeAnchor(): ChatTurnAnchor | undefined {
    if (!this.anchors.length) {
      return undefined;
    }
    const index = Math.max(0, Math.min(this.anchors.length - 1, this.currentIndex()));
    return this.anchors[index];
  }

  private triggerTickHaptic(): void {
    try {
      vibrator.startVibration(
        {
          type: 'preset',
          effectId: vibrator.HapticFeedback.EFFECT_SOFT,
          count: 1,
          intensity: 75
        },
        { usage: 'touch' }
      ).catch(() => {});
    } catch {
      // Ignore on devices or emulators without vibration support.
    }
  }

  private prepareDragState(): void {
    const index = this.safeActiveIndex();
    this.dragStartIndex = index;
    this.dragIndex = index;
    this.dragOffsetY = 0;
    this.dragMoved = false;
    const upRoom = Math.max(24, this.centerY() - EDGE_MARGIN);
    const downRoom = Math.max(24, this.trackHeight() - this.centerY() - EDGE_MARGIN);
    this.dragStep = scrubberTickStep(this.mappedCount(), this.mappedAnchorIndex(index), upRoom, downRoom);
  }

  private beginDrag(): void {
    if (!this.pressed && !this.dragging) {
      this.prepareDragState();
    }
    this.getUIContext().animateTo(motionAnimateParam(PRESS_IN_MS, this.reducedEffects), () => {
      this.dragging = true;
    });
  }

  private updateDrag(offsetY: number): void {
    const total = this.anchors.length;
    const count = this.mappedCount();
    const step = this.currentStep();
    if (total < 2 || count < 2 || step <= 0) {
      return;
    }
    this.dragOffsetY = offsetY;
    const mappedStart = this.mappedAnchorIndex(this.dragStartIndex);
    const deltaMarks = Math.round(offsetY / step);
    const nextMapped = Math.max(0, Math.min(count - 1, mappedStart + deltaMarks));
    const nextIndex = total <= SCRUBBER_MAX_ARC_MARKS ?
      nextMapped :
      scrubberIndexForRatio(nextMapped / (count - 1), total);
    if (nextIndex !== this.dragIndex) {
      this.dragIndex = nextIndex;
      this.dragMoved = true;
      this.triggerTickHaptic();
    }
  }

  private finishDrag(commit: boolean): void {
    const shouldJump = commit && (this.dragMoved || this.dragIndex !== this.dragStartIndex) && this.anchors.length > 0;
    const target = shouldJump ?
      this.anchors[Math.max(0, Math.min(this.anchors.length - 1, this.dragIndex))] : undefined;
    this.getUIContext().animateTo(motionAnimateParam(PRESS_OUT_MS, this.reducedEffects), () => {
      this.dragging = false;
      this.pressed = false;
      this.dragOffsetY = 0;
    });
    this.dragMoved = false;
    if (target) {
      this.onJump(target);
    }
  }

  private bubbleProgressText(): string {
    const anchor = this.activeAnchor();
    const current = anchor ? anchor.turnNumber : 1;
    return localizedArgs($r('app.string.chat_scrubber_turn_progress'), current, this.anchors.length);
  }

  private thumbLabel(): string {
    const anchor = this.activeAnchor();
    return (anchor ? anchor.turnNumber : 1).toString();
  }

  private thumbFontSize(): number {
    return this.anchors.length >= 100 ? 11 : 12;
  }

  private markColor(mark: ScrubberArcMark): ResourceColor {
    if (this.isMarkHighlighted(mark)) {
      return $r('app.color.orca_accent');
    }
    return this.theme === 'dark' ? 'rgba(255, 255, 255, 0.56)' : 'rgba(13, 13, 13, 0.44)';
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.isExpanded() && this.trackHeight() > 0) {
        // One compact curved tick per turn, radiating upward/downward from the current finger position.
        ForEach(
          this.arcMarks(),
          (mark: ScrubberArcMark) => {
            Row() {
              Row()
                .width(this.isMarkHighlighted(mark) ? 16 : 10)
                .height(this.isMarkHighlighted(mark) ? 3 : 2.5)
                .borderRadius(2)
                .backgroundColor(this.markColor(mark))
                .rotate({ angle: mark.angleDeg })
            }
            .width(TICK_HIT_BOX)
            .height(TICK_HIT_BOX)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .margin({ top: this.markTop(mark), right: this.markRight(mark) })
            .hitTestBehavior(HitTestMode.None)
            .accessibilityLevel('no')
          },
          (mark: ScrubberArcMark) => `${this.anchors.length}-${this.dragStartIndex}-${mark.index}`
        )

        // Subtle first/last turn badges when clear of the active thumb.
        ForEach(
          this.arcMarks(),
          (mark: ScrubberArcMark) => {
            if (this.isEndpointVisible(mark)) {
              Row() {
                Text(this.endpointLabel(mark))
                  .fontSize(10)
                  .fontWeight(FontWeight.Medium)
                  .fontFeature(TABULAR_NUMS_FEATURE)
                  .fontColor(this.theme === 'dark' ? 'rgba(255, 255, 255, 0.78)' : 'rgba(13, 13, 13, 0.72)')
                  .maxLines(1)
              }
              .constraintSize({ minWidth: TICK_MIN_WIDTH })
              .height(TICK_HEIGHT)
              .padding({ left: SPACING.xs, right: SPACING.xs })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
              .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions(0.85))
              .border(surfaceBorder('capsule', this.theme === 'dark'))
              .borderRadius(TICK_HEIGHT / 2)
              .margin({ top: this.endpointTop(mark), right: this.endpointRight(mark) })
              .hitTestBehavior(HitTestMode.None)
              .accessibilityLevel('no')
            }
          },
          (mark: ScrubberArcMark) => `ep-${this.anchors.length}-${this.dragStartIndex}-${mark.index}`
        )

        // Large floating preview bubble showing turn number and title.
        if (this.activeAnchor()) {
          Column({ space: SPACING.xxs }) {
            Text(this.bubbleProgressText())
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_accent'))
              .maxLines(1)
            Text(this.activeAnchor()!.title)
              .fontSize(14)
              .lineHeight('20fp')
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .constraintSize({ minWidth: 108, maxWidth: 224 })
          .padding({ left: SPACING.md, right: SPACING.md, top: SPACING.sm, bottom: SPACING.sm })
          .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
          .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions(1.0))
          .border(surfaceBorder('capsule', this.theme === 'dark'))
          .borderRadius(RADIUS.bubble)
          .shadow(surfaceShadow('capsule', this.theme === 'dark'))
          .margin({ top: this.bubbleTop(), right: this.bubbleRight() })
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no')
        }
      }

      // Visual orb stays under the finger on press and slides along the compact anchored arc.
      Stack({ alignContent: Alignment.Center }) {
        Column() {
          Text(this.thumbLabel())
            .fontSize(this.thumbFontSize())
            .fontWeight(this.isExpanded() ? FontWeight.Bold : FontWeight.Medium)
            .fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor(this.isExpanded() ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
            .maxLines(1)
        }
        .width(THUMB_WIDTH)
        .height(THUMB_HEIGHT)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
        .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions(this.isExpanded() ? 1.0 : 0.9))
        .border(this.isExpanded() ?
          { width: 1.5, color: $r('app.color.orca_accent') } :
          surfaceBorder('capsule', this.theme === 'dark'))
        .borderRadius(THUMB_WIDTH / 2)
        .shadow(surfaceShadow('capsule', this.theme === 'dark'))
        .opacity(this.isExpanded() ? 1.0 : 0.84)
        .scale({
          x: this.dragging ? 1.12 : this.pressed ? 1.06 : 1.0,
          y: this.dragging ? 1.12 : this.pressed ? 1.06 : 1.0
        })
        .translate({ x: this.thumbTranslateX(), y: this.thumbTranslateY() })
        .hitTestBehavior(HitTestMode.None)
      }
      .width(THUMB_TOUCH_SIZE)
      .height(THUMB_TOUCH_SIZE)
      .margin({ top: this.anchorHitTop() })
      .hitTestBehavior(HitTestMode.Block)
      .accessibilityText(localized($r('app.string.chat_scrubber_a11y')))
      .accessibilityDescription(this.bubbleProgressText())
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) {
          this.prepareDragState();
          this.getUIContext().animateTo(motionAnimateParam(PRESS_IN_MS, this.reducedEffects), () => {
            this.pressed = true;
          });
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          if (!this.dragging) {
            this.getUIContext().animateTo(motionAnimateParam(PRESS_OUT_MS, this.reducedEffects), () => {
              this.pressed = false;
            });
          }
        }
      })
      .priorityGesture(
        PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 1 })
          .onActionStart(() => {
            this.beginDrag();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.updateDrag(event.offsetY);
          })
          .onActionEnd(() => {
            this.finishDrag(true);
          })
          .onActionCancel(() => {
            this.finishDrag(false);
          })
      )
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topInset, bottom: this.bottomInset, right: 10 })
    .hitTestBehavior(HitTestMode.None)
    .onAreaChange((_, area) => {
      const nextHeight = parseFloat(area.height?.toString() ?? '');
      if (Number.isFinite(nextHeight) && nextHeight >= 0 && Math.abs(nextHeight - this.containerHeight) > 0.5) {
        this.containerHeight = nextHeight;
      }
    })
  }
}

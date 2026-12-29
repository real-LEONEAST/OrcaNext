import {
  REDUCED_EFFECTS_STORAGE_KEY,
  SPINNER_CYCLE_MS,
  shouldAnimateMotion
} from '../theme/Motion';
import { COUNT_BADGE, TABULAR_NUMS_FEATURE, lineHeightFp } from '../theme/Typography';
import {
  SemanticStatus,
  formatUnreadCount,
  ringStrokeWidth,
  statusColorName
} from './PrimitiveModels';

export { SemanticStatus, formatUnreadCount, ringStrokeWidth, statusColorName };

export type UnreadBadgeTone = 'accent' | 'danger' | 'question';

@Component
export struct WorkingSpinnerRing {
  @Prop ringSize: number = 14;
  @Prop strokeWidth: number = 0;
  @Prop @Watch('resumeStateChanged') paused: boolean = false;
  @Prop @Watch('syncAnimation') forceStatic: boolean = false;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) @Watch('syncAnimation') reducedEffects: boolean = false;
  @StorageProp('orcaIsForeground') @Watch('resumeStateChanged') foreground: boolean = true;
  @Prop label: string = '';

  @State private angle: number = 0;
  private mounted: boolean = false;
  private areaVisible: boolean = true;
  private running: boolean = false;
  private stateActive: boolean = false;
  private startCount: number = 0;
  private stopCount: number = 0;
  private startFailures: number = 0;

  aboutToAppear(): void {
    this.mounted = true;
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.stateActive = false;
    this.running = false;
    this.angle = 0;
  }

  private isStatic(): boolean {
    return !shouldAnimateMotion(this.reducedEffects || this.forceStatic,
      this.paused || this.foreground === false || this.areaVisible === false);
  }

  private resolvedStroke(): number {
    return this.strokeWidth > 0 ? this.strokeWidth : ringStrokeWidth(this.ringSize);
  }

  private resetAngle(): void {
    try {
      this.getUIContext().animateTo({ duration: 0 }, () => {
        this.angle = 0;
      });
    } catch {
      this.angle = 0;
    }
  }

  private stopAnimation(): void {
    const wasRunning = this.running;
    this.stateActive = false;
    this.running = false;
    if (wasRunning) {
      this.stopCount++;
    }
    this.resetAngle();
  }

  private resumeStateChanged(): void {
    if (!this.mounted) {
      return;
    }
    if (this.isStatic()) {
      this.stopAnimation();
      return;
    }
    // Returning from pause or background must clear any stale running latch so ArkUI restarts cleanly.
    this.running = false;
    this.syncAnimation();
  }

  private visibilityChanged(visible: boolean): void {
    this.areaVisible = visible;
    if (!visible) {
      if (this.mounted) {
        this.stopAnimation();
      } else {
        this.stateActive = false;
        this.running = false;
      }
      return;
    }
    this.running = false;
    this.syncAnimation();
  }

  private syncAnimation(): void {
    if (!this.mounted) {
      return;
    }
    if (this.isStatic()) {
      this.stopAnimation();
      return;
    }
    this.stateActive = true;
    if (this.running) {
      return;
    }
    this.running = true;
    // Commit a 0-degree snapshot before restarting from 360 so ArkUI never elides a 360->360 no-op.
    if (this.angle !== 0) {
      this.resetAngle();
    }
    try {
      this.getUIContext().animateTo({
        duration: SPINNER_CYCLE_MS,
        curve: Curve.Linear,
        iterations: -1
      }, () => {
        this.angle = 360;
      });
      this.startCount++;
    } catch {
      this.running = false;
      this.startFailures++;
      this.angle = 0;
    }
  }

  build() {
    Blank()
      .width(this.ringSize)
      .height(this.ringSize)
      .border({
        width: this.resolvedStroke(),
        color: this.isStatic()
          ? $r('app.color.orca_status_working')
          : {
              top: $r('app.color.orca_status_working'),
              right: $r('app.color.orca_status_working_track'),
              bottom: $r('app.color.orca_status_working_track'),
              left: $r('app.color.orca_status_working_track')
            }
      })
      .borderRadius(this.ringSize / 2)
      .rotate({ angle: this.isStatic() ? 0 : this.angle })
      .onAppear(() => this.syncAnimation())
      .onVisibleAreaChange([0], (visible: boolean) => {
        this.visibilityChanged(visible);
      })
      .accessibilityLevel(this.label ? 'auto' : 'no')
      .accessibilityText(this.label)
  }
}

@Component
export struct SemanticStatusDot {
  @Prop status: SemanticStatus = 'idle';
  @Prop dotSize: number = 8;
  @Prop animateWorking: boolean = false;
  @Prop label: string = '';

  private dotColor(): Resource {
    switch (this.status) {
      case 'working': return $r('app.color.orca_status_working');
      case 'done': return $r('app.color.orca_status_done');
      case 'question': return $r('app.color.orca_status_question');
      case 'failed': return $r('app.color.orca_status_failed');
      default: return $r('app.color.orca_weak');
    }
  }

  build() {
    if (this.status === 'working' && this.animateWorking) {
      WorkingSpinnerRing({ ringSize: Math.max(12, this.dotSize), label: this.label })
    } else {
      Blank()
        .width(this.dotSize)
        .height(this.dotSize)
        .borderRadius(this.dotSize / 2)
        .backgroundColor(this.dotColor())
        .accessibilityLevel(this.label ? 'auto' : 'no')
        .accessibilityText(this.label)
    }
  }
}

@Component
export struct UnreadDotBadge {
  @Prop count: number = 0;
  @Prop showCount: boolean = false;
  @Prop dotSize: number = 8;
  @Prop tone: UnreadBadgeTone = 'accent';
  @Prop label: string = '';

  private badgeFill(): Resource {
    switch (this.tone) {
      case 'danger': return $r('app.color.orca_badge_red');
      case 'question': return $r('app.color.orca_status_question');
      default: return $r('app.color.orca_brand_accent');
    }
  }

  build() {
    if (this.showCount && this.count > 0) {
      Text(formatUnreadCount(this.count))
        .fontSize(COUNT_BADGE.fontSize)
        .lineHeight(lineHeightFp(COUNT_BADGE))
        .fontWeight(COUNT_BADGE.fontWeight)
        .fontFeature(TABULAR_NUMS_FEATURE)
        .fontColor($r('app.color.orca_on_primary'))
        .textAlign(TextAlign.Center)
        .constraintSize({ minWidth: 18, minHeight: 18 })
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .borderRadius(9)
        .backgroundColor(this.badgeFill())
        .accessibilityLevel(this.label ? 'auto' : 'no')
        .accessibilityText(this.label || formatUnreadCount(this.count))
    } else {
      Blank()
        .width(this.dotSize)
        .height(this.dotSize)
        .borderRadius(this.dotSize / 2)
        .backgroundColor(this.badgeFill())
        .accessibilityLevel(this.label ? 'auto' : 'no')
        .accessibilityText(this.label)
    }
  }
}

@Component
export struct UnreadBellIcon {
  @Prop iconSize: number = 12;

  build() {
    Image($r('app.media.ui_bell'))
      .width(this.iconSize)
      .height(this.iconSize)
      .objectFit(ImageFit.Contain)
      .fillColor($r('app.color.orca_unread_bell'))
      .flexShrink(0)
      .accessibilityLevel('no')
  }
}

@Component
export struct UnreadItemDot {
  @Prop dotSize: number = 6;

  build() {
    Blank()
      .width(this.dotSize)
      .height(this.dotSize)
      .borderRadius(this.dotSize / 2)
      .backgroundColor($r('app.color.orca_ink'))
      .flexShrink(0)
      .accessibilityLevel('no')
  }
}

@Component
export struct MonitoringWaveIcon {
  @Prop iconSize: number = 15;
  @Prop label: string = '';

  build() {
    Image($r('app.media.ui_activity'))
      .width(this.iconSize)
      .height(this.iconSize)
      .objectFit(ImageFit.Contain)
      .fillColor($r('app.color.orca_status_working'))
      .flexShrink(0)
      .accessibilityLevel(this.label ? 'auto' : 'no')
      .accessibilityText(this.label)
  }
}

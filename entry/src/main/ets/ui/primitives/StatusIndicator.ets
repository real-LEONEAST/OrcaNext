import {
  REDUCED_EFFECTS_STORAGE_KEY,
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
struct WorkingDotGrid {
  @Prop gridSize: number = 14;
  @State private lit: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach([0, 1, 2, 3, 4, 5, 6, 7], (n: number) => {
        Row().width(this.gridSize * 0.2).height(this.gridSize * 0.2).borderRadius(this.gridSize)
          .backgroundColor($r('app.color.orca_status_working'))
          .position({ x: this.gridSize * (n < 4 ? 0.22 : 0.58), y: this.gridSize * (0.025 + (n < 4 ? n : 7 - n) * 0.25) })
          .opacity(this.lit ? 1 : 0.16)
          .animation({ duration: 420, delay: n * 105, iterations: -1, playMode: PlayMode.Alternate, curve: Curve.EaseInOut })
      })
    }.width(this.gridSize).height(this.gridSize).onAppear(() => this.lit = true)
  }
}

@Component
export struct WorkingSpinnerRing {
  @Prop ringSize: number = 14;
  @Prop dots: boolean = false;
  @Prop strokeWidth: number = 0;
  @Prop @Watch('resumeStateChanged') paused: boolean = false;
  @Prop forceStatic: boolean = false;
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) reducedEffects: boolean = false;
  @StorageProp('orcaIsForeground') @Watch('resumeStateChanged') foreground: boolean = true;
  @Prop label: string = '';
  @State private areaVisible: boolean = true;

  private resumeStateChanged(): void {
    // A retained tab can resume without a second area callback.
    if (this.foreground && !this.paused && !this.areaVisible) this.areaVisible = true;
  }

  private visibilityChanged(visible: boolean): void {
    if (this.areaVisible !== visible) this.areaVisible = visible;
  }

  private spinning(): boolean {
    return shouldAnimateMotion(this.reducedEffects || this.forceStatic,
      this.paused || !this.foreground || !this.areaVisible);
  }

  private resolvedStroke(): number {
    return this.strokeWidth > 0 ? this.strokeWidth : ringStrokeWidth(this.ringSize);
  }

  build() {
    Stack() {
      if (this.dots && this.spinning()) {
        WorkingDotGrid({ gridSize: this.ringSize })
      } else if (this.dots) {
        Row().width(this.ringSize * 0.6).height(this.ringSize * 0.6).borderRadius(this.ringSize)
          .backgroundColor($r('app.color.orca_status_working'))
      } else {
        // A stable track stays visible through native animation start, pause and resume.
        Row().width(this.ringSize).height(this.ringSize)
          .border({ width: this.resolvedStroke(), color: $r('app.color.orca_status_working') })
          .borderRadius(this.ringSize / 2)
          .opacity(this.spinning() ? 0.42 : 1)
        if (this.spinning()) {
          Progress({ value: 0, type: ProgressType.Ring })
            .width(this.ringSize).height(this.ringSize)
            .backgroundColor(Color.Transparent).color($r('app.color.orca_status_working'))
            .style({ strokeWidth: this.resolvedStroke(), status: ProgressStatus.LOADING, shadow: false })
            .accessibilityLevel('no')
        }
      }
    }.width(this.ringSize).height(this.ringSize).flexShrink(0)
      .onVisibleAreaChange([0], (visible: boolean) => this.visibilityChanged(visible))
      .accessibilityGroup(true)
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

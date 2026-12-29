import { image } from '@kit.ImageKit';
import { ChatImageThumbnail } from './ChatMediaSheet';
import { actionFocus } from './Chrome';
import { ChatImageReads } from './models/ChatImageReads';
import type { ChatMediaRef } from './models/ChatMarkdown';
import { localized, localizedArgs } from './models/Localized';
import { DISCLOSURE_MS, motionAnimateParam, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { RADIUS } from './theme/Theme';

// Positions refer to occurrences, not paths. A duplicate attachment is still a separate card.
@Component
export struct PhotoDeck {
  @Prop photos: ChatMediaRef[] = [];
  @Prop @Watch('resetDeck') owner: string = '';
  @Prop hostId: string = '';
  @Prop sessionId: string = '';
  @Prop worktreeId: string = '';
  @Prop connectionEpoch: number = 0;
  @Prop online: boolean = false;
  @Prop canOpenMedia: boolean = false;
  imageReads?: ChatImageReads<image.PixelMap>;
  open: (index: number, media: ChatMediaRef) => void = () => {};
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reduced: boolean = false;
  @State private front: number = 0;
  @State private expanded: boolean = false;
  @State private drag: number = 0;
  private swiping = false;

  private resetDeck(): void {
    this.front = 0;
    this.expanded = false;
    this.drag = 0;
    this.swiping = false;
  }

  private offsetIndex(delta: number): number {
    const count = this.photos.length;
    return count ? (this.front + count + delta) % count : 0;
  }

  private layers(): number[] {
    const indices = [this.offsetIndex(0), this.offsetIndex(1)];
    if (this.photos.length > 2) indices.push(this.offsetIndex(-1));
    return indices;
  }

  private depth(index: number): number {
    if (index === this.offsetIndex(0)) return 0;
    return index === this.offsetIndex(this.drag > 0 ? -1 : 1) ? 1 : 2;
  }

  private scaleFor(index: number): number {
    return 1 - this.depth(index) * 0.035 - (this.depth(index) ? 0 : Math.abs(this.drag) / 1800);
  }

  private toggle(): void {
    this.swiping = false;
    this.drag = 0;
    this.expanded = !this.expanded;
  }

  private select(index: number): void {
    const media = this.photos[index];
    if (!this.swiping && media?.source && this.online && this.canOpenMedia) this.open(index, media);
  }

  private judge(info: GestureInfo, event: BaseGestureEvent): GestureJudgeResult {
    if (info.tag !== 'deck') return GestureJudgeResult.CONTINUE;
    const pan = event as PanGestureEvent;
    return Math.abs(pan.offsetX) > Math.abs(pan.offsetY) * 1.25 ?
      GestureJudgeResult.CONTINUE : GestureJudgeResult.REJECT;
  }

  private move(event: GestureEvent): void {
    if (this.swiping && !this.reduced) this.drag = Math.max(-80, Math.min(80, event.offsetX));
  }

  private settle(event?: GestureEvent): void {
    if (!this.swiping) return;
    this.swiping = false;
    const change = event && Math.abs(event.offsetX) >= 32 && Math.abs(event.offsetX) > Math.abs(event.offsetY) * 1.25 ?
      (event.offsetX < 0 ? 1 : -1) : 0;
    this.getUIContext().animateTo(motionAnimateParam(DISCLOSURE_MS, this.reduced), () => {
      this.front = this.offsetIndex(change);
      this.drag = 0;
    });
  }

  @Builder
  private photo(index: number, card: boolean, stacked: boolean) {
    ChatImageThumbnail({ media: this.photos[index], imageReads: this.imageReads,
      hostId: this.hostId, sessionId: this.sessionId, worktreeId: this.worktreeId,
      connectionEpoch: this.connectionEpoch, online: this.online, showName: false, userPhoto: true,
      card: card, behind: stacked && index !== this.offsetIndex(0),
      canOpenMedia: this.canOpenMedia, onMedia: () => this.select(index) })
  }

  @Builder
  private stack() {
    Stack() {
      ForEach(this.layers(), (index: number) => {
        Column() {
          this.photo(index, true, true)
        }.width('100%').borderRadius(RADIUS.control).clip(true)
          .shadow(ShadowStyle.OUTER_DEFAULT_SM)
          .scale({ x: this.scaleFor(index), y: this.scaleFor(index) })
          .rotate({ angle: this.depth(index) ? this.depth(index) * 4 : this.drag / 14 })
          .translate({ x: this.depth(index) ? this.depth(index) * 9 : this.drag, y: -this.depth(index) * 7 })
          .zIndex(3 - this.depth(index)).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
      }, (index: number) => JSON.stringify([this.owner, index, this.photos[index]?.source]))
    }.layoutWeight(1).constraintSize({ maxWidth: 184 }).margin({ right: 26, top: 24, bottom: 8 })
      .accessibilityGroup(true)
      .accessibilityText(localized($r('app.string.agent22_media_image')) + ' ' +
        (this.offsetIndex(0) + 1) + ' / ' + this.photos.length)
      .gesture(GestureGroup(GestureMode.Exclusive,
        PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 12 }).tag('deck')
          .onActionStart((event: GestureEvent) => {
            this.swiping = true;
            this.move(event);
          })
          .onActionUpdate((event: GestureEvent) => this.move(event))
          .onActionEnd((event: GestureEvent) => this.settle(event))
          .onActionCancel(() => this.settle()),
        TapGesture().onAction(() => this.select(this.offsetIndex(0)))
      ))
      .onGestureJudgeBegin((info: GestureInfo, event: BaseGestureEvent) => this.judge(info, event))
  }

  @Builder
  private disclosure() {
    Button(this.expanded ? localized($r('app.string.photo_collapse')) :
      localizedArgs($r('app.string.photo_expand'), this.photos.length), { type: ButtonType.Capsule })
      .fontSize(13).fontColor($r('app.color.orca_secondary')).backgroundColor($r('app.color.orca_raised'))
      .height(36).padding({ left: 12, right: 12 }).focusBox(actionFocus()).onClick(() => this.toggle())
  }

  build() {
    if (this.photos.length === 1) {
      this.photo(0, false, false)
    } else if (this.expanded) {
      Column({ space: 6 }) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.photos, (media: ChatMediaRef, index: number) => {
            Column() {
              this.photo(index, true, false)
            }.width('49%').margin({ bottom: 6 })
          }, (media: ChatMediaRef, index: number) => JSON.stringify([this.owner, index, media.source]))
        }.width('100%')
        this.disclosure()
      }.width('100%').constraintSize({ maxWidth: 396 }).alignItems(HorizontalAlign.End)
    } else if (this.photos.length > 1) {
      Row({ space: 6 }) {
        this.stack()
        Column({ space: 8 }) {
          this.disclosure()
          Text((this.offsetIndex(0) + 1) + ' / ' + this.photos.length).fontSize(12)
            .fontColor($r('app.color.orca_secondary'))
        }
      }.width('100%').constraintSize({ maxWidth: 306 }).justifyContent(FlexAlign.End)
    }
  }
}

import { deviceInfo } from '@kit.BasicServicesKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import { BotAvatar } from './BotAvatar';
import { actionFocus } from './Chrome';
import { StripFace, StripItem, stripCellWidth, stripFadeStops, stripPlaceholders } from './models/HomeBotStrip';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { localized, localizedArgs } from './models/Localized';
import { MonitoringWaveIcon, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { RADIUS } from './theme/Theme';

@Component
struct StripButton {
  @ObjectLink item: DataRow<StripItem>;
  @Prop cellWidth: number = 0;
  @Prop @Watch('resumeStrip') paused: boolean = false;
  service?: OrcaClientService;
  onOpen: (key: string) => void = () => {};
  @State private visible: boolean = false;

  private resumeStrip(): void {
    if (!this.paused && !this.visible) this.visible = true;
  }

  private avatarScale(): number {
    return Math.min(1, Math.max(0, this.cellWidth - 4) / 64);
  }

  private statusLabel(): string {
    switch (this.item.value.status) {
      case 'needs-you': return localized($r('app.string.bot_items_group_needs_you'));
      case 'working': return localized($r('app.string.agent_status_working'));
      case 'monitoring': return localized($r('app.string.agent_status_monitoring'));
      case 'paused': return localized($r('app.string.queue_paused'));
      case 'offline': return localized($r('app.string.pres_not_connected'));
      case 'unread': return localized($r('app.string.unread'));
      default: return '';
    }
  }

  private showUnreadDot(): boolean {
    const item = this.item.value;
    return item.status === 'unread' || (item.status === 'working' && item.hasUnread === true);
  }

  private label(): string {
    const item = this.item.value;
    const status = this.statusLabel();
    const extraUnread = item.status === 'working' && item.hasUnread === true ?
      ' · ' + localized($r('app.string.unread')) : '';
    const workers = (item.workerCount ?? 0) > 0 ?
      ' · ' + localizedArgs($r('app.string.bot_workers_running'), item.workerCount!) : '';
    return item.name + (item.source ? ' · ' + item.source : '') + (status ? ' · ' + status : '') +
      extraUnread + workers;
  }

  private highlighted(): boolean {
    return this.item.value.status === 'needs-you' || this.showUnreadDot();
  }

  private dimmed(): boolean {
    return this.item.value.status === 'paused' || this.item.value.status === 'offline';
  }

  @Builder
  private groupFace(face: StripFace) {
    // Paint the outline outside the specified circle so it never shrinks a member's image.
    Stack() {
      if (face.bot) {
        BotAvatar({ bot: face.bot, hostId: this.item.value.hostId, avatarSize: face.size,
          circular: true, service: this.service })
      } else {
        Text('+' + face.extra)
          .fontSize(15).fontWeight(500).maxLines(1)
          .fontColor($r('app.color.orca_secondary')).textAlign(TextAlign.Center)
          .width(face.size).height(face.size).borderRadius(face.size / 2)
          .backgroundColor($r('app.color.orca_raised'))
      }
    }
    .width(face.size + 2 * face.outline).height(face.size + 2 * face.outline)
    .borderRadius(face.size / 2 + face.outline)
    .backgroundColor($r('app.color.orca_grouped'))
    .position({ x: face.x - face.outline, y: face.y - face.outline })
  }

  @Builder
  private moon() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row().width(11).height(11).borderRadius(5.5).backgroundColor($r('app.color.orca_on_primary'))
      Row().width(10).height(10).borderRadius(5).backgroundColor($r('app.color.orca_muted'))
        .offset({ x: 4, y: -2 })
    }.width(11).height(11).borderRadius(5.5).clip(true)
  }

  @Builder
  private badge() {
    if (this.showUnreadDot()) {
      Row().width(16).height(16)
        .backgroundColor($r('app.color.orca_status_done'))
        .border({ width: 2.5, color: $r('app.color.orca_grouped') })
        .borderRadius(8)
        .position({ x: 44, y: 44 })
    } else if (this.item.value.status === 'monitoring') {
      Stack({ alignContent: Alignment.Center }) {
        MonitoringWaveIcon({ iconSize: 12 })
      }
      .width(20).height(20)
      .backgroundColor($r('app.color.orca_panel'))
      .border({ width: 2, color: $r('app.color.orca_grouped') })
      .borderRadius(10)
      .position({ x: 42, y: 42 })
    } else if (this.item.value.status === 'needs-you' || this.dimmed()) {
      Stack() {
        if (this.item.value.status === 'needs-you') {
          Text('?').fontSize(11).lineHeight('13fp').fontWeight(800)
            .fontColor($r('app.color.orca_on_primary'))
        } else {
          this.moon()
        }
      }
      .width(20).height(20)
      .backgroundColor(this.dimmed() ? $r('app.color.orca_muted') : $r('app.color.orca_status_question'))
      .border({ width: 2.5, color: $r('app.color.orca_grouped') })
      .borderRadius(10)
      .position({ x: 42, y: 42 })
    }
  }

  @Builder
  private avatar() {
    Stack({ alignContent: Alignment.Center }) {
      Stack() {
        if (this.item.value.row) {
          BotAvatar({ bot: this.item.value.row.bot, hostId: this.item.value.hostId,
            avatarSize: 54, circular: true, service: this.service })
        } else {
          ForEach(this.item.value.faces, (face: StripFace) => {
            this.groupFace(face)
          })
        }
      }.width(54).height(54).opacity(this.dimmed() ? 0.45 : 1)
      if (this.item.value.status === 'needs-you') {
        Row().width(64).height(64)
          .border({ width: 2.5, color: $r('app.color.orca_status_question') })
          .borderRadius(32)
      } else if (this.item.value.status === 'working') {
        WorkingSpinnerRing({ ringSize: 64, strokeWidth: 2.5, paused: !this.visible || this.paused })
      }
      this.badge()
    }.width(64).height(64)
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Column() {
        Stack() {
          this.avatar()
        }.width(64).height(64).hitTestBehavior(HitTestMode.None).scale({ x: this.avatarScale(), y: this.avatarScale() })
        Text(this.item.value.name)
          .width('100%').margin({ top: 5 }).textAlign(TextAlign.Center)
          .fontSize(12).lineHeight('16fp').fontWeight(this.highlighted() ? 600 : 400)
          .fontColor(this.highlighted() ? $r('app.color.orca_ink') : $r('app.color.orca_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.item.value.source) {
          Text(this.item.value.source)
            .width('100%').textAlign(TextAlign.Center)
            .fontSize(11).lineHeight('14fp').fontColor($r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER)
        }
      }.width('100%')
    }
    .width(this.cellWidth).padding({ left: 4, right: 4 }).borderRadius(RADIUS.surface)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.label())
    .focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
    .onVisibleAreaChange([0], (visible: boolean) => {
      if (this.visible !== visible) {
        this.visible = visible;
      }
    })
    .onClick(() => this.onOpen(this.item.key))
  }
}

@Component
export struct HomeBotStrip {
  onBotVisibility?: (hostId: string, botId: string, visible: boolean) => void;
  @Prop @Watch('reload') items: StripItem[] = [];
  @Prop @Watch('stopDelay') loaded: boolean = false;
  @Prop paused: boolean = false;
  service?: OrcaClientService;
  onOpen: (key: string) => void = () => {};
  private readonly rows = new KeyedDataSource<StripItem>(item => item.key);
  private delay: number = -1;
  private readonly scroller: Scroller = new Scroller();
  @State private viewport: number = 320;
  @State private scrollOffset: number = 0;
  private pressX?: number;
  private pressOffset: number = 0;
  private dragging: boolean = false;
  private suppressUntil: number = 0;
  @State private showSkeleton: boolean = false;
  @State private withSource: boolean = false;
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';

  aboutToAppear(): void {
    this.reload();
    if (!this.loaded) {
      this.delay = setTimeout(() => {
        this.showSkeleton = true;
        this.delay = -1;
      }, 150);
    }
  }

  aboutToDisappear(): void {
    this.stopDelay();
  }

  private stopDelay(): void {
    if (this.delay !== -1) {
      clearTimeout(this.delay);
      this.delay = -1;
    }
  }

  private reload(): void {
    this.rows.replace(this.items);
    this.withSource = this.items.some(item => !!item.source);
  }

  private cellWidth(): number {
    return stripCellWidth(this.viewport, this.items.length, this.loaded);
  }

  private fade(): number[] {
    return stripFadeStops(this.viewport, this.items.length, this.scrollOffset);
  }

  private mouse(event: MouseEvent): void {
    if (event.action === MouseAction.Press && event.button === MouseButton.Left) {
      this.pressX = event.windowX;
      this.pressOffset = this.scroller.currentOffset().xOffset;
      this.suppressUntil = 0;
      this.dragging = false;
    } else if (this.pressX !== undefined && event.action === MouseAction.Move && this.items.length > 4) {
      if (deviceInfo.sdkApiVersion >= 15) {
        const pressed = event.pressedButtons;
        if (pressed && !pressed.includes(MouseButton.Left)) {
          this.pressX = undefined;
          this.dragging = false;
          return;
        }
      }
      const distance = this.pressX - event.windowX;
      if (this.dragging || Math.abs(distance) >= 4) {
        this.dragging = true;
        const max = (this.items.length - 4) * this.cellWidth();
        this.scroller.scrollTo({ xOffset: Math.max(0, Math.min(max, this.pressOffset + distance)), yOffset: 0 });
      }
    } else if (event.action === MouseAction.Release) {
      this.pressX = undefined;
      if (this.dragging && this.cellWidth() > 0) {
        this.suppressUntil = Date.now() + 250;
        const slot = Math.round(this.scroller.currentOffset().xOffset / this.cellWidth());
        this.scroller.scrollTo({ xOffset: slot * this.cellWidth(), yOffset: 0, animation: true });
      }
      this.dragging = false;
    }
  }

  private open(key: string): void {
    if (!this.dragging && Date.now() >= this.suppressUntil) this.onOpen(key);
  }

  @Builder
  private skeleton() {
    Column({ space: 8 }) {
      Row().width(54).height(54).borderRadius(27).backgroundColor($r('app.color.orca_skeleton'))
      Row().width(40).height(10).borderRadius(5).backgroundColor($r('app.color.orca_skeleton'))
    }.width(this.cellWidth()).padding({ top: 5 })
      .opacity(this.showSkeleton ? 1 : 0)
      .accessibilityLevel('no-hide-descendants')
  }

  build() {
    Stack() {
      List({ scroller: this.scroller }) {
        LazyForEach(this.rows, (row: DataRow<StripItem>) => {
          ListItem() {
            StripButton({ item: row, cellWidth: this.cellWidth(), paused: this.paused, service: this.service,
              onOpen: (key: string) => this.open(key) })
          }.width(this.cellWidth())
          .onVisibleAreaChange([0], (visible: boolean) => {
            const bot = row.value.row;
            if (bot) this.onBotVisibility?.(bot.hostId, bot.bot.id, visible);
          })
          .onDisAppear(() => {
            const bot = row.value.row;
            if (bot) this.onBotVisibility?.(bot.hostId, bot.bot.id, false);
          })
        }, (row: DataRow<StripItem>) => row.key)
        ForEach([0, 1, 2, 3].slice(0, stripPlaceholders(this.loaded, this.items.length)), (index: number) => {
          ListItem() {
            this.skeleton()
          }.width(this.cellWidth())
        }, (index: number) => 'skeleton-' + index)
      }
      .listDirection(Axis.Horizontal).scrollBar(BarState.Off)
      .scrollSnapAlign(ScrollSnapAlign.START).edgeEffect(EdgeEffect.None)
      .alignListItem(ListItemAlign.Start).cachedCount(8)
      .width('100%').height('100%')
      .onMouse((event: MouseEvent) => this.mouse(event))
      .onDidScroll(() => { this.scrollOffset = this.scroller.currentOffset().xOffset; })
      if (this.items.length > 4) {
        // Mask the list's alpha without painting a theme-dependent background.
        Row().width('100%').height('100%')
          .linearGradient({ direction: GradientDirection.Right, colors: [
            [this.fade()[0] > 0 ? Color.Transparent : Color.White, 0], [Color.White, this.fade()[0]],
            [Color.White, this.fade()[1]], [this.fade()[1] < 1 ? Color.Transparent : Color.White, 1]
          ] })
          .blendMode(BlendMode.DST_IN, BlendApplyType.OFFSCREEN)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%').height(this.withSource ? 'calc(69vp + 30fp)' : 'calc(69vp + 16fp)')
    .onAreaChange((_, area) => {
      const width = Number(area.width);
      if (width > 0 && width !== this.viewport) {
        const first = Math.round(this.scrollOffset / this.cellWidth());
        this.viewport = width;
        if (this.items.length > 4 && this.scrollOffset > 0) {
          this.scroller.scrollToIndex(Math.min(first, this.items.length - 4), false, ScrollAlign.START);
        }
      }
    })
    .blendMode(this.items.length > 4 ? BlendMode.SRC_OVER : BlendMode.NONE,
      this.items.length > 4 ? BlendApplyType.OFFSCREEN : BlendApplyType.FAST)
    .margin({ top: 8, bottom: 16 })
  }
}

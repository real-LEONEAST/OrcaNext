import type { OrcaClientService } from '../app/OrcaClientService';
import { BotAvatar } from './BotAvatar';
import { actionFocus } from './Chrome';
import { StripFace, StripItem, stripPlaceholders } from './models/HomeBotStrip';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { localized } from './models/Localized';
import { WorkingSpinnerRing } from './primitives/StatusIndicator';
import { RADIUS, SCREEN_INSET } from './theme/Theme';

@Component
struct StripButton {
  @ObjectLink item: DataRow<StripItem>;
  service?: OrcaClientService;
  onOpen: (key: string) => void = () => {};
  @State private visible: boolean = false;

  private statusLabel(): string {
    switch (this.item.value.status) {
      case 'needs-you': return localized($r('app.string.bot_items_group_needs_you'));
      case 'working': return localized($r('app.string.agent_status_working'));
      case 'paused': return localized($r('app.string.queue_paused'));
      case 'offline': return localized($r('app.string.pres_not_connected'));
      case 'unread': return localized($r('app.string.unread'));
      default: return '';
    }
  }

  private label(): string {
    const item = this.item.value;
    const status = this.statusLabel();
    return item.name + (item.source ? ' · ' + item.source : '') + (status ? ' · ' + status : '');
  }

  private highlighted(): boolean {
    return this.item.value.status === 'needs-you' || this.item.value.status === 'unread';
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
    if (this.item.value.status === 'unread') {
      Row().width(16).height(16)
        .backgroundColor($r('app.color.orca_status_done'))
        .border({ width: 2.5, color: $r('app.color.orca_grouped') })
        .borderRadius(8)
        .position({ x: 44, y: 44 })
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
        WorkingSpinnerRing({ ringSize: 64, strokeWidth: 2.5, paused: !this.visible })
      }
      this.badge()
    }.width(64).height(64)
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Column() {
        this.avatar()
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
    .width(68).padding(0).borderRadius(RADIUS.surface).backgroundColor(Color.Transparent)
    .accessibilityText(this.label())
    .focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(0.6) }, normal: { .opacity(1) } })
    .onVisibleAreaChange([0], (visible: boolean) => this.visible = visible)
    .onClick(() => this.onOpen(this.item.key))
  }
}

@Component
export struct HomeBotStrip {
  @Prop @Watch('reload') items: StripItem[] = [];
  @Prop @Watch('stopDelay') loaded: boolean = false;
  service?: OrcaClientService;
  onOpen: (key: string) => void = () => {};
  private readonly rows = new KeyedDataSource<StripItem>(item => item.key);
  private delay: number = -1;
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

  @Builder
  private skeleton() {
    Column({ space: 8 }) {
      Row().width(54).height(54).borderRadius(27).backgroundColor('#787880')
      Row().width(40).height(10).borderRadius(5).backgroundColor('#787880')
    }.width(68).padding({ top: 5 })
      .opacity(this.showSkeleton ? (this.theme === 'dark' ? 0.36 : 0.16) : 0)
      .accessibilityLevel('no-hide-descendants')
  }

  build() {
    List({ space: 12 }) {
      LazyForEach(this.rows, (row: DataRow<StripItem>) => {
        ListItem() {
          StripButton({ item: row, service: this.service, onOpen: this.onOpen })
        }
      }, (row: DataRow<StripItem>) => row.key)
      ForEach([0, 1, 2, 3].slice(0, stripPlaceholders(this.loaded, this.items.length)), (index: number) => {
        ListItem() {
          this.skeleton()
        }
      }, (index: number) => 'skeleton-' + index)
    }
    .listDirection(Axis.Horizontal).scrollBar(BarState.Off)
    .contentStartOffset(SCREEN_INSET).contentEndOffset(SCREEN_INSET)
    .alignListItem(ListItemAlign.Start).cachedCount(8)
    .width('100%').height(this.withSource ? 'calc(69vp + 30fp)' : 'calc(69vp + 16fp)')
    .margin({ top: 8, bottom: 16 })
  }
}

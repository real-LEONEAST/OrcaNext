import { image } from '@kit.ImageKit';
import { PhotoDeck } from './PhotoDeck';
import { ChatImageReads } from './models/ChatImageReads';
import type { ChatMediaRef } from './models/ChatMarkdown';
import { LengthMetrics } from '@kit.ArkUI';
import type { OrcaClientService } from '../app/OrcaClientService';
import type { BotGroup, GroupImage, GroupMessage, GroupRemoteReply, GroupReply } from '../rpc/BotGroupsRpc';
import type { DesktopBot } from '../rpc/RuntimeRpc';
import { BotAvatar } from './BotAvatar';
import { BotGroupFaces } from './BotGroupFaces';
import { actionFocus } from './Chrome';
import { groupPortrait, groupPostTime, memberBot, sameGroupMessage } from './models/BotGroupPresentation';
import { groupRemoteReplyText, groupTranscriptText } from './models/BotGroupRoom';
import { FollowTail, isUserScroll } from './models/FollowTail';
import { DataRow, KeyedDataSource } from './models/KeyedDataSource';
import { localized, localizedArgs } from './models/Localized';
import { RADIUS } from './theme/Theme';

export interface GroupImageSelection {
  message: GroupMessage;
  index: number;
}

@Component
struct GroupPostView {
  @ObjectLink row: DataRow<GroupMessage>;
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Prop bots: DesktopBot[] = [];
  @Prop previewEnabled: boolean = false;
  @Prop cardEpoch: number = 0;
  @Prop cardScope: string = '';
  cardReads?: ChatImageReads<image.PixelMap>;
  service?: OrcaClientService;
  preview: (image: GroupImageSelection) => void = () => {};

  private openImage(index: number): void {
    const image: GroupImageSelection = { message: this.row.value, index };
    this.preview(image);
  }

  private remoteText(ask: GroupRemoteReply): string {
    return groupRemoteReplyText(ask, {
      empty: localized($r('app.string.bg_no_reply')), failed: localized($r('app.string.bg_delivery_failed')),
      stopped: localized($r('app.string.bg_wait_stopped')), unknown: localized($r('app.string.bg_delivery_unknown')),
      sending: localized($r('app.string.composer_sending')), waiting: localized($r('app.string.bg_wait_reply'))
    });
  }

  @Builder
  private identity(name: string, origin: string, id: string = '') {
    Row({ space: 8 }) {
      BotAvatar({ bot: memberBot(id, this.bots, name), hostId: this.hostId, avatarSize: 30,
        circular: true, service: this.service })
      Text(name).fontColor($r('app.color.orca_ink')).fontSize(14).fontWeight(FontWeight.Medium)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '48%' })
      Text(origin).fontColor($r('app.color.orca_secondary')).fontSize(12).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
  }

  @Builder
  private body(value: string, danger: boolean = false) {
    Text(value).fontSize(15).fontColor(danger ? $r('app.color.orca_danger') : $r('app.color.orca_ink'))
      .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
  }

  @Builder
  private post() {
    Column({ space: 6 }) {
      if (this.row.value.text) {
        Column() {
          this.body(groupTranscriptText(this.row.value.text, localized($r('app.string.bg_attachment'))))
        }.padding(12).borderRadius(this.row.value.author.kind === 'owner' ? RADIUS.bubble : RADIUS.surface)
          .backgroundColor(this.row.value.author.kind === 'owner' ? $r('app.color.orca_chat_user_surface') :
            $r('app.color.orca_raised'))
      }
      if (this.row.value.images?.length) {
        PhotoDeck({ photos: this.row.value.images.map((item: GroupImage): ChatMediaRef =>
          ({ kind: 'image', source: item.path, title: item.name })),
          owner: JSON.stringify([this.cardScope, this.row.value.id, this.row.value.author.kind, this.row.value.author.id]),
          imageReads: this.cardReads, hostId: this.hostId, sessionId: JSON.stringify([this.row.value.id, this.row.value.author.kind, this.row.value.author.id]),
          worktreeId: this.cardScope, connectionEpoch: this.cardEpoch,
          online: this.previewEnabled, canOpenMedia: this.previewEnabled,
          open: (index: number, media: ChatMediaRef) => {
            if (this.row.value.images?.[index]?.path === media.source) this.openImage(index);
          } })
      }
    }.alignItems(HorizontalAlign.Start).constraintSize({ maxWidth: '88%' })
  }

  build() {
    Column({ space: 10 }) {
      if (this.row.value.author.kind === 'owner') {
        Column({ space: 4 }) {
          Row() {
            this.post()
          }.width('100%').justifyContent(FlexAlign.End)
          if (groupPostTime(this.row.value)) {
            Text(groupPostTime(this.row.value)).fontSize(12).fontColor($r('app.color.orca_secondary'))
              .margin({ right: 4 })
          }
        }.width('100%').alignItems(HorizontalAlign.End).accessibilityDescription(localized($r('app.string.bg_me')))
      } else {
        this.identity(this.row.value.author.name || localized($r('app.string.bg_unnamed')),
          localized($r('app.string.bg_request')), this.row.value.author.kind === 'bot' ? this.row.value.author.id ?? '' : '')
        this.post()
      }
      ForEach(this.row.value.turns ?? [], (turn: GroupReply) => {
        Column({ space: 5 }) {
          this.identity(turn.botName || localized($r('app.string.bg_unnamed')),
            localizedArgs($r('app.string.bg_local'), this.hostName), turn.botId ?? '')
          if (turn.revoked) {
            this.body(localized($r('app.string.bg_revoked')))
          } else if (turn.error) {
            this.body(turn.error, true)
          } else if (turn.reply) {
            this.body(turn.reply)
          } else {
            this.body(localized($r('app.string.bg_no_reply')))
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 4, bottom: 6 })
      })
      ForEach(this.row.value.remoteAsks ?? [], (ask: GroupRemoteReply) => {
        Column({ space: 5 }) {
          this.identity(ask.name || localized($r('app.string.bg_unnamed')), localizedArgs($r('app.string.bg_remote'),
            ask.computer || localized($r('app.string.bg_other_computer'))))
          this.body(this.remoteText(ask), ask.state === 'failed' && !ask.reply?.text)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 4, bottom: 6 })
      })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 10, bottom: 10 })
  }
}

@Component
export struct BotGroupTranscript {
  @Require @Prop group: BotGroup;
  @Prop threadTitle: string = '';
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Prop bots: DesktopBot[] = [];
  @Prop @Watch('sync') messages: GroupMessage[] = [];
  @Prop hasEarlier: boolean = false;
  @Prop canRead: boolean = false;
  @Prop ready: boolean = false;
  @Prop previewEnabled: boolean = false;
  @Prop cardEpoch: number = 0;
  @Prop cardScope: string = '';
  cardReads?: ChatImageReads<image.PixelMap>;
  @State private unread: boolean = false;
  service?: OrcaClientService;
  earlier: () => void = () => {};
  preview: (image: GroupImageSelection) => void = () => {};
  private readonly rows = new KeyedDataSource<GroupMessage>(message => message.id, sameGroupMessage);
  private readonly scroller = new ListScroller();
  private readonly tail = new FollowTail();
  private firstVisible = 0;
  private viewport = 0;
  private anchorTimer = -1;

  aboutToAppear(): void {
    this.sync();
  }

  aboutToDisappear(): void {
    this.tail.cancel();
    clearTimeout(this.anchorTimer);
  }

  private sync(): void {
    const count = this.rows.totalCount();
    const last = count ? this.rows.getData(count - 1).value : undefined;
    const next = this.messages[this.messages.length - 1];
    // A visible "earlier" button puts insertion inside the viewport, where
    // maintainVisibleContentPosition alone cannot retain the first message.
    const first = Math.max(1, this.firstVisible);
    const anchor = !this.tail.enabled && count >= first ? this.rows.getData(first - 1).key : '';
    const target = anchor ? this.messages.findIndex(message => message.id === anchor) + 1 : 0;
    let top = 0;
    if (target > first) {
      try {
        top = this.scroller.getItemRect(first).y;
      } catch {
        // The list may be between layouts. Keep the same message at the top.
      }
    }
    this.rows.replace(this.messages);
    if (target > first) {
      clearTimeout(this.anchorTimer);
      this.anchorTimer = setTimeout(() => {
        if (!this.tail.enabled && this.rows.getData(target - 1)?.key === anchor) {
          this.scroller.scrollToIndex(target, false, ScrollAlign.START, { extraOffset: LengthMetrics.vp(-top) });
        }
      }, 32);
    }
    if (!this.tail.enabled && next && last && !sameGroupMessage(last, next)) {
      this.unread = true;
    }
    this.follow();
  }

  private follow(): void {
    if (this.rows.totalCount()) {
      this.tail.schedule((): void => {
        this.scroller.scrollToIndex(this.rows.totalCount() + 1, false, ScrollAlign.END);
      });
    }
  }

  @Builder
  private emptyRoom() {
    Column({ space: 12 }) {
      BotGroupFaces({ hostId: this.hostId, members: groupPortrait(this.hostId, this.group, this.bots).members,
        faceSize: 34, service: this.service })
      Text(this.threadTitle || this.group.name).fontWeight(FontWeight.Medium).fontSize(20).fontColor($r('app.color.orca_ink'))
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(groupPortrait(this.hostId, this.group, this.bots).members.map(bot => bot.name).join(' · '))
        .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.orca_secondary')).fontSize(14)
      Text($r('app.string.bg_first_message')).fontSize(14).fontColor($r('app.color.orca_secondary'))
    }.width('100%').padding(24)
  }

  build() {
    Column() {
      List({ scroller: this.scroller }) {
        ListItem() {
          Column() {
            if (this.hasEarlier) {
              Button(localized($r('app.string.bg_earlier'))).constraintSize({ minHeight: 44 }).enabled(this.canRead)
                .focusBox(actionFocus()).onClick(() => {
                  this.tail.pause();
                  this.earlier();
                })
            }
            if (!this.messages.length && this.ready) {
              this.emptyRoom()
            }
          }.width('100%')
        }
        LazyForEach(this.rows, (message: DataRow<GroupMessage>) => {
          ListItem() {
            GroupPostView({ row: message, service: this.service, hostId: this.hostId, hostName: this.hostName, bots: this.bots,
              cardScope: this.cardScope, cardEpoch: this.cardEpoch, cardReads: this.cardReads,
              previewEnabled: this.previewEnabled, preview: this.preview })
          }
        }, (row: DataRow<GroupMessage>) => row.key)
        ListItem() {
          Row().height(1)
        }
      }.width('100%').layoutWeight(1).padding({ left: 14, right: 14 })
        .scrollBar(BarState.Off).maintainVisibleContentPosition(true)
        .onScrollIndex((first: number) => this.firstVisible = first)
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
          this.viewport = Number(size.height);
          this.follow();
        })
        .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
          if (offset !== 0 && isUserScroll(source)) {
            clearTimeout(this.anchorTimer);
            this.tail.userScroll();
          }
          return { offsetRemain: offset };
        })
        .onScrollStop(() => {
          const last = this.scroller.getItemRect(this.rows.totalCount());
          const near = last.height > 0 && last.y + last.height <= this.viewport + 40;
          this.tail.scrollStopped(this.scroller.isAtEnd() || near);
          if (this.tail.enabled) {
            this.unread = false;
          }
        })
      if (this.unread) {
        Button(localized($r('app.string.bg_latest'))).constraintSize({ minHeight: 44 }).focusBox(actionFocus())
          .onClick(() => {
            this.unread = false;
            this.tail.resume();
            this.follow();
          })
      }
    }.width('100%').height('100%')
  }
}

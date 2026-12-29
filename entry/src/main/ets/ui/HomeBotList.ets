import type { OrcaClientService } from '../app/OrcaClientService';
import { BotGroupFaces } from './BotGroupFaces';
import { common } from '@kit.AbilityKit';
import { HomeBotHost, HomeBotRow } from '../app/HomeBots';
import { BotConversation } from '../rpc/RuntimeRpc';
import { homeBotPins, HomePinState, PINNED_SECTION } from '../storage/HomeBotPins';
import { actionFocus, DisclosureArrow, Notice } from './Chrome';
import { UiIcon } from './IconControls';
import { homeBotList, HomeListItem, HomeListView } from './models/HomeBotList';
import { localized, localizedArgs } from './models/Localized';
import { DIVIDER_INSET_AVATAR, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { UnreadDotBadge } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { ROW_SUBTITLE, ROW_TITLE_MEDIUM, lineHeightFp } from './theme/Typography';

function pinsError(ui: UIContext): void {
  try {
    ui.getPromptAction().showToast({ message: localized($r('app.string.home_pins_error')) });
  } catch {
    // The window may have closed while the preference operation was pending.
  }
}

export function watchHomePins(ui: UIContext, listener: (state: HomePinState) => void): () => void {
  homeBotPins.load(ui.getHostContext() as common.UIAbilityContext).catch(() => pinsError(ui));
  return homeBotPins.observe(listener);
}

async function savePins(ui: UIContext, edit: () => Promise<void>): Promise<void> {
  try {
    // Retry a failed initial read before editing, so existing offline keys cannot be lost.
    await homeBotPins.load(ui.getHostContext() as common.UIAbilityContext);
    await edit();
  } catch {
    pinsError(ui);
  }
}

@Builder
export function homePinMenu(key: string, pinned: boolean, ui: UIContext) {
  Menu() {
    MenuItem({ content: pinned ? localized($r('app.string.home_unpin')) : localized($r('app.string.home_pin')) })
      .onClick(() => {
        savePins(ui, () => homeBotPins.setPinned(key, !pinned));
      })
  }
}

@Component
export struct HomeBotList {
  @Prop @Watch('rebuild') rows: HomeBotRow[] = [];
  @Prop @Watch('rebuild') hosts: HomeBotHost[] = [];
  @Prop @Watch('rebuild') pins: HomePinState = { keys: [], folded: [] };
  @Prop @Watch('rebuild') query: string = '';
  @Prop @Watch('rebuild') chatMatches: Record<string, BotConversation[]> = {};
  @Prop searching: boolean = false;
  @Prop @Watch('rebuild') preview: boolean = false;
  @Prop @Watch('rebuild') needsOnly: boolean = false;
  @Prop @Watch('rebuild') showPaused: boolean = true;
  @BuilderParam botContent: (item: HomeListItem, divided: boolean) => void;
  service?: OrcaClientService;
  onGroupOpen?: (hostId: string, groupId: string) => void;
  @State private view: HomeListView = homeBotList([], [], { keys: [], folded: [] });

  aboutToAppear(): void {
    this.rebuild();
  }

  private rebuild(): void {
    this.view = homeBotList(this.rows, this.hosts, this.pins, { query: this.query, chatMatches: this.chatMatches,
      preview: this.preview, needsOnly: this.needsOnly, showPaused: this.showPaused });
  }

  private toggle(key: string, folded: boolean): void {
    savePins(this.getUIContext(), () => homeBotPins.setFolded(key, !folded));
  }

  private foldLabel(name: string, folded: boolean, count: number): string {
    return name + ' · ' + (folded ? localized($r('app.string.home_expand')) : localized($r('app.string.home_fold'))) +
      (folded && count > 0 ? ' · ' + localizedArgs($r('app.string.bot_items_count'), count) : '');
  }

  @Builder
  private pinnedHeader() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text($r('app.string.home_pinned')).fontSize(ROW_TITLE_MEDIUM.fontSize).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink'))
        Text(this.view.pinnedCount.toString()).fontSize(ROW_SUBTITLE.fontSize).fontColor($r('app.color.orca_muted'))
        Blank()
        if (this.view.pinnedFolded && this.view.pinnedNeeds > 0) {
          UnreadDotBadge({ count: this.view.pinnedNeeds, showCount: true, tone: 'danger' })
        }
        DisclosureArrow({ expanded: !this.view.pinnedFolded })
      }.width('100%')
    }.height(46).width('100%').padding({ left: 14, right: 14 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .accessibilityText(this.foldLabel(localized($r('app.string.home_pinned')), this.view.pinnedFolded, this.view.pinnedNeeds))
      .onClick(() => this.toggle(PINNED_SECTION, this.view.pinnedFolded))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  private sourceLabel(item: HomeListItem): string {
    return item.portrait ? item.hostName + ' · ' +
      localizedArgs($r('app.string.bg_member_count'), item.portrait.members.length) : item.hostName;
  }

  @Builder
  private collection(item: HomeListItem) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        if (item.portrait) {
          BotGroupFaces({ hostId: item.hostId, members: item.portrait.members, faceSize: 40, service: this.service })
        } else {
          Stack() {
            UiIcon({ glyph: $r('app.media.repo_folder'), tint: $r('app.color.orca_accent'), iconSize: 21 })
          }.width(40).height(40).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
        }
        Column({ space: 3 }) {
          Text(item.name).fontSize(ROW_TITLE_MEDIUM.fontSize).lineHeight(lineHeightFp(ROW_TITLE_MEDIUM))
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.sourceLabel(item)).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
            .fontColor($r('app.color.orca_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (item.kind === 'folder') {
          if (item.folded && item.needsYouCount > 0) {
            UnreadDotBadge({ count: item.needsYouCount, showCount: true, tone: 'danger' })
          }
          if (!this.query.trim()) {
            DisclosureArrow({ expanded: !item.folded })
          }
        } else {
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 15, tint: $r('app.color.orca_muted') })
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 64 }).borderRadius(RADIUS.control)
      .padding({ left: 14, right: 14, top: 10, bottom: 10 }).backgroundColor(Color.Transparent)
      .accessibilityText(item.kind === 'folder' && !this.query.trim() ?
        this.foldLabel(item.name + ' · ' + item.hostName, item.folded, item.needsYouCount) :
        item.name + ' · ' + this.sourceLabel(item))
      .onClick(() => {
        if (item.kind === 'group') {
          this.onGroupOpen?.(item.hostId, item.id);
        } else if (!this.query.trim()) {
          this.toggle(item.key, item.folded);
        }
      })
      .bindContextMenu(homePinMenu(item.key, this.pins.keys.includes(item.key), this.getUIContext()), ResponseType.LongPress)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  private renderKey(item: HomeListItem, first: boolean): string {
    // ForEach captures the row by value. Include changed display and routing
    // fields without serializing unrelated metadata from the desktop.
    const row = item.row;
    const bot = row?.bot;
    return JSON.stringify([item.key, item.portrait?.version, first, item.nested, item.folded, item.hostName, item.name, item.needsYouCount,
      row?.needsYou, row?.workingCount, row?.workerCount, row?.unread, row?.liveState, row?.preview, row?.lastActiveAt, bot?.paused, bot?.agent, bot?.folderWorkspaceId,
      bot?.avatar, bot?.avatarColor, bot?.avatarOutfit, item.matchingChats]);
  }

  @Builder
  private items(pinned: boolean) {
    ForEach(pinned ? this.view.pinned : this.view.ordinary, (item: HomeListItem, index: number) => {
      Column() {
        if (item.kind === 'bot') {
          this.botContent(item, index > 0)
        } else {
          if (index > 0) {
            GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
          }
          this.collection(item)
        }
      }.width('100%').padding({ left: item.nested ? 22 : 0 })
    }, (item: HomeListItem, index: number) => this.renderKey(item, index === 0))
  }

  build() {
    Column({ space: 8 }) {
      if (this.query.trim() ? this.view.pinned.length > 0 : this.view.pinnedCount > 0) {
        GroupedCard() {
          if (!this.query.trim()) {
            this.pinnedHeader()
          }
          this.items(true)
        }
      }
      if (this.view.ordinary.length) {
        GroupedCard() {
          this.items(false)
        }
      } else if (this.query.trim() && !this.view.pinned.length) {
        if (!this.searching) {
          Notice({ title: localized($r('app.string.home_search_empty')) })
        }
      } else if (!this.view.pinnedCount) {
        Notice({ title: localized($r('app.string.bot_no_filtered')) })
      }
    }.width('100%')
  }
}

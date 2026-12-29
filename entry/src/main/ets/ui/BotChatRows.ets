import { formatRelativeTime } from '../rpc/BotRpc';
import { BotChatFlags, BotConversation, DesktopBot } from '../rpc/RuntimeRpc';
import { actionFocus, DisclosureArrow } from './Chrome';
import { UiIcon } from './IconControls';
import { BotChatGroup, botChatGroupKey, groupBotChats, isChatActivityUnread } from './models/BotChatGroups';
export { isChatActivityUnread };
import { conversationTitle } from './models/BotSearch';
import { localized, localizedArgs } from './models/Localized';
import { DIVIDER_INSET_ICON, GroupedDivider } from './primitives/GroupedCard';
import { UnreadDotBadge, WorkingSpinnerRing } from './primitives/StatusIndicator';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { META, ROW_SUBTITLE, lineHeightFp } from './theme/Typography';

export function botChatGlyph(chat: BotConversation): Resource {
  if (chat.origin === 'automation') {
    return $r('app.media.ui_calendar_clock');
  }
  return chat.home ? $r('app.media.ui_message_circle') : $r('app.media.ui_message_square');
}

function chatMembers(flags: BotChatFlags): BotConversation[] {
  return (flags as BotChatGroup).chats ?? [flags as BotConversation];
}

function activityUnread(flags: BotChatFlags): boolean {
  return chatMembers(flags).some(chat => chat.activityUnread ?? (!!chat.unread && !chat.unseen));
}

function unseenChat(flags: BotChatFlags): boolean {
  return chatMembers(flags).some(chat => chat.unseen === true);
}

function isBotReplying(flags: BotChatFlags): boolean {
  if (flags.replying !== undefined) {
    return flags.replying === true;
  }
  return flags.working === true && !(flags.runningWorkers && flags.runningWorkers > 0);
}

function activeWorkerCount(flags: BotChatFlags): number {
  return typeof flags.runningWorkers === 'number' && Number.isFinite(flags.runningWorkers) ?
    Math.max(0, Math.floor(flags.runningWorkers)) : 0;
}

export function chatStatusLabel(flags: BotChatFlags): string {
  const workers = activeWorkerCount(flags);
  return (flags.needsYou ? ' · ' + localized($r('app.string.bot_items_group_needs_you')) : '') +
    (isBotReplying(flags) ? ' · ' + localized($r('app.string.agent_status_working')) : '') +
    (workers > 0 ? ' · ' + localized($r('app.string.bot_workers_running')).replace('%d', workers.toString()) : '') +
    (activityUnread(flags) ? ' · ' + localized($r('app.string.read_state_unread')) : '') +
    (unseenChat(flags) ? ' · ' + localized($r('app.string.read_state_unseen')) : '');
}

@Builder
export function chatBadges(flags: BotChatFlags, runAt?: number, paused: boolean = false) {
  if (runAt && runAt > 0) {
    Text(formatRelativeTime(runAt)).fontSize(META.fontSize)
      .fontColor($r('app.color.orca_muted')).maxLines(1)
  }
  if (flags.needsYou) {
    Text($r('app.string.bot_items_group_needs_you')).fontSize(META.fontSize)
      .fontColor($r('app.color.orca_status_question')).maxLines(1)
  }
  if (isBotReplying(flags)) {
    WorkingSpinnerRing({ ringSize: 12, paused, label: localized($r('app.string.agent_status_working')) })
  } else if (activeWorkerCount(flags) > 0) {
    Text(localizedArgs($r('app.string.bot_workers_running'), activeWorkerCount(flags))).fontSize(META.fontSize)
      .fontColor($r('app.color.orca_secondary')).maxLines(1)
  }
  if (unseenChat(flags)) {
    Text($r('app.string.read_state_unseen')).fontSize(META.fontSize).fontColor($r('app.color.orca_brand_accent'))
      .constraintSize({ maxWidth: 102 }).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
  }
  if (activityUnread(flags)) {
    UnreadDotBadge({ count: 1, showCount: false, tone: 'accent', label: localized($r('app.string.read_state_unread')) })
  }
}

@Component
export struct BotChatRows {
  @Require @Prop hostId: string = '';
  @Require @Prop bot: DesktopBot = { id: '', name: '' };
  @Require @Prop chats: BotConversation[] = [];
  @Prop divided: boolean = false;
  @Prop inset: number = 14;
  @BuilderParam chatContent: (bot: DesktopBot, chat: BotConversation) => void;
  @State private expanded: string[] = [];

  private isOpen(group: BotChatGroup): boolean {
    return this.expanded.includes(botChatGroupKey(this.hostId, this.bot.id, group));
  }

  private toggle(group: BotChatGroup): void {
    const key = botChatGroupKey(this.hostId, this.bot.id, group);
    this.expanded = this.isOpen(group) ? this.expanded.filter(id => id !== key) : this.expanded.concat(key);
  }

  private title(group: BotChatGroup): string {
    return group.latest.originLabel?.trim() || conversationTitle(group.latest);
  }

  private summary(group: BotChatGroup): string {
    const time = formatRelativeTime(group.latest.lastActiveAt);
    return localizedArgs($r('app.string.bot_chat_run_count'), group.chats.length) +
      (time ? ' · ' + time : '') + (group.latest.closed ? ' · ' + localized($r('app.string.bot_closed')) : '');
  }

  @Builder
  private groupHeader(group: BotChatGroup) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        UiIcon({ glyph: botChatGlyph(group.latest), iconSize: 17, tint: $r('app.color.orca_secondary') })
        Column({ space: 2 }) {
          Text(this.title(group)).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
            .fontWeight(isChatActivityUnread(group) ? FontWeight.SemiBold : FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.summary(group)).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
            .fontColor($r('app.color.orca_secondary'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (!this.isOpen(group)) {
          chatBadges(group)
        }
        DisclosureArrow({ expanded: this.isOpen(group) })
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: this.inset, right: 14, top: 6, bottom: 6 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .accessibilityText(this.title(group) + ' · ' + this.summary(group) +
        (this.isOpen(group) ? '' : chatStatusLabel(group)) + ' · ' +
        localized(this.isOpen(group) ? $r('app.string.home_fold') : $r('app.string.home_expand')))
      .onClick(() => this.toggle(group))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  build() {
    Column() {
      ForEach(groupBotChats(this.chats), (group: BotChatGroup, index: number) => {
        if (this.divided && index > 0) {
          GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
        }
        if (group.chats.length === 1) {
          this.chatContent(this.bot, group.latest)
        } else {
          this.groupHeader(group)
          if (this.isOpen(group)) {
            Column() {
              ForEach(group.chats, (chat: BotConversation) => {
                this.chatContent(this.bot, chat)
              }, (chat: BotConversation) => JSON.stringify(chat))
            }.width('100%').padding({ left: 12 })
          }
        }
      }, (group: BotChatGroup, index: number) => JSON.stringify([this.hostId, this.bot.id, index === 0, group.chats]))
    }.width('100%')
  }
}

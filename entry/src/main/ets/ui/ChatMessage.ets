import { image } from '@kit.ImageKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import { CopyTextButton, DiffText, MarkdownText, copyChatText } from './ChatMarkdown';
import { ChatImageReads } from './models/ChatImageReads';
import { ChatImageThumbnail } from './ChatMediaSheet';
import { UiIcon } from './IconControls';
import { HarnessIcon } from './primitives/HarnessIcon';
import { DisclosureState } from './models/DetailState';
import { DataRow } from './models/KeyedDataSource';
import { ChatSection } from './models/ChatMarkdown';
import { ActivityEntry, TranscriptMessage, activityHeader, automationRowKey } from './models/ChatTranscript';
import { AutomationRunRow } from './AutomationRunRow';
import { automationDisclosureKey } from './models/AutomationMessage';
import { DisclosureArrow, actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { DISCLOSURE_GAP } from './models/UiPolish';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SPACING } from './theme/Theme';
import {
  CHAT_META, CHAT_ROW, CODE_DENSE, META, MONO_FONT_FAMILY, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';
import { workspacePath } from '../rpc/WorkspaceRpc';
import { ChatMediaRef } from '../rpc/ChatMedia';
import { BotItemSummary } from '../rpc/BotItemMail';
import { mailItems } from '../rpc/AgentMail';
import { BotItemChatCard, OpenChatItem } from './BotItemChatCard';
import { BotTurnEffects } from './BotTurnEffects';
import { canRouteBotItem } from './models/BotTurnEffects';

@Component
struct ChatDisclosure {
  @Prop section: ChatSection = { kind: '', title: '', summary: '', detail: '' };
  @Prop details: ChatSection[] = [];
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop disclosureKey: string = '';
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @State private expanded: boolean = false;

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey);
  }

  private iconGlyph(): Resource {
    switch (this.section.kind) {
      case 'tool': return $r('app.media.ui_wrench');
      case 'reasoning': return $r('app.media.ui_sparkles');
      case 'diff': return $r('app.media.ui_file_text');
      case 'permission': return $r('app.media.ui_shield_alert');
      case 'attachment': return $r('app.media.ui_layers');
      default: return $r('app.media.ui_file_text');
    }
  }

  @Builder
  content(section: ChatSection) {
    if (section.media && this.canOpenMedia) {
      Button(section.media.kind === 'image' ? localized($r('app.string.agent22_media_open_image')) : localized($r('app.string.agent22_media_open_visual')), { type: ButtonType.Normal })
        .borderRadius(RADIUS.control).margin({ left: 10, bottom: 8 }).onClick(() => this.onMedia(section.media!))
    }
    if (section.kind === 'diff') {
      DiffText({ text: section.detail })
      if (this.canOpenDiff && workspacePath(section.summary)) {
        Button(localized($r('app.string.chat_view_changes')), { type: ButtonType.Normal })
          .borderRadius(RADIUS.control).margin({ left: 10, bottom: 8 })
          .onClick(() => this.onDiff(section.summary))
      }
    } else if (section.kind === 'reasoning' && section.detail.trim()) {
      Column() {
        MarkdownText({ source: section.detail })
      }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 10 })
    } else if (section.detail.trim() || !this.details.length) {
      Text(section.detail.trim() || localized($r('app.string.chat_no_details')))
        .fontSize(CODE_DENSE.fontSize).lineHeight(lineHeightFp(CODE_DENSE)).fontColor($r('app.color.orca_secondary'))
        .fontFamily(section.kind === 'tool' ? MONO_FONT_FAMILY : 'sans-serif')
        .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
        .wordBreak(WordBreak.BREAK_ALL).width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 10 })
    }
  }

  build() {
    Column({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: SPACING.sm }) {
          UiIcon({
            glyph: this.iconGlyph(),
            iconSize: 15,
            tint: this.section.kind === 'permission' ? $r('app.color.orca_status_question') : $r('app.color.orca_muted')
          })
          Text(this.section.summary ? this.section.title + ' · ' + this.section.summary : this.section.title)
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontColor(this.section.kind === 'permission' ? $r('app.color.orca_ink') : $r('app.color.orca_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          DisclosureArrow({ expanded: this.expanded })
        }.width('100%').alignItems(VerticalAlign.Center)
      }.width('100%').constraintSize({ minHeight: 34 })
        .padding({ left: SPACING.sm, right: SPACING.sm, top: SPACING.xs, bottom: SPACING.xs })
        .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(this.section.title + '，' + this.section.summary + (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
        ' · ' + localized($r('app.string.chat_expand'))))
        .onClick(() => {
          this.expanded = !this.expanded;
          this.disclosures.setExpanded(this.disclosureKey, this.expanded);
        })
      if (this.expanded) {
        Column() {
          if (this.details.length) {
            ForEach(this.details.map((_detail, index) => index), (index: number) => {
              this.content(this.details[index])
            }, (index: number) => index.toString())
          } else {
            this.content(this.section)
          }
        }
        .width('100%')
        .backgroundColor(this.section.kind === 'permission' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_code_block_surface'))
        .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
        .borderRadius(RADIUS.control).clip(true)
      }
    }.width('100%').constraintSize({ maxWidth: '100%' })
  }
}

@Component
struct ChatActivity {
  @ObjectLink row: DataRow<TranscriptMessage>;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop conversation: string = '';
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @State private expanded: boolean = false;

  private disclosureKey(): string {
    return JSON.stringify([this.conversation, this.row.key, 'activity-group']);
  }

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey());
  }

  private iconGlyph(): Resource {
    switch (this.row.value.activityTitle) {
      case '文件变更': return $r('app.media.ui_file_text');
      case '思考过程': return $r('app.media.ui_sparkles');
      default: return $r('app.media.ui_wrench');
    }
  }

  build() {
    Column({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: SPACING.sm }) {
          UiIcon({ glyph: this.iconGlyph(), iconSize: 15, tint: $r('app.color.orca_muted') })
          Text(this.row.value.activityTitle ?? '')
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontColor($r('app.color.orca_secondary')).maxLines(1)
          Text(this.row.value.activitySummary ?? '')
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          DisclosureArrow({ expanded: this.expanded })
        }.width('100%').alignItems(VerticalAlign.Center)
      }.width('100%').constraintSize({ minHeight: 34 })
        .padding({ left: SPACING.sm, right: SPACING.sm, top: SPACING.xs, bottom: SPACING.xs })
        .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText((this.row.value.activityTitle ?? '') + '，' + (this.row.value.activitySummary ?? '') +
          (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
        ' · ' + localized($r('app.string.chat_expand'))))
        .onClick(() => {
          this.expanded = !this.expanded;
          this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
        })
      if (this.expanded) {
        Scroll() {
          Column({ space: 4 }) {
            ForEach(this.row.value.activities ?? [], (entry: ActivityEntry) => {
              ChatDisclosure({ section: activityHeader(entry), details: entry.sections,
                disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
                canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
                disclosureKey: JSON.stringify([this.conversation, entry.key, 'activity-entry']) })
            }, (entry: ActivityEntry) => entry.key)
          }.width('100%').padding({ left: 10, right: 8, top: 4, bottom: 6 })
        }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 248 })
          .border({ width: { left: 2 }, color: $r('app.color.orca_border_subtle') })
          .margin({ left: 7 })
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      }
    }.width('100%').constraintSize({ maxWidth: 780 }).margin({ top: this.row.value.gap })
  }
}

@Component
struct ChatMailRow {
  @ObjectLink row: DataRow<TranscriptMessage>;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop conversation: string = '';
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @Prop canOpenItem: boolean = false;
  @Prop botChat: boolean = false;
  onOpenItem: OpenChatItem = () => {};
  service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop botId: string = '';
  @Prop sessionId: string = '';
  @Prop connectionEpoch: number = 0;
  @Prop caps: string[] = [];
  @Prop canAnswer: boolean = false;
  onItemsChanged: () => void = () => {};
  onSourceChat: (chatId: string) => void = () => {};
  @State private expanded: boolean = false;

  private disclosureKey(): string {
    return JSON.stringify([this.conversation, this.row.key]);
  }

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey());
  }

  private timeLabel(): string {
    const time = this.row.value.mail?.time;
    if (!time) {
      return '';
    }
    const date = new Date(time);
    const now = new Date();
    const clock = date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
    return date.toDateString() === now.toDateString() ? clock :
      date.toLocaleDateString() + ' ' + clock;
  }

  @Builder
  sourceMark() {
    if (this.row.value.mail?.icon && this.row.value.mail.icon !== 'items') {
      HarnessIcon({ harness: this.row.value.mail.icon, iconSize: 17 })
    } else {
      UiIcon({ glyph: this.row.value.mail?.icon === 'items' ? $r('app.media.ui_clipboard_list') :
        $r('app.media.ui_message_circle'), tint: $r('app.color.orca_muted'), iconSize: 17 })
    }
  }

  private summaries(): BotItemSummary[] {
    const mail = this.row.value.mail;
    return mail?.icon === 'items' ? mailItems(mail) : [];
  }

  @Builder
  mailActivity() {
    ForEach(this.row.value.activities ?? [], (entry: ActivityEntry) => {
      ChatDisclosure({ section: activityHeader(entry), details: entry.sections,
        disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
        canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
        disclosureKey: JSON.stringify([this.disclosureKey(), entry.key]) })
    }, (entry: ActivityEntry) => entry.key)
  }

  @Builder
  itemCards() {
    Column() {
      ForEach(this.summaries(), (summary: BotItemSummary, index: number) => {
        BotItemChatCard({ summary, disclosures: this.disclosures,
          disclosureKey: JSON.stringify([this.disclosureKey(), summary.uid, summary.number, summary.questionId, index]),
          canOpenItem: canRouteBotItem(this.canOpenItem, this.botChat, summary.ownerBotId), onOpenItem: this.onOpenItem,
          canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
          service: this.service, hostId: this.hostId, botId: this.botId, sessionId: this.sessionId,
          connectionEpoch: this.connectionEpoch, caps: this.caps, canAnswer: this.canAnswer,
          onItemsChanged: this.onItemsChanged, onSourceChat: this.onSourceChat,
          fallbackDetail: this.summaries().length === 1 ? this.row.value.mail?.detail ?? '' : '',
          itemEventId: index === 0 ? this.row.value.mail?.itemEventId : undefined }) {
          if (index === 0) {
            this.mailActivity()
          }
        }
      }, (summary: BotItemSummary, index: number) => JSON.stringify([index, summary]))
    }.width('100%')
  }

  build() {
    Column() {
      if (this.summaries().length) {
        this.itemCards()
      } else {
        Button({ type: ButtonType.Normal }) {
          Row({ space: SPACING.sm }) {
            this.sourceMark()
            Column({ space: 2 }) {
              Text(this.row.value.mail?.sender ?? '').fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.row.value.mail?.subject ?? '').fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                .fontColor($r('app.color.orca_secondary'))
                .maxLines(this.row.value.mail?.icon === 'items' ? 2 : 1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
            if (this.timeLabel()) {
              Text(this.timeLabel()).fontSize(META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor($r('app.color.orca_muted')).maxLines(1)
            }
            DisclosureArrow({ expanded: this.expanded })
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').constraintSize({ minHeight: 40 })
          .padding({ left: SPACING.sm, right: SPACING.sm, top: SPACING.xs, bottom: SPACING.xs })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText([this.row.value.mail?.sender, this.row.value.mail?.subject, this.timeLabel(),
            this.expanded ? localized($r('app.string.chat_collapse_collab')) :
        localized($r('app.string.chat_expand_collab'))].filter(part => part).join('，'))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
          })
      }
      if (this.expanded && !this.summaries().length) {
        Scroll() {
          Column({ space: 6 }) {
            Text(this.row.value.mail?.detail ?? '').fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
              .wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.orca_chat_ink')).width('100%')
              .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
            this.mailActivity()
          }.width('100%').padding({ left: 10, right: 10, top: 6, bottom: 8 })
        }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 248 })
          .border({ width: { left: 2 }, color: $r('app.color.orca_border_subtle') })
          .margin({ left: 7 })
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      }
    }.width('100%').constraintSize({ maxWidth: 780 }).margin({ top: this.row.value.gap })
  }
}

@Component
export struct ChatMessage {
  @ObjectLink row: DataRow<TranscriptMessage>;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop conversation: string = '';
  @Prop canOpenDiff: boolean = false;
  @Prop canRewind: boolean = false;
  onRewind: (id: string) => void = () => {};
  onDiff: (path: string) => void = () => {};
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @Prop streaming: boolean = false;
  @Prop canQuote: boolean = false;
  onQuote: (text: string) => void = () => {};
  @Prop canOpenItem: boolean = false;
  @Prop botChat: boolean = false;
  onOpenItem: OpenChatItem = () => {};
  @Prop online: boolean = false;
  @Prop hostId: string = '';
  @Prop botId: string = '';
  @Prop sessionId: string = '';
  @Prop worktreeId: string = '';
  @Prop connectionEpoch: number = 0;
  @Prop caps: string[] = [];
  @Prop canAnswer: boolean = false;
  service?: OrcaClientService = undefined;
  imageReads?: ChatImageReads<image.PixelMap> = undefined;
  onItemsChanged: () => void = () => {};
  onSourceChat: (chatId: string) => void = () => {};

  private imageMedia(index: number): ChatMediaRef {
    const media = this.row.value.sections[index].media;
    return media ?? { kind: 'image', source: '', title: '' };
  }

  private showAssistantActions(): boolean {
    return this.row.value.role === 'assistant' && !this.streaming &&
      (!!this.row.value.copyText?.trim() || !!this.row.value.turnEffects?.length);
  }

  private copyAt(index: number): string {
    if (this.row.value.role === 'assistant') {
      return '';
    }
    return index === this.row.value.sections.findIndex(section => section.kind === 'markdown') ?
      this.row.value.copyText ?? '' : '';
  }

  private showUserActions(): boolean {
    return !!this.row.value.copyText?.trim() || (this.canRewind && !!this.row.value.itemId);
  }

  private assistantMoreMenu(): MenuElement[] {
    const text = this.row.value.copyText ?? '';
    const items: MenuElement[] = [
      { value: localized($r('app.string.chat_copy_full')), action: () => copyChatText(this.getUIContext(), text) }
    ];
    if (this.canQuote) {
      items.push({ value: localized($r('app.string.chat_quote_reply')), action: () => this.onQuote(text) });
    }
    return items;
  }

  @Builder
  copyActions() {
    Row({ space: 2 }) {
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(15).fontColor([$r('app.color.orca_muted')])
      }.width(34).height(30).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent).opacity(0.8)
        .accessibilityText(localized($r('app.string.chat_copy_message')))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .onClick(() => copyChatText(this.getUIContext(), this.row.value.copyText ?? ''))
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 16, tint: $r('app.color.orca_muted') })
      }.width(34).height(30).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent).opacity(0.8)
        .accessibilityText(localized($r('app.string.chat_more_actions')))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .bindMenu(this.assistantMoreMenu())
    }
  }

  @Builder
  assistantActionsBar() {
    Row({ space: 16 }) {
      if (this.row.value.copyText?.trim()) {
        this.copyActions()
      }
      if (this.row.value.turnEffects?.length) {
        Row() {
          BotTurnEffects({ effects: this.row.value.turnEffects!, canOpenItem: this.canOpenItem,
            botChat: this.botChat, onOpenItem: this.onOpenItem })
        }.layoutWeight(1).constraintSize({ minWidth: 0 }).justifyContent(FlexAlign.End)
      }
    }.width('100%').padding({ top: 2 })
  }

  @Builder
  userActionsBar() {
    Row({ space: 2 }) {
      if (this.row.value.copyText?.trim()) {
        CopyTextButton({ text: this.row.value.copyText ?? '', label: localized($r('app.string.chat_copy_message')) })
      }
      if (this.canRewind && this.row.value.itemId) {
        Button(localized($r('app.string.agent22_rewind_action')), { type: ButtonType.Normal }).height(32)
          .fontSize(META.fontSize).padding({ left: 0, right: 4 }).borderRadius(RADIUS.tile)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
          .onClick(() => this.onRewind(this.row.value.itemId!))
      }
    }.alignItems(VerticalAlign.Center)
  }

  @Builder
  message() {
    Row() {
      if (this.row.value.role === 'user') {
        Column() {
          Column({ space: DISCLOSURE_GAP }) {
            this.messageSections()
            if (this.showUserActions()) {
              this.userActionsBar()
            }
          }
          .alignItems(HorizontalAlign.Start)
          .constraintSize({ maxWidth: '100%' })
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .backgroundColor($r('app.color.orca_chat_user_surface'))
          .border({ width: 0.5, color: $r('app.color.orca_chat_user_border') })
          .borderRadius(RADIUS.bubble)
        }.width('85%').alignItems(HorizontalAlign.End)
      } else {
        Column({ space: DISCLOSURE_GAP }) {
          this.messageSections()
          if (this.showAssistantActions()) {
            this.assistantActionsBar()
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .constraintSize({ maxWidth: '100%' })
      }
    }.width('100%').constraintSize({ maxWidth: 780 })
      .margin({ top: this.row.value.gap })
      .justifyContent(this.row.value.role === 'user' ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  messageSections() {
    ForEach(this.row.value.sections.map((_section, index) => index), (index: number) => {
      if (this.row.value.sections[index].kind === 'markdown') {
        MarkdownText({
          source: this.row.value.sections[index].detail,
          messageCopy: this.copyAt(index),
          compactWidth: this.row.value.role === 'user',
          canOpenItem: this.botChat && !!this.botId && this.canOpenItem,
          onItem: (number: number) => this.onOpenItem(number),
          imageReads: this.imageReads,
          hostId: this.hostId,
          sessionId: this.sessionId,
          worktreeId: this.worktreeId,
          connectionEpoch: this.connectionEpoch,
          online: this.online,
          canOpenMedia: this.canOpenMedia,
          onMedia: this.onMedia
        })
      } else if (this.row.value.role === 'user' && this.row.value.sections[index].media?.kind === 'image') {
        ChatImageThumbnail({ media: this.imageMedia(index), imageReads: this.imageReads,
          hostId: this.hostId, sessionId: this.sessionId, worktreeId: this.worktreeId,
          connectionEpoch: this.connectionEpoch, online: this.online,
          canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
      } else if (this.row.value.sections[index].media && this.canOpenMedia) {
        Button(this.row.value.sections[index].title + ' · ' + this.row.value.sections[index].media!.title,
          { type: ButtonType.Normal }).height(42).constraintSize({ maxWidth: '100%' })
          .borderRadius(RADIUS.control)
          .onClick(() => this.onMedia(this.row.value.sections[index].media!))
      } else {
        ChatDisclosure({ section: this.row.value.sections[index], disclosures: this.disclosures,
          canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
          canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
          disclosureKey: JSON.stringify([this.conversation, this.row.key, this.row.value.sections[index].kind, index]) })
      }
    }, (index: number) => JSON.stringify([index, this.row.value.sections[index].kind,
      this.row.value.sections[index].media?.kind ?? '', this.row.value.sections[index].media?.source ?? '',
      this.row.value.sections[index].media?.title ?? '']))
  }

  @Builder
  automationRow() {
    Column() {
      ForEach([automationRowKey(this.conversation, this.row.value.itemId!, this.row.value.automation!.runId)],
        (_key: string) => {
          AutomationRunRow({ row: this.row, conversation: this.conversation, disclosures: this.disclosures }) {
            ForEach((this.row.value.activities ?? []).map((_activity, index) => index), (index: number) => {
              ChatDisclosure({ section: activityHeader(this.row.value.activities![index]),
                details: this.row.value.activities![index].sections, disclosures: this.disclosures,
                disclosureKey: JSON.stringify([automationDisclosureKey(this.conversation,
                  this.row.value.automation!.runId), this.row.value.activities![index].key]) })
            }, (index: number) => JSON.stringify([index, this.row.value.activities![index].key]))
          }
        }, (key: string) => key)
      // Attachments and file previews remain accessible even when the instructions are collapsed.
      this.messageSections()
    }.width('100%').constraintSize({ maxWidth: 780 }).margin({ top: this.row.value.gap })
  }

  build() {
    if (this.row.value.automation) {
      this.automationRow()
    } else if (this.row.value.mail) {
      ChatMailRow({ row: this.row, conversation: this.conversation, disclosures: this.disclosures,
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
        canOpenItem: this.canOpenItem, botChat: this.botChat, onOpenItem: this.onOpenItem,
        service: this.service, hostId: this.hostId, botId: this.botId, sessionId: this.sessionId,
        connectionEpoch: this.connectionEpoch, caps: this.caps, canAnswer: this.canAnswer,
        onItemsChanged: this.onItemsChanged, onSourceChat: this.onSourceChat })
    } else if (this.row.value.activities) {
      ChatActivity({ row: this.row, conversation: this.conversation, disclosures: this.disclosures,
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
    } else if (this.row.value.sections.length) {
      this.message()
    }
  }
}

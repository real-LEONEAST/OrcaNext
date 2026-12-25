import { DiffText, MarkdownText, copyChatText } from './ChatMarkdown';
import { UiIcon } from './IconControls';
import { DisclosureState } from './models/DetailState';
import { DataRow } from './models/KeyedDataSource';
import { ChatSection } from './models/ChatMarkdown';
import { ActivityEntry, TranscriptMessage, activityHeader } from './models/ChatTranscript';
import { DisclosureArrow, actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { DISCLOSURE_GAP } from './models/UiPolish';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  CHAT_META, CHAT_ROW, CODE_DENSE, META, MONO_FONT_FAMILY, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';
import { workspacePath } from '../rpc/WorkspaceRpc';
import { ChatMediaRef } from '../rpc/ChatMedia';
import { BotItemSummary } from '../rpc/BotItemMail';
import { botItemStatusLabel } from '../rpc/BotRpc';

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
  @Prop canOpenItem: boolean = false;
  onOpenItem: (itemNumber?: number, itemEventId?: string) => void = () => {};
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
        .margin({ left: 10, bottom: 8 }).onClick(() => this.onMedia(section.media!))
    }
    if (section.kind === 'diff') {
      DiffText({ text: section.detail })
      if (this.canOpenDiff && workspacePath(section.summary)) {
        Button(localized($r('app.string.chat_view_changes')), { type: ButtonType.Normal }).margin({ left: 10, bottom: 8 })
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
        Row({ space: 8 }) {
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
      }.width('100%').constraintSize({ minHeight: 34 }).padding({ left: 2, right: 2, top: 4, bottom: 4 })
        .backgroundColor(Color.Transparent)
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
        .borderRadius(RADIUS.control)
        .clip(true)
        .backgroundColor(this.section.kind === 'permission' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_code_block_surface'))
        .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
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
  @Prop canOpenItem: boolean = false;
  onOpenItem: (itemNumber?: number, itemEventId?: string) => void = () => {};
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
        Row({ space: 8 }) {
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
      }.width('100%').constraintSize({ minHeight: 34 }).padding({ left: 2, right: 2, top: 4, bottom: 4 })
        .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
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
  onOpenItem: (itemNumber?: number, itemEventId?: string) => void = () => {};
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
    if (this.row.value.mail?.icon === 'codex') {
      Image($r('app.media.orca_harness_codex')).width(17).height(17).accessibilityLevel('no')
    } else if (this.row.value.mail?.icon === 'claude') {
      Image($r('app.media.orca_harness_claude')).width(17).height(17).accessibilityLevel('no')
    } else if (this.row.value.mail?.icon === 'antigravity') {
      Image($r('app.media.orca_harness_antigravity')).width(17).height(17).accessibilityLevel('no')
    } else {
      UiIcon({ glyph: this.row.value.mail?.icon === 'items' ? $r('app.media.ui_clipboard_list') :
        $r('app.media.ui_message_circle'), tint: $r('app.color.orca_muted'), iconSize: 17 })
    }
  }

  private itemSummary(): BotItemSummary | undefined {
    const mail = this.row.value.mail;
    if (!mail || mail.icon !== 'items' || !mail.item) {
      return undefined;
    }
    return mail.item.number !== undefined || mail.item.title ? mail.item : undefined;
  }

  private itemDotColor(status?: string): Resource {
    switch (status) {
      case 'working': return $r('app.color.orca_status_working');
      case 'needs_you':
      case 'waiting': return $r('app.color.orca_status_question');
      case 'done': return $r('app.color.orca_status_done');
      case 'canceled': return $r('app.color.orca_muted');
      default: return $r('app.color.orca_weak');
    }
  }

  private itemCapsuleLabel(summary: BotItemSummary): string {
    const head = summary.number !== undefined ? '#' + summary.number.toString() : '';
    const title = summary.title.trim();
    const label = head && title ? head + ' ' + title : (head || title);
    return summary.status ? label + ' · ' + botItemStatusLabel(summary.status) : label;
  }

  @Builder
  itemCapsuleRow(summary: BotItemSummary) {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          Blank().width(7).height(7).borderRadius(4).backgroundColor(this.itemDotColor(summary.status)).flexShrink(0)
          Text(this.itemCapsuleLabel(summary)).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (summary.action) {
            Text(summary.action).fontSize(META.fontSize).fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
          }
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 14, tint: $r('app.color.orca_muted') })
        }.width('100%').alignItems(VerticalAlign.Center)
      }.layoutWeight(1).constraintSize({ minWidth: 0, minHeight: 36 })
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .borderRadius(RADIUS.control)
        .backgroundColor($r('app.color.orca_raised'))
        .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText([summary.action, this.itemCapsuleLabel(summary), localized($r('app.string.bot_items'))]
          .filter(part => part).join('，'))
        .onClick(() => this.onOpenItem(summary.number, this.row.value.mail?.itemEventId))
      if (this.row.value.mail?.detail || (this.row.value.activities?.length ?? 0) > 0) {
        Button({ type: ButtonType.Normal }) {
          DisclosureArrow({ expanded: this.expanded })
        }.width(32).height(36).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .accessibilityText(this.expanded ? localized($r('app.string.chat_collapse_collab')) :
            localized($r('app.string.chat_expand_collab')))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
          })
      }
    }.width('100%').padding({ left: 0, right: 0, top: 2, bottom: 2 }).alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      if (this.canOpenItem && this.itemSummary()) {
        this.itemCapsuleRow(this.itemSummary()!)
      } else {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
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
          }.width('100%')
        }.width('100%').constraintSize({ minHeight: 40 }).padding({ left: 2, right: 2, top: 4, bottom: 4 })
          .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .accessibilityText([this.row.value.mail?.sender, this.row.value.mail?.subject, this.timeLabel(),
            this.expanded ? localized($r('app.string.chat_collapse_collab')) :
        localized($r('app.string.chat_expand_collab'))].filter(part => part).join('，'))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
          })
      }
      if (this.expanded) {
        Scroll() {
          Column({ space: 6 }) {
            Text(this.row.value.mail?.detail ?? '').fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
              .wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.orca_chat_ink')).width('100%')
              .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
            ForEach(this.row.value.activities ?? [], (entry: ActivityEntry) => {
              ChatDisclosure({ section: activityHeader(entry), details: entry.sections,
                disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
                canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
                disclosureKey: JSON.stringify([this.disclosureKey(), entry.key]) })
            }, (entry: ActivityEntry) => entry.key)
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
  onOpenItem: (itemNumber?: number, itemEventId?: string) => void = () => {};

  private showAssistantActions(): boolean {
    return this.row.value.role === 'assistant' && !this.streaming && !!(this.row.value.copyText?.trim());
  }

  private copyAt(index: number): string {
    if (this.row.value.role === 'assistant') {
      return '';
    }
    return index === this.row.value.sections.findIndex(section => section.kind === 'markdown') ?
      this.row.value.copyText ?? '' : '';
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
  assistantActionsBar() {
    Row({ space: 2 }) {
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(15).fontColor([$r('app.color.orca_muted')])
      }.width(34).height(30).padding(0).borderRadius(7).backgroundColor(Color.Transparent).opacity(0.8)
        .accessibilityText(localized($r('app.string.chat_copy_message')))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .onClick(() => copyChatText(this.getUIContext(), this.row.value.copyText ?? ''))
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 16, tint: $r('app.color.orca_muted') })
      }.width(34).height(30).padding(0).borderRadius(7).backgroundColor(Color.Transparent).opacity(0.8)
        .accessibilityText(localized($r('app.string.chat_more_actions')))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .bindMenu(this.assistantMoreMenu())
    }.padding({ top: 2 })
  }

  @Builder
  message() {
    Row() {
      Column({ space: DISCLOSURE_GAP }) {
        ForEach(this.row.value.sections.map((_section, index) => index), (index: number) => {
          if (this.row.value.sections[index].kind === 'markdown') {
            MarkdownText({
              source: this.row.value.sections[index].detail,
              messageCopy: this.copyAt(index),
              compactWidth: this.row.value.role === 'user'
            })
          } else if (this.row.value.sections[index].media && this.canOpenMedia) {
            Button(this.row.value.sections[index].title + ' · ' + this.row.value.sections[index].media!.title,
              { type: ButtonType.Normal }).height(42).constraintSize({ maxWidth: '100%' })
              .onClick(() => this.onMedia(this.row.value.sections[index].media!))
          } else {
            ChatDisclosure({ section: this.row.value.sections[index], disclosures: this.disclosures,
              canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
              canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
              disclosureKey: JSON.stringify([this.conversation, this.row.key, this.row.value.sections[index].kind, index]) })
          }
        }, (index: number) => JSON.stringify([index, this.row.value.sections[index].kind]))
        if (this.showAssistantActions()) {
          this.assistantActionsBar()
        }
        if (this.canRewind && this.row.value.role === 'user' && this.row.value.itemId) {
          Button(localized($r('app.string.agent22_rewind_action')), { type: ButtonType.Normal }).height(32)
            .fontSize(META.fontSize).padding({ left: 0, right: 4 })
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .onClick(() => this.onRewind(this.row.value.itemId!))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width(this.row.value.role === 'user' ? undefined : '100%')
      .constraintSize({ maxWidth: this.row.value.role === 'user' ? '85%' : '100%' })
      .padding(this.row.value.role === 'user' ? { left: 14, right: 14, top: 10, bottom: 10 } : 0)
      .borderRadius(this.row.value.role === 'user' ? RADIUS.bubble : 0)
      .backgroundColor(this.row.value.role === 'user' ? $r('app.color.orca_chat_user_surface') : Color.Transparent)
      .border(this.row.value.role === 'user' ? { width: 0.5, color: $r('app.color.orca_chat_user_border') } : { width: 0 })
    }.width('100%').constraintSize({ maxWidth: 780 })
      .margin({ top: this.row.value.gap })
      .justifyContent(this.row.value.role === 'user' ? FlexAlign.End : FlexAlign.Start)
  }

  build() {
    if (this.row.value.mail) {
      ChatMailRow({ row: this.row, conversation: this.conversation, disclosures: this.disclosures,
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
        canOpenItem: this.canOpenItem, onOpenItem: this.onOpenItem })
    } else if (this.row.value.activities) {
      ChatActivity({ row: this.row, conversation: this.conversation, disclosures: this.disclosures,
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
    } else if (this.row.value.sections.length) {
      this.message()
    }
  }
}

import { DiffText, MarkdownText, copyChatText } from './ChatMarkdown';
import { UiIcon } from './IconControls';
import { DisclosureState } from './models/DetailState';
import { DataRow } from './models/KeyedDataSource';
import { ChatSection } from './models/ChatMarkdown';
import { ActivityEntry, TranscriptMessage, activityHeader } from './models/ChatTranscript';
import { DisclosureArrow, actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { DISCLOSURE_GAP } from './models/UiPolish';
import { CHIP_RADIUS } from './theme/Theme';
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

  private glyph(): Resource {
    switch (this.section.kind) {
      case 'tool': return $r('sys.symbol.gearshape');
      case 'reasoning': return $r('sys.symbol.lightbulb');
      case 'diff': return $r('sys.symbol.code_slash');
      case 'permission': return $r('sys.symbol.lock');
      case 'attachment': return this.section.image ? $r('sys.symbol.picture') : $r('sys.symbol.paperclip');
      default: return $r('sys.symbol.doc');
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
      }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
    } else if (section.detail.trim() || !this.details.length) {
      Text(section.detail.trim() || localized($r('app.string.chat_no_details')))
        .fontSize(13).lineHeight('20fp').fontColor($r('app.color.orca_muted'))
        .fontFamily(section.kind === 'tool' ? 'monospace' : 'sans-serif')
        .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
        .wordBreak(WordBreak.BREAK_ALL).width('100%')
        .padding({ left: 12, right: 12, bottom: 12 })
    }
  }

  build() {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          SymbolGlyph(this.glyph()).fontSize(17).fontColor([this.section.kind === 'permission' ?
            $r('app.color.orca_warning') : $r('app.color.orca_muted')])
          Text(this.section.title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          Text(this.section.summary).fontSize(12).fontColor($r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          DisclosureArrow({ expanded: this.expanded })
        }.width('100%')
      }.width('100%').constraintSize({ minHeight: 40 }).padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        .accessibilityText(this.section.title + '，' + this.section.summary + (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
        ' · ' + localized($r('app.string.chat_expand'))))
        .onClick(() => {
          this.expanded = !this.expanded;
          this.disclosures.setExpanded(this.disclosureKey, this.expanded);
        })
      if (this.expanded) {
        if (this.details.length) {
          ForEach(this.details.map((_detail, index) => index), (index: number) => {
            this.content(this.details[index])
          }, (index: number) => index.toString())
        } else {
          this.content(this.section)
        }
      }
    }.width('100%').constraintSize({ maxWidth: '100%' }).borderRadius(9).clip(true)
      .backgroundColor(this.section.kind === 'permission' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_raised'))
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

  private glyph(): Resource {
    switch (this.row.value.activityTitle) {
      case '文件变更': return $r('sys.symbol.code_slash');
      case '思考过程': return $r('sys.symbol.lightbulb');
      default: return $r('sys.symbol.gearshape');
    }
  }

  build() {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          SymbolGlyph(this.glyph()).fontSize(15).fontColor([$r('app.color.orca_muted')])
          Text(this.row.value.activityTitle ?? '').fontSize(13).fontColor($r('app.color.orca_muted')).maxLines(1)
          Text(this.row.value.activitySummary ?? '').fontSize(12).fontColor($r('app.color.orca_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          DisclosureArrow({ expanded: this.expanded })
        }.width('100%').padding({ left: 10, right: 10 })
      }.width('100%').constraintSize({ minHeight: 40 }).padding(0).borderRadius(8)
        .backgroundColor($r('app.color.orca_chat_composer')).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .accessibilityText((this.row.value.activityTitle ?? '') + '，' + (this.row.value.activitySummary ?? '') +
          (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
        ' · ' + localized($r('app.string.chat_expand'))))
        .onClick(() => {
          this.expanded = !this.expanded;
          this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
        })
      if (this.expanded) {
        Scroll() {
          Column({ space: 3 }) {
            ForEach(this.row.value.activities ?? [], (entry: ActivityEntry) => {
              ChatDisclosure({ section: activityHeader(entry), details: entry.sections,
                disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
                canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
                disclosureKey: JSON.stringify([this.conversation, entry.key, 'activity-entry']) })
            }, (entry: ActivityEntry) => entry.key)
          }.width('100%').padding({ left: 6, right: 6, top: 4 })
        }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 248 })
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
      case 'working': return $r('app.color.orca_accent');
      case 'needs_you':
      case 'waiting': return $r('app.color.orca_warning');
      case 'done': return $r('app.color.orca_online');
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
          Blank().width(6).height(6).borderRadius(3).backgroundColor(this.itemDotColor(summary.status)).flexShrink(0)
          Text(this.itemCapsuleLabel(summary)).fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (summary.action) {
            Text(summary.action).fontSize(11).fontColor($r('app.color.orca_muted')).maxLines(1).flexShrink(0)
          }
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(12).fontColor([$r('app.color.orca_muted')])
            .flexShrink(0).accessibilityLevel('no')
        }.width('100%').alignItems(VerticalAlign.Center)
      }.layoutWeight(1).constraintSize({ minWidth: 0, minHeight: 34 })
        .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        .borderRadius(CHIP_RADIUS)
        .backgroundColor($r('app.color.orca_raised'))
        .border({ width: 0.5, color: $r('app.color.orca_outline') })
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        .accessibilityText([summary.action, this.itemCapsuleLabel(summary), localized($r('app.string.bot_items'))]
          .filter(part => part).join('，'))
        .onClick(() => this.onOpenItem(summary.number, this.row.value.mail?.itemEventId))
      if (this.row.value.mail?.detail || (this.row.value.activities?.length ?? 0) > 0) {
        Button({ type: ButtonType.Normal }) {
          DisclosureArrow({ expanded: this.expanded })
        }.width(32).height(34).padding(0).borderRadius(8).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .accessibilityText(this.expanded ? localized($r('app.string.chat_collapse_collab')) :
            localized($r('app.string.chat_expand_collab')))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
          })
      }
    }.width('100%').padding({ left: 6, right: 4, top: 2, bottom: 2 }).alignItems(VerticalAlign.Center)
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
              Text(this.row.value.mail?.sender ?? '').fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.row.value.mail?.subject ?? '').fontSize(13).fontColor($r('app.color.orca_muted'))
                .maxLines(this.row.value.mail?.icon === 'items' ? 2 : 1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
            if (this.timeLabel()) {
              Text(this.timeLabel()).fontSize(11).fontColor($r('app.color.orca_muted')).maxLines(1)
            }
            DisclosureArrow({ expanded: this.expanded })
          }.width('100%')
        }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10, top: 5, bottom: 5 })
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
          Column({ space: 4 }) {
            Text(this.row.value.mail?.detail ?? '').fontSize(13).lineHeight('20fp')
              .wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.orca_ink')).width('100%')
              .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
            ForEach(this.row.value.activities ?? [], (entry: ActivityEntry) => {
              ChatDisclosure({ section: activityHeader(entry), details: entry.sections,
                disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
                canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
                disclosureKey: JSON.stringify([this.disclosureKey(), entry.key]) })
            }, (entry: ActivityEntry) => entry.key)
          }.width('100%').padding({ left: 10, right: 10, bottom: 8 })
        }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 248 })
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
            MarkdownText({ source: this.row.value.sections[index].detail, messageCopy: this.copyAt(index) })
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
          Button(localized($r('app.string.agent22_rewind_action')), { type: ButtonType.Normal }).height(38).fontSize(12)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .onClick(() => this.onRewind(this.row.value.itemId!))
        }
      }.alignItems(HorizontalAlign.Start).width(this.row.value.role === 'user' ? '86%' : '100%')
        .constraintSize({ maxWidth: '100%' })
        .padding(this.row.value.role === 'user' ? { left: 14, right: 14, top: 10, bottom: 2 } : 0)
        .borderRadius(16)
        .backgroundColor(this.row.value.role === 'user' ? $r('app.color.orca_chat_user') : Color.Transparent)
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

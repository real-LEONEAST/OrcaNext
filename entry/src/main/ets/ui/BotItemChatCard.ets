import { BotItemSummary } from '../rpc/BotItemMail';
import { botAttachmentImages, extractBotItemAttachments } from '../rpc/BotItemAttachments';
import { botItemStatusLabel } from '../rpc/BotRpc';
import type { ChatMediaRef } from '../rpc/ChatMedia';
import { BotAttachmentLink } from './BotItemAttachments';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { DisclosureState } from './models/DetailState';
import { localized } from './models/Localized';
import { RADIUS } from './theme/Theme';
import { CHAT_META, CHAT_ROW, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

export type OpenChatItem = (itemNumber?: number, itemEventId?: string, uid?: string, ownerBotId?: string,
  questionId?: string) => void;

@Component
export struct BotItemChatCard {
  @Require @Prop summary: BotItemSummary = { title: '', action: '' };
  @Prop fallbackDetail: string = '';
  @Prop itemEventId?: string = undefined;
  @Prop canOpenItem: boolean = false;
  @Prop canOpenMedia?: boolean = false;
  onMedia?: (media: ChatMediaRef) => void;
  onOpenItem: OpenChatItem = () => {};
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop disclosureKey: string = '';
  @State private expanded: boolean = false;

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey);
  }

  private canNavigate(): boolean {
    return this.canOpenItem && (!!this.summary.uid || (this.summary.number ?? 0) > 0);
  }

  private attachments(): ChatMediaRef[] {
    const media = new Map<string, ChatMediaRef>();
    for (const entry of this.summary.entries ?? []) {
      if (entry.event !== 'commented') continue;
      for (const file of extractBotItemAttachments(entry.text ?? '').files) {
        media.set(file.path, { kind: 'file', source: file.path, title: file.name });
      }
      for (const picture of botAttachmentImages(entry.images)) {
        media.set(picture.path, { kind: 'image', source: picture.path, title: picture.name });
      }
    }
    return Array.from(media.values());
  }

  private statusGlyph(): Resource {
    switch (this.summary.status) {
      case 'working': return $r('app.media.ui_activity');
      case 'done': return $r('app.media.ui_check_circle');
      case 'canceled': return $r('app.media.ui_x');
      case 'waiting': return $r('app.media.ui_pause');
      case 'needs_you': return $r('app.media.ui_help_circle');
      default: return this.summary.questionText ? $r('app.media.ui_help_circle') : $r('app.media.ui_clipboard_list');
    }
  }

  private statusTint(): Resource {
    switch (this.summary.status) {
      case 'working': return $r('app.color.orca_status_working');
      case 'done': return $r('app.color.orca_status_done');
      case 'needs_you':
      case 'waiting': return $r('app.color.orca_warning');
      default: return $r('app.color.orca_secondary');
    }
  }

  private label(): string {
    return [this.summary.number !== undefined ? '#' + this.summary.number.toString() : '', this.summary.title,
      this.summary.action, this.summary.status ? botItemStatusLabel(this.summary.status) : '',
      this.summary.questionText].filter(value => value).join('，');
  }

  @Builder
  disclosure() {
    UiIcon({ glyph: $r('app.media.ui_chevron_down'), iconSize: 16, tint: $r('app.color.orca_secondary') })
      .rotate({ angle: this.expanded ? 180 : 0 })
  }

  @Builder
  content() {
    Column({ space: 4 }) {
      Text() {
        if (this.summary.number !== undefined) {
          Span('#' + this.summary.number.toString() + '  ').fontColor($r('app.color.orca_muted'))
            .fontSize(CHAT_META.fontSize)
        }
        Span(this.summary.title || localized($r('app.string.bot_items'))).fontColor($r('app.color.orca_ink'))
          .fontWeight(FontWeight.Medium)
      }.fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW)).fontFeature(TABULAR_NUMS_FEATURE)
        .width('100%').textAlign(TextAlign.Start).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 4 }) {
        Text(this.summary.action).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
          .fontColor($r('app.color.orca_secondary')).textAlign(TextAlign.Start).flexShrink(1)
        if (this.canNavigate()) {
          this.disclosure()
        }
      }.constraintSize({ maxWidth: '100%' })
      if (this.summary.questionText) {
        Text(this.summary.questionText).fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
          .fontColor($r('app.color.orca_chat_ink')).width('100%').textAlign(TextAlign.Start)
          .wordBreak(WordBreak.BREAK_ALL)
      }
    }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            UiIcon({ glyph: this.statusGlyph(), iconSize: 20, tint: this.statusTint() })
            this.content()
            if (!this.canNavigate()) {
              this.disclosure()
            }
          }.width('100%').alignItems(VerticalAlign.Top)
        }.layoutWeight(1).constraintSize({ minWidth: 0, minHeight: 48 })
          .padding({ left: 12, right: this.canNavigate() ? 0 : 12, top: 10, bottom: 10 })
          .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .accessibilityText(this.label() + '，' + (this.expanded ? localized($r('app.string.chat_collapse')) :
            localized($r('app.string.chat_expand'))))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey, this.expanded);
          })
        if (this.canNavigate()) {
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_secondary') })
          }.width(44).height(48).padding({ left: 16, right: 12 }).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .accessibilityText(localized($r('app.string.bot_items')) + '，' + this.label())
            .onClick(() => {
              if (this.canNavigate()) {
                this.onOpenItem(this.summary.number, this.summary.itemEventId ?? this.itemEventId,
                  this.summary.uid, this.summary.ownerBotId, this.summary.questionId);
              }
            })
        }
      }.width('100%').constraintSize({ minHeight: 48 })
      ForEach(this.attachments(), (media: ChatMediaRef) => {
        BotAttachmentLink({ name: media.title, available: !!this.canOpenMedia && !!this.onMedia,
          open: () => {
            if (this.canOpenMedia && this.summary.entries?.length) this.onMedia?.(media);
          }
        }).padding({ left: 40, right: 12 })
      }, (media: ChatMediaRef) => media.kind + '/' + media.source)
      if (this.expanded) {
        Scroll() {
          Text(this.summary.detail || this.fallbackDetail || this.label())
            .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META)).fontColor($r('app.color.orca_chat_ink'))
            .wordBreak(WordBreak.BREAK_ALL).textAlign(TextAlign.Start).width('100%')
            .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
        }.width('100%').constraintSize({ maxHeight: 248 }).padding({ left: 40, right: 12, bottom: 10 })
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      }
    }.width('100%')
  }
}

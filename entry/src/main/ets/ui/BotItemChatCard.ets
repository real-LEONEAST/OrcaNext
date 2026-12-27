import { OrcaClientService } from '../app/OrcaClientService';
import { BotItemSummary, itemUpdateKind, pendingItemQuestion } from '../rpc/BotItemMail';
import { botItemGlyph, botItemTint } from './BotItemIcon';
import { botAttachmentImages, extractBotItemAttachments } from '../rpc/BotItemAttachments';
import { chatItemBody, itemStatusText } from './models/BotItemActivity';
import type { ChatMediaRef } from '../rpc/ChatMedia';
import { BotAttachmentLink } from './BotItemAttachments';
import { BotItemDecisionCard } from './BotItemDecisionCard';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { CompactStatusRow, CompactStatusTone } from './primitives/CompactStatusRow';
import { compactItemKind } from './models/BotTurnEffects';
import { askCards, BotAskCard, BotAskState, botAskSession, canReadInlineAsk, inlineAskMatches, openAskSource } from './models/BotAskSession';
import { BotDecisionSet } from './models/BotItemDecisions';
import { DisclosureState } from './models/DetailState';
import { localized } from './models/Localized';
import { friendlyError, sendError } from './models/Presentation';
import { RADIUS } from './theme/Theme';
import { CHAT_META, CHAT_ROW, TABULAR_NUMS_FEATURE, lineHeightFp } from './theme/Typography';

export type OpenChatItem = (itemNumber?: number, itemEventId?: string, uid?: string, ownerBotId?: string,
  questionId?: string) => void;

@Component
export struct BotItemChatCard {
  @Require @Prop @Watch('summaryChanged') summary: BotItemSummary = { title: '', action: '' };
  @Prop fallbackDetail: string = '';
  @Prop byBot: boolean = false;
  @Prop itemEventId?: string = undefined;
  @Prop @Watch('syncAsk') canOpenItem: boolean = false;
  @Prop canOpenMedia?: boolean = false;
  onMedia?: (media: ChatMediaRef) => void;
  onOpenItem: OpenChatItem = () => {};
  service?: OrcaClientService;
  @Prop @Watch('syncAsk') hostId: string = '';
  @Prop @Watch('syncAsk') botId: string = '';
  @Prop @Watch('syncAsk') sessionId: string = '';
  @Prop @Watch('syncAsk') connectionEpoch: number = 0;
  @Prop @Watch('syncAsk') caps: string[] = [];
  @Prop @Watch('syncAsk') canAnswer: boolean = false;
  onItemsChanged?: () => void;
  onSourceChat?: (chatId: string) => void;
  @BuilderParam foldedActivity: () => void = this.emptyActivity;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop disclosureKey: string = '';
  @State private expanded: boolean = false;
  @State private originalOpen: boolean = false;
  @State private answers?: BotAskState = undefined;
  @State private resolved: boolean = false;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private hasMedia: boolean = false;
  private visible = false;
  private generation = 0;

  @Builder
  emptyActivity() {
  }

  aboutToAppear(): void {
    this.hasMedia = this.attachments().length > 0;
    this.expanded = this.disclosures.isExpanded(this.disclosureKey);
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.generation++;
  }

  private canRead(): boolean {
    return this.canOpenItem && canReadInlineAsk(this.summary, this.hostId, this.botId, this.sessionId,
      this.connectionEpoch, this.caps, this.canAnswer, this.service);
  }

  private summaryChanged(): void {
    this.originalOpen = false;
    this.hasMedia = this.attachments().length > 0;
    this.syncAsk();
  }

  private syncAsk(): void {
    const token = ++this.generation;
    this.answers = undefined;
    this.resolved = false;
    this.problem = '';
    this.loading = false;
    // A row can receive multiple identity and connection props in the same update.
    if (this.visible) {
      Promise.resolve().then(() => {
        if (this.visible && this.generation === token) this.loadAsk();
      });
    }
  }

  private async loadAsk(source: boolean = false, notice: string = ''): Promise<void> {
    if (this.loading || !this.canRead()) return;
    if (source && !this.onSourceChat) {
      this.openDetails();
      return;
    }
    const uid = this.summary.uid!;
    const token = ++this.generation;
    const session = botAskSession(this.hostId, this.botId);
    const current = (): boolean => token === this.generation && this.canRead();
    this.loading = true;
    this.problem = notice;
    try {
      const result = await session.read(uid, this.service!.rpcFor(this.hostId), current);
      if (!current()) return;
      this.resolved = result?.kind === 'ready' || result?.kind === 'closed';
      this.answers = inlineAskMatches(this.summary, result?.ask) ? session.state(uid) : undefined;
      if (source) {
        openAskSource(result?.item, this.onSourceChat, () => this.openDetails());
      }
    } catch (error) {
      if (current()) {
        this.problem = friendlyError(error as Error, localized($r('app.string.bot_item_open_failed')));
        if (source) this.openDetails();
      }
    } finally {
      if (token === this.generation) this.loading = false;
    }
  }

  private async submit(ask: BotDecisionSet): Promise<void> {
    if (this.loading || this.answers?.ask !== ask || !this.canRead() || !inlineAskMatches(this.summary, ask)) {
      return;
    }
    const token = this.generation;
    const current = (): boolean => token === this.generation && this.canRead();
    const session = botAskSession(this.hostId, this.botId);
    const changed = this.onItemsChanged;
    this.problem = '';
    try {
      const result = await session.send(ask, this.caps, this.service!.rpcFor(this.hostId), current);
      if (!current()) return;
      if (result === 'sent') {
        changed?.();
        if (current()) await this.loadAsk();
      } else if (result === 'changed') {
        await this.loadAsk(false, localized($r('app.string.bot_ask_changed')));
      } else if (result === 'unconfirmed') {
        this.problem = localized($r('app.string.bot_ask_unconfirmed'));
      }
    } catch (error) {
      if (current()) this.problem = sendError(error as Error, localized($r('app.string.bot_item_rejected')));
    }
  }

  private openDetails(): void {
    if (this.canNavigate()) {
      this.onOpenItem(this.summary.number, this.summary.itemEventId ?? this.itemEventId,
        this.summary.uid, this.summary.ownerBotId, this.summary.questionId);
    }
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

  private prominent(): boolean {
    return this.hasMedia || (pendingItemQuestion(this.summary) && (!this.resolved || !!this.answers?.ask));
  }

  private showAnswer(): boolean {
    return this.resolved && this.canRead() && inlineAskMatches(this.summary, this.answers?.ask);
  }

  private statusGlyph(): Resource {
    return botItemGlyph(itemUpdateKind(this.summary));
  }

  private statusTint(): Resource {
    return botItemTint(itemUpdateKind(this.summary));
  }

  private compactAction(): string {
    switch (compactItemKind(this.summary)) {
      case 'done': return localized($r('app.string.chat_compact_item_completed'));
      case 'added': return localized($r('app.string.chat_compact_item_added'));
      case 'commented':
        return this.byBot ? localized($r('app.string.chat_compact_item_commented')) : localized($r('app.string.mail_commented'));
      case 'answered': return localized($r('app.string.mail_answered'));
      case 'edited': return localized($r('app.string.mail_updated'));
      case 'linked': return localized($r('app.string.mail_linked'));
      case 'working':
      case 'canceled':
      case 'waiting':
      case 'planned': return itemStatusText(this.summary.status ?? '');
      default: return this.summary.action;
    }
  }

  private tone(): CompactStatusTone {
    switch (compactItemKind(this.summary)) {
      case 'done': return 'done';
      case 'needs_you': return 'question';
      case 'working': return 'working';
      default: return 'neutral';
    }
  }

  private label(): string {
    return [this.summary.number !== undefined ? '#' + this.summary.number.toString() : '', this.summary.title,
      this.summary.action, this.summary.status ? itemStatusText(this.summary.status) : ''].filter(value => value).join('，');
  }

  private original(): string {
    const entry = this.summary.entries?.find(note => note.uid === this.summary.uid && note.event === 'commented' &&
      !!this.summary.questionId && note.question?.id === this.summary.questionId);
    return extractBotItemAttachments(entry?.text || this.summary.questionText || '').cleanText;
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
    }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) {
          if (this.prominent()) {
            Row({ space: 8 }) {
              UiIcon({ glyph: this.statusGlyph(), iconSize: 20, tint: this.statusTint() })
              this.content()
              if (!this.canNavigate()) {
                this.disclosure()
              }
            }.width('100%').alignItems(VerticalAlign.Top)
          } else {
            CompactStatusRow({
              iconGlyph: compactItemKind(this.summary) === 'added' ? $r('app.media.ui_plus') : this.statusGlyph(),
              iconSize: this.tone() === 'done' ? 14 : 16, tone: this.tone(),
              title: this.summary.title || localized($r('app.string.bot_items')),
              suffix: this.compactAction() ? '· ' + this.compactAction() : '',
              interactive: true, expanded: this.expanded, showChevron: true
            })
          }
        }.layoutWeight(1).constraintSize({ minWidth: 0, minHeight: this.prominent() ? 48 : 32 })
          .borderRadius(RADIUS.control)
          .padding(this.prominent() ? { left: 12, right: this.canNavigate() ? 0 : 12, top: 10, bottom: 10 } :
            { left: 8, right: 8, top: 0, bottom: 0 })
          .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
          .accessibilityText(this.label() + '，' + (this.expanded ? localized($r('app.string.chat_collapse')) :
            localized($r('app.string.chat_expand'))))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey, this.expanded);
            if (this.expanded) this.loadAsk();
          })
        if (this.prominent() && this.canNavigate()) {
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 16, tint: $r('app.color.orca_secondary') })
          }.width(44).height(48).padding({ left: 16, right: 12 }).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
            .accessibilityText(localized($r('app.string.bot_items')) + '，' + this.label())
            .onClick(() => this.openDetails())
        }
      }.width('100%')
      ForEach(this.attachments(), (media: ChatMediaRef) => {
        BotAttachmentLink({ name: media.title, available: !!this.canOpenMedia && !!this.onMedia,
          open: () => {
            if (this.canOpenMedia && this.summary.entries?.length) this.onMedia?.(media);
          }
        }).padding({ left: 40, right: 12 })
      }, (media: ChatMediaRef) => media.kind + '/' + media.source)
      if (this.showAnswer() || (this.expanded && this.resolved && this.canRead())) {
        Column({ space: 6 }) {
          ForEach(this.showAnswer() ? askCards(this.answers, this.hostId, this.botId, this.summary.uid) : [],
            (card: BotAskCard) => {
              BotItemDecisionCard({
                ask: card.ask, hostId: this.hostId, caps: this.caps, answers: card.answers,
                available: !this.loading, isCurrent: () => this.visible && !this.loading &&
                  this.answers === card.answers && this.showAnswer(),
                onSubmit: (ask: BotDecisionSet) => this.submit(ask)
              })
            }, (card: BotAskCard) => card.key)
          if (!this.showAnswer() && this.expanded && !this.loading) {
            Text($r('app.string.bot_ask_expired')).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_secondary'))
          }
          Button(localized($r('app.string.bot_ask_source')), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_ink'))
            .enabled(!this.loading && !this.answers?.busy).focusBox(actionFocus()).onClick(() => this.loadAsk(true))
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 12, right: 12, bottom: 6 })
      }
      if (pendingItemQuestion(this.summary) && !this.resolved) {
        if (this.loading) {
          Text($r('app.string.bot_ask_loading')).fontSize(CHAT_META.fontSize)
            .fontColor($r('app.color.orca_secondary')).padding({ bottom: 10 })
        } else if (this.canNavigate()) {
          Row() {
            Button($r('app.string.bot_ask_details'), { type: ButtonType.Normal })
              .layoutWeight(1).constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).clip(true)
              .fontSize(CHAT_ROW.fontSize).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(() => this.openDetails())
            if (this.canRead()) {
              Button($r('app.string.action_retry'), { type: ButtonType.Normal })
                .height(44).borderRadius(RADIUS.control).clip(true).fontSize(CHAT_ROW.fontSize)
                .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                .focusBox(actionFocus()).onClick(() => this.loadAsk())
            }
          }.width('100%').padding({ left: 8, right: 8, bottom: 6 })
        }
      }
      if (this.problem) {
        Text(this.problem).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_warning'))
          .width('100%').padding({ left: 12, right: 12, bottom: 10 })
      }
      if (this.expanded) {
        Scroll() {
          Column({ space: 6 }) {
            if (!this.prominent() && this.canNavigate()) {
              Button([this.summary.number !== undefined ? '#' + this.summary.number.toString() : '',
                localized($r('app.string.bot_ask_details'))].filter(part => part).join(' · '), { type: ButtonType.Normal })
                .constraintSize({ minHeight: 40 }).borderRadius(RADIUS.control)
                .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
                .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(() => this.openDetails())
            }
            if (this.summary.questionText && !this.showAnswer()) {
              Button(this.originalOpen ? $r('app.string.chat_collapse') : $r('app.string.item_ui_original'),
                { type: ButtonType.Normal })
                .constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
                .fontColor($r('app.color.orca_accent')).focusBox(actionFocus()).onClick(() => {
                  this.originalOpen = !this.originalOpen;
                })
              if (this.originalOpen) {
                Text(this.original()).fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
                  .fontColor($r('app.color.orca_chat_ink')).width('100%').textAlign(TextAlign.Start)
                  .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
              }
            }
            if (chatItemBody(this.summary, this.fallbackDetail)) {
              Text(chatItemBody(this.summary, this.fallbackDetail))
                .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META)).fontColor($r('app.color.orca_chat_ink'))
                .wordBreak(WordBreak.BREAK_ALL).textAlign(TextAlign.Start).width('100%')
                .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
            }
            this.foldedActivity()
          }.width('100%')
        }.width('100%').constraintSize({ maxHeight: 248 }).padding({ left: 40, right: 12, bottom: 10 })
          .scrollBar(BarState.Off)
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      }
    }.width('100%')
      .backgroundColor(this.prominent() ? $r('app.color.orca_raised') : Color.Transparent)
      .borderRadius(RADIUS.control).clip(true)
      .onVisibleAreaChange([0], (visible: boolean) => {
        this.visible = visible;
        if (visible) {
          this.loadAsk();
        } else {
          this.generation++;
          this.loading = false;
        }
      })
  }
}

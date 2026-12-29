import { photoGallery, PhotoGallery, photoLayout, PhotoLayout } from './models/PhotoLayout';
import { image } from '@kit.ImageKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import { DiffText, MarkdownText, copyChatText } from './ChatMarkdown';
import { desktopTitleDevice } from './theme/WindowLayout';
import { ChatImageReads } from './models/ChatImageReads';
import { ChatImageThumbnail } from './ChatMediaSheet';
import { UiIcon } from './IconControls';
import { CompactStatusRow, CompactStatusTone } from './primitives/CompactStatusRow';
import { HarnessIcon } from './primitives/HarnessIcon';
import { DisclosureState } from './models/DetailState';
import { DataRow } from './models/KeyedDataSource';
import { ChatMediaRef, ChatSection } from './models/ChatMarkdown';
import { TranscriptMessage, activityHeader, automationRowKey } from './models/ChatTranscript';
import { AutomationRunRow } from './AutomationRunRow';
import { automationDisclosureKey } from './models/AutomationMessage';
import { DisclosureArrow, actionFocus } from './Chrome';
import { localized, localizedArgs } from './models/Localized';
import { DISCLOSURE_GAP } from './models/UiPolish';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS, SPACING } from './theme/Theme';
import {
  CHAT_META, CHAT_ROW, CODE_DENSE, META, MONO_FONT_FAMILY, TABULAR_NUMS_FEATURE, lineHeightFp
} from './theme/Typography';
import { workspacePath } from '../rpc/WorkspaceRpc';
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
  @Prop @Watch('revealPatch') reviewPatch: boolean = false;
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @State private expanded: boolean = false;

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey) || this.reviewPatch;
  }

  private revealPatch(): void {
    if (this.reviewPatch) this.expanded = true;
  }

  private compact(): boolean {
    return this.section.kind === 'tool' || this.section.kind === 'diff' || this.section.kind === 'reasoning';
  }

  private title(): string {
    if (this.section.kind === 'tool') return this.section.toolName || localized($r('app.string.session_group_tools'));
    const title = this.section.kind === 'reasoning' ? localized($r('app.string.chat_thinking')) :
      this.section.kind === 'diff' ? localized($r('app.string.chat_files_changed')) : this.section.title;
    return this.section.summary ? title + ' · ' + this.section.summary.replace(/\s+/g, ' ') : title;
  }

  private status(): string {
    if (this.section.kind !== 'tool') return '';
    switch (this.section.toolStatus) {
      case '已完成': return localized($r('app.string.chat_compact_done'));
      case '运行中': return localized($r('app.string.session_state_working'));
      case '出错': return localized($r('app.string.session_state_failed'));
      case '已中断': return localized($r('app.string.chat_compact_interrupted'));
      default: return localized($r('app.string.chat_compact_tool_result'));
    }
  }

  private tone(): CompactStatusTone {
    switch (this.section.toolStatus) {
      case '已完成': return 'done';
      case '运行中': return 'working';
      case '出错':
      case '已中断': return 'danger';
      default: return 'neutral';
    }
  }

  private iconGlyph(): Resource {
    switch (this.section.kind) {
      case 'tool':
        if (this.tone() === 'done') return $r('app.media.ui_check_circle');
        if (this.tone() === 'working') return $r('app.media.ui_progress_ring');
        if (this.tone() === 'danger') return $r('app.media.ui_x_circle');
        return $r('app.media.ui_wrench');
      case 'reasoning': return $r('app.media.ui_sparkles');
      case 'diff': return $r('app.media.ui_file_text');
      case 'permission': return $r('app.media.ui_shield_alert');
      case 'attachment': return $r('app.media.ui_layers');
      default: return $r('app.media.ui_file_text');
    }
  }

  private hasContent(): boolean {
    return !this.compact() || !!this.section.detail.trim() ||
      this.details.some(section => !!section.detail.trim() || !!section.media);
  }

  private toolParts(detail: string): string[] {
    return detail.trim().split(/\n{2,}/).map(part => part.trim()).filter(part => part.length > 0);
  }

  private toggle(): void {
    this.expanded = !this.expanded;
    this.disclosures.setExpanded(this.disclosureKey, this.expanded);
  }

  private copyDetail(): void {
    copyChatText(this.getUIContext(), this.section.detail.trim());
  }

  @Builder
  compactHeader(interactive: boolean) {
    CompactStatusRow({
      iconGlyph: this.iconGlyph(), title: this.title(), suffix: this.status() ? '· ' + this.status() : '',
      interactive, showChevron: interactive, expanded: this.expanded, tone: this.tone(), prominentTitle: false
    })
  }

  @Builder
  mediaEntry(section: ChatSection) {
    if (section.media && section.media.kind !== 'image' && this.canOpenMedia) {
      Button(section.media.kind === 'visual' ? localized($r('app.string.agent22_media_open_visual')) :
        section.media.title, { type: ButtonType.Normal })
        .constraintSize({ minHeight: 40 }).padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_ink'))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .margin({ left: 4, bottom: 2 })
        .onClick(() => this.onMedia(section.media!))
    }
  }

  @Builder
  content(section: ChatSection) {
    this.mediaEntry(section)
    if (section.kind === 'diff') {
      DiffText({ text: section.detail })
      if (this.canOpenDiff && workspacePath(section.summary)) {
        Button(localized($r('app.string.chat_view_changes')), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 40 }).padding({ left: 10, right: 10 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_accent'))
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .margin({ left: 4, bottom: 6 })
          .onClick(() => this.onDiff(section.summary))
      }
    } else if (section.kind === 'reasoning' && section.detail.trim()) {
      Column() {
        MarkdownText({ source: section.detail })
      }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 10 })
    } else if (section.kind === 'tool' && section.detail.trim()) {
      Column({ space: 8 }) {
        ForEach(this.toolParts(section.detail), (part: string, index: number) => {
          Column({ space: 2 }) {
            if (this.toolParts(section.detail).length > 1) {
              Text(index === 0 ? localized($r('app.string.chat_input_command')) :
                localized($r('app.string.chat_compact_tool_result')))
                .fontSize(META.fontSize).lineHeight(lineHeightFp(META))
                .fontColor($r('app.color.orca_muted')).width('100%')
            }
            Text(part)
              .fontSize(CODE_DENSE.fontSize).lineHeight(lineHeightFp(CODE_DENSE)).fontColor($r('app.color.orca_secondary'))
              .fontFamily(MONO_FONT_FAMILY)
              .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
              .wordBreak(WordBreak.BREAK_ALL).width('100%')
          }.width('100%').alignItems(HorizontalAlign.Start)
        }, (part: string, index: number) => index.toString() + ':' + part.length.toString())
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
      if (!this.hasContent()) {
        Row() {
          this.compactHeader(false)
        }.width('100%').constraintSize({ minHeight: 36 })
          .padding({ left: SPACING.sm, right: SPACING.sm, top: 2, bottom: 2 })
          .alignItems(VerticalAlign.Center)
      } else if (this.compact()) {
        Row({ space: 2 }) {
          Button({ type: ButtonType.Normal }) {
            this.compactHeader(true)
          }.layoutWeight(1).constraintSize({ minHeight: 36 })
            .padding({ left: SPACING.sm, right: SPACING.sm, top: 2, bottom: 2 })
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
            .accessibilityText(this.title() + '，' + this.status() + (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
            ' · ' + localized($r('app.string.chat_expand'))))
            .onClick(() => this.toggle())
          if (this.section.kind === 'tool' && this.section.detail.trim()) {
            Button({ type: ButtonType.Normal }) {
              SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(15)
                .fontColor([$r('app.color.orca_muted')])
            }.width(36).height(36).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent)
              .accessibilityText(localized($r('app.string.md_copy')))
              .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
              .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
              .onClick(() => this.copyDetail())
          }
        }.width('100%').alignItems(VerticalAlign.Center)
      } else {
        Button({ type: ButtonType.Normal }) {
          if (this.compact()) {
            this.compactHeader(true)
          } else {
            Row({ space: SPACING.sm }) {
              UiIcon({
                glyph: this.iconGlyph(), iconSize: 15,
                tint: this.section.kind === 'permission' ? $r('app.color.orca_status_question') : $r('app.color.orca_muted')
              })
              Text(this.section.summary ? this.section.title + ' · ' + this.section.summary : this.section.title)
                .fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
                .fontColor(this.section.kind === 'permission' ? $r('app.color.orca_ink') : $r('app.color.orca_secondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              DisclosureArrow({ expanded: this.expanded })
            }.width('100%').alignItems(VerticalAlign.Center)
          }
        }.width('100%').constraintSize({ minHeight: this.compact() ? 32 : 34 })
          .padding({ left: SPACING.sm, right: SPACING.sm, top: this.compact() ? 0 : 4, bottom: this.compact() ? 0 : 4 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(this.title() + '，' + this.status() + (this.expanded ? ' · ' + localized($r('app.string.chat_collapse')) :
          ' · ' + localized($r('app.string.chat_expand'))))
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey, this.expanded);
          })
      }
      if (this.expanded && this.hasContent()) {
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

  @State private dismissed: boolean = false;

  private disclosureKey(): string {
    return JSON.stringify([this.conversation, this.row.key, 'activity-group']);
  }

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey());
    this.dismissed = this.disclosures.isExpanded(this.disclosureKey() + ':dismissed');
  }

  private showDetails(): boolean {
    return this.expanded || (this.row.value.defaultExpanded === true && !this.dismissed);
  }

  private iconGlyph(): Resource {
    switch (this.row.value.activityTitle) {
      case '文件变更': return $r('app.media.ui_file_text');
      case '思考过程': return $r('app.media.ui_sparkles');
      default: return $r('app.media.ui_wrench');
    }
  }

  private title(): string {
    const value = this.row.value;
    if (value.toolCount && value.fileCount) {
      return localizedArgs($r('app.string.chat_tools_count'), value.toolCount) + ' · ' +
        localizedArgs($r('app.string.chat_changes_count'), value.fileCount);
    }
    const label = value.fileCount ? $r('app.string.chat_changes_count') :
      value.toolCount ? $r('app.string.chat_tools_count') : $r('app.string.chat_thinking_count');
    return localizedArgs(label, value.activityCount ?? 0);
  }

  private attention(): string {
    const value = this.row.value;
    const labels: string[] = [];
    if (value.runningCount) labels.push(localizedArgs($r('app.string.chat_running_count'), value.runningCount));
    if (value.failedCount) labels.push(localizedArgs($r('app.string.chat_error_count'), value.failedCount));
    return labels.length ? '· ' + labels.join(' · ') : '';
  }

  build() {
    Column({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        CompactStatusRow({
          iconGlyph: this.iconGlyph(), title: this.title(),
          suffix: this.attention(),
          tone: this.row.value.failedCount ? 'danger' : this.row.value.runningCount ? 'working' : 'neutral',
          interactive: true, showChevron: true, expanded: this.showDetails(), prominentTitle: false
        })
      }.width('100%')
        .padding({ left: SPACING.sm, right: SPACING.sm, top: 0, bottom: 0 })
        .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .accessibilityText(this.title() + ' ' + this.attention() +
          (this.showDetails() ? ' · ' + localized($r('app.string.chat_collapse')) :
        ' · ' + localized($r('app.string.chat_expand'))))
        .onClick(() => {
          this.expanded = !this.showDetails();
          this.dismissed = !this.expanded && this.row.value.defaultExpanded === true;
          this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
          this.disclosures.setExpanded(this.disclosureKey() + ':dismissed', this.dismissed);
        })
      if (this.showDetails()) {
        Scroll() {
          Column({ space: 4 }) {
            ForEach((this.row.value.activities ?? []).map((_entry, index) => index), (index: number) => {
              ChatDisclosure({ section: activityHeader(this.row.value.activities![index]), details: this.row.value.activities![index].sections,
                disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
                canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
                disclosureKey: JSON.stringify([this.conversation, this.row.value.activities![index].key, 'activity-entry']) })
            }, (index: number) => JSON.stringify([index, this.row.value.activities![index].key]))
          }.width('100%').padding({ left: 10, right: 8, top: 4, bottom: 6 })
        }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 248 })
          .scrollBar(BarState.Off)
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
  @Prop worktreeId: string = '';
  @Prop connectionEpoch: number = 0;
  @Prop online: boolean = false;
  imageReads?: ChatImageReads<image.PixelMap> = undefined;
  @Prop caps: string[] = [];
  @Prop canAnswer: boolean = false;
  onItemsChanged: () => void = () => {};
  onSourceChat: (chatId: string) => void = () => {};
  @State private expanded: boolean = false;
  @State private showSummary: boolean = false;

  private disclosureKey(): string {
    return JSON.stringify([this.conversation, this.row.key]);
  }

  aboutToAppear(): void {
    this.expanded = this.disclosures.isExpanded(this.disclosureKey());
  }

  private action(): string {
    switch (this.row.value.mail?.action) {
      case 'question': return localized($r('app.string.chat_compact_question'));
      case 'blocked': return localized($r('app.string.chat_compact_blocked'));
      case 'agent-start': return localized($r('app.string.chat_compact_started'));
      case 'agent-handoff': return localized($r('app.string.chat_compact_handoff'));
      default: return '';
    }
  }

  private suffix(): string {
    const mail = this.row.value.mail;
    if (mail?.action === 'agent-start' && mail.title !== mail.sender) return '';
    return this.action() ? '· ' + this.action() : '';
  }

  private title(): string {
    const mail = this.row.value.mail;
    return mail?.title || (mail?.icon === 'items' ? mail.subject : mail?.sender) || '';
  }

  private label(): string {
    const mail = this.row.value.mail;
    return [mail?.sender, this.title(), mail?.summary, this.action(), this.timeLabel(),
      localized(this.expanded ? $r('app.string.chat_collapse_collab') : $r('app.string.chat_expand_collab'))]
      .filter(part => part).join('，');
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
    ForEach((this.row.value.activities ?? []).map((_entry, index) => index), (index: number) => {
      ChatDisclosure({ section: activityHeader(this.row.value.activities![index]), details: this.row.value.activities![index].sections,
        disclosures: this.disclosures, canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
        canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
        disclosureKey: JSON.stringify([this.disclosureKey(), this.row.value.activities![index].key]) })
    }, (index: number) => JSON.stringify([index, this.row.value.activities![index].key]))
  }

  @Builder
  itemCards() {
    Column() {
      ForEach(this.summaries(), (summary: BotItemSummary, index: number) => {
        BotItemChatCard({ summary, disclosures: this.disclosures, byBot: this.row.value.mail?.byBot === true,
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
          CompactStatusRow({
            useIconSlot: true, title: this.title(), summary: this.showSummary ? this.row.value.mail?.summary ?? '' : '',
            suffix: this.suffix(), interactive: true, showChevron: true, expanded: this.expanded,
            tone: this.row.value.mail?.action === 'blocked' ? 'danger' :
              this.row.value.mail?.action === 'question' ? 'question' : 'neutral'
          }) {
            this.sourceMark()
          }
        }.width('100%')
          .padding({ left: SPACING.sm, right: SPACING.sm, top: 0, bottom: 0 })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(this.label())
          .onSizeChange((_, size) => {
            const ui = this.getUIContext();
            this.showSummary = ui.px2fp(ui.vp2px(Number(size.width))) >= (this.suffix() ? 380 : 280);
          })
          .onClick(() => {
            this.expanded = !this.expanded;
            this.disclosures.setExpanded(this.disclosureKey(), this.expanded);
          })
      }
      if (this.expanded && !this.summaries().length) {
        Scroll() {
          Column({ space: 6 }) {
            Text([this.row.value.mail?.sender, this.action(), this.timeLabel()].filter(part => part).join(' · '))
              .fontSize(META.fontSize).fontFeature(TABULAR_NUMS_FEATURE).fontColor($r('app.color.orca_secondary'))
              .width('100%')
            Text(this.row.value.mail?.detail ?? '').fontSize(CHAT_ROW.fontSize).lineHeight(lineHeightFp(CHAT_ROW))
              .wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.orca_chat_ink')).width('100%')
              .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
            ForEach(this.row.value.sections.map((_section, index) => index), (index: number) => {
              if (this.row.value.sections[index].media?.kind === 'image') {
                ChatImageThumbnail({ media: this.row.value.sections[index].media!, imageReads: this.imageReads,
                  hostId: this.hostId, sessionId: this.sessionId, worktreeId: this.worktreeId,
                  connectionEpoch: this.connectionEpoch, online: this.online,
                  canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
              } else {
                ChatDisclosure({ section: this.row.value.sections[index], disclosures: this.disclosures,
                  canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
                  disclosureKey: JSON.stringify([this.disclosureKey(), 'attachment', index]) })
              }
            }, (index: number) => JSON.stringify([index, this.row.value.sections[index].media]))
            this.mailActivity()
          }.width('100%').padding({ left: 10, right: 10, top: 6, bottom: 8 })
        }.width('100%').align(Alignment.Top).constraintSize({ maxHeight: 248 })
          .scrollBar(BarState.Off)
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
  onMedia: (media: ChatMediaRef, gallery?: PhotoGallery) => void = () => {};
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

  @State private expandedPhotos: string = '';

  private layoutPhotos(): PhotoLayout {
    return photoLayout(this.row.value.sections, this.row.value.role === 'user' && !this.row.value.automation);
  }

  private photoKey(): string {
    return JSON.stringify([this.conversation, this.row.key, this.layoutPhotos().photos.map(index =>
      this.row.value.sections[index].media)]);
  }

  private openPhoto(index: number, tapped: ChatMediaRef): void {
    const gallery = photoGallery(this.row.value.sections, index);
    if (!gallery || !this.canOpenMedia || !this.online) return;
    const photo = gallery.images[gallery.index];
    if (photo.source === tapped.source && photo.allowOutsideWorktree === (tapped.allowOutsideWorktree === true)) {
      this.onMedia(photo, gallery);
    }
  }

  @Builder
  userPhoto(index: number) {
    if (this.row.value.sections[index].media?.source) {
      ChatImageThumbnail({ media: this.imageMedia(index), imageReads: this.imageReads,
        hostId: this.hostId, sessionId: this.sessionId, worktreeId: this.worktreeId,
        connectionEpoch: this.connectionEpoch, online: this.online, showName: false, userPhoto: true,
        canOpenMedia: this.canOpenMedia, onMedia: (media: ChatMediaRef) => this.openPhoto(index, media) })
    } else {
      Row({ space: SPACING.xs }) {
        SymbolGlyph($r('sys.symbol.picture')).fontSize(18).fontColor([$r('app.color.orca_secondary')])
        Text($r('app.string.agent22_media_image')).fontColor($r('app.color.orca_secondary')).fontSize(13)
      }.padding(SPACING.sm)
    }
  }

  @Builder
  userPhotos(layout: PhotoLayout) {
    if (layout.photos.length === 1) {
      this.userPhoto(layout.photos[0])
    } else if (this.expandedPhotos === this.photoKey()) {
      Column({ space: SPACING.sm }) {
        ForEach(layout.photos, (index: number) => {
          this.userPhoto(index)
        }, (index: number) => JSON.stringify([this.photoKey(), index]))
        Button($r('app.string.photo_collapse'), { type: ButtonType.Capsule })
          .fontSize(13).fontColor($r('app.color.orca_secondary')).backgroundColor($r('app.color.orca_raised'))
          .onClick(() => this.expandedPhotos = '')
      }.alignItems(HorizontalAlign.End)
    } else {
      Row({ space: SPACING.sm }) {
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(layout.stack, (index: number) => {
            Column() {
              this.userPhoto(index)
            }.width('100%')
              .rotate({ angle: layout.photos.indexOf(index) * 3 })
              .offset({ x: layout.photos.indexOf(index) * 9, y: layout.photos.indexOf(index) * 5 })
          }, (index: number) => JSON.stringify([this.photoKey(), index]))
        }.constraintSize({ maxWidth: 188 }).layoutWeight(1).margin({ right: 20, bottom: 14 })
        Button(localizedArgs($r('app.string.photo_expand'), layout.photos.length), { type: ButtonType.Capsule })
          .fontSize(13).fontColor($r('app.color.orca_secondary')).backgroundColor($r('app.color.orca_raised'))
          .height(36).padding({ left: 12, right: 12 }).focusBox(actionFocus())
          .onClick(() => this.expandedPhotos = this.photoKey())
      }.alignItems(VerticalAlign.Center).constraintSize({ maxWidth: 306 }).justifyContent(FlexAlign.End)
    }
  }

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
    return !!this.row.value.copyText?.trim() || (this.canRewind && !!this.row.value.rewindItemId);
  }

  private inputLabel(): Resource {
    switch (this.row.value.inputSource) {
      case 'automation': return $r('app.string.chat_input_automation');
      case 'connector': return $r('app.string.chat_input_connector');
      case 'command': return $r('app.string.chat_input_command');
      case 'delegated': return $r('app.string.chat_input_delegated');
      default: return $r('app.string.chat_input_agent');
    }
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
    }.width('100%').alignItems(VerticalAlign.Center).padding({ top: 2 })
  }

  @Builder
  userAction(glyph: Resource, label: Resource, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph(glyph).fontSize(15).fontColor([$r('app.color.orca_muted')])
    }.width(desktopTitleDevice(deviceInfo.deviceType) ? 34 : 42)
      .height(desktopTitleDevice(deviceInfo.deviceType) ? 30 : 42)
      .padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent).opacity(0.8)
      .accessibilityText(localized(label))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .onClick(action)
  }

  @Builder
  userActionsBar() {
    Row({ space: 2 }) {
      if (this.row.value.copyText?.trim()) {
        this.userAction($r('sys.symbol.rectangle_on_rectangle'), $r('app.string.chat_copy_message'),
          () => copyChatText(this.getUIContext(), this.row.value.copyText ?? ''))
      }
      if (this.canRewind && this.row.value.rewindItemId) {
        this.userAction($r('sys.symbol.arrow_counterclockwise'), $r('app.string.agent22_rewind_action'),
          () => this.onRewind(this.row.value.rewindItemId!))
      }
    }.alignItems(VerticalAlign.Center).constraintSize({ maxWidth: '100%' }).padding({ top: 2 })
  }

  @Builder
  message() {
    Row() {
      if (this.row.value.role === 'user') {
        Column() {
          if (this.layoutPhotos().photos.length) {
            this.userPhotos(this.layoutPhotos())
          }
          if (this.layoutPhotos().content.length) {
            Column({ space: DISCLOSURE_GAP }) {
              this.messageSections()
            }
            .alignItems(HorizontalAlign.Start)
            .constraintSize({ maxWidth: '100%' })
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .backgroundColor($r('app.color.orca_chat_user_surface'))
            .border({ width: 0.5, color: $r('app.color.orca_chat_user_border') })
            .borderRadius(RADIUS.bubble)
          }
          if (this.showUserActions()) {
            this.userActionsBar()
          }
        }.width('85%').alignItems(HorizontalAlign.End)
      } else {
        Column({ space: DISCLOSURE_GAP }) {
          if (this.row.value.inputSource) {
            Text(this.inputLabel()).fontSize(META.fontSize).fontColor($r('app.color.orca_secondary'))
          }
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
    ForEach(this.layoutPhotos().content, (index: number) => {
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
      } else if (this.row.value.sections[index].media?.kind === 'image') {
        ChatImageThumbnail({ media: this.imageMedia(index), imageReads: this.imageReads,
          hostId: this.hostId, sessionId: this.sessionId, worktreeId: this.worktreeId,
          connectionEpoch: this.connectionEpoch, online: this.online,
          canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
      } else if (this.row.value.sections[index].media && this.canOpenMedia) {
        Button(this.row.value.sections[index].title + ' · ' + this.row.value.sections[index].media!.title,
          { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 44 })
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
          .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .fontSize(CHAT_ROW.fontSize).fontColor($r('app.color.orca_ink'))
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
          .accessibilityText(this.row.value.sections[index].title + ' · ' +
            this.row.value.sections[index].media!.title)
          .onClick(() => this.onMedia(this.row.value.sections[index].media!))
      } else {
        ChatDisclosure({ section: this.row.value.sections[index], disclosures: this.disclosures,
          canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
          canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
          disclosureKey: JSON.stringify([this.conversation, this.row.key, this.row.value.sections[index].kind, index]) })
      }
    }, (index: number) => JSON.stringify([index, this.row.value.sections[index].kind,
      this.row.value.sections[index].media?.kind ?? '', this.row.value.sections[index].media?.source ?? '',
      this.row.value.sections[index].media?.title ?? '',
      this.row.value.sections[index].media?.allowOutsideWorktree === true]))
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

  @Builder
  elapsedRow() {
    Row() {
      CompactStatusRow({
        useIconSlot: true, prominentTitle: false,
        title: localizedArgs($r('app.string.chat_compact_worked_seconds'),
          localizedArgs($r('app.string.chat_elapsed_seconds'), this.row.value.elapsed!.seconds!)),
        suffix: this.row.value.elapsed!.interrupted ? '· ' + localized($r('app.string.chat_compact_interrupted')) : '',
        tone: this.row.value.elapsed!.interrupted ? 'danger' : 'neutral'
      }) {
        HarnessIcon({ harness: this.row.value.elapsed!.harness ?? '', iconSize: 18, muted: true })
      }
    }.width('100%').constraintSize({ maxWidth: 780 }).padding({ left: SPACING.sm, right: SPACING.sm })
      .margin({ top: this.row.value.gap })
  }

  build() {
    if (this.row.value.elapsed) {
      this.elapsedRow()
    } else if (this.row.value.automation) {
      this.automationRow()
    } else if (this.row.value.mail) {
      ChatMailRow({ row: this.row, conversation: this.conversation, disclosures: this.disclosures,
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia,
        imageReads: this.imageReads, online: this.online, worktreeId: this.worktreeId,
        canOpenItem: this.canOpenItem, botChat: this.botChat, onOpenItem: this.onOpenItem,
        service: this.service, hostId: this.hostId, botId: this.botId, sessionId: this.sessionId,
        connectionEpoch: this.connectionEpoch, caps: this.caps, canAnswer: this.canAnswer,
        onItemsChanged: this.onItemsChanged, onSourceChat: this.onSourceChat })
    } else if (this.row.value.activities?.length === 1) {
      ChatDisclosure({ section: activityHeader(this.row.value.activities[0]),
        reviewPatch: this.row.value.reviewPatch === true,
        details: this.row.value.activities[0].sections, disclosures: this.disclosures,
        disclosureKey: JSON.stringify([this.conversation, this.row.value.activities[0].key, 'activity-entry']),
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
        .constraintSize({ maxWidth: 780 }).margin({ top: this.row.value.gap })
    } else if (this.row.value.activities) {
      ChatActivity({ row: this.row, conversation: this.conversation, disclosures: this.disclosures,
        canOpenDiff: this.canOpenDiff, onDiff: this.onDiff, canOpenMedia: this.canOpenMedia, onMedia: this.onMedia })
    } else if (this.row.value.sections.length) {
      this.message()
    }
  }
}

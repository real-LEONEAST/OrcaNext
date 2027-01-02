import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { localized } from './models/Localized';
import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { ChatImageThumbnail } from './ChatMediaSheet';
import type { ChatImageReads } from './models/ChatImageReads';
import { safeHttpUrl } from './models/Batch3Routes';
import { ChatMediaRef, DiffLine, parseDiffLines, MarkdownBlock, MarkdownSpan, MarkdownTable, MarkdownTableCell,
  markdownBlockHasText, parseMarkdown, resolveLocalImageFileLink } from './models/ChatMarkdown';
import { CodeTokenKind, SyntaxToken, highlightCode } from './models/CodeHighlight';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import {
  CHAT_BODY, CHAT_H1, CHAT_H2, CHAT_H3, CODE, CODE_DENSE, MONO_FONT_FAMILY, TypographySpec, lineHeightFp
} from './theme/Typography';

const TABLE_COL_MIN_WIDTH: number = 72;
const TABLE_COL_MAX_WIDTH: number = 260;
const TABLE_COL_IMAGE_MIN_WIDTH: number = 144;

function tableTextAlign(align: string): TextAlign {
  if (align === 'right') {
    return TextAlign.End;
  }
  if (align === 'center') {
    return TextAlign.Center;
  }
  return TextAlign.Start;
}

function estimateTextUnits(text: string): number {
  let units = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    units += code > 0x2E7F ? 1.85 : 1;
  }
  return units;
}

export function computeTableColumnWidths(table: MarkdownTable): number[] {
  const count = table.header.length;
  const widths: number[] = [];
  for (let col = 0; col < count; col++) {
    let maxUnits = 0;
    let hasImage = false;
    const headerCell = table.header[col];
    if (headerCell?.image) {
      hasImage = true;
    } else {
      maxUnits = estimateTextUnits(headerCell?.text ?? '');
    }
    for (const row of table.rows) {
      const cell = row[col];
      if (cell?.image) {
        hasImage = true;
        continue;
      }
      const units = estimateTextUnits(cell?.text ?? '');
      if (units > maxUnits) {
        maxUnits = units;
      }
    }
    const padding = col === count - 1 ? 8 : 28;
    const minWidth = hasImage ? TABLE_COL_IMAGE_MIN_WIDTH : TABLE_COL_MIN_WIDTH;
    const width = Math.max(minWidth, Math.min(TABLE_COL_MAX_WIDTH, Math.round(maxUnits * 9.5) + padding));
    widths.push(width);
  }
  return widths;
}

function headingSpec(level: number): TypographySpec {
  if (level <= 1) {
    return CHAT_H1;
  }
  if (level === 2) {
    return CHAT_H2;
  }
  return CHAT_H3;
}

function listMarkerText(marker: string, level: number): string {
  if (marker !== '•') {
    return marker;
  }
  return level >= 2 ? '◦' : '•';
}

function syntaxTokenColor(kind: CodeTokenKind): Resource {
  switch (kind) {
    case 'comment': return $r('app.color.orca_syntax_comment');
    case 'keyword': return $r('app.color.orca_syntax_keyword');
    case 'string': return $r('app.color.orca_syntax_string');
    case 'number': return $r('app.color.orca_syntax_number');
    case 'type': return $r('app.color.orca_syntax_type');
    case 'variable': return $r('app.color.orca_syntax_variable');
    case 'function': return $r('app.color.orca_syntax_function');
    case 'tag': return $r('app.color.orca_syntax_tag');
    case 'punct': return $r('app.color.orca_syntax_punct');
    default: return $r('app.color.orca_chat_ink');
  }
}

export async function copyChatText(context: UIContext, text: string): Promise<void> {
  try {
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
    context.getPromptAction().showToast({ message: localized($r('app.string.md_copied')) });
  } catch {
    context.getPromptAction().showToast({ message: localized($r('app.string.md_clipboard_failed')) });
  }
}

function openMarkdownLink(context: UIContext, rawUrl: string): void {
  const httpUrl = safeHttpUrl(rawUrl);
  if (httpUrl) {
    try {
      const host = context.getHostContext() as common.UIAbilityContext;
      const want: Want = { action: 'ohos.want.action.viewData', uri: httpUrl };
      host.startAbility(want).catch(() => {
        context.getPromptAction().showToast({ message: localized($r('app.string.about_open_failed')) });
      });
    } catch {
      context.getPromptAction().showToast({ message: localized($r('app.string.about_open_failed')) });
    }
    return;
  }
  copyChatText(context, rawUrl);
}

@Component
struct MarkdownCodeBlock {
  @Prop @Watch('tokenize') code: string = '';
  @Prop @Watch('tokenize') language: string = '';
  @Prop hasText: boolean = false;
  @State private tokens: SyntaxToken[] = [];
  @State private highlighted: boolean = false;
  @State private wrapLines: boolean = false;
  @State private copied: boolean = false;
  private copiedTimer: number = -1;

  aboutToAppear(): void {
    this.tokenize();
  }

  aboutToDisappear(): void {
    if (this.copiedTimer !== -1) {
      clearTimeout(this.copiedTimer);
      this.copiedTimer = -1;
    }
  }

  private tokenize(): void {
    const result = highlightCode(this.code, this.language);
    this.tokens = result.tokens;
    this.highlighted = result.highlighted;
  }

  private copyCode(): void {
    copyChatText(this.getUIContext(), this.code);
    this.copied = true;
    if (this.copiedTimer !== -1) {
      clearTimeout(this.copiedTimer);
    }
    this.copiedTimer = setTimeout(() => {
      this.copied = false;
      this.copiedTimer = -1;
    }, 1600);
  }

  @Builder
  codeContent() {
    if (this.highlighted && this.tokens.length > 0) {
      Text() {
        ForEach(this.tokens, (token: SyntaxToken) => {
          Span(token.text).fontColor(syntaxTokenColor(token.kind))
        }, (token: SyntaxToken, index?: number) => (index ?? 0).toString() + ':' + token.kind + ':' + token.text.length.toString())
      }
      .width(this.wrapLines ? '100%' : undefined)
      .fontSize(CODE_DENSE.fontSize)
      .lineHeight(lineHeightFp(CODE_DENSE))
      .fontFamily(MONO_FONT_FAMILY)
      .wordBreak(this.wrapLines ? WordBreak.BREAK_WORD : WordBreak.NORMAL)
      .padding({ left: 14, right: 14, top: 2, bottom: 14 })
      .copyOption(CopyOptions.LocalDevice)
      .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    } else {
      Text(this.code || ' ')
        .width(this.wrapLines ? '100%' : undefined)
        .fontSize(CODE_DENSE.fontSize)
        .lineHeight(lineHeightFp(CODE_DENSE))
        .fontFamily(MONO_FONT_FAMILY)
        .fontColor($r('app.color.orca_chat_ink'))
        .wordBreak(this.wrapLines ? WordBreak.BREAK_WORD : WordBreak.NORMAL)
        .padding({ left: 14, right: 14, top: 2, bottom: 14 })
        .copyOption(CopyOptions.LocalDevice)
        .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    }
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        Text(this.language || localized($r('app.string.md_code')))
          .fontSize(CODE_DENSE.fontSize)
          .lineHeight(lineHeightFp(CODE_DENSE))
          .fontFamily(MONO_FONT_FAMILY)
          .fontColor($r('app.color.orca_muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button({ type: ButtonType.Normal }) {
          UiIcon({
            glyph: $r('app.media.ui_corner_down_right'),
            iconSize: 15,
            tint: this.wrapLines ? $r('app.color.orca_ink') : $r('app.color.orca_muted')
          })
        }
        .width(34)
        .height(34)
        .padding(0)
        .borderRadius(RADIUS.tile)
        .backgroundColor(this.wrapLines ? $r('app.color.orca_code_inline_surface') : Color.Transparent)
        .accessibilityText(this.wrapLines ? 'Cancel wrap' : 'Wrap lines')
        .hoverEffect(HoverEffect.Highlight)
        .focusBox(actionFocus())
        .onClick(() => {
          this.wrapLines = !this.wrapLines;
        })
        if (this.hasText) {
          Button({ type: ButtonType.Normal }) {
            if (this.copied) {
              UiIcon({ glyph: $r('app.media.ui_check'), iconSize: 15, tint: $r('app.color.orca_status_done') })
            } else {
              SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(15).fontColor([$r('app.color.orca_muted')])
            }
          }
          .width(34)
          .height(34)
          .padding(0)
          .borderRadius(RADIUS.tile)
          .backgroundColor(Color.Transparent)
          .accessibilityText(this.copied ? localized($r('app.string.md_copied')) : localized($r('app.string.md_copy_code')))
          .hoverEffect(HoverEffect.Highlight)
          .focusBox(actionFocus())
          .onClick(() => this.copyCode())
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 36 })
      .padding({ left: 14, right: 6, top: 4, bottom: 2 })

      if (this.wrapLines) {
        Column() {
          this.codeContent()
        }.width('100%').alignItems(HorizontalAlign.Start)
      } else {
        Scroll() {
          this.codeContent()
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .constraintSize({ maxWidth: '100%' })
        .align(Alignment.Start)
        .clip(true)
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: '100%' })
    .backgroundColor($r('app.color.orca_code_block_surface'))
    .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
    .borderRadius(RADIUS.surface).clip(true)
  }
}

@Component
export struct MarkdownText {
  @Prop @Watch('parse') source: string = '';
  @Prop messageCopy: string = '';
  @Prop isDocumentPreview: boolean = false;
  @Prop compactWidth: boolean = false;
  imageReads?: ChatImageReads<image.PixelMap> = undefined;
  @Prop hostId: string = '';
  @Prop sessionId: string = '';
  @Prop worktreeId: string = '';
  @Prop connectionEpoch: number = 0;
  @Prop online: boolean = false;
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @Prop canOpenItem: boolean = false;
  onItem: (number: number) => void = () => {};
  onOpenFile: (url: string) => boolean = () => false;
  @State private blocks: MarkdownBlock[] = [];
  @State private tableWidths: number[][] = [];
  @State private firstContent: number = -1;

  aboutToAppear(): void {
    this.parse();
  }

  private parse(): void {
    const blocks = parseMarkdown(this.source);
    this.tableWidths = blocks.map((block: MarkdownBlock): number[] =>
      block.table ? computeTableColumnWidths(block.table) : []);
    this.firstContent = blocks.findIndex((block: MarkdownBlock): boolean =>
      block.kind !== 'hr' && markdownBlockHasText(block));
    this.blocks = blocks;
  }

  private blockGap(index: number): number {
    if (index <= 0 || index >= this.blocks.length) {
      return 0;
    }
    const prev = this.blocks[index - 1];
    const curr = this.blocks[index];
    if (curr.kind === 'heading') {
      return 14;
    }
    if (prev.kind === 'heading') {
      return 6;
    }
    if (curr.kind === 'hr' || prev.kind === 'hr') {
      return 8;
    }
    if (prev.kind === 'list' && curr.kind === 'list') {
      return curr.level > 0 || curr.level > prev.level ? 4 : 6;
    }
    return 12;
  }

  private cellImageReady(cell: MarkdownTableCell): boolean {
    return cell.image !== undefined && this.imageReads !== undefined && this.online;
  }

  private cellImage(cell: MarkdownTableCell): ChatMediaRef {
    return cell.image ?? { kind: 'image', source: '', title: '' };
  }

  private inlineCodeBackground(): ResourceColor {
    return $r('app.color.orca_code_inline_surface');
  }

  private itemAvailable(span: MarkdownSpan): boolean {
    return this.canOpenItem && this.online && !this.isDocumentPreview && !!this.hostId && !!this.sessionId &&
      Number.isSafeInteger(span.itemNumber) && (span.itemNumber ?? 0) > 0 && (span.itemNumber ?? 0) <= 9999999999;
  }

  private openItem(span: MarkdownSpan): void {
    if (this.itemAvailable(span)) this.onItem(span.itemNumber!);
  }

  private openLink(url: string): void {
    if (!url) {
      return;
    }
    if (/^file:\/\//i.test(url)) {
      if (this.onOpenFile(url)) {
        return;
      }
      if (this.canOpenMedia && this.online) {
        const localImage = resolveLocalImageFileLink(url);
        if (localImage) {
          this.onMedia(localImage);
          return;
        }
      }
    }
    openMarkdownLink(this.getUIContext(), url);
  }

  private inlineSpanText(span: MarkdownSpan): string {
    return span.itemNumber ? '[' + span.text + '](item:' + span.itemNumber + ')' : span.text;
  }

  @Builder
  itemLink(span: MarkdownSpan) {
    Span(' ' + span.text + ' ')
      .fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_brand_accent'))
      .textBackgroundStyle({ color: $r('app.color.orca_soft_accent'), radius: RADIUS.tile })
      .onClick(() => this.openItem(span))
  }

  @Builder
  prose(block: MarkdownBlock, secondary: boolean = false) {
    Text() {
      ForEach(block.spans, (span: MarkdownSpan) => {
        if (this.itemAvailable(span)) {
          this.itemLink(span)
        } else if (span.link) {
          Span(span.text)
            .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontWeight(span.bold ? 700 : (block.kind === 'heading' ? headingSpec(block.level).fontWeight : 400))
            .fontSize(span.code ? CODE.fontSize : (block.kind === 'heading' ? headingSpec(block.level).fontSize : CHAT_BODY.fontSize))
            .fontFamily(span.code ? MONO_FONT_FAMILY : 'sans-serif')
            .fontColor($r('app.color.orca_brand_accent'))
            .decoration({ type: TextDecorationType.Underline, color: $r('app.color.orca_brand_accent') })
            .textBackgroundStyle({
              color: span.code ? this.inlineCodeBackground() : Color.Transparent,
              radius: span.code ? RADIUS.mark : 0
            })
            .onClick(() => this.openLink(span.link!))
        } else {
          Span(this.inlineSpanText(span))
            .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontWeight(span.bold ? 700 : (block.kind === 'heading' ? headingSpec(block.level).fontWeight : 400))
            .fontSize(span.code ? CODE.fontSize : (block.kind === 'heading' ? headingSpec(block.level).fontSize : CHAT_BODY.fontSize))
            .fontFamily(span.code ? MONO_FONT_FAMILY : 'sans-serif')
            .fontColor(secondary ? $r('app.color.orca_secondary') : $r('app.color.orca_chat_ink'))
            .textBackgroundStyle({
              color: span.code ? this.inlineCodeBackground() : Color.Transparent,
              radius: span.code ? RADIUS.mark : 0
            })
        }
      }, (span: MarkdownSpan, index?: number) => JSON.stringify([index, span.text, span.bold, span.italic, span.code, span.itemNumber, span.link]))
    }
    .width(this.compactWidth ? undefined : '100%')
    .constraintSize({ maxWidth: '100%' })
    .fontSize(block.kind === 'heading' ? headingSpec(block.level).fontSize : CHAT_BODY.fontSize)
    .lineHeight(lineHeightFp(block.kind === 'heading' ? headingSpec(block.level) : CHAT_BODY))
    .letterSpacing(block.kind === 'heading' ? headingSpec(block.level).letterSpacing : CHAT_BODY.letterSpacing)
    .wordBreak(WordBreak.BREAK_WORD)
    .copyOption(CopyOptions.LocalDevice)
    .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
  }

  @Builder
  tableCell(cell: MarkdownTableCell, header: boolean, last: boolean, colWidth: number) {
    Column() {
      if (this.cellImageReady(cell)) {
        ChatImageThumbnail({
          media: this.cellImage(cell),
          imageReads: this.imageReads,
          hostId: this.hostId,
          sessionId: this.sessionId,
          worktreeId: this.worktreeId,
          connectionEpoch: this.connectionEpoch,
          online: this.online,
          canOpenMedia: this.canOpenMedia,
          onMedia: this.onMedia
        })
      } else {
        Text() {
          ForEach(cell.spans, (span: MarkdownSpan) => {
            if (this.itemAvailable(span)) {
              this.itemLink(span)
            } else if (span.link) {
              Span(span.text)
                .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
                .fontWeight(span.bold || header ? FontWeight.Medium : FontWeight.Regular)
                .fontSize(span.code ? CODE_DENSE.fontSize : (header ? 15 : 16))
                .fontFamily(span.code ? MONO_FONT_FAMILY : 'sans-serif')
                .fontColor($r('app.color.orca_brand_accent'))
                .decoration({ type: TextDecorationType.Underline, color: $r('app.color.orca_brand_accent') })
                .textBackgroundStyle({
                  color: span.code ? this.inlineCodeBackground() : Color.Transparent,
                  radius: span.code ? RADIUS.mark : 0
                })
                .onClick(() => this.openLink(span.link!))
            } else {
              Span(this.inlineSpanText(span))
                .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
                .fontWeight(span.bold || header ? FontWeight.Medium : FontWeight.Regular)
                .fontSize(span.code ? CODE_DENSE.fontSize : (header ? 15 : 16))
                .fontFamily(span.code ? MONO_FONT_FAMILY : 'sans-serif')
                .fontColor(header ? $r('app.color.orca_secondary') : $r('app.color.orca_chat_ink'))
                .textBackgroundStyle({
                  color: span.code ? this.inlineCodeBackground() : Color.Transparent,
                  radius: span.code ? RADIUS.mark : 0
                })
            }
          }, (span: MarkdownSpan, index?: number) => JSON.stringify([index, span.text, span.bold, span.italic, span.code, span.itemNumber, span.link]))
        }
        .width('100%')
        .fontSize(header ? 15 : 16)
        .lineHeight(header ? '21fp' : '22fp')
        .fontWeight(header ? 600 : FontWeight.Regular)
        .textAlign(tableTextAlign(cell.align))
        .wordBreak(WordBreak.BREAK_WORD)
        .copyOption(CopyOptions.LocalDevice)
        .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }
    }
    .width(colWidth)
    .padding({ left: 0, right: last ? 0 : 20, top: header ? 2 : 9, bottom: header ? 8 : 9 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  tableRow(cells: MarkdownTableCell[], header: boolean, widths: number[]) {
    Row() {
      ForEach(cells, (cell: MarkdownTableCell, index: number) => {
        this.tableCell(cell, header, index === cells.length - 1, widths[index] ?? TABLE_COL_MIN_WIDTH)
      }, (cell: MarkdownTableCell, index?: number) => JSON.stringify([index, cell.text, header]))
    }
    .alignItems(VerticalAlign.Top)
    .backgroundColor(Color.Transparent)
    .border({
      width: { bottom: header ? 1 : 0.5 },
      color: header ? $r('app.color.orca_markdown_rule') : $r('app.color.orca_border_subtle')
    })
  }

  @Builder
  table(table: MarkdownTable, widths: number[]) {
    Scroll() {
      Column() {
        this.tableRow(table.header, true, widths)
        ForEach(table.rows, (row: MarkdownTableCell[]) => {
          this.tableRow(row, false, widths)
        }, (row: MarkdownTableCell[], index?: number) => JSON.stringify([index, row.map((cell: MarkdownTableCell): string => cell.text)]))
      }
      .alignItems(HorizontalAlign.Start)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .constraintSize({ maxWidth: '100%' })
    .align(Alignment.Start)
    .backgroundColor(Color.Transparent)
    .clip(true)
  }

  @Builder
  content(block: MarkdownBlock, index: number) {
    if (block.kind === 'code') {
      MarkdownCodeBlock({
        code: block.text,
        language: block.language,
        hasText: markdownBlockHasText(block)
      })
    } else if (block.kind === 'table') {
      if (block.table) {
        this.table(block.table, this.tableWidths[index] ?? [])
      } else {
        this.prose(block)
      }
    } else if (block.kind === 'quote') {
      Row() {
        Column() { this.prose(block, true) }.layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 0, top: 2, bottom: 2 })
      .backgroundColor(Color.Transparent)
      .border({ width: { left: 3 }, color: $r('app.color.orca_markdown_rule') })
    } else if (block.kind === 'hr') {
      Divider()
        .width('100%')
        .strokeWidth(0.5)
        .color($r('app.color.orca_markdown_rule'))
        .margin({ top: 4, bottom: 4 })
    } else if (block.kind === 'list') {
      Row({ space: 8 }) {
        Text(listMarkerText(block.marker, block.level))
          .fontSize(CHAT_BODY.fontSize)
          .lineHeight(lineHeightFp(CHAT_BODY))
          .fontColor($r('app.color.orca_chat_ink'))
          .constraintSize({ minWidth: block.marker === '•' ? 10 : 20 })
          .textAlign(TextAlign.End)
        Column() { this.prose(block) }.layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({ left: 2 + block.level * 14 })
    } else if (block.kind === 'heading') {
      Column() {
        this.prose(block)
      }
      .width('100%')
    } else {
      this.prose(block)
    }
  }

  build() {
    Column() {
      ForEach(this.blocks, (block: MarkdownBlock, index: number) => {
        if (!this.compactWidth && index === this.firstContent && this.messageCopy.trim()) {
          Row({ space: 4 }) {
            Column() { this.content(block, index) }.layoutWeight(1)
            CopyTextButton({ text: this.messageCopy, label: localized($r('app.string.md_copy_body')) })
          }.width('100%').alignItems(VerticalAlign.Top)
            .margin({ top: this.blockGap(index) })
        } else {
          Column() {
            this.content(block, index)
          }
          .width(this.compactWidth ? undefined : '100%')
          .constraintSize({ maxWidth: '100%' })
          .alignItems(HorizontalAlign.Start)
          .margin({ top: this.blockGap(index) })
        }
      }, (block: MarkdownBlock, index?: number) => {
        const prev = index && index > 0 ? this.blocks[index - 1] : undefined;
        return JSON.stringify([index, block.kind, block.text, block.language,
          block.level, block.marker, prev?.kind ?? '', prev?.level ?? -1]);
      })
    }.width(this.compactWidth ? undefined : '100%').constraintSize({ maxWidth: '100%' }).alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct CopyTextButton {
  @Prop text: string = '';
  @Prop label: string = '';

  build() {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(16).fontColor([$r('app.color.orca_muted')])
    }.width(36).height(36).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent).enabled(!!this.text)
      .accessibilityText(this.label).onClick(() => copyChatText(this.getUIContext(), this.text))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }
}

@Component
export struct DiffText {
  @Prop @Watch('parse') text: string = '';
  @State private lines: DiffLine[] = [];

  aboutToAppear(): void {
    this.parse();
  }

  private parse(): void {
    this.lines = parseDiffLines(this.text);
  }

  private lineBackground(kind: string): ResourceColor {
    switch (kind) {
      case 'addition': return $r('app.color.orca_diff_add');
      case 'deletion': return $r('app.color.orca_diff_remove');
      default: return Color.Transparent;
    }
  }

  build() {
    Scroll() {
      Text() {
        ForEach(this.lines, (line: DiffLine, index: number) => {
          Span((line.text || ' ') + (index < this.lines.length - 1 ? '\n' : ''))
            .textBackgroundStyle({ color: this.lineBackground(line.kind) })
            .fontColor(line.kind === 'header' ? $r('app.color.orca_muted') : $r('app.color.orca_chat_ink'))
        }, (line: DiffLine, index: number) => JSON.stringify([index, line.text, line.kind]))
      }.fontSize(CODE_DENSE.fontSize).lineHeight(lineHeightFp(CODE_DENSE)).fontFamily(MONO_FONT_FAMILY).padding(10)
        .copyOption(CopyOptions.LocalDevice)
        .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      .constraintSize({ maxWidth: '100%' }).align(Alignment.Start).clip(true)
  }
}

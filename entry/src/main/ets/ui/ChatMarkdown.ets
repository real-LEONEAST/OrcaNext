import { actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { pasteboard } from '@kit.BasicServicesKit';
import { DiffLine, parseDiffLines, MarkdownBlock, MarkdownSpan, MarkdownTable, MarkdownTableCell,
  markdownBlockHasText, parseMarkdown } from './models/ChatMarkdown';
import { CHIP_RADIUS } from './theme/Theme';

const TABLE_CELL_WIDTH: number = 168;

function tableTextAlign(align: string): TextAlign {
  if (align === 'right') {
    return TextAlign.End;
  }
  if (align === 'center') {
    return TextAlign.Center;
  }
  return TextAlign.Start;
}

export async function copyChatText(context: UIContext, text: string): Promise<void> {
  try {
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
    context.getPromptAction().showToast({ message: localized($r('app.string.md_copied')) });
  } catch {
    context.getPromptAction().showToast({ message: localized($r('app.string.md_clipboard_failed')) });
  }
}

@Component
export struct MarkdownText {
  @Prop @Watch('parse') source: string = '';
  @Prop messageCopy: string = '';
  @State private blocks: MarkdownBlock[] = [];
  @State private firstContent: number = -1;

  aboutToAppear(): void {
    this.parse();
  }

  private parse(): void {
    const blocks = parseMarkdown(this.source);
    this.firstContent = blocks.findIndex(markdownBlockHasText);
    this.blocks = blocks;
  }

  @Builder
  prose(block: MarkdownBlock) {
    Text() {
      ForEach(block.spans, (span: MarkdownSpan) => {
        Span(span.text).fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
          .fontWeight(span.bold || block.kind === 'heading' ? FontWeight.Bold : FontWeight.Regular)
          .fontFamily(span.code ? 'monospace' : 'sans-serif')
          .fontColor(span.code ? $r('app.color.orca_code_ink') : $r('app.color.orca_ink'))
          .textBackgroundStyle({ color: span.code ? $r('app.color.orca_code_surface') : Color.Transparent, radius: 4 })
      }, (span: MarkdownSpan, index?: number) => JSON.stringify([index, span.text, span.bold, span.italic, span.code]))
    }
    .width('100%').fontSize(block.kind === 'heading' ? Math.max(16, 24 - block.level * 2) : 15)
    .lineHeight((block.kind === 'heading' ? Math.max(23, 30 - block.level * 2) : 23).toString() + 'fp')
    .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
    .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
  }

  @Builder
  code(block: MarkdownBlock) {
    Column() {
      Row() {
        Text(block.language || localized($r('app.string.md_code'))).fontSize(12).fontFamily('monospace').fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (markdownBlockHasText(block)) {
          CopyTextButton({ text: block.text, label: localized($r('app.string.md_copy_code')) })
        }
      }.width('100%').constraintSize({ minHeight: 36 }).padding({ left: 12, right: 4 })
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_outline') })
      Scroll() {
        Text(block.text || ' ').fontSize(13).lineHeight('20fp').fontFamily('monospace')
          .fontColor($r('app.color.orca_ink')).padding(12)
          .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
        .width('100%').constraintSize({ maxWidth: '100%' }).align(Alignment.Start).clip(true)
    }.width('100%').constraintSize({ maxWidth: '100%' }).borderRadius(CHIP_RADIUS).clip(true)
      .backgroundColor($r('app.color.orca_raised'))
  }

  @Builder
  tableCell(cell: MarkdownTableCell, header: boolean, last: boolean) {
    Column() {
      Text() {
        ForEach(cell.spans, (span: MarkdownSpan) => {
          Span(span.text).fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontWeight(span.bold || header ? FontWeight.Bold : FontWeight.Regular)
            .fontFamily(span.code ? 'monospace' : 'sans-serif')
            .fontColor(span.code ? $r('app.color.orca_code_ink') : $r('app.color.orca_ink'))
            .textBackgroundStyle({ color: span.code ? $r('app.color.orca_code_surface') : Color.Transparent, radius: 4 })
        }, (span: MarkdownSpan, index?: number) => JSON.stringify([index, span.text, span.bold, span.italic, span.code]))
      }
      .width('100%').fontSize(14).lineHeight('21fp')
      .textAlign(tableTextAlign(cell.align)).wordBreak(WordBreak.BREAK_WORD)
      .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    }
    .width(TABLE_CELL_WIDTH)
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .alignItems(HorizontalAlign.Start)
    .border({ width: { right: last ? 0 : 0.5 }, color: $r('app.color.orca_outline') })
  }

  @Builder
  tableRow(cells: MarkdownTableCell[], header: boolean) {
    Row() {
      ForEach(cells, (cell: MarkdownTableCell, index: number) => {
        this.tableCell(cell, header, index === cells.length - 1)
      }, (cell: MarkdownTableCell, index?: number) => JSON.stringify([index, cell.text, header]))
    }
    .alignItems(VerticalAlign.Top)
    .backgroundColor(header ? $r('app.color.orca_raised') : Color.Transparent)
    .border({ width: { bottom: header ? 1 : 0.5 }, color: $r('app.color.orca_outline') })
  }

  @Builder
  table(table: MarkdownTable) {
    Scroll() {
      Column() {
        this.tableRow(table.header, true)
        ForEach(table.rows, (row: MarkdownTableCell[]) => {
          this.tableRow(row, false)
        }, (row: MarkdownTableCell[], index?: number) => JSON.stringify([index, row.map((cell: MarkdownTableCell): string => cell.text)]))
      }
      .alignItems(HorizontalAlign.Start)
    }
    .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto)
    .width(table.header.length * TABLE_CELL_WIDTH + 2).constraintSize({ maxWidth: '100%' }).align(Alignment.Start).clip(true)
    .border({ width: 1, color: $r('app.color.orca_outline') }).borderRadius(8)
  }

  @Builder
  content(block: MarkdownBlock) {
    if (block.kind === 'code') {
      this.code(block)
    } else if (block.kind === 'table') {
      if (block.table) {
        this.table(block.table)
      } else {
        this.prose(block)
      }
    } else if (block.kind === 'quote') {
      Row({ space: 8 }) {
        Column() { this.prose(block) }.layoutWeight(1)
      }
      .width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 }).borderRadius(6)
      .backgroundColor($r('app.color.orca_raised'))
      .border({ width: { left: 3 }, color: $r('app.color.orca_accent') })
    } else if (block.kind === 'list') {
      Row({ space: 8 }) {
        Text(block.marker).fontSize(14).fontColor($r('app.color.orca_accent'))
        Column() { this.prose(block) }.layoutWeight(1)
      }
      .width('100%').alignItems(VerticalAlign.Top).padding({ left: 4 + block.level * 10 })
    } else {
      this.prose(block)
    }
  }

  build() {
    Column({ space: 8 }) {
      ForEach(this.blocks, (block: MarkdownBlock, index: number) => {
        if (index === this.firstContent && this.messageCopy.trim()) {
          Row({ space: 4 }) {
            Column() { this.content(block) }.layoutWeight(1)
            CopyTextButton({ text: this.messageCopy, label: localized($r('app.string.md_copy_body')) })
          }.width('100%').alignItems(VerticalAlign.Top)
        } else {
          this.content(block)
        }
      }, (block: MarkdownBlock, index?: number) => JSON.stringify([index, block.kind, block.text, block.language,
        block.level, block.marker]))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct CopyTextButton {
  @Prop text: string = '';
  @Prop label: string = '';

  build() {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph($r('sys.symbol.rectangle_on_rectangle')).fontSize(16).fontColor([$r('app.color.orca_muted')])
    }.width(36).height(36).padding(0).backgroundColor(Color.Transparent).enabled(!!this.text)
      .accessibilityText(this.label).onClick(() => copyChatText(this.getUIContext(), this.text))
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
      .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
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
            .fontColor(line.kind === 'header' ? $r('app.color.orca_muted') : $r('app.color.orca_ink'))
        }, (line: DiffLine, index: number) => JSON.stringify([index, line.text, line.kind]))
      }.fontSize(13).lineHeight('20fp').fontFamily('monospace').padding(10).copyOption(CopyOptions.LocalDevice)
        .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).width('100%')
      .constraintSize({ maxWidth: '100%' }).align(Alignment.Start).clip(true)
  }
}

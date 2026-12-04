import { pasteboard } from '@kit.BasicServicesKit';
import { ChatItem } from '../rpc/RuntimeRpc';
import { DataRow } from './models/KeyedDataSource';
import { ChatSection, MarkdownBlock, MarkdownSpan, parseMarkdown } from './models/ChatMarkdown';
import { CARD_PADDING, CARD_RADIUS, CHIP_RADIUS } from './theme/Theme';

export async function copyChatText(context: UIContext, text: string): Promise<void> {
  try {
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
    context.getPromptAction().showToast({ message: '已复制' });
  } catch {
    context.getPromptAction().showToast({ message: '无法写入剪贴板' });
  }
}

@Component
struct MarkdownText {
  @Prop @Watch('parse') source: string = '';
  @State private blocks: MarkdownBlock[] = [];

  aboutToAppear(): void {
    this.parse();
  }

  private parse(): void {
    this.blocks = parseMarkdown(this.source);
  }

  @Builder
  prose(block: MarkdownBlock) {
    Text() {
      ForEach(block.spans, (span: MarkdownSpan) => {
        Span(span.text).fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
          .fontWeight(span.bold || block.kind === 'heading' ? FontWeight.Bold : FontWeight.Regular)
          .fontFamily(span.code ? 'monospace' : 'sans-serif')
          .fontColor(span.code ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
          .textBackgroundStyle({ color: span.code ? $r('app.color.orca_soft_accent') : Color.Transparent, radius: 4 })
      }, (span: MarkdownSpan, index?: number) => JSON.stringify([index, span.text, span.bold, span.italic, span.code]))
    }
    .width('100%').fontSize(block.kind === 'heading' ? Math.max(16, 24 - block.level * 2) : 15)
    .lineHeight(block.kind === 'heading' ? Math.max(23, 30 - block.level * 2) : 23)
    .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
  }

  @Builder
  code(block: MarkdownBlock) {
    Column() {
      Row({ space: 8 }) {
        Text(block.language || '代码').fontSize(12).fontFamily('monospace').fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_console_muted')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button('复制').height(44).fontSize(12).accessibilityText('复制代码')
          .fontColor($r('app.color.orca_console_text')).backgroundColor($r('app.color.orca_console_bar'))
          .enabled(!!block.text).onClick(() => copyChatText(this.getUIContext(), block.text))
      }
      .width('100%').padding({ left: 12, right: 4 }).backgroundColor($r('app.color.orca_console_bar'))
      Scroll() {
        Text(block.text || ' ').fontSize(13).lineHeight(20).fontFamily('monospace')
          .fontColor($r('app.color.orca_console_text')).padding(12)
      }
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).width('100%').align(Alignment.Start)
    }
    .width('100%').borderRadius(CHIP_RADIUS).clip(true).backgroundColor($r('app.color.orca_console'))
  }

  build() {
    Column({ space: 8 }) {
      ForEach(this.blocks, (block: MarkdownBlock) => {
        if (block.kind === 'code') {
          this.code(block)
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
      }, (block: MarkdownBlock, index?: number) => JSON.stringify([index, block.kind, block.text, block.language,
        block.level, block.marker]))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
struct ChatDisclosure {
  @Prop section: ChatSection = { kind: '', title: '', summary: '', detail: '' };
  @State private expanded: boolean = false;

  build() {
    Column({ space: 2 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.section.title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            if (this.section.summary) {
              Text(this.section.summary).fontSize(12).fontColor($r('app.color.orca_muted'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
            .fontSize(20).fontColor([$r('app.color.orca_muted')])
        }.width('100%').padding({ left: 12, right: 12, top: 7, bottom: 7 })
      }
      .width('100%').constraintSize({ minHeight: 44 }).padding(0)
      .borderRadius(CHIP_RADIUS).backgroundColor($r('app.color.orca_raised'))
      .accessibilityText(this.section.title + '，' + this.section.summary + (this.expanded ? '，收起' : '，展开'))
      .onClick(() => this.expanded = !this.expanded)
      if (this.expanded) {
        Column() {
          if (this.section.kind === 'reasoning' && this.section.detail.trim()) {
            MarkdownText({ source: this.section.detail })
          } else {
            Text(this.section.detail.trim() ? this.section.detail : '暂无更多详情')
              .fontSize(13).lineHeight(20).fontColor($r('app.color.orca_muted'))
              .fontFamily(this.section.kind === 'tool' ? 'monospace' : 'sans-serif')
              .copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_WORD).width('100%')
          }
        }.padding(12)
      }
    }
    .width('100%').borderRadius(CHIP_RADIUS).backgroundColor($r('app.color.orca_background'))
    .border({ width: 1, color: $r('app.color.orca_outline') })
  }
}

export interface TranscriptMessage {
  item: ChatItem;
  sections: ChatSection[];
}

@Component
export struct ChatMessage {
  @ObjectLink row: DataRow<TranscriptMessage>;

  private label(): string {
    switch (this.row.value.item.body.role) {
      case 'user': return '你';
      case 'assistant': return '助手';
      case 'tool': return '工具';
      case 'reasoning': return '助手';
      default: return '会话';
    }
  }

  private copy(): void {
    const prose = this.row.value.sections.filter(section => section.kind === 'markdown');
    const text = (prose.length ? prose : this.row.value.sections).map(section =>
      section.detail || section.summary || section.title).join('\n\n');
    copyChatText(this.getUIContext(), text);
  }

  build() {
    Row() {
      Column({ space: 8 }) {
        Row() {
          Text(this.label()).fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_muted'))
          Blank()
          Button('复制').height(44).fontSize(12).accessibilityText('复制消息正文')
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).onClick(() => this.copy())
        }.width('100%')
        ForEach(this.row.value.sections.map((_section, index) => index), (index: number) => {
          if (this.row.value.sections[index].kind === 'markdown') {
            MarkdownText({ source: this.row.value.sections[index].detail })
          } else {
            ChatDisclosure({ section: this.row.value.sections[index] })
          }
        }, (index: number) => index.toString())
      }
      .alignItems(HorizontalAlign.Start).width(this.row.value.item.body.role === 'user' ? '92%' : '100%')
      .padding({ left: CARD_PADDING, right: CARD_PADDING, top: 6, bottom: 12 })
      .borderRadius(this.row.value.item.body.role === 'user' ? CARD_RADIUS : 0)
      .backgroundColor(this.row.value.item.body.role === 'user' ? $r('app.color.orca_soft_accent') : Color.Transparent)
    }
    .width('100%').justifyContent(this.row.value.item.body.role === 'user' ? FlexAlign.End : FlexAlign.Start)
  }
}

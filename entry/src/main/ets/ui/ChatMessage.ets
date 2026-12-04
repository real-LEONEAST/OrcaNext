import { ChatItem } from '../rpc/RuntimeRpc';
import { CopyTextButton, DiffText, MarkdownText } from './ChatMarkdown';
import { DisclosureState } from './models/DetailState';
import { DataRow } from './models/KeyedDataSource';
import { ChatSection } from './models/ChatMarkdown';
import { DisclosureArrow, actionFocus } from './Chrome';
import { DISCLOSURE_GAP } from './models/UiPolish';
import { workspacePath } from '../rpc/WorkspaceRpc';

@Component
struct ChatDisclosure {
  @Prop section: ChatSection = { kind: '', title: '', summary: '', detail: '' };
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop disclosureKey: string = '';
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};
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
        .accessibilityText(this.section.title + '，' + this.section.summary + (this.expanded ? '，收起' : '，展开'))
        .onClick(() => {
          this.expanded = !this.expanded;
          this.disclosures.setExpanded(this.disclosureKey, this.expanded);
        })
      if (this.expanded) {
        if (this.section.kind === 'diff') {
          DiffText({ text: this.section.detail })
          if (this.canOpenDiff && workspacePath(this.section.summary)) {
            Button('查看工作区改动', { type: ButtonType.Normal }).margin({ left: 10, bottom: 8 })
              .onClick(() => this.onDiff(this.section.summary))
          }
        } else if (this.section.kind === 'reasoning' && this.section.detail.trim()) {
          Column() {
            MarkdownText({ source: this.section.detail })
          }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
        } else {
          Text(this.section.detail.trim() || '暂无更多详情')
            .fontSize(13).lineHeight('20fp').fontColor($r('app.color.orca_muted'))
            .fontFamily(this.section.kind === 'tool' ? 'monospace' : 'sans-serif')
            .copyOption(CopyOptions.LocalDevice).wordBreak(WordBreak.BREAK_ALL).width('100%')
            .padding({ left: 12, right: 12, bottom: 12 })
        }
      }
    }.width('100%').constraintSize({ maxWidth: '100%' }).borderRadius(9).clip(true)
      .backgroundColor(this.section.kind === 'permission' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_raised'))
  }
}

export interface TranscriptMessage {
  item: ChatItem;
  sections: ChatSection[];
  gap: number;
}

@Component
export struct ChatMessage {
  @ObjectLink row: DataRow<TranscriptMessage>;
  @Require disclosures: DisclosureState = new DisclosureState();
  @Prop conversation: string = '';
  @Prop canOpenDiff: boolean = false;
  onDiff: (path: string) => void = () => {};

  private prose(): string {
    return this.row.value.sections.filter(section => section.kind === 'markdown')
      .map(section => section.detail).join('\n\n');
  }

  build() {
    Row() {
      Column({ space: DISCLOSURE_GAP }) {
        ForEach(this.row.value.sections.map((_section, index) => index), (index: number) => {
          if (this.row.value.sections[index].kind === 'markdown') {
            MarkdownText({ source: this.row.value.sections[index].detail })
          } else {
            ChatDisclosure({ section: this.row.value.sections[index], disclosures: this.disclosures,
              canOpenDiff: this.canOpenDiff, onDiff: this.onDiff,
              disclosureKey: JSON.stringify([this.conversation, this.row.key, this.row.value.sections[index].kind, index]) })
          }
        }, (index: number) => JSON.stringify([index, this.row.value.sections[index].kind]))
        if (this.prose()) {
          CopyTextButton({ text: this.prose(), label: '复制消息正文' })
            .alignSelf(this.row.value.item.body.role === 'user' ? ItemAlign.End : ItemAlign.Start)
        }
      }.alignItems(HorizontalAlign.Start).width(this.row.value.item.body.role === 'user' ? '90%' : '100%')
        .constraintSize({ maxWidth: '100%' })
        .padding(this.row.value.item.body.role === 'user' ? { left: 14, right: 14, top: 10, bottom: 2 } : 0)
        .borderRadius(14)
        .backgroundColor(this.row.value.item.body.role === 'user' ? $r('app.color.orca_soft_accent') : Color.Transparent)
    }.width('100%').constraintSize({ maxWidth: 780 })
      .margin({ top: this.row.value.gap })
      .justifyContent(this.row.value.item.body.role === 'user' ? FlexAlign.End : FlexAlign.Start)
  }
}

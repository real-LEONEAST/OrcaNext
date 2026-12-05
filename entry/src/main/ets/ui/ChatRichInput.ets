import { image } from '@kit.ImageKit';
import { LengthMetrics } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { actionFocus } from './Chrome';
import {
  botMentionProjection, chatReferenceRanges, editBotMentions, MentionEdit, visibleMentionCaret
} from './models/ChatMentions';

@Component
export struct ChatRichInput {
  @Prop @Watch('scheduleSync') raw: string = '';
  @Prop @Watch('scheduleSync') fileReferences: string[] = [];
  @Prop @Watch('scheduleSync') caretUpdate: MentionEdit = { raw: '', caret: -1 };
  @Prop expanded: boolean = false;
  @Prop editable: boolean = true;
  @Prop canPasteImages: boolean = false;
  onInput: (text: string, caret: number) => void = () => {};
  onEditingFocus: (focused: boolean) => void = () => {};
  onImage: (picture: image.PixelMap) => void = () => {};
  onPasteImages: () => void = () => {};

  private readonly input = new RichEditorStyledStringController();
  private readonly options: RichEditorStyledStringOptions = { controller: this.input };
  private ready = false;
  private syncTimer = -1;
  private appliedRaw = '';
  private appliedReferences: string[] = [];
  private appliedCaret?: MentionEdit;

  aboutToDisappear(): void {
    this.ready = false;
    clearTimeout(this.syncTimer);
  }

  private scheduleSync(): void {
    clearTimeout(this.syncTimer);
    this.syncTimer = setTimeout(() => this.sync(), 0);
  }

  private normalStyle(): TextStyle {
    return new TextStyle({ fontColor: $r('app.color.orca_ink'), fontSize: LengthMetrics.fp(15) });
  }

  private refreshText(raw: string, caret: number): void {
    const projection = botMentionProjection(raw);
    const styles: SpanStyle[] = [];
    let end = 0;
    for (const reference of chatReferenceRanges(raw, this.fileReferences)) {
      if (reference.start < end) {
        continue;
      }
      if (reference.start > end) {
        styles.push({ start: end, length: reference.start - end, styledKey: StyledStringKey.FONT,
          styledValue: this.normalStyle() });
      }
      const length = reference.end - reference.start;
      styles.push({ start: reference.start, length, styledKey: StyledStringKey.FONT,
        styledValue: new TextStyle({ fontColor: $r('app.color.orca_accent'), fontSize: LengthMetrics.fp(15),
          fontWeight: FontWeight.Medium }) },
        { start: reference.start, length, styledKey: StyledStringKey.BACKGROUND_COLOR,
          styledValue: new BackgroundColorStyle({ color: $r('app.color.orca_raised'), radius: 4 }) });
      end = reference.end;
    }
    if (end < projection.text.length) {
      styles.push({ start: end, length: projection.text.length - end, styledKey: StyledStringKey.FONT,
        styledValue: this.normalStyle() });
    }
    this.input.setStyledString(new StyledString(projection.text, styles));
    this.input.setTypingStyle({ fontColor: $r('app.color.orca_ink'), fontSize: 15 });
    this.input.setCaretOffset(visibleMentionCaret(projection, caret));
    this.appliedRaw = raw;
    this.appliedReferences = this.fileReferences;
  }

  private sync(): void {
    if (!this.ready) {
      return;
    }
    const request = this.caretUpdate;
    const hasRequest = request !== this.appliedCaret && request.raw === this.raw && request.caret >= 0;
    if (this.raw !== this.appliedRaw || this.appliedReferences !== this.fileReferences || hasRequest) {
      this.refreshText(this.raw, hasRequest ? request.caret : this.raw.length);
    }
    this.appliedCaret = request;
  }

  private didChange(): void {
    const current = this.input.getStyledString()?.getString();
    if (current === undefined) {
      return;
    }
    const before = this.appliedRaw;
    const edit = editBotMentions(before, current);
    if (edit.raw === before) {
      return;
    }
    this.appliedRaw = edit.raw;
    this.onInput(edit.raw, edit.caret);
    if (chatReferenceRanges(before, this.fileReferences).length !==
      chatReferenceRanges(edit.raw, this.fileReferences).length) {
      setTimeout(() => {
        if (this.ready && this.raw === edit.raw) {
          this.refreshText(edit.raw, edit.caret);
        }
      }, 0);
    }
  }

  private willChange(change: StyledStringChangeValue): boolean {
    const inserted = change.replacementString;
    if (!inserted?.length) {
      return true;
    }
    const images = inserted.getStyles(0, inserted.length, StyledStringKey.IMAGE);
    if (!images.length) {
      return true;
    }
    let text = '';
    let cursor = 0;
    for (const span of images) {
      const picture = (span.styledValue as ImageAttachment).value;
      if (picture) {
        this.onImage(picture as image.PixelMap);
      }
      text += inserted.getString().slice(cursor, span.start);
      cursor = span.start + span.length;
    }
    text += inserted.getString().slice(cursor);
    if (text) {
      const current = this.input.getStyledString().getString();
      const before = this.appliedRaw;
      const edit = editBotMentions(before,
        current.slice(0, change.range.start) + text + current.slice(change.range.end));
      setTimeout(() => {
        if (this.ready && this.editable && this.appliedRaw === before) {
          this.refreshText(edit.raw, edit.caret);
          this.onInput(edit.raw, edit.caret);
        }
      }, 0);
    }
    return false;
  }

  private pasteImages(event?: PasteEvent): void {
    if (!this.canPasteImages) {
      return;
    }
    try {
      const clipboard = pasteboard.getSystemPasteboard();
      const bitmap = clipboard.hasDataType(pasteboard.MIMETYPE_PIXELMAP);
      const file = clipboard.hasDataType(pasteboard.MIMETYPE_TEXT_URI) &&
        !clipboard.hasDataType(pasteboard.MIMETYPE_TEXT_PLAIN);
      if ((bitmap || file) && !clipboard.hasDataType(pasteboard.MIMETYPE_TEXT_HTML)) {
        event?.preventDefault?.();
        this.onPasteImages();
      }
    } catch {
      // Keep the editor's system paste behavior.
    }
  }

  build() {
    RichEditor(this.options)
      .onPaste(event => this.pasteImages(event))
      .placeholder('随心输入', { fontColor: $r('app.color.orca_weak'), font: { size: 15 } })
      .accessibilityText('对话消息').width('100%')
      .constraintSize({ minHeight: 44, maxHeight: 114, minWidth: 0 })
      .padding({ left: this.expanded ? 9 : 6, right: 7, top: 10, bottom: 6 })
      .backgroundColor(Color.Transparent).borderRadius(10).focusBox(actionFocus())
      .copyOptions(CopyOptions.LocalDevice).enabled(this.editable)
      .onFocus(() => this.onEditingFocus(true)).onBlur(() => this.onEditingFocus(false))
      .onReady(() => {
        this.ready = true;
        this.input.onContentChanged({ onWillChange: change => this.willChange(change),
          onDidChange: () => this.didChange() });
        this.refreshText(this.raw, this.raw.length);
      })
  }
}

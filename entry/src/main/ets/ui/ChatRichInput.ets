import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import { actionFocus } from './Chrome';
import { DEFAULT_SETTINGS_PREFS, SettingsKeys } from './models/SettingsPrefs';
import { ChatDraft } from './models/DetailState';
import {
  botMentionProjection, chatReferenceRanges, editBotMentions, MentionEdit, rawMentionCaret, visibleMentionCaret
} from './models/ChatMentions';
import { MESSAGE_INPUT } from './theme/Typography';

@Component
export struct ChatRichInput {
  @ObjectLink @Watch('syncReplacement') draft: ChatDraft;
  @Prop expanded: boolean = false;
  @Prop compact: boolean = false;
  @Prop editable: boolean = true;
  @Prop placeholder: string = '';
  @StorageProp(SettingsKeys.chatEnterAction) private enterAction: string = DEFAULT_SETTINGS_PREFS.chatEnterAction;
  @Prop suggestionToken: string = '';
  @Prop suggestionAvailable: boolean = false;
  @Prop canPasteImages: boolean = false;
  onInput: (text: string, caret: number) => void = () => {};
  onEditingFocus: (focused: boolean) => void = () => {};
  onImage: (pictures: image.PixelMap[]) => void = () => {};
  onPasteImages: () => void = () => {};
  onSend: () => void = () => {};
  onAcceptSuggestion: (token: string) => void = () => {};

  // The span controller supports IME preview text on API 13.
  private readonly input = new RichEditorController();
  private readonly held = new Set<number>();
  private ready = false;
  private replacing = false;
  private appliedDraft?: ChatDraft;
  private appliedReplacement?: MentionEdit;
  private appliedRaw = '';

  aboutToDisappear(): void {
    this.held.clear();
    this.ready = false;
    this.draft.finishComposition();
    this.appliedDraft = undefined;
  }

  private syncReplacement(): void {
    const request = this.draft.replacement;
    if (!this.ready || this.draft.composing || this.input.getPreviewText()?.value || (this.draft === this.appliedDraft && request === this.appliedReplacement)) {
      return;
    }
    const raw = this.draft.text;
    this.appliedDraft = this.draft;
    this.appliedReplacement = request;
    this.appliedRaw = raw;
    const projection = botMentionProjection(raw);
    const normal: RichEditorTextStyle = { fontColor: $r('app.color.orca_ink'), fontSize: MESSAGE_INPUT.fontSize,
      fontWeight: FontWeight.Normal };
    const referenceStyle: RichEditorTextStyle = { fontColor: $r('app.color.orca_accent'), fontSize: MESSAGE_INPUT.fontSize,
      fontWeight: FontWeight.Medium };
    this.replacing = true;
    try {
      this.input.deleteSpans();
      let end = 0;
      for (const reference of chatReferenceRanges(raw, this.draft.fileReferences)) {
        if (reference.start < end) {
          continue;
        }
        if (reference.start > end) {
          this.input.addTextSpan(projection.text.slice(end, reference.start), { style: normal });
        }
        this.input.addTextSpan(projection.text.slice(reference.start, reference.end), { style: referenceStyle });
        end = reference.end;
      }
      if (end < projection.text.length) {
        this.input.addTextSpan(projection.text.slice(end), { style: normal });
      }
      this.input.setTypingStyle(normal);
      const caret = this.draft.caret;
      this.input.setCaretOffset(visibleMentionCaret(projection, caret));
    } finally {
      this.replacing = false;
    }
  }

  private didChange(): void {
    if (!this.ready || this.replacing) return;
    if (this.input.getPreviewText()?.value) {
      this.draft.composing = true;
      return;
    }
    const current = this.input.getSpans().map(span => (span as RichEditorTextSpanResult).value ?? '').join('');
    const edit = editBotMentions(this.appliedRaw, current);
    if (edit.raw === this.appliedRaw) {
      this.draft.finishComposition();
      return;
    }
    this.appliedRaw = edit.raw;
    const caret = this.input.getCaretOffset();
    this.onInput(edit.raw, caret >= 0 ? rawMentionCaret(botMentionProjection(edit.raw), caret) : edit.caret);
    this.draft.finishComposition();
  }

  private acceptChange(change: RichEditorChangeValue): boolean {
    if (!this.replacing && change.replacedSpans?.some(span => !!span.previewText)) this.draft.composing = true;
    if (!change.replacedImageSpans?.length) {
      return true;
    }
    // Reject native image spans, but keep the text portion of a mixed
    // replacement. A separate native text event continues through didChange.
    if (this.replacing) return false;
    const draft = this.draft;
    const range = change.rangeBefore;
    if (range && change.replacedSpans?.length && !draft.composing && !draft.retired && this.ready) {
      const inserted = change.replacedSpans.map(span => {
        const offsets = span.offsetInSpan;
        return offsets ? span.value.slice(offsets[0], offsets[1]) : span.value;
      }).join('');
      const start = range.start;
      const end = range.end;
      const version = draft.version;
      const original = draft.text;
      const projection = botMentionProjection(original);
      if (inserted && start !== undefined && end !== undefined && start >= 0 && end >= start &&
        end <= projection.text.length) {
        const visible = projection.text.slice(0, start) + inserted + projection.text.slice(end);
        const raw = editBotMentions(original, visible).raw;
        const caret = rawMentionCaret(botMentionProjection(raw), start + inserted.length);
        // Do not update the controller inside its own onWillChange callback.
        Promise.resolve().then(() => {
          if (!this.ready || draft !== this.draft || draft.retired || draft.composing || draft.version !== version ||
            draft.text !== original) return;
          this.onInput(raw, caret);
          draft.replacement = { raw, caret };
        });
      }
    }
    const pictures: image.PixelMap[] = [];
    for (const span of change.replacedImageSpans) {
      if (this.canPasteImages && span.valuePixelMap) pictures.push(span.valuePixelMap);
    }
    // The parent checks current permissions and reports any rejected images.
    this.onImage(pictures);
    return false;
  }

  private pasteImages(event?: PasteEvent): void {
    if (!this.canPasteImages) {
      return;
    }
    try {
      const clipboard = pasteboard.getSystemPasteboard();
      const hasText = clipboard.hasDataType(pasteboard.MIMETYPE_TEXT_PLAIN) ||
        clipboard.hasDataType(pasteboard.MIMETYPE_TEXT_HTML);
      const hasAttachment = clipboard.hasDataType(pasteboard.MIMETYPE_PIXELMAP) ||
        clipboard.hasDataType(pasteboard.MIMETYPE_TEXT_URI);
      if (hasAttachment && !hasText) {
        event?.preventDefault?.();
        this.onPasteImages();
      }
    } catch {
      // Keep the editor's system paste behavior.
    }
  }

  private handleKey(event: KeyEvent): boolean {
    const code = event.keyCode;
    if (event.type === KeyType.Up) {
      this.held.delete(code);
      return false;
    }
    if (event.type !== KeyType.Down) return false;
    if (this.held.has(code)) return true;
    if (!this.editable || this.draft.composing || this.input.getPreviewText()?.value ||
      event.getModifierKeyState?.(['Shift']) || event.getModifierKeyState?.(['Ctrl']) ||
      event.getModifierKeyState?.(['Alt']) || event.metaKey === 1) return false;
    if (this.suggestionAvailable && this.suggestionToken && !this.draft.text && !this.draft.attachments.length &&
      (code === KeyCode.KEYCODE_TAB || code === KeyCode.KEYCODE_DPAD_RIGHT)) {
      this.held.add(code);
      this.onAcceptSuggestion(this.suggestionToken);
      return true;
    }
    // Preserve the editor's native newline for Shift+Enter, IME confirmation and newline mode.
    if (code !== KeyCode.KEYCODE_ENTER || this.enterAction !== 'send') return false;
    this.held.add(code);
    this.onSend();
    return true;
  }

  build() {
    RichEditor({ controller: this.input })
      .barState(BarState.Off)
      .onPaste(event => this.pasteImages(event))
      .onKeyEvent((event: KeyEvent): boolean => this.handleKey(event))
      .onWillChange(change => this.acceptChange(change))
      .onDidChange(() => this.didChange())
      .onSelectionChange(range => {
        if (this.ready && !this.replacing && !this.input.getPreviewText()?.value &&
          range.start !== undefined && range.start === range.end && this.appliedRaw === this.draft.text) {
          this.draft.moveCaret(rawMentionCaret(botMentionProjection(this.appliedRaw), range.start));
        }
      })
      .enablePreviewText(true)
      .placeholder(this.placeholder || '随心输入', { fontColor: $r('app.color.orca_weak'), font: { size: MESSAGE_INPUT.fontSize } })
      .accessibilityText('对话消息').width('100%')
      .constraintSize({ minHeight: 38, maxHeight: this.compact ? 46 : 136, minWidth: 0 })
      .padding({ left: 6, right: 6, top: 8, bottom: 8 })
      .backgroundColor(Color.Transparent).borderRadius(10).focusBox(actionFocus())
      .copyOptions(CopyOptions.LocalDevice).enabled(this.editable)
      .onFocus(() => this.onEditingFocus(true)).onBlur(() => {
        this.held.clear();
        this.draft.finishComposition();
        this.onEditingFocus(false);
      })
      .onReady(() => {
        this.ready = true;
        this.syncReplacement();
      })
  }
}

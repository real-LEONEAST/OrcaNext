import { LengthMetrics } from '@kit.ArkUI';
import { IconButton, IconListRow, UiIcon } from './IconControls';
import { actionFocus } from './Chrome';
import { ChatModelChoice } from '../rpc/ChatComposerOptions';
import { ChatDraftAttachment } from './models/AttachmentTransfer';
import { ChatDraft } from './models/DetailState';
import { canSendDraft } from './models/UiPolish';
import { MentionEdit } from './models/ChatMentions';
import { image } from '@kit.ImageKit';
import { ChatRichInput } from './ChatRichInput';

@Component
struct AttachmentChip {
  @Prop item: ChatDraftAttachment = { uri: '', name: '', image: false, transfer: { phase: 'queued', percent: 0 } };
  thumbnailBytes?: ArrayBuffer;
  @State private preview?: image.PixelMap = undefined;
  @State private thumbnailFailed: boolean = false;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    if (this.item.image && this.thumbnailBytes) {
      this.readThumbnail(this.thumbnailBytes);
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.preview?.release().catch(() => {});
  }

  private async readThumbnail(bytes: ArrayBuffer): Promise<void> {
    let source: image.ImageSource | undefined;
    try {
      source = image.createImageSource(bytes);
      const size = (await source.getImageInfo()).size;
      const width = size.width;
      const height = size.height;
      if (!this.visible || !width || !height) {
        return;
      }
      const scale = Math.min(1, 96 / Math.max(width, height));
      const preview = await source.createPixelMap({ desiredSize: {
        width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale))
      } });
      if (this.visible) {
        this.preview = preview;
      } else {
        await preview.release();
      }
    } catch {
      this.thumbnailFailed = true;
    } finally {
      await source?.release().catch(() => {});
    }
  }
  @Prop canRetry: boolean = false;
  @Prop canRemove: boolean = true;
  onRetry: (item: ChatDraftAttachment) => void = () => {};
  onRemove: (uri: string) => void = () => {};

  private status(): string {
    switch (this.item.transfer.phase) {
      case 'uploading': return '上传中 ' + this.item.transfer.percent.toString() + '%';
      case 'failed': return '上传失败';
      case 'ready': return '已上传';
      default: return '待上传';
    }
  }

  build() {
    Row({ space: 5 }) {
      if (this.item.image && !this.thumbnailFailed && (this.preview || !this.thumbnailBytes)) {
        Image(this.preview ?? this.item.uri).width(32).height(32).borderRadius(5).objectFit(ImageFit.Cover)
          .onError(() => this.thumbnailFailed = true).accessibilityLevel('no')
      } else {
        SymbolGlyph(this.item.image ? $r('sys.symbol.picture') : $r('sys.symbol.paperclip'))
          .fontSize(16).fontColor([$r('app.color.orca_muted')])
      }
      Column({ space: 2 }) {
        Text(this.item.name).fontSize(12).fontColor($r('app.color.orca_ink')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(this.status()).fontSize(11).fontColor(this.item.transfer.phase === 'failed' ?
          $r('app.color.orca_danger') : $r('app.color.orca_muted'))
      }.width(104).alignItems(HorizontalAlign.Start)
      if (this.item.transfer.phase === 'failed') {
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(16).fontColor([$r('app.color.orca_accent')])
        }.width(34).height(36).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('重试上传 ' + this.item.name).enabled(this.canRetry).onClick(() => this.onRetry(this.item))
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
      }
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(14).fontColor([$r('app.color.orca_muted')])
      }.width(34).height(36).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText('撤销附件 ' + this.item.name).enabled(this.canRemove).onClick(() => this.onRemove(this.item.uri))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
    }.height(40).padding({ left: 8, right: 3 }).borderRadius(9).backgroundColor($r('app.color.orca_raised'))
  }
}

@Component
export struct ChatComposer {
  @ObjectLink draft: ChatDraft;
  @Prop models: ChatModelChoice[] = [];
  @Prop modelId: string = '';
  @Prop permissionLabel: string = '';
  @Prop contextText: string = '';
  @Prop canAttach: boolean = false;
  @Prop canAdd: boolean = false;
  @Prop canOptions: boolean = false;
  @Prop canSend: boolean = false;
  @Prop queueSend: boolean = false;
  @Prop canChooseDelivery: boolean = false;
  @State private deliveryOpen: boolean = false;
  @State private focused: boolean = false;
  @Prop showStop: boolean = false;
  @Prop canStop: boolean = false;
  @Prop picking: boolean = false;
  @Prop dictating: boolean = false;
  onAdd: () => void = () => {};
  onOptions: () => void = () => {};
  onRetry: (item: ChatDraftAttachment) => void = () => {};
  onInput: (text: string, caret: number) => void = () => {};
  @Prop canPasteImages: boolean = false;
  onImage: (picture: image.PixelMap) => void = () => {};
  onPasteImages: () => void = () => {};
  @Prop caretUpdate: MentionEdit = { raw: '', caret: -1 };
  onDictate: () => void = () => {};
  onSend: (queue?: boolean) => void = () => {};
  onStop: () => void = () => {};

  private currentModelLabel(): string {
    return this.models.find(model => model.id === this.modelId)?.label || this.modelId || '模型';
  }

  private draftCanSend(): boolean {
    return (!this.showStop || this.queueSend) && canSendDraft(this.canSend,
      this.draft.busy || this.dictating || this.picking, this.draft.text, this.draft.attachments.length);
  }

  private expanded(): boolean {
    return this.focused || this.draft.text.length > 0 || this.draft.attachments.length > 0;
  }

  @Builder
  addControl() {
    if (this.canAdd || this.picking) {
      IconButton({ glyph: $r('app.media.ui_plus'), label: '添加到对话', filled: true,
        available: this.canAdd && !this.draft.busy && !this.picking && !this.draft.pendingSend && !this.draft.pendingCommand,
        action: this.onAdd })
    }
  }

  @Builder
  modelControl(compact: boolean) {
    if (this.canOptions) {
      Button({ type: ButtonType.Normal }) {
        if (compact) {
          SymbolGlyph($r('sys.symbol.slider_horizontal_2')).fontSize(16).fontColor([$r('app.color.orca_muted')])
        } else {
          Row({ space: 4 }) {
            Text(this.currentModelLabel()).fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            UiIcon({ glyph: $r('app.media.ui_chevron_down'), iconSize: 15, tint: $r('app.color.orca_muted') })
          }
        }
      }.height(44).constraintSize({ minWidth: 44, maxWidth: compact ? 44 : '47%' })
        .padding({ left: compact ? 0 : 10, right: compact ? 0 : 10 }).borderRadius(22)
        .backgroundColor(compact ? Color.Transparent : $r('app.color.orca_raised'))
        .accessibilityText(['会话设置', this.currentModelLabel(), this.permissionLabel, this.contextText]
          .filter(part => part).join('，')).onClick(this.onOptions).focusBox(actionFocus())
    }
  }

  @Builder
  microphone() {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph($r('sys.symbol.mic')).fontSize(19).fontColor([this.dictating ?
        $r('app.color.orca_danger') : $r('app.color.orca_muted')])
    }.width(44).height(44).padding(0).borderRadius(22).backgroundColor(this.dictating ?
      $r('app.color.orca_danger_surface') : $r('app.color.orca_raised'))
      .accessibilityText(this.dictating ? '结束录音' : '离线中文语音输入')
      .enabled(!this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand && !this.picking)
      .onClick(this.onDictate).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
  }

  @Builder
  deliveryControl() {
    if (this.draftCanSend()) {
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_arrow_up'), tint: $r('app.color.orca_send_ink'), iconSize: 22 })
      }.width(44).height(44).padding(0).borderRadius(22).backgroundColor($r('app.color.orca_primary'))
        .accessibilityText(this.queueSend ? '发送到待发队列' : '发送')
        .accessibilityDescription(this.canChooseDelivery ? '长按选择排队或立即发送' : '')
        .onClick(() => { if (!this.deliveryOpen) { this.onSend(); } })
        .priorityGesture(LongPressGesture({ repeat: false }).onAction(() => {
          if (this.canChooseDelivery && this.draftCanSend()) {
            this.deliveryOpen = true;
          }
        }))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
        .stateStyles({ pressed: { .scale({ x: 0.96, y: 0.96 }) } })
    } else if (this.showStop) {
      Button({ type: ButtonType.Normal }) {
        Stack().width(13).height(13).borderRadius(3).backgroundColor($r('app.color.orca_ink'))
      }.width(44).height(44).padding(0).borderRadius(22).backgroundColor($r('app.color.orca_raised'))
        .accessibilityText('停止生成').enabled(this.canStop).onClick(this.onStop).focusBox(actionFocus())
    } else if (this.draft.text.trim() || this.draft.attachments.length || this.draft.sending) {
      Stack() {
        if (this.draft.sending) {
          LoadingProgress().width(18).height(18).color($r('app.color.orca_send_disabled_ink'))
        } else {
          UiIcon({ glyph: $r('app.media.ui_arrow_up'), tint: $r('app.color.orca_send_disabled_ink'), iconSize: 22 })
        }
      }.width(44).height(44).borderRadius(22).backgroundColor($r('app.color.orca_send_disabled'))
        .accessibilityGroup(true).accessibilityText(this.draft.sending ? '发送中' : '发送不可用')
    }
  }

  @Builder
  deliveryChoices() {
    Column() {
      IconListRow({ glyph: $r('app.media.ui_list_end'), label: '排队', detail: '当前回复结束后发送',
        selected: true, arrow: false, action: () => {
          this.deliveryOpen = false;
          this.onSend(true);
        } })
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      IconListRow({ glyph: $r('app.media.ui_corner_down_right'), label: '立即发送', detail: '加入当前任务',
        arrow: false, action: () => {
          this.deliveryOpen = false;
          this.onSend(false);
        } })
    }.width('100%').padding({ left: 12, right: 12, bottom: 12 }).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 3 }) {
      if (this.draft.attachments.length) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.draft.attachments.map(item => item.uri), (uri: string) => {
              AttachmentChip({ item: this.draft.attachments.find(item => item.uri === uri)!,
                thumbnailBytes: this.draft.attachments.find(item => item.uri === uri)?.bytes,
                canRetry: this.canAttach && !this.draft.busy && !this.picking && !this.draft.pendingSend,
                canRemove: !this.draft.submitting && !this.draft.pendingSend && !this.draft.pendingCommand,
                onRetry: this.onRetry,
                onRemove: (uri: string) => this.draft.attachments = this.draft.attachments.filter(item => item.uri !== uri) })
            }, (uri: string) => uri)
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      }
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, space: { main: LengthMetrics.vp(4) } }) {
        if (!this.expanded()) {
          this.addControl()
        }
        ChatRichInput({
          raw: this.draft.text, fileReferences: this.draft.fileReferences, caretUpdate: this.caretUpdate,
          expanded: this.expanded(),
          editable: !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand,
          onInput: (raw: string, caret: number) => {
            this.draft.text = raw;
            this.onInput(raw, caret);
          },
          onEditingFocus: (focused: boolean) => this.focused = focused,
          canPasteImages: this.canPasteImages, onImage: this.onImage, onPasteImages: this.onPasteImages
        }).width(this.expanded() ? '100%' : 0).flexGrow(this.expanded() ? 0 : 1)
          .flexShrink(this.expanded() ? 0 : 1)
        if (this.expanded()) {
          Row({ space: 4 }) {
            this.addControl()
            this.modelControl(false)
            Blank()
            this.microphone()
            this.deliveryControl()
          }.width('100%').flexShrink(0).padding({ top: 2 })
        } else {
          this.modelControl(true)
          this.microphone()
          this.deliveryControl()
        }
      }.width('100%')
    }
    .width('100%').constraintSize({ maxWidth: 780 }).alignItems(HorizontalAlign.Start)
    .padding(5).borderRadius(this.expanded() ? 18 : 28).backgroundColor($r('app.color.orca_chat_composer'))
    .border({ width: 1, color: $r('app.color.orca_outline') })
    .bindSheet($$this.deliveryOpen, this.deliveryChoices(), { title: { title: '发送方式' }, height: 190,
      backgroundColor: $r('app.color.orca_panel'), preferType: SheetType.BOTTOM, showClose: true })
  }
}

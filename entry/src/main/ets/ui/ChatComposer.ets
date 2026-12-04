import { actionFocus } from './Chrome';
import { ChatModelChoice, ChatOptionChoice, ChatPermissionChoice } from '../rpc/ChatComposerOptions';
import { ChatDraftAttachment } from './models/AttachmentTransfer';
import { ChatDraft } from './models/DetailState';
import { canSendDraft } from './models/UiPolish';

@Component
struct AttachmentChip {
  @Prop item: ChatDraftAttachment = { uri: '', name: '', image: false, transfer: { phase: 'queued', percent: 0 } };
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
      SymbolGlyph(this.item.image ? $r('sys.symbol.picture') : $r('sys.symbol.paperclip'))
        .fontSize(16).fontColor([$r('app.color.orca_muted')])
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
  @Prop permissions: ChatPermissionChoice[] = [];
  @Prop efforts: ChatOptionChoice[] = [];
  @Prop effortId: string = '';
  @Prop modelId: string = '';
  @Prop permissionLabel: string = '';
  @Prop contextText: string = '';
  @Prop canAttach: boolean = false;
  @Prop canAttachImage: boolean = false;
  @Prop canConfigure: boolean = false;
  @Prop canSend: boolean = false;
  @Prop canUsage: boolean = false;
  @Prop queueSend: boolean = false;
  @Prop showStop: boolean = false;
  @Prop canStop: boolean = false;
  @Prop picking: boolean = false;
  @Prop dictating: boolean = false;
  onPick: (images: boolean) => void = () => {};
  onRetry: (item: ChatDraftAttachment) => void = () => {};
  onModel: (id: string) => void = () => {};
  onPermission: (mode: string) => void = () => {};
  onEffort: (effort: string) => void = () => {};
  onUsage: () => void = () => {};
  onInput: (text: string) => void = () => {};
  onDictate: () => void = () => {};
  onSend: () => void = () => {};
  onStop: () => void = () => {};

  private attachmentMenu(): MenuElement[] {
    const menu: MenuElement[] = [{ value: '添加文件', action: () => this.onPick(false) }];
    if (this.canAttachImage) {
      menu.unshift({ value: '添加图片', action: () => this.onPick(true) });
    }
    return menu;
  }

  private currentModelLabel(): string {
    return this.models.find(model => model.id === this.modelId)?.label || this.modelId || '模型';
  }

  @Builder
  sessionMenu() {
    Menu() {
      if (this.models.length || this.modelId) {
        MenuItemGroup({ header: '模型 · ' + this.currentModelLabel() }) {
          ForEach(this.models, (model: ChatModelChoice) => {
            MenuItem({ content: model.label || model.id }).selected(model.id === this.modelId)
              .enabled(this.canConfigure).onClick(() => this.onModel(model.id))
          }, (model: ChatModelChoice) => model.id)
        }
      }
      if (this.permissions.length || this.permissionLabel) {
        MenuItemGroup({ header: '权限模式 · ' + (this.permissionLabel || '默认') }) {
          ForEach(this.permissions, (choice: ChatPermissionChoice) => {
            MenuItem({ content: choice.label }).selected(choice.label === this.permissionLabel)
              .enabled(this.canConfigure).onClick(() => this.onPermission(choice.value))
          }, (choice: ChatPermissionChoice) => choice.value)
        }
      }
      if (this.efforts.length) {
        MenuItemGroup({ header: '思考强度' }) {
          ForEach(this.efforts, (choice: ChatOptionChoice) => {
            MenuItem({ content: choice.label || choice.value }).selected(this.effortId === choice.value)
              .enabled(this.canConfigure).onClick(() => this.onEffort(choice.value))
          }, (choice: ChatOptionChoice) => choice.value)
        }
      }
      if (this.contextText) {
        MenuItem({ content: this.contextText }).enabled(false)
      }
      if (this.canUsage) {
        MenuItem({ content: '会话用量' }).onClick(() => this.onUsage())
      }
    }
  }

  build() {
    Column({ space: 3 }) {
      if (this.draft.attachments.length) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.draft.attachments.map(item => item.uri), (uri: string) => {
              AttachmentChip({ item: this.draft.attachments.find(item => item.uri === uri)!,
                canRetry: this.canAttach && !this.draft.busy && !this.picking && !this.draft.pendingSend,
                canRemove: !this.draft.submitting && !this.draft.pendingSend && !this.draft.pendingCommand,
                onRetry: this.onRetry,
                onRemove: (uri: string) => this.draft.attachments = this.draft.attachments.filter(item => item.uri !== uri) })
            }, (uri: string) => uri)
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      }
      TextArea({ text: this.draft.text, placeholder: '输入消息' })
        .accessibilityText('对话消息').width('100%').constraintSize({ minHeight: 38, maxHeight: 114 })
        .padding({ left: 8, right: 8, top: 8, bottom: 4 }).fontSize(15).lineHeight('21fp')
        .focusBox(actionFocus())
        .borderRadius(9).backgroundColor(Color.Transparent).fontColor($r('app.color.orca_ink'))
        .placeholderColor($r('app.color.orca_weak'))
        .enabled(!this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand)
        .onChange((value: string) => {
          this.draft.text = value;
          this.onInput(value);
        })
      Row({ space: 5 }) {
        if (this.canAttach || this.picking) {
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.plus')).fontSize(20).fontColor([$r('app.color.orca_ink')])
          }.width(40).height(40).padding(0).borderRadius(20).backgroundColor($r('app.color.orca_raised'))
            .accessibilityText('添加附件').enabled(this.canAttach && !this.draft.busy && !this.picking &&
              !this.draft.pendingSend && !this.draft.pendingCommand)
            .bindMenu(this.attachmentMenu())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
        if (this.models.length || this.modelId || this.permissionLabel || this.contextText || this.canUsage) {
          Button({ type: ButtonType.Normal }) {
            if (this.showStop && this.queueSend) {
              SymbolGlyph($r('sys.symbol.slider_horizontal_2')).fontSize(17).fontColor([$r('app.color.orca_ink')])
            } else {
              Row({ space: 4 }) {
                Text(this.currentModelLabel()).fontSize(12).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(11).fontColor([$r('app.color.orca_muted')])
              }
            }
          }.height(40).constraintSize({ maxWidth: '47%' }).padding({ left: 8, right: 8 }).borderRadius(20)
            .backgroundColor($r('app.color.orca_raised'))
            .accessibilityText(['会话设置', this.currentModelLabel(), this.permissionLabel, this.contextText]
              .filter(part => part).join('，')).bindMenu(this.sessionMenu)
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        }
        Blank()
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.mic')).fontSize(19).fontColor([this.dictating ?
            $r('app.color.orca_danger') : $r('app.color.orca_muted')])
        }.width(38).height(40).padding(0).borderRadius(20).backgroundColor(this.dictating ?
          $r('app.color.orca_danger_surface') : Color.Transparent)
          .accessibilityText(this.dictating ? '结束录音' : '离线中文语音输入')
          .enabled(!this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand && !this.picking)
          .onClick(() => this.onDictate())
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        if (this.showStop) {
          Button('停止', { type: ButtonType.Normal }).height(40).padding({ left: 9, right: 9 }).borderRadius(20)
            .backgroundColor($r('app.color.orca_danger_surface')).fontColor($r('app.color.orca_danger'))
            .accessibilityText('停止生成').enabled(this.canStop).onClick(() => this.onStop()).focusBox(actionFocus())
        }
        if ((!this.showStop || this.queueSend) && canSendDraft(this.canSend, this.draft.busy || this.dictating || this.picking,
          this.draft.text, this.draft.attachments.length)) {
          Button({ type: ButtonType.Normal }) {
            if (this.queueSend) {
              Text('排队').fontSize(13).fontColor($r('app.color.orca_send_ink'))
            } else {
              SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(19).fontColor([$r('app.color.orca_send_ink')])
            }
          }.width(40).height(40).padding(0).borderRadius(20).backgroundColor($r('app.color.orca_primary'))
            .accessibilityText(this.queueSend ? '发送到待发队列' : '发送').onClick(() => this.onSend())
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(true))
            .stateStyles({ pressed: { .scale({ x: 0.985, y: 0.985 }) } })
        } else if (!this.showStop) {
          Stack() {
            if (this.draft.sending) {
              LoadingProgress().width(18).height(18).color($r('app.color.orca_send_disabled_ink'))
            } else {
              SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(19).fontColor([$r('app.color.orca_send_disabled_ink')])
            }
          }.width(40).height(40).borderRadius(20).backgroundColor($r('app.color.orca_send_disabled'))
            .accessibilityGroup(true).accessibilityText(this.draft.sending ? '发送中' : '发送不可用')
        }
      }.width('100%').alignItems(VerticalAlign.Bottom)
    }
    .width('100%').constraintSize({ maxWidth: 780 }).alignItems(HorizontalAlign.Start)
    .padding(6).borderRadius(18).backgroundColor($r('app.color.orca_chat_composer'))
    .border({ width: 1, color: $r('app.color.orca_outline') })
  }
}

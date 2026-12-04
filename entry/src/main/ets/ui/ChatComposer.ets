import { ChatModelChoice, ChatPermissionChoice } from '../rpc/ChatComposerOptions';
import { ChatDraftAttachment } from './ChatAttachmentPicker';
import { CARD_RADIUS, CHIP_RADIUS } from './theme/Theme';

@Component
export struct ChatComposer {
  @Link draft: string;
  @Prop models: ChatModelChoice[] = [];
  @Prop permissions: ChatPermissionChoice[] = [];
  @Prop modelId: string = '';
  @Prop permissionLabel: string = '';
  @Prop contextText: string = '';
  @Prop attachments: ChatDraftAttachment[] = [];
  @Prop canAttach: boolean = false;
  @Prop canAttachImage: boolean = false;
  @Prop canConfigure: boolean = false;
  @Prop canSend: boolean = false;
  @Prop picking: boolean = false;
  @Prop sending: boolean = false;
  @Prop dictating: boolean = false;
  onPick: (images: boolean) => void = () => {};
  onRemove: (uri: string) => void = () => {};
  onModel: (id: string) => void = () => {};
  onPermission: (mode: string) => void = () => {};
  onDictate: () => void = () => {};
  onSend: () => void = () => {};

  private attachmentMenu(): MenuElement[] {
    const menu: MenuElement[] = [{ value: '添加文件', action: () => this.onPick(false) }];
    if (this.canAttachImage) {
      menu.unshift({ value: '添加图片', action: () => this.onPick(true) });
    }
    return menu;
  }

  private modelMenu(): MenuElement[] {
    return this.models.map((model: ChatModelChoice): MenuElement => ({
      value: model.label || model.id, action: () => this.onModel(model.id)
    }));
  }

  private permissionMenu(): MenuElement[] {
    return this.permissions.map((choice: ChatPermissionChoice): MenuElement => ({
      value: choice.label, action: () => this.onPermission(choice.value)
    }));
  }

  private currentModelLabel(): string {
    return this.models.find(model => model.id === this.modelId)?.label || this.modelId || '模型';
  }

  build() {
    Column({ space: 8 }) {
      if (this.models.length || this.modelId || this.permissionLabel || this.contextText) {
        Scroll() {
          Row({ space: 6 }) {
            if (this.models.length || this.modelId) {
              Button(this.currentModelLabel()).height(44).constraintSize({ maxWidth: 180 })
                .accessibilityText('模型，' + this.currentModelLabel())
                .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                .fontSize(12).fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_raised'))
                .enabled(this.canConfigure && this.models.length > 0).bindMenu(this.modelMenu())
            }
            if (this.permissionLabel || this.permissions.length) {
              Button(this.permissionLabel || '权限').height(44).constraintSize({ maxWidth: 144 })
                .accessibilityText('权限，' + this.permissionLabel)
                .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                .fontSize(12).fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_raised'))
                .enabled(this.canConfigure && this.permissions.length > 0).bindMenu(this.permissionMenu())
            }
            if (this.contextText) {
              Text(this.contextText).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
            }
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      }
      if (this.attachments.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.attachments, (item: ChatDraftAttachment) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 4 }) {
                  Text(item.name).fontSize(13).fontColor($r('app.color.orca_ink')).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  SymbolGlyph($r('sys.symbol.xmark')).fontSize(20).fontColor([$r('app.color.orca_muted')])
                }
              }.height(44).width(176).borderRadius(12).backgroundColor($r('app.color.orca_soft_accent'))
              .accessibilityText('移除附件 ' + item.name).enabled(!this.sending).onClick(() => this.onRemove(item.uri))
            }, (item: ChatDraftAttachment) => item.uri)
          }
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      }
      TextArea({ text: this.draft, placeholder: '输入消息' })
        .accessibilityText('对话消息').height(52).width('100%').fontSize(15).borderRadius(CHIP_RADIUS)
        .backgroundColor($r('app.color.orca_background')).fontColor($r('app.color.orca_ink'))
        .placeholderColor($r('app.color.orca_weak'))
        .enabled(!this.sending).onChange((value: string) => this.draft = value)
      Row({ space: 8 }) {
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.plus')).fontSize(22).fontColor([$r('app.color.orca_ink')])
        }.accessibilityText('添加附件').height(48).width(48).padding(0)
        .backgroundColor(Color.Transparent).enabled(this.canAttach && !this.sending && !this.picking)
        .bindMenu(this.attachmentMenu())
        Button(this.dictating ? '结束录音' : '语音').height(46)
          .accessibilityText(this.dictating ? '结束录音' : '离线中文语音输入')
          .fontSize(13).fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_soft_accent'))
          .enabled(!this.sending && !this.picking).onClick(() => this.onDictate())
        Blank()
        Button(this.sending ? '发送中' : '发送').height(42).backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary'))
          .enabled(this.canSend && !this.dictating && !this.picking &&
            (this.draft.trim().length > 0 || this.attachments.length > 0))
          .onClick(() => this.onSend())
      }
      .width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(10).borderRadius(CARD_RADIUS)
    .border({ width: 1, color: $r('app.color.orca_outline') }).backgroundColor($r('app.color.orca_panel'))
  }
}

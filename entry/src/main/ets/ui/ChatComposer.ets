import { ChatModelChoice, ChatPermissionChoice } from '../rpc/ChatComposerOptions';
import { ChatDraftAttachment } from './ChatAttachmentPicker';
import { ACCENT, INK, MUTED, PANEL, SOFT_ACCENT } from './Chrome';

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
    Column({ space: 6 }) {
      Flex({ wrap: FlexWrap.Wrap }) {
        Button('+').accessibilityText('添加附件').height(34).width(38)
          .margin({ right: 6, bottom: 3 })
          .fontSize(19).fontColor(ACCENT).backgroundColor(SOFT_ACCENT)
          .enabled(this.canAttach && !this.sending && !this.picking)
          .bindMenu(this.attachmentMenu())
        Button(this.dictating ? '结束录音' : '语音').height(34)
          .margin({ right: 6, bottom: 3 })
          .fontSize(13).fontColor(ACCENT).backgroundColor(SOFT_ACCENT)
          .enabled(!this.sending && !this.picking)
          .onClick(() => this.onDictate())
        Button(this.currentModelLabel()).height(34).constraintSize({ maxWidth: 128 })
          .margin({ right: 6, bottom: 3 })
          .accessibilityDescription('选择模型')
          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
          .fontSize(13).fontColor(INK).backgroundColor(PANEL)
          .enabled(this.canConfigure && this.models.length > 0)
          .bindMenu(this.modelMenu())
        Button(this.permissionLabel || '权限').height(34).constraintSize({ maxWidth: 122 })
          .margin({ bottom: 3 })
          .accessibilityDescription('选择权限模式')
          .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
          .fontSize(13).fontColor(INK).backgroundColor(PANEL)
          .enabled(this.canConfigure && this.permissions.length > 0)
          .bindMenu(this.permissionMenu())
      }
      .width('100%')
      if (this.contextText) {
        Text(this.contextText).fontSize(12).fontColor(MUTED).width('100%')
      }
      if (this.attachments.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.attachments, (item: ChatDraftAttachment) => {
              Button(item.name + ' ×').height(30).constraintSize({ maxWidth: 180 })
                .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
                .accessibilityDescription('移除附件 ' + item.name)
                .fontSize(12).fontColor(ACCENT).backgroundColor(SOFT_ACCENT)
                .enabled(!this.sending).onClick(() => this.onRemove(item.uri))
            }, (item: ChatDraftAttachment) => item.uri)
          }
        }
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      }
      Row({ space: 8 }) {
        TextArea({ text: this.draft, placeholder: '输入消息' })
          .accessibilityText('对话消息').height(52).layoutWeight(1).backgroundColor(PANEL)
          .enabled(!this.sending).onChange((value: string) => this.draft = value)
        Button(this.sending ? '发送中' : '发送').height(46).backgroundColor(ACCENT)
          .enabled(this.canSend && !this.dictating && !this.picking &&
            (this.draft.trim().length > 0 || this.attachments.length > 0))
          .onClick(() => this.onSend())
      }
      .width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start)
  }
}

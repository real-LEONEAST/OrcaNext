import { attachmentTiming, AttachmentStage } from '../session/RecoveryMetrics';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { IconListRow, UiIcon } from './IconControls';
import { HarnessIcon } from './primitives/HarnessIcon';
import {
  ComposerModelDisplay,
  ContextUsageTone,
  formatComposerModelDisplay
} from './models/ChatComposerDisplay';
import { actionFocus } from './Chrome';
import { ChatModelChoice, ChatOptionChoice, ChatPermissionChoice } from '../rpc/ChatComposerOptions';
import { ChatDraftAttachment, traceAttachment } from './models/AttachmentTransfer';
import { ChatDraft } from './models/DetailState';
import { acceptsSwipe } from './models/OfficialParity';
import { canSendDraft } from './models/UiPolish';
import { image } from '@kit.ImageKit';
import { ChatRichInput } from './ChatRichInput';
import { localized, localizedArgs } from './models/Localized';
import {
  DISABLED_OPACITY, PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY, SEGMENT_MS, resolveMotionDuration, resolvePressScale
} from './theme/Motion';
import {
  resolveSurfaceMaterialForPreference, surfaceBlurOptions, surfaceBlurStyle, surfaceBorder, surfaceShadow,
  surfaceSheetBackground, surfaceSheetBlurStyle
} from './theme/SurfaceMaterial';
import { RADIUS } from './theme/Theme';
import { CHAT_META, META, lineHeightFp } from './theme/Typography';

const COMPOSER_BUTTON_SIZE: number = 38;
const COMPOSER_BUTTON_RADIUS: number = 19;
const COMPOSER_PILL_PADDING: number = 8;
const COMPOSER_IDLE_HEIGHT: number = 56;
export const SHOW_COMPOSER_PERMISSION_BUTTON_KEY: string = 'orcaShowComposerPermissionButton';

@Component
export struct AttachmentChip {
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

  private previewFailed(): void {
    if (!this.visible || this.thumbnailFailed) return;
    this.thumbnailFailed = true;
    traceAttachment('preview-fallback');
  }

  private async readThumbnail(bytes: ArrayBuffer): Promise<void> {
    let source: image.ImageSource | undefined;
    try {
      source = image.createImageSource(bytes);
      const size = (await source.getImageInfo()).size;
      const width = size.width;
      const height = size.height;
      if (!this.visible || !width || !height || width * height > 64000000) {
        this.previewFailed();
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
      this.previewFailed();
    } finally {
      await source?.release().catch(() => {});
    }
  }
  @Prop canRetry: boolean = false;
  @Prop showRetry: boolean = true;
  @Prop waiting: string = '';
  @Prop canRemove: boolean = true;
  onRetry: (item: ChatDraftAttachment) => void = () => {};
  onRemove: (uri: string) => void = () => {};

  private status(): string {
    switch (this.item.transfer.phase) {
      case 'uploading': return localizedArgs($r('app.string.upload_uploading'), this.item.transfer.percent);
      case 'failed': return localized($r('app.string.upload_failed'));
      case 'ready': return localized($r('app.string.upload_ready'));
      default: return this.waiting || localized($r('app.string.upload_pending'));
    }
  }

  build() {
    Row({ space: 5 }) {
      if (this.item.image && !this.thumbnailFailed && (this.preview || !this.thumbnailBytes)) {
        Image(this.preview ?? this.item.uri).width(32).height(32).borderRadius(5).objectFit(ImageFit.Cover)
          .onComplete(() => {
            attachmentTiming.mark(this.item.previewTicket ?? 0, AttachmentStage.Preview);
            traceAttachment('preview-ok');
          })
          .onError(() => this.previewFailed()).accessibilityLevel('no')
      } else {
        SymbolGlyph(this.item.image ? $r('sys.symbol.picture') : $r('sys.symbol.paperclip'))
          .fontSize(16).fontColor([$r('app.color.orca_muted')])
      }
      Column({ space: 2 }) {
        Text(this.item.image ? localized($r('app.string.agent22_media_image')) : this.item.name).fontSize(12).fontColor($r('app.color.orca_ink')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(this.status()).fontSize(11).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(this.item.transfer.phase === 'failed' ?
          $r('app.color.orca_danger') : $r('app.color.orca_muted'))
      }.width(104).alignItems(HorizontalAlign.Start)
      if (this.showRetry && (this.item.transfer.phase === 'failed' || (this.item.image && this.item.transfer.phase === 'queued'))) {
        Button({ type: ButtonType.Normal }) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(16).fontColor([$r('app.color.orca_accent')])
        }.width(34).height(36).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent)
          .accessibilityText(localizedArgs($r('app.string.upload_retry'), this.item.name)).enabled(this.canRetry).onClick(() => this.onRetry(this.item))
          .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
          .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
      }
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_x'), iconSize: 14, tint: $r('app.color.orca_muted') })
      }.width(34).height(36).padding(0).borderRadius(RADIUS.tile).backgroundColor(Color.Transparent)
        .accessibilityText(localizedArgs($r('app.string.attachment_remove'), this.item.name)).enabled(this.canRemove).onClick(() => this.onRemove(this.item.uri))
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    }.height(40).padding({ left: 8, right: 3 }).borderRadius(RADIUS.tile).clip(true)
      .backgroundColor($r('app.color.orca_raised'))
  }
}

// A sibling of the vertically scrolling editor, so IME resize and a long queue
// cannot scroll the upload progress, retry or remove controls out of view.
@Component
export struct ChatAttachmentBar {
  @ObjectLink draft: ChatDraft;
  @Prop photoTarget: string = '';
  @Prop canAttach: boolean = false;
  @Prop waiting: string = '';
  onRetry: (item: ChatDraftAttachment) => void = () => {};
  onRemove: (uri: string) => void = () => {};

  build() {
    Column({ space: 4 }) {
      if (this.photoTarget && this.draft.attachments.some(item => item.image)) {
        Text(localizedArgs($r('app.string.photo_destination'), this.photoTarget)).fontSize(12)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.orca_secondary')).width('100%')
      }
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.draft.attachments.map(item => item.uri), (uri: string) => {
            AttachmentChip({ item: this.draft.attachments.find(item => item.uri === uri)!,
              thumbnailBytes: this.draft.attachments.find(item => item.uri === uri)?.bytes,
              waiting: this.draft.attachments.find(item => item.uri === uri)?.image ? this.waiting : '',
              canRetry: this.canAttach && !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand,
              canRemove: !this.draft.submitting && !this.draft.pendingSend && !this.draft.pendingCommand,
              onRetry: this.onRetry, onRemove: this.onRemove })
          }, (uri: string) => uri)
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(40).align(Alignment.Start)
    }.width('100%').padding(4)
  }
}

@Component
export struct ChatComposer {
  @ObjectLink draft: ChatDraft;
  @Prop models: ChatModelChoice[] = [];
  @Prop harness: string = '';
  @Prop modelId: string = '';
  @Prop effortLabel: string = '';
  @Prop effortValue: string = '';
  @Prop effortOptions: ChatOptionChoice[] = [];
  @Prop permissionLabel: string = '';
  @Prop permissionValue: string = '';
  @Prop permissionOptions: ChatPermissionChoice[] = [];
  @Prop permissionWarning: boolean = false;
  @Prop canChangeOptions: boolean = false;
  @Prop contextText: string = '';
  @Prop contextPercent: number = 0;
  @Prop contextTone: ContextUsageTone = 'empty';
  @Prop compact: boolean = false;
  @Prop canAdd: boolean = false;
  @Prop canOptions: boolean = false;
  @Prop canSend: boolean = false;
  @Prop queueSend: boolean = false;
  @Prop canChooseDelivery: boolean = false;
  @State private deliveryOpen: boolean = false;
  @State private focused: boolean = false;
  @State private activeInlinePicker: '' | 'model' | 'effort' | 'permission' = '';
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @StorageProp(SHOW_COMPOSER_PERMISSION_BUTTON_KEY) private showPermissionButton: boolean = false;

  aboutToAppear(): void {
    if (!AppStorage.has(SHOW_COMPOSER_PERMISSION_BUTTON_KEY)) {
      try {
        const prefs = preferences.getPreferencesSync(
          this.getUIContext().getHostContext() as common.UIAbilityContext,
          { name: 'agent-view' }
        );
        const saved = prefs.getSync(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, false);
        AppStorage.setOrCreate<boolean>(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, saved === true);
      } catch {
        AppStorage.setOrCreate<boolean>(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, false);
      }
    }
  }
  @Prop showStop: boolean = false;
  @Prop canStop: boolean = false;
  @Prop picking: boolean = false;
  @Prop dictating: boolean = false;
  @Prop suggestionToken: string = '';
  @Prop suggestion: string = '';
  onAdd: () => void = () => {};
  onOptions: () => void = () => {};
  onModel: () => void = () => {};
  onSelectModel: (id: string) => void = () => {};
  onSelectEffort: (value: string) => void = () => {};
  onSelectPermission: (value: string) => void = () => {};
  onInput: (text: string, caret: number) => void = () => {};
  @Prop canPasteImages: boolean = false;
  onImage: (pictures: image.PixelMap[]) => void = () => {};
  onPasteImages: () => void = () => {};
  onDictate: () => void = () => {};
  onContext: () => void = () => {};
  onSend: (queue?: boolean) => void = () => {};
  onStop: () => void = () => {};
  onAcceptSuggestion: (token: string) => void = () => {};

  private modelDisplay(): ComposerModelDisplay {
    const label = this.models.find(model => model.id === this.modelId)?.label || '';
    return formatComposerModelDisplay(label, this.modelId, this.harness, this.effortLabel,
      localized($r('app.string.composer_model')));
  }

  private contextArcValue(): number {
    if (this.contextTone === 'empty') {
      return 0;
    }
    return Math.max(0, Math.min(100, this.contextPercent));
  }

  private contextTrackColor(): ResourceColor {
    return this.theme === 'dark' ? '#3F3F46' : '#D4D4D8';
  }

  private contextArcColor(): ResourceColor {
    switch (this.contextTone) {
      case 'danger':
        return $r('app.color.orca_status_failed');
      case 'warning':
        return $r('app.color.orca_status_working');
      default:
        return this.theme === 'dark' ? '#D4D4D8' : '#52525B';
    }
  }

  private draftCanSend(): boolean {
    return (!this.showStop || this.queueSend) && canSendDraft(this.canSend,
      this.draft.busy || this.dictating || this.picking, this.draft.text, this.draft.attachments.length);
  }

  private expanded(): boolean {
    return !this.compact && (this.focused || this.activeInlinePicker !== '' ||
      this.draft.text.length > 0 || this.draft.attachments.length > 0);
  }

  private setInlinePicker(next: '' | 'model' | 'effort' | 'permission'): void {
    if (this.activeInlinePicker === next) {
      return;
    }
    const duration = resolveMotionDuration(SEGMENT_MS, this.reducedEffects);
    if (duration <= 0) {
      this.activeInlinePicker = next;
      return;
    }
    try {
      this.getUIContext().animateTo({ duration, curve: Curve.EaseOut }, () => {
        this.activeInlinePicker = next;
      });
    } catch {
      this.activeInlinePicker = next;
    }
  }

  private setFocused(next: boolean): void {
    if (this.focused === next) {
      return;
    }
    const duration = resolveMotionDuration(SEGMENT_MS, this.reducedEffects);
    if (duration <= 0) {
      this.focused = next;
      return;
    }
    try {
      this.getUIContext().animateTo({ duration, curve: Curve.EaseOut }, () => {
        this.focused = next;
      });
    } catch {
      this.focused = next;
    }
  }

  private swipeStart = -1;

  private suggestionVisible(): boolean {
    return !this.draft.composing && this.suggestion.length > 0 && this.draft.text.length === 0 && this.draft.attachments.length === 0 &&
      !this.draft.busy && !this.draft.sending && !this.draft.pendingSend && !this.draft.pendingCommand &&
      !this.dictating && !this.picking;
  }

  @Builder
  suggestionRow(token: string) {
    Row({ space: 8 }) {
      Text(this.suggestion).fontSize(META.fontSize).lineHeight(lineHeightFp(META))
        .fontColor($r('app.color.orca_muted')).layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button({ type: ButtonType.Normal }) {
        Row() {
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 14, tint: $r('app.color.orca_accent') })
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), iconSize: 14, tint: $r('app.color.orca_accent') })
        }
      }.height(34).padding({ left: 10, right: 10 }).borderRadius(17).backgroundColor($r('app.color.orca_soft_accent'))
        .accessibilityText(localized($r('app.string.composer_suggestion_accept')))
        .accessibilityDescription(localized($r('app.string.composer_suggestion_hint')))
        .onClick(() => this.onAcceptSuggestion(token)).focusBox(actionFocus())
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    }.width('100%').padding({ left: 10, right: 4, top: 4, bottom: 4 }).borderRadius(RADIUS.control)
      .backgroundColor($r('app.color.orca_raised'))
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 16 })
        .onActionStart((event: GestureEvent) => {
          this.swipeStart = (event.fingerList[0]?.globalX ?? 0) - event.offsetX;
        })
        .onActionEnd((event: GestureEvent) => {
          if (acceptsSwipe(this.swipeStart, event.offsetX, event.offsetY, event.velocityX)) this.onAcceptSuggestion(token);
          this.swipeStart = -1;
        }))
  }

  @Builder
  addControl() {
    Button({ type: ButtonType.Normal }) {
      UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 18, tint: $r('app.color.orca_ink') })
    }
    .width(COMPOSER_BUTTON_SIZE)
    .height(COMPOSER_BUTTON_SIZE)
    .padding(0)
    .borderRadius(COMPOSER_BUTTON_RADIUS)
    .backgroundColor($r('app.color.orca_raised'))
    .enabled(this.canAdd && !this.draft.busy && !this.picking && !this.draft.pendingSend && !this.draft.pendingCommand)
    .opacity(this.canAdd && !this.draft.busy && !this.picking && !this.draft.pendingSend && !this.draft.pendingCommand ? 1 : DISABLED_OPACITY)
    .accessibilityText(localized($r('app.string.composer_add')))
    .onClick(this.onAdd)
    .hoverEffect(HoverEffect.Highlight)
    .focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
  }

  private modelPillLabel(model: ChatModelChoice): string {
    return formatComposerModelDisplay(model.label, model.id, this.harness, '', model.id).name;
  }

  @Builder
  inlinePickerTray() {
    if (this.activeInlinePicker === 'model' && this.models.length > 0) {
      Scroll() {
        Row({ space: 4 }) {
          ForEach(this.models, (model: ChatModelChoice) => {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 5 }) {
                HarnessIcon({ harness: this.harness, model: model.id, iconSize: 14 })
                  .flexShrink(0)
                Text(this.modelPillLabel(model))
                  .fontSize(CHAT_META.fontSize)
                  .lineHeight(lineHeightFp(CHAT_META))
                  .fontWeight(model.id === this.modelId ? FontWeight.Medium : FontWeight.Regular)
                  .fontColor(model.id === this.modelId ? $r('app.color.orca_on_primary') : $r('app.color.orca_ink'))
                  .maxLines(1)
              }.alignItems(VerticalAlign.Center)
            }
            .height(32)
            .padding({ left: 10, right: 12 })
            .borderRadius(16)
            .backgroundColor(model.id === this.modelId ? $r('app.color.orca_accent') : Color.Transparent)
            .focusable(false)
            .focusOnTouch(false)
            .accessibilitySelected(model.id === this.modelId)
            .onClick(() => {
              this.setInlinePicker('');
              if (this.canChangeOptions) {
                this.onSelectModel(model.id);
              }
            })
            .hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          }, (model: ChatModelChoice) => model.id + ':' + (model.id === this.modelId ? '1' : '0'))
        }
        .focusable(false)
        .focusOnTouch(false)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
      .padding(4)
      .margin({ top: 6 })
      .borderRadius(20)
      .backgroundColor($r('app.color.orca_raised'))
      .focusable(false)
      .focusOnTouch(false)
    } else if (this.activeInlinePicker === 'effort' && this.effortOptions.length > 0) {
      Scroll() {
        Row({ space: 4 }) {
          ForEach(this.effortOptions, (choice: ChatOptionChoice) => {
            Button({ type: ButtonType.Normal }) {
              Text(choice.label || choice.value)
                .fontSize(CHAT_META.fontSize)
                .lineHeight(lineHeightFp(CHAT_META))
                .fontWeight(choice.value === this.effortValue ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(choice.value === this.effortValue ? $r('app.color.orca_on_primary') : $r('app.color.orca_ink'))
                .maxLines(1)
            }
            .height(32)
            .padding({ left: 12, right: 12 })
            .borderRadius(16)
            .backgroundColor(choice.value === this.effortValue ? $r('app.color.orca_accent') : Color.Transparent)
            .focusable(false)
            .focusOnTouch(false)
            .accessibilitySelected(choice.value === this.effortValue)
            .onClick(() => {
              this.setInlinePicker('');
              if (this.canChangeOptions) {
                this.onSelectEffort(choice.value);
              }
            })
            .hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          }, (choice: ChatOptionChoice) => choice.value + ':' + (choice.value === this.effortValue ? '1' : '0'))
        }
        .focusable(false)
        .focusOnTouch(false)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
      .padding(4)
      .margin({ top: 6 })
      .borderRadius(20)
      .backgroundColor($r('app.color.orca_raised'))
      .focusable(false)
      .focusOnTouch(false)
    } else if (this.activeInlinePicker === 'permission' && this.permissionOptions.length > 0) {
      Scroll() {
        Row({ space: 4 }) {
          ForEach(this.permissionOptions, (choice: ChatPermissionChoice) => {
            Button({ type: ButtonType.Normal }) {
              Text(choice.label)
                .fontSize(CHAT_META.fontSize)
                .lineHeight(lineHeightFp(CHAT_META))
                .fontWeight(choice.value === this.permissionValue ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(choice.value === this.permissionValue ?
                  $r('app.color.orca_on_primary') :
                  (choice.value === 'full-access' ? $r('app.color.orca_status_working') : $r('app.color.orca_ink')))
                .maxLines(1)
            }
            .height(32)
            .padding({ left: 12, right: 12 })
            .borderRadius(16)
            .backgroundColor(choice.value === this.permissionValue ?
              (choice.value === 'full-access' ? $r('app.color.orca_status_working') : $r('app.color.orca_accent')) :
              Color.Transparent)
            .focusable(false)
            .focusOnTouch(false)
            .accessibilitySelected(choice.value === this.permissionValue)
            .onClick(() => {
              this.setInlinePicker('');
              if (this.canChangeOptions) {
                this.onSelectPermission(choice.value);
              }
            })
            .hoverEffect(HoverEffect.Highlight)
            .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
          }, (choice: ChatPermissionChoice) => choice.value + ':' + (choice.value === this.permissionValue ? '1' : '0'))
        }
        .focusable(false)
        .focusOnTouch(false)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
      .padding(4)
      .margin({ top: 6 })
      .borderRadius(20)
      .backgroundColor($r('app.color.orca_raised'))
      .focusable(false)
      .focusOnTouch(false)
    }
  }

  @Builder
  modelOnlyControl() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        HarnessIcon({ harness: this.harness, model: this.modelId, iconSize: 16 })
          .flexShrink(0)
        Text(this.modelDisplay().name)
          .fontSize(CHAT_META.fontSize)
          .lineHeight(lineHeightFp(CHAT_META))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.activeInlinePicker === 'model' ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
      }.alignItems(VerticalAlign.Center)
    }
    .height(COMPOSER_BUTTON_SIZE)
    .constraintSize({ minWidth: COMPOSER_BUTTON_SIZE })
    .padding({ left: 10, right: 10 })
    .borderRadius(COMPOSER_BUTTON_SIZE / 2)
    .backgroundColor(this.activeInlinePicker === 'model' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_raised'))
    .flexShrink(1)
    .focusable(false)
    .focusOnTouch(false)
    .opacity(this.models.length === 0 || this.canChangeOptions ? 1 : 0.65)
    .accessibilityText([
      localized($r('app.string.option_model')),
      this.modelDisplay().name
    ].filter(part => part).join('，'))
    .onClick(() => {
      if (this.models.length > 0) {
        if (this.activeInlinePicker === 'model') {
          this.setInlinePicker('');
        } else if (this.canChangeOptions) {
          this.setInlinePicker('model');
        }
      } else {
        this.setInlinePicker('');
        this.onModel();
      }
    })
    .hoverEffect(HoverEffect.Highlight)
    .focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
  }

  @Builder
  effortControl() {
    if (this.effortOptions.length > 0) {
      Button({ type: ButtonType.Normal }) {
        Text(this.modelDisplay().effort || this.effortValue || localized($r('app.string.option_effort')))
          .fontSize(CHAT_META.fontSize)
          .lineHeight(lineHeightFp(CHAT_META))
          .fontWeight(this.activeInlinePicker === 'effort' ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.activeInlinePicker === 'effort' ? $r('app.color.orca_accent') : $r('app.color.orca_muted'))
          .maxLines(1)
      }
      .height(COMPOSER_BUTTON_SIZE)
      .constraintSize({ minWidth: COMPOSER_BUTTON_SIZE })
      .padding({ left: 10, right: 10 })
      .borderRadius(COMPOSER_BUTTON_SIZE / 2)
      .backgroundColor(this.activeInlinePicker === 'effort' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_raised'))
      .flexShrink(0)
      .focusable(false)
      .focusOnTouch(false)
      .opacity(this.canChangeOptions ? 1 : 0.65)
      .accessibilityText([
        localized($r('app.string.option_effort')),
        this.modelDisplay().effort || this.effortValue
      ].filter(part => part).join('，'))
      .onClick(() => {
        if (this.activeInlinePicker === 'effort') {
          this.setInlinePicker('');
        } else if (this.canChangeOptions) {
          this.setInlinePicker('effort');
        }
      })
      .hoverEffect(HoverEffect.Highlight)
      .focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    } else if (this.modelDisplay().effort) {
      Button({ type: ButtonType.Normal }) {
        Text(this.modelDisplay().effort)
          .fontSize(CHAT_META.fontSize)
          .lineHeight(lineHeightFp(CHAT_META))
          .fontWeight(FontWeight.Regular)
          .fontColor($r('app.color.orca_muted'))
          .maxLines(1)
      }
      .height(COMPOSER_BUTTON_SIZE)
      .constraintSize({ minWidth: COMPOSER_BUTTON_SIZE })
      .padding({ left: 10, right: 10 })
      .borderRadius(COMPOSER_BUTTON_SIZE / 2)
      .backgroundColor($r('app.color.orca_raised'))
      .flexShrink(0)
      .focusable(false)
      .focusOnTouch(false)
      .accessibilityText([
        localized($r('app.string.option_effort')),
        this.modelDisplay().effort
      ].filter(part => part).join('，'))
      .onClick(() => {
        this.setInlinePicker('');
        this.onModel();
      })
      .hoverEffect(HoverEffect.Highlight)
      .focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    }
  }

  @Builder
  permissionControl() {
    if (!this.showPermissionButton) {
      // Hidden by default; toggle in Settings ("输入框权限按钮").
    } else if (this.permissionOptions.length > 0) {
      Button({ type: ButtonType.Normal }) {
        UiIcon({
          glyph: this.permissionWarning ? $r('app.media.ui_shield_alert') : $r('app.media.ui_shield'),
          iconSize: 16,
          tint: this.permissionWarning ?
            $r('app.color.orca_status_working') :
            (this.activeInlinePicker === 'permission' ? $r('app.color.orca_accent') : $r('app.color.orca_muted'))
        })
      }
      .width(COMPOSER_BUTTON_SIZE)
      .height(COMPOSER_BUTTON_SIZE)
      .padding(0)
      .borderRadius(COMPOSER_BUTTON_RADIUS)
      .backgroundColor(this.activeInlinePicker === 'permission' ? $r('app.color.orca_soft_accent') : $r('app.color.orca_raised'))
      .flexShrink(0)
      .focusable(false)
      .focusOnTouch(false)
      .opacity(this.canChangeOptions ? 1 : 0.65)
      .accessibilityText([
        localized($r('app.string.permission')),
        this.permissionLabel
      ].filter(part => part).join('，'))
      .onClick(() => {
        if (this.activeInlinePicker === 'permission') {
          this.setInlinePicker('');
        } else if (this.canChangeOptions) {
          this.setInlinePicker('permission');
        }
      })
      .hoverEffect(HoverEffect.Highlight)
      .focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    } else if (this.permissionLabel) {
      Button({ type: ButtonType.Normal }) {
        UiIcon({
          glyph: this.permissionWarning ? $r('app.media.ui_shield_alert') : $r('app.media.ui_shield'),
          iconSize: 16,
          tint: this.permissionWarning ? $r('app.color.orca_status_working') : $r('app.color.orca_muted')
        })
      }
      .width(COMPOSER_BUTTON_SIZE)
      .height(COMPOSER_BUTTON_SIZE)
      .padding(0)
      .borderRadius(COMPOSER_BUTTON_RADIUS)
      .backgroundColor($r('app.color.orca_raised'))
      .flexShrink(0)
      .focusable(false)
      .focusOnTouch(false)
      .accessibilityText([
        localized($r('app.string.permission')),
        this.permissionLabel
      ].filter(part => part).join('，'))
      .onClick(() => {
        this.setInlinePicker('');
        this.onOptions();
      })
      .hoverEffect(HoverEffect.Highlight)
      .focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    }
  }

  @Builder
  contextRingControl() {
    Button({ type: ButtonType.Normal }) {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(20)
          .height(20)
          .border({ width: 2.8, color: this.contextTrackColor() })
          .borderRadius(10)
          .accessibilityLevel('no')
        if (this.contextArcValue() > 0) {
          Progress({ value: this.contextArcValue(), total: 100, type: ProgressType.Ring })
            .width(20)
            .height(20)
            .backgroundColor(Color.Transparent)
            .color(this.contextArcColor())
            .style({ strokeWidth: 2.8, shadow: false, enableScanEffect: false })
            .accessibilityLevel('no')
        }
      }.width(20).height(20)
    }
    .width(COMPOSER_BUTTON_SIZE)
    .height(COMPOSER_BUTTON_SIZE)
    .padding(0)
    .borderRadius(COMPOSER_BUTTON_RADIUS)
    .backgroundColor($r('app.color.orca_raised'))
    .flexShrink(0)
    .accessibilityText([this.contextText, localized($r('app.string.context_detail_a11y'))].filter(part => part).join('，'))
    .onClick(this.onContext)
    .hoverEffect(HoverEffect.Highlight)
    .focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
  }

  @Builder
  deliveryControl() {
    if (this.draftCanSend()) {
      Button({ type: ButtonType.Normal }) {
        UiIcon({ glyph: $r('app.media.ui_arrow_up'), tint: $r('app.color.orca_send_ink'), iconSize: 19 })
      }
      .width(COMPOSER_BUTTON_SIZE)
      .height(COMPOSER_BUTTON_SIZE)
      .padding(0)
      .borderRadius(COMPOSER_BUTTON_RADIUS)
      .backgroundColor($r('app.color.orca_primary'))
      .accessibilityText(this.queueSend ? localized($r('app.string.composer_queue_send')) : localized($r('app.string.composer_send')))
      .accessibilityDescription(this.canChooseDelivery ? localized($r('app.string.composer_delivery_hint')) : '')
      .onClick(() => { if (!this.deliveryOpen) { this.onSend(); } })
      .priorityGesture(LongPressGesture({ repeat: false }).onAction(() => {
        if (this.canChooseDelivery && this.draftCanSend()) {
          this.deliveryOpen = true;
        }
      }))
      .hoverEffect(HoverEffect.Highlight)
      .focusBox(actionFocus(true))
      .stateStyles({
        pressed: {
          .scale({ x: resolvePressScale(true, this.reducedEffects), y: resolvePressScale(true, this.reducedEffects) })
          .opacity(PRESS_OPACITY)
        },
        normal: { .scale({ x: 1, y: 1 }).opacity(1) }
      })
    } else if (this.showStop) {
      Button({ type: ButtonType.Normal }) {
        Stack().width(12).height(12).borderRadius(3).backgroundColor($r('app.color.orca_ink'))
      }
      .width(COMPOSER_BUTTON_SIZE)
      .height(COMPOSER_BUTTON_SIZE)
      .padding(0)
      .borderRadius(COMPOSER_BUTTON_RADIUS)
      .backgroundColor($r('app.color.orca_raised'))
      .accessibilityText(localized($r('app.string.composer_stop')))
      .enabled(this.canStop)
      .onClick(this.onStop)
      .hoverEffect(HoverEffect.Highlight)
      .focusBox(actionFocus())
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) } })
    } else if (this.draft.text.trim() || this.draft.attachments.length || this.draft.sending) {
      Stack() {
        if (this.draft.sending) {
          LoadingProgress().width(17).height(17).color($r('app.color.orca_send_disabled_ink'))
        } else {
          UiIcon({ glyph: $r('app.media.ui_arrow_up'), tint: $r('app.color.orca_send_disabled_ink'), iconSize: 19 })
        }
      }
      .width(COMPOSER_BUTTON_SIZE)
      .height(COMPOSER_BUTTON_SIZE)
      .borderRadius(COMPOSER_BUTTON_RADIUS)
      .backgroundColor($r('app.color.orca_send_disabled'))
      .accessibilityGroup(true)
      .accessibilityText(this.draft.sending ? localized($r('app.string.composer_sending')) : localized($r('app.string.composer_send_unavailable')))
    }
  }

  @Builder
  deliveryChoices() {
    Column() {
      IconListRow({ glyph: $r('app.media.ui_list_end'), label: localized($r('app.string.composer_queue')), detail: localized($r('app.string.composer_queue_detail')),
        selected: true, arrow: false, action: () => {
          this.deliveryOpen = false;
          this.onSend(true);
        } })
      Divider().strokeWidth(0.5).color($r('app.color.orca_outline'))
      IconListRow({ glyph: $r('app.media.ui_corner_down_right'), label: localized($r('app.string.composer_send_now')), detail: localized($r('app.string.composer_send_now_detail')),
        arrow: false, action: () => {
          this.deliveryOpen = false;
          this.onSend(false);
        } })
    }.width('100%').padding({ left: 12, right: 12, bottom: 12 }).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 6 }) {
      if (this.suggestionVisible()) {
        ForEach([this.suggestionToken], (token: string) => {
          this.suggestionRow(token)
        }, (token: string) => token)
      }
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, space: { main: LengthMetrics.vp(8) } }) {
        if (!this.expanded()) {
          this.addControl()
        }
        ChatRichInput({
          draft: this.draft,
          expanded: this.expanded(),
          compact: this.compact,
          editable: !this.draft.busy && !this.draft.pendingSend && !this.draft.pendingCommand,
          suggestionToken: this.suggestionToken,
          placeholder: localized($r('app.string.composer_placeholder')),
          suggestionAvailable: this.suggestionVisible(),
          onAcceptSuggestion: this.onAcceptSuggestion,
          onInput: (raw: string, caret: number) => {
            if (this.activeInlinePicker !== '') {
              this.setInlinePicker('');
            }
            this.draft.editText(raw, caret);
            this.onInput(raw, caret);
          },
          onEditingFocus: (focused: boolean) => this.setFocused(focused),
          canPasteImages: this.canPasteImages, onImage: this.onImage, onPasteImages: this.onPasteImages,
          onSend: () => {
            if (this.activeInlinePicker !== '') {
              this.setInlinePicker('');
            }
            if (this.draftCanSend()) { this.onSend(); }
          }
        }).width(this.expanded() ? '100%' : 0).flexGrow(this.expanded() ? 0 : 1)
          .flexShrink(this.expanded() ? 0 : 1)
        if (this.expanded()) {
          if (this.activeInlinePicker !== '') {
            this.inlinePickerTray()
          }
          Row({ space: 6 }) {
            this.addControl()
            if (this.canOptions) {
              this.modelOnlyControl()
              this.effortControl()
              this.permissionControl()
            }
            Blank()
            this.contextRingControl()
            this.deliveryControl()
          }.width('100%').flexShrink(0).padding({ top: 6 }).alignItems(VerticalAlign.Center)
        } else {
          this.contextRingControl()
          this.deliveryControl()
        }
      }.width('100%')
    }
    .width('100%')
    .constraintSize({ maxWidth: 780, minHeight: COMPOSER_IDLE_HEIGHT })
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Center)
    .padding(this.expanded() ? { left: 12, right: 10, top: 10, bottom: 10 } : COMPOSER_PILL_PADDING)
    .backgroundColor(resolveSurfaceMaterialForPreference('capsule', this.theme === 'dark', this.reducedEffects).backgroundColor)
    .backgroundBlurStyle(surfaceBlurStyle('capsule'), surfaceBlurOptions())
    .border(surfaceBorder('capsule', this.theme === 'dark'))
    .borderRadius(this.expanded() ? RADIUS.bubble : RADIUS.floating)
    .shadow(this.expanded() ?
      { radius: 16, color: this.theme === 'dark' ? 'rgba(0, 0, 0, 0.44)' : 'rgba(0, 0, 0, 0.12)', offsetX: 0, offsetY: 4 } :
      surfaceShadow('capsule', this.theme === 'dark'))
    .bindSheet($$this.deliveryOpen, this.deliveryChoices(), { title: { title: localized($r('app.string.composer_delivery')) }, height: 190,
      blurStyle: surfaceSheetBlurStyle(),
      backgroundColor: surfaceSheetBackground(this.theme === 'dark'), preferType: SheetType.BOTTOM, showClose: true })
  }
}

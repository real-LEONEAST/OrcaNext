import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import type { BotAttachmentFile } from '../rpc/BotItemAttachments';
import { RpcError } from '../rpc/RpcConnection';
import type { RuntimeRpc } from '../rpc/RuntimeRpc';
import { attachmentPartial, attachmentProblem, attachmentUpgrade, shareUnavailable, transferAttachment } from './AttachmentSave';
import { AttachmentAttempt, AttachmentDelivery, AttachmentSource, DeliveryStage, attachmentStatus } from './models/AttachmentDelivery';
import { actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { t } from './models/Localizer';
import { localized } from './models/Localized';
import { RADIUS } from './theme/Theme';
import { CHAT_META, ROW_TITLE_MEDIUM, TABULAR_NUMS_FEATURE } from './theme/Typography';

function fileGlyph(name: string): Resource {
  return /\.(hap|zip|hsp|app|tar|gz|7z)$/i.test(name) ? $r('app.media.repo_package') : $r('app.media.ui_file_text');
}

function fileSize(bytes: number): string {
  if (bytes < 1024) return bytes.toString() + ' B';
  if (bytes < 1048576) return (bytes / 1024).toFixed(1) + ' KiB';
  return (bytes / 1048576).toFixed(2) + ' MiB';
}

@Component
export struct BotAttachmentLink {
  @Prop name: string = '';
  @Prop available: boolean = false;
  open: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        UiIcon({ glyph: fileGlyph(this.name), tint: $r('app.color.orca_accent'), iconSize: 18 })
        Text(this.name).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_accent'))
          .wordBreak(WordBreak.BREAK_ALL).layoutWeight(1).textAlign(TextAlign.Start)
        if (this.available) {
          UiIcon({ glyph: $r('app.media.ui_chevron_right'), tint: $r('app.color.orca_muted'), iconSize: 14 })
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ top: 6, bottom: 6 })
      .borderRadius(RADIUS.control)
      .enabled(this.available).focusBox(actionFocus()).backgroundColor(Color.Transparent)
      .accessibilityText(this.name).onClick(() => { if (this.available) this.open(); })
  }
}

@Component
export struct BotItemAttachments {
  @Require @Prop @Watch('sourceChanged') file: BotAttachmentFile;
  service?: OrcaClientService;
  mediaRpc?: RuntimeRpc;
  @Prop @Watch('sourceChanged') hostId: string = '';
  @Prop @Watch('sourceChanged') runtimeId: string = '';
  @Prop @Watch('sourceChanged') connectionEpoch: number = 0;
  @Prop @Watch('sourceChanged') online: boolean = false;
  @Prop @Watch('sourceChanged') supported: boolean = false;
  onPreview?: (file: BotAttachmentFile) => boolean;
  @State private menuOpen: boolean = false;
  @State private busy: boolean = false;
  @State private canceled: boolean = false;
  @State private retry: boolean = false;
  @State private received: number = 0;
  @State private totalBytes: number = 0;
  @State private message: string = '';
  private share = false;
  private visible = false;
  private delivery?: AttachmentDelivery;
  private english = i18n.System.getAppPreferredLanguage().startsWith('en');

  aboutToAppear(): void {
    this.visible = true;
    this.sourceChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.detach();
  }

  private source(): AttachmentSource {
    return { hostId: this.hostId, runtimeId: this.runtimeId, connectionEpoch: this.connectionEpoch,
      path: this.file.path };
  }

  private sourceChanged(): void {
    if (!this.visible) return;
    const available = this.service && this.online && this.supported;
    if (available && this.delivery?.matches(this.source())) return;
    this.detach();
    if (this.service && available) {
      this.delivery = new AttachmentDelivery(this.service, this.source(), this.mediaRpc);
    }
  }

  private detach(): void {
    const partial = this.delivery?.release();
    this.delivery = undefined;
    this.menuOpen = false;
    this.busy = false;
    this.retry = false;
    this.canceled = false;
    this.message = '';
    this.totalBytes = 0;
    this.received = 0;
    // The card itself may disappear immediately on a disconnect or navigation.
    if (partial) {
      try {
        this.getUIContext().getPromptAction().showToast({ message: attachmentPartial() });
      } catch {
        // The window may already have been destroyed.
      }
    }
  }

  private progress(stage: DeliveryStage, received: number, total: number): void {
    this.received = received;
    this.totalBytes = total;
    switch (stage) {
      case 'download': this.message = t('bot_att_downloading', '正在下载'); break;
      case 'select': this.message = this.english ? 'Choose where to save' : '选择保存位置'; break;
      case 'copy': this.message = this.english ? 'Copying' : '正在复制'; break;
      case 'share': this.message = t('fm_share', '系统分享'); break;
    }
  }

  private cancel(): void {
    this.delivery?.cancel();
    this.canceled = true;
    this.message = this.english ? 'Canceling…' : '取消中…';
  }

  private async start(share: boolean): Promise<void> {
    this.sourceChanged();
    const delivery = this.delivery;
    const service = this.service;
    if (!delivery || !service || !this.visible || this.busy) return;
    const recheck = this.retry;
    this.retry = false;
    this.totalBytes = 0;
    let attempt: AttachmentAttempt;
    try {
      attempt = delivery.begin();
    } catch (error) {
      this.message = attachmentProblem(error as Error, share);
      return;
    }
    const source = delivery.source;
    const active = (): boolean => delivery.active(attempt) && this.online && this.supported &&
      delivery.matches(this.source());
    this.busy = true;
    this.canceled = false;
    this.share = share;
    this.progress('download', 0, 0);
    try {
      if (recheck) {
        await attachmentStatus(service, source.hostId, source.connectionEpoch, attempt.rpc, source.runtimeId);
      }
      if (!active()) throw new RpcError('canceled', 'Attachment request stopped');
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await transferAttachment(context, {
        rpc: attempt.rpc, path: source.path, runtimeId: source.runtimeId, connectionEpoch: source.connectionEpoch,
        share, active, targetStarted: () => { attempt.targetStarted = true; },
        progress: (stage, received, total) => {
          if (active()) this.progress(stage, received, total);
        }
      });
      if (!active()) throw new RpcError('canceled', 'Attachment request stopped');
      // The system does not report an empty target list. Keep the save option discoverable.
      this.message = share ? t('bot_att_share_opened', '已打开系统分享') + ' · ' +
        (this.english ? 'No recipient? ' : '没有接收应用？') + shareUnavailable() : t('bot_att_saved', '已保存');
    } catch (error) {
      if (delivery.current(attempt) && delivery.matches(this.source())) {
        const reason = attempt.canceled ? new RpcError('canceled', 'Canceled') : !delivery.connected() ?
          new RpcError('disconnected', 'Connection changed') : error as Error;
        this.retry = !(reason instanceof RpcError && reason.code === 'canceled');
        this.message = attachmentProblem(reason, share);
        if (attempt.targetStarted) this.message += ' ' + attachmentPartial();
        this.totalBytes = 0;
      }
    } finally {
      if (delivery.current(attempt)) {
        delivery.release(attempt);
        this.busy = false;
      }
    }
  }

  private status(): string {
    if (!this.online) return localized($r('app.string.session_disconnected'));
    if (!this.supported) return attachmentUpgrade();
    const size = this.totalBytes > 0 ? (this.busy ? fileSize(this.received) + ' / ' : '') + fileSize(this.totalBytes) : '';
    return [this.message, size].filter(value => value).join(' · ');
  }

  private openFile(): void {
    if (!this.visible || !this.online || !this.supported || this.busy ||
      !this.delivery?.matches(this.source()) || !this.delivery.connected()) return;
    if (!this.onPreview?.(this.file)) this.menuOpen = true;
  }

  private fileMenu(): MenuElement[] {
    const source = this.source();
    const run = (share: boolean): void => {
      if (this.visible && this.online && this.supported && !this.busy && this.delivery?.matches(source) &&
        this.delivery.matches(this.source())) this.start(share);
    };
    return [
      { value: localized($r('app.string.fm_save')), action: () => run(false) },
      { value: localized($r('app.string.fm_share')), action: () => run(true) }
    ];
  }

  build() {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          UiIcon({ glyph: fileGlyph(this.file.name), tint: $r('app.color.orca_secondary'), iconSize: 20 })
          Column({ space: 3 }) {
            Text(this.file.name).fontSize(ROW_TITLE_MEDIUM.fontSize).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink')).textAlign(TextAlign.Start).width('100%')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER)
            if (this.status()) {
              Text(this.status()).fontSize(CHAT_META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
                .fontColor(this.retry ? $r('app.color.orca_answer_destructive') : $r('app.color.orca_secondary'))
                .textAlign(TextAlign.Start).wordBreak(WordBreak.BREAK_WORD).width('100%')
            }
            if (this.busy && this.totalBytes > 0) {
              Progress({ value: this.received, total: this.totalBytes, type: ProgressType.Linear }).width('100%')
            }
          }.layoutWeight(1).constraintSize({ minWidth: 0 }).alignItems(HorizontalAlign.Start)
        }.width('100%')
      }.layoutWeight(1).constraintSize({ minHeight: this.status() ? 60 : 48, minWidth: 0 })
        .padding({ top: 6, bottom: 6 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .accessibilityText(this.file.name).accessibilityDescription(this.status()).focusBox(actionFocus())
        .enabled(!this.busy && this.online && this.supported)
        .onClick(() => this.openFile())
        .bindMenu(this.menuOpen, this.fileMenu(), { onDisappear: () => this.menuOpen = false })
      if (this.busy) {
        Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44, minWidth: 44 }).padding(0).borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_secondary')).fontSize(CHAT_META.fontSize)
          .focusBox(actionFocus()).enabled(!this.canceled).onClick(() => this.cancel())
      } else if (this.online && this.supported) {
        if (this.retry) {
          Button(localized($r('app.string.action_retry')), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 44, minWidth: 44 }).padding(0).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).fontSize(CHAT_META.fontSize)
            .focusBox(actionFocus()).onClick(() => this.start(this.share))
        } else {
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 18, tint: $r('app.color.orca_secondary') })
          }.width(44).height(44).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .accessibilityText(localized($r('app.string.chat_more_actions')) + '，' + this.file.name)
            .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).bindMenu(this.fileMenu())
        }
      }
    }.width('100%').padding({ left: 16, right: 16 }).alignItems(VerticalAlign.Center)
      .constraintSize({ minHeight: this.status() ? 60 : 48 })
  }
}

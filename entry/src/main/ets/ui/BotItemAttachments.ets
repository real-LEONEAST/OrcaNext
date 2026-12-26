import { common } from '@kit.AbilityKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import type { BotAttachmentFile } from '../rpc/BotItemAttachments';
import { ConnectionState } from '../session/HostSession';
import { attachmentProblem, attachmentUpgrade, transferAttachment } from './AttachmentSave';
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
  @Require @Prop file: BotAttachmentFile;
  service?: OrcaClientService;
  @Prop hostId: string = '';
  @Prop runtimeId: string = '';
  @Prop connectionEpoch: number = 0;
  @Prop online: boolean = false;
  @Prop supported: boolean = false;
  @State private busy: boolean = false;
  @State private canceled: boolean = false;
  @State private retry: boolean = false;
  @State private received: number = 0;
  @State private totalBytes: number = 0;
  @State private message: string = '';
  private share = false;
  private request = 0;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
  }

  private async start(share: boolean): Promise<void> {
    const service = this.service;
    if (!service || !this.visible || !this.online || !this.supported || this.busy) return;
    const hostId = this.hostId;
    const runtimeId = this.runtimeId;
    const connectionEpoch = this.connectionEpoch;
    const path = this.file.path;
    const request = ++this.request;
    const current = (): boolean => this.visible && this.request === request && this.file.path === path;
    this.busy = true;
    this.canceled = false;
    this.retry = false;
    this.received = 0;
    this.totalBytes = 0;
    this.share = share;
    this.message = t('bot_att_downloading', '正在下载');
    try {
      const rpc = service.rpcFor(hostId);
      const active = (): boolean => {
        if (!current() || this.canceled || !this.online || hostId !== this.hostId ||
          runtimeId !== this.runtimeId || connectionEpoch !== this.connectionEpoch) return false;
        const host = service.getHostSnapshot(hostId);
        return host?.state === ConnectionState.Connected && host.connectionEpoch === connectionEpoch &&
          service.rpcFor(hostId) === rpc;
      };
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await transferAttachment(context, {
        rpc, path, runtimeId, connectionEpoch, share, active,
        progress: (received, size, copying) => {
          if (active()) {
            this.received = received;
            this.totalBytes = size;
            if (copying) this.message = t('bot_att_saving', '正在保存');
          }
        }
      });
      if (active()) {
        this.message = share ? t('bot_att_share_opened', '已打开系统分享') : t('bot_att_saved', '已保存');
      } else if (current()) {
        this.message = this.stoppedMessage();
      }
    } catch (error) {
      if (current()) {
        this.retry = !this.canceled;
        this.message = this.canceled || !this.online || connectionEpoch !== this.connectionEpoch ?
          this.stoppedMessage() : attachmentProblem(error as Error, share);
      }
    } finally {
      if (current()) this.busy = false;
    }
  }

  private stoppedMessage(): string {
    return this.canceled ? localized($r('app.string.auto_status_canceled')) :
      localized($r('app.string.agent22_media_connection_changed'));
  }

  private status(): string {
    if (!this.online) return localized($r('app.string.session_disconnected'));
    if (!this.supported) return attachmentUpgrade();
    const size = this.totalBytes ? (this.busy ? fileSize(this.received) + ' / ' : '') + fileSize(this.totalBytes) : '';
    return [this.message, size].filter(value => value).join(' · ');
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        UiIcon({ glyph: fileGlyph(this.file.name), tint: $r('app.color.orca_accent'), iconSize: 20 })
        Text(this.file.name).fontSize(ROW_TITLE_MEDIUM.fontSize).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_ALL).layoutWeight(1)
      }.width('100%')
      if (this.status()) {
        Text(this.status()).fontSize(CHAT_META.fontSize).fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor(this.retry ? $r('app.color.orca_answer_destructive') : $r('app.color.orca_secondary'))
          .width('100%')
      }
      if (this.busy) {
        Progress({ value: this.received, total: this.totalBytes || 1, type: ProgressType.Linear }).width('100%')
        Button(localized($r('app.string.action_cancel'))).enabled(!this.canceled)
          .onClick(() => {
            this.canceled = true;
            this.message = this.stoppedMessage();
          })
      } else if (this.online && this.supported) {
        Flex({ wrap: FlexWrap.Wrap }) {
          Button(localized($r('app.string.fm_save'))).margin(3).onClick(() => this.start(false))
          Button(localized($r('app.string.fm_share'))).margin(3).onClick(() => this.start(true))
          if (this.retry) {
            Button(localized($r('app.string.action_retry'))).margin(3).onClick(() => this.start(this.share))
          }
        }.width('100%')
      }
    }.width('100%').padding(10).alignItems(HorizontalAlign.Start)
      .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
  }
}

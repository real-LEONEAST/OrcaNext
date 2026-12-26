import { localized } from './models/Localized';
import { webview } from '@kit.ArkWeb';
import { image } from '@kit.ImageKit';
import { fromBase64, toBase64, utf8 } from '../protocol/Bytes';
import type { OrcaClientService } from '../app/OrcaClientService';
import { BotAttachmentFile, botAttachmentFile } from '../rpc/BotItemAttachments';
import { ATTACHMENT_READ, ChatMediaRef, visualDocument, visualNavigationAllowed } from '../rpc/ChatMedia';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { BotItemAttachments } from './BotItemAttachments';
import { Notice } from './Chrome';

@Component
export struct ChatMediaSheet {
  rpc?: RuntimeRpc;
  media?: ChatMediaRef;
  sessionId: string = '';
  worktreeId: string = '';
  @Prop online: boolean = false;
  @Prop connectionEpoch: number = 0;
  imageLimit: number = 2048;
  private service?: OrcaClientService;
  private hostId = '';
  private runtimeId = '';
  private mediaEpoch = 0;
  private supported = false;
  @State private attachment?: BotAttachmentFile = undefined;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private page: string = '';
  @State private picture?: image.PixelMap = undefined;
  private request = 0;
  private visible = false;
  private readonly web = new webview.WebviewController();

  aboutToAppear(): void {
    this.visible = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.picture?.release().catch(() => {});
    this.picture = undefined;
    this.page = '';
  }

  private async load(): Promise<void> {
    const rpc = this.rpc;
    const media = this.media;
    if (!rpc || !media || !this.online || this.loading) {
      return;
    }
    const request = ++this.request;
    const epoch = this.connectionEpoch;
    const active = (): boolean => this.visible && request === this.request && this.online &&
      this.connectionEpoch === epoch;
    this.loading = true;
    this.problem = '';
    try {
      if (media.kind === 'file') {
        // The chat pane captures rpcFor(hostId) on tap. Recover that exact host, never the selected host.
        const service = this.getUIContext().getSharedLocalStorage()?.get<OrcaClientService>('orcaClient');
        const host = service?.listHostSnapshots().find(value => value.state === ConnectionState.Connected &&
          value.connectionEpoch === epoch && service.rpcFor(value.profile.hostId) === rpc);
        const file = botAttachmentFile(media.source);
        if (!host || !file) {
          this.problem = localized($r('app.string.agent22_media_read_error'));
          return;
        }
        const status = await rpc.status();
        if (active()) {
          this.service = service;
          this.hostId = host.profile.hostId;
          this.runtimeId = status.runtimeId;
          this.mediaEpoch = epoch;
          this.supported = status.capabilities?.includes(ATTACHMENT_READ) === true;
          this.attachment = file;
        }
      } else if (media.kind === 'visual') {
        const html = await rpc.readChatVisual(this.sessionId, media.source, active);
        if (active() && html) {
          this.page = toBase64(utf8(visualDocument(html, media.title)));
        } else if (active()) {
          this.problem = localized($r('app.string.agent22_media_empty_visual'));
        }
      } else {
        const data = await rpc.readChatImage(this.worktreeId, media.source, active);
        if (active() && data) {
          await this.decode(data, active);
        } else if (active()) {
          this.problem = localized($r('app.string.agent22_media_empty_image'));
        }
      }
    } catch {
      if (active()) {
        this.problem = localized($r('app.string.agent22_media_read_error'));
      }
    } finally {
      if (this.visible && request === this.request) {
        this.loading = false;
        if (!active()) {
          this.problem = localized($r('app.string.agent22_media_connection_changed'));
        }
      }
    }
  }

  private async decode(data: string, active: () => boolean): Promise<void> {
    const bytes = Uint8Array.from(fromBase64(data.slice(data.indexOf(',') + 1)));
    const source = image.createImageSource(bytes.buffer);
    try {
      const info = await source.getImageInfo();
      const width = info.size.width;
      const height = info.size.height;
      if (!active() || width <= 0 || height <= 0 || width * height > 64 * 1024 * 1024) {
        if (active()) {
          this.problem = localized($r('app.string.agent22_media_dimensions'));
        }
        return;
      }
      const scale = Math.min(1, this.imageLimit / Math.max(width, height));
      const picture = await source.createPixelMap({ desiredSize: { width: Math.max(1, Math.round(width * scale)),
        height: Math.max(1, Math.round(height * scale)) } });
      if (active()) {
        this.picture = picture;
      } else {
        await picture.release();
      }
    } finally {
      await source.release();
    }
  }

  private showPage(): void {
    try {
      this.web.loadData(this.page, 'text/html', 'base64');
    } catch {
      this.page = '';
      this.problem = localized($r('app.string.agent22_media_open_error'));
    }
  }

  build() {
    Column() {
      if (this.media?.kind === 'file' && this.attachment && this.mediaEpoch === this.connectionEpoch) {
        Scroll() {
          BotItemAttachments({ file: this.attachment, service: this.service, hostId: this.hostId,
            runtimeId: this.runtimeId, online: this.online, connectionEpoch: this.connectionEpoch,
            supported: this.supported })
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      } else if (this.page) {
        Text($r('app.string.agent22_media_static')).width('100%').fontSize(12)
          .fontColor($r('app.color.orca_muted')).padding({ top: 6, bottom: 6 })
        Web({ src: 'about:blank', controller: this.web })
          .width('100%').layoutWeight(1).javaScriptAccess(false).blockNetwork(true).fileAccess(false)
          .domStorageAccess(false).allowWindowOpenMethod(false).multiWindowAccess(false)
          .geolocationAccess(false)
          .onLoadIntercept(event => !visualNavigationAllowed(event?.data.getRequestUrl() ?? '', this.page))
          .onOverrideUrlLoading(request => !visualNavigationAllowed(request.getRequestUrl(), this.page))
          .onRenderExited(() => {
            this.page = '';
            this.problem = localized($r('app.string.agent22_media_open_error'));
          })
          .onControllerAttached(() => this.showPage())
      } else if (this.picture) {
        Image(this.picture).objectFit(ImageFit.Contain).width('100%').layoutWeight(1)
          .accessibilityText(this.media?.title ?? localized($r('app.string.agent22_media_image')))
      } else {
        Notice({ title: this.loading ? localized($r('app.string.tool_loading')) : this.problem || localized($r('app.string.session_disconnected')),
          action: this.online && !this.loading ? localized($r('app.string.action_retry')) : '', onAction: () => this.load() })
      }
    }.width('100%').height('100%').padding({ left: 12, right: 12, bottom: 12 })
  }
}

// Only visible activity images should hold decoded pixels or issue preview RPCs.
@Component
export struct BotItemPicture {
  @Require @Prop media: ChatMediaRef;
  rpc?: RuntimeRpc;
  @Prop connectionEpoch: number = 0;
  @State private visible: boolean = false;
  @State private expanded: boolean = false;

  @Builder
  preview() {
    ChatMediaSheet({ media: this.media, rpc: this.rpc, online: true, connectionEpoch: this.connectionEpoch })
  }

  build() {
    Column() {
      if (this.visible) {
        ChatMediaSheet({ media: this.media, rpc: this.rpc, online: true, connectionEpoch: this.connectionEpoch,
          imageLimit: 512 })
      }
    }.width('100%').height(156).accessibilityText(this.media.title)
      .onVisibleAreaChange([0], (visible: boolean) => this.visible = visible)
      .onClick(() => this.expanded = true)
      .bindSheet($$this.expanded, this.preview(), {
        title: { title: this.media.title }, height: SheetSize.LARGE, showClose: true
      })
  }
}

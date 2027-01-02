import { localized } from './models/Localized';
import { webview } from '@kit.ArkWeb';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fromBase64, toBase64, utf8 } from '../protocol/Bytes';
import type { OrcaClientService } from '../app/OrcaClientService';
import { BotAttachmentFile, botAttachmentFile } from '../rpc/BotItemAttachments';
import { visualDocument, visualNavigationAllowed } from '../rpc/ChatMedia';
import { RpcError } from '../rpc/RpcConnection';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { attachmentProblem } from './AttachmentSave';
import { BotItemAttachments } from './BotItemAttachments';
import { Notice, actionFocus } from './Chrome';
import { attachmentRpc, attachmentStatus } from './models/AttachmentDelivery';
import { ChatImageIdentity, ChatImageReads, ChatImageTicket, immutableChatAttachment, readScopedChatImage,
  safeImageFileName } from './models/ChatImageReads';
import type { ChatMediaRef } from './models/ChatMarkdown';
import type { PhotoGallery } from './models/PhotoLayout';
import { clampPanOffset, doubleTapZoom, ImageZoom, MIN_SCALE, pinchZoom } from './models/ImageZoom';
import { DISCLOSURE_MS, motionAnimateParam, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { CHAT_META, lineHeightFp } from './theme/Typography';

export const CHAT_THUMBNAIL_LIMIT = 512;
const CHAT_IMAGE_MAX_PIXELS = 64 * 1024 * 1024;

export interface DecodedChatImage {
  picture: image.PixelMap;
  bytes: number;
  width: number;
  height: number;
}

export async function decodeChatImage(data: string, limit: number,
  active: () => boolean): Promise<DecodedChatImage | undefined> {
  const bytes = Uint8Array.from(fromBase64(data.slice(data.indexOf(',') + 1)));
  const source = image.createImageSource(bytes.buffer);
  try {
    const info = await source.getImageInfo();
    const width = info.size.width;
    const height = info.size.height;
    if (!active() || width <= 0 || height <= 0 || width * height > CHAT_IMAGE_MAX_PIXELS) {
      return undefined;
    }
    const scale = Math.min(1, limit / Math.max(width, height));
    const targetWidth = Math.max(1, Math.round(width * scale));
    const targetHeight = Math.max(1, Math.round(height * scale));
    const picture = await source.createPixelMap({ desiredSize: { width: targetWidth, height: targetHeight } });
    if (!active()) {
      await picture.release();
      return undefined;
    }
    return { picture, bytes: targetWidth * targetHeight * 4, width: targetWidth, height: targetHeight };
  } finally {
    await source.release();
  }
}

export function decodeChatThumbnail(data: string,
  active: () => boolean): Promise<DecodedChatImage | undefined> {
  return decodeChatImage(data, CHAT_THUMBNAIL_LIMIT, active);
}

@Component
export struct ChatMediaSheet {
  @Prop hostTitle: string = '';
  rpc?: RuntimeRpc;
  @Prop @Watch('onMediaChanged') media?: ChatMediaRef = undefined;
  sessionId: string = '';
  worktreeId: string = '';
  @Prop @Watch('onConnectionChanged') online: boolean = false;
  @Prop @Watch('onConnectionChanged') connectionEpoch: number = 0;
  imageReads?: ChatImageReads<image.PixelMap>;
  imageHost: string = '';
  gallery?: PhotoGallery;
  @State private photoIndex: number = 0;
  private swipeFrom = -1;
  imageLimit: number = 2048;
  imageCurrent: () => boolean = () => true;
  private service?: OrcaClientService;
  private fileRpc?: RuntimeRpc;
  private hostId = '';
  private runtimeId = '';
  @State private mediaEpoch: number = 0;
  @State private attachment?: BotAttachmentFile = undefined;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private page: string = '';
  // Only picture is owned by the sheet. The preview belongs to the read queue.
  @State private picture?: image.PixelMap = undefined;
  @State private preview?: image.PixelMap = undefined;
  private previewTicket?: ChatImageTicket;
  private previewCurrent?: () => boolean;
  private neighbours: ChatImageTicket[] = [];
  @State private zoom: ImageZoom = { scale: 1, offsetX: 0, offsetY: 0 };
  private viewportW: number = 0;
  private viewportH: number = 0;
  private imageW: number = 0;
  private imageH: number = 0;
  private panStart?: ImageZoom;
  private pinchStart?: ImageZoom;
  private pinchX: number = 0;
  private pinchY: number = 0;
  private loadedMedia?: ChatMediaRef;
  private request = 0;
  private visible = false;
  private readonly web = new webview.WebviewController();
  private pageAttempts = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.photoIndex = this.gallery?.index ?? 0;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.loading = false;
    this.resetImage();
    this.page = '';
  }

  private resetImage(): void {
    this.swipeFrom = -1;
    this.panStart = undefined;
    this.pinchStart = undefined;
    this.imageW = 0;
    this.imageH = 0;
    this.zoom = { scale: 1, offsetX: 0, offsetY: 0 };
    this.preview = undefined;
    this.previewCurrent = undefined;
    this.previewTicket?.cancel();
    this.previewTicket = undefined;
    this.neighbours.forEach(ticket => ticket.cancel());
    this.neighbours = [];
    const owned = this.picture;
    this.picture = undefined;
    owned?.release().catch(() => {});
  }

  private invalidateImage(): void {
    this.request++;
    this.loading = false;
    this.resetImage();
    this.problem = localized($r('app.string.agent22_media_connection_changed'));
  }

  private onConnectionChanged(): void {
    if (!this.visible || this.media?.kind !== 'image') return;
    this.invalidateImage();
    if (this.online && this.imageCurrent()) this.load();
  }

  private currentMedia(): ChatMediaRef | undefined {
    return this.gallery ? this.gallery.images[this.photoIndex] : this.media;
  }

  private onMediaChanged(): void {
    if (this.gallery) {
      const initial = this.gallery.images[this.gallery.index];
      if (this.media?.kind !== 'image' || this.media.source !== initial.source ||
        this.media.allowOutsideWorktree !== initial.allowOutsideWorktree) this.invalidateImage();
      return;
    }
    if (!this.visible || (this.loadedMedia?.kind === this.media?.kind &&
      this.loadedMedia?.source === this.media?.source &&
      this.loadedMedia?.allowOutsideWorktree === this.media?.allowOutsideWorktree)) {
      return;
    }
    // Invalidate the old read before replacing the image, even if it is still decoding.
    this.request++;
    this.loading = false;
    this.attachment = undefined;
    this.page = '';
    this.load();
  }

  private async load(): Promise<void> {
    const rpc = this.rpc;
    const media = this.currentMedia();
    if (this.loading) {
      return;
    }
    this.resetImage();
    // Keep a snapshot: @Watch can also fire after an in-place source change.
    this.loadedMedia = media ? { kind: media.kind, source: media.source, title: media.title,
      allowOutsideWorktree: media.allowOutsideWorktree } : undefined;
    if (!rpc || !media || !this.online) {
      return;
    }
    const request = ++this.request;
    const epoch = this.connectionEpoch;
    const session = this.sessionId;
    const host = this.imageHost;
    const tree = this.worktreeId;
    const index = this.photoIndex;
    const kind = media.kind;
    const source = media.source;
    const permission = media.allowOutsideWorktree;
    const active = (): boolean => this.visible && request === this.request && this.online &&
      this.connectionEpoch === epoch && this.rpc === rpc && this.sessionId === session && this.worktreeId === tree &&
      this.imageHost === host && this.photoIndex === index && this.currentMedia()?.kind === kind &&
      this.currentMedia()?.source === source && this.currentMedia()?.allowOutsideWorktree === permission &&
      (kind !== 'image' || this.imageCurrent());
    this.loading = true;
    this.problem = '';
    if (media.kind === 'image' && this.imageReads) {
      this.subscribePreview(this.imageReads, media, request, active);
      return;
    }
    try {
      if (media.kind === 'file') {
        // The chat pane captures rpcFor(hostId) on tap. Recover that exact host, never the selected host.
        const service = this.getUIContext().getSharedLocalStorage()?.get<OrcaClientService>('orcaClient');
        const file = botAttachmentFile(media.source);
        if (!service || !file) {
          this.problem = localized($r('app.string.agent22_media_read_error'));
          return;
        }
        if (!this.hostId) {
          const hosts = service.listHostSnapshots().filter(value =>
            attachmentRpc(service, value.profile.hostId, epoch) === rpc);
          if (hosts.length !== 1) throw new RpcError('disconnected', 'Attachment host unavailable');
          this.hostId = hosts[0].profile.hostId;
          this.service = service;
          this.fileRpc = rpc;
        }
        if (service !== this.service || rpc !== this.fileRpc) {
          throw new RpcError('disconnected', 'Attachment service changed');
        }
        const status = await attachmentStatus(service, this.hostId, epoch, rpc, this.runtimeId);
        if (active()) {
          this.runtimeId = status.runtimeId;
          this.mediaEpoch = epoch;
          this.attachment = file;
        }
      } else if (media.kind === 'visual') {
        const html = await rpc.readChatVisual(this.sessionId, media.source, active);
        if (active() && html) {
          this.pageAttempts = 0;
          this.page = toBase64(utf8(visualDocument(html, media.title)));
        } else if (active()) {
          this.problem = localized($r('app.string.agent22_media_empty_visual'));
        }
      } else {
        const data = await readScopedChatImage(rpc, this.worktreeId, media.source, active, media.allowOutsideWorktree);
        if (active() && data) {
          await this.decode(data, active);
        } else if (active()) {
          this.problem = localized($r('app.string.agent22_media_empty_image'));
        }
      }
    } catch (error) {
      if (active()) {
        this.problem = media.kind === 'file' && error instanceof RpcError ? attachmentProblem(error, false) :
          localized($r('app.string.agent22_media_read_error'));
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

  private imageIdentity(media: ChatMediaRef): ChatImageIdentity {
    return { hostId: this.imageHost, sessionId: this.sessionId, worktreeId: this.worktreeId,
      connectionEpoch: this.connectionEpoch, source: media.source, allowOutsideWorktree: media.allowOutsideWorktree };
  }

  private subscribePreview(reads: ChatImageReads<image.PixelMap>, media: ChatMediaRef, request: number,
    active: () => boolean): void {
    this.previewCurrent = active;
    const ticket = reads.request(this.imageIdentity(media), this.online, this.visible, {
      current: active,
      reuseVisible: true,
      onInvalidated: () => {
        if (request === this.request) this.invalidateImage();
      },
      onLoaded: (pixel: image.PixelMap, width: number, height: number, original?: string) => {
        if (!active()) return;
        this.loading = false;
        this.imageW = width;
        this.imageH = height;
        this.preview = pixel;
        // Only a fresh remote/inline read supplies original bytes. Hits stay local until zoom or HD.
        if (original) this.loadFullImage(original);
      },
      onFailed: () => {
        if (request !== this.request) return;
        this.loading = false;
        this.problem = localized(active() ? $r('app.string.agent22_media_read_error') :
          $r('app.string.agent22_media_connection_changed'));
      }
    });
    if (!active()) {
      ticket.cancel();
      if (request === this.request) this.invalidateImage();
      return;
    }
    this.previewTicket = ticket;
    for (const index of [this.photoIndex - 1, this.photoIndex + 1]) {
      const next = this.gallery?.images[index];
      if (!next) continue;
      const identity = this.imageIdentity(next);
      const warm = reads.preheat(identity, () => active() && this.gallery?.images[index]?.source === identity.source &&
        this.gallery?.images[index]?.allowOutsideWorktree === identity.allowOutsideWorktree,
        CHAT_THUMBNAIL_LIMIT * CHAT_THUMBNAIL_LIMIT * 4);
      if (warm) this.neighbours.push(warm);
    }
  }

  private async loadFullImage(original?: string): Promise<void> {
    const media = this.loadedMedia;
    const active = this.previewCurrent;
    const rpc = this.rpc;
    if (this.loading || this.picture || !this.preview || !rpc || !active || media?.kind !== 'image') return;
    if (!active()) {
      this.invalidateImage();
      return;
    }
    const request = this.request;
    this.loading = true;
    this.problem = '';
    try {
      const data = original ?? await readScopedChatImage(rpc, this.worktreeId, media.source, active, media.allowOutsideWorktree);
      if (active() && data) await this.decode(data, active);
      else if (active()) this.problem = localized($r('app.string.agent22_media_empty_image'));
    } catch {
      if (active()) this.problem = localized($r('app.string.agent22_media_read_error'));
    } finally {
      if (request === this.request) {
        this.loading = false;
        if (!active()) this.invalidateImage();
      }
    }
  }

  private async decode(data: string, active: () => boolean): Promise<void> {
    const decoded = await decodeChatImage(data, this.imageLimit, active);
    if (decoded) {
      if (active()) {
        this.imageW = decoded.width;
        this.imageH = decoded.height;
        this.picture = decoded.picture;
        if (this.zoom.scale > 1) this.setZoom(this.zoom.scale, this.zoom.offsetX, this.zoom.offsetY);
      } else {
        await decoded.picture.release();
      }
    } else if (active()) {
      this.problem = localized($r('app.string.agent22_media_dimensions'));
    }
  }

  private setZoom(scale: number, x: number, y: number): void {
    const offset = clampPanOffset(x, y, scale, this.viewportW, this.viewportH, this.imageW, this.imageH);
    this.zoom = { scale, offsetX: offset.offsetX, offsetY: offset.offsetY };
  }

  private resizeViewport(size: SizeOptions): void {
    this.viewportW = Number(size.width);
    this.viewportH = Number(size.height);
    this.setZoom(this.zoom.scale, this.zoom.offsetX, this.zoom.offsetY);
  }

  private doubleTap(event: GestureEvent): void {
    this.swipeFrom = -1;
    const finger = event.fingerList.find((value: FingerInfo) => !!value);
    const next = doubleTapZoom(this.zoom.scale, finger?.localX ?? this.viewportW / 2,
      finger?.localY ?? this.viewportH / 2, this.viewportW, this.viewportH, this.imageW, this.imageH);
    const reduced = AppStorage.get<boolean>(REDUCED_EFFECTS_STORAGE_KEY) ?? false;
    this.getUIContext().animateTo(motionAnimateParam(DISCLOSURE_MS, reduced), () => {
      this.zoom = next;
    });
    if (next.scale > MIN_SCALE) this.loadFullImage();
  }

  private beginPinch(event: GestureEvent): void {
    this.swipeFrom = -1;
    this.panStart = undefined;
    this.pinchStart = this.zoom;
    this.pinchX = event.pinchCenterX - this.viewportW / 2;
    this.pinchY = event.pinchCenterY - this.viewportH / 2;
    this.updatePinch(event);
  }

  private updatePinch(event: GestureEvent): void {
    const start = this.pinchStart;
    if (!start) return;
    const next = pinchZoom(start.scale, start.offsetX, start.offsetY, event.scale, this.pinchX, this.pinchY,
      event.pinchCenterX - this.viewportW / 2, event.pinchCenterY - this.viewportH / 2);
    this.setZoom(next.scale, next.offsetX, next.offsetY);
    if (next.scale > MIN_SCALE && !this.problem) this.loadFullImage();
  }

  private canSwipe(): boolean {
    return !!this.gallery && this.gallery.images.length > 1 && this.zoom.scale === MIN_SCALE && !this.pinchStart;
  }

  private finishSwipe(event: GestureEvent): void {
    const from = this.swipeFrom;
    this.swipeFrom = -1;
    if (!this.canSwipe() || !this.gallery || from !== this.photoIndex || Math.abs(event.offsetX) < 32 ||
      Math.abs(event.offsetX) <= Math.abs(event.offsetY)) return;
    const index = from + (event.offsetX < 0 ? 1 : -1);
    if (!this.gallery.images[index] || !this.visible || !this.online || !this.imageCurrent()) return;
    // Subscribe the new foreground before returning the previous prefetch tickets.
    const previous = this.neighbours;
    this.neighbours = [];
    this.request++;
    this.loading = false;
    this.photoIndex = index;
    this.load();
    previous.forEach(ticket => ticket.cancel());
  }

  private judgeGesture(info: GestureInfo, event: BaseGestureEvent): GestureJudgeResult {
    // Only the horizontal recognizer can win at fit. Vertical motion belongs to bindSheet.
    if (info.tag === 'photoPage') {
      const pan = event as PanGestureEvent;
      return this.canSwipe() && Math.abs(pan.offsetX) > Math.abs(pan.offsetY) ?
        GestureJudgeResult.CONTINUE : GestureJudgeResult.REJECT;
    }
    if (this.gallery && !this.preview && !this.picture) return GestureJudgeResult.REJECT;
    if (info.type === GestureControl.GestureType.PAN_GESTURE && (this.zoom.scale <= MIN_SCALE || this.pinchStart)) {
      return GestureJudgeResult.REJECT;
    }
    return GestureJudgeResult.CONTINUE;
  }

  private updatePan(event: GestureEvent): void {
    const start = this.panStart;
    if (!start || this.pinchStart || this.zoom.scale <= MIN_SCALE) return;
    this.setZoom(start.scale, start.offsetX + event.offsetX, start.offsetY + event.offsetY);
  }

  // The initial about:blank can finish after the controller attaches and replace the preview,
  // so load once more when that blank page ends.
  private showPage(): void {
    if (!this.page || this.pageAttempts >= 2) {
      return;
    }
    this.pageAttempts++;
    try {
      this.web.loadData(this.page, 'text/html', 'base64');
    } catch {
      this.page = '';
      this.problem = localized($r('app.string.agent22_media_open_error'));
    }
  }

  private mediaTitle(): string {
    const media = this.currentMedia();
    if (!media) {
      return localized($r('app.string.agent22_media_title'));
    }
    if (media.title && media.title.trim()) {
      return media.title.trim();
    }
    if (media.kind === 'visual') {
      return localized($r('app.string.agent22_media_visual'));
    }
    if (media.kind === 'file') {
      return localized($r('app.string.agent22_media_file_attachment'));
    }
    return localized($r('app.string.agent22_media_image'));
  }

  private showMediaTitle(): boolean {
    return (this.gallery?.images.length ?? 0) > 1 || this.hostTitle !== this.mediaTitle();
  }

  build() {
    Column() {
      if (this.media && this.media.kind !== 'file' && (this.showMediaTitle() || (this.preview && !this.picture))) {
        Row({ space: 8 }) {
          if (this.showMediaTitle()) {
            Text(this.mediaTitle()).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_ink')).layoutWeight(1).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Blank()
          }
          if (this.gallery && this.gallery.images.length > 1) {
            Text((this.photoIndex + 1).toString() + ' / ' + this.gallery.images.length.toString())
              .fontSize(14).fontColor($r('app.color.orca_secondary'))
          }
          if (this.preview && !this.picture) {
            Button(this.loading ? localized($r('app.string.loading')) :
              (this.problem ? localized($r('app.string.action_retry')) + ' HD' : 'HD'), { type: ButtonType.Normal })
              .height(36).borderRadius(RADIUS.tile).fontSize(14)
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_accent'))
              .enabled(!this.loading && this.online).onClick(() => this.loadFullImage())
          }
        }.width('100%').padding({ top: 8, bottom: 8 })
      }
      if (this.media?.kind === 'file' && this.attachment && this.mediaEpoch === this.connectionEpoch) {
        Scroll() {
          BotItemAttachments({ file: this.attachment, service: this.service, mediaRpc: this.fileRpc,
            hostId: this.hostId, runtimeId: this.runtimeId, online: this.online,
            connectionEpoch: this.connectionEpoch, supported: true })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      } else if (this.page) {
        Text($r('app.string.agent22_media_static')).width('100%').fontSize(12)
          .fontColor($r('app.color.orca_muted')).padding({ top: 6, bottom: 6 })
        Web({ src: 'about:blank', controller: this.web })
          .width('100%').layoutWeight(1).javaScriptAccess(false).blockNetwork(true).fileAccess(false)
          .domStorageAccess(false).allowWindowOpenMethod(false).multiWindowAccess(false)
          .geolocationAccess(false)
          .onLoadIntercept(event => {
            const url = event?.data.getRequestUrl() ?? '';
            const blocked = !visualNavigationAllowed(url, this.page);
            if (blocked) {
              hilog.warn(0x0000, 'OrcaNext', 'visual load blocked url=%{public}s length=%{public}d',
                url.slice(0, 40), url.length);
            }
            return blocked;
          })
          .onOverrideUrlLoading(request => !visualNavigationAllowed(request.getRequestUrl(), this.page))
          .onRenderExited(() => {
            this.page = '';
            this.problem = localized($r('app.string.agent22_media_open_error'));
          })
          .onControllerAttached(() => this.showPage())
          .onPageEnd(event => {
            if ((event?.url ?? '').startsWith('about:blank')) {
              this.showPage();
            }
          })
      } else if (this.picture && this.imageLimit === CHAT_THUMBNAIL_LIMIT) {
        // Inline BotItemPicture keeps its parent tap and list scrolling.
        Image(this.picture).objectFit(ImageFit.Contain).width('100%').height('100%').layoutWeight(1)
          .constraintSize({ maxWidth: '100%', maxHeight: '100%' })
          .accessibilityText(this.mediaTitle())
      } else if (this.picture || this.preview || this.gallery) {
        Stack() {
          if (this.picture || this.preview) {
            Image(this.picture ?? this.preview!).objectFit(ImageFit.Contain).width('100%').height('100%')
              .draggable(false).hitTestBehavior(HitTestMode.None).accessibilityText(this.mediaTitle())
              .scale({ x: this.zoom.scale, y: this.zoom.scale })
              .translate({ x: this.zoom.offsetX, y: this.zoom.offsetY })
          } else {
            this.mediaStatus()
          }
        }.width('100%').layoutWeight(1).clip(true)
        .onSizeChange((_, size) => this.resizeViewport(size))
        .priorityGesture(GestureGroup(GestureMode.Parallel,
          TapGesture({ count: 2 }).onAction((event: GestureEvent) => this.doubleTap(event)),
          PinchGesture({ fingers: 2, distance: 1 })
            .onActionStart((event: GestureEvent) => this.beginPinch(event))
            .onActionUpdate((event: GestureEvent) => this.updatePinch(event))
            .onActionEnd(() => this.pinchStart = undefined)
            .onActionCancel(() => this.pinchStart = undefined),
          PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 16 }).tag('photoPage')
            .onActionStart(() => this.swipeFrom = this.canSwipe() ? this.photoIndex : -1)
            .onActionEnd((event: GestureEvent) => this.finishSwipe(event))
            .onActionCancel(() => this.swipeFrom = -1),
          PanGesture({ fingers: 1, direction: PanDirection.All, distance: 5 })
            .onActionStart((event: GestureEvent) => {
              this.panStart = this.zoom;
              this.updatePan(event);
            })
            .onActionUpdate((event: GestureEvent) => this.updatePan(event))
            .onActionEnd(() => this.panStart = undefined)
            .onActionCancel(() => this.panStart = undefined)
        ))
        .onGestureJudgeBegin((info: GestureInfo, event: BaseGestureEvent) => this.judgeGesture(info, event))
      } else {
        this.mediaStatus()
      }
    }.width('100%').height('100%').padding({ left: 12, right: 12, bottom: 12 })
  }

  @Builder
  mediaStatus() {
    Notice({ title: this.loading ? localized($r('app.string.tool_loading')) : this.problem ||
      (this.attachment && this.online ? localized($r('app.string.agent22_media_connection_changed')) :
      localized($r('app.string.session_disconnected'))),
      action: this.online && !this.loading ? localized($r('app.string.action_retry')) : '', onAction: () => this.load() })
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

  private previewTitle(): string {
    return this.media.title.trim() || localized($r('app.string.agent22_media_image'));
  }

  @Builder
  preview() {
    ChatMediaSheet({ media: this.media, rpc: this.rpc, online: true, connectionEpoch: this.connectionEpoch,
      hostTitle: this.previewTitle() })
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
        title: { title: this.previewTitle() }, height: SheetSize.LARGE, showClose: true
      })
  }
}

// Message and table images share the visible-only, bounded queue owned by ChatPane.
@Component
export struct ChatImageThumbnail {
  @Prop showName: boolean = true;
  @Prop userPhoto: boolean = false;
  @Prop card: boolean = false;
  @Prop behind: boolean = false;
  @State private ratio: number = 4 / 3;
  @Require @Prop @Watch('onMediaChanged') media: ChatMediaRef;
  imageReads?: ChatImageReads<image.PixelMap> = undefined;
  @Prop @Watch('onConnectionChanged') hostId: string = '';
  @Prop @Watch('onConnectionChanged') sessionId: string = '';
  @Prop @Watch('onConnectionChanged') worktreeId: string = '';
  @Prop @Watch('onConnectionChanged') connectionEpoch: number = 0;
  @Prop @Watch('onConnectionChanged') online: boolean = false;
  @Prop canOpenMedia: boolean = false;
  onMedia: (media: ChatMediaRef) => void = () => {};
  @State private loading: boolean = false;
  @State private failed: boolean = false;
  @State private picture?: image.PixelMap = undefined;
  private visibleFlag: boolean = false;
  private requestId = 0;
  private ticket?: ChatImageTicket = undefined;
  private loadingTimer = -1;

  aboutToDisappear(): void {
    this.visibleFlag = false;
    this.unload();
  }

  private onMediaChanged(): void {
    this.load();
  }

  private onConnectionChanged(): void {
    this.load();
  }

  private unload(): void {
    this.requestId++;
    clearTimeout(this.loadingTimer);
    this.picture = undefined;
    this.ticket?.cancel();
    this.ticket = undefined;
    this.loading = false;
    this.failed = false;
  }

  private load(): void {
    this.unload();
    if (!this.visibleFlag || !this.online) {
      return;
    }
    const reads = this.imageReads;
    if (!reads) {
      this.failed = true;
      return;
    }
    const media = this.media;
    if (media.kind !== 'image' || !media.source) {
      this.failed = true;
      return;
    }
    const request = this.requestId;
    // Fast local hits keep a stable frame without flashing a remote loading message.
    if (immutableChatAttachment(media.source)) {
      this.loadingTimer = setTimeout(() => {
        if (request === this.requestId && !this.picture && !this.failed) this.loading = true;
      }, 150);
    } else {
      this.loading = true;
    }
    const identity: ChatImageIdentity = {
      hostId: this.hostId,
      connectionEpoch: this.connectionEpoch,
      sessionId: this.sessionId,
      worktreeId: this.worktreeId,
      source: media.source,
      allowOutsideWorktree: media.allowOutsideWorktree
    };
    const ticket = reads.request(identity, true, true, {
      current: () => request === this.requestId && this.visibleFlag && this.online &&
        this.hostId === identity.hostId && this.connectionEpoch === identity.connectionEpoch &&
        this.sessionId === identity.sessionId && this.worktreeId === identity.worktreeId &&
        this.media.kind === 'image' && this.media.source === identity.source &&
        this.media.allowOutsideWorktree === identity.allowOutsideWorktree,
      onInvalidated: () => {
        if (request === this.requestId) this.unload();
      },
      onLoaded: (pixel: image.PixelMap, width: number, height: number) => {
        if (request !== this.requestId) {
          return;
        }
        this.loading = false;
        this.failed = false;
        this.ratio = width > 0 && height > 0 ? width / height : 4 / 3;
        this.picture = pixel;
      },
      onFailed: () => {
        if (request !== this.requestId) {
          return;
        }
        this.loading = false;
        this.failed = true;
      }
    });
    if (request === this.requestId) {
      this.ticket = ticket;
    } else {
      ticket.cancel();
    }
  }

  private displayName(): string {
    if (!this.showName) return localized($r('app.string.agent22_media_image'));
    const name = safeImageFileName(this.media.title, this.media.source);
    return name || localized($r('app.string.agent22_media_image'));
  }

  private statusText(): string {
    if (!this.online) {
      return localized($r('app.string.session_disconnected'));
    }
    if (this.loading) {
      return localized($r('app.string.tool_loading'));
    }
    return this.failed && this.media.source ? localized($r('app.string.agent22_media_read_error')) : '';
  }

  private openImage(): void {
    if (this.picture && this.canOpenMedia && this.online) {
      this.onMedia(this.media);
    }
  }

  @Builder
  pictureFrame() {
    Image(this.picture!)
      .width('100%').aspectRatio(this.card ? 1.2 : this.userPhoto ? this.ratio : 4 / 3)
      .objectFit(this.card ? ImageFit.Cover : ImageFit.Contain).draggable(false)
      .constraintSize({ maxWidth: this.userPhoto && !this.card ? Math.min(200, 240 * this.ratio) : 200 })
      .backgroundColor(this.userPhoto ? Color.Transparent : $r('app.color.orca_panel'))
      .border({ width: this.userPhoto ? 0 : 0.5, color: $r('app.color.orca_border_subtle') })
      .borderRadius(RADIUS.control).clip(true)
      .accessibilityText(localized($r('app.string.agent22_media_open_image')) + '，' + this.displayName())
      .onClick(() => this.openImage())
  }

  @Builder
  placeholderFrame() {
    Column({ space: 5 }) {
      if (!this.behind) {
        if (this.loading) {
          LoadingProgress().width(22).height(22).color($r('app.color.orca_secondary'))
        } else {
          SymbolGlyph($r('sys.symbol.picture')).fontSize(22).fontColor([$r('app.color.orca_secondary')])
        }
        if (this.online && this.failed && this.media.source) {
          Button(localized($r('app.string.action_retry')), { type: ButtonType.Normal }).height(32)
            .borderRadius(RADIUS.tile).backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
            .onClick(() => this.load())
        } else {
          Text(this.statusText() || localized($r('app.string.agent22_media_image')))
            .fontSize(13).minFontSize(10).maxFontSize(13).maxLines(2).textAlign(TextAlign.Center)
            .fontColor($r('app.color.orca_secondary')).padding({ left: 6, right: 6 })
        }
      }
    }.width('100%').aspectRatio(this.card ? 1.2 : 4 / 3).constraintSize({ minHeight: 76 })
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.behind ? $r('app.color.orca_panel') : $r('app.color.orca_raised'))
      .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
      .borderRadius(RADIUS.control).clip(true)
      .accessibilityText(this.displayName() + '，' + this.statusText())
  }

  build() {
    Column({ space: 6 }) {
      if (this.picture) {
        this.pictureFrame()
      } else {
        this.placeholderFrame()
      }
      if (this.showName) {
        Text(this.displayName()).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
          .fontColor($r('app.color.orca_secondary')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').accessibilityLevel('no')
      }
    }.width('100%').constraintSize({ maxWidth: 200 }).alignItems(HorizontalAlign.Start)
      .onVisibleAreaChange([0], (visible: boolean) => {
        if (visible === this.visibleFlag) {
          return;
        }
        this.visibleFlag = visible;
        if (visible) {
          this.load();
        } else {
          this.unload();
        }
      })
  }
}

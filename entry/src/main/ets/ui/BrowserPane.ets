import { common } from '@kit.AbilityKit';
import { uiObserver, window } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import type { OrcaClientService } from '../app/OrcaClientService';
import {
  BrowserEvent, BrowserFrame, browserFrameImageBytes, BrowserFrameMetadata, BrowserSize, BrowserTabInfo
} from '../rpc/BrowserProtocol';
import { BrowserCast, BrowserCredentials, BrowserNavigation } from '../rpc/BrowserRpc';
import { RpcError } from '../rpc/RpcConnection';
import { Notice, actionFocus } from './Chrome';
import { GroupedCard } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';
import { BrowserGeometry, BrowserPoint, browserGeometry, browserPoint, browserWheelDelta } from './models/BrowserViewport';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { friendlyError, sendError } from './models/Presentation';
import { CHAT_META, ROW_SUBTITLE, SECTION_HEADER, lineHeightFp } from './theme/Typography';

const FIRST_FRAME_TIMEOUT = 12000;
const TOUCH_DISTANCE = 7;
const WHEEL_INTERVAL = 45;
function permissionLabel(name: string): string {
  switch (name) {
    case 'camera': return localized($r('app.string.web_perm_camera'));
    case 'microphone': return localized($r('app.string.web_perm_microphone'));
    case 'location': return localized($r('app.string.web_perm_location'));
    case 'notifications': return localized($r('app.string.web_perm_notifications'));
    case 'clipboard': return localized($r('app.string.web_perm_clipboard'));
    case 'midi': return localized($r('app.string.web_perm_midi'));
    case 'window-management': return localized($r('app.string.web_perm_window'));
    case 'idle-detection': return localized($r('app.string.web_perm_idle'));
    case 'local-network': return localized($r('app.string.web_perm_local_network'));
    default: return name;
  }
}

interface PaintedGeometry {
  metadata: BrowserFrameMetadata;
  size: BrowserSize;
}

interface PageTouch {
  id: number;
  x: number;
  y: number;
  anchor: BrowserPoint;
  scrolling: boolean;
}

interface PageWheel {
  anchor: BrowserPoint;
  dx: number;
  dy: number;
}

function displayAddress(value?: string): string {
  return value && value !== 'about:blank' ? value : '';
}

function streamError(error: Error): string {
  if (error instanceof RpcError) {
    if (['method_not_found', 'unknown_method', 'browser_unavailable', 'forbidden'].includes(error.code)) {
      return localized($r('app.string.web_unsupported'));
    }
    if (error.code === 'browser_ended') {
      return localized($r('app.string.web_share_ended'));
    }
  }
  return friendlyError(error, localized($r('app.string.web_read_failed')));
}

@Component
export struct BrowserPane {
  @Require service?: OrcaClientService = undefined;
  @Require @Prop hostId: string = '';
  @Require @Prop worktreeId: string = '';
  @Require @Prop pageId: string = '';
  @Prop @Watch('syncTab') tab?: BrowserTabInfo = undefined;
  @Prop @Watch('syncConnection') unavailable: string = '';
  @Prop @Watch('syncConnection') online: boolean = false;
  @Prop @Watch('syncConnection') connectionEpoch: number = 0;
  @Prop pagePrompts: boolean = false;
  @Prop historyState: boolean = false;
  @Prop canStop: boolean = false;

  @State private wanted: boolean = false;
  @State private foreground: boolean = false;
  @State private ready: boolean = false;
  @State private picture?: image.PixelMap = undefined;
  @State private painted?: PaintedGeometry = undefined;
  @State private viewport: BrowserSize = { width: 0, height: 0 };
  @State private zoom: number = 1;
  @State private address: string = '';
  @State private tabState?: BrowserTabInfo = undefined;
  @State private fault: string = '';
  @State private actionError: string = '';
  @State private busy: boolean = false;
  @State private keyboard: boolean = false;
  @State private entry: string = '';
  @State private dialog?: BrowserEvent = undefined;
  @State private prompt?: BrowserEvent = undefined;
  @State private promptText: string = '';
  @State private username: string = '';
  @State private password: string = '';
  @State private explainOpen: boolean = false;

  private cast?: BrowserCast;
  private castEpoch = 0;
  private generation = 0;
  private appeared = false;
  private visibleArea = false;
  private routeVisible = true;
  private destinationId = '';
  private windowRef?: window.Window;
  private addressEdited = false;
  private frameTimer = -1;
  private pendingFrame?: BrowserFrame;
  private decoding = false;
  private priorPicture?: image.PixelMap;
  private touch?: PageTouch;
  private wheel?: PageWheel;
  private wheelTimer = -1;
  private wheelInFlight = false;

  private readonly windowEvent = (event: window.WindowEventType): void => {
    if (event === window.WindowEventType.WINDOW_HIDDEN || event === window.WindowEventType.WINDOW_DESTROYED) {
      this.foreground = false;
      this.syncConnection();
    } else if (event === window.WindowEventType.WINDOW_SHOWN) {
      this.foreground = true;
      this.syncConnection();
    }
  };

  private readonly destinationEvent = (event: uiObserver.NavDestinationInfo): void => {
    const id = this.destinationId || this.queryNavDestinationInfo()?.navDestinationId;
    if (!id || id !== event.navDestinationId) {
      return;
    }
    this.destinationId = id;
    if (event.state === uiObserver.NavDestinationState.ON_WILL_HIDE ||
      event.state === uiObserver.NavDestinationState.ON_HIDDEN ||
      event.state === uiObserver.NavDestinationState.ON_WILL_DISAPPEAR) {
      this.routeVisible = false;
      this.syncConnection();
    } else if (event.state === uiObserver.NavDestinationState.ON_SHOWN) {
      this.routeVisible = true;
      this.syncConnection();
    }
  };

  aboutToAppear(): void {
    this.appeared = true;
    this.routeVisible = true;
    this.syncTab();
    this.getUIContext().getUIObserver().on('navDestinationUpdate', this.destinationEvent);
    this.observeWindow();
  }

  private async observeWindow(): Promise<void> {
    const ui = this.getUIContext();
    const name = ui.getWindowName();
    const context = ui.getHostContext() as common.UIAbilityContext;
    try {
      const mainWindow = name ? window.findWindow(name) : await window.getLastWindow(context);
      if (this.appeared) {
        mainWindow.on('windowEvent', this.windowEvent);
        this.windowRef = mainWindow;
        this.foreground = mainWindow.isWindowShowing();
        this.syncConnection();
      }
    } catch (_) {
      if (this.appeared) {
        this.fault = localized($r('app.string.web_foreground_unknown'));
      }
    }
  }

  aboutToDisappear(): void {
    this.appeared = false;
    this.getUIContext().getUIObserver().off('navDestinationUpdate', this.destinationEvent);
    try {
      this.windowRef?.off('windowEvent', this.windowEvent);
    } catch (_) {
      // The window may already be gone.
    }
    this.windowRef = undefined;
    this.foreground = false;
    this.visibleArea = false;
    this.destinationId = '';
    this.release();
  }

  private applyTab(tab?: BrowserTabInfo): void {
    this.tabState = tab;
    if (!this.addressEdited && typeof tab?.url === 'string') {
      this.address = displayAddress(tab.url);
    }
    if (tab?.certificateFailure || tab?.loadError) {
      this.clearPointer();
    }
  }

  private syncTab(): void {
    if (this.tab?.browserPageId === this.pageId) {
      this.applyTab(this.tab);
    }
  }

  private startViewing(): void {
    this.wanted = true;
    this.fault = '';
    this.syncConnection();
  }

  private stopViewing(): void {
    this.wanted = false;
    this.fault = '';
    this.release();
  }

  private syncConnection(): void {
    if (!this.appeared || !this.foreground || !this.visibleArea || !this.routeVisible || !this.online || this.unavailable) {
      this.release();
      return;
    }
    if (this.cast && this.castEpoch !== this.connectionEpoch) {
      this.release();
    }
    if (!this.wanted || this.cast || this.fault || !this.service || !this.pageId) {
      return;
    }
    const generation = ++this.generation;
    this.castEpoch = this.connectionEpoch;
    try {
      this.cast = this.service.rpcFor(this.hostId).browser.view(this.worktreeId, this.pageId, this.castEpoch,
        this.pagePrompts, {
          onEvent: (event: BrowserEvent) => {
            if (generation === this.generation) {
              this.receiveEvent(event);
            }
          },
          onFrame: (frame: BrowserFrame) => {
            if (generation === this.generation) {
              this.pendingFrame = frame;
              this.decodeFrame();
            }
          },
          onError: (error: Error) => {
            if (generation === this.generation) {
              this.release();
              if (!(error instanceof RpcError) || error.code !== 'disconnected') {
                this.fault = streamError(error);
              }
            }
          }
        });
    } catch (error) {
      this.fault = streamError(error as Error);
    }
  }

  private release(): void {
    const cast = this.cast;
    this.cast = undefined;
    this.generation++;
    cast?.close();
    clearTimeout(this.frameTimer);
    this.clearPointer();
    const picture = this.picture;
    this.picture = undefined;
    this.painted = undefined;
    picture?.release().catch(() => {});
    this.priorPicture?.release().catch(() => {});
    this.priorPicture = undefined;
    this.pendingFrame = undefined;
    this.wheelInFlight = false;
    this.ready = false;
    this.busy = false;
    this.keyboard = false;
    this.entry = '';
    this.dialog = undefined;
    this.prompt = undefined;
    this.promptText = '';
    this.username = '';
    this.password = '';
    this.explainOpen = false;
    this.addressEdited = false;
    this.actionError = '';
    this.zoom = 1;
    this.syncTab();
  }

  private receiveEvent(event: BrowserEvent): void {
    if (event.type === 'ready') {
      if (event.tab) {
        const incoming = event.tab;
        const previous = this.tab;
        const tab: BrowserTabInfo = {
          browserPageId: incoming.browserPageId ?? previous?.browserPageId,
          url: incoming.url ?? previous?.url,
          loading: incoming.loading ?? previous?.loading,
          canGoBack: incoming.canGoBack ?? previous?.canGoBack,
          canGoForward: incoming.canGoForward ?? previous?.canGoForward,
          certificateFailure: incoming.certificateFailure === undefined ? previous?.certificateFailure :
            incoming.certificateFailure,
          loadError: incoming.loadError === undefined ? previous?.loadError : incoming.loadError
        };
        this.applyTab(tab);
      }
      this.ready = true;
      const generation = this.generation;
      this.frameTimer = setTimeout(() => {
        if (generation === this.generation) {
          this.release();
          this.fault = localized($r('app.string.web_frame_timeout'));
        }
      }, FIRST_FRAME_TIMEOUT);
    } else if (event.type === 'dialog' || event.type === 'dialogClosed') {
      this.dialog = event.type === 'dialog' ? event : undefined;
      this.promptText = this.dialog?.defaultPromptText ?? '';
      this.explainOpen = false;
      this.actionError = '';
      this.clearPointer();
    } else if (event.type === 'pagePrompt' && event.request?.requestId && event.request.details) {
      if (event.request.requestId !== this.prompt?.request?.requestId) {
        this.username = '';
        this.password = '';
      }
      this.explainOpen = false;
      this.prompt = event;
      this.actionError = '';
      this.clearPointer();
    } else if (event.type === 'pagePromptClosed' && event.requestId === this.prompt?.request?.requestId) {
      this.clearPrompt();
    }
  }

  private clearPrompt(): void {
    this.prompt = undefined;
    this.username = '';
    this.password = '';
  }

  private permissions(): string {
    const permissions = this.prompt?.request?.details.permissions;
    return Array.isArray(permissions) ? permissions.map(item => permissionLabel(item)).join('、') : '';
  }

  private promptTitle(): string {
    const kind = this.prompt?.request?.kind;
    if (kind === 'site-permission') {
      return localized($r('app.string.web_permission'));
    }
    if (kind === 'http-auth') {
      return localized($r('app.string.web_login_required'));
    }
    return localized($r('app.string.web_open_external'));
  }

  private promptOrigin(): string {
    return this.prompt?.request?.details.origin ?? localized($r('app.string.web_origin_unknown'));
  }

  private longMessage(): boolean {
    return (this.dialog?.message ?? '').trim().length > 120;
  }

  private longPermissions(): boolean {
    return this.permissions().length > 48;
  }

  private async decodeFrame(): Promise<void> {
    if (this.decoding || !this.pendingFrame) {
      return;
    }
    const frame = this.pendingFrame;
    this.pendingFrame = undefined;
    this.decoding = true;
    const generation = this.generation;
    let source: image.ImageSource | undefined;
    try {
      const bytes = browserFrameImageBytes(frame);
      if (!bytes) {
        return;
      }
      source = image.createImageSource(bytes);
      const size = (await source.getImageInfo()).size;
      if (generation !== this.generation || size.width <= 0 || size.height <= 0 ||
        size.width > 4096 || size.height > 4096 || size.width * size.height > 4194304) {
        return;
      }
      const picture = await source.createPixelMap();
      if (generation !== this.generation) {
        await picture.release();
        return;
      }
      this.priorPicture?.release().catch(() => {});
      this.priorPicture = this.picture;
      this.painted = { metadata: frame.metadata, size: { width: size.width, height: size.height } };
      this.picture = picture;
      clearTimeout(this.frameTimer);
    } catch (_) {
      // A broken image leaves the last drawn frame visible and does not block further frames.
    } finally {
      await source?.release().catch(() => {});
      this.decoding = false;
      if (this.pendingFrame) {
        this.decodeFrame();
      }
    }
  }

  private geometry(): BrowserGeometry | undefined {
    const painted = this.painted;
    return painted ? browserGeometry(this.viewport, painted.size, painted.metadata, this.zoom) : undefined;
  }

  private canNavigate(): boolean {
    return this.ready && !this.busy && !this.dialog && !this.prompt;
  }

  private canInteract(): boolean {
    return this.canNavigate() && !!this.picture && !this.tabState?.certificateFailure && !this.tabState?.loadError;
  }

  private async run(action: (cast: BrowserCast) => Promise<void>): Promise<void> {
    const cast = this.cast;
    if (!cast?.ready || this.busy) {
      return;
    }
    this.busy = true;
    this.clearPointer();
    this.actionError = '';
    try {
      await action(cast);
    } catch (error) {
      if (cast === this.cast) {
        this.actionError = error instanceof RpcError && error.code === 'browser_address' ? error.message :
          sendError(error as Error, localized($r('app.string.web_action_failed')));
      }
    } finally {
      if (cast === this.cast) {
        this.busy = false;
      }
    }
  }

  private go(): void {
    if (!this.canNavigate()) {
      return;
    }
    const input = this.address;
    this.run(async cast => {
      const address = await cast.navigate(input);
      if (cast === this.cast) {
        this.addressEdited = false;
        this.address = displayAddress(address);
      }
    });
  }

  private navigate(action: BrowserNavigation): void {
    if (this.canNavigate()) {
      if (this.addressEdited) {
        this.address = displayAddress(this.tabState?.url);
      }
      this.addressEdited = false;
      this.run(async cast => { await cast.navigation(action); });
    }
  }

  private insert(): void {
    if (!this.canInteract() || this.entry.length === 0) {
      return;
    }
    const text = this.entry;
    this.run(async cast => {
      await cast.insert(text);
      if (cast === this.cast) {
        this.entry = '';
      }
    });
  }

  private keypress(key: string): void {
    if (this.canInteract()) {
      this.run(async cast => { await cast.keypress(key); });
    }
  }

  private answerDialog(accept: boolean): void {
    const dialog = this.dialog;
    if (!dialog) {
      return;
    }
    const text = accept && dialog.dialogType === 'prompt' ? this.promptText : undefined;
    this.run(async cast => {
      await cast.answerDialog(dialog, accept, text);
      if (cast === this.cast && this.dialog === dialog) {
        this.dialog = undefined;
        this.promptText = '';
      }
    });
  }

  private answerPrompt(decision: string | null): void {
    const prompt = this.prompt;
    if (!prompt) {
      return;
    }
    const answer: string | BrowserCredentials | null = decision === 'login' ?
      { username: this.username, password: this.password } : decision;
    this.password = '';
    this.run(async cast => {
      await cast.answerPrompt(prompt, answer);
      if (cast === this.cast && this.prompt === prompt) {
        this.clearPrompt();
      }
    });
  }

  private clearPointer(): void {
    this.touch = undefined;
    this.wheel = undefined;
    clearTimeout(this.wheelTimer);
    this.wheelTimer = -1;
  }

  private pageTouch(event: TouchEvent): void {
    const geometry = this.geometry();
    const finger = event.changedTouches[0];
    if (!this.canInteract() || !finger || !geometry || event.type === TouchType.Cancel || event.touches.length > 1) {
      this.touch = undefined;
      return;
    }
    const point: BrowserPoint = { x: finger.x, y: finger.y };
    const target = browserPoint(geometry, point);
    if (event.type === TouchType.Down) {
      this.touch = target ? { id: finger.id, x: point.x, y: point.y, anchor: target, scrolling: false } : undefined;
      return;
    }
    const touch = this.touch;
    if (!touch || touch.id !== finger.id) {
      return;
    }
    const dx = point.x - touch.x;
    const dy = point.y - touch.y;
    if (event.type === TouchType.Move && (touch.scrolling || Math.hypot(dx, dy) >= TOUCH_DISTANCE)) {
      touch.scrolling = true;
      touch.x = point.x;
      touch.y = point.y;
      const delta = browserWheelDelta(geometry, dx, dy);
      this.queueWheel(target ?? touch.anchor, delta);
    } else if (event.type === TouchType.Up) {
      this.touch = undefined;
      if (!touch.scrolling && target && Math.hypot(dx, dy) < TOUCH_DISTANCE) {
        this.run(async cast => { await cast.click(target.x, target.y); });
      }
    }
  }

  private queueWheel(anchor: BrowserPoint, delta: BrowserPoint): void {
    const pending = this.wheel;
    this.wheel = { anchor, dx: (pending?.dx ?? 0) + delta.x, dy: (pending?.dy ?? 0) + delta.y };
    this.scheduleWheel();
  }

  private scheduleWheel(): void {
    if (this.wheel && !this.wheelInFlight && this.wheelTimer === -1) {
      this.wheelTimer = setTimeout(() => this.flushWheel(), WHEEL_INTERVAL);
    }
  }

  private async flushWheel(): Promise<void> {
    this.wheelTimer = -1;
    const cast = this.cast;
    const wheel = this.wheel;
    this.wheel = undefined;
    if (!cast || !wheel || !this.canInteract()) {
      return;
    }
    this.wheelInFlight = true;
    try {
      await cast.scroll(wheel.anchor.x, wheel.anchor.y, Math.round(wheel.dx), Math.round(wheel.dy));
    } catch (error) {
      if (cast === this.cast) {
        this.clearPointer();
        this.actionError = sendError(error as Error, localized($r('app.string.web_scroll_failed')));
      }
    } finally {
      if (cast === this.cast) {
        this.wheelInFlight = false;
        this.scheduleWheel();
      }
    }
  }

  @Builder
  tool(label: string, accessible: string, available: boolean, action: () => void) {
    Button(label, { type: ButtonType.Normal }).height(44).constraintSize({ minWidth: 40 }).padding({ left: 6, right: 6 })
      .borderRadius(RADIUS.tile)
      .fontSize(13).fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_raised'))
      .enabled(available).opacity(available ? 1 : 0.45).accessibilityText(accessible)
      .focusBox(actionFocus()).onClick(action)
  }

  @Builder
  controls() {
    Row({ space: 6 }) {
      TextInput({ text: this.address, placeholder: localized($r('app.string.web_address_placeholder')) }).layoutWeight(1).height(44)
        .type(InputType.URL).maxLength(8192).enterKeyType(EnterKeyType.Go).accessibilityText(localized($r('app.string.web_address_a11y')))
        .enabled(this.canNavigate()).onSubmit(() => this.go()).onChange(value => {
          this.address = value;
          this.addressEdited = true;
        })
      this.tool(localized($r('app.string.web_go')), localized($r('app.string.web_go_a11y')), this.canNavigate(), () => this.go())
    }.width('100%')
    Row({ space: 5 }) {
      this.tool('←', localized($r('app.string.web_back')), this.canNavigate() && (!this.historyState || this.tabState?.canGoBack !== false),
        () => this.navigate('back'))
      this.tool('→', localized($r('app.string.web_forward')), this.canNavigate() && (!this.historyState || this.tabState?.canGoForward !== false),
        () => this.navigate('forward'))
      this.tool(this.canStop && this.tabState?.loading ? localized($r('app.string.web_stop')) :
      localized($r('app.string.web_refresh')), localized($r('app.string.web_stop_refresh_a11y')), this.canNavigate(),
        () => this.navigate(this.canStop && this.tabState?.loading ? 'stop' : 'reload'))
      Blank().layoutWeight(1)
      this.tool((this.zoom * 100).toString() + '%', localized($r('app.string.web_zoom_a11y')), !!this.picture, () => {
        this.clearPointer();
        this.zoom = this.zoom === 1 ? 1.5 : this.zoom === 1.5 ? 2 : 1;
      })
      this.tool(localized($r('app.string.web_keyboard')), localized($r('app.string.web_keyboard_a11y')), this.canInteract(), () => { this.keyboard = !this.keyboard; })
      this.tool(localized($r('app.string.web_exit')), localized($r('app.string.web_exit_a11y')), true, () => this.stopViewing())
    }.width('100%')
  }

  @Builder
  keyboardControls() {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        TextInput({ text: this.entry, placeholder: localized($r('app.string.web_entry_placeholder')) }).layoutWeight(1).height(44)
          .maxLength(4096).enterKeyType(EnterKeyType.Send).enabled(this.canInteract())
          .onChange(value => { this.entry = value; }).onSubmit(() => this.insert())
        this.tool(localized($r('app.string.web_send')), localized($r('app.string.web_send_a11y')), this.canInteract() && !!this.entry, () => this.insert())
      }.width('100%')
      Row({ space: 5 }) {
        this.tool('Tab', localized($r('app.string.web_tab_key')), this.canInteract(), () => this.keypress('Tab'))
        this.tool(localized($r('app.string.web_backspace')), localized($r('app.string.web_backspace_a11y')), this.canInteract(), () => this.keypress('Backspace'))
        this.tool(localized($r('app.string.web_enter')), localized($r('app.string.web_enter_a11y')), this.canInteract(), () => this.keypress('Enter'))
        this.tool('Esc', localized($r('app.string.web_esc_a11y')), this.canInteract(), () => this.keypress('Escape'))
      }.width('100%')
    }.width('100%')
  }

  @Builder
  promptButton(label: string, accessible: string, primary: boolean, available: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Text(label).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(primary ? $r('app.color.orca_on_create_action') :
          available ? $r('app.color.orca_accent') : $r('app.color.orca_send_disabled_ink'))
    }
    .constraintSize({ minHeight: 44 })
    .layoutWeight(1)
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(RADIUS.control)
    .backgroundColor(primary ? (available ? $r('app.color.orca_create_action') : $r('app.color.orca_send_disabled')) :
      Color.Transparent)
    .enabled(available).accessibilityText(accessible)
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus(primary))
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
    .onClick(action)
  }

  @Builder
  expandToggle(show: boolean, action: () => void) {
    if (show) {
      Button(this.explainOpen ? localized($r('app.string.chat_collapse')) : localized($r('app.string.chat_expand')),
        { type: ButtonType.Normal })
        .constraintSize({ minHeight: 36 }).padding({ left: 6, right: 6 }).borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).fontSize(CHAT_META.fontSize).fontColor($r('app.color.orca_accent'))
        .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight).onClick(action)
    }
  }

  @Builder
  promptCard() {
    if (this.dialog) {
      GroupedCard({ onSheet: true }) {
        Column({ space: 8 }) {
          Text(localized($r('app.string.web_dialog'))).fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER)).fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_ink'))
          if (this.dialog.origin) {
            Text(this.dialog.origin).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_secondary')).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }
          Column({ space: 4 }) {
            Text(this.dialog.message ?? '').fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_ink')).width('100%')
              .maxLines(this.explainOpen ? 999 : 4).textOverflow({ overflow: TextOverflow.Ellipsis })
            this.expandToggle(this.longMessage(), () => this.explainOpen = !this.explainOpen)
          }.width('100%').alignItems(HorizontalAlign.Start)
          if (this.dialog.dialogType === 'prompt') {
            TextInput({ text: this.promptText, placeholder: localized($r('app.string.web_dialog_placeholder')) })
              .width('100%').height(44).borderRadius(RADIUS.control)
              .backgroundColor($r('app.color.orca_raised'))
              .maxLength(4096).enabled(!this.busy).onChange(value => { this.promptText = value; })
          }
          Row({ space: 8 }) {
            if (this.dialog.dialogType !== 'alert') {
              this.promptButton(localized($r('app.string.web_cancel')), localized($r('app.string.web_cancel_dialog_a11y')),
                false, !this.busy, () => this.answerDialog(false))
            }
            this.promptButton(localized($r('app.string.web_confirm')), localized($r('app.string.web_confirm_dialog_a11y')),
              true, !this.busy, () => this.answerDialog(true))
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
      }.width('100%')
    } else if (this.prompt?.request) {
      GroupedCard({ onSheet: true }) {
        Column({ space: 8 }) {
          Text(this.promptTitle()).fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER)).fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_ink'))
          Column({ space: 2 }) {
            Text(t('chat_ui_web_site', '站点')).fontSize(CHAT_META.fontSize).lineHeight(lineHeightFp(CHAT_META))
              .fontColor($r('app.color.orca_muted'))
            Text(this.promptOrigin()).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
              .fontColor($r('app.color.orca_ink')).width('100%').maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').alignItems(HorizontalAlign.Start)
          if (this.prompt.request.kind === 'site-permission') {
            Column({ space: 4 }) {
              Text(t('chat_ui_web_permission_request', '请求权限')).fontSize(CHAT_META.fontSize)
                .lineHeight(lineHeightFp(CHAT_META)).fontColor($r('app.color.orca_muted'))
              Text(this.permissions()).fontSize(ROW_SUBTITLE.fontSize).lineHeight(lineHeightFp(ROW_SUBTITLE))
                .fontColor($r('app.color.orca_ink')).width('100%')
                .maxLines(this.explainOpen ? 999 : 3).textOverflow({ overflow: TextOverflow.Ellipsis })
              this.expandToggle(this.longPermissions(), () => this.explainOpen = !this.explainOpen)
            }.width('100%').alignItems(HorizontalAlign.Start)
            Row({ space: 8 }) {
              this.promptButton(localized($r('app.string.web_cancel')), localized($r('app.string.web_cancel_permission_a11y')),
                false, !this.busy, () => this.answerPrompt(null))
              this.promptButton(localized($r('app.string.web_block_remember')), localized($r('app.string.web_block_a11y')),
                false, !this.busy, () => this.answerPrompt('block'))
              this.promptButton(localized($r('app.string.web_allow_remember')), localized($r('app.string.web_allow_a11y')),
                true, !this.busy && !!this.prompt?.request?.details.origin && !!this.permissions(),
                () => this.answerPrompt('allow'))
            }.width('100%')
          } else if (this.prompt.request.kind === 'http-auth') {
            if (this.prompt.request.details.retry) {
              Text($r('app.string.web_login_rejected')).fontSize(CHAT_META.fontSize)
                .lineHeight(lineHeightFp(CHAT_META)).fontColor($r('app.color.orca_warning'))
            }
            TextInput({ text: this.username, placeholder: localized($r('app.string.web_username')) })
              .width('100%').height(44).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
              .maxLength(512).enabled(!this.busy).onChange(value => { this.username = value; })
            TextInput({ text: this.password, placeholder: localized($r('app.string.web_password')) })
              .width('100%').height(44).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
              .type(InputType.Password)
              .maxLength(4096).enabled(!this.busy).onChange(value => { this.password = value; })
            Row({ space: 8 }) {
              this.promptButton(localized($r('app.string.web_cancel')), localized($r('app.string.web_cancel_login_a11y')),
                false, !this.busy, () => this.answerPrompt(null))
              this.promptButton(localized($r('app.string.web_login')), localized($r('app.string.web_login_a11y')),
                true, !this.busy && !!this.prompt?.request?.details.origin, () => this.answerPrompt('login'))
            }.width('100%')
          } else {
            Text(localized($r('app.string.web_handle_on_computer'))).fontSize(ROW_SUBTITLE.fontSize)
              .lineHeight(lineHeightFp(ROW_SUBTITLE)).fontColor($r('app.color.orca_secondary'))
              .width('100%').maxLines(this.explainOpen ? 999 : 3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            this.expandToggle(localized($r('app.string.web_handle_on_computer')).length > 48,
              () => this.explainOpen = !this.explainOpen)
            Row({ space: 8 }) {
              this.promptButton(localized($r('app.string.web_cancel_request')), localized($r('app.string.web_cancel_external_a11y')),
                false, !this.busy, () => this.answerPrompt(null))
            }.width('100%')
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
      }.width('100%')
    }
  }

  @Builder
  frameImage(picture: image.PixelMap, geometry?: BrowserGeometry) {
    if (geometry) {
      Image(picture).width(geometry.width).height(geometry.height).objectFit(ImageFit.Fill)
        .position({ x: geometry.left, y: geometry.top }).hitTestBehavior(HitTestMode.None)
        .accessibilityText(localized($r('app.string.web_canvas_a11y')))
    }
  }

  build() {
    Column({ space: 4 }) {
      if (this.wanted && !this.unavailable && this.online && !this.fault) {
        this.controls()
        if (this.tabState?.certificateFailure) {
          Notice({ title: localized($r('app.string.web_cert_failed')), detail: this.tabState?.certificateFailure?.displayHost ?? '' })
        } else if (this.tabState?.loadError) {
          Notice({ title: localized($r('app.string.web_load_failed')), detail: localized($r('app.string.web_load_failed_detail')) })
        }
        if (this.actionError) {
          Text(this.actionError).width('100%').fontSize(13).fontColor($r('app.color.orca_danger')).maxLines(2)
        }
        this.promptCard()
        Stack({ alignContent: Alignment.Center }) {
          if (this.picture && !this.tabState?.certificateFailure) {
            this.frameImage(this.picture, this.geometry())
          } else if (!this.tabState?.certificateFailure) {
            Text(this.ready ? localized($r('app.string.web_waiting_frame')) : localized($r('app.string.web_connecting'))).fontSize(14).fontColor('#dbe4eb')
              .hitTestBehavior(HitTestMode.None)
          }
        }.width('100%').layoutWeight(1).constraintSize({ minHeight: 0 }).clip(true)
          .backgroundColor('#15191d').onTouch(event => this.pageTouch(event))
          .onAreaChange((_, area) => {
            const width = parseFloat(area.width.toString());
            const height = parseFloat(area.height.toString());
            if (width !== this.viewport.width || height !== this.viewport.height) {
              this.clearPointer();
              this.viewport = { width, height };
            }
          })
        if (this.keyboard && !this.dialog && !this.prompt) {
          this.keyboardControls()
        }
      } else {
        Column({ space: 8 }) {
          Notice({ title: this.fault || (!this.online ? localized($r('app.string.web_restore_hint')) :
            this.unavailable || localized($r('app.string.web_view_hint'))) })
          if (this.foreground && this.online && !this.unavailable) {
            this.tool(this.fault ? localized($r('app.string.web_reconnect_frame')) : localized($r('app.string.web_open_frame')),
      localized($r('app.string.web_open_frame')), true, () => this.startViewing())
          }
          if (this.wanted) {
            this.tool(localized($r('app.string.web_exit')), localized($r('app.string.web_exit_a11y')), true, () => this.stopViewing())
          }
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%').padding(6).backgroundColor($r('app.color.orca_panel'))
      .onAppear(() => { this.destinationId = this.queryNavDestinationInfo()?.navDestinationId ?? ''; })
      .onVisibleAreaChange([0.01], (visible, ratio) => {
        this.visibleArea = visible && ratio > 0;
        this.syncConnection();
      })
  }
}

import { ConfigurationConstant } from '@kit.AbilityKit';
import { display, KeyboardAvoidMode, UIContext, window } from '@kit.ArkUI';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AreaRect, decorHeightForRestore, desktopTitleDevice, desktopTitleEnabled, DesktopTitleLayout, drawableInsets,
  EdgeInsets, resolveDesktopTitleLayout, resolveGestureBottom, safeWindow, TitleButtonArea, validTitleButtonRect
} from './WindowLayout';

export class WindowSafeArea {
  private readonly mainWindow: window.Window;
  private readonly storage: LocalStorage;
  private readonly areas = new Map<window.AvoidAreaType, window.AvoidArea>();
  private readonly types: window.AvoidAreaType[] = [
    window.AvoidAreaType.TYPE_SYSTEM, window.AvoidAreaType.TYPE_CUTOUT,
    window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, window.AvoidAreaType.TYPE_KEYBOARD
  ];
  private context?: UIContext;
  private enabled = false;
  private bound = false;
  private readonly unsubscribers = new Map<string, () => void>();
  private decorApplied = false;
  private decorOriginalVisible = true;
  private decorOriginalHeight = 0;
  private decorOriginalButtonStyle?: window.DecorButtonStyle = undefined;
  private titleReassertTimers: number[] = [];
  private titleRectFailures = 0;
  private correctingFullScreen = false;
  private lastStatus: window.WindowStatusType = window.WindowStatusType.UNDEFINED;
  private lastDecorColorMode = '';
  private readonly onAvoid = (change: window.AvoidAreaOptions): void => {
    if (this.bound && this.types.includes(change.type)) {
      this.areas.set(change.type, change.area);
      this.publish();
    }
  };
  private readonly onSize = (_size: window.Size): void => {
    this.syncDecorButtonStyle();
    this.refresh();
  };
  private readonly onFold = (_mode: display.FoldDisplayMode): void => this.refresh();
  private readonly onStatus = (status: window.WindowStatusType): void => this.handleStatus(status);
  private readonly onTitle = (rect: window.TitleButtonRect): void => this.publish(rect);

  constructor(mainWindow: window.Window, storage: LocalStorage) {
    this.mainWindow = mainWindow;
    this.storage = storage;
  }

  start(immersive: boolean): void {
    if (this.bound) {
      return;
    }
    try {
      const context = this.mainWindow.getUIContext();
      context.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      this.context = context;
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window context setup failed code=%{public}d',
        (error as BusinessError)?.code ?? -1);
      return;
    }
    this.enabled = immersive;
    this.bound = true;
    this.listen('avoidAreaChange', () => this.mainWindow.on('avoidAreaChange', this.onAvoid),
      () => this.mainWindow.off('avoidAreaChange', this.onAvoid));
    this.listen('windowSizeChange', () => this.mainWindow.on('windowSizeChange', this.onSize),
      () => this.mainWindow.off('windowSizeChange', this.onSize));
    this.listen('windowStatusChange', () => this.mainWindow.on('windowStatusChange', this.onStatus),
      () => this.mainWindow.off('windowStatusChange', this.onStatus));
    if (canIUse('SystemCapability.Window.SessionManager')) {
      if (desktopTitleDevice(deviceInfo.deviceType) && deviceInfo.sdkApiVersion >= 11) {
        this.listen('windowTitleButtonRectChange', () => this.mainWindow.on('windowTitleButtonRectChange', this.onTitle),
          () => this.mainWindow.off('windowTitleButtonRectChange', this.onTitle));
      }
      try {
        if (display.isFoldable()) {
          this.listen('foldDisplayModeChange', () => display.on('foldDisplayModeChange', this.onFold),
            () => display.off('foldDisplayModeChange', this.onFold));
        }
      } catch (error) {
        hilog.warn(0x0000, 'OrcaNext', 'window fold tracking unsupported code=%{public}d',
          (error as BusinessError).code);
      }
    }
    this.lastStatus = this.currentStatus();
    this.applyDesktopTitle();
    this.refresh();
  }

  private listen(name: string, subscribe: () => void, unsubscribe: () => void): void {
    try {
      subscribe();
      this.unsubscribers.set(name, unsubscribe);
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'on %{public}s failed code=%{public}d', name, (error as BusinessError)?.code ?? -1);
    }
  }

  stop(): void {
    if (!this.bound) {
      return;
    }
    this.bound = false;
    this.context = undefined;
    this.clearTitleReassert();
    this.titleRectFailures = 0;
    this.correctingFullScreen = false;
    if (this.decorApplied) {
      this.decorApplied = false;
      this.restoreDesktopDecor();
    }
    // A late stop can see an already destroyed native window. Still detach independent display listeners.
    this.unsubscribers.forEach((unsubscribe, name) => {
      try {
        unsubscribe();
      } catch (error) {
        const code = (error as BusinessError)?.code ?? -1;
        if (code === 1300002) {
          hilog.debug(0x0000, 'OrcaNext', 'window gone during off %{public}s code=%{public}d', name, code);
        } else {
          hilog.warn(0x0000, 'OrcaNext', 'off %{public}s failed code=%{public}d', name, code);
        }
      }
    });
    this.unsubscribers.clear();
  }

  refresh(): void {
    if (!this.bound) {
      return;
    }
    this.types.forEach(type => {
      try {
        this.areas.set(type, this.mainWindow.getWindowAvoidArea(type));
      } catch (error) {
        this.areas.delete(type);
      }
    });
    if (this.decorApplied) {
      this.syncDecorButtonStyle();
      this.reassertDecor();
    }
    this.publish();
  }

  contentResized(): void {
    if (this.unsubscribers.has('windowTitleButtonRectChange') || this.decorApplied) {
      setTimeout(() => this.publish(), 0);
    }
  }

  startTitleMove(): void {
    if (!this.bound || !this.decorApplied || !desktopTitleDevice(deviceInfo.deviceType)) {
      return;
    }
    if (deviceInfo.sdkApiVersion < 14) {
      return;
    }
    try {
      this.mainWindow.startMoving().catch((error: BusinessError) => {
        hilog.warn(0x0000, 'OrcaNext', 'window startMoving failed code=%{public}d', error.code);
      });
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window startMoving threw code=%{public}d', (error as BusinessError).code);
    }
  }

  toggleTitleWindowSize(): void {
    if (!this.bound || !this.decorApplied || !desktopTitleDevice(deviceInfo.deviceType)) {
      return;
    }
    const status = this.currentStatus();
    this.correctingFullScreen = false;
    try {
      if (status === window.WindowStatusType.MAXIMIZE || status === window.WindowStatusType.FULL_SCREEN) {
        this.mainWindow.recover().then(() => {
          if (this.bound && this.decorApplied) {
            this.reassertTitleWindow();
          }
        }).catch((error: BusinessError) => {
          hilog.warn(0x0000, 'OrcaNext', 'window recover failed code=%{public}d', error.code);
        });
        return;
      }
      if (deviceInfo.sdkApiVersion >= 12) {
        this.mainWindow.maximize(window.MaximizePresentation.EXIT_IMMERSIVE).then(() => {
          if (this.bound && this.decorApplied) {
            this.reassertTitleWindow();
          }
        }).catch((error: BusinessError) => {
          hilog.warn(0x0000, 'OrcaNext', 'window maximize failed code=%{public}d', error.code);
        });
      }
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window size toggle threw code=%{public}d', (error as BusinessError).code);
    }
  }

  private applyDesktopTitle(): void {
    if (!desktopTitleDevice(deviceInfo.deviceType)) {
      return;
    }
    if (!canIUse('SystemCapability.Window.SessionManager')) {
      hilog.warn(0x0000, 'OrcaNext', 'desktop title skipped: SessionManager unavailable');
      return;
    }
    if (deviceInfo.sdkApiVersion >= 18) {
      try {
        this.decorOriginalVisible = this.mainWindow.getWindowDecorVisible();
      } catch (error) {
        this.decorOriginalVisible = true;
        hilog.warn(0x0000, 'OrcaNext', 'window getWindowDecorVisible failed code=%{public}d',
          (error as BusinessError).code);
      }
    }
    try {
      this.decorOriginalHeight = this.mainWindow.getWindowDecorHeight();
    } catch (error) {
      this.decorOriginalHeight = 0;
      hilog.warn(0x0000, 'OrcaNext', 'window getWindowDecorHeight failed code=%{public}d',
        (error as BusinessError).code);
    }
    if (deviceInfo.sdkApiVersion >= 14) {
      try {
        this.decorOriginalButtonStyle = this.mainWindow.getDecorButtonStyle();
      } catch (error) {
        this.decorOriginalButtonStyle = undefined;
        hilog.warn(0x0000, 'OrcaNext', 'window getDecorButtonStyle failed code=%{public}d',
          (error as BusinessError).code);
      }
    }
    if (deviceInfo.sdkApiVersion >= 14) {
      try {
        this.mainWindow.setWindowTitleMoveEnabled(false);
      } catch (error) {
        hilog.warn(0x0000, 'OrcaNext', 'window setWindowTitleMoveEnabled failed code=%{public}d',
          (error as BusinessError).code);
      }
      this.applyDecorButtonStyle();
    }
    try {
      this.mainWindow.setWindowDecorVisible(false);
      this.decorApplied = true;
      this.titleRectFailures = 0;
      hilog.info(0x0000, 'OrcaNext',
        `desktop title applied device=${deviceInfo.deviceType} sdk=${deviceInfo.sdkApiVersion} decorApplied=true`);
    } catch (error) {
      this.decorApplied = false;
      hilog.warn(0x0000, 'OrcaNext', 'window setWindowDecorVisible(false) failed code=%{public}d',
        (error as BusinessError).code);
    }
  }

  private restoreDesktopDecor(): void {
    if (deviceInfo.sdkApiVersion >= 14) {
      try {
        this.mainWindow.setWindowTitleMoveEnabled(true);
      } catch (error) {
        hilog.warn(0x0000, 'OrcaNext', 'window restore title move failed code=%{public}d',
          (error as BusinessError).code);
      }
      try {
        if (this.decorOriginalButtonStyle) {
          this.mainWindow.setDecorButtonStyle(this.decorOriginalButtonStyle);
        }
      } catch (error) {
        hilog.warn(0x0000, 'OrcaNext', 'window restore button style failed code=%{public}d',
          (error as BusinessError).code);
      }
    }
    try {
      const restoreHeight = decorHeightForRestore(this.decorOriginalHeight);
      if (restoreHeight !== undefined) {
        this.mainWindow.setWindowDecorHeight(restoreHeight);
      }
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window restore decor height failed code=%{public}d',
        (error as BusinessError).code);
    }
    try {
      const restoreVisible = deviceInfo.sdkApiVersion >= 18 ? this.decorOriginalVisible : true;
      this.mainWindow.setWindowDecorVisible(restoreVisible);
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window restore decor visible failed code=%{public}d',
        (error as BusinessError).code);
    }
    this.decorOriginalButtonStyle = undefined;
    this.lastDecorColorMode = '';
  }

  private applyDecorButtonStyle(): void {
    if (deviceInfo.sdkApiVersion < 14) {
      return;
    }
    const dark = AppStorage.get<string>('orcaEffectiveTheme') === 'dark';
    const mode = dark ? 'dark' : 'light';
    const colorMode = dark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    this.lastDecorColorMode = mode;
    try {
      this.mainWindow.setDecorButtonStyle({ colorMode });
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window setDecorButtonStyle failed code=%{public}d',
        (error as BusinessError).code);
    }
  }

  private syncDecorButtonStyle(): void {
    if (!this.decorApplied || deviceInfo.sdkApiVersion < 14) {
      return;
    }
    const dark = AppStorage.get<string>('orcaEffectiveTheme') === 'dark';
    if ((dark ? 'dark' : 'light') === this.lastDecorColorMode) {
      return;
    }
    this.applyDecorButtonStyle();
  }

  private currentStatus(): window.WindowStatusType {
    try {
      return this.mainWindow.getWindowStatus();
    } catch (error) {
      return window.WindowStatusType.UNDEFINED;
    }
  }

  private handleStatus(status: window.WindowStatusType): void {
    if (!this.bound) {
      return;
    }
    const previous = this.lastStatus;
    this.lastStatus = status;
    if (desktopTitleDevice(deviceInfo.deviceType) && this.decorApplied) {
      if (status === window.WindowStatusType.FULL_SCREEN) {
        if (!this.correctingFullScreen) {
          this.correctingFullScreen = true;
          hilog.info(0x0000, 'OrcaNext', 'window entered FULL_SCREEN, correcting to maximized');
          this.correctFullScreenStatus();
        }
        this.scheduleTitleReassert();
      } else {
        this.correctingFullScreen = false;
        if (previous !== status) {
          this.reassertTitleWindow();
          this.scheduleTitleReassert();
        }
      }
    }
    this.publish();
  }

  private correctFullScreenStatus(): void {
    if (!this.bound || !this.decorApplied || !desktopTitleDevice(deviceInfo.deviceType)) {
      return;
    }
    if (deviceInfo.sdkApiVersion < 12) {
      return;
    }
    try {
      this.mainWindow.maximize(window.MaximizePresentation.EXIT_IMMERSIVE).then(() => {
        if (this.bound && this.decorApplied) {
          this.reassertTitleWindow();
          this.scheduleTitleReassert();
        }
      }).catch((error: BusinessError) => {
        hilog.warn(0x0000, 'OrcaNext', 'window full screen correction failed code=%{public}d', error.code);
      });
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window full screen correction threw code=%{public}d',
        (error as BusinessError).code);
    }
  }

  private clearTitleReassert(): void {
    for (const timer of this.titleReassertTimers) {
      clearTimeout(timer);
    }
    this.titleReassertTimers = [];
  }

  private scheduleTitleReassert(): void {
    if (!this.bound || !this.decorApplied) {
      return;
    }
    this.clearTitleReassert();
    const delays: number[] = [150, 400];
    for (const delay of delays) {
      const timer = setTimeout(() => {
        if (!this.bound || !this.decorApplied) {
          return;
        }
        this.reassertTitleWindow();
      }, delay);
      this.titleReassertTimers.push(timer);
    }
  }

  private reassertDecor(): void {
    if (!this.bound || !this.decorApplied) {
      return;
    }
    try {
      this.mainWindow.setWindowDecorVisible(false);
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window reassert decor failed code=%{public}d',
        (error as BusinessError).code);
    }
  }

  private reassertTitleWindow(): void {
    if (!this.bound || !this.decorApplied) {
      return;
    }
    this.reassertDecor();
    this.syncDecorButtonStyle();
    this.publish();
  }

  private convert(px: number): number {
    return this.context?.px2vp(px) ?? 0;
  }

  private inVp(rect: window.Rect, left: number = 0, top: number = 0): AreaRect {
    return { left: this.convert(rect.left - left), top: this.convert(rect.top - top),
      width: this.convert(rect.width), height: this.convert(rect.height) };
  }

  private toArea(rect?: window.TitleButtonRect): TitleButtonArea | undefined {
    if (!rect) {
      return undefined;
    }
    const area: TitleButtonArea = { right: rect.right, top: rect.top, width: rect.width, height: rect.height };
    return area;
  }

  private edges(type: window.AvoidAreaType, drawable: AreaRect): EdgeInsets {
    const area = this.areas.get(type);
    if (!area) {
      return { top: 0, bottom: 0, left: 0, right: 0 };
    }
    return drawableInsets(drawable, { top: this.inVp(area.topRect), bottom: this.inVp(area.bottomRect),
      left: this.inVp(area.leftRect), right: this.inVp(area.rightRect) });
  }

  private publish(changedTitle?: window.TitleButtonRect): void {
    if (!this.bound || !this.context) {
      return;
    }
    let properties: window.WindowProperties;
    try {
      properties = this.mainWindow.getWindowProperties();
    } catch (error) {
      hilog.warn(0x0000, 'OrcaNext', 'window getWindowProperties failed code=%{public}d',
        (error as BusinessError).code);
      return;
    }
    const bounds = properties.windowRect;
    const windowWidth = this.convert(bounds.width);
    const status = this.currentStatus();
    let rect = changedTitle;
    if (this.decorApplied && !rect) {
      try {
        rect = this.mainWindow.getTitleButtonRect();
      } catch (error) {
        rect = undefined;
      }
    }
    const area = this.toArea(rect);
    const rectValid = validTitleButtonRect(area, windowWidth);
    let titleLayout: DesktopTitleLayout | undefined;
    if (this.decorApplied && desktopTitleEnabled(deviceInfo.deviceType, status)) {
      titleLayout = resolveDesktopTitleLayout(area, windowWidth);
      if (rectValid) {
        this.titleRectFailures = 0;
      } else {
        this.titleRectFailures++;
        if (this.titleRectFailures <= 3) {
          this.scheduleTitleReassert();
        }
      }
    }
    const hasDrawable = properties.drawableRect?.width > 0 && properties.drawableRect?.height > 0;
    const drawable: window.Rect = hasDrawable ?
      properties.drawableRect : { left: 0, top: 0, width: bounds.width, height: bounds.height };
    const drawableVp = this.inVp(drawable);
    const empty: EdgeInsets = { top: 0, bottom: 0, left: 0, right: 0 };
    const keyboard = this.areas.get(window.AvoidAreaType.TYPE_KEYBOARD)?.bottomRect;
    const keyboardVp: AreaRect = keyboard ? this.inVp(keyboard, drawable.left, drawable.top) :
      { left: 0, top: 0, width: 0, height: 0 };
    let manualInsets = false;
    try {
      manualInsets = this.enabled && this.mainWindow.getImmersiveModeEnabledState();
    } catch (error) {
      manualInsets = false;
    }
    const metrics = safeWindow(drawableVp.width, drawableVp.height,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_SYSTEM, drawableVp) : empty,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_CUTOUT, drawableVp) : empty,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, drawableVp) : empty,
      keyboardVp);
    if (manualInsets) {
      const indicator = this.edges(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, drawableVp).bottom;
      const gestureBottom = resolveGestureBottom(metrics.bottomSafeArea, indicator, metrics.keyboardVisible, manualInsets);
      if (gestureBottom > 0) metrics.gestureBottom = gestureBottom;
    }
    if (titleLayout) {
      metrics.desktopTitle = titleLayout;
      metrics.height = Math.max(0, metrics.height - titleLayout.height);
    }
    const rectLog = area ? `${area.width}x${area.height}@${area.right},${area.top}` : 'none';
    const rightInset = titleLayout ? titleLayout.rightInset : 0;
    const barHeight = titleLayout ? titleLayout.height : 0;
    const routeChrome = AppStorage.get<string>('orcaChromeSurface') ?? 'orca_grouped';
    hilog.info(0x0000, 'OrcaNext',
      `window metrics w=${metrics.width} h=${metrics.height} top=${metrics.top} bottom=${metrics.bottom} ` +
      `left=${metrics.left} right=${metrics.right} bottomSafeArea=${metrics.bottomSafeArea} ` +
      `gestureBottom=${metrics.gestureBottom ?? 0} keyboard=${metrics.keyboardVisible ? 1 : 0}${this.foldStatusLog()}`);
    hilog.info(0x0000, 'OrcaNext',
      `window chrome deviceType=${deviceInfo.deviceType} sdkApiVersion=${deviceInfo.sdkApiVersion} ` +
      `windowStatus=${status} titleButtonRect=${rectLog} rightInset=${rightInset} barHeight=${barHeight} ` +
      `decorApplied=${this.decorApplied} routeChromeColor=${routeChrome}`);
    this.storage.setOrCreate('orcaWindow', metrics);
  }

  private foldStatusLog(): string {
    try {
      return display.isFoldable() ? ` foldStatus=${display.getFoldStatus()}` : '';
    } catch (error) {
      return ' foldStatus=unknown';
    }
  }
}

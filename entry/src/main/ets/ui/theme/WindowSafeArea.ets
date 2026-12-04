import { display, KeyboardAvoidMode, UIContext, window } from '@kit.ArkUI';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { AreaRect, desktopTitleLayout, drawableInsets, EdgeInsets, fitsDesktopTitle, safeWindow, TitleButtonArea } from './WindowLayout';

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
  private foldBound = false;
  private titleBound = false;
  private decorHidden = false;
  private desktopTitleUnavailable = false;
  private readonly onAvoid = (change: window.AvoidAreaOptions): void => {
    if (this.bound && this.types.includes(change.type)) {
      this.areas.set(change.type, change.area);
      this.publish();
    }
  };
  private readonly onSize = (_size: window.Size): void => this.refresh();
  private readonly onFold = (_mode: display.FoldDisplayMode): void => this.refresh();
  private readonly onStatus = (_status: window.WindowStatusType): void => this.refresh();
  private readonly onTitle = (rect: window.TitleButtonRect): void => this.publish(rect);

  constructor(mainWindow: window.Window, storage: LocalStorage) {
    this.mainWindow = mainWindow;
    this.storage = storage;
  }

  start(immersive: boolean): void {
    this.context = this.mainWindow.getUIContext();
    this.context.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.enabled = immersive;
    this.bound = true;
    this.mainWindow.on('avoidAreaChange', this.onAvoid);
    this.mainWindow.on('windowSizeChange', this.onSize);
    this.mainWindow.on('windowStatusChange', this.onStatus);
    if (canIUse('SystemCapability.Window.SessionManager')) {
      // A custom title needs the API 14 window drag handler to replace the native drag region.
      if (deviceInfo.deviceType === '2in1' && deviceInfo.sdkApiVersion >= 14) {
        try {
          this.mainWindow.on('windowTitleButtonRectChange', this.onTitle);
          this.titleBound = true;
        } catch {
          // Keep the native frame when the platform cannot track the button area.
        }
      }
      try {
        if (display.isFoldable()) {
          display.on('foldDisplayModeChange', this.onFold);
          this.foldBound = true;
        }
      } catch {
        // Fold geometry is optional on non-folding displays.
      }
    }
    this.refresh();
  }

  stop(): void {
    if (!this.bound) {
      return;
    }
    this.bound = false;
    this.mainWindow.off('avoidAreaChange', this.onAvoid);
    this.mainWindow.off('windowSizeChange', this.onSize);
    this.mainWindow.off('windowStatusChange', this.onStatus);
    if (this.titleBound) {
      this.mainWindow.off('windowTitleButtonRectChange', this.onTitle);
      this.titleBound = false;
    }
    if (this.foldBound) {
      display.off('foldDisplayModeChange', this.onFold);
    }
    this.context = undefined;
  }

  refresh(): void {
    if (!this.bound) {
      return;
    }
    this.types.forEach(type => {
      try {
        this.areas.set(type, this.mainWindow.getWindowAvoidArea(type));
      } catch {
        this.areas.delete(type);
      }
    });
    this.publish();
  }

  contentResized(): void {
    if (this.titleBound) {
      // ArkUI reports this during layout. Publish after the new drawable size has settled.
      setTimeout(() => this.publish(), 0);
    }
  }

  async startTitleMove(): Promise<void> {
    if (!this.bound || !this.decorHidden) {
      return;
    }
    if (deviceInfo.sdkApiVersion >= 14) {
      try {
        await this.mainWindow.startMoving();
      } catch (error) {
        if ((error as BusinessError).code === 801) {
          this.desktopTitleUnavailable = true;
          this.publish();
        }
      }
    }
  }

  private convert(px: number): number {
    return this.context?.px2vp(px) ?? 0;
  }

  private inVp(rect: window.Rect, left: number = 0, top: number = 0): AreaRect {
    return { left: this.convert(rect.left - left), top: this.convert(rect.top - top),
      width: this.convert(rect.width), height: this.convert(rect.height) };
  }

  private edges(type: window.AvoidAreaType, drawable: AreaRect): EdgeInsets {
    const area = this.areas.get(type);
    if (!area) {
      return { top: 0, bottom: 0, left: 0, right: 0 };
    }
    return drawableInsets(drawable, { top: this.inVp(area.topRect), bottom: this.inVp(area.bottomRect),
      left: this.inVp(area.leftRect), right: this.inVp(area.rightRect) });
  }

  private crease(properties: window.WindowProperties, drawable: window.Rect): AreaRect | undefined {
    try {
      if (!this.foldBound) {
        return undefined;
      }
      const region = display.getCurrentFoldCreaseRegion();
      if (properties.displayId !== undefined && region.displayId !== properties.displayId) {
        return undefined;
      }
      const left = properties.windowRect.left + drawable.left;
      const top = properties.windowRect.top + drawable.top;
      const rect = region.creaseRects.find(item => item.left < left + drawable.width &&
        item.left + item.width > left && item.top < top + drawable.height && item.top + item.height > top);
      if (rect) {
        return { left: this.convert(rect.left - left), top: this.convert(rect.top - top),
          width: this.convert(rect.width), height: this.convert(rect.height) };
      }
    } catch {
      // No crease is exposed in some fold modes.
    }
    return undefined;
  }

  private titleButtons(width: number, changed?: window.TitleButtonRect): TitleButtonArea | undefined {
    if (!this.titleBound || this.desktopTitleUnavailable) {
      return undefined;
    }
    try {
      const status = this.mainWindow.getWindowStatus();
      if (status === window.WindowStatusType.FLOATING || status === window.WindowStatusType.MAXIMIZE) {
        const rect = changed ?? this.mainWindow.getTitleButtonRect();
        const area: TitleButtonArea = { right: rect.right, top: rect.top, width: rect.width, height: rect.height };
        if (fitsDesktopTitle(width, area)) {
          return area;
        }
      }
    } catch {
      // Some window modes do not expose title buttons.
    }
    return undefined;
  }

  private updateDecor(hide: boolean): boolean {
    if (this.decorHidden === hide) {
      return false;
    }
    try {
      this.mainWindow.setWindowDecorVisible(!hide);
      this.decorHidden = hide;
      return true;
    } catch (error) {
      if (hide && (error as BusinessError).code === 801) {
        this.desktopTitleUnavailable = true;
      }
      return false;
    }
  }

  private publish(changedTitle?: window.TitleButtonRect): void {
    if (!this.bound || !this.context) {
      return;
    }
    let properties: window.WindowProperties;
    let buttons: TitleButtonArea | undefined;
    let manualInsets: boolean;
    try {
      properties = this.mainWindow.getWindowProperties();
      const drawable = properties.drawableRect;
      buttons = drawable?.width > 0 && drawable?.height > 0 ?
        this.titleButtons(this.convert(properties.windowRect.width), changedTitle) : undefined;
      if (this.updateDecor(buttons !== undefined)) {
        properties = this.mainWindow.getWindowProperties();
      }
      manualInsets = this.enabled && this.mainWindow.getImmersiveModeEnabledState();
    } catch {
      return;
    }
    const bounds = properties.windowRect;
    const hasDrawable = properties.drawableRect?.width > 0 && properties.drawableRect?.height > 0;
    const drawable: window.Rect = hasDrawable ?
      properties.drawableRect : { left: 0, top: 0, width: bounds.width, height: bounds.height };
    const drawableVp = this.inVp(drawable);
    const empty: EdgeInsets = { top: 0, bottom: 0, left: 0, right: 0 };
    const keyboard = this.areas.get(window.AvoidAreaType.TYPE_KEYBOARD)?.bottomRect;
    const keyboardVp: AreaRect = keyboard ? this.inVp(keyboard, drawable.left, drawable.top) :
      { left: 0, top: 0, width: 0, height: 0 };
    const metrics = safeWindow(drawableVp.width, drawableVp.height,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_SYSTEM, drawableVp) : empty,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_CUTOUT, drawableVp) : empty,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, drawableVp) : empty,
      keyboardVp, this.crease(properties, drawable));
    if (this.decorHidden && buttons && hasDrawable) {
      metrics.desktopTitle = desktopTitleLayout(this.convert(bounds.width), drawableVp, metrics, buttons);
      metrics.height -= metrics.desktopTitle?.height ?? 0;
    }
    this.storage.setOrCreate('orcaWindow', metrics);
  }
}

import { display, KeyboardAvoidMode, UIContext, window } from '@kit.ArkUI';
import { AreaRect, EdgeInsets, safeWindow } from './WindowLayout';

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
  private title?: window.TitleButtonRect;
  private readonly onAvoid = (change: window.AvoidAreaOptions): void => {
    if (this.bound && this.types.includes(change.type)) {
      this.areas.set(change.type, change.area);
      this.publish();
    }
  };
  private readonly onSize = (_size: window.Size): void => this.refresh();
  private readonly onFold = (_mode: display.FoldDisplayMode): void => this.refresh();
  private readonly onStatus = (_status: window.WindowStatusType): void => this.refresh();
  private readonly onTitle = (rect: window.TitleButtonRect): void => {
    this.title = rect;
    this.publish();
  };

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
    try {
      this.mainWindow.on('windowTitleButtonRectChange', this.onTitle);
      this.titleBound = true;
    } catch {
      // The window can lack system title buttons.
    }
    if (canIUse('SystemCapability.Window.SessionManager')) {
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
    try {
      this.title = this.mainWindow.getTitleButtonRect();
    } catch {
      this.title = undefined;
    }
    this.publish();
  }

  private convert(px: number): number {
    return this.context?.px2vp(px) ?? 0;
  }

  private edges(type: window.AvoidAreaType): EdgeInsets {
    const area = this.areas.get(type);
    return { top: this.convert(area?.topRect.height ?? 0), bottom: this.convert(area?.bottomRect.height ?? 0),
      left: this.convert(area?.leftRect.width ?? 0), right: this.convert(area?.rightRect.width ?? 0) };
  }

  private crease(bounds: window.Rect): AreaRect | undefined {
    try {
      if (!this.foldBound) {
        return undefined;
      }
      const region = display.getCurrentFoldCreaseRegion();
      const properties = this.mainWindow.getWindowProperties();
      if (properties.displayId !== undefined && region.displayId !== properties.displayId) {
        return undefined;
      }
      const rect = region.creaseRects.find(item => item.left < bounds.left + bounds.width &&
        item.left + item.width > bounds.left && item.top < bounds.top + bounds.height &&
        item.top + item.height > bounds.top);
      if (rect) {
        return { left: this.convert(rect.left - bounds.left), top: this.convert(rect.top - bounds.top),
          width: this.convert(rect.width), height: this.convert(rect.height) };
      }
    } catch {
      // No crease is exposed in some fold modes.
    }
    return undefined;
  }

  private publish(): void {
    if (!this.bound || !this.context) {
      return;
    }
    let bounds: window.Rect;
    let manualInsets = this.enabled;
    try {
      bounds = this.mainWindow.getWindowProperties().windowRect;
      manualInsets = this.enabled && this.mainWindow.getImmersiveModeEnabledState();
    } catch {
      return;
    }
    const empty: EdgeInsets = { top: 0, bottom: 0, left: 0, right: 0 };
    const keyboard = this.areas.get(window.AvoidAreaType.TYPE_KEYBOARD)?.bottomRect;
    const keyboardVp: AreaRect = { left: this.convert(keyboard?.left ?? 0), top: this.convert(keyboard?.top ?? 0),
      width: this.convert(keyboard?.width ?? 0), height: this.convert(keyboard?.height ?? 0) };
    // On decorated windows start the app's entire toolbar below the title-button hit region.
    const titleBottom = this.title && this.title.width > 0 && this.title.height > 0 ?
      this.title.top + this.title.height : 0;
    const metrics = safeWindow(this.convert(bounds.width), this.convert(bounds.height),
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_SYSTEM) : empty,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_CUTOUT) : empty,
      manualInsets ? this.edges(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) : empty,
      keyboardVp, titleBottom, this.crease(bounds));
    this.storage.setOrCreate('orcaWindow', metrics);
  }
}

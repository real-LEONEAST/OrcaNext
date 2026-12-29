export interface EdgeInsets {
  top: number;
  bottom: number;
  left: number;
  right: number;
}

export interface AreaRect {
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface AvoidRects {
  top: AreaRect;
  bottom: AreaRect;
  left: AreaRect;
  right: AreaRect;
}

export interface TitleButtonArea {
  right: number;
  top: number;
  width: number;
  height: number;
}

export interface DesktopTitleLayout {
  // Occupied height, including any non-draggable clearance below the strip.
  height: number;
  rightInset: number;
}

export interface WindowMetrics extends EdgeInsets {
  width: number;
  height: number;
  bottomSafeArea: number;
  gestureBottom?: number;
  keyboardVisible: boolean;
  desktopTitle?: DesktopTitleLayout;
}

export type WidthClass = 'compact' | 'medium' | 'expanded';

const wideWindowMinWidth = 720;
const titleMinWidth = 160;
const titleMinHeight = 24;
const creaseMaxRatio = 0.35;
const creaseThinBand = 8;

export const WINDOW_STATUS_FULL_SCREEN = 1;
export const WINDOW_STATUS_MAXIMIZE = 2;
export const WINDOW_STATUS_FLOATING = 4;
export const DESKTOP_TITLE_FALLBACK_RIGHT_INSET = 168;
export const DESKTOP_TITLE_FALLBACK_HEIGHT = 40;
export const DESKTOP_TITLE_GUTTER = 8;
export const DESKTOP_TITLE_MIN_HEIGHT = 36;
export const DESKTOP_TITLE_MAX_HEIGHT = 40;
export const DESKTOP_TITLE_RECT_MAX_BOTTOM = 48;
export const DECOR_HEIGHT_MIN = 37;
export const DECOR_HEIGHT_MAX = 112;

export function widthClass(width: number, height: number): WidthClass {
  if (width < wideWindowMinWidth || Math.min(width, height) < 480) {
    return 'compact';
  }
  return width < 1040 ? 'medium' : 'expanded';
}

function intersects(a: AreaRect, b: AreaRect): boolean {
  return a.width > 0 && a.height > 0 && a.left < b.left + b.width && a.left + a.width > b.left &&
    a.top < b.top + b.height && a.top + a.height > b.top;
}

// Both the avoid rectangles and the drawable area are relative to the window origin.
export function drawableInsets(drawable: AreaRect, area: AvoidRects): EdgeInsets {
  const right = drawable.left + drawable.width;
  const bottom = drawable.top + drawable.height;
  return {
    top: intersects(area.top, drawable) ? Math.min(drawable.height, area.top.top + area.top.height - drawable.top) : 0,
    bottom: intersects(area.bottom, drawable) ? Math.min(drawable.height, bottom - area.bottom.top) : 0,
    left: intersects(area.left, drawable) ? Math.min(drawable.width, area.left.left + area.left.width - drawable.left) : 0,
    right: intersects(area.right, drawable) ? Math.min(drawable.width, right - area.right.left) : 0
  };
}

export function fitsDesktopTitle(windowWidth: number, buttons: TitleButtonArea): boolean {
  return windowWidth >= wideWindowMinWidth && buttons.right >= 0 && buttons.top >= 0 &&
    buttons.width > 0 && buttons.height >= titleMinHeight && windowWidth - buttons.right - buttons.width >= titleMinWidth;
}

export function desktopTitleDevice(deviceType: string): boolean {
  return deviceType === 'pc' || deviceType === '2in1';
}

export function desktopTitleEnabled(deviceType: string, windowStatus: number): boolean {
  return desktopTitleDevice(deviceType) && windowStatus !== WINDOW_STATUS_FULL_SCREEN;
}

export function validTitleButtonRect(buttons: TitleButtonArea | undefined, windowWidth: number): boolean {
  if (!buttons) {
    return false;
  }
  if (!Number.isFinite(buttons.right) || !Number.isFinite(buttons.top) ||
    !Number.isFinite(buttons.width) || !Number.isFinite(buttons.height)) {
    return false;
  }
  if (buttons.top < 0 || buttons.height <= 0 || buttons.top + buttons.height > DESKTOP_TITLE_RECT_MAX_BOTTOM) {
    return false;
  }
  if (buttons.width <= 0 || buttons.right < 0) {
    return false;
  }
  return windowWidth <= 0 || buttons.width + buttons.right <= windowWidth;
}

export function desktopTitleRightInset(buttons: TitleButtonArea): number {
  return Math.ceil(buttons.width + buttons.right + DESKTOP_TITLE_GUTTER);
}

export function desktopTitleBarHeight(buttons: TitleButtonArea): number {
  // A shifted button row can end below 40 vp. Clear its bottom edge even
  // though only the first 40 vp are draggable.
  return Math.max(DESKTOP_TITLE_MIN_HEIGHT, Math.ceil(buttons.top + buttons.height));
}

export function fitsTitleBesideRail(width: number, railWidth: number, title: DesktopTitleLayout): boolean {
  return width - railWidth - DESKTOP_TITLE_GUTTER - title.rightInset >= titleMinWidth;
}

export function resolveDesktopTitleLayout(rect: TitleButtonArea | undefined, windowWidth: number): DesktopTitleLayout {
  if (!rect || !validTitleButtonRect(rect, windowWidth)) {
    return { height: DESKTOP_TITLE_FALLBACK_HEIGHT, rightInset: DESKTOP_TITLE_FALLBACK_RIGHT_INSET };
  }
  return { height: desktopTitleBarHeight(rect), rightInset: desktopTitleRightInset(rect) };
}

export function decorHeightForRestore(height: number): number | undefined {
  if (!Number.isFinite(height) || height < DECOR_HEIGHT_MIN || height > DECOR_HEIGHT_MAX) {
    return undefined;
  }
  return Math.floor(height);
}

export function desktopTitleLayout(windowWidth: number, drawable: AreaRect, insets: EdgeInsets,
  buttons: TitleButtonArea): DesktopTitleLayout | undefined {
  // TitleButtonRect is already in vp and measures its right offset from the window's right edge.
  const buttonsLeft = windowWidth - buttons.right - buttons.width;
  const contentLeft = drawable.left + insets.left;
  const contentRight = drawable.left + drawable.width - insets.right;
  const height = Math.ceil(buttons.top + buttons.height - drawable.top - insets.top);
  if (Math.min(buttonsLeft, contentRight) - contentLeft < titleMinWidth ||
    height < titleMinHeight || height > drawable.height - insets.top - insets.bottom) {
    return undefined;
  }
  return { height, rightInset: Math.max(0, Math.ceil(contentRight - buttonsLeft)) };
}

export function safeWindow(width: number, height: number, system: EdgeInsets, cutout: EdgeInsets,
  navigation: EdgeInsets, keyboard: AreaRect, crease?: AreaRect): WindowMetrics {
  let top = Math.max(system.top, cutout.top);
  // Keep a landscape cutout notch that reaches the bottom edge inside the protected area too.
  const baseBottom = Math.max(system.bottom, cutout.bottom, navigation.bottom);
  let bottom = baseBottom;
  let left = Math.max(system.left, cutout.left, navigation.left);
  let right = Math.max(system.right, cutout.right, navigation.right);
  const keyboardVisible = keyboard.height > 0 && keyboard.width > 0;
  const coversBottom = keyboardVisible && keyboard.top + keyboard.height >= height - bottom;

  if (crease && crease.width > 0 && crease.height > 0) {
    const creaseRight = crease.left + crease.width;
    const creaseBottom = crease.top + crease.height;
    // A crease thicker than a third of the window is never a real hinge gap; pad a thin band instead
    // so a spurious crease reported in the expanded fold state cannot carve out half the window.
    if (crease.height >= crease.width && crease.left < width - right && creaseRight > left &&
      crease.top < height - bottom && creaseBottom > top) {
      const thin = crease.width > width * creaseMaxRatio;
      if (crease.left - left >= width - right - creaseRight) {
        right = Math.max(right, thin ? creaseThinBand : width - crease.left);
      } else {
        left = Math.max(left, thin ? creaseThinBand : creaseRight);
      }
    } else if (crease.width > crease.height && crease.top < height - bottom && creaseBottom > top &&
      crease.left < width - right && creaseRight > left) {
      const thin = crease.height > height * creaseMaxRatio;
      if (crease.top - top >= height - bottom - creaseBottom) {
        bottom = Math.max(bottom, thin ? creaseThinBand : height - crease.top);
      } else {
        top = Math.max(top, thin ? creaseThinBand : creaseBottom);
      }
    }
  }
  const bottomSafeArea = coversBottom ? Math.max(0, bottom - baseBottom) : bottom;
  return { top, bottom, left, right, width: Math.max(0, width - left - right),
    height: Math.max(0, height - top - bottom), bottomSafeArea, keyboardVisible };
}

// Manual immersive extension is safe only when the gesture indicator is the whole bottom inset
// and no keyboard covers it; three-button navigation and keyboards keep the full bottom safe area.
export function resolveGestureBottom(bottomSafeArea: number, indicatorBottom: number,
  keyboardVisible: boolean, manualInsets: boolean): number {
  if (!manualInsets || keyboardVisible) {
    return 0;
  }
  const indicator = Number.isFinite(indicatorBottom) && indicatorBottom > 0 ? indicatorBottom : 0;
  const bottom = Number.isFinite(bottomSafeArea) && bottomSafeArea > 0 ? bottomSafeArea : 0;
  if (indicator <= 0 || bottom !== indicator) {
    return 0;
  }
  return indicator;
}

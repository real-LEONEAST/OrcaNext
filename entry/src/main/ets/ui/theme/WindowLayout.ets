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

export interface WindowMetrics extends EdgeInsets {
  width: number;
  height: number;
  bottomSafeArea: number;
  keyboardVisible: boolean;
}

export type WidthClass = 'compact' | 'medium' | 'expanded';

export function widthClass(width: number, height: number): WidthClass {
  if (width < 720 || Math.min(width, height) < 480) {
    return 'compact';
  }
  return width < 1040 ? 'medium' : 'expanded';
}

export function safeWindow(width: number, height: number, system: EdgeInsets, cutout: EdgeInsets,
  navigation: EdgeInsets, keyboard: AreaRect, titleBottom: number, crease?: AreaRect): WindowMetrics {
  let top = Math.max(system.top, cutout.top, titleBottom);
  let bottom = Math.max(system.bottom, navigation.bottom);
  let left = Math.max(system.left, cutout.left, navigation.left);
  let right = Math.max(system.right, cutout.right, navigation.right);
  const keyboardVisible = keyboard.height > 0 && keyboard.width > 0;
  const coversBottom = keyboardVisible && keyboard.top + keyboard.height >= height - bottom;

  if (crease && crease.width > 0 && crease.height > 0) {
    const creaseRight = crease.left + crease.width;
    const creaseBottom = crease.top + crease.height;
    if (crease.height >= crease.width && crease.left < width - right && creaseRight > left &&
      crease.top < height - bottom && creaseBottom > top) {
      if (crease.left - left >= width - right - creaseRight) {
        right = Math.max(right, width - crease.left);
      } else {
        left = Math.max(left, creaseRight);
      }
    } else if (crease.width > crease.height && crease.top < height - bottom && creaseBottom > top &&
      crease.left < width - right && creaseRight > left) {
      if (crease.top - top >= height - bottom - creaseBottom) {
        bottom = Math.max(bottom, height - crease.top);
      } else {
        top = Math.max(top, creaseBottom);
      }
    }
  }
  const bottomSafeArea = coversBottom ? bottom - Math.max(system.bottom, navigation.bottom) : bottom;
  return { top, bottom, left, right, width: Math.max(0, width - left - right),
    height: Math.max(0, height - top - bottom), bottomSafeArea, keyboardVisible };
}

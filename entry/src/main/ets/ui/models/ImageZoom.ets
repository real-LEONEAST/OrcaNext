export const MIN_SCALE = 1;
export const MAX_SCALE = 4;
export const DOUBLE_TAP_SCALE = 2.5;

export interface PanOffset {
  offsetX: number;
  offsetY: number;
}

export interface ImageZoom extends PanOffset {
  scale: number;
}

export function clampScale(scale: number): number {
  return Number.isFinite(scale) ? Math.max(MIN_SCALE, Math.min(MAX_SCALE, scale)) : MIN_SCALE;
}

function clampOffset(value: number, overflow: number): number {
  if (!Number.isFinite(value) || !Number.isFinite(overflow) || overflow <= 0) {
    return 0;
  }
  return Math.max(-overflow / 2, Math.min(overflow / 2, value));
}

// ImageFit.Contain centers the fitted image. Letterboxing is never draggable.
export function clampPanOffset(offsetX: number, offsetY: number, scale: number, viewportW: number, viewportH: number,
  imageW: number = viewportW, imageH: number = viewportH): PanOffset {
  const zoom = clampScale(scale);
  if (zoom <= MIN_SCALE || viewportW <= 0 || viewportH <= 0 || imageW <= 0 || imageH <= 0) {
    return { offsetX: 0, offsetY: 0 };
  }
  const fit = Math.min(viewportW / imageW, viewportH / imageH);
  return {
    offsetX: clampOffset(offsetX, imageW * fit * zoom - viewportW),
    offsetY: clampOffset(offsetY, imageH * fit * zoom - viewportH)
  };
}

// ArkUI reports a cumulative scale. Keep the point under the original midpoint
// under the current one, using viewport-centered coordinates for both.
export function pinchZoom(startScale: number, startOffsetX: number, startOffsetY: number, gestureScale: number,
  startX: number = 0, startY: number = 0, currentX: number = startX, currentY: number = startY): ImageZoom {
  const base = clampScale(startScale);
  const scale = clampScale(base * gestureScale);
  if (scale <= MIN_SCALE) {
    return { scale: MIN_SCALE, offsetX: 0, offsetY: 0 };
  }
  const ratio = scale / base;
  return {
    scale,
    offsetX: currentX + (startOffsetX - startX) * ratio,
    offsetY: currentY + (startOffsetY - startY) * ratio
  };
}

export function doubleTapZoom(currentScale: number, tapX: number, tapY: number, viewportW: number, viewportH: number,
  imageW: number = viewportW, imageH: number = viewportH): ImageZoom {
  if (clampScale(currentScale) > MIN_SCALE) {
    return { scale: MIN_SCALE, offsetX: 0, offsetY: 0 };
  }
  const zoom = pinchZoom(MIN_SCALE, 0, 0, DOUBLE_TAP_SCALE, tapX - viewportW / 2, tapY - viewportH / 2);
  const offset = clampPanOffset(zoom.offsetX, zoom.offsetY, zoom.scale, viewportW, viewportH, imageW, imageH);
  return { scale: zoom.scale, offsetX: offset.offsetX, offsetY: offset.offsetY };
}

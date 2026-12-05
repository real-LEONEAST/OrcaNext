import type { BrowserFrameMetadata, BrowserSize } from '../../rpc/BrowserProtocol';

export interface BrowserPoint { x: number; y: number }

export interface BrowserGeometry {
  left: number;
  top: number;
  width: number;
  height: number;
  cssWidth: number;
  cssHeight: number;
}

function positive(value: number | undefined, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : fallback;
}

export function browserGeometry(pane: BrowserSize, image: BrowserSize, metadata: BrowserFrameMetadata,
  zoom: number): BrowserGeometry | undefined {
  if (!positive(pane.width, 0) || !positive(pane.height, 0) || !positive(image.width, 0) ||
    !positive(image.height, 0) || !positive(zoom, 0)) {
    return undefined;
  }
  // Fit the actual raster. The host can downsample it independently from its logical viewport.
  const scale = Math.min(pane.width / image.width, pane.height / image.height) * zoom;
  const width = image.width * scale;
  const height = image.height * scale;
  const pageScale = positive(metadata.pageScaleFactor, 1) * positive(metadata.zoomFactor, 1);
  const cssWidth = positive(metadata.deviceWidth, image.width) / pageScale;
  const cssHeight = positive(metadata.deviceHeight, image.height) / pageScale;
  if (!positive(cssWidth, 0) || !positive(cssHeight, 0)) {
    return undefined;
  }
  return { left: (pane.width - width) / 2, top: (pane.height - height) / 2, width, height, cssWidth, cssHeight };
}

export function browserPoint(geometry: BrowserGeometry, point: BrowserPoint): BrowserPoint | undefined {
  const x = (point.x - geometry.left) / geometry.width;
  const y = (point.y - geometry.top) / geometry.height;
  if (!Number.isFinite(x) || !Number.isFinite(y) || x < 0 || y < 0 || x >= 1 || y >= 1) {
    return undefined;
  }
  // CDP expects viewport CSS coordinates, so document scroll offsets play no part.
  return { x: Math.min(Math.round(x * geometry.cssWidth), Math.max(0, geometry.cssWidth - 1)),
    y: Math.min(Math.round(y * geometry.cssHeight), Math.max(0, geometry.cssHeight - 1)) };
}

export function browserWheelDelta(geometry: BrowserGeometry, dx: number, dy: number): BrowserPoint {
  return { x: -dx * geometry.cssWidth / geometry.width, y: -dy * geometry.cssHeight / geometry.height };
}

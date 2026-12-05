import { fromBase64, readUtf8 } from '../protocol/Bytes';

export const BROWSER_SCREENCAST = 'browser.screencast.v1';
export const BROWSER_PAGE_PROMPTS = 'browser.page-prompts.v1';
export const BROWSER_HISTORY = 'browser.tab-history-state.v1';
export const BROWSER_STOP = 'browser.mobile-stop.v1';
export const BROWSER_FLOATING_WORKSPACE = 'browser.floating-workspace.v1';

const HEADER_BYTES = 16;
const MAX_METADATA_BYTES = 64 * 1024;
const MAX_IMAGE_BYTES = 2 * 1024 * 1024;

export interface BrowserSize {
  width: number;
  height: number;
}

export interface BrowserFrameMetadata {
  deviceWidth?: number;
  deviceHeight?: number;
  pageScaleFactor?: number;
  zoomFactor?: number;
}

export interface BrowserFrame {
  seq: number;
  format: string;
  metadata: BrowserFrameMetadata;
  image: Uint8Array;
}

export interface BrowserCertificateFailure {
  displayHost?: string;
}

export interface BrowserTabInfo {
  browserPageId?: string | null;
  url?: string;
  loading?: boolean;
  canGoBack?: boolean;
  canGoForward?: boolean;
  certificateFailure?: BrowserCertificateFailure | null;
  loadError?: Object | null;
}

export interface BrowserPromptDetails {
  origin?: string | null;
  permissions?: string[];
  retry?: boolean;
}

export interface BrowserPagePrompt {
  requestId: string;
  kind: string;
  details: BrowserPromptDetails;
}

export interface BrowserEvent {
  type: string;
  subscriptionId?: string;
  browserPageId?: string;
  frameAck?: boolean;
  tab?: BrowserTabInfo;
  message?: string;
  dialogType?: string;
  defaultPromptText?: string;
  origin?: string | null;
  request?: BrowserPagePrompt;
  requestId?: string;
  binary?: BrowserBridgeFrame;
}

interface BrowserBridgeFrame {
  b64?: string;
  format?: string;
  frameSeq?: number;
  metadata?: BrowserFrameMetadata;
}

function isMetadata(value: Object | undefined): boolean {
  return !!value && typeof value === 'object' && !Array.isArray(value);
}

export function readBrowserFrame(bytes: Uint8Array): BrowserFrame | undefined {
  // The upstream 0x62/v1 frame header has no stream identifier. The RPC viewer owns its socket lane.
  if (bytes.length <= HEADER_BYTES || bytes[0] !== 0x62 || bytes[1] !== 1 || bytes[2] !== 1) {
    return undefined;
  }
  const format = bytes[3] === 1 ? 'jpeg' : bytes[3] === 2 ? 'png' : '';
  const header = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const length = header.getUint32(8, true);
  const imageOffset = HEADER_BYTES + length;
  const imageLength = bytes.length - imageOffset;
  if (!format || header.getUint32(12, true) !== 0 || length > MAX_METADATA_BYTES ||
    imageLength <= 0 || imageLength > MAX_IMAGE_BYTES) {
    return undefined;
  }
  try {
    const metadata = JSON.parse(readUtf8(bytes.subarray(HEADER_BYTES, imageOffset))) as BrowserFrameMetadata;
    if (isMetadata(metadata)) {
      return { seq: header.getUint32(4, true), format, metadata, image: bytes.subarray(imageOffset) };
    }
  } catch (_) {
    // A bad image packet does not affect the authenticated RPC connection.
  }
  return undefined;
}

export function readBrowserBridgeFrame(event: BrowserEvent): BrowserFrame | undefined {
  // Orca's mobile shell bridge carries the same frame as {type:'event', binary:{b64, frameSeq, format, metadata}}.
  const frame = event.type === 'event' ? event.binary : undefined;
  const seq = frame?.frameSeq;
  const data = frame?.b64;
  if (!frame || (frame.format !== 'jpeg' && frame.format !== 'png') || seq === undefined ||
    !Number.isInteger(seq) || seq < 0 || seq > 0xffffffff || !frame.metadata || !isMetadata(frame.metadata) ||
    typeof data !== 'string' || !data || data.length > Math.ceil(MAX_IMAGE_BYTES / 3) * 4) {
    return undefined;
  }
  try {
    const image = fromBase64(data);
    if (image.length <= MAX_IMAGE_BYTES) {
      return { seq, format: frame.format, metadata: frame.metadata, image };
    }
  } catch (_) {
    // Invalid bridge image bytes are ignored.
  }
  return undefined;
}

export function browserFrameImageBytes(frame: BrowserFrame): ArrayBuffer | undefined {
  const bytes = frame.image;
  if (frame.format !== 'jpeg' && frame.format !== 'png') {
    return undefined;
  }
  if (frame.format === 'jpeg' && (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff)) {
    return undefined;
  }
  if (frame.format === 'png') {
    if (bytes.length < 24) {
      return undefined;
    }
    const header = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    if (header.getUint32(0) !== 0x89504e47 || header.getUint32(4) !== 0x0d0a1a0a) {
      return undefined;
    }
  }
  // ImageKit expects only the image. A binary frame is often a view into an encrypted message buffer.
  const buffer = bytes.buffer as ArrayBuffer;
  return buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
}

export interface ChatMediaRef { kind: string; source: string; title: string }
export const VISUAL_MAX_BYTES = 512 * 1024;
export const VISUAL_INLINE_MAX_CHARS = 3 * 1024 * 1024;
export const CHAT_IMAGE_MAX_BYTES = 10 * 1024 * 1024;
// Largest multiple of three within the 256 KiB RPC limit. Only the last range needs Base64 padding.
export const ATTACHMENT_RANGE_BYTES = 262143;
export const ATTACHMENT_READ = 'native-chat.text-attachment-read.v1';
export interface VisualReply { ok: boolean; revision?: string; html?: string }
export interface VisualImagePage {
  ok: boolean; revision: string; mimeType: string; sizeBytes: number; offset: number; base64: string;
}
export interface AttachmentPage {
  snapshot: string; size: number; contentBase64: string; bytesRead: number; eof: boolean;
}

export function visualDirective(line: string): ChatMediaRef | undefined {
  const match = line.length <= 512 ? /^ {0,3}::orca-visual\{(.*)\}[ \t]*$/.exec(line) : null;
  if (!match) {
    return undefined;
  }
  let remaining = match[1].replace(/^[ \t]+/, '');
  const attributes = new Map<string, string>();
  while (remaining) {
    const attribute = /^([a-z]+)="([^"\\\x00-\x1f\x7f]*)"([ \t]+|$)/.exec(remaining);
    if (!attribute || attributes.has(attribute[1])) {
      return undefined;
    }
    attributes.set(attribute[1], attribute[2]);
    remaining = remaining.slice(attribute[0].length);
  }
  const file = attributes.get('file') ?? '';
  const title = attributes.get('title')?.trim() ?? '';
  if (file.length > 128 || title.length > 120 || file.includes('..') ||
    !/^[\p{L}\p{N}][\p{L}\p{M}\p{N}._-]*\.html$/u.test(file) ||
    /^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])\./i.test(file)) {
    return undefined;
  }
  return { kind: 'visual', source: file, title: title || file };
}

export function base64Size(content: string): number {
  if (typeof content !== 'string' || content.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(content)) {
    return -1;
  }
  return content.length / 4 * 3 - (content.endsWith('==') ? 2 : content.endsWith('=') ? 1 : 0);
}

export function imageData(mimeType: string, content: string): string {
  if (!/^image\/(png|jpeg|gif|webp|avif|bmp|tiff|heic|heif|x-icon)$/i.test(mimeType) ||
    typeof content !== 'string' || content.length > Math.ceil(CHAT_IMAGE_MAX_BYTES / 3) * 4) {
    return '';
  }
  const size = base64Size(content);
  return size > 0 && size <= CHAT_IMAGE_MAX_BYTES ? 'data:' + mimeType + ';base64,' + content : '';
}

export function imageDataSource(uri: string): string {
  const header = /^data:(image\/[a-z-]+);base64,/i.exec(uri);
  return header ? imageData(header[1], uri.slice(header[0].length)) : '';
}

export function storedImageMime(path: string): string {
  switch (path.split('.').pop()?.toLowerCase()) {
    case 'jpg':
    case 'jpeg': return 'image/jpeg';
    case 'png': return 'image/png';
    case 'gif': return 'image/gif';
    case 'webp': return 'image/webp';
    case 'bmp': return 'image/bmp';
    case 'avif': return 'image/avif';
    default: return '';
  }
}

export function visualImageSources(html: string): string[] {
  const files = new Set<string>();
  const tags = /<img\b[^>]*?\s+src\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s"'<>]+))/gi;
  let match = tags.exec(html);
  while (match && files.size < 8) {
    const src = match[1] ?? match[2] ?? match[3];
    const local = /^(?:file:\/\/|[A-Za-z]:[\\/])/i.test(src) || !/^(?:[a-z][a-z0-9+.-]*:|\/\/|#)/i.test(src);
    if (src.length <= 4096 && local) {
      files.add(src);
    }
    match = tags.exec(html);
  }
  return Array.from(files);
}

export function inlineVisualImages(html: string, images: Map<string, string>): string {
  let remaining = VISUAL_INLINE_MAX_CHARS;
  return html.replace(/(<img\b[^>]*?\s+src\s*=\s*)(?:"([^"]+)"|'([^']+)'|([^\s"'<>]+))/gi,
    (tag: string, prefix: string, doubleQuoted: string, singleQuoted: string, raw: string): string => {
      const image = images.get(doubleQuoted ?? singleQuoted ?? raw);
      if (!image) {
        return tag;
      }
      if (image.length > remaining) {
        return prefix + '""';
      }
      remaining -= image.length;
      return prefix + '"' + image + '"';
    });
}

export function visualDocument(html: string, title: string): string {
  const policy = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src data:; frame-src 'none'; form-action 'none'; base-uri 'none'";
  const isolated = '<meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="' + policy + '">' + html;
  return '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<style>html,body,iframe{width:100%;height:100%;border:0;margin:0;display:block}</style>' +
    '<iframe sandbox="" title="' + htmlAttribute(title) + '" srcdoc="' + htmlAttribute(isolated) + '"></iframe>';
}

function htmlAttribute(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

export function visualNavigationAllowed(url: string, previewBase64: string): boolean {
  if (url === 'about:blank' || url === 'about:srcdoc') {
    return true;
  }
  const header = /^data:text\/html(?:;charset=[a-z0-9_-]+)?;base64,/i.exec(url);
  return !!header && !!previewBase64 && url.length === header[0].length + previewBase64.length &&
    url.endsWith(previewBase64);
}

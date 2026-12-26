import type { BotItemImage } from './BotRpc';

export interface BotAttachmentFile {
  path: string;
  name: string;
  isPasteText: boolean;
}

export interface BotComment {
  cleanText: string;
  files: BotAttachmentFile[];
}

// Keep the opaque reference byte-for-byte. Never let a bidi control reorder a displayed extension.
export function attachmentDisplayName(name: string): string {
  return name.replace(/[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, '_');
}

// These are opaque host references. Only the attachment RPC may resolve them.
export function botAttachmentFile(path: string): BotAttachmentFile | undefined {
  if (typeof path !== 'string' || path.length > 4096 || /[\x00-\x1f\x7f-\x9f]/.test(path) ||
    !/^(?:\/(?!\/)|[a-z]:[\\/]|\\\\[^\\/?]+[\\/][^\\/]+[\\/])/i.test(path) ||
    path.includes('://')) {
    return undefined;
  }
  const parts = path.split(/[\\/]/);
  const name = parts[parts.length - 1];
  if (parts.includes('..') || parts.includes('.') || !name.trim() || /\.upload\.part$/i.test(name) ||
    parts[parts.length - 3]?.toLowerCase() !== 'agent-session-attachments' ||
    !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(parts[parts.length - 2])) {
    return undefined;
  }
  return { path, name: attachmentDisplayName(name), isPasteText: /^orca-paste-.*\.txt$/.test(name) };
}

// The desktop quotes whitespace and @, escaping only " in double quotes.
// Scan once so even an unterminated quoted token cannot cause regexp backtracking.
export function extractBotItemAttachments(text: string): BotComment {
  const files: BotAttachmentFile[] = [];
  const seen = new Set<string>();
  const kept: string[] = [];
  let start = 0;
  let i = 0;
  while (i < text.length) {
    if (text[i] !== '@' || (i > 0 && /[a-z0-9_@./\\=?#&%-]/i.test(text[i - 1]))) {
      i++;
      continue;
    }
    const at = i++;
    const quote = text[i] === '"' || text[i] === "'" ? text[i++] : '';
    const begin = i;
    while (i < text.length && (quote ? text[i] !== quote && !/[\r\n]/.test(text[i]) : !/\s/.test(text[i]))) {
      i += quote === '"' && text[i] === '\\' && text[i + 1] === '"' ? 2 : 1;
    }
    const end = i;
    if (quote && text[i] !== quote) {
      continue;
    }
    if (quote) {
      i++;
    }
    if (i - at > 8192 || (quote && (text[i] === '/' || text[i] === '\\'))) {
      continue;
    }
    const raw = text.slice(begin, end);
    const file = botAttachmentFile(quote === '"' ? raw.replace(/\\"/g, '"') : raw);
    if (file) {
      kept.push(text.slice(start, at));
      if (at > 0 && /[ \t]/.test(text[at - 1])) {
        while (i < text.length && /[ \t]/.test(text[i])) i++;
      }
      start = i;
      if (!seen.has(file.path)) {
        seen.add(file.path);
        files.push(file);
      }
    }
  }
  if (!files.length) {
    return { cleanText: text, files };
  }
  kept.push(text.slice(start));
  const cleanText = kept.join('').replace(/[ \t]+(?=\r?\n)/g, '').replace(/(\r?\n){3,}/g, '\n\n').trim();
  return { cleanText, files };
}

export function uniqueBotFiles(comments: BotComment[]): BotAttachmentFile[] {
  const files = new Map<string, BotAttachmentFile>();
  for (const comment of comments) {
    for (const file of comment.files) {
      files.set(file.path, file);
    }
  }
  return Array.from(files.values());
}

export function botAttachmentImages(images?: BotItemImage[]): BotItemImage[] {
  const results = new Map<string, BotItemImage>();
  for (const image of Array.isArray(images) ? images : []) {
    const file = botAttachmentFile(image?.path);
    if (file && /\.(png|jpe?g|gif|webp)$/i.test(file.name)) {
      const name = typeof image.name === 'string' && image.name.trim() && !/[\\/\x00-\x1f\x7f-\x9f]/.test(image.name) ?
        attachmentDisplayName(image.name) : file.name;
      results.set(file.path, { path: file.path, name, bytes: image.bytes });
    }
  }
  return Array.from(results.values());
}

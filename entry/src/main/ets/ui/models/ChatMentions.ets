export interface ChatMention {
  start: number;
  end: number;
  query: string;
}

interface BotMentionSpan {
  start: number;
  end: number;
  visibleStart: number;
  visibleEnd: number;
}

export interface BotMentionProjection {
  text: string;
  spans: BotMentionSpan[];
}

export interface MentionEdit {
  raw: string;
  caret: number;
}

export interface FileMentionLabel {
  name: string;
  folder: string;
}

export function botMentionToken(id: string, name: string): string | undefined {
  if (!/^[\w-]+$/.test(id) || !name.trim()) {
    return undefined;
  }
  return '[Bot: ' + name.replace(/[\r\n]+/g, ' ').replace(/[\\[\]]/g, '\\$&') + '](bot:' + id + ')';
}

export function botMentionProjection(raw: string): BotMentionProjection {
  const pattern = /\[Bot: ((?:\\[\\[\]]|[^\r\n\\[\]])+)\]\(bot(-chat)?:[\w-]+(?:\/[\w-]+)?(?:@(?:client:)?[\w-]+)?\)/g;
  let text = '';
  let offset = 0;
  const spans: BotMentionSpan[] = [];
  let match = pattern.exec(raw);
  while (match) {
    const start = match.index;
    const end = pattern.lastIndex;
    text += raw.slice(offset, start);
    const visibleStart = text.length;
    text += '@' + match[1].replace(/\\([\\[\]])/g, '$1') + (match[2] ? ' › 对话' : '');
    spans.push({ start, end, visibleStart, visibleEnd: text.length });
    offset = end;
    match = pattern.exec(raw);
  }
  return { text: text + raw.slice(offset), spans };
}

export interface ChatReferenceRange {
  start: number;
  end: number;
  bot: boolean;
}

export function chatReferenceRanges(raw: string, fileReferences: string[]): ChatReferenceRange[] {
  const projection = botMentionProjection(raw);
  const ranges: ChatReferenceRange[] = projection.spans.map((span): ChatReferenceRange =>
    ({ start: span.visibleStart, end: span.visibleEnd, bot: true }));
  for (const reference of fileReferences) {
    if (!reference) {
      continue;
    }
    let offset = raw.indexOf(reference);
    while (offset !== -1) {
      const end = offset + reference.length;
      if ((offset === 0 || /\s/.test(raw[offset - 1])) && (end === raw.length || /\s/.test(raw[end])) &&
        !projection.spans.some(span => offset < span.end && end > span.start)) {
        ranges.push({ start: visibleMentionCaret(projection, offset), end: visibleMentionCaret(projection, end),
          bot: false });
      }
      offset = raw.indexOf(reference, end);
    }
  }
  return ranges.sort((left, right) => left.start - right.start);
}

export function visibleBotMentions(raw: string): string {
  return botMentionProjection(raw).text;
}

export function rawMentionCaret(projection: BotMentionProjection, caret: number): number {
  let offset = 0;
  for (const span of projection.spans) {
    if (caret <= span.visibleStart) {
      break;
    }
    if (caret <= span.visibleEnd) {
      return span.end;
    }
    offset = span.end - span.visibleEnd;
  }
  return caret + offset;
}

export function visibleMentionCaret(projection: BotMentionProjection, caret: number): number {
  let offset = 0;
  for (const span of projection.spans) {
    if (caret <= span.start) {
      break;
    }
    if (caret <= span.end) {
      return span.visibleEnd;
    }
    offset = span.visibleEnd - span.end;
  }
  return caret + offset;
}

export function editBotMentions(raw: string, newText: string): MentionEdit {
  const projection = botMentionProjection(raw);
  const oldText = projection.text;
  let prefix = 0;
  while (prefix < oldText.length && prefix < newText.length && oldText[prefix] === newText[prefix]) {
    prefix++;
  }
  let oldTail = oldText.length;
  let newTail = newText.length;
  while (oldTail > prefix && newTail > prefix && oldText[oldTail - 1] === newText[newTail - 1]) {
    oldTail--;
    newTail--;
  }
  // A deletion can share the @ in its prefix with the next intact mention.
  const following = projection.spans.find(span => oldTail > span.visibleStart && oldTail < span.visibleEnd);
  if (following && newTail === prefix && oldTail > newTail) {
    const shift = oldTail - following.visibleStart;
    if (shift <= newTail && oldText.slice(following.visibleStart, oldTail) === newText.slice(newTail - shift, newTail)) {
      prefix -= shift;
      newTail -= shift;
      oldTail -= shift;
    }
  }
  let next = '';
  let offset = 0;
  for (const span of projection.spans) {
    if (span.visibleEnd <= prefix || span.visibleStart >= oldTail) {
      const delta = span.visibleEnd <= prefix ? 0 : newTail - oldTail;
      next += newText.slice(offset, span.visibleStart + delta) + raw.slice(span.start, span.end);
      offset = span.visibleEnd + delta;
    }
  }
  next += newText.slice(offset);
  return { raw: next, caret: rawMentionCaret(botMentionProjection(next), newTail) };
}

export function botMentionRank(name: string, query: string): number {
  const label = name.toLowerCase();
  const term = query.trim().toLowerCase();
  if (label === term) {
    return 0;
  }
  if (label.startsWith(term)) {
    return 1;
  }
  return label.includes(term) ? 2 : -1;
}

export function chatMentionAt(raw: string, caret: number, names: string[] = []): ChatMention | undefined {
  if (caret < 0 || caret > raw.length) {
    return undefined;
  }
  const before = raw.slice(0, caret);
  const start = Math.max(before.lastIndexOf('@'), before.lastIndexOf('＠'));
  if (start < 0 || (start > 0 && !/[\s(\u3008\u300a，。！？：；（【、]/.test(raw[start - 1]))) {
    return undefined;
  }
  if (botMentionProjection(raw).spans.some(span => caret > span.start && caret <= span.end)) {
    return undefined;
  }
  const query = before.slice(start + 1);
  if (query.length > 90 || /^[\s]/.test(query) || /[\r\n[\]]/.test(query) ||
    (/\s/.test(query) && !names.some(name => name.toLowerCase().includes(query.toLowerCase())))) {
    return undefined;
  }
  const suffix = raw.slice(caret).match(/^[^\s@＠,，。！？：；、()[\]]*/)?.[0] ?? '';
  return { start, end: caret + suffix.length, query };
}

export function replaceChatMention(raw: string, mention: ChatMention, token: string): MentionEdit {
  const before = raw.slice(0, mention.start) + token;
  const after = raw.slice(mention.end);
  if (after.startsWith(' ')) {
    return { raw: before + after, caret: before.length + 1 };
  }
  return { raw: before + ' ' + after, caret: before.length + 1 };
}

export function fileMentionLabel(path: string): FileMentionLabel {
  const split = path.lastIndexOf('/');
  return { name: path.slice(split + 1), folder: split < 0 ? '' : path.slice(0, split) };
}

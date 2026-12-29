import { t } from './Localizer';
import type { ChatContentFields, ChatItemBody } from '../../rpc/RuntimeRpc';
import { visibleBotMentions } from './ChatMentions';
import { ChatMediaRef as RpcChatMediaRef, visualDirective } from '../../rpc/ChatMedia';
import { allowedChatImageSource, chatBlockType, immutableChatAttachment } from './ChatImageReads';

// Access scope is assigned when projecting host blocks, never read from the wire.
export interface ChatMediaRef extends RpcChatMediaRef {
  allowOutsideWorktree?: boolean;
}

export interface MarkdownSpan {
  text: string;
  bold: boolean;
  italic: boolean;
  code: boolean;
  itemNumber?: number;
}

export interface MarkdownTableCell {
  text: string;
  spans: MarkdownSpan[];
  align: string;
  image?: ChatMediaRef;
}

export interface MarkdownTable {
  header: MarkdownTableCell[];
  rows: MarkdownTableCell[][];
}

export interface MarkdownBlock {
  kind: string;
  text: string;
  level: number;
  marker: string;
  language: string;
  spans: MarkdownSpan[];
  table?: MarkdownTable;
}

export interface ChatSection {
  kind: string;
  title: string;
  summary: string;
  detail: string;
  image?: boolean;
  media?: ChatMediaRef;
  toolType?: string;
  callId?: string;
  toolStatus?: string;
  toolName?: string;
  toolDiff?: boolean;
}

export function parseInline(text: string, bold: boolean = false, italic: boolean = false): MarkdownSpan[] {
  const spans: MarkdownSpan[] = [];
  const inline = /\\([\\`*_])|(`+)([^\n]+?)\2(?!`)|(\*\*\*|___|\*\*|__|\*|_)(\S(?:.*?\S)??)\4|\[([^\[\]\n]{1,512})\]\(item:([1-9]\d{0,9})\)/g;
  let offset = 0;
  let match = inline.exec(text);
  while (match) {
    const mark = match[4] ?? '';
    // Underscores inside identifiers and filenames are literal.
    if (mark.startsWith('_') && (/\w/.test(text.charAt(match.index - 1)) ||
      /\w/.test(text.charAt(inline.lastIndex)))) {
      inline.lastIndex = match.index + mark.length;
    } else {
      if (match.index > offset) {
        spans.push({ text: text.slice(offset, match.index), bold, italic, code: false });
      }
      if (match[6]) {
        // Local item links carry only a number. Images, escaped syntax and
        // arbitrary URLs never acquire navigation privileges.
        const previous = text.charAt(match.index - 1);
        if (previous === '!' || previous === '\\' || !match[6].trim()) {
          spans.push({ text: match[0], bold, italic, code: false });
        } else {
          spans.push({ text: match[6], bold, italic, code: false, itemNumber: Number(match[7]) });
        }
      } else if (match[1] || match[2]) {
        spans.push({ text: match[1] ?? match[3], bold, italic, code: !!match[2] });
      } else {
        spans.push(...parseInline(match[5], bold || mark.length >= 2, italic || mark.length % 2 === 1));
      }
      offset = inline.lastIndex;
    }
    match = inline.exec(text);
  }
  if (offset < text.length) {
    spans.push({ text: text.slice(offset), bold, italic, code: false });
  }
  return spans;
}

function prose(kind: string, text: string, level: number = 0, marker: string = ''): MarkdownBlock {
  return { kind, text, level, marker, language: '', spans: parseInline(text) };
}

function endsWithRowPipe(text: string): boolean {
  if (!text.endsWith('|')) {
    return false;
  }
  let escapes = 0;
  let index = text.length - 2;
  while (index >= 0 && text.charAt(index) === '\\') {
    escapes++;
    index--;
  }
  return escapes % 2 === 0;
}

function hasTablePipe(line: string): boolean {
  let ticks = 0;
  for (let index = 0; index < line.length; index++) {
    const char = line.charAt(index);
    if (char === '\\') {
      index++;
      continue;
    }
    if (char === '`') {
      let run = 1;
      while (index + run < line.length && line.charAt(index + run) === '`') {
        run++;
      }
      if (ticks === 0) {
        ticks = run;
      } else if (ticks === run) {
        ticks = 0;
      }
      index += run - 1;
      continue;
    }
    if (char === '|' && ticks === 0) {
      return true;
    }
  }
  return false;
}

function splitTableRow(line: string): string[] {
  let text = line.trim();
  if (text.startsWith('|')) {
    text = text.slice(1);
  }
  if (endsWithRowPipe(text)) {
    text = text.slice(0, text.length - 1);
  }
  const cells: string[] = [];
  let current = '';
  let ticks = 0;
  for (let index = 0; index < text.length; index++) {
    const char = text.charAt(index);
    if (char === '\\' && index + 1 < text.length) {
      const next = text.charAt(index + 1);
      if (next === '|') {
        current += '|';
      } else {
        current += char + next;
      }
      index++;
      continue;
    }
    if (char === '`') {
      let run = 1;
      while (index + run < text.length && text.charAt(index + run) === '`') {
        run++;
      }
      if (ticks === 0) {
        ticks = run;
      } else if (ticks === run) {
        ticks = 0;
      }
      for (let tick = 0; tick < run; tick++) {
        current += '`';
      }
      index += run - 1;
      continue;
    }
    if (char === '|' && ticks === 0) {
      cells.push(current);
      current = '';
      continue;
    }
    current += char;
  }
  cells.push(current);
  return cells.map((cell: string): string => cell.trim());
}

function tableAlign(cell: string): string {
  const left = cell.startsWith(':');
  const right = cell.endsWith(':');
  if (left && right) {
    return 'center';
  }
  return right ? 'right' : 'left';
}

function isTableDivider(cells: string[], count: number): boolean {
  if (count < 2 || count > 4096 || cells.length !== count) {
    return false;
  }
  for (const cell of cells) {
    if (!/^:?-+:?$/.test(cell)) {
      return false;
    }
  }
  return true;
}

interface TableCellImageMatch {
  alt: string;
  source: string;
}

export function allowedTableCellImageSource(source: string): boolean {
  if (!allowedChatImageSource(source)) {
    return false;
  }
  if (immutableChatAttachment(source)) {
    return true;
  }
  if (source.startsWith('data:') || /^[a-z]:/i.test(source) || source.startsWith('/') ||
    source.startsWith('\\') || source.startsWith('~')) {
    return false;
  }
  if (source.endsWith('/') || source.endsWith('\\')) {
    return false;
  }
  const parts = source.split(/[\\/]/);
  if (parts.includes('') || parts.includes('..')) {
    return false;
  }
  return parts[parts.length - 1] !== '.';
}

function matchTableCellImage(text: string): TableCellImageMatch | undefined {
  const match = /^!\[([^\]\r\n]*)\]\(([^\s)]+)\)$/.exec(text);
  if (!match) {
    return undefined;
  }
  return { alt: match[1], source: match[2] };
}

function tableImageName(alt: string, source: string): string {
  const trimmed = alt.trim();
  if (trimmed) {
    return trimmed;
  }
  const parts = source.split(/[\\/]/);
  return (parts[parts.length - 1] ?? '').trim();
}

function withoutUnsafeImages(text: string): string {
  return text.replace(/!\[([^\]\r\n]*)\]\([^)\r\n]*\)?/g, '$1');
}

function fallbackImageSpans(text: string): MarkdownSpan[] {
  const spans = parseInline(text);
  if (!spans.length) {
    spans.push({ text: ' ', bold: false, italic: false, code: false });
  }
  return spans;
}

function safeTableCellSpans(text: string): MarkdownSpan[] {
  const spans: MarkdownSpan[] = [];
  for (const span of parseInline(text)) {
    if (span.code || span.itemNumber !== undefined) {
      spans.push(span);
      continue;
    }
    const cleaned = withoutUnsafeImages(span.text);
    if (cleaned) {
      spans.push({ text: cleaned, bold: span.bold, italic: span.italic, code: false });
    }
  }
  if (!spans.length) {
    spans.push({ text: ' ', bold: false, italic: false, code: false });
  }
  return spans;
}

function buildTableCell(text: string, align: string): MarkdownTableCell {
  const match = matchTableCellImage(text);
  if (match) {
    const alt = match.alt.trim();
    if (allowedTableCellImageSource(match.source)) {
      const name = tableImageName(alt, match.source);
      return {
        text,
        spans: fallbackImageSpans(name),
        align,
        image: { kind: 'image', source: match.source, title: name }
      };
    }
    return { text, spans: fallbackImageSpans(alt), align };
  }
  return { text, spans: safeTableCellSpans(text), align };
}

function buildTableRow(cells: string[], aligns: string[], count: number): MarkdownTableCell[] {
  const result: MarkdownTableCell[] = [];
  for (let index = 0; index < count; index++) {
    result.push(buildTableCell(cells[index] ?? '', aligns[index] ?? 'left'));
  }
  return result;
}

export function parseMarkdown(source: string): MarkdownBlock[] {
  const blocks: MarkdownBlock[] = [];
  const lines = source.replace(/\r\n?/g, '\n').split('\n');
  const paragraph: string[] = [];
  const flush = (): void => {
    if (paragraph.length) {
      blocks.push(prose('paragraph', paragraph.join('\n')));
      paragraph.length = 0;
    }
  };
  for (let index = 0; index < lines.length; index++) {
    const line = lines[index];
    if (!line.trim()) {
      flush();
      continue;
    }
    const fence = /^ {0,3}(`{3,}|~{3,})\s*([^\s`~]*)\s*.*$/.exec(line);
    const heading = /^ {0,3}(#{1,6})[ \t]+(.+)$/.exec(line);
    const quote = /^ {0,3}>[ \t]?(.*)$/.exec(line);
    const list = /^([ \t]*)([-+*]|\d{1,9}[.)])[ \t]+(.+)$/.exec(line);
    let tableHeader: string[] = [];
    let tableDivider: string[] = [];
    if (!fence && hasTablePipe(line)) {
      tableHeader = splitTableRow(line);
      if (index + 1 < lines.length) {
        tableDivider = splitTableRow(lines[index + 1]);
      }
    }
    if (fence) {
      flush();
      const code: string[] = [];
      const close = new RegExp('^ {0,3}' + fence[1].charAt(0) + '{' + fence[1].length.toString() + ',}\\s*$');
      while (index + 1 < lines.length && !close.test(lines[index + 1])) {
        code.push(lines[++index]);
      }
      if (index + 1 < lines.length) {
        index++;
      }
      blocks.push({ kind: 'code', text: code.join('\n'), level: 0,
        marker: '', language: fence[2], spans: [] });
    } else if (isTableDivider(tableDivider, tableHeader.length)) {
      flush();
      const tableStart = index;
      const aligns = tableDivider.map(tableAlign);
      const header = buildTableRow(tableHeader, aligns, tableHeader.length);
      const rows: MarkdownTableCell[][] = [];
      let end = index + 2;
      while (end < lines.length) {
        const rowLine = lines[end];
        if (!rowLine.trim() || !hasTablePipe(rowLine) || /^ {0,3}(`{3,}|~{3,})/.test(rowLine)) {
          break;
        }
        const cells = splitTableRow(rowLine);
        // Preserve surplus text and avoid expanding sparse input into unbounded UI nodes.
        if (cells.length > aligns.length || (rows.length + 2) * aligns.length > 4096 ||
          /^ {0,3}(#{1,6}\s|>|[-+*]\s|\d+\.\s)/.test(rowLine)) {
          break;
        }
        rows.push(buildTableRow(cells, aligns, tableHeader.length));
        end++;
      }
      blocks.push({ kind: 'table', text: lines.slice(tableStart, end).join('\n'), level: 0,
        marker: '', language: '', spans: [], table: { header, rows } });
      index = end - 1;
    } else if (heading) {
      flush();
      blocks.push(prose('heading', heading[2].replace(/[ \t]+#+[ \t]*$/, ''), heading[1].length));
    } else if (quote) {
      flush();
      const quoted = [quote[1]];
      let next = /^ {0,3}>[ \t]?(.*)$/.exec(lines[index + 1] ?? '');
      while (next) {
        quoted.push(next[1]);
        index++;
        next = /^ {0,3}>[ \t]?(.*)$/.exec(lines[index + 1] ?? '');
      }
      blocks.push(prose('quote', quoted.join('\n')));
    } else if (list) {
      flush();
      const marker = list[2].length === 1 ? '•' : list[2];
      blocks.push(prose('list', list[3], Math.min(Math.floor(list[1].replace(/\t/g, '  ').length / 2), 3), marker));
    } else {
      paragraph.push(line);
    }
  }
  flush();
  return blocks;
}

function spansHaveText(spans: MarkdownSpan[]): boolean {
  const visible = /[^\s\u200B-\u200F\u202A-\u202E\u2060-\u206F]/;
  for (const span of spans) {
    if (visible.test(span.text)) {
      return true;
    }
  }
  return false;
}

export function markdownBlockHasText(block: MarkdownBlock): boolean {
  if (block.kind === 'code') {
    return spansHaveText([{ text: block.text, bold: false, italic: false, code: true }]);
  }
  if (block.table) {
    for (const cell of block.table.header) {
      if (cell.image || spansHaveText(cell.spans)) {
        return true;
      }
    }
    for (const row of block.table.rows) {
      for (const cell of row) {
        if (cell.image || spansHaveText(cell.spans)) {
          return true;
        }
      }
    }
    return false;
  }
  return spansHaveText(block.spans);
}

interface BoundedText {
  head?: string;
  byteLength?: number;
  truncated?: boolean;
}

function detailText(value?: Object | string | null): string {
  if (typeof value === 'string') {
    return value;
  }
  if (value === undefined || value === null) {
    return '';
  }
  const bounded = value as BoundedText;
  if (typeof bounded.head === 'string') {
    return bounded.head + (bounded.truncated ? '\n…（原始内容 ' + (bounded.byteLength ?? 0).toString() + ' 字节）' : '');
  }
  try {
    const text = JSON.stringify(value, null, 2) || '';
    return text.length > 16000 ? text.slice(0, 16000) + '\n…' : text;
  } catch {
    return '';
  }
}

export interface DiffLine {
  text: string;
  kind: string;
}

export function parseDiffLines(source: string): DiffLine[] {
  let oldCount = 0;
  let newCount = 0;
  return source.split('\n').map((text: string): DiffLine => {
    if (text.startsWith('diff --git ')) {
      oldCount = 0;
      newCount = 0;
      return { text, kind: 'header' };
    }
    const hunk = /^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@/.exec(text);
    if (hunk) {
      oldCount = Number(hunk[1] ?? 1);
      newCount = Number(hunk[2] ?? 1);
      return { text, kind: 'header' };
    }
    if (oldCount > 0 || newCount > 0) {
      oldCount -= Number(text.startsWith(' ') || text.startsWith('-'));
      newCount -= Number(text.startsWith(' ') || text.startsWith('+'));
    } else if (/^(?:index |--- |[+]{3} |\\ No newline)/.test(text)) {
      return { text, kind: 'header' };
    }
    const kind = text.startsWith('+') ? 'addition' : text.startsWith('-') ? 'deletion' : 'context';
    return { text, kind };
  });
}

function diffSections(source: string, fallback: string = '', explicit: boolean = false): ChatSection[] {
  const text = source.replace(/\r\n?/g, '\n').replace(/\n$/, '');
  if (!text.trim() || (!explicit && !/^diff --git |^@@ -\d|^--- [^\n]+\n[+]{3} /m.test(text))) {
    return [];
  }
  const result: ChatSection[] = [];
  const lines = parseDiffLines(text);
  let start = 0;
  let path = fallback;
  let sawHeader = false;
  const flush = (end: number): void => {
    if (end > start) {
      result.push({ kind: 'diff', title: '文件变更', summary: path,
        detail: lines.slice(start, end).map(row => row.text).join('\n') });
    }
  };
  for (let index = 0; index < lines.length; index++) {
    const row = lines[index];
    const next = lines[index + 1];
    if (row.text.startsWith('diff --git ')) {
      flush(index);
      start = index;
      path = row.text.split(' b/').pop() ?? fallback;
      sawHeader = false;
    } else if (row.kind === 'header' && row.text.startsWith('--- ') &&
      next?.kind === 'header' && next.text.startsWith('+++ ')) {
      if (sawHeader) {
        flush(index);
        start = index;
      }
      const destination = next.text.slice(4).split('\t')[0];
      path = (destination === '/dev/null' ? row.text.slice(4).split('\t')[0] : destination).replace(/^[ab]\//, '');
      sawHeader = true;
      index++;
    }
  }
  flush(lines.length);
  return result;
}

function textSections(source: string, allowVisuals: boolean): ChatSection[] {
  const text = source.replace(/\r\n?/g, '\n');
  const trimmed = text.trimStart();
  if (/^(?:diff --git |--- [^\n]+\n[+]{3} |@@ -\d)/.test(trimmed)) {
    return diffSections(trimmed);
  }
  const lines = text.split('\n');
  const sections: ChatSection[] = [];
  let start = 0;
  let visuals = 0;
  const emitProse = (end: number): void => {
    const detail = lines.slice(start, end).join('\n');
    if (detail.trim() && parseMarkdown(detail).some(markdownBlockHasText)) {
      sections.push({ kind: 'markdown', title: '', summary: '', detail });
    }
  };
  for (let index = 0; index < lines.length; index++) {
    const fence = /^ {0,3}(`{3,}|~{3,})\s*([^\s`~]*)/.exec(lines[index]);
    if (!fence) {
      const media = allowVisuals && visuals < 8 ? visualDirective(lines[index]) : undefined;
      if (media) {
        emitProse(index);
        sections.push({ kind: 'visual', title: t('agent22_media_visual', "Visualization"), summary: media.title, detail: '', media });
        start = index + 1;
        visuals++;
      }
      continue;
    }
    const first = index;
    const close = new RegExp('^ {0,3}' + fence[1].charAt(0) + '{' + fence[1].length.toString() + ',}\\s*$');
    while (index + 1 < lines.length && !close.test(lines[index + 1])) {
      index++;
    }
    if (/^(diff|patch)$/i.test(fence[2])) {
      emitProse(first);
      sections.push(...diffSections(lines.slice(first + 1, index + 1).join('\n'), '', true));
      start = index + 2;
    }
    index++;
  }
  emitProse(lines.length);
  return sections;
}

function sectionsFor(kind: string, fields: ChatContentFields, role: string, imageOperation: boolean = false): ChatSection[] {
  const text = typeof fields.text === 'string' ? fields.text : '';
  const name = [fields.name, fields.title, fields.filename].find(value => typeof value === 'string' && value) ?? '';
  const location = [fields.path, fields.url].find(value => typeof value === 'string' && value) ?? '';
  const type = chatBlockType(kind, role, location).toLowerCase().replace(/_/g, '-');
  if (type === 'reasoning' || type === 'thinking' || (type === 'text' && role === 'reasoning')) {
    const detail = text.trim() ? text : detailText(fields.detail ?? fields.summary);
    return detail.trim() ?
      [{ kind: 'reasoning', title: '思考过程', summary: name || fields.summary || detail.trim().split('\n')[0], detail }] :
      [];
  }
  if (type === 'diff' || type === 'patch') {
    return diffSections(text || detailText(fields.patch ?? fields.output ?? fields.result), location || name, true);
  }
  if (type === 'tool' || type === 'tool-call' || type === 'tool-result') {
    const input = detailText(fields.input);
    const output = detailText(fields.output ?? fields.result);
    const patch = detailText(fields.patch);
    const diffs = diffSections(patch || output || text, location, !!patch);
    const status = fields.endedAs === 'interrupted' ? '已中断' :
      fields.state === 'failed' || fields.isError ? '出错' :
        fields.state === 'running' ? '运行中' : fields.state === 'completed' ? '已完成' : '';
    const detail = [diffs.length && !patch && !output ? '' : text, input ? '输入\n' + input : '',
      output && (!diffs.length || patch) ? '输出\n' + output : ''].filter(part => part).join('\n\n');
    return [{ kind: 'tool', title: type === 'tool-result' ? '工具结果' : '工具调用',
      summary: [name || location, status].filter(part => part).join(' · '), detail,
      toolType: type, callId: fields.callId, toolStatus: status, toolName: name || location },
      ...diffs.map((section): ChatSection => ({
        kind: section.kind, title: section.title, summary: section.summary, detail: section.detail, toolDiff: true
      }))];
  }
  if (type === 'text' || (type === 'message' && text)) {
    return textSections(role === 'user' ? visibleBotMentions(text) : text, role === 'assistant');
  }
  if (type === 'attachment' || type === 'file' || type === 'file-ref' || type === 'image' || type === 'image-ref') {
    const image = type === 'image' || type === 'image-ref';
    const summary = name || (typeof fields.alt === 'string' ? fields.alt : '') || location.split(/[\\/]/).pop() || '';
    const detail = [text, location.startsWith('data:') ? '' : location].filter(part => part).join('\n');
    const media: ChatMediaRef | undefined = image && location ?
      { kind: 'image', source: location, title: summary || t('agent22_media_image', "Image") } : undefined;
    if (media && role === 'assistant' && imageOperation) {
      media.allowOutsideWorktree = true;
    }
    return [{ kind: 'attachment', title: image ? t('agent22_media_image_attachment', "Image attachment") : t('agent22_media_file_attachment', "File attachment"), summary, detail, image, media }];
  }
  if (type === 'permission' || type === 'permission-request' || type === 'permission-prompt' ||
    type === 'approval' || type === 'approval-request' || type === 'approval-prompt') {
    return [{ kind: 'permission', title: '权限请求', summary: [name, '只读'].filter(part => part).join(' · '),
      detail: text || detailText(fields) }];
  }
  return [];
}

function visibleChatContent(fields: ChatContentFields, role: string): boolean {
  if (role === 'system') {
    return fields.presentation === 'pull-request-event' || fields.presentation === 'codex-browser-completion';
  }
  return fields.presentation !== 'provider-turn-start';
}

export function chatSections(body: ChatItemBody): ChatSection[] {
  if (body.kind === 'status' || body.kind === 'turn' || body.origin === 'card-answer' || body.origin === 'bot-created') {
    return [];
  }
  const sections: ChatSection[] = [];
  const role = body.role ?? '';
  if (body.kind === 'message' && Array.isArray(body.blocks)) {
    let viewedImage = false;
    for (const block of body.blocks) {
      if (typeof block?.type === 'string' && visibleChatContent(block, role)) {
        sections.push(...sectionsFor(block.type, block, role,
          viewedImage || body.presentation === 'image-operation' || block.presentation === 'image-operation'));
      }
      // Older hosts sent the label without presentation metadata.
      viewedImage = block?.type === 'text' && (block.presentation === 'image-operation' ||
        (!block.presentation && block.text === 'Viewed image'));
    }
  }
  if (!sections.length && typeof body.kind === 'string' && visibleChatContent(body, role)) {
    sections.push(...sectionsFor(body.kind, body, role));
  }
  return sections;
}

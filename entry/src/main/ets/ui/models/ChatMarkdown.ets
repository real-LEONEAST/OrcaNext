import type { ChatContentFields, ChatItemBody } from '../../rpc/RuntimeRpc';

export interface MarkdownSpan {
  text: string;
  bold: boolean;
  italic: boolean;
  code: boolean;
}

export interface MarkdownBlock {
  kind: string;
  text: string;
  level: number;
  marker: string;
  language: string;
  spans: MarkdownSpan[];
}

export interface ChatSection {
  kind: string;
  title: string;
  summary: string;
  detail: string;
}

export function parseInline(text: string, bold: boolean = false, italic: boolean = false): MarkdownSpan[] {
  const spans: MarkdownSpan[] = [];
  const inline = /\\([\\`*_])|(`+)([^\n]+?)\2(?!`)|(\*\*\*|___|\*\*|__|\*|_)(\S(?:.*?\S)??)\4/g;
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
      if (match[1] || match[2]) {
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

function section(kind: string, fields: ChatContentFields, role: string): ChatSection | undefined {
  const type = kind.toLowerCase().replace(/_/g, '-');
  const text = typeof fields.text === 'string' ? fields.text : '';
  const name = [fields.name, fields.title, fields.filename].find(value => typeof value === 'string' && value) ?? '';
  const location = [fields.path, fields.url].find(value => typeof value === 'string' && value) ?? '';
  if (type === 'reasoning' || type === 'thinking' || (type === 'text' && role === 'reasoning')) {
    return { kind: 'reasoning', title: '思考过程', summary: '', detail: text };
  }
  if (type === 'tool' || type === 'tool-call' || type === 'tool-result' || type === 'diff') {
    const input = detailText(fields.input);
    const output = detailText(fields.output ?? fields.result ?? fields.patch);
    const status = fields.endedAs === 'interrupted' ? '已中断' :
      fields.state === 'failed' || fields.isError ? '出错' :
        fields.state === 'running' ? '运行中' : fields.state === 'completed' ? '已完成' : '';
    const detail = [text, input ? '输入\n' + input : '', output ? '输出\n' + output : ''].filter(part => part).join('\n\n');
    return { kind: 'tool', title: type === 'diff' ? '文件变更' : type === 'tool-result' ? '工具结果' : '工具调用',
      summary: [name || location, status].filter(part => part).join(' · '), detail };
  }
  if (type === 'text') {
    return text.trim() ? { kind: 'markdown', title: '', summary: '', detail: text } : undefined;
  }
  if (type === 'attachment' || type === 'file' || type === 'file-ref' || type === 'image' || type === 'image-ref') {
    const title = type.startsWith('image') ? '图片附件' : '文件附件';
    const summary = name || (typeof fields.alt === 'string' ? fields.alt : '') || location.split(/[\\/]/).pop() || '';
    const detail = [text, location].filter(part => part).join('\n');
    return { kind: 'attachment', title, summary, detail };
  }
  return { kind: 'other', title: '消息详情', summary: kind || '未知类型', detail: text || detailText(fields) };
}

export function chatSections(body: ChatItemBody): ChatSection[] {
  const sections: ChatSection[] = [];
  if (Array.isArray(body.blocks)) {
    for (const block of body.blocks) {
      const kind = typeof block?.type === 'string' ? block.type : '未知块';
      const next = block && section(kind, block, body.role ?? '');
      if (next) {
        sections.push(next);
      }
    }
  }
  // The desktop journal also sends tools and diffs as standalone rows.
  if (!sections.length && body.kind !== 'message' && body.kind !== 'status' && body.kind !== 'turn') {
    const next = section(typeof body.kind === 'string' ? body.kind : '', body, body.role ?? '');
    if (next) {
      sections.push(next);
    }
  }
  return sections;
}

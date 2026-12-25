// Lightweight pure-TypeScript syntax tokenizer for ChatMarkdown code blocks.
// Maps tokens directly to Batch 0's 9 syntax color tokens (orca_syntax_*) with a safe fallback for oversized blocks.

export type CodeTokenKind =
  | 'plain'
  | 'comment'
  | 'keyword'
  | 'string'
  | 'number'
  | 'type'
  | 'variable'
  | 'function'
  | 'tag'
  | 'punct';

export interface SyntaxToken {
  text: string;
  kind: CodeTokenKind;
}

export interface HighlightResult {
  tokens: SyntaxToken[];
  highlighted: boolean;
  language: string;
}

export const CODE_HIGHLIGHT_MAX_CHARS = 20000;
export const CODE_HIGHLIGHT_MAX_LINES = 400;
export const CODE_HIGHLIGHT_MAX_TOKENS = 4000;

export function syntaxColorName(kind: CodeTokenKind): string {
  switch (kind) {
    case 'comment': return 'orca_syntax_comment';
    case 'keyword': return 'orca_syntax_keyword';
    case 'string': return 'orca_syntax_string';
    case 'number': return 'orca_syntax_number';
    case 'type': return 'orca_syntax_type';
    case 'variable': return 'orca_syntax_variable';
    case 'function': return 'orca_syntax_function';
    case 'tag': return 'orca_syntax_tag';
    case 'punct': return 'orca_syntax_punct';
    default: return 'orca_chat_ink';
  }
}

export function normalizeCodeLanguage(language: string): string {
  const raw = (language || '').trim().toLowerCase();
  if (!raw) {
    return 'generic';
  }
  switch (raw) {
    case 'js':
    case 'jsx':
    case 'mjs':
    case 'cjs':
    case 'javascript':
    case 'ts':
    case 'tsx':
    case 'mts':
    case 'cts':
    case 'typescript':
    case 'ets':
    case 'arkts':
      return 'ts';
    case 'py':
    case 'py3':
    case 'python':
      return 'python';
    case 'json':
    case 'jsonc':
    case 'json5':
      return 'json';
    case 'sh':
    case 'bash':
    case 'zsh':
    case 'shell':
    case 'console':
    case 'pwsh':
    case 'powershell':
    case 'ps1':
      return 'bash';
    case 'diff':
    case 'patch':
      return 'diff';
    case 'html':
    case 'htm':
    case 'xml':
    case 'svg':
      return 'html';
    default:
      return 'generic';
  }
}

export function countCodeLines(source: string): number {
  if (!source) {
    return 0;
  }
  let lines = 1;
  for (let i = 0; i < source.length; i++) {
    if (source.charCodeAt(i) === 10) {
      lines++;
    }
  }
  return lines;
}

export function shouldHighlightCode(source: string): boolean {
  if (!source || source.length > CODE_HIGHLIGHT_MAX_CHARS) {
    return false;
  }
  return countCodeLines(source) <= CODE_HIGHLIGHT_MAX_LINES;
}

const TS_KEYWORDS = new Set<string>([
  'abstract', 'as', 'async', 'await', 'break', 'case', 'catch', 'class', 'const', 'continue',
  'debugger', 'declare', 'default', 'delete', 'do', 'else', 'enum', 'export', 'extends', 'false',
  'finally', 'for', 'from', 'function', 'get', 'if', 'implements', 'import', 'in', 'instanceof',
  'interface', 'is', 'keyof', 'let', 'namespace', 'new', 'null', 'of', 'override', 'private',
  'protected', 'public', 'readonly', 'return', 'set', 'static', 'struct', 'super', 'switch',
  'this', 'throw', 'true', 'try', 'type', 'typeof', 'undefined', 'var', 'void', 'while', 'yield'
]);

const TS_BUILTIN_TYPES = new Set<string>([
  'any', 'bigint', 'boolean', 'never', 'number', 'object', 'string', 'symbol', 'unknown'
]);

const PYTHON_KEYWORDS = new Set<string>([
  'False', 'None', 'True', 'and', 'as', 'assert', 'async', 'await', 'break', 'class', 'continue',
  'def', 'del', 'elif', 'else', 'except', 'finally', 'for', 'from', 'global', 'if', 'import',
  'in', 'is', 'lambda', 'nonlocal', 'not', 'or', 'pass', 'raise', 'return', 'try', 'while',
  'with', 'yield'
]);

const PYTHON_BUILTIN_TYPES = new Set<string>([
  'bool', 'bytes', 'dict', 'float', 'int', 'list', 'object', 'set', 'str', 'tuple'
]);

const BASH_KEYWORDS = new Set<string>([
  'awk', 'case', 'cat', 'cd', 'chmod', 'cp', 'curl', 'do', 'done', 'echo', 'elif', 'else',
  'esac', 'exit', 'export', 'false', 'fi', 'for', 'function', 'git', 'grep', 'if', 'in',
  'local', 'ls', 'mkdir', 'mv', 'node', 'npm', 'printf', 'readonly', 'return', 'rm', 'sed',
  'set', 'sudo', 'then', 'true', 'unset', 'until', 'while'
]);

const GENERIC_KEYWORDS = new Set<string>([
  'async', 'await', 'break', 'case', 'catch', 'class', 'const', 'continue', 'def', 'default',
  'do', 'elif', 'else', 'enum', 'export', 'extends', 'false', 'finally', 'fn', 'for', 'from',
  'func', 'function', 'if', 'impl', 'import', 'in', 'interface', 'let', 'match', 'mut', 'new',
  'nil', 'null', 'package', 'private', 'pub', 'public', 'return', 'select', 'static', 'struct',
  'switch', 'this', 'throw', 'trait', 'true', 'try', 'type', 'undefined', 'use', 'val', 'var',
  'void', 'where', 'while'
]);

function pushToken(tokens: SyntaxToken[], text: string, kind: CodeTokenKind): void {
  if (!text) {
    return;
  }
  const last = tokens.length > 0 ? tokens[tokens.length - 1] : undefined;
  if (last && last.kind === kind) {
    last.text += text;
  } else {
    tokens.push({ text, kind });
  }
}

function isDigit(code: number): boolean {
  return code >= 48 && code <= 57;
}

function isIdentStart(code: number): boolean {
  return (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code === 95 || code === 36;
}

function isIdentPart(code: number): boolean {
  return isIdentStart(code) || isDigit(code);
}

function isWhitespace(code: number): boolean {
  return code === 32 || code === 9 || code === 10 || code === 13;
}

function isPunctChar(ch: string): boolean {
  return '{}()[].,;:?+-*/%=!<>&|^~'.indexOf(ch) !== -1;
}

function readLineComment(source: string, start: number): number {
  let i = start;
  while (i < source.length && source.charCodeAt(i) !== 10) {
    i++;
  }
  return i;
}

function readBlockComment(source: string, start: number): number {
  const close = source.indexOf('*/', start + 2);
  return close === -1 ? source.length : close + 2;
}

function readQuotedString(source: string, start: number, quote: string, multiline: boolean): number {
  let i = start + 1;
  while (i < source.length) {
    const ch = source.charAt(i);
    if (ch === '\\') {
      i += 2;
      continue;
    }
    if (ch === quote) {
      return i + 1;
    }
    if (!multiline && ch === '\n') {
      return i;
    }
    i++;
  }
  return source.length;
}

function readTripleQuoted(source: string, start: number, quote: string): number {
  const delim = quote + quote + quote;
  let i = start + 3;
  while (i < source.length) {
    if (source.charAt(i) === '\\') {
      i += 2;
      continue;
    }
    if (source.startsWith(delim, i)) {
      return i + 3;
    }
    i++;
  }
  return source.length;
}

function readNumber(source: string, start: number): number {
  let i = start;
  if (source.charAt(i) === '0' && i + 1 < source.length) {
    const next = source.charAt(i + 1).toLowerCase();
    if (next === 'x' || next === 'b' || next === 'o') {
      i += 2;
      while (i < source.length && /[0-9a-fA-F_]/.test(source.charAt(i))) {
        i++;
      }
      if (i < source.length && source.charAt(i) === 'n') {
        i++;
      }
      return i;
    }
  }
  while (i < source.length && (isDigit(source.charCodeAt(i)) || source.charAt(i) === '_')) {
    i++;
  }
  if (i + 1 < source.length && source.charAt(i) === '.' && isDigit(source.charCodeAt(i + 1))) {
    i++;
    while (i < source.length && (isDigit(source.charCodeAt(i)) || source.charAt(i) === '_')) {
      i++;
    }
  }
  if (i < source.length && (source.charAt(i) === 'e' || source.charAt(i) === 'E')) {
    let j = i + 1;
    if (j < source.length && (source.charAt(j) === '+' || source.charAt(j) === '-')) {
      j++;
    }
    if (j < source.length && isDigit(source.charCodeAt(j))) {
      i = j;
      while (i < source.length && (isDigit(source.charCodeAt(i)) || source.charAt(i) === '_')) {
        i++;
      }
    }
  }
  if (i < source.length && source.charAt(i) === 'n') {
    i++;
  }
  return i;
}

function nextNonSpaceChar(source: string, start: number): string {
  let i = start;
  while (i < source.length && (source.charAt(i) === ' ' || source.charAt(i) === '\t')) {
    i++;
  }
  return i < source.length ? source.charAt(i) : '';
}

function tokenizeDiff(source: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  const lines = source.split('\n');
  for (let idx = 0; idx < lines.length; idx++) {
    const line = lines[idx];
    const suffix = idx < lines.length - 1 ? '\n' : '';
    let kind: CodeTokenKind = 'plain';
    if (line.startsWith('diff --git ') || line.startsWith('index ') ||
      line.startsWith('--- ') || line.startsWith('+++ ')) {
      kind = 'comment';
    } else if (line.startsWith('@@')) {
      kind = 'function';
    } else if (line.startsWith('+')) {
      kind = 'tag';
    } else if (line.startsWith('-')) {
      kind = 'keyword';
    }
    pushToken(tokens, line + suffix, kind);
  }
  return tokens;
}

function tokenizeJson(source: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  let i = 0;
  while (i < source.length) {
    const ch = source.charAt(i);
    const code = source.charCodeAt(i);
    if (isWhitespace(code)) {
      let j = i + 1;
      while (j < source.length && isWhitespace(source.charCodeAt(j))) {
        j++;
      }
      pushToken(tokens, source.slice(i, j), 'plain');
      i = j;
      continue;
    }
    if (ch === '/' && source.charAt(i + 1) === '/') {
      const end = readLineComment(source, i);
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }
    if (ch === '/' && source.charAt(i + 1) === '*') {
      const end = readBlockComment(source, i);
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }
    if (ch === '"') {
      const end = readQuotedString(source, i, '"', false);
      const isKey = nextNonSpaceChar(source, end) === ':';
      pushToken(tokens, source.slice(i, end), isKey ? 'tag' : 'string');
      i = end;
      continue;
    }
    if (isDigit(code) || (ch === '-' && i + 1 < source.length && isDigit(source.charCodeAt(i + 1)))) {
      const startNum = ch === '-' ? i + 1 : i;
      const end = readNumber(source, startNum);
      pushToken(tokens, source.slice(i, end), 'number');
      i = end;
      continue;
    }
    if (isIdentStart(code)) {
      let j = i + 1;
      while (j < source.length && isIdentPart(source.charCodeAt(j))) {
        j++;
      }
      const word = source.slice(i, j);
      const kind: CodeTokenKind = word === 'true' || word === 'false' || word === 'null' ? 'keyword' : 'plain';
      pushToken(tokens, word, kind);
      i = j;
      continue;
    }
    if (isPunctChar(ch)) {
      pushToken(tokens, ch, 'punct');
      i++;
      continue;
    }
    pushToken(tokens, ch, 'plain');
    i++;
  }
  return tokens;
}

function tokenizeHtml(source: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  let i = 0;
  while (i < source.length) {
    if (source.startsWith('<!--', i)) {
      const close = source.indexOf('-->', i + 4);
      const end = close === -1 ? source.length : close + 3;
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }
    if (source.charAt(i) === '<') {
      const isClose = source.charAt(i + 1) === '/';
      const isDecl = source.charAt(i + 1) === '!' || source.charAt(i + 1) === '?';
      const openEnd = i + (isClose || isDecl ? 2 : 1);
      if (openEnd < source.length && /[A-Za-z]/.test(source.charAt(openEnd))) {
        pushToken(tokens, source.slice(i, openEnd), 'punct');
        i = openEnd;
        let nameEnd = i;
        while (nameEnd < source.length && /[A-Za-z0-9:_-]/.test(source.charAt(nameEnd))) {
          nameEnd++;
        }
        pushToken(tokens, source.slice(i, nameEnd), 'tag');
        i = nameEnd;
        while (i < source.length) {
          const ch = source.charAt(i);
          if (ch === '>') {
            pushToken(tokens, '>', 'punct');
            i++;
            break;
          }
          if ((ch === '/' || ch === '?') && source.charAt(i + 1) === '>') {
            pushToken(tokens, source.slice(i, i + 2), 'punct');
            i += 2;
            break;
          }
          if (isWhitespace(source.charCodeAt(i))) {
            let j = i + 1;
            while (j < source.length && isWhitespace(source.charCodeAt(j))) {
              j++;
            }
            pushToken(tokens, source.slice(i, j), 'plain');
            i = j;
            continue;
          }
          if (ch === '"' || ch === "'") {
            const strEnd = readQuotedString(source, i, ch, true);
            pushToken(tokens, source.slice(i, strEnd), 'string');
            i = strEnd;
            continue;
          }
          if (ch === '=') {
            pushToken(tokens, '=', 'punct');
            i++;
            continue;
          }
          if (/[A-Za-z0-9:_@.-]/.test(ch)) {
            let attrEnd = i + 1;
            while (attrEnd < source.length && /[A-Za-z0-9:_@.-]/.test(source.charAt(attrEnd))) {
              attrEnd++;
            }
            pushToken(tokens, source.slice(i, attrEnd), 'variable');
            i = attrEnd;
            continue;
          }
          pushToken(tokens, ch, 'plain');
          i++;
        }
        continue;
      }
    }
    const nextTag = source.indexOf('<', i + 1);
    const end = nextTag === -1 ? source.length : nextTag;
    pushToken(tokens, source.slice(i, end), 'plain');
    i = end;
  }
  return tokens;
}

function tokenizeBash(source: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  let i = 0;
  let atLineOrCmdStart = true;
  while (i < source.length) {
    const ch = source.charAt(i);
    const code = source.charCodeAt(i);
    if (isWhitespace(code)) {
      let j = i + 1;
      let sawNewline = ch === '\n';
      while (j < source.length && isWhitespace(source.charCodeAt(j))) {
        if (source.charCodeAt(j) === 10) {
          sawNewline = true;
        }
        j++;
      }
      pushToken(tokens, source.slice(i, j), 'plain');
      if (sawNewline) {
        atLineOrCmdStart = true;
      }
      i = j;
      continue;
    }
    if (ch === '#' && (i === 0 || isWhitespace(source.charCodeAt(i - 1)))) {
      const end = readLineComment(source, i);
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }
    if (ch === '"' || ch === "'") {
      const end = readQuotedString(source, i, ch, ch === '"');
      pushToken(tokens, source.slice(i, end), 'string');
      atLineOrCmdStart = false;
      i = end;
      continue;
    }
    if (ch === '$') {
      let j = i + 1;
      if (j < source.length && source.charAt(j) === '{') {
        const close = source.indexOf('}', j + 1);
        j = close === -1 ? source.length : close + 1;
      } else if (j < source.length && /[A-Za-z0-9_?@#*$!-]/.test(source.charAt(j))) {
        j++;
        while (j < source.length && /[A-Za-z0-9_]/.test(source.charAt(j))) {
          j++;
        }
      }
      pushToken(tokens, source.slice(i, j), 'variable');
      atLineOrCmdStart = false;
      i = j;
      continue;
    }
    if (ch === '-' && (i === 0 || isWhitespace(source.charCodeAt(i - 1))) &&
      i + 1 < source.length && /[A-Za-z-]/.test(source.charAt(i + 1))) {
      let j = i + 1;
      while (j < source.length && /[A-Za-z0-9_-]/.test(source.charAt(j))) {
        j++;
      }
      pushToken(tokens, source.slice(i, j), 'type');
      atLineOrCmdStart = false;
      i = j;
      continue;
    }
    if (isDigit(code)) {
      const end = readNumber(source, i);
      pushToken(tokens, source.slice(i, end), 'number');
      atLineOrCmdStart = false;
      i = end;
      continue;
    }
    if (isIdentStart(code)) {
      let j = i + 1;
      while (j < source.length && (isIdentPart(source.charCodeAt(j)) || source.charAt(j) === '-')) {
        j++;
      }
      const word = source.slice(i, j);
      let kind: CodeTokenKind = 'plain';
      if (BASH_KEYWORDS.has(word)) {
        kind = 'keyword';
      } else if (nextNonSpaceChar(source, j) === '=') {
        kind = 'variable';
      } else if (atLineOrCmdStart) {
        kind = 'function';
      }
      pushToken(tokens, word, kind);
      atLineOrCmdStart = false;
      i = j;
      continue;
    }
    if (isPunctChar(ch)) {
      pushToken(tokens, ch, 'punct');
      if (ch === '|' || ch === ';' || ch === '&') {
        atLineOrCmdStart = true;
      }
      i++;
      continue;
    }
    pushToken(tokens, ch, 'plain');
    atLineOrCmdStart = false;
    i++;
  }
  return tokens;
}

function tokenizeCodeFamily(source: string, lang: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  const isPy = lang === 'python';
  const isTs = lang === 'ts';
  const keywords = isPy ? PYTHON_KEYWORDS : isTs ? TS_KEYWORDS : GENERIC_KEYWORDS;
  const builtinTypes = isPy ? PYTHON_BUILTIN_TYPES : isTs ? TS_BUILTIN_TYPES : TS_BUILTIN_TYPES;
  let i = 0;

  while (i < source.length) {
    const ch = source.charAt(i);
    const code = source.charCodeAt(i);

    if (isWhitespace(code)) {
      let j = i + 1;
      while (j < source.length && isWhitespace(source.charCodeAt(j))) {
        j++;
      }
      pushToken(tokens, source.slice(i, j), 'plain');
      i = j;
      continue;
    }

    if (!isPy && ch === '/' && source.charAt(i + 1) === '/') {
      const end = readLineComment(source, i);
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }

    if (!isPy && ch === '/' && source.charAt(i + 1) === '*') {
      const end = readBlockComment(source, i);
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }

    if ((isPy || lang === 'generic') && ch === '#') {
      const end = readLineComment(source, i);
      pushToken(tokens, source.slice(i, end), 'comment');
      i = end;
      continue;
    }

    if (isPy && (ch === 'f' || ch === 'r' || ch === 'b' || ch === 'u' ||
      ch === 'F' || ch === 'R' || ch === 'B' || ch === 'U') &&
      (source.charAt(i + 1) === '"' || source.charAt(i + 1) === "'")) {
      const quote = source.charAt(i + 1);
      const end = source.startsWith(quote + quote + quote, i + 1)
        ? readTripleQuoted(source, i + 1, quote)
        : readQuotedString(source, i + 1, quote, false);
      pushToken(tokens, source.slice(i, end), 'string');
      i = end;
      continue;
    }

    if (ch === '"' || ch === "'" || (!isPy && ch === '`')) {
      let end: number;
      if (isPy && source.startsWith(ch + ch + ch, i)) {
        end = readTripleQuoted(source, i, ch);
      } else {
        end = readQuotedString(source, i, ch, ch === '`');
      }
      pushToken(tokens, source.slice(i, end), 'string');
      i = end;
      continue;
    }

    if (ch === '@' && i + 1 < source.length && isIdentStart(source.charCodeAt(i + 1))) {
      let j = i + 2;
      while (j < source.length && isIdentPart(source.charCodeAt(j))) {
        j++;
      }
      pushToken(tokens, source.slice(i, j), 'type');
      i = j;
      continue;
    }

    if (isDigit(code)) {
      const end = readNumber(source, i);
      pushToken(tokens, source.slice(i, end), 'number');
      i = end;
      continue;
    }

    if (isIdentStart(code)) {
      let j = i + 1;
      while (j < source.length && isIdentPart(source.charCodeAt(j))) {
        j++;
      }
      const word = source.slice(i, j);
      let kind: CodeTokenKind = 'plain';
      if (keywords.has(word)) {
        kind = 'keyword';
      } else if (builtinTypes.has(word)) {
        kind = 'type';
      } else if (nextNonSpaceChar(source, j) === '(') {
        kind = 'function';
      } else if (word.length > 1 && word.charCodeAt(0) >= 65 && word.charCodeAt(0) <= 90) {
        kind = 'type';
      }
      pushToken(tokens, word, kind);
      i = j;
      continue;
    }

    if (isPunctChar(ch)) {
      pushToken(tokens, ch, 'punct');
      i++;
      continue;
    }

    pushToken(tokens, ch, 'plain');
    i++;
  }
  return tokens;
}

export function highlightCode(source: string, language: string = ''): HighlightResult {
  const normalized = normalizeCodeLanguage(language);
  if (!shouldHighlightCode(source)) {
    return {
      tokens: source ? [{ text: source, kind: 'plain' }] : [],
      highlighted: false,
      language: normalized
    };
  }
  let tokens: SyntaxToken[];
  switch (normalized) {
    case 'diff':
      tokens = tokenizeDiff(source);
      break;
    case 'json':
      tokens = tokenizeJson(source);
      break;
    case 'html':
      tokens = tokenizeHtml(source);
      break;
    case 'bash':
      tokens = tokenizeBash(source);
      break;
    default:
      tokens = tokenizeCodeFamily(source, normalized);
      break;
  }
  if (tokens.length > CODE_HIGHLIGHT_MAX_TOKENS) {
    return {
      tokens: [{ text: source, kind: 'plain' }],
      highlighted: false,
      language: normalized
    };
  }
  return {
    tokens,
    highlighted: true,
    language: normalized
  };
}

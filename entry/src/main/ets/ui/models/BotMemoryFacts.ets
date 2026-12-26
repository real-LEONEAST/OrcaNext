import { classifyBotFactsError } from '../../rpc/BotFactsToolsRpc';
import { t } from './Localizer';

export interface BotMemoryFact {
  rawLine: string;
  lineIndex: number;
  date: string;
  text: string;
  source: string;
  normalized: string;
}

export interface BotMemoryAnalysis {
  facts: BotMemoryFact[];
  lineCount: number;
  progress: number;
  truncated: boolean;
}

export interface BotMemorySnapshot {
  content: string;
  truncated: boolean;
  missing?: boolean;
}

export type FactWriteProblem = 'ok' | 'truncated' | 'stale' | 'missing' | 'ambiguous';

export function normalizeFactText(text: string): string {
  return text
    .replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/[*_~`]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export function factSourceDisplay(source: string): string {
  if (typeof source !== 'string') {
    return '';
  }
  return source.trim().replace(/\s*<https?:\/\/[^>\s]+>\s*$/i, '').trim();
}

function isHorizontalRule(trimmed: string): boolean {
  const compact = trimmed.replace(/\s+/g, '');
  if (compact.length < 3) {
    return false;
  }
  const first = compact.charAt(0);
  if (first !== '-' && first !== '*' && first !== '_') {
    return false;
  }
  for (let i = 1; i < compact.length; i++) {
    if (compact.charAt(i) !== first) {
      return false;
    }
  }
  return true;
}

function isHeading(trimmed: string): boolean {
  let count = 0;
  while (count < trimmed.length && trimmed.charAt(count) === '#') {
    count++;
  }
  if (count < 1 || count > 6) {
    return false;
  }
  return count === trimmed.length || trimmed.charAt(count) === ' ' || trimmed.charAt(count) === '\t';
}

function isTableLine(trimmed: string): boolean {
  if (trimmed.startsWith('|')) {
    return true;
  }
  return trimmed.includes('|') && /^[|\s:-]+$/.test(trimmed);
}

function isTemplateNote(trimmed: string): boolean {
  return trimmed.startsWith('>');
}

function skipLineContent(trimmed: string): boolean {
  if (!trimmed) {
    return true;
  }
  if (trimmed.startsWith('<!--') || trimmed.startsWith('-->')) {
    return true;
  }
  if (isHeading(trimmed) || isTableLine(trimmed) || isHorizontalRule(trimmed) || isTemplateNote(trimmed)) {
    return true;
  }
  return false;
}

function stripListMarker(trimmed: string): string {
  if (trimmed.startsWith('- ')) {
    return trimmed.slice(2).trim();
  }
  if (trimmed.startsWith('* ')) {
    return trimmed.slice(2).trim();
  }
  if (trimmed === '-' || trimmed === '*') {
    return '';
  }
  return trimmed;
}

interface ParsedFactBody {
  date: string;
  text: string;
  source: string;
}

function parseFactBody(body: string): ParsedFactBody {
  let rest = body.trim();
  let date = '';
  const dateMatch = /^(\d{4}-\d{2}-\d{2})(?:\s+|$)/.exec(rest);
  if (dateMatch) {
    date = dateMatch[1];
    rest = rest.slice(dateMatch[0].length).trim();
  }
  let source = '';
  const marker = ' · from: ';
  const at = rest.lastIndexOf(marker);
  if (at >= 0) {
    source = factSourceDisplay(rest.slice(at + marker.length));
    rest = rest.slice(0, at).trim();
  }
  return { date, text: rest, source };
}

export function parseMemoryFacts(content: string): BotMemoryFact[] {
  const facts: BotMemoryFact[] = [];
  if (typeof content !== 'string' || content.length === 0) {
    return facts;
  }
  const lines = content.split(/\r?\n/);
  let fenceChar = '';
  let inComment = false;
  for (let lineIndex = 0; lineIndex < lines.length; lineIndex++) {
    const rawLine = lines[lineIndex];
    const trimmed = rawLine.trim();
    if (fenceChar) {
      if (fenceChar === '`' && /^`{3,}\s*$/.test(trimmed)) {
        fenceChar = '';
      } else if (fenceChar === '~' && /^~{3,}\s*$/.test(trimmed)) {
        fenceChar = '';
      }
      continue;
    }
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      fenceChar = trimmed.charAt(0);
      continue;
    }
    if (inComment) {
      if (trimmed.includes('-->')) {
        inComment = false;
      }
      continue;
    }
    if (trimmed.startsWith('<!--')) {
      if (!trimmed.includes('-->')) {
        inComment = true;
      }
      continue;
    }
    if (skipLineContent(trimmed)) {
      continue;
    }
    const body = stripListMarker(trimmed);
    if (!body) {
      continue;
    }
    const parsed = parseFactBody(body);
    if (!parsed.text) {
      continue;
    }
    const fact: BotMemoryFact = {
      rawLine,
      lineIndex,
      date: parsed.date,
      text: parsed.text,
      source: parsed.source,
      normalized: normalizeFactText(parsed.text)
    };
    if (fact.normalized) {
      facts.push(fact);
    }
  }
  return facts;
}

export function memoryLineCount(content: string): number {
  if (typeof content !== 'string') {
    return 0;
  }
  const trimmed = content.replace(/\s+$/, '');
  if (!trimmed) {
    return 0;
  }
  return trimmed.split(/\r?\n/).length;
}

export function memoryProgress(lineCount: number): number {
  if (!Number.isFinite(lineCount) || lineCount <= 0) {
    return 0;
  }
  return Math.min(100, Math.round(lineCount / 2));
}

export function analyzeBotMemory(content: string, truncated: boolean): BotMemoryAnalysis {
  const lineCount = memoryLineCount(content);
  return {
    facts: parseMemoryFacts(content),
    lineCount,
    progress: memoryProgress(lineCount),
    truncated: truncated === true
  };
}

export function countFactMatches(facts: BotMemoryFact[], target: BotMemoryFact): number {
  let count = 0;
  for (const fact of facts) {
    if (fact.normalized === target.normalized) {
      count++;
    }
  }
  return count;
}

export function countTextMatches(facts: BotMemoryFact[], text: string): number {
  const normalized = normalizeFactText(text);
  if (!normalized) {
    return 0;
  }
  let count = 0;
  for (const fact of facts) {
    if (fact.normalized === normalized) {
      count++;
    }
  }
  return count;
}

export function verifyFactWrite(before: BotMemorySnapshot, target: BotMemoryFact, fresh: BotMemorySnapshot): FactWriteProblem {
  if (before.truncated || fresh.truncated) {
    return 'truncated';
  }
  const facts = parseMemoryFacts(fresh.content);
  let matches = 0;
  let match: BotMemoryFact | undefined = undefined;
  for (const fact of facts) {
    if (fact.normalized === target.normalized) {
      matches++;
      if (!match) {
        match = fact;
      }
    }
  }
  if (matches === 0 || !match) {
    return 'missing';
  }
  if (matches > 1) {
    return 'ambiguous';
  }
  if (before.content !== fresh.content) {
    return 'stale';
  }
  if (match.rawLine !== target.rawLine || match.lineIndex !== target.lineIndex) {
    return 'stale';
  }
  return 'ok';
}

export function canAddFact(text: string): boolean {
  return typeof text === 'string' && text.trim().length > 0;
}

export function canSaveFactEdit(oldText: string, nextText: string): boolean {
  if (typeof oldText !== 'string' || oldText.length === 0 || typeof nextText !== 'string') {
    return false;
  }
  const next = nextText.trim();
  return next.length > 0 && next !== oldText.trim();
}

export function shortFactPreview(text: string, limit: number = 24): string {
  const clean = text.replace(/\s+/g, ' ').trim();
  if (limit < 1) {
    limit = 1;
  }
  if (clean.length <= limit) {
    return clean;
  }
  return clean.slice(0, limit) + '…';
}

export function writeBlockText(problem: FactWriteProblem): string {
  switch (problem) {
    case 'truncated':
      return t('bot_memory_fact_truncated', '文件过大，仅显示部分内容；已禁止编辑与忘记。');
    case 'stale':
      return t('bot_memory_fact_changed', '记忆已变化，请核对后再保存；草稿已保留。');
    case 'missing':
      return t('bot_memory_fact_missing', '这条记忆已不在当前快照中，请刷新后重试。');
    case 'ambiguous':
      return t('bot_memory_fact_ambiguous', '检测到多条等价记忆，请先在电脑端整理后再操作。');
    default:
      return '';
  }
}

export function botMemoryErrorText(error: Error, reading: boolean = false): string {
  const kind = classifyBotFactsError(error);
  switch (kind) {
    case 'legacy':
      return t('bot_memory_fact_error_legacy', '电脑端 Orca 版本暂不支持此操作，请更新后重试。');
    case 'permission':
      return t('bot_memory_fact_error_permission', '电脑未授权管理此 Bot 的记忆。');
    case 'conflict':
      return t('bot_memory_fact_changed', '记忆已变化，请核对后再保存；草稿已保留。');
    case 'no_fact':
      return t('bot_memory_fact_error_no_fact', '没有可保存的事实内容，请补全正文。');
    case 'disconnected':
      return t('bot_memory_fact_error_disconnected', '连接已断开，结果尚未确认，请刷新核对。');
    case 'timeout':
      return t('bot_memory_fact_error_timeout', '电脑响应超时，结果尚未确认，请刷新核对。');
    default:
      return reading ? t('bot_memory_fact_error_read', '无法读取当前记忆，请重试。') :
        t('bot_memory_fact_error_write', '操作未完成，请重试。');
  }
}

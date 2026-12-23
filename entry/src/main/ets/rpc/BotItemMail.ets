import { botItemStatusLabel } from './BotRpc';

import { t } from '../ui/models/Localizer';

export interface BotItemMailRef {
  eventId?: string;
  number?: number;
}

export interface BotItemNoteAuthor {
  title?: string | null;
}

export interface BotItemNoteEntry {
  event: string;
  number?: number;
  title?: string;
  from?: string;
  to?: string;
  note?: string;
  text?: string;
}

export interface BotItemSummary {
  number?: number;
  title: string;
  status?: string;
  action: string;
}

export interface BotItemUpdate {
  subject: string;
  detail: string;
  itemEventId?: string;
  answered?: boolean;
  item?: BotItemSummary;
}

interface ItemChange {
  action: string;
  number?: number;
  title: string;
  status?: string;
  words: string;
}

function cleanText(value?: string | null): string {
  return typeof value === 'string' ? value.trim() : '';
}

function singleLine(value: string): string {
  return value.replace(/\s+/g, ' ').trim();
}

function answerPreview(text: string): string {
  const choices: string[] = [];
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    const arrow = line.indexOf(' →');
    if (arrow !== -1 && !line.startsWith('>')) {
      const choice = line.slice(arrow + 2).trim();
      if (choice) {
        choices.push(choice);
      }
    }
  }
  return choices.length ? choices.join('、') : singleLine(text);
}

function mailActionText(action: string): string {
  switch (action) {
    case '回答了': return t('mail_answered', '回答了');
    case '评论了': return t('mail_commented', '评论了');
    case '变更了状态': return t('mail_status_changed', '变更了状态');
    case '创建了任务项': return t('mail_created', '创建了任务项');
    case '添加了关联': return t('mail_linked', '添加了关联');
    case '调整了负责人': return t('mail_reassigned', '调整了负责人');
    case '更新了任务项': return t('mail_updated', '更新了任务项');
    default: return action;
  }
}

function summarize(changes: ItemChange[], actor: string, itemEventId?: string): BotItemUpdate {
  const lead = changes.find(change => change.action === '回答了') ??
    changes.find(change => change.action === '评论了') ?? changes[0];
  const separator = actor === '你' ? '' : ' ';
  const isAnswer = lead.action === '回答了';
  const excerpt = isAnswer ? answerPreview(lead.words) : singleLine(lead.words);
  const detail = changes.map(change => {
    const label = change.number ? '任务项 #' + change.number.toString() : '任务项';
    return [change.title ? label + ' · ' + change.title : label, actor + separator + mailActionText(change.action),
      change.words].filter(value => value).join('\n');
  }).join('\n\n');
  const item: BotItemSummary | undefined = lead.number !== undefined || lead.title ? {
    number: lead.number,
    title: lead.title,
    status: lead.status,
    action: actor + separator + mailActionText(lead.action)
  } : undefined;
  return { subject: [actor + separator + mailActionText(lead.action), excerpt].filter(value => value).join(' · ').slice(0, 180), detail,
    itemEventId, answered: isAnswer && !!excerpt, item };
}

function noteActor(by?: string | BotItemNoteAuthor, ownerName?: string | null): string {
  if (typeof by === 'object' && by !== null) {
    return singleLine(cleanText(by.title)) || 'Bot 的其他对话';
  }
  switch (by) {
    case 'owner': return '你';
    case 'bot': return singleLine(cleanText(ownerName)) || 'Bot';
    case 'other-chat': return 'Bot 的其他对话';
    default: return '其他代理';
  }
}

export function botItemNoteUpdate(entries: BotItemNoteEntry[] | undefined, by?: string | BotItemNoteAuthor,
  noteId?: string, ownerName?: string | null): BotItemUpdate | undefined {
  if (!Array.isArray(entries) || !entries.length) {
    return undefined;
  }
  const changes: ItemChange[] = [];
  for (const entry of entries) {
    if (!entry || !['made', 'status', 'edited', 'commented', 'linked'].includes(entry.event)) {
      continue;
    }
    const title = singleLine(cleanText(entry.title));
    const number = Number.isSafeInteger(entry.number) ? entry.number : undefined;
    if (entry.event === 'status' && cleanText(entry.to)) {
      const rawStatus = cleanText(entry.to);
      const state = botItemStatusLabel(rawStatus);
      const from = cleanText(entry.from);
      const transition = from && from !== entry.to ? botItemStatusLabel(from) + ' → ' + state : state;
      changes.push({ action: '变更了状态', title, number, status: rawStatus,
        words: [transition, cleanText(entry.note)].filter(value => value).join('\n') });
    } else {
      let action = '更新了任务项';
      switch (entry.event) {
        case 'made': action = '创建了任务项'; break;
        case 'commented': action = '评论了'; break;
        case 'linked': action = '添加了关联'; break;
      }
      changes.push({ action, title, number, words: cleanText(entry.text) });
    }
  }
  const delivery = /^m(\d+)$/.exec(cleanText(noteId))?.[1];
  return changes.length ? summarize(changes, noteActor(by, ownerName), delivery ? 'e' + delivery : undefined) : undefined;
}

function itemMailActor(subject: string): string {
  if (/^Your owner\b/i.test(subject)) {
    return '你';
  }
  if (/^Your other chat\b/i.test(subject)) {
    return 'Bot 的其他对话';
  }
  const name = /^(.*?)\s+(?:commented|updated|changed|moved|reopened|marked|canceled|reassigned|answered|edited|linked)\b/i
    .exec(subject)?.[1]?.trim();
  return name === 'Another agent' ? '其他代理' : name || 'Orca';
}

function mailStatus(words: string): string {
  switch (words.toLowerCase()) {
    case 'planned': return 'planned';
    case 'in progress': return 'working';
    case 'waiting': return 'waiting';
    case 'needs you': return 'needs_you';
    case 'done': return 'done';
    case 'canceled': return 'canceled';
    default: return '';
  }
}

function mailChange(words: string, title: string, number?: number): ItemChange {
  if (/\banswered your question\b/i.test(words)) {
    return { action: '回答了', number, title, words: '' };
  }
  if (/\bcommented\b/i.test(words)) {
    return { action: '评论了', number, title, words: '' };
  }
  const moved = /(?:moved it to|reopened it as)\s+(Planned|In progress|Waiting|Needs you|Done|Canceled)\b/i.exec(words);
  const status = moved ? mailStatus(moved[1]) :
    /\bmarked it Done\b/i.test(words) ? 'done' : /\bcanceled it\b/i.test(words) ? 'canceled' : '';
  if (status) {
    const note = /:\s*"(.+)"\s*$/.exec(words)?.[1] ?? '';
    return { action: '变更了状态', number, title, status,
      words: [botItemStatusLabel(status), note].filter(value => value).join('\n') };
  }
  if (/\breassigned it\b/i.test(words)) {
    return { action: '调整了负责人', number, title, words: '' };
  }
  if (/\blinked to it\b/i.test(words)) {
    return { action: '添加了关联', number, title, words: '' };
  }
  return { action: '更新了任务项', number, title, words: '' };
}

export function botItemMailUpdate(subject: string, body: string, refs?: BotItemMailRef[],
  messageId?: string): BotItemUpdate {
  const changes: ItemChange[] = [];
  let firstQuote = '';
  const lines = body.replace(/\r\n?/g, '\n').split('\n');
  for (let index = 0; index < lines.length; index++) {
    const line = lines[index].trim();
    const change = /^-\s+item\s+(\d+)\s+"(.*)"\s*:\s*(.+)$/i.exec(line);
    if (change) {
      const action = change[3].replace(/\s+\(event e\d+\):?$/i, '');
      changes.push(mailChange(action, change[2], Number(change[1])));
      continue;
    }
    const fence = /^(<{3,})$/.exec(line);
    const inline = /^(<{3,})[ \t]+(.+?)[ \t]+(>{3,})$/.exec(line);
    let quote = inline && inline[1].length === inline[3].length ? inline[2] : '';
    if (fence) {
      const closer = '>'.repeat(fence[1].length);
      let end = index + 1;
      while (end < lines.length && lines[end].trim() !== closer) {
        end++;
      }
      quote = end < lines.length ? lines.slice(index + 1, end).join('\n').trim() : '';
      index = end;
    }
    if (quote) {
      firstQuote = firstQuote || quote;
      const current = changes[changes.length - 1];
      if (current?.action === '回答了' || current?.action === '评论了') {
        current.words = quote;
      }
    }
  }
  const firstRef = Array.isArray(refs) ? refs[0] : undefined;
  if (!changes.length) {
    const item = /\(item\s+(\d+)\s+"(.*)"\)\s*$/i.exec(subject);
    const change = mailChange(item ? subject.slice(0, item.index) : subject, item?.[2] ?? '',
      item ? Number(item[1]) : Number.isSafeInteger(firstRef?.number) ? firstRef?.number : undefined);
    change.words = change.words || firstQuote;
    changes.push(change);
  }
  const eventId = /^msg_item_(e\d+)$/.exec(messageId ?? '')?.[1] ??
    /^e\d+$/.exec(cleanText(firstRef?.eventId))?.[0];
  return summarize(changes, itemMailActor(subject), eventId);
}

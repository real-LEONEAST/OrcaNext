import { BotItemImage, botItemStatusLabel } from './BotRpc';
import { extractBotItemAttachments } from './BotItemAttachments';

import { t } from '../ui/models/Localizer';

export interface BotItemMailRef {
  uid?: string;
  eventId?: string;
  number?: number;
  kind?: string;
}

export interface BotItemNoteAuthor {
  title?: string | null;
}

export interface BotItemNoteQuestion {
  id?: string;
  text?: string;
}

export interface BotItemNoteEntry {
  uid?: string;
  event: string;
  number?: number;
  title?: string;
  status?: string;
  from?: string;
  to?: string;
  note?: string;
  text?: string;
  images?: BotItemImage[];
  question?: BotItemNoteQuestion;
}

export interface BotItemSummary {
  uid?: string;
  ownerBotId?: string;
  itemEventId?: string;
  number?: number;
  title: string;
  status?: string;
  event?: string;
  questionId?: string;
  questionText?: string;
  answered?: boolean;
  action: string;
  detail?: string;
  entries?: BotItemNoteEntry[];
}

// A status carried by a comment describes the item, not what just happened.
export function pendingItemQuestion(item: BotItemSummary): boolean {
  return !item.answered && !!(item.questionId || item.questionText) &&
    (!item.status || item.status === 'needs_you');
}

export function itemUpdateKind(item: BotItemSummary): string {
  if (item.answered) return 'answered';
  if (pendingItemQuestion(item)) return 'needs_you';
  if (item.event === 'linked' || item.event === 'commented' || item.event === 'edited') return item.event;
  return item.status || item.event || '';
}

export interface BotItemUpdate {
  subject: string;
  detail: string;
  itemEventId?: string;
  answered?: boolean;
  items: BotItemSummary[];
}

interface ItemChange extends BotItemNoteEntry {
  eventId?: string;
  action: string;
  title: string;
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

function transition(change: BotItemNoteEntry): string {
  const status = change.to || change.status;
  if (!status) {
    return '';
  }
  const from = change.from;
  return from && from !== status ? botItemStatusLabel(from) + ' → ' + botItemStatusLabel(status) :
    botItemStatusLabel(status);
}

function groupChanges(changes: ItemChange[]): ItemChange[][] {
  const groups = new Map<string, ItemChange[]>();
  changes.forEach((change, index) => {
    const key = change.uid ? 'uid:' + change.uid :
      change.number !== undefined ? 'number:' + change.number.toString() : 'entry:' + index.toString();
    const group = groups.get(key);
    if (group) {
      group.push(change);
    } else {
      groups.set(key, [change]);
    }
  });
  return Array.from(groups.values());
}

function itemSummary(group: ItemChange[], actor: string, ownerBotId?: string, allowQuestion: boolean = false): BotItemSummary {
  const latest = group.slice().reverse();
  const moved = latest.find(change => change.event === 'status');
  const made = group.find(change => change.event === 'made');
  const answer = group.find(change => change.action === '回答了');
  const primary = moved ?? made ?? answer ?? latest[0];
  const status = moved?.status || moved?.to || made?.status || latest.find(change => change.status)?.status;
  const title = latest.find(change => change.title)?.title ?? '';
  const number = latest.find(change => change.number !== undefined)?.number;
  const question = allowQuestion ? latest.find(change => change.event === 'commented' && change.question) : undefined;
  let questionText = question?.question?.text || question?.words;
  // Older notes put the question just before the move or after creation/the last move.
  // A standalone comment, an owner reply or a delivery id is not a question.
  if (allowQuestion && !question && status === 'needs_you' && (moved || made)) {
    const at = group.indexOf(primary);
    const comment = latest.find(change => change.event === 'commented');
    const index = comment ? group.indexOf(comment) : -1;
    if (comment && (index > at || (moved && index === at - 1))) {
      questionText = comment.words || title;
    }
  }
  let action = actor + mailActionText(primary.action);
  if ((question || questionText) && (!status || status === 'needs_you')) {
    action = t('bot_item_chat_question', '需要你决定');
  } else if (answer) {
    action = actor + mailActionText(answer.action);
  } else if (moved && status) {
    action = transition(moved);
  } else if (made) {
    action = t('bot_item_chat_added', '已添加');
  }
  const label = number ? '任务项 #' + number.toString() : '任务项';
  const history = group.map(change =>
    [actor + mailActionText(change.action), change.words].filter(value => value).join('\n')).join('\n\n');
  const detail = (title ? label + ' · ' + title : label) + '\n' + history;
  return { uid: primary.uid, ownerBotId, number, title, status, event: primary.event, action, detail,
    itemEventId: group.find(change => change.eventId)?.eventId,
    questionId: question?.question?.id, questionText, answered: !!answer, entries: group };
}

function summarize(changes: ItemChange[], actor: string, itemEventId?: string, ownerBotId?: string,
  allowQuestion: boolean = false): BotItemUpdate {
  const prefix = actor === '你' ? actor : actor + ' ';
  const items = groupChanges(changes).map(group => itemSummary(group, prefix, ownerBotId, allowQuestion));
  const lead = changes.find(change => change.action === '回答了') ??
    changes.find(change => change.event === 'status' || change.event === 'made') ?? changes[0];
  const isAnswer = lead.action === '回答了';
  const excerpt = isAnswer ? answerPreview(lead.words) : singleLine(lead.words);
  const ask = items.find(item => item.questionId || item.questionText);
  const subject = ask ? [ask.action, ask.questionText].filter(value => value).join(' · ') :
    [prefix + mailActionText(lead.action), excerpt].filter(value => value).join(' · ');
  return { subject: subject.slice(0, 180), detail: items.map(item => item.detail).join('\n\n'),
    itemEventId, answered: isAnswer && !!excerpt,
    items: items.filter(item => !!item.uid || item.number !== undefined || !!item.title) };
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
  noteId?: string, ownerName?: string | null, ownerBotId?: string): BotItemUpdate | undefined {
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
    const uid = cleanText(entry.uid) || undefined;
    if (!uid && number === undefined && !title) {
      continue;
    }
    const change: ItemChange = { event: entry.event, uid, number, title, status: cleanText(entry.status) || undefined,
      from: cleanText(entry.from) || undefined, to: cleanText(entry.to) || undefined, note: cleanText(entry.note) || undefined,
      text: cleanText(entry.text) || undefined, images: Array.isArray(entry.images) ? entry.images : undefined,
      action: '更新了任务项', words: cleanText(entry.text) };
    switch (entry.event) {
      case 'made':
        change.action = '创建了任务项';
        break;
      case 'status':
        change.action = '变更了状态';
        change.words = [transition(change), change.note].filter(value => value).join('\n');
        break;
      case 'commented':
        change.action = '评论了';
        // Preserve raw entries for on-demand media, but keep host paths out of display/cache fields.
        change.words = extractBotItemAttachments(change.text ?? '').cleanText;
        if (cleanText(entry.question?.id) || cleanText(entry.question?.text)) {
          change.question = { id: cleanText(entry.question?.id) || undefined,
            text: extractBotItemAttachments(cleanText(entry.question?.text)).cleanText };
          if (change.question.text && change.question.text !== change.words) {
            change.words = [change.question.text, change.words].filter(value => value).join('\n');
          }
        }
        break;
      case 'linked':
        change.action = '添加了关联';
        break;
    }
    changes.push(change);
  }
  // Only delivered notes have a matching transport message. Never derive a question id here.
  const delivery = /^m(\d+)$/.exec(cleanText(noteId))?.[1];
  return changes.length ? summarize(changes, noteActor(by, ownerName), delivery ? 'e' + delivery : undefined,
    cleanText(ownerBotId) || undefined, by !== 'owner') : undefined;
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
    return { event: 'commented', action: '回答了', number, title, words: '' };
  }
  if (/\bcommented\b/i.test(words)) {
    return { event: 'commented', action: '评论了', number, title, words: '' };
  }
  const moved = /(?:moved it to|reopened it as)\s+(Planned|In progress|Waiting|Needs you|Done|Canceled)\b/i.exec(words);
  const status = moved ? mailStatus(moved[1]) :
    /\bmarked it Done\b/i.test(words) ? 'done' : /\bcanceled it\b/i.test(words) ? 'canceled' : '';
  if (status) {
    const note = /:\s*"(.+)"\s*$/.exec(words)?.[1] ?? '';
    return { event: 'status', action: '变更了状态', number, title, status, to: status, note,
      words: [botItemStatusLabel(status), note].filter(value => value).join('\n') };
  }
  if (/\breassigned it\b/i.test(words)) {
    return { event: 'reassigned', action: '调整了负责人', number, title, words: '' };
  }
  if (/\blinked to it\b/i.test(words)) {
    return { event: 'linked', action: '添加了关联', number, title, words: '' };
  }
  return { event: 'edited', action: '更新了任务项', number, title, words: '' };
}

function attachReference(change: ItemChange, ref: BotItemMailRef): void {
  change.uid = cleanText(ref.uid) || undefined;
  change.eventId = change.eventId ?? /^e\d+$/.exec(cleanText(ref.eventId))?.[0];
  if (change.action === '更新了任务项') {
    switch (ref.kind) {
      case 'made': change.event = 'made'; change.action = '创建了任务项'; break;
      case 'status': change.event = 'status'; change.action = '变更了状态'; break;
      case 'commented': change.event = 'commented'; change.action = '评论了'; break;
      case 'linked': change.event = 'linked'; change.action = '添加了关联'; break;
    }
  }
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
      const suffix = /\s+\(event (e\d+)\):?$/i.exec(change[3]);
      const parsed = mailChange(suffix ? change[3].slice(0, suffix.index) : change[3], change[2], Number(change[1]));
      parsed.eventId = suffix?.[1];
      changes.push(parsed);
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
        current.text = quote;
        current.words = extractBotItemAttachments(quote).cleanText;
      }
    }
  }
  const references = Array.isArray(refs) ? refs.filter(ref => !!ref) : [];
  const firstRef = references[0];
  if (!changes.length) {
    const item = /\(item\s+(\d+)\s+"(.*)"\)\s*$/i.exec(subject);
    const change = mailChange(item ? subject.slice(0, item.index) : subject, item?.[2] ?? '',
      item ? Number(item[1]) : Number.isSafeInteger(firstRef?.number) ? firstRef?.number : undefined);
    if (!change.words && firstQuote) {
      change.text = firstQuote;
      change.words = extractBotItemAttachments(firstQuote).cleanText;
    }
    changes.push(change);
  }
  for (const change of changes) {
    const ref = (change.eventId ? references.find(ref => ref.eventId === change.eventId) : undefined) ??
      references.find(ref => ref.number === change.number && ref.kind === change.event) ??
      references.find(ref => ref.number === change.number);
    if (ref) {
      attachReference(change, ref);
    }
  }
  // Some envelopes only have a subject and botItems, without per-item body lines.
  for (const ref of references) {
    const uid = cleanText(ref.uid);
    const number = Number.isSafeInteger(ref.number) ? ref.number : undefined;
    if ((!uid && number === undefined) || changes.some(change =>
      uid && change.uid ? uid === change.uid : number !== undefined && number === change.number)) {
      continue;
    }
    const change = mailChange('', '', number);
    attachReference(change, ref);
    changes.push(change);
  }
  const eventId = /^msg_item_(e\d+)$/.exec(messageId ?? '')?.[1] ??
    /^e\d+$/.exec(cleanText(firstRef?.eventId))?.[0];
  return summarize(changes, itemMailActor(subject), eventId);
}

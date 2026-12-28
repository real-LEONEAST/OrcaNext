import {
  BotAttachmentFile, BotComment, botAttachmentImages, extractBotItemAttachments, uniqueBotFiles
} from '../../rpc/BotItemAttachments';
import { BotItemSummary } from '../../rpc/BotItemMail';
import { BotItemDecision, BotItemEvent, BotItemImage, BotItemPage, botItemStatusLabel } from '../../rpc/BotRpc';
import { BotDecisionSet, fromAsk, summaryContext } from './BotItemDecisions';
import { t } from './Localizer';

export interface ItemActivityRow {
  event: BotItemEvent;
  kind: 'made' | 'current' | 'history' | 'comment' | 'system';
  body: string;
  files: BotAttachmentFile[];
  images: BotItemImage[];
  decisions: BotItemDecision[];
}

export interface ItemActivity {
  rows: ItemActivityRow[];
  // Index of the first rendered row. Keep the full projection for files and history.
  earlier: number;
  files: BotAttachmentFile[];
  questionImages: BotItemImage[];
}

export const ACTIVITY_BATCH = 25;

// Keep the first visible event in the window across overlapping RPC pages and live appends.
// Only slide an unexpanded tail while the reader is following the latest messages.
function activityStart(rows: ItemActivityRow[], previous?: ItemActivity, older: boolean = false,
  following: boolean = true): number {
  const tail = Math.max(0, rows.length - ACTIVITY_BATCH);
  if (!previous || !previous.rows.length) return tail;
  if (!older && following && previous.rows.length - previous.earlier <= ACTIVITY_BATCH) return tail;
  const first = previous.rows[previous.earlier].event.id;
  const index = rows.findIndex(row => row.event.id === first);
  return index < 0 ? tail : Math.max(0, index - (older ? ACTIVITY_BATCH : 0));
}

export function itemStatusText(status: string): string {
  switch (status) {
    case 'planned': return t('bot_turn_planned', botItemStatusLabel(status));
    case 'working': return t('bot_turn_working', botItemStatusLabel(status));
    case 'waiting': return t('bot_turn_waiting', botItemStatusLabel(status));
    case 'needs_you': return t('bot_items_group_needs_you', botItemStatusLabel(status));
    case 'done': return t('session_state_done', botItemStatusLabel(status));
    case 'canceled': return t('bot_turn_canceled', botItemStatusLabel(status));
    default: return botItemStatusLabel(status);
  }
}

export function activityFileKey(hostId: string, file: BotAttachmentFile): string {
  return JSON.stringify([hostId, file.path]);
}

function pairedStatus(event: BotItemEvent, previous: BotItemEvent | undefined, questions: Set<string>): boolean {
  if (event.kind !== 'status' || event.data.note || event.data.reason || event.data.text ||
    previous?.kind !== 'commented' || !Number.isFinite(event.at) || previous.at !== event.at ||
    previous.actor.kind !== event.actor.kind || previous.actor.name !== event.actor.name) return false;
  if (event.data.cause === 'answer') {
    return previous.actor.kind === 'owner' && !previous.data.plain && !!previous.data.answers &&
      questions.has(previous.data.answers);
  }
  return event.data.to === 'needs_you' && questions.has(previous.id);
}

// Projection is strictly local to one host and page. No mutation, filtering or
// folding of the event history used for pagination, receipts and decision replay.
export function projectItemActivity(page: BotItemPage, ask?: BotDecisionSet, closed: boolean = false,
  loaded?: ItemActivity, older: boolean = false, following: boolean = true): ItemActivity {
  const item = page.item;
  const target = closed || item.status === 'done' || item.status === 'canceled' ? '' :
    item.waitingAsk || item.question?.eventId || '';
  const current = ask?.uid === item.uid && ask.eventId === target ? ask : undefined;
  const pictures = target && item.question?.eventId === target ? botAttachmentImages(item.question.images) : [];
  if (current?.images) pictures.push(...botAttachmentImages(current.images.slice()));
  const questions = new Set<string>();
  const rows: ItemActivityRow[] = [];
  const sources: BotComment[] = [];
  let previous: BotItemEvent | undefined;
  let lastStatus: BotItemEvent | undefined;
  for (const event of page.events) {
    if (event.kind === 'status') lastStatus = event;
  }
  for (const event of page.events) {
    const paired = pairedStatus(event, previous, questions);
    previous = event;
    const data = event.data;
    if (paired || (event === lastStatus && item.status === 'waiting' && data.to === 'waiting' &&
      !!item.wait?.text && item.wait.text === data.note && (item.wait.at === undefined || item.wait.at === event.at) &&
      !data.reason && !data.text)) continue;
    if (event.kind !== 'commented') {
      const made = event.kind === 'made';
      rows.push({ event, kind: made ? 'made' : 'system', body: made ? '' : data.note || data.reason || data.text || '',
        files: [], images: [], decisions: [] });
      continue;
    }
    const text = typeof data.text === 'string' ? data.text : '';
    const comment = extractBotItemAttachments(text);
    const decisions = event.actor.kind !== 'owner' && data.ask ? fromAsk(data.ask) : [];
    const context = extractBotItemAttachments(typeof data.ask?.context === 'string' ? data.ask.context :
      decisions.length ? summaryContext(text, '', decisions) : '');
    const isTarget = !!target && event.id === target && event.actor.kind !== 'owner';
    if (isTarget) pictures.push(...botAttachmentImages(data.images));
    if (decisions.length || (isTarget && current)) questions.add(event.id);
    const files = uniqueBotFiles([comment, context].concat(decisions.map(decision =>
      extractBotItemAttachments(decision.question))));
    sources.push({ cleanText: '', files });
    // The decision card walks open slots only. Keep previously answered
    // prompts in the read-only history, without reprinting the current ask.
    const history = !isTarget ? decisions : current ?
      decisions.filter((decision, index) => !current.open.includes(index)) : [];
    rows.push({ event, kind: history.length ? 'history' : isTarget ? 'current' : 'comment',
      body: isTarget ? '' : decisions.length ? context.cleanText : comment.cleanText, files,
      images: isTarget ? [] : botAttachmentImages(data.images), decisions: history });
  }
  if (item.question && typeof item.question.text === 'string') sources.push(extractBotItemAttachments(item.question.text));
  if (current?.files) sources.push({ cleanText: '', files: current.files.slice() });
  return { rows, earlier: activityStart(rows, loaded, older, following),
    files: uniqueBotFiles(sources), questionImages: botAttachmentImages(pictures) };
}

// A live question has one owner. Never substring-replace a generated mail
// transcript: an unrelated comment may quote the prompt word for word.
export function chatItemBody(summary: BotItemSummary, fallback: string): string {
  if (!summary.questionId && !summary.questionText) return summary.detail || fallback;
  const parts: string[] = [];
  for (const entry of summary.entries ?? []) {
    if (entry.event === 'commented') {
      const text = extractBotItemAttachments(entry.text ?? '').cleanText;
      if (entry.uid === summary.uid && (summary.questionId ? entry.question?.id === summary.questionId :
        !entry.question?.id && (entry.question?.text === summary.questionText || text === summary.questionText))) continue;
      if (text || entry.question?.text) parts.push(text || entry.question?.text || '');
    } else if (entry.note) {
      parts.push(entry.note);
    }
  }
  return parts.join('\n\n');
}

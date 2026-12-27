import { AgentMail, mailItems, silentBotReply } from '../../rpc/AgentMail';
import { BotItemNoteEntry, BotItemSummary, itemUpdateKind } from '../../rpc/BotItemMail';
import type { ChatItem, ChatItemBody } from '../../rpc/RuntimeRpc';
import type { ChatSection } from './ChatMarkdown';
import type { MailProjection, TranscriptItem } from './ChatTranscript';

export interface BotTurnItem {
  uid: string;
  number?: number;
  ownerBotId?: string;
  itemEventId?: string;
  title: string;
  status: string;
  added: boolean;
  event?: string;
  history?: string[];
}

export interface BotTurnEffect {
  kind: 'added' | 'done' | 'updated';
  items: BotTurnItem[];
}

export interface TurnEffectProjection {
  byReply: Map<string, BotTurnEffect[]>;
  collapsed: Map<string, Set<string>>;
}

// These fields can be present on the wire even when the mail preview omits them.
interface JournalBody extends ChatItemBody {
  run?: Object;
  automationRun?: Object;
  questionId?: string;
}

interface NoteContent {
  text?: string;
  note?: string;
  images?: Object[];
  questionId?: string;
}

interface PendingNote {
  id: string;
  scope: string;
  adjacent?: string;
  includeOrdinary: boolean;
  body: JournalBody;
  mail: AgentMail;
}

interface EffectGroup {
  reply: string;
  items: Map<string, BotTurnItem>;
}

// A new item can already carry a status (usually planned). Report the event first.
export function compactItemKind(item: BotItemSummary): string {
  return item.event === 'made' && !item.answered ? 'added' : itemUpdateKind(item);
}

export function canRouteBotItem(enabled: boolean, botChat: boolean, ownerBotId?: string): boolean {
  return enabled && (botChat || !!ownerBotId?.trim());
}

export function replyContent(section: ChatSection): boolean {
  return (section.kind === 'markdown' && !!section.detail.trim()) ||
    (section.kind === 'attachment' && section.image === true);
}

function specialImage(value?: string): boolean {
  return value === 'generated-image' || value === 'image-operation';
}

function eligibleReply(body: ChatItemBody): boolean {
  return body.kind === 'message' && body.state !== 'running' && !body.resolution && !specialImage(body.presentation) &&
    !(Array.isArray(body.blocks) && body.blocks.some(block =>
      specialImage(block?.presentation) || specialImage(block?.type)));
}

function hasAttachment(content: NoteContent): boolean {
  return !!content.images?.length || /agent-session-attachments[\\/]/i.test(content.text ?? '') ||
    /agent-session-attachments[\\/]/i.test(content.note ?? '');
}

function statusChange(entry: BotItemNoteEntry): boolean {
  return (entry.event === 'made' || entry.event === 'status') && !hasAttachment(entry as NoteContent);
}

function ordinaryUpdate(entry: BotItemNoteEntry): boolean {
  return (entry.event === 'linked' || entry.event === 'commented' || entry.event === 'edited') &&
    !entry.question && !hasAttachment(entry as NoteContent);
}

function eligibleNote(body: JournalBody): boolean {
  return body.kind === 'bot-item-note' && body.by === 'bot' && !body.run && !body.automationRun &&
    !body.question && !body.questionId && !hasAttachment(body as NoteContent) && Array.isArray(body.entries) &&
    body.entries.some(entry => entry && (statusChange(entry) || ordinaryUpdate(entry)));
}

// Keep the localized, sanitized text available in the disclosure or the reply's changes sheet.
function historyLine(summary: BotItemSummary): string {
  const detail = summary.detail ?? '';
  return detail.slice(detail.indexOf('\n') + 1).trim() || summary.action;
}

// While a reply is still streaming there is no footer. Combine only fresh, fully identified
// notes in this turn, without modifying the journal entries or cached mail.
function mergeInline(first: BotItemSummary, next: BotItemSummary): void {
  const history = historyLine(next);
  if (!historyLine(first).split('\n\n').includes(history)) {
    first.detail = (first.detail || first.action) + '\n\n' + history;
  }
  if (!first.action.split(' · ').includes(next.action)) {
    first.action += ' · ' + next.action;
  }
  first.title = next.title || first.title;
  first.status = next.status ?? first.status;
  first.event = next.event ?? first.event;
}

function collectNote(note: PendingNote, items: Map<string, BotTurnItem> | undefined,
  collapsed: Map<string, Set<string>>, inline: Map<string, BotItemSummary>): void {
  const entries = new Map<string, BotItemNoteEntry[]>();
  for (const entry of note.body.entries ?? []) {
    const uid = typeof entry?.uid === 'string' ? entry.uid.trim() : '';
    if (uid) {
      const group = entries.get(uid) ?? [];
      group.push(entry);
      entries.set(uid, group);
    }
  }
  const consumed = new Set<string>();
  mailItems(note.mail).forEach((summary, index) => {
    const uid = summary.uid;
    if (!uid || summary.questionId || summary.questionText || summary.answered) {
      return;
    }
    const group = entries.get(uid);
    if (!group || group.some(entry => entry.question || (entry as NoteContent).questionId)) {
      return;
    }
    const updates = group.filter(statusChange);
    const extras = note.includeOrdinary ? group.filter(ordinaryUpdate) : [];
    const complete = updates.length + extras.length === group.length;
    if (!items) {
      if (complete && note.includeOrdinary) {
        const key = JSON.stringify([note.scope, summary.ownerBotId ?? '', uid]);
        const first = inline.get(key);
        if (first) {
          mergeInline(first, summary);
          consumed.add(uid);
        } else {
          inline.set(key, summary);
        }
      }
      return;
    }
    if (!updates.length && (!extras.length || !complete)) {
      return;
    }
    const prior = items.get(uid);
    const latest = updates[updates.length - 1];
    const item: BotTurnItem = {
      uid, ownerBotId: summary.ownerBotId, number: summary.number ?? prior?.number,
      itemEventId: summary.itemEventId ?? (index === 0 ? note.mail.itemEventId : undefined) ?? prior?.itemEventId,
      title: summary.title || prior?.title || '', status: latest?.status || latest?.to || prior?.status || '',
      added: !!prior?.added || updates.some(entry => entry.event === 'made')
    };
    if (prior?.history) item.history = prior.history;
    if (complete && extras.length) {
      const history = historyLine(summary);
      const lines = item.history ?? [];
      if (!lines.includes(history)) lines.push(history);
      item.history = lines;
      if (!latest && !item.status && !item.added) item.event = summary.event;
    }
    items.set(uid, item);
    // A sibling carrying media keeps its original link and full entries.
    if (complete) consumed.add(uid);
  });
  if (consumed.size) {
    collapsed.set(note.id, consumed);
  }
}

export function projectBotTurnEffects(rows: TranscriptItem[], projection: MailProjection,
  working: boolean, liveTurn: string): TurnEffectProjection {
  const byReply = new Map<string, BotTurnEffect[]>();
  const collapsed = new Map<string, Set<string>>();
  if (!rows.some(row => row.item.body.kind === 'bot-item-note' && row.item.body.by === 'bot')) {
    return { byReply, collapsed };
  }
  const replies = new Map<string, ChatItem>();
  const pending: PendingNote[] = [];
  const running = new Set<string>();
  let segment = 0;
  let threadRun = 0;
  let tail = '';
  let adjacent = '';
  let adjacentScope = '';
  for (const row of rows) {
    const item = row.item;
    const id = item.itemId;
    const body = item.body as JournalBody;
    const turn = item.turnScope?.turnItemId ?? '';
    const notice = projection.mail.get(id);
    if ((body.kind === 'turn' ? body.state : body.turnLifecycle?.state) === 'running') {
      running.add(id);
    }
    if (projection.hidden.has(id)) {
      continue;
    }
    if (body.kind === 'message' && body.role === 'user' && !notice && !body.from && !body.automationRun &&
      body.origin !== 'automation-run' && body.origin !== 'card-answer' && body.origin !== 'bot-created' &&
      row.sections.some(section => section.kind !== 'tool' && section.kind !== 'reasoning' && !section.toolDiff)) {
      segment++;
      tail = '';
    }
    const scope = JSON.stringify([segment, turn]);
    // With no turn key, keep ordinary updates inline. Only a contiguous run of Bot
    // notices (possibly interrupted by tools or worker receipts) can share a disclosure.
    const activity = row.sections.length > 0 && row.sections.every(section =>
      section.kind === 'tool' || section.kind === 'reasoning' || section.toolDiff);
    const candidate = !item.previewMail && !projection.folded.has(id) && eligibleNote(body);
    if (!turn && candidate && notice && body.entries?.every(entry => entry && ordinaryUpdate(entry))) {
      pending.push({ id, body, mail: notice, scope: 'thread:' + threadRun.toString(), includeOrdinary: true });
      adjacent = '';
      continue;
    }
    if (body.kind === 'turn' || body.turnLifecycle || body.kind === 'bot-item-note' ||
      (!notice && !activity) || notice?.icon === 'items') {
      threadRun++;
    }
    // Keyed changes may precede or follow the reply. Legacy status notes without a key
    // can only attach to a reply they immediately follow.
    if (notice && candidate) {
      if (turn || adjacent) {
        pending.push({ id, body, mail: notice, includeOrdinary: !!turn, scope: turn ? scope : adjacentScope,
          adjacent: turn ? undefined : adjacent });
      }
      if (!turn || scope === adjacentScope) {
        continue;
      }
    }
    adjacent = '';
    if (body.kind === 'bot-item-note' || (!notice && !row.sections.length)) {
      continue;
    }
    // A tool result or a worker notification does not supersede the last actual reply.
    if (turn && (notice || activity)) {
      continue;
    }
    const response = !notice && body.role === 'assistant' && row.sections.some(replyContent);
    if (turn || response) {
      replies.delete(scope);
    }
    if (response && !silentBotReply(body)) {
      tail = id;
      if (eligibleReply(body)) {
        replies.set(scope, item);
        adjacent = id;
        adjacentScope = scope;
      }
    }
  }
  const groups = new Map<string, EffectGroup>();
  const inline = new Map<string, BotItemSummary>();
  for (const note of pending) {
    const target = replies.get(note.scope);
    const reply = target?.itemId;
    const turn = target?.turnScope?.turnItemId;
    if (!reply || (note.adjacent && note.adjacent !== reply) || (working && reply === tail) ||
      (turn && (running.has(turn) || turn === liveTurn))) {
      collectNote(note, undefined, collapsed, inline);
      continue;
    }
    const key = JSON.stringify([note.scope, note.body.owner?.botId ?? '']);
    let group = groups.get(key);
    if (!group) {
      group = { reply, items: new Map<string, BotTurnItem>() };
      groups.set(key, group);
    }
    collectNote(note, group.items, collapsed, inline);
  }
  groups.forEach(group => {
    const items = Array.from(group.items.values());
    if (items.length) {
      const effects = byReply.get(group.reply) ?? [];
      effects.push({ kind: items.every(item => item.added) ? 'added' :
        items.every(item => item.status === 'done') ? 'done' : 'updated', items });
      byReply.set(group.reply, effects);
    }
  });
  return { byReply, collapsed };
}

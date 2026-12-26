import { AgentMail, mailItems, silentBotReply } from '../../rpc/AgentMail';
import type { BotItemNoteEntry } from '../../rpc/BotItemMail';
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
  body: JournalBody;
  mail: AgentMail;
}

interface EffectGroup {
  reply: string;
  items: Map<string, BotTurnItem>;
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

function eligibleNote(body: JournalBody): boolean {
  return body.kind === 'bot-item-note' && body.by === 'bot' && !body.run && !body.question && !body.questionId &&
    !hasAttachment(body as NoteContent) && Array.isArray(body.entries) &&
    body.entries.some(entry => entry && statusChange(entry));
}

function collectNote(note: PendingNote, items: Map<string, BotTurnItem>, collapsed: Map<string, Set<string>>): void {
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
    if (!updates.length) {
      return;
    }
    const prior = items.get(uid);
    const latest = updates[updates.length - 1];
    items.set(uid, {
      uid, ownerBotId: summary.ownerBotId, number: summary.number ?? prior?.number,
      itemEventId: summary.itemEventId ?? (index === 0 ? note.mail.itemEventId : undefined),
      title: summary.title || prior?.title || '', status: latest.status || latest.to || prior?.status || '',
      added: !!prior?.added || updates.some(entry => entry.event === 'made')
    });
    // A sibling comment (especially one carrying files) must retain its original card and entries.
    if (updates.length === group.length) {
      consumed.add(uid);
    }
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
    // Keyed changes may precede or follow the reply. Without a key only a contiguous
    // chain following that exact reply can be placed, even if another reply arrives later.
    if (notice && !projection.folded.has(id) && eligibleNote(body)) {
      if (turn || adjacent) {
        pending.push({ id, body, mail: notice, scope: turn ? scope : adjacentScope, adjacent: turn ? undefined : adjacent });
      }
      if (!turn || scope === adjacentScope) {
        continue;
      }
    }
    adjacent = '';
    if (body.kind === 'bot-item-note' || (!notice && !row.sections.length)) {
      continue;
    }
    // A later substantive row owns the end of a keyed turn, even if it cannot carry actions.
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
  for (const note of pending) {
    const target = replies.get(note.scope);
    const reply = target?.itemId;
    if (!reply || (note.adjacent && note.adjacent !== reply) || (working && reply === tail)) {
      continue;
    }
    const turn = target?.turnScope?.turnItemId;
    if (turn && (running.has(turn) || turn === liveTurn)) {
      continue;
    }
    const key = JSON.stringify([note.scope, note.body.owner?.botId ?? '']);
    let group = groups.get(key);
    if (!group) {
      group = { reply, items: new Map<string, BotTurnItem>() };
      groups.set(key, group);
    }
    collectNote(note, group.items, collapsed);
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

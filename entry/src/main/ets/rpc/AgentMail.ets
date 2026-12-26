import type { ChatItem, ChatItemBody } from './RuntimeRpc';
import { HarnessKind, resolveHarnessKind } from './AgentHarness';
import { BotItemMailRef, BotItemSummary, botItemMailUpdate, botItemNoteUpdate } from './BotItemMail';

export interface AgentMailSender {
  botId?: string;
  name?: string | null;
  party?: MailParty;
  agent?: string;
  harness?: string;
  model?: string;
}

interface MailParty {
  address?: string;
}

interface MailRanges {
  subject?: number[];
  body?: number[];
  payload?: number[];
}

interface MailNoticeItem {
  from?: string;
  messageId?: string;
  content?: MailRanges;
}

interface MailOrchestration {
  message?: string;
  messages?: MailNoticeItem[];
}

export interface AgentMessageSource {
  kind: string;
  senders?: AgentMailSender[];
  orchestration?: MailOrchestration | null;
  agent?: string;
  harness?: string;
  model?: string;
}

interface BotRequestSender {
  name?: string;
  botName?: string;
  displayName?: string;
  agent?: string;
  harness?: string;
  model?: string;
}

interface BotRequest {
  from?: string | BotRequestSender;
}

interface MailPayload {
  botRequest?: BotRequest;
  botItems?: BotItemMailRef[];
}

export type AgentMailIcon = HarnessKind | 'items';

export interface AgentMail {
  sender: string;
  subject: string;
  detail: string;
  time?: number;
  icon?: AgentMailIcon;
  itemEventId?: string;
  answered?: boolean;
  items?: BotItemSummary[];
  // Single-item previews written by older releases.
  item?: BotItemSummary;
}

export function mailItems(mail?: AgentMail): BotItemSummary[] {
  if (mail && Array.isArray(mail.items)) {
    return mail.items;
  }
  return mail?.item ? [mail.item] : [];
}

export function chatMessageText(body: ChatItemBody): string {
  if (Array.isArray(body.blocks)) {
    return body.blocks.filter(block => block?.type === 'text' && typeof block.text === 'string')
      .map(block => block.text).join('\n');
  }
  return typeof body.text === 'string' ? body.text : '';
}

function readableSender(value?: string | null): string {
  if (typeof value !== 'string') {
    return '';
  }
  const label = value.replace(/[\r\n\t]+/g, ' ').trim();
  if (!label || /(?:orca_session_id|dispatch|bot(?:-chat)?):/i.test(label) ||
    /\b[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}\b/i.test(label) || /^[\da-f]{24,}$/i.test(label)) {
    return '';
  }
  return label.slice(0, 80);
}

function readPayload(text: string, range?: number[]): MailPayload | undefined {
  const payload = textFromRange(text, range) || /^\[Payload:[ \t]*(\{[^\r\n]*\})\][ \t]*$/mi.exec(text)?.[1];
  if (!payload) {
    return undefined;
  }
  try {
    return JSON.parse(payload) as MailPayload;
  } catch {
    return undefined;
  }
}

function textFromRange(text: string, range?: number[]): string {
  if (Array.isArray(range) && range.length === 2 && Number.isSafeInteger(range[0]) &&
    Number.isSafeInteger(range[1]) && range[0] >= 0 && range[1] > range[0] && range[1] <= text.length) {
    return text.slice(range[0], range[1]).trim();
  }
  return '';
}

function isItemsSender(value?: string | null): boolean {
  return typeof value === 'string' && value.trim().toLowerCase() === 'orca:items';
}

export function mailHarness(value?: string, model?: string): AgentMailIcon | undefined {
  const name = typeof value === 'string' ? value.trim().toLowerCase() : '';
  if (name === 'items' || name === 'orca:items') {
    return 'items';
  }
  const kind = resolveHarnessKind(name, model);
  return !name && kind === 'generic' ? undefined : kind;
}

// Prefer explicit IDs to model providers. A custom sender can still supply
// a recognized harness in a later field.
function preferredMailIcon(model: string | undefined, ...names: (string | undefined)[]): AgentMailIcon | undefined {
  let fallback: string | undefined = undefined;
  for (const name of names) {
    if (typeof name === 'string' && name.trim()) {
      if (mailHarness(name) !== 'generic') {
        return mailHarness(name, model);
      }
      fallback = fallback ?? name;
    }
  }
  return mailHarness(fallback, model);
}

export function agentMail(item: ChatItem): AgentMail | undefined {
  const preview = item.previewMail;
  if (preview && typeof preview.sender === 'string' && typeof preview.subject === 'string' &&
    typeof preview.detail === 'string') {
    return preview;
  }
  const body = item.body;
  const observedAt = item.observedAt;
  const time = typeof observedAt === 'number' && Number.isFinite(observedAt) && observedAt > 0 ? observedAt : undefined;
  if (body.kind === 'bot-item-note') {
    const update = botItemNoteUpdate(body.entries, body.by, body.noteId, body.owner?.name, body.owner?.botId);
    return update ? { sender: '任务项', subject: update.subject, detail: update.detail, time, icon: 'items',
      itemEventId: update.itemEventId, answered: update.answered, items: update.items } : undefined;
  }
  if (body.kind === 'agent-start' || body.kind === 'agent-handoff') {
    const worker = body.kind === 'agent-start' ? body.worker : typeof body.agent === 'object' ? body.agent : undefined;
    if (!worker) {
      return undefined;
    }
    const subject = body.kind === 'agent-start' ? '已启动协作' : '已交接协作';
    return { sender: readableSender(worker.name) || '协作代理', subject,
      detail: typeof body.task === 'string' && body.task.trim() ? body.task.trim() : subject, time,
      icon: preferredMailIcon(worker.model ?? body.model, worker.agent, worker.harness, body.harness) };
  }
  if (body.kind !== 'message' || body.role !== 'user') {
    return undefined;
  }
  const text = chatMessageText(body);
  const envelope = /^[ \t]*[─━]{4,}[ \t]*From:[ \t]*([^\r\n]{1,320}?)[ \t]*[─━]{4,}[ \t]*\r?\n[ \t]*Subject:[ \t]*([^\r\n]+)/i
    .exec(text.trimStart());
  const header = envelope?.[1] ?? '';
  const source = body.from?.kind === 'agent' ? body.from : undefined;
  const notice = Array.isArray(source?.orchestration?.messages) ? source?.orchestration?.messages?.[0] : undefined;
  const payload = source || (envelope && body.typedBy === undefined) ? readPayload(text, notice?.content?.payload) :
    undefined;
  const request = payload?.botRequest?.from;
  const botSender = typeof request === 'string' ? readableSender(request) :
    readableSender(request?.name) || readableSender(request?.botName) || readableSender(request?.displayName);
  const displayHeader = header.replace(/\s*\([^()]*\)\s*$/g, '').split(/\s+\(/)[0];
  const refs = payload?.botItems ?? body.botItems;
  const legacy = envelope && body.typedBy === undefined && (botSender || isItemsSender(displayHeader) ||
    Array.isArray(refs) || /^\[Agent mail\b/mi.test(text) ||
    /(?:orca_session_id|dispatch):[\w-]+.*\((?:status|question|answer|reply|handoff|worker_done|escalation|decision)\)\s*$/i
      .test(header));
  const title = typeof body.title === 'string' ? body.title.trim() : '';
  if ((!source && !legacy) || (!text.trim() && !title && !Array.isArray(refs))) {
    return undefined;
  }
  const candidates = source?.senders;
  const senders = Array.isArray(candidates) ? candidates : [];
  const matched = senders.find(sender => notice?.from && sender?.party?.address === notice.from);
  const named = readableSender(matched?.name) ||
    senders.map(sender => readableSender(sender?.name)).find(name => name) || '';
  const subject = textFromRange(text, notice?.content?.subject) || envelope?.[2] || title ||
    text.trim().split(/\r?\n/)[0] || '协作消息';
  const sender = matched ?? senders[0];
  if (isItemsSender(notice?.from) || isItemsSender(sender?.party?.address) || isItemsSender(displayHeader) ||
    isItemsSender(named) || Array.isArray(refs)) {
    const update = botItemMailUpdate(subject, textFromRange(text, notice?.content?.body) || text, refs, notice?.messageId);
    return { sender: '任务项', subject: update.subject, detail: update.detail, time, icon: 'items',
      itemEventId: update.itemEventId, answered: update.answered, items: update.items };
  }
  const fallbackAgent = typeof body.agent === 'string' ? body.agent : undefined;
  const bot = typeof request === 'object' && request !== null ? request : undefined;
  const icon = preferredMailIcon(sender?.model ?? source?.model ?? body.model ?? bot?.model,
    sender?.agent, sender?.harness, fallbackAgent, source?.agent, body.harness, source?.harness, bot?.agent, bot?.harness);
  const result: AgentMail = { sender: botSender || named || readableSender(displayHeader) || '协作代理',
    subject: subject.replace(/[\r\n\t]+/g, ' ').trim().slice(0, 180), detail: text, time };
  if (icon) {
    result.icon = icon;
  }
  return result;
}

export function silentBotReply(body: ChatItemBody): boolean {
  return body.kind === 'message' && body.role === 'assistant' &&
    /^[`*_]*NO_REPLY[`*_.!]*$/.test(chatMessageText(body).trim());
}

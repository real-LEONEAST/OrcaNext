import type { ChatItem, ChatItemBody } from './RuntimeRpc';
import { HarnessKind, resolveHarnessKind } from './AgentHarness';
import { BotItemMailRef, BotItemSummary, botItemMailUpdate, botItemNoteUpdate } from './BotItemMail';
import { t } from '../ui/models/Localizer';

export interface AgentMailSender {
  botId?: string;
  bot?: boolean;
  relation?: string;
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
  senderIndex?: number;
  type?: string;
  kind?: string;
  outcome?: string;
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
  category?: string;
  subject: string;
  detail: string;
  title?: string;
  summary?: string;
  action?: string;
  byBot?: boolean;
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
      .map(block => block.text).join('\n') || (typeof body.text === 'string' ? body.text : '');
  }
  return typeof body.text === 'string' ? body.text : '';
}

// Only persist these display categories. Never copy addresses, device IDs or connector claims.
export function inputSource(item: ChatItem): string {
  const body = item.body;
  if (body.kind !== 'message' || body.role !== 'user') return '';
  if (body.origin === 'automation-run' || body.automationRun !== undefined) return 'automation';
  if (body.from != null || item.previewMail || body.botItems || body.typedBy?.by === 'agent') return 'agent';
  if (body.origin === 'connector' || body.asker != null || body.connectorDelivery != null) return 'connector';
  if (body.command !== undefined) return 'command';
  if (body.sentAs !== undefined || body.tookOver != null || body.typedBy?.own === false ||
    (body.typedBy?.by && !['host', 'device'].includes(body.typedBy.by))) return 'delegated';
  return item.previewSource && ['automation', 'agent', 'connector', 'command', 'delegated'].includes(item.previewSource) ?
    item.previewSource : '';
}

function noticeSender(senders: AgentMailSender[], notice?: MailNoticeItem): AgentMailSender | undefined {
  const index = notice?.senderIndex;
  const address = notice?.from;
  if (index !== undefined) {
    if (!Number.isSafeInteger(index) || index < 0) return undefined;
    const sender = senders[index];
    return !address || sender?.party?.address === address ? sender : undefined;
  }
  if (!address) return senders.length === 1 ? senders[0] : undefined;
  const matches = senders.filter(sender => sender?.party?.address === address);
  return matches.length === 1 ? matches[0] : undefined;
}

export function mailCategory(item: ChatItem): string | undefined {
  const saved = item.previewMail?.category;
  if (saved && ['task', 'worker', 'coordinator', 'collaboration'].includes(saved)) return saved;
  const source = item.body.from;
  if (source?.kind !== 'agent') return undefined;
  if (source.orchestration?.message === 'task') return 'task';
  if (source.orchestration?.message !== 'mail-notice') return 'collaboration';
  const senders = Array.isArray(source.senders) ? source.senders : [];
  const messages = source.orchestration.messages;
  const notices: MailNoticeItem[] = Array.isArray(messages) ? messages : [];
  const relation = noticeSender(senders, notices[0])?.relation;
  return (relation === 'coordinator' || relation === 'worker') &&
    notices.every(notice => noticeSender(senders, notice)?.relation === relation) ? relation : 'collaboration';
}

function categoryTitle(category: string): string {
  switch (category) {
    case 'task': return t('chat_dispatch_task', '协调者 · 派发任务');
    case 'coordinator': return t('chat_coordinator_message', '协调者消息');
    case 'worker': return t('chat_worker_report', 'Worker 汇报');
    default: return t('chat_collaboration_message', '协作消息');
  }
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

const MAIL_ENVELOPE = /^[ \t]*[─━]{4,}[ \t]*From:[ \t]*([^\r\n]{1,320}?)[ \t]*[─━]{4,}[ \t]*\r?\n[ \t]*Subject:[ \t]*([^\r\n]+)/i;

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
    return update ? { sender: '任务项', subject: update.subject, detail: update.detail, time, icon: 'items', byBot: body.by === 'bot',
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
  const envelope = MAIL_ENVELOPE.exec(text.trimStart());
  const header = envelope?.[1] ?? '';
  const source = body.from?.kind === 'agent' ? body.from : undefined;
  const notice = Array.isArray(source?.orchestration?.messages) ? source?.orchestration?.messages?.[0] : undefined;
  const task = source?.orchestration?.message === 'task';
  const payload = !task && (source || (envelope && body.typedBy === undefined)) ? readPayload(text, notice?.content?.payload) :
    undefined;
  const request = payload?.botRequest?.from;
  const botSender = typeof request === 'string' ? readableSender(request) :
    readableSender(request?.name) || readableSender(request?.botName) || readableSender(request?.displayName);
  const displayHeader = header.replace(/\s*\([^()]*\)\s*$/g, '').split(/\s+\(/)[0];
  const refs = payload?.botItems ?? body.botItems;
  const legacy = envelope && body.typedBy === undefined && (!inputSource(item) || Array.isArray(body.botItems)) &&
    (botSender || isItemsSender(displayHeader) ||
    Array.isArray(refs) || /^\[Agent mail\b/mi.test(text) ||
    /(?:orca_session_id|dispatch):[\w-]+.*\((?:status|question|answer|reply|handoff|worker_done|escalation|decision)\)\s*$/i
      .test(header));
  const title = typeof body.title === 'string' ? body.title.trim() : '';
  if (!source && !legacy) {
    return undefined;
  }
  const candidates = source?.senders;
  const senders = Array.isArray(candidates) ? candidates : [];
  const sender = noticeSender(senders, notice);
  const named = readableSender(sender?.name);
  const subject = textFromRange(text, notice?.content?.subject) || envelope?.[2] || title ||
    text.trim().split(/\r?\n/)[0] || '协作消息';
  if (!task && (isItemsSender(notice?.from) || isItemsSender(sender?.party?.address) || isItemsSender(displayHeader) ||
    isItemsSender(named) || Array.isArray(refs))) {
    const update = botItemMailUpdate(subject, textFromRange(text, notice?.content?.body) || text, refs, notice?.messageId);
    return { sender: '任务项', subject: update.subject, detail: update.detail, time, icon: 'items',
      itemEventId: update.itemEventId, answered: update.answered, items: update.items };
  }
  const fallbackAgent = typeof body.agent === 'string' ? body.agent : undefined;
  const bot = typeof request === 'object' && request !== null ? request : undefined;
  const icon = preferredMailIcon(sender?.model ?? source?.model ?? body.model ?? bot?.model,
    sender?.agent, sender?.harness, fallbackAgent, source?.agent, body.harness, source?.harness, bot?.agent, bot?.harness);
  const result: AgentMail = { sender: botSender || named || readableSender(displayHeader) || '协作代理',
    subject: task ? categoryTitle('task') : subject.replace(/[\r\n\t]+/g, ' ').trim().slice(0, 180), detail: text, time };
  if (icon) {
    result.icon = icon;
  }
  return result;
}

// A compact preview is public-facing. Keep untrusted commands and routing metadata in the
// selectable detail only. Never infer a successful outcome from a worker_done notification.
function mailLine(text: string): string {
  const line = text.replace(/[\x00-\x20\x7f-\x9f\u2028-\u202e\u2066-\u2069\s]+/g, ' ').trim();
  const protocol = /^(?:[─━]{3,}|[>$#%]\s|[\[{]|(?:from|subject|payload|reply|command|metadata|outcome|worker_done)\s*[:：])/i;
  const address = /orca[_ -]?session[_ -]?id|(?:session|dispatch|task|message|run)[_ -]?id\s*[:=]|(?:dispatch|bot-chat|session):\S+|(?:ctx|msg|task|run)_[\w-]+/i;
  const identifier = /\b[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}\b|\b[\da-f]{24,}\b/i;
  const command = /(?:^|[\s:：;&|])(?:orca(?:-dev|-ide)?(?:\.exe)?\s+orchestration|git|gh|node|npx|npm|pnpm|curl|bash|sh|powershell|pwsh|cmd|hdc|hvigorw|python\d*|echo|rm|sudo|exec_command)\s+\S/i;
  const syntax = /[\x60]|--[\w-]+|\$\(|\s(?:\|\||&&)\s|(?:^|\s)(?:\.?[\\/]|[a-z]:[\\/])\S/i;
  if (/^You are working inside Orca\b/i.test(line) || protocol.test(line) || address.test(line) ||
    identifier.test(line) || command.test(line) || syntax.test(line)) {
    return '';
  }
  return line.slice(0, 180).replace(/[\uD800-\uDBFF]$/, '');
}

function firstSentence(body: string): string {
  const prose = body.slice(0, 1024).split(/^\s*(?:[─━]{3,}|\[(?:Reply|Payload|Agent mail|From|Metadata)\b|(?:Subject|From|Payload|Reply|Command):)/mi)[0];
  const first = /^.*?(?:[。！？]|[.!?](?=\s|$)|$)/.exec(prose.trim().replace(/\s+/g, ' '));
  return mailLine(first?.[0] ?? '');
}

// Add display-only fields at projection time. A cached preview must not gain new persisted data.
export function transcriptMail(item: ChatItem): AgentMail | undefined {
  const mail = agentMail(item);
  if (!mail || mail.icon === 'items') return mail;
  const body = item.body;
  const sender = mailLine(mail.sender) || '协作代理';
  const result: AgentMail = { sender, icon: mail.icon, subject: mail.subject, detail: mail.detail, time: mail.time };
  if (body.kind === 'agent-start' || body.kind === 'agent-handoff') {
    const task = typeof body.task === 'string' ? body.task : item.previewMail ? mail.detail : '';
    const title = mailLine(task.trim().split(/\r?\n/)[0].replace(/^#{1,6}\s+/, ''));
    result.title = title && title !== mail.subject ? title : sender;
    result.action = body.kind;
    return result;
  }

  const envelope = MAIL_ENVELOPE.exec(mail.detail.trimStart());
  const category = mailCategory(item) ?? (item.previewMail && !envelope ? 'collaboration' : undefined);
  if (category) {
    result.title = categoryTitle(category);
    if (category === 'task') return result;
  }
  const notice = body.from?.orchestration?.messages?.[0];
  const kind = notice?.type || notice?.kind || /\(([\w-]+)\)\s*$/.exec(envelope?.[1] ?? '')?.[1] || '';
  const ranges = notice?.content;
  const content = ranges?.body !== undefined ? textFromRange(mail.detail, ranges.body) :
    envelope ? mail.detail.trimStart().slice(envelope[0].length) : '';
  result.title = result.title || mailLine(textFromRange(mail.detail, ranges?.subject) || envelope?.[2] || mail.subject) || sender;
  const summary = firstSentence(content);
  if (summary && summary !== result.title) result.summary = summary;
  if (kind === 'question') {
    result.action = 'question';
  } else if (kind === 'escalation' || kind === 'blocked' || notice?.outcome === 'failed' ||
    /^(?:blocked|阻塞|受阻)\s*[:：]/i.test(result.title)) {
    result.action = 'blocked';
  } else if (kind === 'handoff') {
    result.action = 'agent-handoff';
  }
  return result;
}

export function silentBotReply(body: ChatItemBody): boolean {
  return body.kind === 'message' && body.role === 'assistant' &&
    /^[`*_]*NO_REPLY[`*_.!]*$/.test(chatMessageText(body).trim());
}

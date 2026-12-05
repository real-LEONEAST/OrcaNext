import type { ChatItem, ChatItemBody } from './RuntimeRpc';

interface AgentMailSender {
  name?: string | null;
  party?: MailParty;
}

interface MailParty {
  address?: string;
}

interface MailRanges {
  subject?: number[];
}

interface MailNoticeItem {
  from?: string;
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
}

interface BotRequestSender {
  name?: string;
  botName?: string;
  displayName?: string;
}

interface BotRequest {
  from?: string | BotRequestSender;
}

interface MailPayload {
  botRequest?: BotRequest;
}

export interface AgentMail {
  sender: string;
  subject: string;
  detail: string;
  time?: number;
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

function payloadSender(text: string): string {
  const payload = /^\[Payload:[ \t]*(\{[^\r\n]*\})\][ \t]*$/mi.exec(text)?.[1];
  if (!payload) {
    return '';
  }
  try {
    const from = (JSON.parse(payload) as MailPayload).botRequest?.from;
    return typeof from === 'string' ? readableSender(from) :
      readableSender(from?.name) || readableSender(from?.botName) || readableSender(from?.displayName);
  } catch {
    return '';
  }
}

function subjectFromRange(text: string, range?: number[]): string {
  if (Array.isArray(range) && range.length === 2 && Number.isSafeInteger(range[0]) &&
    Number.isSafeInteger(range[1]) && range[0] >= 0 && range[1] > range[0] && range[1] <= text.length) {
    return text.slice(range[0], range[1]).trim();
  }
  return '';
}

export function agentMail(item: ChatItem): AgentMail | undefined {
  const body = item.body;
  if (body.kind !== 'message' || body.role !== 'user') {
    return undefined;
  }
  const text = chatMessageText(body);
  const envelope = /^[ \t]*[─━]{4,}[ \t]*From:[ \t]*([^\r\n]{1,320}?)[ \t]*[─━]{4,}[ \t]*\r?\n[ \t]*Subject:[ \t]*([^\r\n]+)/i
    .exec(text.trimStart());
  const header = envelope?.[1] ?? '';
  const source = body.from?.kind === 'agent' ? body.from : undefined;
  const botSender = source || envelope ? payloadSender(text) : '';
  const legacy = envelope && body.typedBy === undefined && (botSender || /^\[Agent mail\b/mi.test(text) ||
    /(?:orca_session_id|dispatch):[\w-]+.*\((?:status|question|answer|reply|handoff|worker_done|escalation|decision)\)\s*$/i
      .test(header));
  if (!source && !legacy) {
    return undefined;
  }
  const notice = source?.orchestration?.messages?.[0];
  const candidates = source?.senders;
  const senders = Array.isArray(candidates) ? candidates : [];
  const named = readableSender(senders.find(sender => notice?.from && sender?.party?.address === notice.from)?.name) ||
    senders.map(sender => readableSender(sender?.name)).find(name => name) || '';
  const displayHeader = header.replace(/\s*\([^()]*\)\s*$/g, '').split(/\s+\(/)[0];
  const sender = botSender || named || readableSender(displayHeader) || '协作代理';
  const subject = (subjectFromRange(text, notice?.content?.subject) || envelope?.[2] || body.title ||
    text.trim().split(/\r?\n/)[0] || '协作消息').replace(/[\r\n\t]+/g, ' ').trim().slice(0, 180);
  const time = item.observedAt;
  return { sender, subject, detail: text, time: typeof time === 'number' && Number.isFinite(time) && time > 0 ?
    time : undefined };
}

export function silentBotReply(body: ChatItemBody): boolean {
  return body.kind === 'message' && body.role === 'assistant' && chatMessageText(body).trim() === 'NO_REPLY';
}

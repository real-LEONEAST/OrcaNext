import { chatMessageText } from '../../rpc/AgentMail';
import type { ChatItem, ChatItemBody } from '../../rpc/RuntimeRpc';

interface AutomationFacts {
  id: string;
  name: string;
}

// These flags can arrive on a delivery or its snapshot. Absence is normal on journal messages.
interface DeliveryFields {
  queued?: boolean;
  queuedMessageId?: string;
  dispatchState?: string;
  notStarted?: boolean;
  automationRunNotStarted?: Object;
  approval?: Object;
  pending?: boolean;
  state?: string;
  status?: string;
}

export interface AutomationSnapshot extends DeliveryFields {
  runId: string;
  automation: AutomationFacts;
  trigger: string;
  instructionsLength: number;
  scheduledFor?: number;
  wait?: Object;
  toConversation?: boolean;
  sharesTurn?: boolean;
  event?: Object;
  home?: string;
}

interface MessageSource extends ChatItemBody, DeliveryFields {
  asker?: Object;
  itemOwner?: Object;
  carriedAskers?: Object[];
  connectorDelivery?: Object;
  connectorClaim?: Object;
  triggeredBy?: Object;
  actsFor?: Object[];
  questionId?: string;
  tookOver?: Object;
  sentAs?: string;
  command?: Object;
}

export interface AutomationMessage {
  runId: string;
  automationId: string;
  name: string;
  instructionsLength: number;
  instructions: string;
  text: string;
  observedAt?: number;
}

function delivered(fields: DeliveryFields): boolean {
  return !fields.queued && !fields.notStarted && !fields.pending && fields.queuedMessageId === undefined &&
    fields.automationRunNotStarted === undefined && fields.approval === undefined &&
    [fields.state, fields.status, fields.dispatchState].every(value => value === undefined ||
      value === 'completed' || value === 'sent' || value === 'delivered');
}

export function hasPrompt(body: ChatItemBody): boolean {
  const source = body as MessageSource;
  return body.question !== undefined || body.questions !== undefined || body.options !== undefined ||
    body.resolution !== undefined || body.freeTextInput !== undefined || body.personOnly === true ||
    source.questionId !== undefined || source.approval !== undefined || !!source.pending;
}

export function readAutomationMessage(item: ChatItem): AutomationMessage | undefined {
  const body = item?.body as MessageSource;
  if (!body || body.kind !== 'message' || body.role !== 'user' || body.origin !== 'automation-run' ||
    body.typedBy !== undefined || body.from != null || body.asker !== undefined || body.itemOwner != null ||
    body.carriedAskers !== undefined || body.connectorDelivery !== undefined || body.tookOver !== undefined ||
    body.connectorClaim !== undefined || body.triggeredBy !== undefined || body.actsFor !== undefined ||
    body.sentAs !== undefined || body.command !== undefined || body.botItems !== undefined || item.previewMail ||
    !delivered(item as DeliveryFields) || !delivered(body) || hasPrompt(body)) {
    return undefined;
  }
  const run = body.automationRun as AutomationSnapshot | undefined;
  if (!run || typeof run !== 'object' || Array.isArray(run) || !delivered(run) || run.trigger !== 'scheduled' ||
    run.wait !== undefined || run.event !== undefined || run.home !== undefined || run.toConversation !== undefined ||
    (run.sharesTurn !== undefined && run.sharesTurn !== true) ||
    (run.scheduledFor !== undefined && !Number.isFinite(run.scheduledFor)) ||
    typeof run.runId !== 'string' || !run.runId.trim() || !Number.isSafeInteger(run.instructionsLength) ||
    run.instructionsLength < 0 || !run.automation || Array.isArray(run.automation) ||
    typeof run.automation.id !== 'string' || !run.automation.id.trim() ||
    typeof run.automation.name !== 'string' || !run.automation.name.trim()) {
    return undefined;
  }
  // Only replace text. A mixed prompt, tool block or unknown interaction keeps the normal renderer.
  if (body.blocks !== undefined && (!Array.isArray(body.blocks) || body.blocks.some(block =>
    !block || typeof block.type !== 'string' || (block.type === 'text' ? typeof block.text !== 'string' :
      !/^(?:attachment|file(?:[-_]ref)?|image(?:[-_]ref)?)$/.test(block.type))))) {
    return undefined;
  }
  // Some legacy messages place the text alongside an empty or attachment-only blocks array.
  const text = chatMessageText(body) || (typeof body.text === 'string' ? body.text : '');
  const at = item.observedAt;
  return { runId: run.runId, automationId: run.automation.id, name: run.automation.name.trim(),
    instructionsLength: run.instructionsLength, instructions: text.slice(0, run.instructionsLength), text,
    observedAt: typeof at === 'number' && at > 0 && Number.isFinite(new Date(at).getTime()) ? at : undefined };
}

export function automationTime(at: number | undefined, today: string, yesterday: string, now: Date = new Date()): string {
  if (!at || at < 0 || !Number.isFinite(new Date(at).getTime())) {
    return '';
  }
  const date = new Date(at);
  const prior = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
  const day = date.toDateString() === now.toDateString() ? today :
    date.toDateString() === prior.toDateString() ? yesterday : date.toLocaleDateString();
  return day + ' ' + date.getHours().toString() + ':' + date.getMinutes().toString().padStart(2, '0');
}

export function automationDisclosureKey(conversation: string, runId: string): string {
  return JSON.stringify([conversation, 'automation-run', runId]);
}

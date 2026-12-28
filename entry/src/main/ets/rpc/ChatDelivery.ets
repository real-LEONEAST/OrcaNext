import type { MutationEnvelope } from './AgentControl';
import type { ChatItemBody, ChatTextBlock } from './RuntimeRpc';

export const CHAT_QUEUE = 'agent-session.queued-messages.v2';
export const QUEUE_EDIT = 'agent-session.queued-message-edit.v1';
export const QUEUE_REORDER = 'agent-session.queued-message-reorder.v1';
export const QUEUE_IMAGE_CARDS = 'agent-session.queued-image-cards.v1';
export const SEND_RECORDED = 'agent-session.send-recorded.v1';

export interface QueuedMessage {
  messageId: string;
  position: number;
  body: ChatItemBody;
  state: string;
  paused?: boolean;
  steers?: boolean;
}

export interface QueuePause {
  reason: string;
}

export interface QueuePublication {
  queuedMessageCount?: number;
  queuedMessages?: QueuedMessage[] | null;
  queuePause?: QueuePause | null;
}

export interface RecordedSendParams {
  sessionId: string;
  clientMessageId: string;
}

export interface RecordedSend {
  recorded: boolean;
}

export interface QueuedMessageFields {
  messageId?: string;
  beforeMessageId?: string | null;
  expectedBodyFingerprint?: string;
  text?: string;
}

export interface QueuedMessageParams extends QueuedMessageFields {
  envelope: MutationEnvelope;
}

export interface QueueMutationReceipt {
  deleted?: boolean;
  disposition?: string;
  status?: string;
}

export interface QueueHoldParams {
  sessionId: string;
  messageId: string;
  editId: string;
  action: string;
  expectedBodyFingerprint?: string;
}

export interface QueueHoldReceipt {
  status: string;
  remainingMs?: number;
}

export interface QueueEdit {
  messageId: string;
  editId: string;
  expectedBodyFingerprint: string;
  originalText: string;
}

export function queuedText(message: QueuedMessage): string {
  const blocks = message.body.blocks ?? [];
  const text = blocks.map((block: ChatTextBlock) => {
    if (block.type === 'image-ref') {
      return '图片附件';
    }
    return block.text ?? '';
  }).filter(value => value.length > 0).join('\n');
  return text || (message.body.kind === 'message' ? '排队消息' : '排队命令');
}

export function editableQueueText(message: QueuedMessage): string | undefined {
  const blocks = message.body.blocks;
  return message.body.kind === 'message' && message.body.role === 'user' && blocks?.length === 1 &&
    blocks[0].type === 'text' ? blocks[0].text : undefined;
}

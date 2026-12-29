import type { UploadedChatAttachment } from '../../rpc/RuntimeRpc';
import { diagnosticsRecording } from '../../session/ConnectionDiagnostics';
import { recoveryClock } from '../../session/RecoveryMetrics';
import { t } from './Localizer';

export type AttachmentPhase = 'queued' | 'uploading' | 'failed' | 'ready';

export interface AttachmentTransfer {
  phase: AttachmentPhase;
  percent: number;
  uploaded?: UploadedChatAttachment;
}

export interface ChatDraftAttachment {
  uri: string;
  name: string;
  image: boolean;
  bytes?: ArrayBuffer;
  previewTicket?: number;
  destination?: string;
  attempt?: number;
  thumbnail?: string;
  transfer: AttachmentTransfer;
}

export type AttachmentIssue = 'target' | 'unavailable' | 'duplicate' | 'limit' | 'model' | 'picker-failed' |
  'too-large' | 'cancelled';
export type AttachmentEvent = AttachmentIssue | 'tap' | 'sheet-closed' | 'picker-start' | 'returned' | 'accepted' |
  'queued' | 'preview-ok' | 'preview-fallback' | 'upload-start' | 'upload-ready' | 'upload-failed' | 'interrupted' |
  'submit' | 'confirmed' | 'unconfirmed' | 'busy' | 'read-only' | 'capability' | 'model-changed' | 'write-gate';

// Opt-in, bounded and memory only, like the connection diagnostics. Do not use
// system logs for picker activity or accept an error, a filename or a target.
const attachmentEvents: string[] = [];
const stages: AttachmentEvent[] = ['target', 'unavailable', 'duplicate', 'limit', 'model', 'picker-failed',
  'too-large', 'cancelled', 'tap', 'sheet-closed', 'picker-start', 'returned', 'accepted', 'queued', 'preview-ok',
  'preview-fallback', 'upload-start', 'upload-ready', 'upload-failed', 'interrupted', 'submit', 'confirmed',
  'unconfirmed', 'busy', 'read-only', 'capability', 'model-changed', 'write-gate'];
let attachmentStart = 0;

export function traceAttachment(event: AttachmentEvent, count: number = 0, draftSize: number = 0): void {
  if (!diagnosticsRecording()) {
    attachmentEvents.length = 0;
    return;
  }
  if (!stages.includes(event) || !Number.isSafeInteger(count) || !Number.isSafeInteger(draftSize)) return;
  const now = recoveryClock();
  if (!attachmentEvents.length || event === 'tap') attachmentStart = now;
  if (attachmentEvents.length >= 96) attachmentEvents.shift();
  attachmentEvents.push('attachment ' + event + ' +' + Math.max(0, now - attachmentStart) +
    'ms count=' + count + ' draft=' + draftSize);
}

export function attachmentReport(): string[] {
  if (!diagnosticsRecording()) attachmentEvents.length = 0;
  return attachmentEvents.slice();
}

export function attachmentNotice(issue: AttachmentIssue): string {
  switch (issue) {
    case 'target': return t('attach_target_changed', '配对、会话或成员已变更，请重新选择附件。');
    case 'unavailable': return t('attach_not_available', '当前无法添加附件，请稍后重试。');
    case 'duplicate': return t('attach_duplicate', '已跳过重复附件。');
    case 'limit': return t('attach_limit', '最多可添加 20 个附件。');
    case 'model': return t('attach_no_image_model', '当前模型不接收图片。');
    case 'picker-failed': return t('bg_attach_failed', '无法选择附件，请重试。');
    case 'too-large': return t('attach_too_large', '单个附件不能超过 50 MiB。');
    case 'cancelled': return t('pr_cancelled', '已取消');
  }
}

export interface AttachmentSelection {
  added: ChatDraftAttachment[];
  notice: string;
}

// Bind even queued files before they enter the draft. An upload must never supply
// a new destination for a selection made against a different pairing or session.
export function selectAttachments(existing: ChatDraftAttachment[], picked: ChatDraftAttachment[], limit: number,
  destination: string, imageIssue?: AttachmentIssue, ticket?: number): AttachmentSelection {
  const seen = new Set(existing.map(item => item.uri));
  const added: ChatDraftAttachment[] = [];
  const issues = new Map<AttachmentIssue, number>();
  const skip = (issue: AttachmentIssue): void => {
    issues.set(issue, (issues.get(issue) ?? 0) + 1);
  };
  for (const item of picked) {
    if (!item.uri || !item.uri.trim()) {
      skip('picker-failed');
    } else if (seen.has(item.uri)) {
      skip('duplicate');
    } else if (existing.length + added.length >= limit) {
      skip('limit');
    } else if (item.image && imageIssue) {
      skip(imageIssue);
    } else {
      seen.add(item.uri);
      item.destination = destination;
      item.previewTicket = ticket;
      added.push(item);
    }
  }
  const size = existing.length + added.length;
  if (added.length) traceAttachment('accepted', added.length, size);
  const messages: string[] = [];
  issues.forEach((count, issue) => {
    traceAttachment(issue, count, size);
    messages.push(attachmentNotice(issue));
  });
  return { added, notice: messages.join(' ') };
}

export function chatImageFile(name: string): boolean {
  return /\.(?:png|jpe?g|gif|webp|bmp|tiff?|heic|heif|avif)$/i.test(name);
}

export function nextAttachmentTransfer(current: AttachmentTransfer, phase: AttachmentPhase,
  percent: number = 0, uploaded?: UploadedChatAttachment): AttachmentTransfer {
  if (phase === 'uploading' && current.phase !== 'ready') {
    return { phase, percent: Math.max(current.percent, Math.min(99, Math.max(0, percent))) };
  }
  if (current.phase === 'uploading') {
    if (phase === 'ready' && uploaded) {
      return { phase, percent: 100, uploaded };
    }
    if (phase === 'queued' || phase === 'failed') {
      return { phase, percent: 0 };
    }
  }
  return current;
}

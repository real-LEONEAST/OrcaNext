import type { UploadedChatAttachment } from '../../rpc/RuntimeRpc';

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

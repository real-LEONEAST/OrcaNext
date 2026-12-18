import type { ChatItem } from '../../rpc/RuntimeRpc';
import type { ChatDraftAttachment } from './AttachmentTransfer';
import type { ChatDraft } from './DetailState';

export function canReleaseRewind(pendingEpoch: string, checkedEpoch: string,
  checkedConnection: number, connection: number): boolean {
  return !!pendingEpoch && checkedEpoch === pendingEpoch && checkedConnection === connection && connection !== 0;
}

export function restoreRewindDraft(draft: ChatDraft, item: ChatItem, limit: number, imageLabel: string): void {
  const text = (item.body.blocks ?? []).filter(block => block.type === 'text')
    .map(block => block.text ?? '').join('\n\n') || item.body.text || '';
  draft.replaceText([text, draft.text].filter(value => value).join('\n\n'));
  const held = new Set(draft.attachments.map(value => value.uri));
  const restored: ChatDraftAttachment[] = [];
  for (const block of item.body.blocks ?? []) {
    const path = block.path;
    if (block.type !== 'image-ref' || !path || held.has(path) || held.size >= limit) {
      continue;
    }
    held.add(path);
    const name = path.split(/[\\/]/).pop() || imageLabel;
    restored.push({ uri: path, name, image: true, transfer: { phase: 'ready', percent: 100,
      uploaded: { path, name, byteLength: 0 } } });
  }
  draft.attachments = [...restored, ...draft.attachments];
}

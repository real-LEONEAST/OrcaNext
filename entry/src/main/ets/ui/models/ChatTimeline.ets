import { ChatBatch, ChatHistory, ChatItem, JournalCursor } from '../../rpc/RuntimeRpc';

export class ChatTimeline {
  private readonly items = new Map<string, ChatItem>();
  private readonly removed = new Set<string>();
  private epoch = '';
  private live?: JournalCursor;
  private before?: JournalCursor;
  private currentFence = 0;

  get liveCursor(): JournalCursor | undefined {
    return this.live;
  }

  get olderCursor(): JournalCursor | undefined {
    return this.before;
  }

  get fence(): number {
    return this.currentFence;
  }

  reset(page: ChatHistory, fence?: number): void {
    this.items.clear();
    this.removed.clear();
    this.epoch = page.epoch;
    this.live = page.liveCursor ?? page.window?.nextCursor;
    this.currentFence = fence ?? page.fence ?? 0;
    this.setOlderCursor(page);
    page.items.forEach(item => this.merge(item));
  }

  refreshTail(page: ChatHistory, fence?: number): void {
    if (page.epoch !== this.epoch || this.items.size === 0) {
      this.reset(page, fence);
      return;
    }
    const oldest = page.window?.oldest?.sequence;
    if (oldest !== undefined) {
      const incoming = new Set(page.items.map(item => item.itemId));
      this.items.forEach((item, id) => {
        if (item.sequence > oldest && !incoming.has(id)) {
          this.items.delete(id);
        }
      });
    }
    this.live = page.liveCursor ?? page.window?.nextCursor;
    this.trackFence(fence ?? page.fence);
    page.items.forEach(item => {
      this.removed.delete(item.itemId);
      this.merge(item);
    });
  }

  prepend(page: ChatHistory): boolean {
    if (page.epoch !== this.epoch) {
      return false;
    }
    page.items.forEach(item => this.merge(item));
    this.setOlderCursor(page);
    return true;
  }

  apply(batch: ChatBatch, fence?: number): boolean {
    if (batch.cursor.epoch !== this.epoch ||
      (this.live && batch.cursor.sequence < this.live.sequence) ||
      (fence !== undefined && fence < this.currentFence)) {
      return false;
    }
    this.trackFence(fence);
    this.live = batch.cursor;
    batch.items.forEach((item) => {
      // A live batch can restore an item that was removed earlier.
      this.removed.delete(item.itemId);
      this.merge(item);
    });
    batch.removedItemIds.forEach((id) => {
      this.items.delete(id);
      this.removed.add(id);
    });
    return true;
  }

  trackFence(fence?: number): void {
    if (fence !== undefined && fence > this.currentFence) {
      this.currentFence = fence;
    }
  }

  ordered(): ChatItem[] {
    return Array.from(this.items.values()).sort((left, right) =>
      left.sequence - right.sequence || (left.sequenceIndex ?? 0) - (right.sequenceIndex ?? 0) ||
        left.itemId.localeCompare(right.itemId));
  }

  private setOlderCursor(page: ChatHistory): void {
    this.before = page.hasOlder ? page.window?.oldest ?? page.window?.nextCursor : undefined;
  }

  private merge(item: ChatItem): void {
    const current = this.items.get(item.itemId);
    if (!this.removed.has(item.itemId) && (!current || item.revision > current.revision)) {
      this.items.set(item.itemId, item);
    }
  }
}

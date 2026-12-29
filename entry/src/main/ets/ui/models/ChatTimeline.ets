import { ChatBatch, ChatHistory, ChatItem, JournalCursor } from '../../rpc/RuntimeRpc';
import type { ChatSubmissionState } from '../../rpc/AgentControl';

export class ChatTimeline {
  private readonly items = new Map<string, ChatItem>();
  private readonly removed = new Set<string>();
  private readonly previews = new Set<string>();
  private readonly pageStarts = new Set<string>();
  private readonly submissions = new Map<string, ChatSubmissionState>();
  private epoch = '';
  private remoteWindow = false;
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

  get journalEpoch(): string {
    return this.epoch;
  }

  wasRemoved(id: string): boolean {
    return this.removed.has(id);
  }

  get hasPreviews(): boolean {
    return this.previews.size > 0;
  }

  isPreview(id: string): boolean {
    return this.previews.has(id);
  }

  startsPage(id: string): boolean {
    return this.pageStarts.has(id);
  }

  submissionHistory(): ChatSubmissionState[] {
    return Array.from(this.submissions.values());
  }

  private mergeSubmissions(states?: ChatSubmissionState[], older: boolean = false): void {
    if (!Array.isArray(states)) return;
    for (const state of states) {
      const id = state?.clientMessageId || state?.userItemId || state?.queuedMessageId;
      if (id && (!older || !this.submissions.has(id))) this.submissions.set(id, state);
    }
  }

  private markPage(page: ChatHistory): void {
    if (page.hasOlder && page.items.length) this.pageStarts.add(page.items[0].itemId);
  }

  restorePreview(epoch: string, items: ChatItem[]): void {
    this.submissions.clear();
    this.pageStarts.clear();
    this.items.clear();
    this.removed.clear();
    this.previews.clear();
    this.epoch = epoch;
    this.remoteWindow = false;
    this.live = undefined;
    this.before = undefined;
    this.currentFence = 0;
    items.forEach(item => {
      this.items.set(item.itemId, item);
      this.previews.add(item.itemId);
    });
  }

  reset(page: ChatHistory, fence?: number): void {
    this.submissions.clear();
    this.pageStarts.clear();
    this.mergeSubmissions(page.submissions);
    this.markPage(page);
    this.items.clear();
    this.removed.clear();
    this.previews.clear();
    this.epoch = page.epoch;
    this.remoteWindow = true;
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
    this.mergeSubmissions(page.submissions);
    this.markPage(page);
    const oldest = page.window?.oldest?.sequence ?? page.items[0]?.sequence;
    if (oldest !== undefined || page.hasOlder === false) {
      const incoming = new Set(page.items.map(item => item.itemId));
      this.items.forEach((item, id) => {
        if (!incoming.has(id) && (page.hasOlder === false || (oldest !== undefined && item.sequence >= oldest))) {
          this.items.delete(id);
          this.previews.delete(id);
        }
      });
    }
    if (!this.remoteWindow || page.hasOlder === false) {
      this.setOlderCursor(page);
    }
    this.remoteWindow = true;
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
    this.mergeSubmissions(page.submissions, true);
    this.markPage(page);
    page.items.forEach(item => this.merge(item));
    // Retire orphan previews once this range has actually been covered by the host.
    const first = page.window?.oldest?.sequence ?? page.items[0]?.sequence;
    this.previews.forEach(id => {
      if (page.hasOlder === false || (first !== undefined && this.items.get(id)!.sequence >= first)) {
        this.previews.delete(id);
        this.items.delete(id);
      }
    });
    this.setOlderCursor(page);
    return true;
  }

  apply(batch: ChatBatch, fence?: number): boolean {
    if (!this.remoteWindow || batch.cursor.epoch !== this.epoch ||
      (this.live && batch.cursor.sequence < this.live.sequence) ||
      (fence !== undefined && fence < this.currentFence)) {
      return false;
    }
    this.trackFence(fence);
    this.live = batch.cursor;
    this.mergeSubmissions(batch.submissions);
    batch.items.forEach((item) => {
      // A live batch can restore an item that was removed earlier.
      this.removed.delete(item.itemId);
      this.merge(item);
    });
    batch.removedItemIds.forEach((id) => {
      this.items.delete(id);
      this.previews.delete(id);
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

  confirmedTail(ordered: ChatItem[], limit: number): ChatItem[] {
    return ordered.slice(-limit).filter(item => !this.previews.has(item.itemId));
  }

  private setOlderCursor(page: ChatHistory): void {
    this.before = page.hasOlder ? page.window?.oldest ?? page.window?.nextCursor : undefined;
  }

  private merge(item: ChatItem): void {
    const current = this.items.get(item.itemId);
    const preview = this.previews.delete(item.itemId);
    if (!this.removed.has(item.itemId) && (preview || !current || item.revision > current.revision)) {
      this.items.set(item.itemId, item);
    }
  }
}

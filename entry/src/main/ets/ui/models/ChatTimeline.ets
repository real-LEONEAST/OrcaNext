import { ChatBatch, ChatHistory, ChatItem, JournalCursor } from '../../rpc/RuntimeRpc';
import type { ChatSubmissionState } from '../../rpc/AgentControl';

function sameChatItem(left: ChatItem, right: ChatItem): boolean {
  return left === right || (left.itemId === right.itemId && left.sequence === right.sequence &&
    left.sequenceIndex === right.sequenceIndex && left.revision === right.revision &&
    left.observedAt === right.observedAt && left.turnScope?.turnItemId === right.turnScope?.turnItemId &&
    left.shortened === right.shortened && left.previewSource === right.previewSource &&
    (left.previewMail === right.previewMail || JSON.stringify(left.previewMail) === JSON.stringify(right.previewMail)) &&
    (left.body === right.body || JSON.stringify(left.body) === JSON.stringify(right.body)));
}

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
  private gapThrough?: number;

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

  get hasItems(): boolean {
    return this.items.size > 0;
  }

  get hasGap(): boolean {
    return this.gapThrough !== undefined;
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
    this.gapThrough = undefined;
    items.forEach(item => {
      this.items.set(item.itemId, item);
      this.previews.add(item.itemId);
    });
  }

  reset(page: ChatHistory, fence?: number): void {
    const sameEpoch = page.epoch === this.epoch;
    const prior = sameEpoch && this.items.size > 0 ? new Map<string, ChatItem>(this.items) : undefined;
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
    this.gapThrough = undefined;
    this.setOlderCursor(page);
    page.items.forEach(item => {
      const existing = prior?.get(item.itemId);
      this.merge(existing && sameChatItem(existing, item) ? existing : item);
    });
  }

  refreshTail(page: ChatHistory, fence?: number): void {
    if (page.epoch !== this.epoch || this.items.size === 0) {
      this.reset(page, fence);
      return;
    }
    this.mergeSubmissions(page.submissions);
    this.markPage(page);
    const oldest = page.window?.oldest?.sequence ?? page.items[0]?.sequence;
    let hasOverlap = false;
    let priorOlderMax: number | undefined = undefined;
    if (oldest !== undefined) {
      this.items.forEach(item => {
        if (item.sequence >= oldest) {
          hasOverlap = true;
        } else if (priorOlderMax === undefined || item.sequence > priorOlderMax) {
          priorOlderMax = item.sequence;
        }
      });
    }
    if (oldest !== undefined || page.hasOlder === false) {
      const incoming = new Set(page.items.map(item => item.itemId));
      this.items.forEach((item, id) => {
        if (!incoming.has(id) && (page.hasOlder === false || (oldest !== undefined && item.sequence >= oldest))) {
          this.items.delete(id);
          this.previews.delete(id);
        }
      });
    }
    const disjointGap = page.hasOlder !== false && oldest !== undefined && priorOlderMax !== undefined &&
      !hasOverlap && (this.live === undefined || this.live.sequence < oldest);
    if (disjointGap) {
      this.setOlderCursor(page);
      this.gapThrough = this.gapThrough !== undefined ? Math.max(this.gapThrough, priorOlderMax!) : priorOlderMax;
    } else if (!this.remoteWindow || page.hasOlder === false) {
      this.setOlderCursor(page);
      if (page.hasOlder === false) {
        this.gapThrough = undefined;
      }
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
    if (this.gapThrough !== undefined && (page.hasOlder === false || (first !== undefined && first <= this.gapThrough))) {
      this.gapThrough = undefined;
    }
    return true;
  }

  discardDisconnectedBeforeGap(): boolean {
    if (this.gapThrough === undefined) {
      return false;
    }
    const boundary = this.gapThrough;
    this.gapThrough = undefined;
    let removedAny = false;
    this.items.forEach((item, id) => {
      if (item.sequence <= boundary) {
        this.items.delete(id);
        this.previews.delete(id);
        removedAny = true;
      }
    });
    return removedAny;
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
    if (this.removed.has(item.itemId)) {
      return;
    }
    if (current && sameChatItem(current, item)) {
      return;
    }
    if (preview || !current || item.revision > current.revision) {
      this.items.set(item.itemId, item);
    }
  }
}

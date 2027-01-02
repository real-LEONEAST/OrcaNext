import { ANCHOR_PAGE_LIMIT } from '../../storage/CachePolicy';

export interface ReadingRow {
  key: string;
  itemId?: string;
}

export interface ReadingPosition {
  epoch: string;
  follow: boolean;
  itemId: string;
  part: number;
  offset: number;
  previous: string;
  next: string;
}

function rowId(row?: ReadingRow): string {
  return row?.itemId || row?.key || '';
}

export function validPosition(p: ReadingPosition | undefined, epoch: string): ReadingPosition | undefined {
  if (!p || p.epoch !== epoch || typeof p.follow !== 'boolean' || (!p.follow && !p.itemId) ||
    !Number.isSafeInteger(p.part) || p.part < 0 || !Number.isFinite(p.offset) || Math.abs(p.offset) > 1000000 ||
    ![p.itemId, p.previous, p.next].every(id => typeof id === 'string' && id.length <= 512)) return undefined;
  return { epoch, follow: p.follow, itemId: p.itemId, part: p.part, offset: p.offset,
    previous: p.previous, next: p.next };
}

export function capturePosition(rows: ReadingRow[], epoch: string, index: number,
  offset: number, follow: boolean): ReadingPosition | undefined {
  if (!epoch || !rows.length || (!follow && !rows[index])) return undefined;
  const itemId = follow ? '' : rowId(rows[index]);
  let first = index;
  while (!follow && first > 0 && rowId(rows[first - 1]) === itemId) first--;
  return validPosition({ epoch, follow, itemId, part: index - first, offset: follow ? 0 : offset,
    previous: follow ? '' : rowId(rows[first - 1]), next: follow ? '' : rowId(rows[index + 1]) }, epoch);
}

export interface ReadingTarget {
  index: number;
  offset: number;
}

export class ReadingAnchor {
  point?: ReadingPosition;
  dragging = false;
  private interacted = false;
  private remaining = ANCHOR_PAGE_LIMIT;
  private revision = 0;
  private timer = -1;

  get userInteracted(): boolean {
    return this.interacted;
  }

  clear(): void {
    this.cancel();
    this.point = undefined;
    this.remaining = 0;
  }

  restore(p?: ReadingPosition): void {
    if (!this.interacted && !this.point) this.point = p;
  }

  cancel(): void {
    this.revision++;
    clearTimeout(this.timer);
  }

  begin(): void {
    this.cancel();
    this.dragging = true;
    this.interacted = true;
    this.point = undefined;
    this.remaining = 0;
  }

  stop(point?: ReadingPosition): void {
    this.cancel();
    this.interacted = true;
    this.dragging = false;
    this.point = point;
    this.remaining = 0;
  }

  // A layout pass can be superseded by touch, replacement or teardown.
  schedule(action: () => void): void {
    if (this.dragging || !this.point || this.point.follow) return;
    this.cancel();
    const ticket = this.revision;
    this.timer = setTimeout(() => {
      if (ticket === this.revision && !this.dragging) action();
    }, 32);
  }

  locate(rows: ReadingRow[], epoch: string, more: boolean): ReadingTarget | undefined {
    const p = this.point;
    if (!p || this.dragging || p.follow || p.epoch !== epoch || !rows.length) return undefined;
    let index = rows.findIndex(row => rowId(row) === p.itemId);
    if (index >= 0) {
      if (rowId(rows[index + p.part]) === p.itemId) index += p.part;
      return { index, offset: p.offset };
    }
    for (const neighbor of [p.next, p.previous]) {
      if (!neighbor) continue;
      index = rows.findIndex(row => rowId(row) === neighbor);
      if (index >= 0) return { index, offset: 0 };
    }
    if (more && this.remaining > 0) return undefined;
    return { index: 0, offset: 0 };
  }

  requestPage(): boolean {
    if (!this.point || this.dragging || this.interacted || this.remaining <= 0) return false;
    this.remaining--;
    return true;
  }
}

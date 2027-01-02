import type { TranscriptMessage } from './ChatTranscript';

export const MIN_TURNS_FOR_SCRUBBER = 2;
export const MAX_HISTORY_BACKFILL_PAGES = 8;
export const SCRUBBER_TITLE_MAX_CHARS = 28;
export const SCRUBBER_MAX_TICKS = 6;
export const SCRUBBER_MAX_ARC_MARKS = 24;
export const SCRUBBER_ARC_BOW_DEPTH = 10;
export const SCRUBBER_TICK_STEP = 12;
export const SCRUBBER_MIN_TICK_STEP = 8;

export interface ChatTurnAnchor {
  index: number;
  turnNumber: number;
  key: string;
  title: string;
}

export interface ScrubberTick {
  anchorIndex: number;
  turnNumber: number;
  ratio: number;
}

export interface ScrubberArcPoint {
  bowX: number;
  dy: number;
  angleDeg: number;
}

export interface ScrubberArcMark {
  index: number;
  ratio: number;
  bowX: number;
  dy: number;
  angleDeg: number;
  isTurn: boolean;
}

export interface ScrubberTitleFallbacks {
  image: string;
  attachment: string;
  fallback: string;
}

const DEFAULT_FALLBACKS: ScrubberTitleFallbacks = {
  image: '图片消息',
  attachment: '附件消息',
  fallback: '对话'
};

export function cleanTurnTitle(raw: string, maxChars: number = SCRUBBER_TITLE_MAX_CHARS): string {
  if (!raw) {
    return '';
  }
  const lines = raw.replace(/\r\n?/g, '\n').split('\n').map(line => line.trim()).filter(line => line.length > 0);
  if (!lines.length) {
    return '';
  }
  // Prefer the user's own text over a leading quoted excerpt created by formatQuoteDraft.
  let chosen = lines.find(line => !line.startsWith('>')) ?? lines[0];
  chosen = chosen
    .replace(/^>+\s*/, '')
    .replace(/^#{1,6}\s+/, '')
    .replace(/^[-*+]\s+/, '')
    .replace(/^\d+\.\s+/, '')
    .replace(/[`*_~]+/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  const limit = Number.isFinite(maxChars) && maxChars > 0 ? Math.floor(maxChars) : SCRUBBER_TITLE_MAX_CHARS;
  return chosen.length > limit ? chosen.slice(0, limit).trimEnd() + '…' : chosen;
}

function messageTurnTitle(row: TranscriptMessage, fallbacks: ScrubberTitleFallbacks, maxChars: number): string {
  let hasImage = false;
  let hasAttachment = false;
  for (let i = 0; i < row.sections.length; i++) {
    const section = row.sections[i];
    if (!section) {
      continue;
    }
    if (section.image) {
      hasImage = true;
      continue;
    }
    if (section.kind === 'attachment') {
      hasAttachment = true;
      continue;
    }
    if (section.kind === 'tool' || section.kind === 'diff' || section.kind === 'reasoning' ||
      section.kind === 'visual' || section.kind === 'permission') {
      continue;
    }
    const cleaned = cleanTurnTitle(section.detail || section.summary || section.title || '', maxChars);
    if (cleaned) {
      return cleaned;
    }
  }
  if (hasImage) {
    return fallbacks.image;
  }
  if (hasAttachment) {
    return fallbacks.attachment;
  }
  return fallbacks.fallback;
}

export function extractChatTurnAnchors(
  rows: TranscriptMessage[],
  fallbacks: ScrubberTitleFallbacks = DEFAULT_FALLBACKS,
  maxChars: number = SCRUBBER_TITLE_MAX_CHARS
): ChatTurnAnchor[] {
  if (!Array.isArray(rows) || !rows.length) {
    return [];
  }
  const anchors: ChatTurnAnchor[] = [];
  const seenItemIds = new Set<string>();
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (!row || row.role !== 'user' || row.automation) {
      continue;
    }
    // A single user item may split into multiple rows; keep only the first row per journal ID.
    if (row.itemId) {
      if (seenItemIds.has(row.itemId)) {
        continue;
      }
      seenItemIds.add(row.itemId);
    }
    const title = messageTurnTitle(row, fallbacks, maxChars);
    anchors.push({
      index: i,
      turnNumber: anchors.length + 1,
      key: row.key,
      title
    });
  }
  return anchors;
}

export function shouldShowTurnScrubber(turnCount: number, minTurns: number = MIN_TURNS_FOR_SCRUBBER): boolean {
  return turnCount >= Math.max(2, Math.floor(minTurns));
}

export function needsHistoryBackfill(
  hasOlder: boolean,
  hasGap: boolean,
  turnAnchorCount: number,
  rowCount: number
): boolean {
  if (!hasOlder) {
    return false;
  }
  if (hasGap) {
    return true;
  }
  return rowCount > 0 && turnAnchorCount < MIN_TURNS_FOR_SCRUBBER;
}

export function scrubberRatioForIndex(index: number, count: number): number {
  if (count <= 1) {
    return 0;
  }
  const clamped = Math.max(0, Math.min(count - 1, index));
  return clamped / (count - 1);
}

export function scrubberIndexForRatio(ratio: number, count: number): number {
  if (count <= 1) {
    return 0;
  }
  const safeRatio = Number.isFinite(ratio) ? Math.max(0, Math.min(1, ratio)) : 0;
  return Math.round(safeRatio * (count - 1));
}

export function scrubberActiveTurnFromRow(anchors: ChatTurnAnchor[], firstVisibleRow: number): number {
  if (!anchors.length) {
    return 0;
  }
  const row = Math.max(0, firstVisibleRow);
  let active = 0;
  for (let i = 0; i < anchors.length; i++) {
    if (anchors[i].index <= row) {
      active = i;
    } else {
      break;
    }
  }
  return active;
}

export function sampleScrubberTicks(anchors: ChatTurnAnchor[], maxTicks: number = SCRUBBER_MAX_TICKS): ScrubberTick[] {
  const count = anchors.length;
  if (count < 2) {
    return [];
  }
  const limit = Math.max(2, Math.floor(maxTicks));
  const indices: number[] = [];
  if (count <= limit) {
    for (let i = 0; i < count; i++) {
      indices.push(i);
    }
  } else {
    for (let step = 0; step < limit; step++) {
      const idx = Math.round((step * (count - 1)) / (limit - 1));
      if (!indices.length || indices[indices.length - 1] !== idx) {
        indices.push(idx);
      }
    }
  }
  const ticks: ScrubberTick[] = [];
  for (let i = 0; i < indices.length; i++) {
    const anchorIndex = indices[i];
    const tick: ScrubberTick = {
      anchorIndex,
      turnNumber: anchors[anchorIndex].turnNumber,
      ratio: scrubberRatioForIndex(anchorIndex, count)
    };
    ticks.push(tick);
  }
  return ticks;
}

export function scrubberTickStep(
  turnCount: number,
  anchorIndex: number,
  upRoom: number,
  downRoom: number,
  desiredStep: number = SCRUBBER_TICK_STEP
): number {
  const count = Math.min(SCRUBBER_MAX_ARC_MARKS, Math.max(0, Math.floor(turnCount)));
  if (count < 2) {
    return desiredStep;
  }
  const safeAnchor = Math.max(0, Math.min(count - 1, Math.floor(anchorIndex)));
  const upCount = safeAnchor;
  const downCount = count - 1 - safeAnchor;
  let step = desiredStep;
  if (upCount > 0 && upRoom > 0) {
    step = Math.min(step, upRoom / upCount);
  }
  if (downCount > 0 && downRoom > 0) {
    step = Math.min(step, downRoom / downCount);
  }
  return Math.max(SCRUBBER_MIN_TICK_STEP, step);
}

export function scrubberAnchoredArcPoint(
  dy: number,
  curveSpan: number,
  bowDepth: number = SCRUBBER_ARC_BOW_DEPTH
): ScrubberArcPoint {
  const span = Math.max(56, curveSpan);
  const norm = Math.min(1, Math.abs(dy) / span);
  // Anchor sits at (0, 0); ticks farther away curve gently toward the right screen edge.
  const bowX = -bowDepth * norm * norm;
  const slope = (-2 * bowDepth * dy) / (span * span);
  const angleDeg = (Math.atan(slope) * 180) / Math.PI;
  return { bowX, dy, angleDeg };
}

export function buildAnchoredArcMarks(
  turnCount: number,
  anchorIndex: number,
  step: number,
  bowDepth: number = SCRUBBER_ARC_BOW_DEPTH,
  maxMarks: number = SCRUBBER_MAX_ARC_MARKS
): ScrubberArcMark[] {
  if (turnCount < 2) {
    return [];
  }
  const limit = Math.max(2, Math.floor(maxMarks));
  const count = Math.min(limit, turnCount);
  const mappedAnchor = turnCount <= limit ?
    Math.max(0, Math.min(count - 1, Math.round(anchorIndex))) :
    scrubberIndexForRatio(scrubberRatioForIndex(anchorIndex, turnCount), count);
  const maxAbsDy = Math.max(
    Math.abs((0 - mappedAnchor) * step),
    Math.abs(((count - 1) - mappedAnchor) * step),
    56
  );
  const marks: ScrubberArcMark[] = [];
  for (let i = 0; i < count; i++) {
    const dy = (i - mappedAnchor) * step;
    const point = scrubberAnchoredArcPoint(dy, maxAbsDy, bowDepth);
    const mark: ScrubberArcMark = {
      index: i,
      ratio: i / (count - 1),
      bowX: point.bowX,
      dy: point.dy,
      angleDeg: point.angleDeg,
      isTurn: true
    };
    marks.push(mark);
  }
  return marks;
}

export function scrubberArcHalfSpan(turnCount: number, maxAvailableHeight: number = 0): number {
  let desired = 112;
  if (turnCount <= 2) {
    desired = 56;
  } else if (turnCount === 3) {
    desired = 76;
  } else if (turnCount <= 6) {
    desired = 96;
  }
  if (maxAvailableHeight > 0) {
    const capped = Math.max(44, Math.floor((maxAvailableHeight - 56) / 2));
    return Math.min(desired, capped);
  }
  return desired;
}

export function scrubberArcPoint(
  ratio: number,
  halfSpan: number,
  bowDepth: number = SCRUBBER_ARC_BOW_DEPTH
): ScrubberArcPoint {
  const safeRatio = Number.isFinite(ratio) ? Math.max(0, Math.min(1, ratio)) : 0.5;
  const h = Math.max(1, halfSpan);
  const s = Math.max(1, Math.min(h * 0.65, bowDepth));
  const radius = (h * h + s * s) / (2 * s);
  const thetaMax = Math.asin(Math.min(1, h / radius));
  const theta = (safeRatio * 2 - 1) * thetaMax;
  const bowX = radius * (Math.cos(theta) - Math.cos(thetaMax));
  const dy = radius * Math.sin(theta);
  const angleDeg = (theta * 180) / Math.PI;
  return { bowX, dy, angleDeg };
}

export function sampleScrubberArcMarks(
  turnCount: number,
  halfSpan: number,
  bowDepth: number = SCRUBBER_ARC_BOW_DEPTH,
  maxMarks: number = SCRUBBER_MAX_ARC_MARKS
): ScrubberArcMark[] {
  if (turnCount < 2) {
    return [];
  }
  // One mark per conversation turn (capped only if extremely long to prevent overlap).
  const limit = Math.max(2, Math.floor(maxMarks));
  const count = Math.min(limit, turnCount);
  const marks: ScrubberArcMark[] = [];
  for (let i = 0; i < count; i++) {
    const ratio = i / (count - 1);
    const point = scrubberArcPoint(ratio, halfSpan, bowDepth);
    const mark: ScrubberArcMark = {
      index: i,
      ratio,
      bowX: point.bowX,
      dy: point.dy,
      angleDeg: point.angleDeg,
      isTurn: true
    };
    marks.push(mark);
  }
  return marks;
}

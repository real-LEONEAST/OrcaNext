import type { RuntimeRpc } from '../../rpc/RuntimeRpc';
import { BotAttachmentFile, extractBotItemAttachments, uniqueBotFiles } from '../../rpc/BotItemAttachments';
import {
  BotItem, BotItemAsk, BotItemComment, BotItemDecision, BotItemDecisionReply,
  BotItemEvent, BotItemImage, BotItemPage, decisionHeading, formatDecisionAnswer, formatDecisionLines, itemEventNumber,
  ITEM_COMMENT_ID, ITEM_COMMENT_SKIPPED, ITEM_QUESTION_ID
} from '../../rpc/BotRpc';

export interface BotQuestionSnapshot {
  readonly question: string;
  readonly multi?: boolean;
  readonly replies: readonly Readonly<BotItemDecisionReply>[];
}

export interface BotDecisionSet {
  readonly uid: string;
  readonly eventId: string;
  readonly context: string;
  readonly images?: readonly Readonly<BotItemImage>[];
  readonly files?: readonly Readonly<BotAttachmentFile>[];
  readonly decisions: readonly BotQuestionSnapshot[];
  // Indices into the original ask, including when only one question remains.
  readonly open: readonly number[];
}

export function validAskId(value: string): boolean {
  return typeof value === 'string' && !!value && value.trim() === value && !/[\x00-\x1f\x7f]/.test(value);
}

// Keep ArkTS's readonly element types when checking untrusted arrays at runtime.
function isList<T>(values: readonly T[]): boolean {
  return Array.isArray(values);
}

function validDecisions(decisions: readonly BotQuestionSnapshot[]): boolean {
  if (!isList(decisions) || !decisions.length || decisions.length > 5) return false;
  const prompts = new Set<string>();
  for (const decision of decisions) {
    if (typeof decision?.question !== 'string' || !decision.question.trim() || prompts.has(decision.question.trim()) ||
      (decision.multi !== undefined && typeof decision.multi !== 'boolean') ||
      !isList(decision.replies) || decision.replies.length > 8) return false;
    prompts.add(decision.question.trim());
    const labels = new Set<string>();
    for (const reply of decision.replies) {
      if (typeof reply?.label !== 'string' || !reply.label.trim() || labels.has(reply.label.trim()) ||
        (reply.detail !== undefined && typeof reply.detail !== 'string') ||
        (reply.recommended !== undefined && typeof reply.recommended !== 'boolean')) return false;
      labels.add(reply.label.trim());
    }
  }
  return true;
}

export function validDecisionSet(ask?: BotDecisionSet): boolean {
  if (!ask || !validAskId(ask.uid) || !validAskId(ask.eventId) || typeof ask.context !== 'string' ||
    !validDecisions(ask.decisions) || !isList(ask.open) || !ask.open.length ||
    ask.open.length > ask.decisions.length || new Set(ask.open).size !== ask.open.length) return false;
  for (const index of ask.open) {
    if (!Number.isInteger(index) || index < 0 || index >= ask.decisions.length) return false;
  }
  return true;
}

// Own every nested value. No observable state or mutable RPC objects belong in a card snapshot.
export function decisionSnapshot(ask?: BotDecisionSet): BotDecisionSet | undefined {
  if (!ask || !validDecisionSet(ask)) return undefined;
  const decisions = ask.decisions.map((decision): BotItemDecision => {
    const replies = decision.replies.map((reply): BotItemDecisionReply => {
      const copy: BotItemDecisionReply = { label: reply.label };
      if (reply.detail !== undefined) copy.detail = reply.detail;
      if (reply.recommended !== undefined) copy.recommended = reply.recommended;
      return copy;
    });
    const copy: BotItemDecision = { question: decision.question, replies };
    if (decision.multi !== undefined) copy.multi = decision.multi;
    return copy;
  });
  const files = ask.files && isList(ask.files) ? ask.files.filter(file => typeof file?.path === 'string' &&
    typeof file.name === 'string' && typeof file.isPasteText === 'boolean').map((file): BotAttachmentFile =>
    ({ path: file.path, name: file.name, isPasteText: file.isPasteText })) : undefined;
  const images = ask.images && isList(ask.images) ? ask.images.filter(image => typeof image?.path === 'string' &&
    typeof image.name === 'string').map((image): BotItemImage => {
    const copy: BotItemImage = { path: image.path, name: image.name };
    if (Number.isSafeInteger(image.bytes)) copy.bytes = image.bytes;
    return copy;
  }) : undefined;
  return { uid: ask.uid, eventId: ask.eventId, context: ask.context, decisions, open: ask.open.slice(), files, images };
}

export function fromAsk(ask: BotItemAsk): BotItemDecision[] {
  if ((ask.context !== undefined && typeof ask.context !== 'string') || !Array.isArray(ask.questions) ||
    !ask.questions.length || ask.questions.length > 5) {
    return [];
  }
  const decisions: BotItemDecision[] = [];
  for (const question of ask.questions) {
    if (typeof question?.prompt !== 'string' || !question.prompt.trim() || !Array.isArray(question.options) ||
      question.options.length > 8 || (question.multi !== undefined && typeof question.multi !== 'boolean') ||
      question.options.some(option => typeof option?.label !== 'string') ||
      (question.recommended !== undefined && (!Number.isInteger(question.recommended) ||
        question.recommended < 0 || question.recommended >= question.options.length))) {
      return [];
    }
    const replies = question.options.map((option, index): BotItemDecisionReply => ({
      label: option.label.trim(), detail: option.detail, recommended: question.recommended === index
    }));
    decisions.push({ question: question.prompt.trim(), multi: question.multi === true, replies });
  }
  return validDecisions(decisions) ? decisions : [];
}

function startAsk(uid: string, eventId: string, context: string, decisions: BotItemDecision[]): BotDecisionSet {
  return { uid, eventId, context, decisions, open: decisions.map((decision, index) => index) };
}

// owner.show retains the complete plain-text fallback. Remove only the exact
// suffix that the host would serialize, never a substring of the author's prose.
export function summaryContext(text: string, gist: string, decisions: BotItemDecision[]): string {
  const suffix = decisions.map((decision, index) => {
    const head = (decisions.length > 1 ? (index + 1).toString() + '. ' : '') + decision.question;
    return [head].concat(decision.replies.map(reply => '   - ' + reply.label +
      (reply.recommended ? ' (recommended)' : '') + (reply.detail ? ': ' + reply.detail : ''))).join('\n');
  }).join('\n\n');
  if (text === suffix) return '';
  if (text.endsWith('\n\n' + suffix)) return text.slice(0, -suffix.length - 2);
  // Some older summaries carry just a body. Keep that body, but never print
  // a partially matched rendering of the prompts above the real controls.
  const containsPrompt = (value: string): boolean => decisions.some(decision => value.includes(decision.question));
  if (text && !containsPrompt(text)) return text;
  return containsPrompt(gist) ? '' : gist;
}

function summaryAsk(item: BotItem, covered: boolean): BotDecisionSet | undefined {
  const question = item.question;
  if (!question || !validAskId(question.eventId) ||
    (question.text !== undefined && typeof question.text !== 'string') ||
    (question.gist !== undefined && typeof question.gist !== 'string') ||
    (question.partiallyAnswered !== undefined && typeof question.partiallyAnswered !== 'boolean') ||
    (question.decisions !== undefined && !validDecisions(question.decisions)) ||
    (item.waitingAsk && item.waitingAsk !== question.eventId)) {
    return undefined;
  }
  if (question.decisions?.length) {
    return !covered && item.status === 'needs_you' ?
      startAsk(item.uid, question.eventId,
        summaryContext(question.text ?? '', question.gist ?? '', question.decisions), question.decisions) : undefined;
  }
  // Free text is deliberately never parsed into options.
  const prompt = question.text?.trim() || question.gist?.trim();
  return prompt && !item.waitingAsk ? startAsk(item.uid, question.eventId, '', [{ question: prompt, replies: [] }]) :
    undefined;
}

// Match structured slots first. Older hosts sent headed lines or a bare answer in order.
function answerIndices(ask: BotDecisionSet, event: BotItemEvent, knownHeads: Set<string>): number[] {
  const data = event.data;
  if (data.answers === ask.eventId && Array.isArray(data.decisions)) {
    const indices: number[] = [];
    data.decisions.forEach((slot, index) => {
      if (slot && typeof slot === 'object') {
        indices.push(index);
      }
    });
    return indices;
  }
  const text = typeof data.text === 'string' ? data.text.trim() : '';
  if (!text) {
    return [];
  }
  const heads = ask.decisions.map(decision => decisionHeading(decision.question) + ' →');
  const matched: number[] = [];
  const used = new Set<number>();
  let headed = false;
  for (const line of text.split('\n')) {
    const value = line.trim();
    let index = -1;
    for (let i = 0; i < heads.length; i++) {
      if (!used.has(i) && value.startsWith(heads[i]) && (index < 0 || heads[i].length > heads[index].length)) {
        index = i;
      }
    }
    if (index >= 0) {
      headed = true;
      used.add(index);
      if (value.slice(heads[index].length).trim()) {
        matched.push(index);
      }
    } else if (Array.from(knownHeads).some(head => value.startsWith(head))) {
      headed = true;
    }
  }
  return headed ? matched : ask.open.slice(0, 1);
}

export function botItemDecisions(item: BotItem, events: BotItemEvent[] = []): BotDecisionSet | undefined {
  if (!validAskId(item.uid) || (item.waitingAsk !== undefined && !validAskId(item.waitingAsk)) ||
    item.status === 'done' || item.status === 'canceled') {
    return undefined;
  }
  const target = item.waitingAsk || item.question?.eventId;
  const covered = events.some(event => event.id === target);
  let active = summaryAsk(item, covered);
  const knownHeads = new Set<string>();
  for (const event of events) {
    if (!validAskId(event.id)) continue;
    const data = event.data;
    const older = !!target && itemEventNumber(event.id) < itemEventNumber(target);
    if (event.kind === 'commented' && event.actor.kind !== 'owner' && data.ask) {
      const decisions = fromAsk(data.ask);
      if (decisions.length) {
        decisions.forEach(decision => knownHeads.add(decisionHeading(decision.question) + ' →'));
        if (!older) {
          active = startAsk(item.uid, event.id, data.ask.context ??
            summaryContext(typeof data.text === 'string' ? data.text : '', '', decisions), decisions);
        }
      } else if (!older) {
        // A malformed replacement is never evidence that the prior ask is still open.
        active = undefined;
      }
    } else if (active && !older) {
      if (event.kind === 'status' && data.to !== 'needs_you' &&
        (data.cause !== 'answer' || data.to === 'done' || data.to === 'canceled')) {
        active = undefined;
      } else if (event.kind === 'commented' && event.actor.kind === 'owner' && !data.plain &&
        (!data.answers || data.answers === active.eventId)) {
        if (data.answers === active.eventId && data.skipped?.length) {
          // The host ends the entire ask when the owner explicitly skips its remaining questions.
          active = undefined;
        } else {
          const answered = answerIndices(active, event, knownHeads);
          active = { uid: active.uid, eventId: active.eventId, context: active.context, decisions: active.decisions,
            open: active.open.filter(index => !answered.includes(index)) };
        }
      }
    }
  }
  if (!active?.open.length) {
    return undefined;
  }
  const id = active.eventId;
  const data = events.find(event => event.id === id)?.data;
  const question = item.question?.eventId === id ? item.question : undefined;
  const images = data?.images ?? question?.images;
  const context = extractBotItemAttachments(active.context);
  const files = uniqueBotFiles([context, extractBotItemAttachments(typeof data?.text === 'string' ? data.text : ''),
    extractBotItemAttachments(typeof question?.text === 'string' ? question.text : '')].concat(active.decisions.map(decision =>
      extractBotItemAttachments(decision.question))));
  return decisionSnapshot({ uid: active.uid, eventId: id, context: context.cleanText, images, files,
    decisions: active.decisions, open: active.open });
}

// A covered summary is evidence for display only. Keep it out of the live
// session, draft state and sender, even if the next read returns the same data.
export function decisionPreview(item: BotItem, events: BotItemEvent[]): BotDecisionSet | undefined {
  const question = item.question;
  if (!question?.decisions?.length || question.partiallyAnswered || !summaryAsk(item, false)) return undefined;
  const index = events.findIndex(event => event.id === question.eventId);
  const event = events[index];
  if (event && (event.kind !== 'commented' || event.actor.kind === 'owner' ||
    (event.data.ask && fromAsk(event.data.ask).length))) return undefined;
  for (let i = index + 1; i < events.length; i++) {
    const next = events[i];
    if (index < 0 && itemEventNumber(next.id) > 0 && itemEventNumber(next.id) < itemEventNumber(question.eventId)) continue;
    if (next.data.ask || next.data.answers || next.data.cause === 'answer' ||
      (next.kind === 'status' && next.data.to !== 'needs_you') ||
      (next.kind === 'commented' && next.actor.kind === 'owner' && !next.data.plain)) return undefined;
  }
  const summary = botItemDecisions(item);
  if (!summary) return undefined;
  const context = event?.data.ask?.context;
  const body = extractBotItemAttachments(typeof context === 'string' ? context : summary.context);
  return decisionSnapshot({ uid: summary.uid, eventId: summary.eventId, context: body.cleanText,
    decisions: summary.decisions, open: summary.open, images: event?.data.images ?? summary.images,
    files: uniqueBotFiles([body, { cleanText: '', files: summary.files?.slice() ?? [] }]) });
}

export function needsDecisionHistory(item: BotItem): boolean {
  if (item.status === 'done' || item.status === 'canceled') {
    return false;
  }
  if (!item.question) return !!item.waitingAsk;
  return !!item.question.partiallyAnswered || !item.question.decisions?.length || !summaryAsk(item, false);
}

function uniqueEvents(events: BotItemEvent[], seen: Set<string>): BotItemEvent[] {
  return events.filter(event => {
    if (seen.has(event.id)) return false;
    seen.add(event.id);
    return true;
  });
}

export function mergeBotItemPage(current: BotItemPage, earlier: BotItemPage): BotItemPage {
  const seen = new Set<string>();
  const latest = uniqueEvents(current.events, seen);
  const older = uniqueEvents(earlier.events, seen);
  return { item: current.item, events: older.concat(latest), earlierCursor: earlier.earlierCursor };
}

// A bounded retry after "earlier" fetches the head again. Keep the loaded
// prefix only when both pages share a boundary. Never fill a gap by guessing.
export function retainEarlierEvents(head: BotItemPage, loaded?: BotItemPage): BotItemPage {
  if (!loaded || !head.earlierCursor || !head.events.length || loaded.item.uid !== head.item.uid ||
    loaded.item.owner.botId !== head.item.owner.botId) return head;
  const boundary = loaded.events.findIndex(event => event.id === head.events[0].id);
  if (boundary <= 0) return head;
  return mergeBotItemPage(head, { item: loaded.item, events: loaded.events.slice(0, boundary),
    earlierCursor: loaded.earlierCursor });
}

// De-duplicate the first page too. Replaying a bare legacy answer twice can close the wrong slot.
function firstPage(result: BotItemPage): BotItemPage {
  const events = uniqueEvents(result.events, new Set<string>());
  if (events.length === result.events.length) return result;
  return { item: result.item, events, earlierCursor: result.earlierCursor };
}

// The snapshot and newer events belong to the first read. Never replace them with an older page.
export async function readDecisionPage(uid: string, botId: string,
  read: (before: string | undefined, item: string) => Promise<BotItemPage>, current: () => boolean,
  previous?: BotItemPage): Promise<BotItemPage | undefined> {
  const byNumber = /^[1-9]\d*$/.test(uid);
  if (!uid || !botId || (byNumber && !Number.isSafeInteger(Number(uid))) || (previous && (previous.item.owner.botId !== botId ||
    (byNumber ? previous.item.number !== Number(uid) : previous.item.uid !== uid)))) {
    return undefined;
  }
  let page = previous;
  let cursor = previous?.earlierCursor;
  const visited = new Set<string>();
  do {
    const result = await read(cursor, page?.item.uid ?? uid);
    const item = result.item;
    if (!current() || typeof item?.uid !== 'string' || !item.uid || item.uid.trim() !== item.uid ||
      item.owner?.botId !== botId ||
      (byNumber && item.number !== Number(uid)) || (page ? item.uid !== page.item.uid : !byNumber && item.uid !== uid)) {
      return undefined;
    }
    page = page ? mergeBotItemPage(page, result) : firstPage(result);
    const target = page.item.waitingAsk || page.item.question?.eventId;
    cursor = page.earlierCursor;
    if (!target || !cursor || page.events.some(event => event.id === target) ||
      page.item.status === 'done' || page.item.status === 'canceled') {
      break;
    }
    if (visited.has(cursor)) {
      page.earlierCursor = undefined;
      break;
    }
    visited.add(cursor);
  } while (current());
  return page;
}

export function isRiskyReply(label: string): boolean {
  const text = label.trim();
  return /^(删除|拒绝|取消|放弃|阻止)/.test(text) || /^(delete|remove|cancel|decline|reject|deny|abort)\b/i.test(text);
}

export interface BotDecisionDraft {
  key: string;
  labels: string[];
  other?: string;
  skipped?: boolean;
}

export function decisionDraftKey(host: string, ask: BotDecisionSet, index: number): string {
  return JSON.stringify([host, ask.uid, ask.eventId, index]);
}

export function decisionDraft(host: string, ask: BotDecisionSet, index: number,
  drafts: BotDecisionDraft[]): BotDecisionDraft {
  const key = decisionDraftKey(host, ask, index);
  return drafts.find(draft => draft.key === key) ?? { key, labels: [] };
}

export function pickDecision(draft: BotDecisionDraft, decision: BotItemDecision, label: string): BotDecisionDraft {
  const labels = draft.labels.includes(label) ? draft.labels.filter(value => value !== label) :
    decision.multi ? draft.labels.concat(label) : [label];
  return { key: draft.key, labels, other: decision.multi ? draft.other : undefined };
}

export function typeDecision(draft: BotDecisionDraft, decision: BotItemDecision, other?: string): BotDecisionDraft {
  return { key: draft.key, labels: decision.multi ? draft.labels : [], other };
}

export interface BotDecisionSubmission {
  text: string;
  skipped: number[];
  answered: number;
}

export function decisionSubmission(host: string, ask: BotDecisionSet | undefined,
  drafts: BotDecisionDraft[]): BotDecisionSubmission {
  if (!ask || !validDecisionSet(ask)) return { text: '', skipped: [], answered: 0 };
  const decisions = ask.decisions.map((entry): BotItemDecision =>
    ({ question: entry.question, replies: entry.replies.slice(), multi: entry.multi }));
  const lines = decisions.map(() => '');
  const skipped: number[] = [];
  for (const index of ask.open) {
    const draft = decisionDraft(host, ask, index, drafts);
    if (draft.skipped) {
      skipped.push(index);
      continue;
    }
    const decision = decisions[index];
    const labels = draft.labels.filter(label => decision.replies.some(reply => reply.label === label));
    lines[index] = formatDecisionAnswer(decision, labels.concat(draft.other ?? ''), ask.decisions.length > 1);
  }
  return { text: formatDecisionLines(decisions, lines), skipped, answered: lines.filter(line => !!line).length };
}

export function canSkipDecision(caps: string[]): boolean {
  return caps.includes(ITEM_QUESTION_ID) && caps.includes(ITEM_COMMENT_SKIPPED);
}

export function answeredCount(ask: BotDecisionSet, submission: BotDecisionSubmission): number {
  return ask.decisions.length - ask.open.length + submission.answered;
}

export function canSendDecision(ask: BotDecisionSet | undefined, submission: BotDecisionSubmission, caps: string[]): boolean {
  return !!ask && validDecisionSet(ask) && submission.answered > 0 && !!submission.text && submission.text.length <= 8000 &&
    submission.answered + submission.skipped.length === ask.open.length &&
    (!submission.skipped.length || canSkipDecision(caps));
}

export function sameQuestions(ask: BotDecisionSet, fresh: BotDecisionSet): boolean {
  return fresh.uid === ask.uid && fresh.eventId === ask.eventId &&
    fresh.decisions.length === ask.decisions.length && fresh.decisions.every((decision, index) => {
      const original = ask.decisions[index];
      return decision.question === original.question && !!decision.multi === !!original.multi &&
        decision.replies.length === original.replies.length && decision.replies.every((reply, slot) => {
          const old = original.replies[slot];
          return reply.label === old.label && (reply.detail ?? '') === (old.detail ?? '') &&
            !!reply.recommended === !!old.recommended;
        });
    });
}

export function sameDecision(ask: BotDecisionSet | undefined, fresh?: BotDecisionSet): boolean {
  return !!ask && !!fresh && validDecisionSet(ask) && validDecisionSet(fresh) &&
    fresh.open.join() === ask.open.join() && sameQuestions(ask, fresh);
}

export class BotDecisionSender {
  private pending = new Map<string, BotItemComment>();
  private sending = new Set<string>();
  private sent = new Set<string>();

  async send(host: string, ask: BotDecisionSet, drafts: BotDecisionDraft[], caps: string[],
    latest: () => Promise<BotDecisionSet | undefined>, rpc: RuntimeRpc,
    current: () => boolean = () => true): Promise<string> {
    if (!validDecisionSet(ask)) return 'ignored';
    const key = JSON.stringify([host, ask.uid, ask.eventId]);
    const submission = decisionSubmission(host, ask, drafts);
    if (this.sending.has(key) || this.sent.has(key) || !canSendDecision(ask, submission, caps)) {
      return 'ignored';
    }
    this.sending.add(key);
    try {
      const fresh = await latest();
      if (!current() || !sameDecision(ask, fresh)) {
        return 'changed';
      }
      const questionId = caps.includes(ITEM_QUESTION_ID) ? ask.eventId : undefined;
      const stable = caps.includes(ITEM_COMMENT_ID);
      let request = this.pending.get(key);
      if (!request || !!request.requestId !== stable || request.text !== submission.text || request.questionId !== questionId ||
        (request.skipped ?? []).join() !== submission.skipped.join()) {
        request = rpc.prepareBotItemComment(ask.uid, submission.text, stable, questionId);
        if (submission.skipped.length) {
          request.skipped = submission.skipped;
        }
        this.pending.set(key, request);
      }
      const result = await rpc.commentOnBotItem(request);
      if (!result?.eventId?.trim()) {
        return 'unconfirmed';
      }
      this.pending.delete(key);
      this.sent.add(key);
      return 'sent';
    } finally {
      this.sending.delete(key);
    }
  }
}

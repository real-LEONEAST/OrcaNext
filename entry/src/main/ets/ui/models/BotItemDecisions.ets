import type { RuntimeRpc } from '../../rpc/RuntimeRpc';
import { BotAttachmentFile, extractBotItemAttachments, uniqueBotFiles } from '../../rpc/BotItemAttachments';
import {
  BotItem, BotItemAsk, BotItemComment, BotItemDecision, BotItemDecisionReply,
  BotItemEvent, BotItemImage, BotItemPage, decisionHeading, formatDecisionAnswer, formatDecisionLines, itemEventNumber,
  ITEM_COMMENT_ID, ITEM_COMMENT_SKIPPED, ITEM_QUESTION_ID
} from '../../rpc/BotRpc';

export interface BotDecisionSet {
  uid: string;
  eventId: string;
  context: string;
  images?: BotItemImage[];
  files?: BotAttachmentFile[];
  decisions: BotItemDecision[];
  // Indices into the original ask, including when only one question remains.
  open: number[];
}

function fromAsk(ask: BotItemAsk): BotItemDecision[] {
  if (!Array.isArray(ask.questions) || !ask.questions.length || ask.questions.length > 5) {
    return [];
  }
  const decisions: BotItemDecision[] = [];
  for (const question of ask.questions) {
    if (typeof question?.prompt !== 'string' || !question.prompt.trim() || !Array.isArray(question.options) ||
      question.options.length > 8 || question.options.some(option => typeof option?.label !== 'string' || !option.label.trim()) ||
      (question.recommended !== undefined && (!Number.isInteger(question.recommended) ||
        question.recommended < 0 || question.recommended >= question.options.length))) {
      return [];
    }
    const replies = question.options.map((option, index): BotItemDecisionReply => ({
      label: option.label.trim(), detail: option.detail, recommended: question.recommended === index
    }));
    if (new Set(replies.map(reply => reply.label)).size !== replies.length ||
      decisions.some(decision => decision.question === question.prompt.trim())) {
      return [];
    }
    decisions.push({ question: question.prompt.trim(), multi: question.multi === true, replies });
  }
  return decisions;
}

function startAsk(uid: string, eventId: string, context: string, decisions: BotItemDecision[]): BotDecisionSet {
  return { uid, eventId, context, decisions, open: decisions.map((decision, index) => index) };
}

function summaryAsk(item: BotItem, covered: boolean): BotDecisionSet | undefined {
  const question = item.question;
  if (!question || (item.waitingAsk && item.waitingAsk !== question.eventId)) {
    return undefined;
  }
  if (question.decisions?.length) {
    return !covered && item.status === 'needs_you' ?
      startAsk(item.uid, question.eventId, question.text || '', question.decisions) : undefined;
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
  const text = data.text?.trim() ?? '';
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
  if (item.status === 'done' || item.status === 'canceled') {
    return undefined;
  }
  const target = item.waitingAsk || item.question?.eventId;
  const covered = events.some(event => event.id === target);
  let active = summaryAsk(item, covered);
  const knownHeads = new Set<string>();
  for (const event of events) {
    const data = event.data;
    const older = !!target && itemEventNumber(event.id) < itemEventNumber(target);
    if (event.kind === 'commented' && event.actor.kind !== 'owner' && data.ask) {
      const decisions = fromAsk(data.ask);
      if (decisions.length) {
        decisions.forEach(decision => knownHeads.add(decisionHeading(decision.question) + ' →'));
        if (!older) {
          active = startAsk(item.uid, event.id, data.ask.context ?? '', decisions);
        }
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
          active.open = active.open.filter(index => !answered.includes(index));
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
  active.images = data?.images ?? question?.images;
  const context = extractBotItemAttachments(active.context);
  active.context = context.cleanText;
  active.files = uniqueBotFiles([context, extractBotItemAttachments(data?.text ?? ''),
    extractBotItemAttachments(question?.text ?? '')].concat(active.decisions.map(decision =>
      extractBotItemAttachments(decision.question))));
  return active;
}

export function needsDecisionHistory(item: BotItem): boolean {
  if (item.status === 'done' || item.status === 'canceled') {
    return false;
  }
  return !!item.question?.partiallyAnswered || (!!item.waitingAsk &&
    (item.status !== 'needs_you' || item.waitingAsk !== item.question?.eventId || !item.question?.decisions?.length)) ||
    (item.status === 'needs_you' && !!item.question && !item.question.text && !item.question.decisions?.length);
}

export function mergeBotItemPage(current: BotItemPage, earlier: BotItemPage): BotItemPage {
  const seen = new Set(current.events.map(event => event.id));
  const older = earlier.events.filter(event => {
    if (seen.has(event.id)) {
      return false;
    }
    seen.add(event.id);
    return true;
  });
  return { item: current.item, events: older.concat(current.events), earlierCursor: earlier.earlierCursor };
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
    page = page ? mergeBotItemPage(page, result) : result;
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

export function decisionSubmission(host: string, ask: BotDecisionSet, drafts: BotDecisionDraft[]): BotDecisionSubmission {
  const lines = ask.decisions.map(() => '');
  const skipped: number[] = [];
  for (const index of ask.open) {
    const draft = decisionDraft(host, ask, index, drafts);
    if (draft.skipped) {
      skipped.push(index);
      continue;
    }
    const decision = ask.decisions[index];
    const labels = draft.labels.filter(label => decision.replies.some(reply => reply.label === label));
    lines[index] = formatDecisionAnswer(decision, labels.concat(draft.other ?? ''), ask.decisions.length > 1);
  }
  return { text: formatDecisionLines(ask.decisions, lines), skipped, answered: lines.filter(line => !!line).length };
}

export function canSkipDecision(caps: string[]): boolean {
  return caps.includes(ITEM_QUESTION_ID) && caps.includes(ITEM_COMMENT_SKIPPED);
}

export function answeredCount(ask: BotDecisionSet, submission: BotDecisionSubmission): number {
  return ask.decisions.length - ask.open.length + submission.answered;
}

export function canSendDecision(ask: BotDecisionSet, submission: BotDecisionSubmission, caps: string[]): boolean {
  return submission.answered > 0 && !!submission.text && submission.text.length <= 8000 &&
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

export function sameDecision(ask: BotDecisionSet, fresh?: BotDecisionSet): boolean {
  return !!fresh && fresh.open.join() === ask.open.join() && sameQuestions(ask, fresh);
}

export class BotDecisionSender {
  private pending = new Map<string, BotItemComment>();
  private sending = new Set<string>();
  private sent = new Set<string>();

  async send(host: string, ask: BotDecisionSet, drafts: BotDecisionDraft[], caps: string[],
    latest: () => Promise<BotDecisionSet | undefined>, rpc: RuntimeRpc,
    current: () => boolean = () => true): Promise<string> {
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

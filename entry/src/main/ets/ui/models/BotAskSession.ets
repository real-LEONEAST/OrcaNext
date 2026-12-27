import type { OrcaClientService } from '../../app/OrcaClientService';
import { BotItemSummary, pendingItemQuestion } from '../../rpc/BotItemMail';
import { BOTS_ITEMS, BotItem, BotItemEvent, itemEventNumber } from '../../rpc/BotRpc';
import type { RuntimeRpc } from '../../rpc/RuntimeRpc';
import { ConnectionState } from '../../session/HostSession';
import {
  BotDecisionDraft, BotDecisionSender, BotDecisionSet, botItemDecisions, decisionDraftKey, needsDecisionHistory,
  readDecisionPage, sameDecision, sameQuestions, validAskId, validDecisionSet
} from './BotItemDecisions';

// Cached mail retains questionId but never the original note entries.
export function canReadInlineAsk(summary: BotItemSummary, hostId: string, botId: string, sessionId: string,
  epoch: number, caps: string[], canAnswer: boolean, service?: OrcaClientService): boolean {
  if (!canAnswer || !hostId?.trim() || !botId?.trim() || !sessionId?.trim() || !Number.isSafeInteger(epoch) ||
    epoch <= 0 || !caps?.includes(BOTS_ITEMS) || (summary.ownerBotId !== undefined && summary.ownerBotId !== botId) ||
    !pendingItemQuestion(summary) || !summary.uid?.trim() || summary.uid.trim() !== summary.uid) {
    return false;
  }
  // Older live notes omit the owner or question ID. A read is scoped to the
  // current Bot, and readDecisionPage verifies the returned owner and UID.
  const comment = summary.entries?.some(entry => entry.event === 'commented' && entry.uid === summary.uid &&
    (summary.questionId ? entry.question?.id === summary.questionId :
      !entry.question?.id && !!summary.questionText &&
      (entry.question?.text === summary.questionText || entry.text === summary.questionText)));
  if (!comment) return false;
  const host = service?.getHostSnapshot(hostId);
  return host?.profile.hostId === hostId && host.state === ConnectionState.Connected && host.connectionEpoch === epoch;
}

// Use only the current server-side question, never an event ID inferred
// from a transport message. Legacy text must match the entire prompt set.
export function inlineAskMatches(summary: BotItemSummary, ask?: BotDecisionSet): boolean {
  if (!ask || !validDecisionSet(ask) || ask.uid !== summary.uid || !pendingItemQuestion(summary)) return false;
  if (summary.questionId) return ask.eventId === summary.questionId;
  const text = summary.questionText?.trim().replace(/\s+/g, ' ');
  return !!text && text === ask.decisions.map(decision => decision.question).join('\n').trim().replace(/\s+/g, ' ');
}

export function openAskSource(item: BotItem | undefined, onSourceChat: ((chatId: string) => void) | undefined,
  onDetails: () => void): void {
  const chatId = item?.chat?.id;
  if (chatId?.trim() && onSourceChat) {
    onSourceChat(chatId);
  } else {
    onDetails();
  }
}

// Reads from different views may finish out of order. Edits and receipts also advance the clock.
let revision = 0;
export function beginAskRead(): number {
  return ++revision;
}

@Observed
export class BotAskState {
  readonly hostId: string;
  readonly botId: string;
  readonly uid: string;
  ask?: BotDecisionSet = undefined;
  // Independent of the read/edit clock. A → B → A within one render still retires the first A.
  questionVersion: number = 0;
  drafts: BotDecisionDraft[] = [];
  busy: boolean = false;
  private stamp = 0;
  private lastEvent = 0;
  private closedId = '';
  private sender?: BotDecisionSender;

  constructor(hostId: string, botId: string, uid: string) {
    this.botId = botId;
    this.uid = uid;
    this.hostId = hostId;
  }

  update(ask: BotDecisionSet, draft: BotDecisionDraft): void {
    if (this.busy || !sameDecision(ask, this.ask) ||
      !ask.open.some(index => draft.key === decisionDraftKey(this.hostId, ask, index))) {
      return;
    }
    this.stamp = ++revision;
    this.drafts = this.drafts.filter(entry => entry.key !== draft.key).concat(draft);
  }

  // A list snapshot can omit the history needed to reconstruct a partial answer.
  // Only authoritative replacements, answers and closures retire existing drafts.
  reconcile(stamp: number, item: BotItem, next?: BotDecisionSet): BotDecisionSet | undefined {
    const last = itemEventNumber(item.lastEventId);
    if (next && (next.uid !== this.uid || !validDecisionSet(next))) return undefined;
    if (stamp < this.stamp || (last && last < this.lastEvent)) {
      return undefined;
    }
    const previous = this.ask;
    if (next && (this.closedId === next.eventId ||
      (previous && itemEventNumber(previous.eventId) > itemEventNumber(next.eventId)) ||
      (previous?.eventId === next.eventId && next.open.some(index => !previous.open.includes(index))))) {
      return undefined;
    }
    this.stamp = stamp;
    this.lastEvent = Math.max(this.lastEvent, last);
    if (!next) {
      this.close();
      return undefined;
    }
    // Preserve the snapshot identity (including focus and step) across an unchanged preflight.
    if (previous && JSON.stringify(previous) === JSON.stringify(next)) return previous;
    if (previous && !sameQuestions(previous, next)) {
      this.drafts = [];
      this.sender = undefined;
    } else if (previous) {
      this.drafts = this.drafts.filter(draft =>
        next.open.some(index => draft.key === decisionDraftKey(this.hostId, next, index)));
    }
    this.questionVersion++;
    this.ask = next;
    return next;
  }

  private close(): void {
    if (this.ask) {
      this.closedId = this.ask.eventId;
      this.ask = undefined;
      this.drafts = [];
      this.sender = undefined;
    }
  }

  async send(ask: BotDecisionSet, caps: string[], latest: () => Promise<BotDecisionSet | undefined>,
    rpc: RuntimeRpc, current: () => boolean): Promise<string> {
    if (this.busy || !current() || !caps.includes(BOTS_ITEMS) || !sameDecision(ask, this.ask)) {
      return 'ignored';
    }
    this.busy = true;
    try {
      this.sender = this.sender ?? new BotDecisionSender();
      const result = await this.sender.send(this.hostId, ask, this.drafts, caps, latest, rpc,
        () => current() && sameDecision(ask, this.ask));
      if (result === 'sent' && this.ask?.eventId === ask.eventId) {
        this.stamp = ++revision;
        this.close();
      }
      return result;
    } finally {
      this.busy = false;
    }
  }
}

export interface BotAskCard {
  readonly key: string;
  readonly ask: BotDecisionSet;
  readonly answers: BotAskState;
}

// A ForEach captures this local value once. Never re-evaluate a live state.ask as a child prop.
export function askCards(answers: BotAskState | undefined, hostId: string, botId: string, uid?: string): BotAskCard[] {
  const ask = answers?.ask;
  if (!answers || !ask || answers.hostId !== hostId || answers.botId !== botId ||
    answers.uid !== uid || ask.uid !== uid || !validDecisionSet(ask)) return [];
  const key = JSON.stringify([hostId, botId, uid, ask.eventId, answers.questionVersion, ask.open]);
  return [{ key, ask, answers }];
}

export interface BotAskRead {
  item: BotItem;
  ask?: BotDecisionSet;
}

export class BotAskSession {
  readonly hostId: string;
  readonly botId: string;
  private readonly states = new Map<string, BotAskState>();

  constructor(hostId: string, botId: string) {
    this.hostId = hostId;
    this.botId = botId;
  }

  state(uid: string): BotAskState {
    let state = this.states.get(uid);
    if (!state) {
      state = new BotAskState(this.hostId, this.botId, uid);
      this.states.set(uid, state);
    }
    return state;
  }

  accept(stamp: number, item: BotItem, events?: BotItemEvent[]): BotDecisionSet | undefined {
    if (!validAskId(item.uid) || item.owner?.botId !== this.botId) {
      return undefined;
    }
    const target = item.waitingAsk || item.question?.eventId;
    if (item.status === 'done' || item.status === 'canceled' || (!target && item.question === null && !item.waitingAsk)) {
      this.states.get(item.uid)?.reconcile(stamp, item);
      return undefined;
    }
    if (!validAskId(target ?? '') || (!item.waitingAsk && item.status !== 'needs_you')) return undefined;
    const event = events?.find(entry => entry.id === target);
    if ((needsDecisionHistory(item) && !event) || (event && (event.kind !== 'commented' || event.actor.kind === 'owner'))) {
      return undefined;
    }
    const ask = botItemDecisions(item, events);
    // Missing or malformed question data is not a receipt. Only retire an ask
    // when a valid question was actually resolved by the subsequent history.
    if (ask ? ask.eventId !== target : !botItemDecisions(item, event ? [event] : [])) {
      return undefined;
    }
    return this.state(item.uid).reconcile(stamp, item, ask);
  }

  async read(uid: string, rpc: RuntimeRpc, current: () => boolean): Promise<BotAskRead | undefined> {
    const stamp = beginAskRead();
    if (!current()) return undefined;
    const page = await readDecisionPage(uid, this.botId, (before, id) => rpc.readBotItem(id, before, this.botId), current);
    if (!page || page.item.uid !== uid || !current()) return undefined;
    return { item: page.item, ask: this.accept(stamp, page.item, page.events) };
  }

  send(ask: BotDecisionSet, caps: string[], rpc: RuntimeRpc, current: () => boolean): Promise<string> {
    if (!validDecisionSet(ask)) return Promise.resolve('ignored');
    return this.state(ask.uid).send(ask, caps, async () => (await this.read(ask.uid, rpc, current))?.ask, rpc, current);
  }
}

const sessions = new Map<string, BotAskSession>();

export function botAskSession(hostId: string, botId: string): BotAskSession {
  const key = JSON.stringify([hostId, botId]);
  let session = sessions.get(key);
  if (!session) {
    session = new BotAskSession(hostId, botId);
    sessions.set(key, session);
  }
  return session;
}

import {
  canAnswerQuestions, ChatWorkState, CURRENT_REQUESTS, CurrentRequestsMarker, legacyQuestionAnswer,
  questionFields, QUESTION_ANSWERS, QuestionAnswer
} from '../../rpc/AgentControl';
import { GroupMember, uniqueGroupMembers } from '../../rpc/BotGroupsRpc';
import { RpcError } from '../../rpc/RpcConnection';
import type { ChatEvent, ChatHistory, ChatItem, RuntimeRpc } from '../../rpc/RuntimeRpc';
import type { SessionSubscription } from '../../session/HostSession';
import { legacyPendingPrompts } from './ChatActions';
import { ChatTimeline } from './ChatTimeline';

export interface GroupPrompt {
  key: string;
  botId: string;
  sessionId: string;
  item: ChatItem;
}

class GroupPromptReader {
  readonly member: GroupMember;
  readonly generation: number;
  readonly timeline = new ChatTimeline();
  readonly settled = new Map<string, number>();
  epoch = '';
  epochGeneration = 0;
  work: ChatWorkState = {};
  marker?: CurrentRequestsMarker;
  requestItems?: ChatItem[];
  loadingMarker?: CurrentRequestsMarker;
  retryAt = 0;
  subscription?: SessionSubscription;

  constructor(member: GroupMember, generation: number) {
    this.generation = generation;
    this.member = { botId: member.botId, sessionId: member.sessionId };
  }
}

// A failed read can rebuild a feed without changing the page's room scope.
let nextFeedGeneration = 0;

// One feed per authoritative room, using its host's RuntimeRpc for every member read and answer.
export class BotGroupPrompts {
  private readonly rpc: RuntimeRpc;
  private readonly capabilities: string[];
  private readonly scope: string;
  private readonly changed: (prompts: GroupPrompt[]) => void;
  private readonly readers = new Map<string, GroupPromptReader>();
  private readonly feedGeneration = ++nextFeedGeneration;
  private generation = 0;

  constructor(rpc: RuntimeRpc, capabilities: string[], scope: string, changed: (prompts: GroupPrompt[]) => void) {
    this.rpc = rpc;
    this.capabilities = capabilities;
    this.scope = scope;
    this.changed = changed;
  }

  sync(members: GroupMember[]): void {
    if (!uniqueGroupMembers(members)) {
      this.close();
      return;
    }
    const known = new Map<string, GroupMember>();
    members.forEach(member => known.set(member.sessionId, member));
    let removed = false;
    this.readers.forEach((reader, sessionId) => {
      if (known.get(sessionId)?.botId !== reader.member.botId) {
        this.remove(reader);
        removed = true;
      }
    });
    if (removed) {
      this.publish();
    }
    known.forEach((member, sessionId) => {
      const reader = this.readers.get(sessionId);
      if (!reader || reader.retryAt > 0 && reader.retryAt <= Date.now()) {
        if (reader) {
          this.remove(reader);
        }
        const next = new GroupPromptReader(member, ++this.generation);
        this.readers.set(sessionId, next);
        this.open(next);
      } else if (reader.marker && !reader.requestItems && !reader.loadingMarker) {
        this.readRequests(reader, reader.marker);
      }
    });
  }

  close(): void {
    this.readers.forEach(reader => this.remove(reader));
    this.publish();
  }

  private current(reader: GroupPromptReader): boolean {
    return this.readers.get(reader.member.sessionId) === reader;
  }

  private remove(reader: GroupPromptReader): void {
    this.readers.delete(reader.member.sessionId);
    reader.subscription?.unsubscribe().catch(() => {});
  }

  private async open(reader: GroupPromptReader): Promise<void> {
    const sessionId = reader.member.sessionId;
    try {
      const result = await this.rpc.readChat({ sessionId, direction: 'tail', limit: 30 });
      if (!this.current(reader)) {
        return;
      }
      if (!this.reset(reader, result.page, result.fence)) {
        this.unavailable(reader);
        return;
      }
      const subscription = this.rpc.subscribeChat(sessionId, (event, error) => this.receive(reader, event, error),
        reader.timeline.liveCursor);
      if (this.current(reader) && reader.retryAt === 0) {
        reader.subscription = subscription;
        this.publish();
      } else {
        subscription.unsubscribe().catch(() => {});
      }
    } catch (_) {
      this.unavailable(reader);
    }
  }

  private reset(reader: GroupPromptReader, page?: ChatHistory, fence?: number): boolean {
    if (!page || page.sessionId !== reader.member.sessionId || !page.epoch || !Array.isArray(page.items)) {
      return false;
    }
    if (reader.epoch !== page.epoch) {
      reader.epochGeneration++;
      reader.settled.clear();
    }
    reader.epoch = page.epoch;
    reader.work = page;
    reader.marker = undefined;
    reader.requestItems = undefined;
    reader.loadingMarker = undefined;
    reader.timeline.reset(page, fence);
    return true;
  }

  private unavailable(reader: GroupPromptReader): void {
    if (this.current(reader)) {
      reader.retryAt = Date.now() + 15000;
      reader.marker = undefined;
      reader.subscription?.unsubscribe().catch(() => {});
      this.publish();
    }
  }

  private receive(reader: GroupPromptReader, event?: ChatEvent, error?: Error): void {
    if (!this.current(reader) || reader.retryAt > 0) {
      return;
    }
    if (error || event?.type === 'end') {
      this.unavailable(reader);
      return;
    }
    if (!event || event.sessionId && event.sessionId !== reader.member.sessionId) {
      return;
    }
    if (event.page) {
      if (!this.reset(reader, event.page, event.fence)) {
        return;
      }
    } else if (event.batch) {
      if (!reader.timeline.apply(event.batch, event.fence)) {
        return;
      }
    } else {
      reader.timeline.trackFence(event.fence);
    }
    if (event.actionablePromptIds !== undefined) {
      reader.work = { actionablePromptIds: event.actionablePromptIds };
    }
    const marker = event.currentRequests;
    const previous = reader.marker;
    if (marker?.sessionId === reader.member.sessionId && marker.contract === CURRENT_REQUESTS &&
      marker.epoch === reader.epoch && marker.version !== previous?.version &&
      (!previous || marker.publisher !== previous.publisher || marker.revision > previous.revision)) {
      reader.marker = marker;
      reader.requestItems = undefined;
      this.readRequests(reader, marker);
    }
    this.publish();
  }

  private async readRequests(reader: GroupPromptReader, marker: CurrentRequestsMarker): Promise<void> {
    const current = (): boolean => this.current(reader) && reader.marker === marker;
    reader.loadingMarker = marker;
    try {
      const snapshot = await this.rpc.readCurrentRequests(marker, current);
      if (snapshot && current() && snapshot.marker.epoch === reader.epoch &&
        snapshot.marker.sessionId === reader.member.sessionId) {
        reader.marker = snapshot.marker;
        reader.requestItems = snapshot.items;
        this.publish();
      }
    } catch (_) {
      // A failed read leaves this member's previous controls disabled until a fresh snapshot arrives.
    } finally {
      if (reader.loadingMarker === marker) {
        reader.loadingMarker = undefined;
      }
    }
  }

  private pending(reader: GroupPromptReader): ChatItem[] {
    if (!this.current(reader) || reader.retryAt > 0 || !Number.isSafeInteger(reader.timeline.fence) || reader.timeline.fence <= 0) {
      return [];
    }
    const items = reader.marker || this.capabilities.includes(CURRENT_REQUESTS) ? reader.requestItems ?? [] :
      legacyPendingPrompts(reader.timeline.ordered(), reader.work);
    // Older journals omit owner. If present it must agree with the authoritative session mapping.
    return items.filter(item => (item.body.owner?.botId === undefined || item.body.owner.botId === reader.member.botId) &&
      item.revision > (reader.settled.get(item.itemId) ?? 0) &&
      (reader.work.actionablePromptIds?.includes(item.itemId) ?? true));
  }

  private key(reader: GroupPromptReader, item: ChatItem): string {
    return JSON.stringify([this.scope, this.feedGeneration, reader.member.botId, reader.member.sessionId,
      reader.generation, reader.epoch, reader.epochGeneration, item.itemId, item.revision]);
  }

  private publish(): void {
    const prompts: GroupPrompt[] = [];
    this.readers.forEach(reader => {
      this.pending(reader).forEach(item => prompts.push({ key: this.key(reader, item), botId: reader.member.botId,
        sessionId: reader.member.sessionId, item }));
    });
    this.changed(prompts);
  }

  async respond(prompt: GroupPrompt, option?: string, answers?: QuestionAnswer[]): Promise<void> {
    const reader = this.readers.get(prompt.sessionId);
    if (!reader || reader.member.botId !== prompt.botId || reader.member.sessionId !== prompt.sessionId) {
      throw new RpcError('group_prompt_changed', 'Group request owner changed');
    }
    const item = this.pending(reader).find(row => this.key(reader, row) === prompt.key);
    if (!item) {
      throw new RpcError('group_prompt_changed', 'Group request changed');
    }
    const kind = item.body.kind;
    if (kind === 'approval' && (answers || !item.body.options?.some(choice => choice.id === option) ||
      item.body.subject && item.body.subject.kind !== 'plan') ||
      kind === 'question' && (option !== undefined || !answers || !canAnswerQuestions(questionFields(item.body), answers))) {
      throw new RpcError('invalid_argument', 'Invalid group request answer');
    }
    const structured = !!answers && this.capabilities.includes(QUESTION_ANSWERS);
    const selected = answers && !structured ? legacyQuestionAnswer(item.body, answers) : option;
    if (!structured && (!selected || selected.length > 1024)) {
      throw new RpcError('invalid_argument', 'Group request answer is too long');
    }
    // The same reader may receive a new journal while this RPC is in flight.
    // Capture the complete card identity, including feed, Bot and journal generation.
    const submitted = this.key(reader, item);
    const current = (): boolean => this.current(reader) && reader.retryAt === 0 && this.key(reader, item) === submitted;
    try {
      const result = await this.rpc.respondToPrompt(reader.member.sessionId, reader.timeline.fence, kind,
        item.itemId, item.revision, selected, structured ? answers : undefined);
      if (!current()) {
        return;
      }
      if (!result?.ok || result.value?.itemId !== item.itemId || result.value.revision < item.revision ||
        result.value.resolution?.state !== 'resolved') {
        throw new RpcError('group_prompt_changed', 'The host did not confirm the group request answer');
      }
      reader.timeline.trackFence(result.fence);
      reader.settled.set(item.itemId, item.revision);
      this.publish();
    } catch (error) {
      if (!current()) {
        return;
      }
      this.remove(reader);
      const next = new GroupPromptReader(reader.member, ++this.generation);
      this.readers.set(reader.member.sessionId, next);
      this.publish();
      this.open(next);
      throw error as Error;
    }
  }
}

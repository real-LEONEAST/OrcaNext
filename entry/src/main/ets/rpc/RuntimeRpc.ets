import { RandomSource } from '../crypto/Random';
import { sha256 } from '../crypto/vendor/noble/sha2';
import { toBase64, toHex, utf8 } from '../protocol/Bytes';
import { HostDescriptor } from '../protocol/PairingOffer';
import { ConnectionState, HostSession, SessionSubscription } from '../session/HostSession';
import { TransportType } from '../transport/Transport';
import { ChatContextUsage, ChatOptions, ChatOptionValues } from './ChatComposerOptions';
import { AgentActivityReply, AgentNotificationEvent, NotificationCatchup, NotificationCursor } from './AgentActivity';
import {
  AgentCatalog, AgentCreateFields, AgentCreateParams, AgentCreateReceipt, AgentCreateSupport, AgentMutationResult,
  CancelFields, CancelParams, ChatSubmissionState, ChatTurnScope, ChatWorkState, ContinueParams,
  ContinueResult, CurrentRequests, CurrentRequestsMarker, CurrentRequestsPiece, CurrentRequestsRead, CURRENT_REQUESTS,
  isPendingPrompt, MutationEnvelope, PromptFields, PromptOptionResponse, PromptParams, PromptReceipt, QuestionAnswer, QuestionResponse,
  TurnState, WorktreeCreateParams
} from './AgentControl';
import { RpcError } from './RpcConnection';

export interface RuntimeStatus {
  runtimeId: string;
  machineName?: string;
  graphStatus?: Object;
  capabilities?: string[];
  pairedDeviceId?: string;
  hostDescriptor?: HostDescriptor;
}

export interface Repo {
  id: string;
  displayName: string;
  path: string;
  kind?: string;
  hostId?: string;
}

export interface RepoList {
  repos: Repo[];
}

export interface Worktree {
  id: string;
  repoId: string;
  name?: string;
  displayName: string;
  path: string;
  branch?: string;
  isMainWorktree?: boolean;
  isArchived?: boolean;
  isUnread?: boolean;
  lastActivityAt?: number;
  createdAt?: number;
}

export interface WorktreeList {
  worktrees: Worktree[];
  totalCount: number;
  truncated: boolean;
}

export interface WorktreeCreateResult {
  worktree: Worktree;
}

interface CatalogRequest<T> {
  epoch: number;
  requestId: number;
  result: Promise<T>;
}

class CatalogReads<T> {
  private readonly pending = new Map<string, CatalogRequest<T>>();
  private readonly cache = new Map<string, T>();
  private nextRequestId = 0;

  cached(key: string): T | undefined {
    return this.cache.get(key);
  }

  read(key: string, session: HostSession, force: boolean, fetch: () => Promise<T>): Promise<T> {
    const epoch = session.connectionEpoch;
    if (session.state !== ConnectionState.Connected) {
      return Promise.reject(new RpcError('disconnected', 'RPC connection is unavailable'));
    }
    const previous = this.pending.get(key);
    if (!force && previous?.epoch === epoch) {
      return previous.result;
    }
    const requestId = ++this.nextRequestId;
    const current = (): boolean => this.pending.get(key)?.requestId === requestId;
    const result = fetch().then(value => {
      if (!current() || session.connectionEpoch !== epoch || session.state !== ConnectionState.Connected) {
        throw new RpcError('disconnected', 'Catalog read was superseded');
      }
      this.cache.set(key, value);
      return value;
    }).finally(() => {
      if (current()) {
        this.pending.delete(key);
      }
    });
    this.pending.set(key, { epoch, requestId, result });
    return result;
  }
}

export interface DesktopBot {
  id: string;
  name: string;
}

export interface DesktopBotList {
  bots: DesktopBot[];
  botsEnabled?: boolean;
}

export interface BotConversation {
  id: string;
  title: string | null;
  home: boolean;
  closed?: boolean;
}

export interface BotConversationList {
  chats: BotConversation[];
}

interface TabAgentStatus {
  state: string;
  agentType?: string;
  interrupted?: boolean;
}

export interface SessionTab {
  id: string;
  type: string;
  title: string;
  isActive: boolean;
  terminal?: string | null;
  parentTabId?: string;
  leafId?: string;
  sessionId?: string;
  replacesSessionId?: string;
  unreadAt?: number;
  agent?: string;
  launchAgent?: string;
  chatStatus?: TabAgentStatus;
  agentStatus?: TabAgentStatus | null;
  status?: string;
}

export interface SessionTabs {
  worktree: string;
  publicationEpoch: string;
  snapshotVersion: number;
  activeTabId: string | null;
  activeTabType: string | null;
  tabs: SessionTab[];
}

export interface SessionTabsEvent {
  type: string;
  worktree?: string;
  publicationEpoch?: string;
  snapshotVersion?: number;
  activeTabId?: string | null;
  activeTabType?: string | null;
  tabs?: SessionTab[];
}

export interface TerminalReadParams {
  terminal: string;
  cursor?: number;
  limit?: number;
  screen?: boolean;
}

interface TerminalRead {
  handle: string;
  tail: string[];
  truncated: boolean;
  nextCursor: string | null;
  source?: string;
}

export interface TerminalReadResult {
  terminal: TerminalRead;
}

export interface TerminalEvent {
  type: string;
  lines?: string[];
  chunk?: string;
  truncated?: boolean;
}

export interface TerminalSendParams {
  terminal: string;
  text?: string;
  enter?: boolean;
  interrupt?: boolean;
}

interface TerminalSendReceipt {
  handle: string;
  accepted: boolean;
  bytesWritten: number;
  refusedReason?: string;
}

export interface TerminalSendResult {
  send: TerminalSendReceipt;
}

export interface JournalCursor {
  epoch: string;
  sequence: number;
}

export interface ChatHistoryParams {
  sessionId: string;
  direction: string;
  cursor?: JournalCursor;
  limit?: number;
  fromSequence?: number;
}

export interface ChatContentFields {
  text?: string;
  path?: string;
  name?: string;
  title?: string;
  filename?: string;
  alt?: string;
  url?: string;
  state?: string;
  endedAs?: string;
  isError?: boolean;
  input?: Object | null;
  output?: Object | string | null;
  result?: Object | string | null;
  patch?: Object | string | null;
  detail?: Object | string | null;
  summary?: string;
}

export interface ChatTextBlock extends ChatContentFields {
  type: string;
}

interface ChatTurnContext extends TurnState {
  contextUsage?: ChatContextUsage;
}

interface ChatOrcaStop {
  cause: string;
}

export interface ChatItemBody extends ChatContentFields, PromptFields {
  kind: string;
  role?: string;
  blocks?: ChatTextBlock[];
  contextUsage?: ChatContextUsage;
  contextClear?: Object;
  turnLifecycle?: ChatTurnContext;
  turnId?: string;
  outcome?: string;
  orcaStop?: ChatOrcaStop;
}

export interface ChatItem {
  itemId: string;
  sequence: number;
  sequenceIndex?: number;
  revision: number;
  body: ChatItemBody;
  turnScope?: ChatTurnScope;
}

export interface ChatWindow {
  oldest: JournalCursor | null;
  newest: JournalCursor | null;
  nextCursor: JournalCursor;
}

export interface ChatHistory extends ChatWorkState {
  sessionId: string;
  epoch: string;
  fence?: number;
  items: ChatItem[];
  window: ChatWindow;
  liveCursor?: JournalCursor;
  hasOlder: boolean;
  hasNewer: boolean;
  submissions?: ChatSubmissionState[];
}

export interface ChatHistoryResult {
  ok: boolean;
  page: ChatHistory;
  reset?: string;
  fence?: number;
}

export interface ChatBatch {
  cursor: JournalCursor;
  items: ChatItem[];
  removedItemIds: string[];
  submissions?: ChatSubmissionState[];
}

export interface ChatEvent extends ChatWorkState {
  type: string;
  page?: ChatHistory;
  fence?: number;
  batch?: ChatBatch;
  reset?: string;
  contextUsage?: ChatContextUsage | null;
  currentRequests?: CurrentRequestsMarker;
}

interface ChatTextBody {
  blocks: ChatTextBlock[];
  kind: string;
  role: string;
}

interface ChatFields {
  body: ChatTextBody;
}

interface ChatFingerprint {
  fields: Object;
  method: string;
  sessionId: string;
}

export interface ChatSendParams {
  envelope: MutationEnvelope;
  body: ChatTextBody;
}

export interface ChatSendReceipt {
  clientMessageId?: string;
  submission?: Object;
}

export interface ChatSendRefusal {
  code: string;
}

export interface ChatSendResult {
  ok: boolean;
  value?: ChatSendReceipt;
  refusal?: ChatSendRefusal;
  replayed?: boolean;
  fence?: number;
  cursor?: JournalCursor;
}

interface ChatOptionFields {
  key: string;
  value: string;
}

interface ChatOptionParams extends ChatOptionFields {
  envelope: MutationEnvelope;
}

interface ChatOptionReceipt extends ChatOptionFields {
  options?: ChatOptionValues;
}

export interface ChatOptionResult {
  ok: boolean;
  value?: ChatOptionReceipt;
  refusal?: ChatSendRefusal;
  fence?: number;
}

interface ChatAttachmentStartParams {
  sessionId: string;
  name: string;
  byteLength: number;
}
interface ChatAttachmentUpload {
  uploadId: string;
}
interface ChatAttachmentAppendParams extends ChatAttachmentUpload {
  offset: number;
  contentBase64: string;
}
interface ChatAttachmentAppendReceipt {
  receivedBytes: number;
}
export interface UploadedChatAttachment {
  path: string;
  name: string;
  byteLength: number;
}

export const CHAT_ATTACHMENT_MAX_BYTES = 50 * 1024 * 1024;
const CHAT_ATTACHMENT_CHUNK_BYTES = 384 * 1024;

interface StatusParams { probe?: boolean }
interface WorktreeListParams { repo?: string; limit?: number }
interface WorktreeParams { worktree: string }
interface TabUnsubscribe { worktree: string; subscriptionId: string }
interface TerminalParams { terminal: string }
interface BotParams { botId: string }
interface TerminalUnsubscribe { subscriptionId: string; requestId: string }
interface ChatParams { sessionId: string; cursor?: JournalCursor }
interface ChatUnsubscribe { sessionId: string; subscriptionId: string }
interface AgentActivityParams { limit: number; afterSnapshotId: string | null }
interface AgentReadParams { paneKeys: string[]; read: boolean; upToTimestamp: number }
interface AgentReadResult { applied: boolean }
interface NotificationSubscribeParams { includeDesktopSuppressed: boolean }
interface NotificationGetMissedParams extends NotificationSubscribeParams { lastSeenSeq: number; epoch?: string }
interface NotificationUnsubscribeParams { subscriptionId: string }

function chatFileReference(path: string): string {
  if (!/[\s@"']/.test(path)) {
    return '@' + path;
  }
  if (!path.includes('"')) {
    return '@"' + path + '"';
  }
  if (!path.includes("'")) {
    return "@'" + path + "'";
  }
  return '@"' + path.replace(/"/g, '\\"') + '"';
}

export class RuntimeRpc {
  private readonly session: HostSession;
  private readonly random: RandomSource;
  private readonly repoReads = new CatalogReads<RepoList>();
  private readonly worktreeReads = new CatalogReads<WorktreeList>();

  constructor(session: HostSession, random: RandomSource) {
    this.session = session;
    this.random = random;
  }

  async status(probe: boolean = false): Promise<RuntimeStatus> {
    const params: StatusParams = { probe: probe ? true : undefined };
    return await this.session.call('status.get', params, probe ? 8000 : 15000) as RuntimeStatus;
  }

  async listRepos(): Promise<RepoList> {
    return await this.session.call('repo.list', undefined, this.readTimeout, false) as RepoList;
  }

  async listWorktrees(repo?: string, limit?: number): Promise<WorktreeList> {
    const params: WorktreeListParams = { repo, limit };
    return await this.session.call('worktree.list', params, this.readTimeout, false) as WorktreeList;
  }

  private get readTimeout(): number {
    return this.session.activeTransport === TransportType.RELAY ? 35000 : 20000;
  }

  cachedRepos(): RepoList | undefined {
    return this.repoReads.cached('');
  }

  cachedWorktrees(repo?: string): WorktreeList | undefined {
    return this.worktreeReads.cached(repo ?? '');
  }

  readRepos(force: boolean = false): Promise<RepoList> {
    return this.repoReads.read('', this.session, force, () => this.listRepos());
  }

  readWorktrees(repo?: string, force: boolean = false): Promise<WorktreeList> {
    return this.worktreeReads.read(repo ?? '', this.session, force, () => this.listWorktrees(repo));
  }

  async listBots(): Promise<DesktopBotList> {
    return await this.session.call('bots.list', undefined, this.readTimeout, false) as DesktopBotList;
  }

  async listBotConversations(botId: string): Promise<BotConversationList> {
    const params: BotParams = { botId };
    return await this.session.call('bots.chats', params, this.readTimeout, false) as BotConversationList;
  }

  async listTabs(worktree: string): Promise<SessionTabs> {
    const params: WorktreeParams = { worktree };
    return await this.session.call('session.tabs.list', params, this.readTimeout, false) as SessionTabs;
  }

  async agentCatalog(): Promise<AgentCatalog> {
    return await this.session.call('agentSession.agents', undefined, this.readTimeout, false) as AgentCatalog;
  }

  async readAgentCreateSupport(worktree: string, agent: string): Promise<AgentCreateSupport> {
    const fields: AgentCreateFields = { agent, worktree };
    return await this.session.call('agentSession.createSupport', fields, this.readTimeout, false) as AgentCreateSupport;
  }

  prepareAgentCreate(worktree: string, agent: string): AgentCreateParams {
    const bytes = this.random.bytes(16);
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    const hex = toHex(bytes);
    const sessionId = [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
    const fields: AgentCreateFields = { agent, worktree };
    return { envelope: this.chatEnvelope(sessionId, null, 'agentSession.create', fields), agent, worktree };
  }

  async createAgent(params: AgentCreateParams): Promise<AgentMutationResult<AgentCreateReceipt>> {
    return await this.session.call('agentSession.create', params, 35000, false) as AgentMutationResult<AgentCreateReceipt>;
  }

  prepareWorktreeCreate(repoId: string, name: string): WorktreeCreateParams {
    return { repo: 'id:' + repoId, name: name.trim(), clientMutationId: this.operationId(),
      setupDecision: 'skip', runHooks: false };
  }

  async createWorktree(params: WorktreeCreateParams, replayOnly: boolean): Promise<WorktreeCreateResult> {
    const request: WorktreeCreateParams = {
      repo: params.repo, name: params.name, clientMutationId: params.clientMutationId,
      setupDecision: params.setupDecision, runHooks: params.runHooks,
      clientMutationReplayOnly: replayOnly ? true : undefined
    };
    const result = await this.session.call('worktree.create', request, 180000, false) as WorktreeCreateResult;
    if (!result?.worktree?.id || typeof result.worktree.displayName !== 'string') {
      throw new RpcError('protocol', 'Invalid worktree creation receipt');
    }
    return result;
  }

  async readWorktree(worktreeId: string): Promise<Worktree> {
    const params: WorktreeParams = { worktree: 'id:' + worktreeId };
    const result = await this.session.call('worktree.show', params, this.readTimeout, false) as WorktreeCreateResult;
    if (result?.worktree?.id !== worktreeId) {
      throw new RpcError('protocol', 'Invalid worktree identity');
    }
    return result.worktree;
  }

  async readAgentActivity(afterSnapshotId: string | null): Promise<AgentActivityReply> {
    const params: AgentActivityParams = { limit: 500, afterSnapshotId };
    return await this.session.call('worktree.ps', params, this.readTimeout, false) as AgentActivityReply;
  }

  async markAgentRead(paneKey: string, through: number): Promise<void> {
    const params: AgentReadParams = { paneKeys: [paneKey], read: true, upToTimestamp: through };
    const result = await this.session.call('agentActivity.setRead', params, this.readTimeout, false) as AgentReadResult;
    if (result?.applied !== true) {
      throw new RpcError('protocol', 'Agent read was not confirmed');
    }
  }

  async missedNotifications(cursor?: NotificationCursor): Promise<NotificationCatchup> {
    const params: NotificationGetMissedParams = {
      lastSeenSeq: cursor?.sequence ?? 0, epoch: cursor?.epoch, includeDesktopSuppressed: true
    };
    return await this.session.call('notifications.getMissedSince', params, this.readTimeout, false) as NotificationCatchup;
  }

  subscribeNotifications(listener: (event?: AgentNotificationEvent, error?: Error) => void): SessionSubscription {
    const params: NotificationSubscribeParams = { includeDesktopSuppressed: true };
    let subscriptionId = '';
    let closing = false;
    const stream = this.session.subscribe('notifications.subscribe', params, 'notifications.unsubscribe',
      (_id: string): NotificationUnsubscribeParams | undefined => subscriptionId ? { subscriptionId } : undefined,
      (value?: Object, error?: Error) => {
        const event = value as AgentNotificationEvent | undefined;
        if (event?.type === 'ready') {
          subscriptionId = event.subscriptionId ?? '';
        }
        if (!closing) {
          listener(event, error);
        } else if (subscriptionId) {
          stream.unsubscribe().catch(() => {});
        }
      }, this.readTimeout, false);
    return {
      unsubscribe: async (): Promise<void> => {
        closing = true;
        if (subscriptionId || this.session.state !== ConnectionState.Connected) {
          await stream.unsubscribe();
        }
      }
    };
  }

  subscribeTabs(worktree: string, listener: (event?: SessionTabsEvent, error?: Error) => void): SessionSubscription {
    const params: WorktreeParams = { worktree };
    return this.session.subscribe('session.tabs.subscribe', params, 'session.tabs.unsubscribe',
      (id: string): TabUnsubscribe => ({ worktree, subscriptionId: id }),
      (value?: Object, error?: Error) => listener(value as SessionTabsEvent | undefined, error), this.readTimeout, false);
  }

  async readTerminal(params: TerminalReadParams): Promise<TerminalReadResult> {
    return await this.session.call('terminal.read', params) as TerminalReadResult;
  }

  subscribeTerminal(terminal: string, listener: (event?: TerminalEvent, error?: Error) => void): SessionSubscription {
    // The upstream JSON stream takes a bare terminal handle. A mobile viewport client requires binary terminal framing.
    const params: TerminalParams = { terminal };
    return this.session.subscribe('terminal.subscribe', params, 'terminal.unsubscribe',
      (id: string): TerminalUnsubscribe => ({ subscriptionId: terminal, requestId: id }),
      (value?: Object, error?: Error) => listener(value as TerminalEvent | undefined, error));
  }

  async sendTerminal(params: TerminalSendParams): Promise<TerminalSendResult> {
    return await this.session.call('terminal.send', params) as TerminalSendResult;
  }

  async readChat(params: ChatHistoryParams): Promise<ChatHistoryResult> {
    return await this.session.call('agentSession.history', params, this.readTimeout, false) as ChatHistoryResult;
  }

  async readChatOptions(sessionId: string): Promise<ChatOptions> {
    const params: ChatParams = { sessionId };
    return await this.session.call('agentSession.options', params) as ChatOptions;
  }

  async readCurrentRequests(marker: CurrentRequestsMarker, active: () => boolean): Promise<CurrentRequests | undefined> {
    let expected = marker;
    let cursor = 0;
    let restarts = 0;
    const chunks: string[] = [];
    while (active() && chunks.length < 256) {
      const request: CurrentRequestsRead = { sessionId: marker.sessionId, version: expected.version, cursor };
      const result = await this.session.call('agentSession.currentRequests', request, this.readTimeout, false);
      const piece = result as CurrentRequestsPiece | undefined;
      if (!active()) {
        return undefined;
      }
      if (!piece || piece.marker?.sessionId !== marker.sessionId || piece.marker?.contract !== CURRENT_REQUESTS ||
        !piece.marker?.version) {
        break;
      }
      const next = piece.marker;
      if (piece.restart && next.version !== expected.version && restarts++ < 3) {
        expected = next;
        cursor = 0;
        chunks.length = 0;
        continue;
      }
      if (next.version !== expected.version || next.epoch !== expected.epoch || next.owner !== expected.owner ||
        next.publisher !== expected.publisher || typeof piece.json !== 'string') {
        break;
      }
      chunks.push(piece.json);
      if (piece.nextCursor === null) {
        const items = JSON.parse(chunks.join('')) as ChatItem[];
        if (Array.isArray(items) && items.every(isPendingPrompt)) {
          return { marker: next, items };
        }
        break;
      }
      if (!Number.isSafeInteger(piece.nextCursor) || piece.nextCursor <= cursor) {
        break;
      }
      cursor = piece.nextCursor;
    }
    throw new RpcError('protocol', 'Invalid current requests reply');
  }

  async respondToPrompt(sessionId: string, fence: number, kind: string, itemId: string, expectedRevision: number,
    optionId?: string, answers?: QuestionAnswer[]): Promise<AgentMutationResult<PromptReceipt>> {
    const orderedAnswers = answers?.map((answer): QuestionAnswer =>
      ({ optionIds: answer.optionIds, other: answer.other, questionId: answer.questionId }));
    // The host hashes sorted keys and distinguishes the two prompt kinds in the ledger.
    const choice: PromptOptionResponse = { expectedRevision, itemId, optionId: optionId ?? '' };
    const question: QuestionResponse = { answers: orderedAnswers ?? [], expectedRevision, itemId };
    const envelope = this.chatEnvelope(sessionId, fence, 'agentSession.respondTo:' + kind,
      orderedAnswers ? question : choice);
    const params: PromptParams = { envelope, itemId, expectedRevision, optionId, answers: orderedAnswers };
    const method = kind === 'approval' ? 'agentSession.respondToApproval' : 'agentSession.respondToQuestion';
    return await this.session.call(method, params, this.readTimeout, false) as AgentMutationResult<PromptReceipt>;
  }

  async cancelChat(sessionId: string, fence: number, turnId?: string): Promise<AgentMutationResult<Object>> {
    const method = 'agentSession.cancel';
    const fields: CancelFields = { turnId };
    const params: CancelParams = { envelope: this.chatEnvelope(sessionId, fence, method, fields), turnId };
    return await this.session.call(method, params, this.readTimeout, false) as AgentMutationResult<Object>;
  }

  async continueChat(sessionId: string, turnItemId: string): Promise<ContinueResult> {
    const params: ContinueParams = { sessionId, turnItemId };
    return await this.session.call('agentSession.continueInterrupted', params, this.readTimeout, false) as ContinueResult;
  }

  async setChatOption(sessionId: string, fence: number, key: string, value: string): Promise<ChatOptionResult> {
    const method = 'agentSession.setOption';
    const fields: ChatOptionFields = { key, value };
    const params: ChatOptionParams = { envelope: this.chatEnvelope(sessionId, fence, method, fields), key, value };
    return await this.session.call(method, params) as ChatOptionResult;
  }

  async uploadChatAttachment(sessionId: string, name: string, byteLength: number,
    read: (length: number) => Promise<Uint8Array>, active: () => boolean,
    onProgress?: (received: number, total: number) => void): Promise<UploadedChatAttachment> {
    if (!Number.isSafeInteger(byteLength) || byteLength < 0 || byteLength > CHAT_ATTACHMENT_MAX_BYTES) {
      throw new Error('Chat attachment is too large');
    }
    const start: ChatAttachmentStartParams = { sessionId, name, byteLength };
    const upload = await this.session.call('agentSessionAttachment.uploadStart', start) as ChatAttachmentUpload;
    if (typeof upload?.uploadId !== 'string' || !upload.uploadId) {
      throw new RpcError('protocol', 'Invalid attachment upload id');
    }
    try {
      let offset = 0;
      do {
        if (!active()) {
          throw new RpcError('disconnected', 'Attachment upload canceled');
        }
        const length = Math.min(byteLength - offset, CHAT_ATTACHMENT_CHUNK_BYTES);
        const bytes = length === 0 ? new Uint8Array(0) : await read(length);
        if ((length > 0 && bytes.length === 0) || bytes.length > length) {
          throw new Error('Chat attachment file changed');
        }
        if (!active()) {
          throw new RpcError('disconnected', 'Attachment upload canceled');
        }
        const params: ChatAttachmentAppendParams = {
          uploadId: upload.uploadId, offset, contentBase64: bytes.length ? toBase64(bytes) : ''
        };
        const receipt = await this.session.call('agentSessionAttachment.uploadAppend', params) as ChatAttachmentAppendReceipt;
        offset += bytes.length;
        if (receipt?.receivedBytes !== offset) {
          throw new RpcError('protocol', 'Invalid attachment upload offset');
        }
        onProgress?.(offset, byteLength);
      } while (offset < byteLength);
      if (!active()) {
        throw new RpcError('disconnected', 'Attachment upload canceled');
      }
      const stored = await this.session.call('agentSessionAttachment.uploadCommit', upload) as UploadedChatAttachment;
      if (typeof stored?.path !== 'string' || !stored.path || stored.byteLength !== byteLength) {
        throw new RpcError('protocol', 'Invalid attachment upload receipt');
      }
      return stored;
    } catch (error) {
      await this.session.call('agentSessionAttachment.uploadAbort', upload).catch(() => undefined);
      throw error as Error;
    }
  }

  subscribeChat(sessionId: string, listener: (event?: ChatEvent, error?: Error) => void,
    cursor?: JournalCursor): SessionSubscription {
    const params: ChatParams = { sessionId, cursor };
    return this.session.subscribe('agentSession.subscribe', params, 'agentSession.unsubscribe',
      (id: string): ChatUnsubscribe => ({ sessionId, subscriptionId: id }),
      (value?: Object, error?: Error) => listener(value as ChatEvent | undefined, error));
  }

  prepareChatMessage(sessionId: string, fence: number, text: string, imagePaths: string[] = [],
    filePaths: string[] = []): ChatSendParams {
    const content = [text.trimEnd(), ...filePaths.map(chatFileReference)].filter(part => part.length > 0).join('\n');
    const blocks: ChatTextBlock[] = [];
    if (content.trim()) {
      blocks.push({ text: content, type: 'text' });
    }
    imagePaths.forEach(path => blocks.push({ path, type: 'image-ref' }));
    if (blocks.length === 0) {
      throw new Error('Chat text or an attachment is required');
    }
    // Fixed key order matches the upstream recursively sorted fingerprint for a plain text body.
    const body: ChatTextBody = { blocks, kind: 'message', role: 'user' };
    if (utf8(JSON.stringify(body.blocks)).length > 256 * 1024) {
      throw new Error('Chat message is too large');
    }
    const fields: ChatFields = { body };
    return { envelope: this.chatEnvelope(sessionId, fence, 'agentSession.send', fields), body };
  }

  async sendChat(message: ChatSendParams): Promise<ChatSendResult> {
    return await this.session.call('agentSession.send', message, 90000) as ChatSendResult;
  }

  private operationId(): string {
    return Date.now().toString() + '-' + toHex(this.random.bytes(16));
  }

  private chatEnvelope(sessionId: string, fence: number | null, method: string, fields: Object): MutationEnvelope {
    if (fence !== null && (!Number.isSafeInteger(fence) || fence < 1)) {
      throw new Error('A current runtime fence is required');
    }
    const fingerprint: ChatFingerprint = { fields, method, sessionId };
    return {
      sessionId, clientOperationId: this.operationId(),
      expectedRuntimeFence: fence, payloadFingerprint: toHex(sha256(utf8(JSON.stringify(fingerprint))))
    };
  }
}

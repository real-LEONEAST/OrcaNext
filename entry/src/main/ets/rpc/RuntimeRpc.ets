import { RandomSource } from '../crypto/Random';
import { sha256 } from '../crypto/vendor/noble/sha2';
import { toHex, utf8 } from '../protocol/Bytes';
import { HostDescriptor } from '../protocol/PairingOffer';
import { HostSession, SessionSubscription } from '../session/HostSession';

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
}

export interface WorktreeList {
  worktrees: Worktree[];
  totalCount: number;
  truncated: boolean;
}

export interface WorkspaceCatalog {
  repos: Repo[];
  worktrees: Worktree[];
  truncated: boolean;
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
  sessionId?: string;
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

export interface ChatTextBlock {
  text: string;
  type: string;
}

export interface ChatItemBody {
  kind: string;
  role?: string;
  blocks?: ChatTextBlock[];
}

export interface ChatItem {
  itemId: string;
  sequence: number;
  sequenceIndex?: number;
  revision: number;
  body: ChatItemBody;
}

export interface ChatWindow {
  oldest: JournalCursor | null;
  newest: JournalCursor | null;
  nextCursor: JournalCursor;
}

export interface ChatHistory {
  sessionId: string;
  epoch: string;
  fence?: number;
  items: ChatItem[];
  window: ChatWindow;
  liveCursor?: JournalCursor;
  hasOlder: boolean;
  hasNewer: boolean;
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
}

export interface ChatEvent {
  type: string;
  page?: ChatHistory;
  fence?: number;
  batch?: ChatBatch;
  reset?: string;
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
  fields: ChatFields;
  method: string;
  sessionId: string;
}

interface ChatSendEnvelope {
  sessionId: string;
  clientOperationId: string;
  expectedRuntimeFence: number;
  payloadFingerprint: string;
}

export interface ChatSendParams {
  envelope: ChatSendEnvelope;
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

interface StatusParams { probe?: boolean }
interface WorktreeListParams { repo?: string; limit?: number }
interface WorktreeParams { worktree: string }
interface TabUnsubscribe { worktree: string; subscriptionId: string }
interface TerminalParams { terminal: string }
interface BotParams { botId: string }
interface TerminalUnsubscribe { subscriptionId: string; requestId: string }
interface ChatParams { sessionId: string; cursor?: JournalCursor }
interface ChatUnsubscribe { sessionId: string; subscriptionId: string }

export class RuntimeRpc {
  private readonly session: HostSession;
  private readonly random: RandomSource;
  private readonly catalogs = new Map<string, WorkspaceCatalog>();
  private readonly catalogReads = new Map<string, Promise<WorkspaceCatalog>>();

  constructor(session: HostSession, random: RandomSource) {
    this.session = session;
    this.random = random;
  }

  async status(probe: boolean = false): Promise<RuntimeStatus> {
    const params: StatusParams = { probe: probe ? true : undefined };
    return await this.session.call('status.get', params, probe ? 8000 : 15000) as RuntimeStatus;
  }

  async listRepos(): Promise<RepoList> {
    return await this.session.call('repo.list') as RepoList;
  }

  async listWorktrees(repo?: string, limit?: number): Promise<WorktreeList> {
    const params: WorktreeListParams = { repo, limit };
    return await this.session.call('worktree.list', params) as WorktreeList;
  }

  cachedWorkspaceCatalog(repo?: string): WorkspaceCatalog | undefined {
    return this.catalogs.get(repo ?? '');
  }

  readWorkspaceCatalog(repo?: string): Promise<WorkspaceCatalog> {
    const key = repo ?? '';
    const pending = this.catalogReads.get(key);
    if (pending) {
      return pending;
    }
    const read = Promise.all([this.listRepos(), this.listWorktrees(repo)]).then(replies => {
      const catalog: WorkspaceCatalog = {
        repos: replies[0].repos, worktrees: replies[1].worktrees, truncated: replies[1].truncated
      };
      this.catalogs.set(key, catalog);
      return catalog;
    }).finally(() => {
      this.catalogReads.delete(key);
    });
    this.catalogReads.set(key, read);
    return read;
  }

  async listBots(): Promise<DesktopBotList> {
    return await this.session.call('bots.list') as DesktopBotList;
  }

  async listBotConversations(botId: string): Promise<BotConversationList> {
    const params: BotParams = { botId };
    return await this.session.call('bots.chats', params) as BotConversationList;
  }

  async listTabs(worktree: string): Promise<SessionTabs> {
    const params: WorktreeParams = { worktree };
    return await this.session.call('session.tabs.list', params) as SessionTabs;
  }

  subscribeTabs(worktree: string, listener: (event?: SessionTabsEvent, error?: Error) => void): SessionSubscription {
    const params: WorktreeParams = { worktree };
    return this.session.subscribe('session.tabs.subscribe', params, 'session.tabs.unsubscribe',
      (id: string): TabUnsubscribe => ({ worktree, subscriptionId: id }),
      (value?: Object, error?: Error) => listener(value as SessionTabsEvent | undefined, error));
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
    return await this.session.call('agentSession.history', params) as ChatHistoryResult;
  }

  subscribeChat(sessionId: string, listener: (event?: ChatEvent, error?: Error) => void,
    cursor?: JournalCursor): SessionSubscription {
    const params: ChatParams = { sessionId, cursor };
    return this.session.subscribe('agentSession.subscribe', params, 'agentSession.unsubscribe',
      (id: string): ChatUnsubscribe => ({ sessionId, subscriptionId: id }),
      (value?: Object, error?: Error) => listener(value as ChatEvent | undefined, error));
  }

  prepareChatMessage(sessionId: string, fence: number, text: string): ChatSendParams {
    if (text.trim().length === 0 || !Number.isSafeInteger(fence) || fence < 1) {
      throw new Error('Chat text and a current runtime fence are required');
    }
    // Fixed key order matches the upstream recursively sorted fingerprint for a plain text body.
    const body: ChatTextBody = { blocks: [{ text: text.trimEnd(), type: 'text' }], kind: 'message', role: 'user' };
    if (utf8(JSON.stringify(body.blocks)).length > 256 * 1024) {
      throw new Error('Chat message is too large');
    }
    const fingerprint: ChatFingerprint = { fields: { body }, method: 'agentSession.send', sessionId };
    return {
      envelope: {
        // Orca uses the timestamp to bound how long a send can be retried.
        sessionId, clientOperationId: Date.now().toString() + '-' + toHex(this.random.bytes(16)),
        expectedRuntimeFence: fence,
        payloadFingerprint: toHex(sha256(utf8(JSON.stringify(fingerprint))))
      },
      body
    };
  }

  async sendChat(message: ChatSendParams): Promise<ChatSendResult> {
    return await this.session.call('agentSession.send', message, 90000) as ChatSendResult;
  }
}

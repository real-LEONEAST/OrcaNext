import { BotFactsToolsRpc } from './BotFactsToolsRpc';
import { BotGroupsRpc } from './BotGroupsRpc';
import { CatalogCategory, SharedCatalog } from '../app/SharedCatalog';
import { AVATAR_UPLOAD_BYTES } from '../storage/CachePolicy';
import { SidebarOptions, WorkspaceVisibility } from './WorkspaceVisibility';
import { AutomationRpc } from './AutomationRpc';
import { rememberedWrite, RememberedWriteResult, requireConfirmed } from './RememberedWrite';
import { ArtifactsRpc } from './ArtifactsRpc';
import { BrowserRpc } from './BrowserRpc';
import { TasksRpc } from './TasksRpc';
import type { BrowserTabInfo } from './BrowserProtocol';
import { RandomSource } from '../crypto/Random';
import { sha256 } from '../crypto/vendor/noble/sha2';
import { decodeCanonicalBase64, toBase64, toHex, utf8 } from '../protocol/Bytes';
import { botAttachmentFile } from './BotItemAttachments';
import { HostDescriptor } from '../protocol/PairingOffer';
import { ConnectionState, HostSession, SessionSubscription } from '../session/HostSession';
import { recoveryClock } from '../session/RecoveryMetrics';
import { TransportType } from '../transport/Transport';
import { ChatContextUsage, ChatOptions, ChatOptionValues } from './ChatComposerOptions';
import { AgentActivityReply, AgentNotificationEvent, clearAgentActivity, NotificationCatchup, NotificationCursor } from './AgentActivity';
import type { AgentMail, AgentMailSender, AgentMessageSource } from './AgentMail';
import type { BotItemMailRef, BotItemNoteAuthor, BotItemNoteEntry } from './BotItemMail';
import {
  AgentCatalog, AgentCreateFields, AgentCreateParams, AgentCreateReceipt, AgentCreateSupport, AgentMutationResult,
  CancelFields, CancelParams, ChatSubmissionState, ChatTurnScope, ChatWorkState, ContinueParams,
  ContinueResult, CurrentRequests, CurrentRequestsMarker, CurrentRequestsPiece, CurrentRequestsRead, CURRENT_REQUESTS,
  isPendingPrompt, MutationEnvelope, MutationRefusal, PromptFields, PromptOptionResponse, PromptParams, PromptReceipt, QuestionAnswer, QuestionResponse,
  TurnState, WorktreeCreateParams
} from './AgentControl';
import { RpcError } from './RpcConnection';
import { FilePreview, WorkspaceRpc, workspaceReference } from './WorkspaceRpc';
import { TerminalClient, TerminalStreamDecoder, TerminalStreamEvent, TerminalViewport } from './TerminalStream';
import { HistoryChat, HistoryScan } from './AgentHistory';
import {
  AttachmentPage, ATTACHMENT_RANGE_BYTES, ATTACHMENT_READ, CHAT_IMAGE_MAX_BYTES, VISUAL_MAX_BYTES, VisualImagePage, VisualReply,
  base64Size, imageData, imageDataSource, inlineVisualImages, storedImageMime, visualImageSources
} from './ChatMedia';
import {
  ChatStatus, ChatStatusEvent, DeleteChatResult, GoalChange, GoalFields, GoalReceipt, McpOperation, McpResult, ModelCatalogParams,
  ModelCatalogResult, RestartOffers, RewindCheckpoint, RewindFields, RewindReceipt, ThreadGoalTransition
} from './AgentSessionExtras';
import {
  ChatUsage, ConversationCommand, ConversationCommandFields, ConversationCommandReceipt,
  HostUsage, HostUsageEvent, HostUsageParams, SlashCommand, SlashCommandReply
} from './ChatCommands';
import {
  editableQueueText, QueueEdit, QueueHoldParams, QueueHoldReceipt, QueueMutationReceipt, QueuePublication,
  QueuedMessage, QueuedMessageFields, QueuedMessageParams, RecordedSend, RecordedSendParams
} from './ChatDelivery';
import {
  BotAgentChoicesResult, BotConversation, BotCreateParams, BotCreateResult, BotResetHomeResult, BotRoster,
  BotChatTree, BotChatTreeRow, BotItemComment, BotItemCommentReceipt, BotItemPage, BotItemsList, BotItemSnoozeTarget,
  BotItemStatusWrite, BotMemoryHistoryReply, BotMemoryUndoReply, botMethodUnavailable, BotSession,
  BotTidyUpReply, BotTidyUpStartReply, BotTidyUpUndoReply, BotUpdatePatch, decodeBotAgentChoices, isBotAgent, customBotId
} from './BotRpc';
import { readUsageSummary, UsageSummary } from './UsageStatsRpc';

export type { BotConversation, BotChatFlags } from './BotRpc';
export type { BotRoster, BotRosterEntry } from './BotRpc';
export type { RememberedMethod, RememberedWriteResult, WriteStatus } from './RememberedWrite';

export interface RuntimeStatus {
  runtimeId: string;
  machineName?: string;
  graphStatus?: Object;
  capabilities?: string[];
  pairedDeviceId?: string;
  hostDescriptor?: HostDescriptor;
}

export interface RepoIcon {
  type: string;
  name?: string;
  emoji?: string;
  text?: string;
  src?: string;
  label?: string;
}

export interface Repo {
  hiddenAt?: number;
  id: string;
  displayName: string;
  path: string;
  kind?: string;
  hostId?: string;
  repoIcon?: RepoIcon | null;
  badgeColor?: string;
  executionHostId?: string | null;
  connectionId?: string | null;
}

export interface RepoList {
  repos: Repo[];
  repoIconIds?: Record<string, string>;
}

interface RepoImageRequest { ids: string[] }
interface RepoImageEntry { id: string; dataUrl: string | null }
interface RepoImageResult { icons: RepoImageEntry[] }

function repoImageId(catalog: RepoList, repo: Repo): string {
  const explicit = repo.executionHostId?.trim() ?? '';
  const connection = repo.connectionId?.trim() ?? '';
  const host = /^(?:ssh|runtime):[^|]+$/.test(explicit) ? explicit :
    explicit === 'local' || !connection ? 'local' : 'ssh:' + encodeURIComponent(connection);
  return catalog.repoIconIds?.[host + '|' + repo.id] ?? '';
}

export interface WorktreePullRequest { number: number }

export interface Worktree {
  id: string;
  hostId?: string;
  executionHostId?: string;
  removing?: boolean;
  lastOutputAt?: number;
  repoId: string;
  name?: string;
  displayName: string;
  path: string;
  branch?: string;
  isMainWorktree?: boolean;
  isArchived?: boolean;
  isUnread?: boolean;
  isPinned?: boolean;
  linkedPR?: number | WorktreePullRequest | null;
  workspaceStatus?: string;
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
  forced: boolean;
  valid: () => boolean;
  result: Promise<T>;
}

class CatalogReads<T> {
  private readonly pending = new Map<string, CatalogRequest<T>>();
  private readonly cache = new Map<string, T>();
  private nextRequestId = 0;

  cached(key: string): T | undefined {
    return this.cache.get(key);
  }

  read(key: string, session: HostSession, force: boolean, valid: () => boolean,
    fetch: () => Promise<T>, publish: (value: T) => void): Promise<T> {
    const epoch = session.connectionEpoch;
    if (session.state !== ConnectionState.Connected) {
      return Promise.reject(new RpcError('disconnected', 'RPC connection is unavailable'));
    }
    const previous = this.pending.get(key);
    // Direct manual retries can replace a stuck normal read. Concurrent retries
    // still join unless a mutation or a host event invalidated the first.
    if (previous?.epoch === epoch && previous.valid() && (!force || previous.forced)) {
      return previous.result;
    }
    const requestId = ++this.nextRequestId;
    const current = (): boolean => this.pending.get(key)?.requestId === requestId;
    const result = fetch().then(value => {
      if (!current() || !valid() || session.connectionEpoch !== epoch || session.state !== ConnectionState.Connected) {
        throw new RpcError('disconnected', 'Catalog read was superseded');
      }
      this.cache.set(key, value);
      publish(value);
      return value;
    }).finally(() => {
      if (current()) {
        this.pending.delete(key);
      }
    });
    this.pending.set(key, { epoch, requestId, forced: force, valid, result });
    return result;
  }
}

export interface DesktopBot {
  id: string;
  name: string;
  avatar?: string | null;
  avatarColor?: string | null;
  avatarOutfit?: string | null;
  paused?: boolean;
  agent?: string;
  folderWorkspaceId?: string;
}

export interface BotSidebarFolder {
  id: string;
  name: string;
  folded: boolean;
  keys: string[];
}

export interface BotSidebarFolders {
  folders: BotSidebarFolder[];
}

function sidebarFolders(mirror?: BotSidebarFolders): BotSidebarFolders {
  const folders: BotSidebarFolder[] = [];
  const ids = new Set<string>();
  if (mirror && Array.isArray(mirror.folders)) {
    for (const folder of mirror.folders) {
      if (typeof folder?.id !== 'string' || !folder.id || ids.has(folder.id) ||
        typeof folder.name !== 'string' || !folder.name.trim() || !Array.isArray(folder.keys)) {
        continue;
      }
      ids.add(folder.id);
      const keys = folder.keys.filter(key => typeof key === 'string' && key.length > 0);
      folders.push({ id: folder.id, name: folder.name.trim(), folded: folder.folded === true,
        keys: Array.from(new Set(keys)) });
    }
  }
  return { folders };
}

export interface DesktopBotList {
  bots: DesktopBot[];
  botSidebarFolders?: BotSidebarFolders;
  botsEnabled?: boolean;
  capabilities?: string[];
  needsYou?: Record<string, number>;
  needsYouAt?: number;
  needsYouStaleInMs?: number;
}

export interface BotNeedsYou {
  counts: Record<string, number>;
  at?: number;
  staleInMs?: number;
}

interface SubscriptionEvent {
  type: string;
  subscriptionId?: string;
}

export type BotChangeKind = 'items' | 'bot' | 'chats' | 'status' | 'workers' | 'automations' | 'threads' |
  'lookAround' | 'groups' | 'settings' | 'access';

// Forward the host's original envelope. In particular agentListChanged without
// botIds invalidates all trees, whereas [] explicitly invalidates none.
export interface RuntimeClientEvent extends SubscriptionEvent {
  needsYou?: BotNeedsYou;
  botIds?: string[];
  kinds?: string[];
  kindBots?: Record<string, string[]>;
  itemUids?: Record<string, string[]>;
}

const BOT_CHANGE_KINDS: BotChangeKind[] = ['items', 'bot', 'chats', 'status', 'workers', 'automations',
  'threads', 'lookAround', 'groups', 'settings', 'access'];

export function changedBotIds(event: RuntimeClientEvent, kinds: BotChangeKind[]): string[] | undefined {
  const ids = Array.isArray(event.botIds) ? event.botIds : undefined;
  if (event.type === 'agentListChanged') return ids;
  if (!Array.isArray(event.kinds) || !event.kinds.length ||
    event.kinds.some(kind => !BOT_CHANGE_KINDS.includes(kind as BotChangeKind))) return ids;
  const result = new Set<string>();
  for (const kind of kinds) {
    if (!event.kinds.includes(kind)) continue;
    const scoped = event.kindBots?.[kind];
    const bots = Array.isArray(scoped) ? scoped : ids;
    if (!bots) return undefined;
    bots.forEach(id => result.add(id));
  }
  return Array.from(result);
}

export interface BotConversationList {
  chats: BotConversation[];
}

export interface RuntimeBotChatTreeRow extends BotChatTreeRow {
  activityUnread?: boolean;
}

export interface RuntimeBotChatTree extends BotChatTree {
  chats: RuntimeBotChatTreeRow[];
}

function retainActivityUnread(rows: Array<BotConversation | RuntimeBotChatTreeRow>): void {
  if (!Array.isArray(rows)) {
    return;
  }
  for (const row of rows) {
    if (typeof row?.unread === 'boolean') {
      row.activityUnread = row.unread;
    }
  }
}

interface TabAgentStatus {
  state: string;
  restoredUnconfirmed?: boolean;
  workingMode?: string;
  agentType?: string;
  interrupted?: boolean;
}

interface SessionPaneLayoutNode { type: string }
interface SessionPaneLayout { root?: SessionPaneLayoutNode | null }
interface BrowserPlacement { kind: string }

export interface SessionTab extends BrowserTabInfo {
  id: string;
  type: string;
  closed?: boolean;
  worktreeId?: string;
  title: string;
  isActive: boolean;
  terminal?: string | null;
  parentTabId?: string;
  leafId?: string;
  parentLayout?: SessionPaneLayout;
  incarnationId?: string | null;
  customTitle?: string | null;
  isPinned?: boolean;
  isDirty?: boolean;
  isUntitled?: boolean;
  agentDriving?: boolean;
  sessionId?: string;
  replacesSessionId?: string;
  unread?: boolean;
  unreadAt?: number;
  agent?: string;
  launchAgent?: string;
  chatStatus?: TabAgentStatus;
  agentStatus?: TabAgentStatus | null;
  status?: string;
  clientHost?: Object | null;
  placement?: BrowserPlacement;
}

export interface SessionTabs {
  worktree: string;
  publicationEpoch: string;
  snapshotVersion: number;
  activeTabId: string | null;
  activeTabType: string | null;
  tabs: SessionTab[];
  agentSessionsUnverifiable?: boolean;
  clientHostedPagesUnreconciled?: boolean;
}

export interface SessionTabsEvent {
  type: string;
  worktree?: string;
  publicationEpoch?: string;
  snapshotVersion?: number;
  activeTabId?: string | null;
  activeTabType?: string | null;
  tabs?: SessionTab[];
  agentSessionsUnverifiable?: boolean;
  clientHostedPagesUnreconciled?: boolean;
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

export type TerminalEvent = TerminalStreamEvent;

export interface TerminalSendParams {
  terminal: string;
  text?: string;
  enter?: boolean;
  interrupt?: boolean;
  client?: TerminalClient;
  inputKind?: string;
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

interface RewindParams extends RewindFields { envelope: MutationEnvelope }
interface GoalParams extends GoalFields { envelope: MutationEnvelope }
interface SessionItemParams { sessionId: string; itemId: string }
interface SessionIdParams { sessionId: string }
interface SessionIdsParams { sessionIds: string[] }
interface McpParams { sessionId: string; operation: McpOperation }
interface OkResult { ok: boolean }
interface AttachmentParams { path: string; offset?: number; length?: number; expectedSnapshot?: string }
interface HostChatImageParams { worktree: string; path: string }
interface VisualParams { sessionId: string; file: string }
interface VisualImageParams { sessionId: string; src: string; offset: number; maxBytes: number }

export interface ChatHistoryParams {
  sessionId: string;
  direction: string;
  cursor?: JournalCursor;
  limit?: number;
  fromSequence?: number;
}

export interface ChatContentFields {
  text?: string;
  callId?: string;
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
  presentation?: string;
}

export interface ChatTextBlock extends ChatContentFields {
  type: string;
}

interface ChatTurnContext extends TurnState {
  contextUsage?: ChatContextUsage;
  userItemId?: string;
}

interface ChatOrcaStop {
  cause: string;
}

export interface ChatItemOwner extends AgentMailSender {
  botId?: string;
}

export interface ChatItemBody extends ChatContentFields, PromptFields {
  kind: string;
  role?: string;
  blocks?: ChatTextBlock[];
  contextUsage?: ChatContextUsage;
  contextClear?: Object;
  threadGoal?: ThreadGoalTransition;
  turnLifecycle?: ChatTurnContext;
  turnId?: string;
  startedAt?: number;
  requestedAt?: number;
  completedAt?: number;
  durationMs?: number;
  outcome?: string;
  userItemId?: string;
  orcaStop?: ChatOrcaStop;
  from?: AgentMessageSource;
  typedBy?: ChatMessageAuthor;
  asker?: Object;
  connectorDelivery?: Object;
  tookOver?: Object;
  command?: Object;
  sentAs?: string;
  queued?: boolean;
  queuedMessageId?: string;
  dispatchState?: string;
  notStarted?: boolean;
  pending?: boolean;
  undelivered?: boolean;
  status?: string;
  origin?: string;
  automationRun?: Object;
  agent?: string | AgentMailSender;
  harness?: string;
  model?: string;
  worker?: AgentMailSender;
  task?: string;
  botItems?: BotItemMailRef[];
  noteId?: string;
  by?: string | BotItemNoteAuthor;
  entries?: BotItemNoteEntry[];
  owner?: ChatItemOwner;
}

interface ChatMessageAuthor {
  kind?: string;
  by?: string;
  deviceId?: string;
  own?: boolean;
  account?: string;
  accountId?: string;
  computer?: string;
  phone?: string;
}

export interface ChatItem {
  itemId: string;
  agentId?: string;
  sequence: number;
  sequenceIndex?: number;
  revision: number;
  observedAt?: number;
  body: ChatItemBody;
  turnScope?: ChatTurnScope;
  previewMail?: AgentMail;
  previewSource?: string;
  shortened?: boolean;
  queued?: boolean;
  undelivered?: boolean;
}

export interface ChatWindow {
  oldest: JournalCursor | null;
  newest: JournalCursor | null;
  nextCursor: JournalCursor;
}

export interface ChatHistory extends ChatWorkState, QueuePublication {
  sessionId: string;
  epoch: string;
  backgroundTasks?: Object | null;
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

export interface PromptSuggestion { id: string; text: string }

export interface ChatEvent extends ChatWorkState, QueuePublication {
  promptSuggestion?: PromptSuggestion | null;
  type: string;
  sessionId?: string;
  backgroundTasks?: Object | null;
  page?: ChatHistory;
  fence?: number;
  batch?: ChatBatch;
  reset?: string;
  contextUsage?: ChatContextUsage | null;
  currentRequests?: CurrentRequestsMarker;
  commands?: SlashCommand[] | null;
}

interface ChatTextBody {
  blocks: ChatTextBlock[];
  kind: string;
  role: string;
}

interface ChatFields {
  body: ChatTextBody;
  delivery?: string;
}

interface ChatFingerprint {
  fields: Object;
  method: string;
  sessionId: string;
}

export interface ChatSendParams {
  envelope: MutationEnvelope;
  body: ChatTextBody;
  delivery?: string;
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
interface CloseSessionTabParams extends WorktreeParams {
  tabId: string;
  reason: string;
  terminal?: string;
}
interface CloseSessionTabResult { closed?: boolean; refused?: boolean; refusalReason?: string }
interface RenameAgentSessionParams { sessionId: string; name: string }
interface RenameAgentSessionResult { name: string | null; applied: boolean }
interface HistoryScanParams { limit: number; scopePaths: string[]; scopeOnly: boolean; force: boolean }
interface RevealAgentSessionParams { sessionId: string; navigation: string }
interface RevealAgentSessionResult extends HistoryChat {
  ok: boolean;
  refusal?: MutationRefusal;
}
interface TabUnsubscribe { worktree: string; subscriptionId: string }
interface TerminalParams { terminal: string }
interface TerminalSubscribeParams extends TerminalParams { intent?: string }
interface TerminalCreateParams extends WorktreeParams {
  activate: boolean;
  select: boolean;
  clientMutationId?: string;
}
interface TerminalCreateResult { tab: SessionTab }
interface TerminalRenameParams extends TerminalParams { title: string | null }
interface TerminalRenameReceipt { handle: string; title: string | null }
interface TerminalRenameResult { rename?: TerminalRenameReceipt }
interface TerminalViewportParams extends TerminalParams { client: TerminalClient; viewport: TerminalViewport }
interface TerminalDisplayModeParams extends TerminalViewportParams { mode: string }
interface TerminalViewportResult { updated: boolean; applied: boolean }
interface TerminalStreamCapabilities { terminalBinaryStream: number; outputAck: number }
interface TerminalStreamParams extends TerminalViewportParams {
  capabilities: TerminalStreamCapabilities;
  snapshotByteBudget: number;
  intent?: string;
}
interface TerminalOutputAck { streamToken: string; units: number }
interface BotParams { botId: string }
interface BotStartParams extends BotParams { agent?: string }
interface BotSeed { purpose: string }
interface BotCreateRequest { name: string; agent: string; avatar?: string; seed?: BotSeed }
interface RosterParams { withoutChats: boolean }
interface MemoryUndoParams extends BotParams { id: string }
interface TidyUpUndoParams extends BotParams { rowId: string }
interface BotUpdateParams { botId: string; updates: BotUpdatePatch }
interface BotAvatarReply { png: string | null; avatar?: string }
const MAX_BOT_AVATAR_BASE64_LENGTH = Math.ceil(AVATAR_UPLOAD_BYTES / 3) * 4;
interface BotItemsParams extends BotParams { summary?: boolean; closedCursor?: string; closedOnly?: boolean; seenEventId?: string }
interface BotItemReadParams { item: string; newest: boolean; before?: string; botId?: string }
interface BotItemSnoozeParams { items: BotItemSnoozeTarget[]; until: number | null }
interface TerminalUnsubscribe { subscriptionId: string; requestId: string }
interface SubscribeCapabilities { promptSuggestions: number }
interface ChatParams { sessionId: string; cursor?: JournalCursor; capabilities?: SubscribeCapabilities }
interface ChatUnsubscribe { sessionId: string; subscriptionId: string }
interface AgentActivityParams { limit: number; afterSnapshotId: string | null }
interface AgentReadParams { paneKeys: string[]; read: boolean; upToTimestamp: number }
interface AgentReadResult { applied: boolean }
interface NotificationSubscribeParams { includeDesktopSuppressed: boolean }
interface NotificationGetMissedParams extends NotificationSubscribeParams { lastSeenSeq: number; epoch?: string }
interface SubscriptionParams { subscriptionId: string }
interface BotUpdateReply { bot?: DesktopBot }
interface RpcCode { code?: string }

interface SidebarViewReply { ui?: SidebarOptions }

type ClientEventListener = (event?: RuntimeClientEvent, error?: Error) => void;

class ClientEvents {
  readonly listeners = new Set<ClientEventListener>();
  stream?: SessionSubscription;
  ready?: RuntimeClientEvent;
  epoch: number;

  constructor(epoch: number) {
    this.epoch = epoch;
  }
}

type TabEventListener = (event?: SessionTabsEvent, error?: Error) => void;

class SharedTabStream {
  readonly key: string;
  readonly listeners = new Set<TabEventListener>();
  stream?: SessionSubscription;
  latestEvent?: SessionTabsEvent;
  latestEpoch: number = -1;
  ended: boolean = false;
  epoch: number;

  constructor(key: string, epoch: number) {
    this.key = key;
    this.epoch = epoch;
  }
}

function cloneNumberRecord(source?: Record<string, number>): Record<string, number> | undefined {
  if (!source) return undefined;
  const copy: Record<string, number> = {};
  Object.keys(source).forEach(key => { copy[key] = source[key]; });
  return copy;
}

function cloneStringRecord(source?: Record<string, string>): Record<string, string> | undefined {
  if (!source) return undefined;
  const copy: Record<string, string> = {};
  Object.keys(source).forEach(key => { copy[key] = source[key]; });
  return copy;
}

function cloneDesktopBot(bot: DesktopBot): DesktopBot {
  return {
    id: bot.id, name: bot.name, avatar: bot.avatar, avatarColor: bot.avatarColor,
    avatarOutfit: bot.avatarOutfit, paused: bot.paused, agent: bot.agent,
    folderWorkspaceId: bot.folderWorkspaceId
  };
}

function cloneBotList(listing: DesktopBotList): DesktopBotList {
  const folders: BotSidebarFolders | undefined = listing.botSidebarFolders ? {
    folders: listing.botSidebarFolders.folders.map((folder): BotSidebarFolder => ({
      id: folder.id, name: folder.name, folded: folder.folded, keys: folder.keys.slice()
    }))
  } : undefined;
  return {
    bots: Array.isArray(listing.bots) ? listing.bots.map(cloneDesktopBot) : [],
    botSidebarFolders: folders,
    botsEnabled: listing.botsEnabled,
    capabilities: Array.isArray(listing.capabilities) ? listing.capabilities.slice() : undefined,
    needsYou: cloneNumberRecord(listing.needsYou),
    needsYouAt: listing.needsYouAt,
    needsYouStaleInMs: listing.needsYouStaleInMs
  };
}

function cloneRuntimeStatus(status: RuntimeStatus): RuntimeStatus {
  const hostDescriptor: HostDescriptor | undefined = status.hostDescriptor ? {
    installationId: status.hostDescriptor.installationId,
    machineBinding: status.hostDescriptor.machineBinding
  } : undefined;
  return {
    runtimeId: status.runtimeId,
    machineName: status.machineName,
    graphStatus: status.graphStatus,
    capabilities: Array.isArray(status.capabilities) ? status.capabilities.slice() : undefined,
    pairedDeviceId: status.pairedDeviceId,
    hostDescriptor
  };
}

function cloneBotConversation(chat: BotConversation): BotConversation {
  return {
    id: chat.id, sessionId: chat.sessionId, title: chat.title, home: chat.home, closed: chat.closed,
    liveSessionId: chat.liveSessionId, agent: chat.agent, agentSource: chat.agentSource,
    worktreeId: chat.worktreeId, origin: chat.origin, originLabel: chat.originLabel,
    foldableRunOf: chat.foldableRunOf, lastActiveAt: chat.lastActiveAt, unread: chat.unread,
    activityUnread: chat.activityUnread, unseen: chat.unseen, turnDone: chat.turnDone,
    ownNeedsYou: chat.ownNeedsYou,
    waitingWorkers: Array.isArray(chat.waitingWorkers) ? chat.waitingWorkers.slice() : undefined,
    needsYou: chat.needsYou, replying: chat.replying, runningWorkers: chat.runningWorkers,
    working: chat.working
  };
}

function cloneBotConversationList(list: BotConversationList): BotConversationList {
  return { chats: Array.isArray(list.chats) ? list.chats.map(cloneBotConversation) : [] };
}

function cloneBotChatTree(tree: RuntimeBotChatTree): RuntimeBotChatTree {
  return {
    chats: Array.isArray(tree.chats) ? tree.chats.map((row): RuntimeBotChatTreeRow => ({
      chatId: row.chatId, title: row.title, origin: row.origin, originLabel: row.originLabel,
      closed: row.closed, liveSessionId: row.liveSessionId, foldableRunOf: row.foldableRunOf,
      lastActiveAt: row.lastActiveAt, unread: row.unread, activityUnread: row.activityUnread,
      unseen: row.unseen, turnDone: row.turnDone, live: row.live, preview: row.preview,
      run: row.run, runningTotal: row.runningTotal,
      running: Array.isArray(row.running) ? row.running.slice() : undefined
    })) : []
  };
}

function cloneWorktree(tree: Worktree): Worktree {
  return {
    hostId: tree.hostId, executionHostId: tree.executionHostId, removing: tree.removing, lastOutputAt: tree.lastOutputAt,
    id: tree.id, repoId: tree.repoId, name: tree.name, displayName: tree.displayName, path: tree.path,
    branch: tree.branch, isMainWorktree: tree.isMainWorktree, isArchived: tree.isArchived,
    isUnread: tree.isUnread, isPinned: tree.isPinned, linkedPR: tree.linkedPR,
    workspaceStatus: tree.workspaceStatus, lastActivityAt: tree.lastActivityAt, createdAt: tree.createdAt
  };
}

function cloneWorktreeList(list: WorktreeList): WorktreeList {
  return {
    worktrees: Array.isArray(list.worktrees) ? list.worktrees.map(cloneWorktree) : [],
    totalCount: list.totalCount,
    truncated: list.truncated
  };
}

function cloneRepoList(list: RepoList): RepoList {
  return {
    repos: Array.isArray(list.repos) ? list.repos.map((repo): Repo => ({
      hiddenAt: repo.hiddenAt, id: repo.id, displayName: repo.displayName, path: repo.path,
      kind: repo.kind, hostId: repo.hostId, repoIcon: repo.repoIcon, badgeColor: repo.badgeColor,
      executionHostId: repo.executionHostId, connectionId: repo.connectionId
    })) : [],
    repoIconIds: cloneStringRecord(list.repoIconIds)
  };
}

function cloneSessionTabs(snapshot: SessionTabs): SessionTabs {
  return {
    worktree: snapshot.worktree,
    publicationEpoch: snapshot.publicationEpoch,
    snapshotVersion: snapshot.snapshotVersion,
    activeTabId: snapshot.activeTabId,
    activeTabType: snapshot.activeTabType,
    tabs: Array.isArray(snapshot.tabs) ? snapshot.tabs.slice() : [],
    agentSessionsUnverifiable: snapshot.agentSessionsUnverifiable,
    clientHostedPagesUnreconciled: snapshot.clientHostedPagesUnreconciled
  };
}

function cloneSessionTabsEvent(event: SessionTabsEvent): SessionTabsEvent {
  return {
    type: event.type,
    worktree: event.worktree,
    publicationEpoch: event.publicationEpoch,
    snapshotVersion: event.snapshotVersion,
    activeTabId: event.activeTabId,
    activeTabType: event.activeTabType,
    tabs: Array.isArray(event.tabs) ? event.tabs.slice() : undefined,
    agentSessionsUnverifiable: event.agentSessionsUnverifiable,
    clientHostedPagesUnreconciled: event.clientHostedPagesUnreconciled
  };
}

function isConfirmedTabFrame(event?: SessionTabsEvent): boolean {
  if (!event || (event.type !== 'snapshot' && event.type !== 'updated') || !Array.isArray(event.tabs)) {
    return false;
  }
  const epoch = event.publicationEpoch;
  return typeof epoch === 'string' && epoch.length > 0 && epoch !== 'none' && !epoch.startsWith('none:');
}

export type ChatStatusFailureKind = 'none' | 'timeout' | 'malformed' | 'disconnected';

function isValidChatStatusSnapshot(event?: ChatStatusEvent): boolean {
  if (!event || event.type !== 'snapshot' || !Array.isArray(event.sessions)) {
    return false;
  }
  return event.sessions.every(entry => !!entry && typeof entry.sessionId === 'string' && entry.sessionId.trim().length > 0);
}

export type UsageFirstFrame = 'snapshot' | 'unsupported' | 'failed' | 'timeout' | 'closed';

export interface UsageSubscription extends SessionSubscription {
  firstSnapshot: Promise<UsageFirstFrame>;
}

export class RuntimeRpc {
  private clientEvents?: ClientEvents;
  private readonly tabStreams = new Map<string, SharedTabStream>();
  private catalog: SharedCatalog = new SharedCatalog();
  private catalogHostId: string = '__local__';
  private catalogIdentity: string = '__local__';
  readonly visibility = new WorkspaceVisibility();
  private viewRequest = 0;
  private readingStatus?: Promise<RuntimeStatus>;
  private readingUsage?: Promise<HostUsage>;
  private usageEpoch = -1;
  private readingEpoch = -1;
  private statusGeneration = 0;
  private chatStatusEpoch = -1;
  private chatStatusStream?: SessionSubscription;
  private chatStatusReady = false;
  private chatStatusFailed = false;
  private chatStatusFailureKind: ChatStatusFailureKind = 'none';
  private chatStatuses = new Map<string, ChatStatus>();
  private chatStatusListeners = new Set<(event?: ChatStatusEvent) => void>();
  readonly workspace: WorkspaceRpc;
  readonly groups: BotGroupsRpc;
  readonly botFactsTools: BotFactsToolsRpc;
  readonly automations: AutomationRpc;
  readonly browser: BrowserRpc;
  readonly artifacts: ArtifactsRpc;
  readonly tasks: TasksRpc;
  private readonly session: HostSession;
  private readonly random: RandomSource;
  private readonly repoReads = new CatalogReads<RepoList>();
  private readonly repoImages = new Map<string, string>();
  private readonly botAvatars = new Map<string, Promise<string | undefined>>();
  private readonly botDefaults = new Map<string, DesktopBot>();
  private readonly selectedAgents = new Map<string, string>();
  private botDefaultsEpoch = -1;
  private botChoiceEpoch = -1;
  private botChoiceRequest = 0;
  private customCreateIds: string[] = [];
  private customChatIds: string[] = [];
  private botDefaultsGeneration = 0;
  private selectedEpoch = -1;
  private readonly worktreeReads = new CatalogReads<WorktreeList>();

  get connectionEpoch(): number {
    return this.session.connectionEpoch;
  }

  bindCatalog(catalog: SharedCatalog, hostId: string, identity: string): void {
    this.catalog = catalog;
    this.catalogHostId = hostId || '__local__';
    this.catalogIdentity = identity || '__local__';
  }

  setCatalogCategoryEnabled(category: CatalogCategory, enabled: boolean): void {
    this.catalog.setCategoryEnabled(category, enabled);
    if (category === 'tabSnapshot' && !enabled) {
      this.tabStreams.clear();
    }
  }

  invalidateCatalog(category?: CatalogCategory, scope?: string): void {
    if (!category || category === 'bots') {
      this.botDefaultsGeneration++;
    }
    this.catalog.invalidate(this.catalogHostId, category, scope, true);
  }

  markCatalogStale(category?: CatalogCategory, scope?: string): void {
    if (!category || category === 'bots') {
      this.botDefaultsGeneration++;
    }
    this.catalog.markStale(this.catalogHostId, category, scope);
  }

  constructor(session: HostSession, random: RandomSource) {
    this.workspace = new WorkspaceRpc(session);
    this.botFactsTools = new BotFactsToolsRpc(session);
    this.groups = new BotGroupsRpc(session);
    this.automations = new AutomationRpc(session);
    this.browser = new BrowserRpc(session);
    this.artifacts = new ArtifactsRpc(session);
    this.tasks = new TasksRpc(session);
    this.session = session;
    this.random = random;
  }

  async status(probe: boolean = false): Promise<RuntimeStatus> {
    const params: StatusParams = { probe: probe ? true : undefined };
    if (probe) return await this.session.call('status.get', params, 8000) as RuntimeStatus;
    const epoch = this.session.connectionEpoch;
    if (this.readingStatus && this.readingEpoch === epoch) return this.readingStatus;
    const read = (this.session.call('status.get', params, 15000, false) as Promise<RuntimeStatus>).then(result => {
      if (typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0 &&
        epoch === this.session.connectionEpoch && this.catalog.isCategoryEnabled('hostCapabilities')) {
        this.catalog.seed<RuntimeStatus>('hostCapabilities', this.catalogIdentity, this.catalogHostId, epoch,
          'status', result, cloneRuntimeStatus);
      }
      return result;
    });
    this.readingEpoch = epoch;
    this.readingStatus = read;
    try {
      return await read;
    } finally {
      if (this.readingStatus === read) this.readingStatus = undefined;
    }
  }

  async readHostCapabilities(force: boolean = false): Promise<RuntimeStatus> {
    const epoch = this.session.connectionEpoch;
    if (typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0 &&
      this.catalog.isCategoryEnabled('hostCapabilities')) {
      return await this.catalog.read<RuntimeStatus>({
        category: 'hostCapabilities',
        identity: this.catalogIdentity,
        hostId: this.catalogHostId,
        epoch,
        scope: 'status',
        force,
        currentEpoch: () => this.session.connectionEpoch
      }, () => this.status(false), cloneRuntimeStatus);
    }
    return await this.status(false);
  }

  async listRepos(): Promise<RepoList> {
    return await this.session.call('repo.list', undefined, this.readTimeout, false) as RepoList;
  }

  async readRepoImages(catalog: RepoList, current: () => boolean): Promise<Repo[]> {
    const byRepo = catalog.repos.map(repo => repoImageId(catalog, repo));
    const pending = Array.from(new Set(byRepo.filter(id => id.length > 0 && id.length <= 64 &&
      !this.repoImages.has(id))));
    const resolved = new Map<string, string>();
    byRepo.forEach(id => {
      const cached = this.repoImages.get(id);
      if (cached) {
        resolved.set(id, cached);
      }
    });
    for (let index = 0; current() && index < pending.length; index += 16) {
      const ids = pending.slice(index, index + 16);
      const params: RepoImageRequest = { ids };
      const reply = await this.session.call('sidebarInputs.repoIcons', params, this.readTimeout, false) as RepoImageResult;
      for (const icon of reply.icons ?? []) {
        if (ids.includes(icon.id) && typeof icon.dataUrl === 'string' && icon.dataUrl.length <= 16 * 1024) {
          resolved.set(icon.id, icon.dataUrl);
          this.repoImages.set(icon.id, icon.dataUrl);
        }
      }
      if (this.repoImages.size > 256) {
        Array.from(this.repoImages.keys()).slice(0, this.repoImages.size - 256).forEach(id => this.repoImages.delete(id));
      }
    }
    if (!resolved.size) {
      return catalog.repos;
    }
    return catalog.repos.map((repo, index): Repo => {
      const dataUrl = resolved.get(byRepo[index]);
      if (!dataUrl) {
        return repo;
      }
      const icon: RepoIcon = { type: 'image', src: dataUrl, label: repo.repoIcon?.label };
      return {
        id: repo.id, path: repo.path, displayName: repo.displayName, kind: repo.kind, hostId: repo.hostId,
        badgeColor: repo.badgeColor, connectionId: repo.connectionId, executionHostId: repo.executionHostId,
        hiddenAt: repo.hiddenAt, repoIcon: icon
      };
    });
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
    if (!this.catalog.isCategoryEnabled('workspaces')) {
      return this.listRepos();
    }
    const epoch = this.session.connectionEpoch;
    const valid = this.catalog.guard({ category: 'workspaces', identity: this.catalogIdentity,
      hostId: this.catalogHostId, epoch, scope: 'repos' });
    return this.repoReads.read('', this.session, force, valid, () => this.listRepos(), list => {
      this.catalog.seed<RepoList>('workspaces', this.catalogIdentity, this.catalogHostId, epoch, 'repos',
        list, cloneRepoList);
    });
  }

  readReposCatalog(force: boolean = false): Promise<RepoList> {
    const epoch = this.session.connectionEpoch;
    if (!this.catalog.isCategoryEnabled('workspaces') || !(typeof epoch === 'number' && epoch > 0)) {
      return this.readRepos(force);
    }
    return this.catalog.read<RepoList>({
      category: 'workspaces',
      identity: this.catalogIdentity,
      hostId: this.catalogHostId,
      epoch,
      scope: 'repos',
      force,
      currentEpoch: () => this.session.connectionEpoch
    }, () => this.readRepos(force), cloneRepoList);
  }

  readWorktrees(repo?: string, force: boolean = false): Promise<WorktreeList> {
    if (!this.catalog.isCategoryEnabled('workspaces')) {
      return this.listWorktrees(repo);
    }
    const epoch = this.session.connectionEpoch;
    const scope = JSON.stringify(['worktrees', repo ?? '', undefined]);
    const valid = this.catalog.guard({ category: 'workspaces', identity: this.catalogIdentity,
      hostId: this.catalogHostId, epoch, scope });
    return this.worktreeReads.read(repo ?? '', this.session, force, valid, () => this.listWorktrees(repo), list => {
      this.catalog.seed<WorktreeList>('workspaces', this.catalogIdentity, this.catalogHostId, epoch, scope,
        list, cloneWorktreeList);
    });
  }

  readWorktreesCatalog(repo?: string, limit?: number, force: boolean = false): Promise<WorktreeList> {
    const epoch = this.session.connectionEpoch;
    const scope = JSON.stringify(['worktrees', repo ?? '', limit]);
    if (!this.catalog.isCategoryEnabled('workspaces') || !(typeof epoch === 'number' && epoch > 0)) {
      return limit === undefined ? this.readWorktrees(repo, force) : this.listWorktrees(repo, limit);
    }
    return this.catalog.read<WorktreeList>({
      category: 'workspaces',
      identity: this.catalogIdentity,
      hostId: this.catalogHostId,
      epoch,
      scope,
      force,
      currentEpoch: () => this.session.connectionEpoch
    }, () => limit === undefined ? this.readWorktrees(repo, force) : this.listWorktrees(repo, limit),
      cloneWorktreeList);
  }

  private async fetchBots(epoch: number): Promise<DesktopBotList> {
    const generation = this.botDefaultsGeneration;
    const listing = await this.session.call('bots.list', undefined, this.readTimeout, false) as DesktopBotList;
    if (epoch === this.session.connectionEpoch && generation === this.botDefaultsGeneration && Array.isArray(listing?.bots)) {
      this.botDefaults.clear();
      listing.bots.forEach(bot => this.rememberBot(bot, epoch));
    }
    if (listing.botSidebarFolders !== undefined) {
      listing.botSidebarFolders = sidebarFolders(listing.botSidebarFolders);
    }
    return listing;
  }

  async listBots(force: boolean = false, scope: string = ''): Promise<DesktopBotList> {
    const epoch = this.session.connectionEpoch;
    if (typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0 &&
      this.catalog.isCategoryEnabled('bots')) {
      return await this.catalog.read<DesktopBotList>({
        category: 'bots',
        identity: this.catalogIdentity,
        hostId: this.catalogHostId,
        epoch,
        scope: scope || (this.catalogHostId + '|' + this.catalogIdentity),
        force,
        currentEpoch: () => this.session.connectionEpoch
      }, () => this.fetchBots(epoch), cloneBotList);
    }
    return await this.fetchBots(epoch);
  }

  // The management sheet and foreground observer share one host subscription.
  subscribeClientEvents(listener: ClientEventListener): SessionSubscription {
    const epoch = this.session.connectionEpoch;
    if (this.clientEvents && this.clientEvents.epoch !== epoch) {
      this.clientEvents.stream?.unsubscribe().catch(() => {});
      this.clientEvents = undefined;
    }
    const shared = this.clientEvents ?? new ClientEvents(epoch);
    shared.listeners.add(listener);
    if (shared.stream) {
      if (shared.ready) listener(shared.ready);
    } else {
      const params: Record<string, boolean> = {};
      let ended = false;
      const stream = this.subscribeWithReadyId<RuntimeClientEvent>('runtime.clientEvents.subscribe', params,
        'runtime.clientEvents.unsubscribe', (event?: RuntimeClientEvent, error?: Error) => {
          if (event?.type === 'ready') {
            shared.ready = event;
            shared.epoch = this.session.connectionEpoch;
          }
          if (error || event?.type === 'end') {
            ended = true;
            if (this.clientEvents === shared) this.clientEvents = undefined;
          }
          shared.listeners.forEach(callback => {
            try {
              callback(event, error);
            } catch {
              // A failed view must not prevent other consumers from synchronizing.
            }
          });
        });
      shared.stream = stream;
      if (!ended) this.clientEvents = shared;
    }
    return {
      unsubscribe: async (): Promise<void> => {
        if (!shared.listeners.delete(listener) || shared.listeners.size) return;
        if (this.clientEvents === shared) this.clientEvents = undefined;
        await shared.stream?.unsubscribe();
      }
    };
  }

  private subscribeWithReadyId<T extends SubscriptionEvent>(method: string, params: Object, unsubscribe: string,
    listener: (event?: T, error?: Error) => void): SessionSubscription {
    let subscriptionId = '';
    let readyEpoch = -1;
    let closing = false;
    const stream = this.session.subscribe(method, params, unsubscribe,
      (_id: string): SubscriptionParams | undefined => subscriptionId ? { subscriptionId } : undefined,
      (value?: Object, error?: Error) => {
        const event = value as T | undefined;
        if (event?.type === 'ready') {
          subscriptionId = event.subscriptionId ?? '';
          readyEpoch = this.session.connectionEpoch;
        }
        if (!closing) {
          listener(event, error);
        } else if (event?.type === 'ready' && subscriptionId) {
          stream.unsubscribe().catch(() => {});
        }
      }, this.readTimeout, false);
    return {
      unsubscribe: async (): Promise<void> => {
        // The host assigns the id. A close during setup must consume ready before releasing the stream.
        if (closing) {
          return;
        }
        closing = true;
        if ((subscriptionId && readyEpoch === this.session.connectionEpoch) ||
          this.session.state !== ConnectionState.Connected) {
          await stream.unsubscribe();
        }
      }
    };
  }

  async updateBot(botId: string, updates: BotUpdatePatch): Promise<DesktopBot | undefined> {
    const epoch = this.session.connectionEpoch;
    const params: BotUpdateParams = { botId, updates };
    this.invalidateCatalog('bots');
    const result = await this.session.call('bots.update', params, 45000, false) as BotUpdateReply;
    this.rememberBot(result?.bot, epoch);
    this.invalidateCatalog('bots');
    return result?.bot;
  }

  private rememberBot(bot: DesktopBot | undefined, epoch: number): void {
    if (!bot?.id || epoch !== this.session.connectionEpoch) {
      return;
    }
    if (epoch !== this.botDefaultsEpoch) {
      this.botDefaults.clear();
      this.botDefaultsEpoch = epoch;
    }
    this.botDefaults.set(bot.id, bot);
  }

  async readBotAgentChoices(botId?: string): Promise<BotAgentChoicesResult> {
    const epoch = this.session.connectionEpoch;
    const request = ++this.botChoiceRequest;
    let reply: BotAgentChoicesResult;
    try {
      const result = await this.session.call('bots.agentChoices', undefined, this.readTimeout, false);
      reply = decodeBotAgentChoices(result, !!botId);
    } catch {
      reply = decodeBotAgentChoices(undefined, !!botId);
    }
    if (epoch !== this.session.connectionEpoch) return decodeBotAgentChoices(undefined, !!botId);
    if (request === this.botChoiceRequest) {
      const custom = !reply.failed && reply.newChatAgents ? reply.agents.filter(customBotId) : [];
      this.customCreateIds = custom.filter(id => !reply.unavailable.includes(id));
      this.customChatIds = custom.filter(id => reply.newChatAgents!.includes(id) && !reply.newChatUnavailable?.[id]);
      this.botChoiceEpoch = epoch;
    }
    return reply;
  }

  async readBotRoster(): Promise<BotRoster> {
    const epoch = this.session.connectionEpoch;
    const params: RosterParams = { withoutChats: true };
    const result = await this.session.call('bots.roster', params, this.readTimeout, false) as BotRoster;
    if (epoch !== this.session.connectionEpoch || !Array.isArray(result?.bots) ||
      result.bots.some(item => typeof item?.id !== 'string' || !item.id.trim() ||
        typeof item.name !== 'string' || !item.name.trim()) ||
      new Set(result.bots.map(item => item.id)).size !== result.bots.length) {
      throw new RpcError('protocol', 'Unexpected Bot roster');
    }
    return result;
  }

  async createBot(params: BotCreateParams): Promise<BotCreateResult> {
    return requireConfirmed(await this.createBotResult(params));
  }

  async createBotResult(params: BotCreateParams): Promise<RememberedWriteResult<BotCreateResult>> {
    const name = params.name.trim();
    const seed = params.seed?.trim();
    if (!name || name.length > 64 || /\p{Cc}/u.test(name) || (!isBotAgent(params.agent) &&
      !(this.botChoiceEpoch === this.session.connectionEpoch && this.customCreateIds.includes(params.agent))) || (seed?.length ?? 0) > 1000) {
      throw new RpcError('invalid_params', 'Invalid Bot name, agent or identity');
    }
    const request: BotCreateRequest = { name, agent: params.agent };
    if (params.avatar) {
      request.avatar = params.avatar;
    }
    if (seed) {
      request.seed = { purpose: seed };
    }
    const result = await rememberedWrite(this.session, 'bots.create', request, (raw): BotCreateResult => {
      const receipt = raw as BotCreateResult;
      if (typeof receipt?.bot?.id !== 'string' || !receipt.bot.id.trim()) {
        throw new RpcError('protocol', 'Bot creation was not confirmed');
      }
      return receipt;
    });
    this.rememberBot(result.value?.bot, result.connectionEpoch);
    this.invalidateCatalog('bots');
    return result;
  }

  async readBotMemoryHistory(botId: string): Promise<BotMemoryHistoryReply> {
    const params: BotParams = { botId };
    return await this.session.call('bots.memory.history', params, this.readTimeout, false) as BotMemoryHistoryReply;
  }

  async undoBotMemory(botId: string, id: string): Promise<BotMemoryUndoReply> {
    const params: MemoryUndoParams = { botId, id };
    return await this.session.call('bots.memory.undo', params, 45000, false) as BotMemoryUndoReply;
  }

  async getBotTidyUp(botId: string): Promise<BotTidyUpReply> {
    const params: BotParams = { botId };
    return await this.session.call('bots.tidyUp.get', params, this.readTimeout, false) as BotTidyUpReply;
  }

  async startBotTidyUp(botId: string): Promise<BotTidyUpStartReply> {
    const params: BotParams = { botId };
    return await this.session.call('bots.tidyUp.now', params, 45000, false) as BotTidyUpStartReply;
  }

  async undoBotTidyUp(botId: string, rowId: string): Promise<BotTidyUpUndoReply> {
    const params: TidyUpUndoParams = { botId, rowId };
    return await this.session.call('bots.tidyUp.undo', params, 45000, false) as BotTidyUpUndoReply;
  }

  async readBotTidyUp(botId: string): Promise<BotTidyUpReply | undefined> {
    try {
      return await this.getBotTidyUp(botId);
    } catch (error) {
      const code = (error as RpcCode | undefined)?.code;
      if (botMethodUnavailable(code) || code === 'permission_denied') {
        return undefined;
      }
      throw error as Error;
    }
  }

  // Only share in-flight transfers here. The bounded thumbnail LRU belongs to
  // the encrypted preview store, so clearing previews also drops warm hits.
  async readBotAvatar(botId: string, version: string, hostId: string = this.catalogHostId,
    identity: string = this.catalogIdentity): Promise<string | undefined> {
    const epoch = this.session.connectionEpoch;
    const current = (): boolean => hostId === this.catalogHostId && identity === this.catalogIdentity &&
      epoch === this.session.connectionEpoch;
    if (!current()) return undefined;
    const key = JSON.stringify([hostId, identity, epoch, botId, version]);
    const cached = this.botAvatars.get(key);
    if (cached) {
      return cached;
    }
    const params: BotParams = { botId };
    const request = this.session.call('bots.avatar.read', params, this.readTimeout, false).then(reply => {
      const result = reply as BotAvatarReply;
      if (!current() || (result?.avatar !== undefined && result.avatar !== version)) return undefined;
      const png = result?.png;
      return typeof png === 'string' && png.startsWith('iVBORw0KGgo') && png.length <= MAX_BOT_AVATAR_BASE64_LENGTH ? png : undefined;
    });
    this.botAvatars.set(key, request);
    try {
      return await request;
    } finally {
      if (this.botAvatars.get(key) === request) {
        this.botAvatars.delete(key);
      }
    }
  }

  async listBotConversations(botId: string, force: boolean = false): Promise<BotConversationList> {
    const epoch = this.session.connectionEpoch;
    const fetch = async (): Promise<BotConversationList> => {
      const params: BotParams = { botId };
      const listing = await this.session.call('bots.chats', params, this.readTimeout, false) as BotConversationList;
      retainActivityUnread(listing.chats);
      return listing;
    };
    if (typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0 &&
      this.catalog.isCategoryEnabled('botConversations')) {
      return await this.catalog.read<BotConversationList>({
        category: 'botConversations',
        identity: this.catalogIdentity,
        hostId: this.catalogHostId,
        epoch,
        scope: 'chats:' + botId,
        force,
        currentEpoch: () => this.session.connectionEpoch
      }, fetch, cloneBotConversationList);
    }
    return await fetch();
  }

  async readBotChatTree(botId: string, force: boolean = false): Promise<RuntimeBotChatTree> {
    const epoch = this.session.connectionEpoch;
    const fetch = async (): Promise<RuntimeBotChatTree> => {
      const params: BotParams = { botId };
      const tree = await this.session.call('bots.chatTree', params, this.readTimeout, false) as RuntimeBotChatTree;
      retainActivityUnread(tree.chats);
      return tree;
    };
    if (typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0 &&
      this.catalog.isCategoryEnabled('botConversations')) {
      return await this.catalog.read<RuntimeBotChatTree>({
        category: 'botConversations',
        identity: this.catalogIdentity,
        hostId: this.catalogHostId,
        epoch,
        scope: 'tree:' + botId,
        force,
        currentEpoch: () => this.session.connectionEpoch
      }, fetch, cloneBotChatTree);
    }
    return await fetch();
  }

  async markBotChatsSeen(sessionIds: string[]): Promise<boolean> {
    if (!Array.isArray(sessionIds)) {
      return false;
    }
    const ids = new Set<string>();
    for (const id of sessionIds) {
      if (typeof id !== 'string' || !id.trim()) {
        continue;
      }
      ids.add(id);
      // Never acknowledge a partial set as if all requested sessions were processed.
      if (ids.size > 100) {
        return false;
      }
    }
    if (!ids.size) {
      return false;
    }
    const params: SessionIdsParams = { sessionIds: Array.from(ids) };
    const result = await this.session.call('bots.chats.seen', params, this.readTimeout, false) as OkResult;
    if (result?.ok === true) {
      this.invalidateCatalog('botConversations');
    }
    return result?.ok === true;
  }

  async openBotHome(botId: string): Promise<BotSession> {
    const params: BotParams = { botId };
    this.invalidateCatalog('botConversations', 'tree:' + botId);
    this.invalidateCatalog('botConversations', 'chats:' + botId);
    const session = await this.session.call('bots.chat.open', params, 45000) as BotSession;
    this.invalidateCatalog('botConversations', 'tree:' + botId);
    this.invalidateCatalog('botConversations', 'chats:' + botId);
    return session;
  }

  async resetBotHome(botId: string): Promise<BotResetHomeResult> {
    const params: BotParams = { botId };
    const epoch = this.session.connectionEpoch;
    this.invalidateCatalog('bots');
    this.invalidateCatalog('botConversations', 'tree:' + botId);
    this.invalidateCatalog('botConversations', 'chats:' + botId);
    const result = await this.session.call('bots.chat.reset', params, 45000, false) as BotResetHomeResult;
    if (!result || (result.bot && result.bot.id !== botId)) {
      throw new RpcError('protocol', 'Bot home reset was not confirmed');
    }
    this.rememberBot(result.bot, epoch);
    this.invalidateCatalog('bots');
    this.invalidateCatalog('botConversations', 'tree:' + botId);
    this.invalidateCatalog('botConversations', 'chats:' + botId);
    return result;
  }

  async startBotConversation(botId: string, agent?: string): Promise<BotConversation> {
    const epoch = this.session.connectionEpoch;
    const bot = this.botDefaultsEpoch === epoch ? this.botDefaults.get(botId) : undefined;
    const params: BotStartParams = { botId };
    if (agent?.trim() && agent !== bot?.agent) {
      if (!isBotAgent(agent) && !(this.botChoiceEpoch === epoch && this.customChatIds.includes(agent))) {
        throw new RpcError('invalid_params', 'Unknown Bot agent');
      }
      params.agent = agent;
    }
    this.invalidateCatalog('botConversations', 'tree:' + botId);
    this.invalidateCatalog('botConversations', 'chats:' + botId);
    const opened = await this.session.call('bots.session.start', params, 45000, false) as BotSession;
    if (typeof opened?.sessionId !== 'string' || !opened.sessionId.trim()) {
      throw new RpcError('protocol', 'Bot conversation was not confirmed');
    }
    this.invalidateCatalog('botConversations', 'tree:' + botId);
    this.invalidateCatalog('botConversations', 'chats:' + botId);
    if (epoch === this.session.connectionEpoch) {
      if (this.selectedEpoch !== epoch) {
        this.selectedAgents.clear();
        this.selectedEpoch = epoch;
      }
      const key = JSON.stringify([botId, opened.sessionId]);
      this.selectedAgents.delete(key);
      if (params.agent) {
        this.selectedAgents.set(key, params.agent);
      }
    }
    return { id: opened.sessionId, sessionId: opened.sessionId, liveSessionId: opened.sessionId, home: false,
      title: null, worktreeId: bot?.folderWorkspaceId, agent: params.agent ?? bot?.agent ?? '',
      agentSource: agent?.trim() ? 'selected' : 'bot' };
  }

  selectedBotAgent(botId: string, sessionId: string): string | undefined {
    return this.selectedEpoch === this.session.connectionEpoch ?
      this.selectedAgents.get(JSON.stringify([botId, sessionId])) : undefined;
  }

  async readBotItems(botId: string, closedCursor?: string): Promise<BotItemsList> {
    const params: BotItemsParams = { botId, summary: true, closedCursor, closedOnly: closedCursor ? true : undefined };
    return await this.session.call('bots.items.owner.list', params, this.readTimeout, false) as BotItemsList;
  }

  async readBotItem(item: string, before?: string, botId?: string): Promise<BotItemPage> {
    const params: BotItemReadParams = { item, newest: true, before, botId };
    return await this.session.call('bots.items.owner.show', params, this.readTimeout, false) as BotItemPage;
  }

  async markBotItemsOpened(botId: string, seenEventId: string): Promise<void> {
    const params: BotItemsParams = { botId, seenEventId };
    await this.session.call('bots.items.owner.opened', params);
  }

  prepareBotItemComment(item: string, text: string, stable: boolean, questionId?: string, plain?: boolean): BotItemComment {
    return { item, text, requestId: stable ? this.operationId() : undefined, questionId, plain };
  }

  async commentOnBotItem(params: BotItemComment): Promise<BotItemCommentReceipt> {
    return await this.session.call('bots.items.owner.comment', params) as BotItemCommentReceipt;
  }

  async setBotItemsStatus(params: BotItemStatusWrite): Promise<void> {
    await this.session.call('bots.items.owner.status', params, 45000);
  }

  async snoozeBotItems(items: BotItemSnoozeTarget[], until: number | null): Promise<void> {
    const params: BotItemSnoozeParams = { items, until };
    await this.session.call('bots.items.owner.snooze', params);
  }

  async listTabs(worktree: string, force: boolean = false): Promise<SessionTabs> {
    const params: WorktreeParams = { worktree };
    const epoch = this.session.connectionEpoch;
    if (typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0 &&
      this.catalog.isCategoryEnabled('tabSnapshot')) {
      const stream = this.tabStreams.get(worktree.trim());
      if (!force && stream && !stream.ended && stream.latestEpoch === epoch && isConfirmedTabFrame(stream.latestEvent)) {
        const frame = stream.latestEvent!;
        return cloneSessionTabs({
          worktree: frame.worktree ?? worktree,
          publicationEpoch: frame.publicationEpoch ?? '',
          snapshotVersion: frame.snapshotVersion ?? 0,
          activeTabId: frame.activeTabId ?? null,
          activeTabType: frame.activeTabType ?? null,
          tabs: frame.tabs ?? [],
          agentSessionsUnverifiable: frame.agentSessionsUnverifiable,
          clientHostedPagesUnreconciled: frame.clientHostedPagesUnreconciled
        });
      }
      return await this.catalog.read<SessionTabs>({
        category: 'tabSnapshot',
        identity: this.catalogIdentity,
        hostId: this.catalogHostId,
        epoch,
        scope: 'tabs:' + worktree.trim(),
        force,
        currentEpoch: () => this.session.connectionEpoch
      }, async () => await this.session.call('session.tabs.list', params, this.readTimeout, false) as SessionTabs,
        cloneSessionTabs);
    }
    return await this.session.call('session.tabs.list', params, this.readTimeout, false) as SessionTabs;
  }

  async renameAgentSession(sessionId: string, name: string): Promise<void> {
    const params: RenameAgentSessionParams = { sessionId, name };
    const result = await this.session.call('agentSession.rename', params, this.readTimeout,
      false) as RenameAgentSessionResult;
    if (result?.name !== name || typeof result.applied !== 'boolean') {
      throw new RpcError('protocol', 'Agent session rename was not confirmed');
    }
    this.invalidateCatalog('botConversations');
    this.invalidateCatalog('tabSnapshot');
  }

  async closeSessionTab(worktree: string, tabId: string, terminal?: string): Promise<void> {
    const params: CloseSessionTabParams = { worktree, tabId, reason: 'user', terminal };
    const result = await this.session.call('session.tabs.close', params, this.readTimeout, false) as CloseSessionTabResult;
    if (result?.refused === true) {
      throw new RpcError('tab_close_refused', result.refusalReason ?? 'The host refused to close the tab');
    }
    if (result?.closed !== true || (result.refused !== undefined && result.refused !== false)) {
      throw new RpcError('protocol', 'Tab close was not confirmed');
    }
    this.invalidateCatalog('tabSnapshot', 'tabs:' + worktree.trim());
  }

  async listAgentHistory(path: string, force: boolean): Promise<HistoryScan> {
    const params: HistoryScanParams = { limit: 500, scopePaths: [path], scopeOnly: true, force };
    const result = await this.session.call('aiVault.listSessions', params, 150000, false) as HistoryScan;
    if (!Array.isArray(result?.sessions) || !Array.isArray(result?.issues)) {
      throw new RpcError('protocol', 'Invalid agent history listing');
    }
    return result;
  }

  async revealAgentSession(chat: HistoryChat): Promise<void> {
    const params: RevealAgentSessionParams = { sessionId: chat.sessionId, navigation: 'caller' };
    const result = await this.session.call('agentSession.reveal', params, this.readTimeout,
      false) as RevealAgentSessionResult;
    if (result?.ok === false) {
      throw new RpcError(result.refusal?.code ?? 'agent_session_reveal_refused', 'Could not open the saved chat');
    }
    if (result?.ok !== true || result.sessionId !== chat.sessionId || result.workspaceId !== chat.workspaceId) {
      throw new RpcError('protocol', 'Unexpected agent session reveal target');
    }
  }

  async revealBotChat(sessionId: string, folderWorkspaceId: string): Promise<void> {
    const folder = folderWorkspaceId.trim().replace(/^(?:id:)?folder:/, '');
    if (!folder || !sessionId.trim()) {
      throw new RpcError('protocol', 'Missing Bot session or folder');
    }
    await this.revealAgentSession({ sessionId, workspaceId: 'folder:' + folder });
  }

  async activateSessionTab(worktree: string, tabId: string): Promise<void> {
    const target = worktree.trim();
    const params: Record<string, string | boolean> = {
      'worktree': target.startsWith('id:') ? target : 'id:' + target,
      'tabId': tabId, 'navigation': 'caller', 'notifyClients': false, 'intent': 'user'
    };
    await this.session.call('session.tabs.activate', params, this.readTimeout, false);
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
    if (result?.worktree?.id && typeof result.worktree.displayName === 'string') {
      this.invalidateCatalog('workspaces');
      return result;
    }
    throw new RpcError('protocol', 'Invalid worktree creation receipt');
  }

  async readWorktree(worktreeId: string): Promise<Worktree> {
    const params: WorktreeParams = { worktree: 'id:' + worktreeId };
    const result = await this.session.call('worktree.show', params, this.readTimeout, false) as WorktreeCreateResult;
    if (result?.worktree?.id !== worktreeId) {
      throw new RpcError('protocol', 'Invalid worktree identity');
    }
    return result.worktree;
  }

  async refreshSidebarOptions(): Promise<void> {
    const epoch = this.session.connectionEpoch;
    const request = ++this.viewRequest;
    const reply = await this.session.call('ui.get', undefined, this.readTimeout, false) as SidebarViewReply;
    if (epoch === this.session.connectionEpoch && request === this.viewRequest && reply?.ui) {
      this.visibility.setOptions(epoch, reply.ui);
    }
  }

  async readAgentActivity(afterSnapshotId: string | null): Promise<AgentActivityReply> {
    const params: AgentActivityParams = { limit: 500, afterSnapshotId };
    const epoch = this.session.connectionEpoch;
    const reply = await this.session.call('worktree.ps', params, this.readTimeout, false) as AgentActivityReply;
    if (epoch === this.session.connectionEpoch && !reply?.unchanged && Array.isArray(reply?.worktrees)) {
      this.visibility.setSnapshot(epoch, reply.worktrees);
    }
    return reply;
  }

  async markAgentRead(paneKey: string, through: number): Promise<void> {
    const params: AgentReadParams = { paneKeys: [paneKey], read: true, upToTimestamp: through };
    const result = await this.session.call('agentActivity.setRead', params, this.readTimeout, false) as AgentReadResult;
    if (result?.applied !== true) {
      throw new RpcError('protocol', 'Agent read was not confirmed');
    }
    this.invalidateCatalog('workspaces');
    this.invalidateCatalog('botConversations');
  }

  async clearAgentActivity(paneKeys: string[], upToTimestamp?: number): Promise<boolean> {
    return clearAgentActivity((method: string, params?: Object) =>
      this.session.call(method, params, this.readTimeout, false), paneKeys, upToTimestamp);
  }

  async readUsageSummary(capabilities?: string[]): Promise<UsageSummary | undefined> {
    return readUsageSummary((method: string, params?: Object) =>
      this.session.call(method, params, this.readTimeout, false), capabilities);
  }

  async missedNotifications(cursor?: NotificationCursor): Promise<NotificationCatchup> {
    const params: NotificationGetMissedParams = {
      lastSeenSeq: cursor?.sequence ?? 0, epoch: cursor?.epoch, includeDesktopSuppressed: true
    };
    return await this.session.call('notifications.getMissedSince', params, this.readTimeout, false) as NotificationCatchup;
  }

  subscribeNotifications(listener: (event?: AgentNotificationEvent, error?: Error) => void): SessionSubscription {
    const params: NotificationSubscribeParams = { includeDesktopSuppressed: true };
    return this.subscribeWithReadyId<AgentNotificationEvent>('notifications.subscribe', params,
      'notifications.unsubscribe', listener);
  }

  subscribeTabs(worktree: string, listener: (event?: SessionTabsEvent, error?: Error) => void): SessionSubscription {
    const params: WorktreeParams = { worktree };
    const key = worktree.trim();
    const epoch = this.session.connectionEpoch;
    if (!this.catalog.isCategoryEnabled('tabSnapshot') || !(typeof epoch === 'number' && Number.isFinite(epoch) && epoch > 0)) {
      return this.session.subscribe('session.tabs.subscribe', params, 'session.tabs.unsubscribe',
        (id: string): TabUnsubscribe => ({ worktree, subscriptionId: id }),
        (value?: Object, error?: Error) => listener(value as SessionTabsEvent | undefined, error), this.readTimeout, false);
    }
    const existing = this.tabStreams.get(key);
    if (existing && !existing.ended) {
      existing.listeners.add(listener);
      if (existing.latestEvent && existing.latestEpoch === this.session.connectionEpoch) {
        try {
          listener(cloneSessionTabsEvent(existing.latestEvent));
        } catch {
          // A failing listener must not disrupt other observers on the shared stream.
        }
      }
      return {
        unsubscribe: async (): Promise<void> => {
          if (!existing.listeners.delete(listener) || existing.listeners.size > 0) return;
          if (this.tabStreams.get(key) === existing) this.tabStreams.delete(key);
          if (!existing.ended) {
            await existing.stream?.unsubscribe();
          }
        }
      };
    }
    const shared = new SharedTabStream(key, epoch);
    shared.listeners.add(listener);
    let endedSync = false;
    const stream = this.session.subscribe('session.tabs.subscribe', params, 'session.tabs.unsubscribe',
      (id: string): TabUnsubscribe => ({ worktree, subscriptionId: id }),
      (value?: Object, error?: Error) => {
        const event = value as SessionTabsEvent | undefined;
        if (error || event?.type === 'end') {
          endedSync = true;
          shared.ended = true;
          if (this.tabStreams.get(key) === shared) this.tabStreams.delete(key);
        } else if (isConfirmedTabFrame(event)) {
          shared.latestEvent = cloneSessionTabsEvent(event!);
          shared.latestEpoch = this.session.connectionEpoch;
        }
        Array.from(shared.listeners).forEach(callback => {
          if (!shared.listeners.has(callback)) return;
          try {
            callback(event ? cloneSessionTabsEvent(event) : undefined, error);
          } catch {
            // A detached observer must not interrupt sibling observers of this worktree.
          }
        });
      }, this.readTimeout, false);
    shared.stream = stream;
    if (!endedSync && shared.listeners.size > 0) {
      this.tabStreams.set(key, shared);
    }
    return {
      unsubscribe: async (): Promise<void> => {
        if (!shared.listeners.delete(listener) || shared.listeners.size > 0) return;
        if (this.tabStreams.get(key) === shared) this.tabStreams.delete(key);
        await shared.stream?.unsubscribe();
      }
    };
  }

  async readTerminal(params: TerminalReadParams): Promise<TerminalReadResult> {
    return await this.session.call('terminal.read', params) as TerminalReadResult;
  }

  prepareTerminalCreateId(): string {
    return this.operationId();
  }

  async createTerminal(worktree: string, clientMutationId?: string): Promise<TerminalCreateResult> {
    const params: TerminalCreateParams = { worktree, activate: false, select: true, clientMutationId };
    return await this.session.call('session.tabs.createTerminal', params, 45000) as TerminalCreateResult;
  }

  async renameTerminal(terminal: string, title: string | null): Promise<void> {
    const params: TerminalRenameParams = { terminal, title };
    const result = await this.session.call('terminal.rename', params, this.readTimeout, false) as TerminalRenameResult;
    if (result?.rename?.handle !== terminal || result.rename.title !== title) {
      throw new RpcError('protocol', 'Terminal rename was not confirmed');
    }
  }

  async updateTerminalViewport(terminal: string, viewport: TerminalViewport): Promise<TerminalViewportResult> {
    const params: TerminalViewportParams = { terminal, client: this.session.terminalClient(), viewport };
    return await this.session.call('terminal.updateViewport', params) as TerminalViewportResult;
  }

  async fitTerminalViewport(terminal: string, viewport: TerminalViewport): Promise<void> {
    const params: TerminalDisplayModeParams = { terminal, client: this.session.terminalClient(), viewport, mode: 'auto' };
    await this.session.call('terminal.setDisplayMode', params);
    await this.updateTerminalViewport(terminal, viewport);
  }

  async acknowledgeTerminalOutput(streamToken: string, units: number): Promise<void> {
    const params: TerminalOutputAck = { streamToken, units };
    await this.session.call('terminal.ackOutput', params);
  }

  subscribeFittedTerminal(terminal: string, viewport: TerminalViewport,
    listener: (event?: TerminalEvent, error?: Error) => void, userIntent: boolean = false): SessionSubscription {
    const params: TerminalStreamParams = { terminal, client: this.session.terminalClient(), viewport,
      capabilities: { terminalBinaryStream: 1, outputAck: 1 }, snapshotByteBudget: 512 * 1024 };
    if (userIntent) {
      params.intent = 'user';
    }
    let stopBinary: (() => void) | undefined;
    const stream = this.session.subscribe('terminal.subscribe', params, 'terminal.unsubscribe',
      (id: string): TerminalUnsubscribe => ({ subscriptionId: terminal, requestId: id }),
      (value?: Object, error?: Error) => {
        const event = value as TerminalEvent | undefined;
        if (event?.type === 'subscribed' || event?.type === 'end' || error) {
          stopBinary?.();
          stopBinary = undefined;
        }
        if (event?.type === 'subscribed' && typeof event.streamId === 'number') {
          const decoder = new TerminalStreamDecoder(event.streamId);
          stopBinary = this.session.observeBinary(payload => {
            try {
              const decoded = decoder.accept(payload);
              if (decoded) {
                listener(decoded);
              }
            } catch (cause) {
              stopBinary?.();
              stopBinary = undefined;
              listener(undefined, cause as Error);
            }
          });
        }
        listener(event, error);
      }, 30000);
    return { unsubscribe: async (): Promise<void> => {
      stopBinary?.();
      await stream.unsubscribe();
    } };
  }

  subscribeTerminal(terminal: string, listener: (event?: TerminalEvent, error?: Error) => void,
    userIntent: boolean = false): SessionSubscription {
    // The upstream JSON stream takes a bare terminal handle. A mobile viewport client requires binary terminal framing.
    const params: TerminalSubscribeParams = { terminal };
    if (userIntent) {
      params.intent = 'user';
    }
    return this.session.subscribe('terminal.subscribe', params, 'terminal.unsubscribe',
      (id: string): TerminalUnsubscribe => ({ subscriptionId: terminal, requestId: id }),
      (value?: Object, error?: Error) => listener(value as TerminalEvent | undefined, error));
  }

  async sendTerminal(params: TerminalSendParams): Promise<TerminalSendResult> {
    return await this.session.call('terminal.send', params) as TerminalSendResult;
  }

  async sendFittedTerminal(params: TerminalSendParams): Promise<TerminalSendResult> {
    const input: TerminalSendParams = { terminal: params.terminal, text: params.text, enter: params.enter,
      interrupt: params.interrupt, client: this.session.terminalClient(), inputKind: params.inputKind };
    return await this.sendTerminal(input);
  }

  async readChat(params: ChatHistoryParams): Promise<ChatHistoryResult> {
    return await this.session.call('agentSession.history', params, this.readTimeout, false) as ChatHistoryResult;
  }

  async rewindCheckpoint(sessionId: string, itemId: string): Promise<RewindCheckpoint> {
    const params: SessionItemParams = { sessionId, itemId };
    return await this.session.call('agentSession.rewindCheckpoint', params, this.readTimeout, false) as RewindCheckpoint;
  }

  async rewindChat(sessionId: string, fence: number, fields: RewindFields): Promise<AgentMutationResult<RewindReceipt>> {
    const method = 'agentSession.rewind';
    // The host's restoreFiles branch can overwrite newer edits. This client only rewinds chat.
    const ordered: RewindFields = { expectedEpoch: fields.expectedEpoch, itemId: fields.itemId };
    const params: RewindParams = { envelope: this.chatEnvelope(sessionId, fence, method, ordered),
      expectedEpoch: ordered.expectedEpoch, itemId: ordered.itemId };
    return await this.session.call(method, params, 195000, false) as AgentMutationResult<RewindReceipt>;
  }

  async restartOffers(): Promise<RestartOffers> {
    return await this.session.call('agentSession.restartResumable', undefined, this.readTimeout, false) as RestartOffers;
  }

  async resumeChats(sessionIds: string[]): Promise<RestartOffers> {
    const params: SessionIdsParams = { sessionIds };
    return await this.session.call('agentSession.restartContinue', params, 600000, false) as RestartOffers;
  }

  async deleteChat(sessionId: string): Promise<DeleteChatResult> {
    const params: SessionIdParams = { sessionId };
    this.invalidateCatalog('botConversations');
    const result = await this.session.call('agentSession.delete', params, 120000, false) as DeleteChatResult;
    this.invalidateCatalog('botConversations');
    return result;
  }

  async modelCatalog(params: ModelCatalogParams): Promise<ModelCatalogResult> {
    return await this.session.call('agentSession.modelCatalog', params, params.waitForListing ? 65000 : 15000,
      false) as ModelCatalogResult;
  }

  async chatMcp(sessionId: string, operation: McpOperation): Promise<McpResult> {
    const params: McpParams = { sessionId, operation };
    return await this.session.call('agentSession.mcp', params, 45000, false) as McpResult;
  }

  async changeThreadGoal(sessionId: string, fence: number, change: GoalChange): Promise<AgentMutationResult<GoalReceipt>> {
    const method = 'agentSession.threadGoal';
    const ordered: GoalChange = { kind: change.kind, objective: change.objective, status: change.status };
    const fields: GoalFields = { change: ordered };
    const params: GoalParams = { envelope: this.chatEnvelope(sessionId, fence, method, fields), change: ordered };
    return await this.session.call(method, params, 195000, false) as AgentMutationResult<GoalReceipt>;
  }

  async skipAsyncQuestions(sessionId: string, itemId: string): Promise<OkResult> {
    const params: SessionItemParams = { sessionId, itemId };
    return await this.session.call('agentSession.skipAsyncQuestions', params, this.readTimeout, false) as OkResult;
  }

  async readChatImage(worktreeId: string, source: string, active: () => boolean): Promise<string> {
    if (source.startsWith('data:')) {
      return imageDataSource(source);
    }
    if (!source || source.length > 4096 || /^(?:https?:|content:|blob:)/i.test(source)) {
      return '';
    }
    if (!source.split(/[\\/]/).includes('agent-session-attachments')) {
      const params: HostChatImageParams = { worktree: 'id:' + worktreeId, path: source };
      const result = worktreeId ?
        await this.session.call('files.readChatImage', params, 15000, false) as FilePreview : undefined;
      return result?.isImage ? imageData(result.mimeType ?? '', result.content ?? '') : '';
    }
    const params: AttachmentParams = { path: source };
    try {
      const result = await this.session.call('agentSessionAttachment.read', params, 15000, false) as FilePreview;
      return result?.isImage ? imageData(result.mimeType ?? '', result.content ?? '') : '';
    } catch (error) {
      if (!(error instanceof RpcError) || error.message !== 'file_too_large') {
        throw error as Error;
      }
    }
    const mime = storedImageMime(source);
    if (!mime || !active()) {
      return '';
    }
    const probe = await this.readAttachmentPage({ path: source, offset: 0, length: 1 });
    if (!Number.isSafeInteger(probe.size) || probe.size <= 0 || probe.size > CHAT_IMAGE_MAX_BYTES ||
      !/^[a-f0-9]{64}$/.test(probe.snapshot)) {
      return '';
    }
    const parts: string[] = [];
    for (let offset = 0; offset < probe.size; offset += ATTACHMENT_RANGE_BYTES) {
      if (!active()) {
        return '';
      }
      const page = await this.readAttachmentPage({ path: source, offset, length: ATTACHMENT_RANGE_BYTES,
        expectedSnapshot: probe.snapshot });
      const expected = Math.min(probe.size - offset, ATTACHMENT_RANGE_BYTES);
      if (page.snapshot !== probe.snapshot || page.size !== probe.size || page.bytesRead !== expected ||
        page.eof !== (offset + expected === probe.size) || base64Size(page.contentBase64) !== expected) {
        return '';
      }
      parts.push(page.contentBase64);
    }
    return imageData(mime, parts.join(''));
  }

  private async readAttachmentPage(params: AttachmentParams): Promise<AttachmentPage> {
    return await this.session.call('agentSessionAttachment.readTextChunk', params, 15000, false) as AttachmentPage;
  }

  // The host-bound RPC object survives reconnects. Pin the authenticated socket and the runtime
  // that supplied this view. Chunk replies do not carry the envelope's host metadata.
  async downloadAttachment(path: string, runtimeId: string, connectionEpoch: number, active: () => boolean,
    write: (bytes: Uint8Array) => Promise<number>, progress: (received: number, size: number) => void,
    now: () => number = recoveryClock): Promise<number> {
    if (!botAttachmentFile(path)) {
      throw new RpcError('invalid_path', 'Invalid attachment');
    }
    let failure: Error | undefined;
    const check = (): void => {
      if (failure) {
        throw failure;
      }
      if (!active()) {
        throw new RpcError('canceled', 'Attachment request canceled');
      }
      if (this.session.state !== ConnectionState.Connected || this.session.connectionEpoch !== connectionEpoch) {
        throw new RpcError('disconnected', 'Connection changed');
      }
    };
    const verifyHost = async (): Promise<void> => {
      check();
      const status = await this.status();
      check();
      if (!runtimeId || status.runtimeId !== runtimeId) {
        throw new RpcError('disconnected', 'Runtime changed');
      }
      if (!Array.isArray(status.capabilities) || !status.capabilities.includes(ATTACHMENT_READ)) {
        throw new RpcError('attachment_unsupported', 'Desktop update required');
      }
    };
    await verifyHost();
    const concurrency = 2;
    const slowRangeMs = 4000;
    let window = 1;
    let snapshot: string | undefined = undefined;
    let size = -1;
    const readChunk = async (offset: number): Promise<Uint8Array> => {
      check();
      const params: AttachmentParams = { path, offset, length: ATTACHMENT_RANGE_BYTES };
      if (snapshot) {
        params.expectedSnapshot = snapshot;
      }
      const started = now();
      const page = await this.readAttachmentPage(params);
      const serviceMs = now() - started;
      check();
      if (typeof page?.snapshot !== 'string' || !/^[a-f0-9]{64}$/.test(page.snapshot) ||
        (snapshot !== undefined && (page.snapshot !== snapshot || size !== page.size))) {
        throw new RpcError('attachment_changed', 'Attachment changed');
      }
      if (offset === 0) {
        snapshot = page.snapshot;
        size = page.size;
      }
      if (!Number.isSafeInteger(size) || size < 0 || size > CHAT_ATTACHMENT_MAX_BYTES) {
        throw new RpcError('attachment_size', 'Invalid attachment size');
      }
      const expected = Math.min(ATTACHMENT_RANGE_BYTES, size - offset);
      if (expected <= 0 || page.bytesRead !== expected || page.eof !== (offset + expected === size) ||
        typeof page.contentBase64 !== 'string' || page.contentBase64.length !== Math.ceil(expected / 3) * 4) {
        throw new RpcError('attachment_incomplete', 'Invalid attachment chunk');
      }
      let bytes: Uint8Array;
      try {
        bytes = decodeCanonicalBase64(page.contentBase64);
      } catch {
        throw new RpcError('attachment_incomplete', 'Invalid attachment encoding');
      }
      if (bytes.byteLength !== expected) {
        throw new RpcError('attachment_incomplete', 'Invalid attachment length');
      }
      window = serviceMs < slowRangeMs ? concurrency : 1;
      return bytes;
    };

    // The first full range pins the snapshot. Keep later reads in offset order, even on a slow link.
    const pending: Promise<Uint8Array>[] = [];
    let nextOffset = 0;
    let offset = 0;
    try {
      do {
        check();
        while (pending.length < window && (nextOffset === 0 || nextOffset < size)) {
          const chunk = readChunk(nextOffset);
          // A sibling can fail even while a cache write is in progress.
          chunk.catch((error: Error) => { failure = failure ?? error; });
          pending.push(chunk);
          nextOffset += ATTACHMENT_RANGE_BYTES;
        }
        // Surface a failed later range immediately, but only write the head of the queue.
        if (pending.length > 1) {
          await Promise.race(pending);
        }
        const bytes = await pending[0];
        check();
        const expected = bytes.byteLength;
        const written = await write(bytes);
        check();
        if (written !== expected) {
          throw new RpcError('attachment_write', 'Incomplete cache write');
        }
        pending.shift();
        offset += written;
        progress(offset, size);
      } while (offset < size);
    } catch (error) {
      failure = failure ?? error as Error;
      throw failure;
    }
    if (offset !== size) {
      throw new RpcError('attachment_incomplete', 'Incomplete attachment');
    }
    await verifyHost();
    return size;
  }

  async readChatVisual(sessionId: string, file: string, active: () => boolean): Promise<string> {
    const params: VisualParams = { sessionId, file };
    const result = await this.session.call('agentSession.readVisual', params, 15000, false) as VisualReply;
    if (!result?.ok || typeof result.html !== 'string' || utf8(result.html).length > VISUAL_MAX_BYTES) {
      return '';
    }
    const images = new Map<string, string>();
    let remaining = 2 * 1024 * 1024;
    for (const src of visualImageSources(result.html)) {
      if (!active() || remaining <= 0) {
        break;
      }
      const data = await this.readVisualImage(sessionId, src, remaining, active).catch(() => '');
      if (data) {
        remaining -= Math.ceil(data.length * 3 / 4);
        images.set(src, data);
      }
    }
    return inlineVisualImages(result.html, images);
  }

  private async readVisualImage(sessionId: string, src: string, maxBytes: number, active: () => boolean): Promise<string> {
    let offset = 0;
    let revision = '';
    let size = 0;
    let mimeType = '';
    const parts: string[] = [];
    do {
      if (!active()) {
        return '';
      }
      const params: VisualImageParams = { sessionId, src, maxBytes, offset };
      const page = await this.session.call('agentSession.readVisualImage', params, 15000, false) as VisualImagePage;
      const length = base64Size(page?.base64);
      if (!page?.ok || !page.revision || page.offset !== offset || !Number.isSafeInteger(page.sizeBytes) ||
        page.sizeBytes > maxBytes || length <= 0 || offset + length > page.sizeBytes ||
        (offset + length < page.sizeBytes && length % 3 !== 0) ||
        (offset > 0 && (page.revision !== revision || page.sizeBytes !== size || page.mimeType !== mimeType))) {
        return '';
      }
      revision = page.revision;
      size = page.sizeBytes;
      mimeType = page.mimeType;
      parts.push(page.base64);
      offset += length;
    } while (offset < size);
    return imageData(mimeType, parts.join(''));
  }

  get lastChatStatusFailure(): ChatStatusFailureKind {
    return this.chatStatusFailureKind;
  }

  observeChatStatus(sessionId: string, listener: (status: ChatStatus | undefined, confirmed: boolean) => void): () => void {
    return this.observeChatStatuses((statuses, ready, failed, _generation, event) => {
      // Only a complete snapshot or an explicit removal can establish that a question is gone.
      const removed = event?.type === 'removed' && event.sessionIds?.includes(sessionId) === true;
      listener(statuses.get(sessionId), removed || (ready && !failed));
    });
  }

  // Replace a timed-out or malformed generation without keeping the broken stream alive.
  retryChatStatuses(generation: number): void {
    if (this.chatStatusEpoch !== this.session.connectionEpoch) return;
    if (this.chatStatusReady && !this.chatStatusFailed) return;
    if (this.chatStatusStream && generation !== this.statusGeneration) return;
    const kind: ChatStatusFailureKind = this.chatStatusFailed ? this.chatStatusFailureKind : 'timeout';
    this.closeChatStatusStream(false, this.chatStatuses.size > 0, kind);
    this.ensureChatStatusStream();
  }

  private closeChatStatusStream(failed: boolean, preserveReadable: boolean = false,
    failureKind: ChatStatusFailureKind = 'none'): void {
    const stream = this.chatStatusStream;
    this.statusGeneration++;
    this.chatStatusStream = undefined;
    this.chatStatusReady = false;
    this.chatStatusFailed = failed;
    this.chatStatusFailureKind = failed ? failureKind : 'none';
    if (!preserveReadable) {
      this.chatStatuses.clear();
    }
    stream?.unsubscribe().catch(() => {});
  }

  private publishChatStatuses(event?: ChatStatusEvent): void {
    this.chatStatusListeners.forEach(read => {
      try {
        read(event);
      } catch {
        // A detached page must not interrupt the other consumers of this host stream.
      }
    });
  }

  private startChatStatusStream(): void {
    const generation = ++this.statusGeneration;
    const epoch = this.session.connectionEpoch;
    this.chatStatusEpoch = epoch;
    this.chatStatusFailed = false;
    this.chatStatusFailureKind = 'none';
    const stream = this.session.subscribe('agentSession.subscribeStatus', undefined, '', () => undefined,
      (value?: Object, error?: Error) => {
        if (generation !== this.statusGeneration || epoch !== this.session.connectionEpoch) return;
        const event = value as ChatStatusEvent | undefined;
        if (error || event?.type === 'end') {
          this.closeChatStatusStream(true, this.chatStatuses.size > 0, 'disconnected');
          this.publishChatStatuses(error ? undefined : event);
          return;
        }
        if (event?.type === 'snapshot') {
          if (isValidChatStatusSnapshot(event)) {
            this.chatStatusReady = true;
            this.chatStatusFailed = false;
            this.chatStatusFailureKind = 'none';
            this.chatStatuses.clear();
            event.sessions!.forEach(status => this.chatStatuses.set(status.sessionId, status));
            this.publishChatStatuses(event);
          } else {
            // Malformed/truncated snapshot (e.g. missing sessions): retire the bad stream immediately
            // so future refreshes open a fresh stream, while preserving previously readable state.
            this.closeChatStatusStream(true, this.chatStatuses.size > 0, 'malformed');
            this.publishChatStatuses(undefined);
          }
          return;
        }
        if (event?.type === 'status' && event.session) {
          this.chatStatuses.set(event.session.sessionId, event.session);
        } else if (event?.type === 'removed') {
          event.sessionIds?.forEach(id => this.chatStatuses.delete(id));
        }
        this.publishChatStatuses(event);
      });
    // A synchronous end or malformed snapshot can invalidate a stream before subscribe returns.
    if (generation !== this.statusGeneration) {
      stream.unsubscribe().catch(() => {});
      return;
    }
    this.chatStatusStream = stream;
    if (!this.chatStatusReady && !this.chatStatusFailed) this.publishChatStatuses();
  }

  private ensureChatStatusStream(): void {
    if (this.chatStatusEpoch !== this.session.connectionEpoch) {
      if (this.chatStatusStream) this.closeChatStatusStream(false, false, 'none');
      else this.chatStatuses.clear();
      // Observers from a previous connection cannot consume or keep the new stream alive.
      this.chatStatusListeners.clear();
    }
    if (this.chatStatusStream) return;
    try {
      this.startChatStatusStream();
    } catch (error) {
      this.closeChatStatusStream(true, this.chatStatuses.size > 0, 'disconnected');
      this.publishChatStatuses();
      throw error as Error;
    }
  }

  observeChatStatuses(listener: (statuses: Map<string, ChatStatus>, ready: boolean, failed: boolean,
    generation: number, event?: ChatStatusEvent) => void): () => void {
    const epoch = this.session.connectionEpoch;
    const notify = (event?: ChatStatusEvent): void => {
      if (epoch === this.session.connectionEpoch) {
        listener(this.chatStatuses, this.chatStatusReady, this.chatStatusFailed, this.statusGeneration, event);
      }
    };
    this.ensureChatStatusStream();
    this.chatStatusListeners.add(notify);
    notify();
    return () => {
      if (!this.chatStatusListeners.delete(notify) || this.chatStatusListeners.size) return;
      this.closeChatStatusStream(false);
    };
  }

  async readChatOptions(sessionId: string): Promise<ChatOptions> {
    const params: ChatParams = { sessionId };
    return await this.session.call('agentSession.options', params, 12000, false) as ChatOptions;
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
    if (!Number.isSafeInteger(byteLength) || byteLength < 0) {
      throw new Error('Invalid chat attachment file size');
    }
    if (byteLength > CHAT_ATTACHMENT_MAX_BYTES) {
      throw new Error('Chat attachment is too large');
    }
    // Reconnect can reuse both RuntimeRpc and HostSession. Upload IDs belong
    // to the original connection, including the best-effort cancellation.
    const epoch = this.session.connectionEpoch;
    const current = (): boolean => this.session.connectionEpoch === epoch && active();
    // The attachment or its target can disappear while the picker awaits fileIo.stat.
    if (!current()) {
      throw new RpcError('disconnected', 'Attachment upload canceled');
    }
    const start: ChatAttachmentStartParams = { sessionId, name, byteLength };
    const upload = await this.session.call('agentSessionAttachment.uploadStart', start) as ChatAttachmentUpload;
    if (typeof upload?.uploadId !== 'string' || !upload.uploadId) {
      throw new RpcError('protocol', 'Invalid attachment upload id');
    }
    try {
      let offset = 0;
      do {
        if (!current()) {
          throw new RpcError('disconnected', 'Attachment upload canceled');
        }
        const length = Math.min(byteLength - offset, CHAT_ATTACHMENT_CHUNK_BYTES);
        const bytes = length === 0 ? new Uint8Array(0) : await read(length);
        if ((length > 0 && bytes.length === 0) || bytes.length > length) {
          throw new Error('Chat attachment file changed');
        }
        if (!current()) {
          throw new RpcError('disconnected', 'Attachment upload canceled');
        }
        const params: ChatAttachmentAppendParams = {
          uploadId: upload.uploadId, offset, contentBase64: bytes.length ? toBase64(bytes) : ''
        };
        const receipt = await this.session.call('agentSessionAttachment.uploadAppend', params) as ChatAttachmentAppendReceipt;
        if (!current()) throw new RpcError('disconnected', 'Attachment upload canceled');
        offset += bytes.length;
        if (receipt?.receivedBytes !== offset) {
          throw new RpcError('protocol', 'Invalid attachment upload offset');
        }
        onProgress?.(offset, byteLength);
      } while (offset < byteLength);
      if (!current()) {
        throw new RpcError('disconnected', 'Attachment upload canceled');
      }
      const stored = await this.session.call('agentSessionAttachment.uploadCommit', upload) as UploadedChatAttachment;
      if (!current()) throw new RpcError('disconnected', 'Attachment upload canceled');
      if (typeof stored?.path !== 'string' || !stored.path || stored.byteLength !== byteLength) {
        throw new RpcError('protocol', 'Invalid attachment upload receipt');
      }
      return stored;
    } catch (error) {
      if (this.session.connectionEpoch === epoch) {
        await this.session.call('agentSessionAttachment.uploadAbort', upload).catch(() => undefined);
      }
      throw error as Error;
    }
  }

  private rejectedPredictionEpoch = -1;

  subscribeChat(sessionId: string, listener: (event?: ChatEvent, error?: Error, negotiated?: boolean) => void,
    cursor?: JournalCursor, ask: boolean = false): SessionSubscription {
    const epoch = this.session.connectionEpoch;
    let generation = 0;
    let current: SessionSubscription | undefined;
    let closed = false;
    const start = (suggestions: boolean): void => {
      const version = ++generation;
      const params: ChatParams = { sessionId, cursor };
      if (suggestions) params.capabilities = { promptSuggestions: 1 };
      let received = false;
      const handle = this.session.subscribe('agentSession.subscribe', params, 'agentSession.unsubscribe',
        (id: string): ChatUnsubscribe => ({ sessionId, subscriptionId: id }),
        (value?: Object, error?: Error) => {
          if (closed || generation !== version || epoch !== this.session.connectionEpoch) return;
          const code = (error as RpcError | undefined)?.code;
          if (suggestions && !received && (code === 'invalid_params' || code === 'unsupported_capability' ||
            code === 'INVALID_PARAMS' || code === 'bad_request')) {
            this.rejectedPredictionEpoch = epoch;
            current?.unsubscribe().catch(() => {});
            try {
              start(false);
            } catch (fallback) {
              listener(undefined, fallback as Error, false);
            }
            return;
          }
          received = true;
          listener(value as ChatEvent | undefined, error, suggestions);
        });
      if (version === generation) current = handle;
      else handle.unsubscribe().catch(() => {});
    };
    start(ask && this.rejectedPredictionEpoch !== epoch);
    return { unsubscribe: async (): Promise<void> => {
      if (closed) return;
      closed = true;
      await current?.unsubscribe();
    } };
  }

  prepareChatMessage(sessionId: string, fence: number, text: string, imagePaths: string[] = [],
    filePaths: string[] = [], queue: boolean = false): ChatSendParams {
    const content = [text.trimEnd(), ...filePaths.map(workspaceReference)].filter(part => part.length > 0).join('\n');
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
    const delivery = queue ? 'queue-if-active' : undefined;
    const fields: ChatFields = { body, delivery };
    return { envelope: this.chatEnvelope(sessionId, fence, 'agentSession.send', fields), body, delivery };
  }

  async sendChat(message: ChatSendParams, extendOnKeepalive: boolean = true): Promise<ChatSendResult> {
    return await this.session.call('agentSession.send', message, 90000, extendOnKeepalive) as ChatSendResult;
  }

  async chatSendRecorded(sessionId: string, clientMessageId: string): Promise<RecordedSend> {
    const params: RecordedSendParams = { sessionId, clientMessageId };
    return await this.session.call('agentSession.sendRecorded', params) as RecordedSend;
  }

  async chatCommands(sessionId: string): Promise<SlashCommandReply> {
    const params: ChatParams = { sessionId };
    return await this.session.call('agentSession.commands', params, 30000) as SlashCommandReply;
  }

  async chatUsage(sessionId: string): Promise<ChatUsage> {
    const params: ChatParams = { sessionId };
    return await this.session.call('agentSession.accountUsage', params, 45000) as ChatUsage;
  }

  async hostUsage(refresh: boolean): Promise<HostUsage> {
    const epoch = this.session.connectionEpoch;
    if (!refresh && this.readingUsage && this.usageEpoch === epoch) return this.readingUsage;
    // Omitting either flag can trigger a desktop refresh. Only explicit user intent may do that.
    const params: HostUsageParams = { refreshUsage: refresh, refreshStaleUsage: false };
    const read = this.session.call('accounts.list', params, 45000) as Promise<HostUsage>;
    if (refresh) return read;
    this.usageEpoch = epoch;
    this.readingUsage = read;
    try {
      return await read;
    } finally {
      if (this.readingUsage === read) this.readingUsage = undefined;
    }
  }

  subscribeUsage(listener: (snapshot: HostUsage) => void): UsageSubscription {
    let subscriptionId = '';
    let readyEpoch = -1;
    let closing = false;
    let timer = -1;
    let settle: ((result: UsageFirstFrame) => void) | undefined;
    const firstSnapshot = new Promise<UsageFirstFrame>(resolve => { settle = resolve; });
    const finish = (result: UsageFirstFrame): void => {
      if (!settle) return;
      clearTimeout(timer);
      settle(result);
      settle = undefined;
    };
    const timeout = this.readTimeout;
    const stream = this.session.subscribe('accounts.subscribe', undefined, 'accounts.unsubscribe',
      (_id: string): SubscriptionParams | undefined => subscriptionId && readyEpoch === this.session.connectionEpoch ?
        { subscriptionId } : undefined,
      (value?: Object, error?: Error) => {
        const event = value as HostUsageEvent | undefined;
        if (error || event?.type === 'end') {
          const code = error instanceof RpcError ? error.code : '';
          finish(code === 'timeout' ? 'timeout' :
            ['method_not_found', 'METHOD_NOT_FOUND', 'unknown_method', 'method_not_supported',
              'capability_missing', 'unsupported'].includes(code) ? 'unsupported' : 'failed');
          return;
        }
        if (event?.type === 'ready') {
          subscriptionId = event.subscriptionId ?? '';
          readyEpoch = this.session.connectionEpoch;
        }
        if (closing && subscriptionId && readyEpoch === this.session.connectionEpoch) {
          stream.unsubscribe().catch(() => {});
        } else if (!closing && event?.snapshot?.rateLimits) {
          finish('snapshot');
          listener(event.snapshot);
        }
      }, timeout, false, () => !closing);
    // A ready-only frame cancels the RPC's first-message timer. Bound the wait for actual meters too.
    if (settle) timer = setTimeout(() => finish('timeout'), timeout);
    return {
      firstSnapshot,
      unsubscribe: async (): Promise<void> => {
        if (closing) return;
        closing = true;
        finish('closed');
        // A late ready still supplies the server id needed to release this watcher on the original socket.
        if ((subscriptionId && readyEpoch === this.session.connectionEpoch) ||
          this.session.state !== ConnectionState.Connected) {
          await stream.unsubscribe();
        }
      }
    };
  }

  prepareConversationCommand(sessionId: string, fence: number, command: string, instructions?: string,
    queue: boolean = false): ConversationCommand {
    const delivery = command === 'compact' && queue ? 'queue-if-active' : undefined;
    const fields: ConversationCommandFields = { command, delivery, instructions };
    const envelope = this.chatEnvelope(sessionId, fence, 'agentSession.conversationCommand', fields);
    return { command, delivery, instructions, envelope };
  }

  async conversationCommand(params: ConversationCommand): Promise<AgentMutationResult<ConversationCommandReceipt>> {
    return await this.session.call('agentSession.conversationCommand', params, 195000) as
      AgentMutationResult<ConversationCommandReceipt>;
  }

  async writeQueue(sessionId: string, fence: number, method: string,
    messageId?: string, beforeMessageId?: string | null, edit?: QueueEdit,
    text?: string): Promise<AgentMutationResult<QueueMutationReceipt>> {
    // 1.4.322 rejects extra keys. Never reuse an edit's fingerprint for a send on 1.4.323 either.
    if (method === 'agentSession.queuedMessageSend') {
      const send: QueuedMessageFields = { messageId };
      const params: QueuedMessageParams = { envelope: this.chatEnvelope(sessionId, fence, method, send), messageId };
      return await this.session.call(method, params) as AgentMutationResult<QueueMutationReceipt>;
    }
    const fields: QueuedMessageFields = { beforeMessageId, expectedBodyFingerprint: edit?.expectedBodyFingerprint,
      messageId, text };
    const envelope = this.chatEnvelope(sessionId, fence, method, fields);
    const params: QueuedMessageParams = { envelope, beforeMessageId, expectedBodyFingerprint: fields.expectedBodyFingerprint,
      messageId, text };
    return await this.session.call(method, params) as AgentMutationResult<QueueMutationReceipt>;
  }

  // Handles are shared by panes on one transport. A later claim of the same
  // wire ID supersedes even an acquire whose reply is still in flight.
  private readonly queueOwners = new Map<string, number>();
  private queueSerial = 0;

  claimQueueEdit(sessionId: string, edit: QueueEdit): (finish: boolean) => boolean {
    const epoch = this.session.connectionEpoch;
    const key = JSON.stringify([epoch, sessionId, edit.messageId, edit.editId]);
    const ticket = ++this.queueSerial;
    this.queueOwners.set(key, ticket);
    return (finish: boolean): boolean => {
      if (this.queueOwners.get(key) !== ticket) return false;
      if (finish) this.queueOwners.delete(key);
      return this.session.connectionEpoch === epoch;
    };
  }

  prepareQueueEdit(sessionId: string, message: QueuedMessage): QueueEdit | undefined {
    const text = editableQueueText(message);
    if (text === undefined || message.steers || message.body.blocks?.[0].type !== 'text') {
      return undefined;
    }
    const body: ChatTextBody = { blocks: [{ text, type: 'text' }], kind: 'message', role: 'user' };
    const fields: ChatFields = { body };
    return { messageId: message.messageId, editId: this.operationId(), originalText: text,
      expectedBodyFingerprint: this.chatFingerprint(sessionId, 'agentSession.send', fields) };
  }

  async holdQueueEdit(sessionId: string, edit: QueueEdit, action: string): Promise<QueueHoldReceipt> {
    const params: QueueHoldParams = { sessionId, messageId: edit.messageId, editId: edit.editId, action,
      expectedBodyFingerprint: action === 'acquire' ? edit.expectedBodyFingerprint : undefined };
    return await this.session.call('agentSession.queuedMessageEditHold', params) as QueueHoldReceipt;
  }

  private operationId(): string {
    return Date.now().toString() + '-' + toHex(this.random.bytes(16));
  }

  private chatEnvelope(sessionId: string, fence: number | null, method: string, fields: Object): MutationEnvelope {
    if (fence !== null && (!Number.isSafeInteger(fence) || fence < 1)) {
      throw new Error('A current runtime fence is required');
    }
    return {
      sessionId, clientOperationId: this.operationId(),
      expectedRuntimeFence: fence, payloadFingerprint: this.chatFingerprint(sessionId, method, fields)
    };
  }

  private chatFingerprint(sessionId: string, method: string, fields: Object): string {
    const fingerprint: ChatFingerprint = { fields, method, sessionId };
    return toHex(sha256(utf8(JSON.stringify(fingerprint))));
  }
}

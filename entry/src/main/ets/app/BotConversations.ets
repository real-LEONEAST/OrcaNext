import { ChatStatus } from '../rpc/AgentSessionExtras';
import { snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import { AgentTarget, sessionIdForPane } from '../rpc/AgentActivity';
import { BOTS_MOBILE, botFolderWorktreeTarget, botMethodUnavailable, countRunningWorkers } from '../rpc/BotRpc';
import { RpcError } from '../rpc/RpcConnection';
import { BotConversation, DesktopBot, RuntimeBotChatTreeRow, RuntimeRpc, SessionTab, SessionTabs } from '../rpc/RuntimeRpc';
import { ChatTailCache } from '../storage/ChatTailCache';
import { CACHE_AGE_MS } from '../storage/CachePolicy';

export function cachedBotHome(cache: ChatTailCache, hostId: string, bot: DesktopBot,
  chat?: BotConversation, identity?: string): BotConversation | undefined {
  if (identity !== undefined) {
    const scoped = cache.localPreview(hostId, identity, chat?.liveSessionId ?? '', '', '', bot.id);
    if (!scoped) return undefined;
    if (chat) return chat.home && !chat.closed && chat.liveSessionId === scoped.sessionId ? chat : undefined;
    return { id: scoped.sessionId, liveSessionId: scoped.sessionId, title: null, home: true,
      agent: bot.agent ?? '', agentSource: 'bot', worktreeId: bot.folderWorkspaceId };
  }
  if (chat) {
    return chat.home && !chat.closed && chat.liveSessionId && cache.read(hostId, chat.liveSessionId) ? chat : undefined;
  }
  const page = cache.botHome(hostId, bot.id);
  return page ? { id: page.sessionId, liveSessionId: page.sessionId, title: null, home: true,
    agent: bot.agent ?? '', agentSource: 'bot', worktreeId: bot.folderWorkspaceId } : undefined;
}

// An explicit tap can enter the Bot detail before the host has resolved its home.
// Empty ids never mount a ChatPane, subscribe to a chat, or become a launch target.
export function pendingBotHome(bot: DesktopBot): BotConversation {
  return { id: '', title: null, home: true, agent: bot.agent ?? '', worktreeId: bot.folderWorkspaceId };
}

// Start the scoped disk read before entering detail. Enter synchronously so
// the existing verifyHome path can run concurrently, without opening twice.
// Both the warm target and the late preview are display-only.
export function beginBotHome(cache: ChatTailCache, hostId: string, bot: DesktopBot, identity: string,
  current: () => boolean, enter: (chat: BotConversation, verifyHome: boolean,
    preview?: Promise<BotConversation | undefined>) => void): void {
  if (!hostId || !identity || !bot.id || !current()) return;
  const cached = cachedBotHome(cache, hostId, bot, undefined, identity);
  const botId = bot.id;
  const reading = cached ? undefined : cache.hydrateHome(hostId, identity, botId);
  const preview = reading?.then((page): BotConversation | undefined => {
    if (!page || !current() || bot.id !== botId || page.pairing !== identity || page.hostId !== hostId ||
      page.homeBotId !== botId) return undefined;
    const chat = cachedBotHome(cache, hostId, bot, undefined, identity);
    return chat?.liveSessionId === page.sessionId ? chat : undefined;
  }).catch(() => undefined);
  enter(cached ?? pendingBotHome(bot), true, preview);
}

// Legacy RPC adapters only expose status(). This path consumes capabilities
// alone. Live runtime identity and attachment verification still use status().
export async function botCapabilities(rpc: RuntimeRpc): Promise<string[] | undefined> {
  try {
    const status = await (rpc.readHostCapabilities ? rpc.readHostCapabilities() : rpc.status());
    return status?.capabilities ?? [];
  } catch {
    return undefined;
  }
}

// Callers that navigate, launch or mark read must await a live directory. A preview
// deliberately has no tabs or capabilities and is never returned on that path.
class DirectoryScope {
  readonly hostId: string;
  readonly identity: string;
  readonly epoch: number;
  readonly requests = new Map<string, number>();
  readonly homeRequests = new Map<string, number>();
  readonly homeVersions = new Map<string, number>();
  readonly homeValues = new Map<string, string>();
  readonly current: () => boolean;

  constructor(hostId: string, identity: string, epoch: number, current: () => boolean) {
    this.current = current;
    this.hostId = hostId;
    this.identity = identity;
    this.epoch = epoch;
  }
}

const directories = new WeakMap<RuntimeRpc, DirectoryScope>();

export function bindBotDirectory(rpc: RuntimeRpc, hostId: string, identity: string, epoch: number,
  current: () => boolean = () => true): void {
  const prior = directories.get(rpc);
  if (identity && (prior?.hostId !== hostId || prior.identity !== identity || prior.epoch !== epoch)) {
    directories.set(rpc, new DirectoryScope(hostId, identity, epoch, current));
  }
}

export interface DirectoryPreview {
  chats: BotConversation[];
  stale: boolean;
  lastSyncedAt: number;
}

export async function previewBotDirectory(hostId: string, identity: string, botId: string,
  current: () => boolean): Promise<DirectoryPreview | undefined> {
  const page = await snapshots.read(hostId, snapshotKind('chats', identity, botId));
  return current() && page?.payload.chats ?
    { chats: page.payload.chats, stale: true, lastSyncedAt: page.savedAt } : undefined;
}

export interface BotDirectory {
  chats: BotConversation[];
  chatsError?: Error;
  tabs?: SessionTabs;
}

export interface BotTabsResult {
  kind: 'placeholder' | 'unsupported' | 'ready';
  snapshot?: SessionTabs;
}

// Keep the previous same-scope frame while publication is pending. An
// empty:* frame, in contrast, is a confirmed snapshot even with zero tabs.
export async function readBotTabsResult(rpc: RuntimeRpc, bot: DesktopBot): Promise<BotTabsResult> {
  const worktree = botFolderWorktreeTarget(bot.folderWorkspaceId);
  if (!worktree) return { kind: 'unsupported' };
  try {
    const snapshot = await rpc.listTabs(worktree);
    if (botFolderWorktreeTarget(snapshot?.worktree) !== worktree || !Array.isArray(snapshot?.tabs)) {
      throw new RpcError('protocol', 'Unexpected Bot tab snapshot');
    }
    if (snapshot.publicationEpoch === 'none' || snapshot.publicationEpoch?.startsWith('none:')) {
      return { kind: 'placeholder' };
    }
    return { kind: 'ready', snapshot };
  } catch (error) {
    if (error instanceof RpcError && botMethodUnavailable(error.code)) {
      return { kind: 'unsupported' };
    }
    throw error as Error;
  }
}

export async function readBotTabs(rpc: RuntimeRpc, bot: DesktopBot): Promise<SessionTabs | undefined> {
  return (await readBotTabsResult(rpc, bot)).snapshot;
}

function tabAgent(tabs: SessionTab[], sessionId: string, workspace: string): string {
  const matches = tabs.filter(tab => tab.sessionId === sessionId && !!tab.agent?.trim() && !tab.closed &&
    (!tab.worktreeId || botFolderWorktreeTarget(tab.worktreeId) === workspace));
  return matches.length === 1 ? matches[0].agent! : '';
}

function restoreAgent(rpc: RuntimeRpc, bot: DesktopBot, chat: BotConversation, snapshot?: SessionTabs,
  selected?: BotConversation): void {
  const workspace = botFolderWorktreeTarget(bot.folderWorkspaceId);
  if (chat.worktreeId && botFolderWorktreeTarget(chat.worktreeId) !== workspace) {
    return;
  }
  const session = chat.liveSessionId ?? chat.sessionId ?? chat.id;
  const selectedId = selected?.liveSessionId ?? selected?.sessionId ?? selected?.id;
  const explicit = selected?.agentSource === 'selected' && selectedId === session &&
    (!selected.worktreeId || botFolderWorktreeTarget(selected.worktreeId) === workspace) ? selected.agent : '';
  const tabs = snapshot && !snapshot.agentSessionsUnverifiable ? snapshot.tabs : [];
  const published = chat.closed ? '' : tabAgent(tabs, session, workspace) || tabAgent(tabs, chat.id, workspace);
  const remembered = rpc.selectedBotAgent?.(bot.id, session);
  const legacy = chat.agent && chat.agentSource !== 'bot' ? chat.agent : '';
  chat.agent = explicit || published || remembered || legacy || bot.agent || '';
  chat.agentSource = explicit ? 'selected' : published ? 'tab' : remembered ? 'selected' : legacy ? chat.agentSource : 'bot';
}

async function readChats(rpc: RuntimeRpc, bot: DesktopBot, mobile: boolean, force: boolean = false): Promise<BotConversation[]> {
  if (!mobile) {
    return (await (force ? rpc.listBotConversations(bot.id, true) : rpc.listBotConversations(bot.id))).chats;
  }
  const tree = await (force ? rpc.readBotChatTree(bot.id, true) : rpc.readBotChatTree(bot.id));
  // "run" addresses a terminal. Only the desktop can certify a successful,
  // run-only conversation via foldableRunOf.
  return tree.chats.filter(row => !row.run).map((row: RuntimeBotChatTreeRow): BotConversation => {
    const workers = row.running ?? [];
    const runningWorkers = row.closed ? 0 : countRunningWorkers(row.running, row.runningTotal);
    const replying = !row.closed && row.live === 'replying';
    return {
      id: row.chatId, title: row.title, home: row.origin === 'home', closed: row.closed,
      liveSessionId: row.liveSessionId ?? row.chatId, agent: '', worktreeId: bot.folderWorkspaceId,
      origin: row.origin, originLabel: row.originLabel, foldableRunOf: row.foldableRunOf,
      lastActiveAt: row.lastActiveAt, unread: !!row.unread || !!row.unseen,
      activityUnread: row.activityUnread ?? row.unread, unseen: row.unseen, turnDone: row.turnDone,
      ownNeedsYou: !row.closed && row.live === 'needs-you',
      waitingWorkers: row.closed ? [] : workers.filter(worker => worker.state === 'needs-you'),
      needsYou: !row.closed && (row.live === 'needs-you' || workers.some(worker => worker.state === 'needs-you')),
      replying,
      runningWorkers,
      working: replying || runningWorkers > 0
    };
  });
}

export async function readBotDirectory(rpc: RuntimeRpc, bot: DesktopBot, mobile: boolean,
  selected?: BotConversation, pendingTabs?: Promise<SessionTabs | undefined>,
  onTree?: (chats: BotConversation[]) => void, force: boolean = false): Promise<BotDirectory> {
  const scope = directories.get(rpc);
  const ticket = (scope?.requests.get(bot.id) ?? 0) + 1;
  scope?.requests.set(bot.id, ticket);
  const homeTicket = (scope?.homeRequests.get(bot.id) ?? 0) + 1;
  scope?.homeRequests.set(bot.id, homeTicket);
  const published = (pendingTabs ?? readBotTabs(rpc, bot)).catch(() => undefined);
  let chats: BotConversation[];
  try {
    chats = await readChats(rpc, bot, mobile, force);
  } catch (error) {
    const tabs = await published;
    if (!tabs) {
      throw error as Error;
    }
    // A partial read must never replace a verified directory or its cached preview.
    return { chats: [], chatsError: error as Error, tabs };
  }
  onTree?.(chats);
  const tabs = await published;
  for (const chat of chats) {
    restoreAgent(rpc, bot, chat, tabs, selected);
  }
  if (scope && directories.get(rpc) === scope && scope.requests.get(bot.id) === ticket && scope.current()) {
    snapshots.write(scope.hostId, snapshotKind('chats', scope.identity, bot.id), { chats });
    const home = chats.find(chat => chat.home && !chat.closed);
    if (scope.homeRequests.get(bot.id) === homeTicket) {
      const target = home?.liveSessionId ?? home?.sessionId ?? '';
      snapshots.write(scope.hostId, snapshotKind('home', scope.identity, bot.id), { home: target });
      scope.homeVersions.set(bot.id, (scope.homeVersions.get(bot.id) ?? 0) + 1);
      scope.homeValues.set(bot.id, target);
    }
  }
  return { chats, tabs };
}

export async function readBotConversations(rpc: RuntimeRpc, bot: DesktopBot, mobile: boolean,
  selected?: BotConversation, includeTabs: boolean = true, force: boolean = false): Promise<BotConversation[]> {
  // Items only need the tree. Do not wait for tabs or overwrite the richer directory snapshot.
  if (!includeTabs) return readChats(rpc, bot, mobile, force);
  const directory = await readBotDirectory(rpc, bot, mobile, selected, undefined, undefined, force);
  if (directory.chatsError) {
    throw directory.chatsError;
  }
  return directory.chats;
}

export interface BotChatAsk {
  key: string;
  chat: BotConversation;
  title: string;
  question: string;
  isWorker?: boolean;
  workerKey?: string;
  workerPaneKey?: string;
  workerDispatchId?: string;
}

export function resolveBotAskTarget(ask: BotChatAsk, chats: BotConversation[]): BotConversation {
  if (ask.isWorker && ask.workerPaneKey) {
    const workerSession = sessionIdForPane(ask.workerPaneKey);
    if (workerSession) {
      const direct = chats.find(row => !row.closed && (row.liveSessionId === workerSession || row.id === workerSession));
      if (direct) {
        return direct;
      }
    }
  }
  return ask.chat;
}

// Use only sessions owned by this bot's current directory. Status is host-wide.
export function botChatAsks(chats: BotConversation[], statuses?: Map<string, ChatStatus>): BotChatAsk[] {
  const rows: BotChatAsk[] = [];
  const seen = new Set<string>();
  const workerIds = new Set<string>();
  const workerSessionIds = new Set<string>();
  // Pre-collect worker sessions owned by a parent chat so a standalone row for the same session never duplicates an ask.
  for (const chat of chats) {
    if (chat.closed) continue;
    for (const worker of chat.waitingWorkers ?? []) {
      const workerSession = worker.paneKey ? sessionIdForPane(worker.paneKey) : '';
      if (workerSession) {
        workerSessionIds.add(workerSession);
      }
    }
  }
  for (const chat of chats) {
    const id = chat.liveSessionId || chat.sessionId || chat.id;
    if (chat.closed || !id || !chat.id || seen.has(id)) continue;
    seen.add(id);
    const candidate = statuses?.get(id);
    const status = candidate?.sessionId === id ? candidate : undefined;
    const question = status?.awaitsQuestion;
    const pending = question?.itemId && question.itemId !== status?.asyncQuestionsSkippedThrough ? question : undefined;
    const blocking = status?.awaitsBlockingQuestion;
    if (!workerSessionIds.has(id) && ((chat.ownNeedsYou ?? chat.needsYou) || pending || blocking)) {
      const text = blocking?.text ?? pending?.text;
      rows.push({ key: 'chat:' + id, chat, title: chat.title ?? '', question: typeof text === 'string' ? text : '',
        isWorker: false });
    }
    for (const worker of chat.waitingWorkers ?? []) {
      const key = worker.key || worker.dispatchId || worker.paneKey;
      const dedupeKey = worker.dispatchId || worker.paneKey || key;
      if (key && dedupeKey && !workerIds.has(dedupeKey) && !rows.some(row => row.key === 'worker:' + key)) {
        workerIds.add(dedupeKey);
        const workerSession = worker.paneKey ? sessionIdForPane(worker.paneKey) : '';
        const workerStatus = workerSession ? statuses?.get(workerSession) : undefined;
        const wBlocking = workerStatus?.awaitsBlockingQuestion;
        const wPending = workerStatus?.awaitsQuestion?.itemId &&
          workerStatus.awaitsQuestion.itemId !== workerStatus.asyncQuestionsSkippedThrough ?
          workerStatus.awaitsQuestion : undefined;
        const wText = wBlocking?.text ?? wPending?.text;
        rows.push({
          key: 'worker:' + key, chat, title: worker.title || chat.title || '',
          question: typeof wText === 'string' ? wText : '',
          isWorker: true, workerKey: worker.key, workerPaneKey: worker.paneKey, workerDispatchId: worker.dispatchId
        });
      }
    }
  }
  return rows;
}

export interface BotConversationMatch {
  bot: DesktopBot;
  chat: BotConversation;
}

export async function findBotConversation(rpc: RuntimeRpc, hostId: string, target: AgentTarget,
  current: () => boolean): Promise<BotConversationMatch | undefined> {
  const sessionId = sessionIdForPane(target.paneKey);
  const folder = target.worktreeId.startsWith('id:') ? target.worktreeId.slice(3) : target.worktreeId;
  if (!hostId || hostId !== target.hostId || !sessionId || !folder.startsWith('folder:') || !current()) {
    return undefined;
  }
  const listing = await rpc.listBots();
  if (!current() || listing.botsEnabled === false) {
    return undefined;
  }
  const candidates = listing.bots.filter(bot => botFolderWorktreeTarget(bot.folderWorkspaceId) === 'id:' + folder);
  if (!candidates.length) {
    return undefined;
  }
  const mobile = (await botCapabilities(rpc))?.includes(BOTS_MOBILE) === true;
  let match: BotConversationMatch | undefined;
  for (const bot of candidates) {
    if (!current()) {
      return undefined;
    }
    const chats = await readBotConversations(rpc, bot, mobile);
    for (const chat of chats) {
      if (chat.id === sessionId || chat.liveSessionId === sessionId) {
        if (match || (chat.worktreeId && botFolderWorktreeTarget(chat.worktreeId) !== 'id:' + folder)) {
          return undefined;
        }
        match = { bot, chat };
      }
    }
  }
  return current() ? match : undefined;
}

export async function openBotHomeConversation(rpc: RuntimeRpc, bot: DesktopBot,
  chat?: BotConversation): Promise<BotConversation> {
  const opened = await rpc.openBotHome(bot.id);
  if (!opened.sessionId) {
    throw new Error('Missing Bot session');
  }
  const home: BotConversation = { id: chat?.id ?? opened.sessionId, liveSessionId: opened.sessionId,
    title: chat?.title ?? null, home: true, agent: '', worktreeId: bot.folderWorkspaceId };
  restoreAgent(rpc, bot, home, undefined, chat);
  return home;
}

function missingBotMethod(error: Error): boolean {
  return error instanceof RpcError && ['method_not_found', 'method_not_supported', 'unknown_method'].includes(error.code);
}

export interface BotHomeResult {
  kind: 'ready' | 'missing' | 'superseded';
  chat?: BotConversation;
  conflict?: boolean;
}

function botHomeTarget(chat?: BotConversation): string {
  return chat && !chat.closed ? chat.liveSessionId ?? chat.sessionId ?? '' : '';
}

function supersededHome(conflict: boolean = false): BotHomeResult {
  return { kind: 'superseded', conflict };
}

// Separates home snapshot write ordering (homeRequests) from whether the active
// page can adopt a live open/read reply. A concurrent directory read that only
// started does not invalidate a live open; a newer committed mapping that
// disagrees with the reply prevents stale opens and cache overwrites.
export async function resolveBotHome(rpc: RuntimeRpc, bot: DesktopBot,
  current: () => boolean, requireCacheOwnership: boolean = false): Promise<BotHomeResult> {
  const scope = directories.get(rpc);
  const ticket = (scope?.homeRequests.get(bot.id) ?? 0) + 1;
  scope?.homeRequests.set(bot.id, ticket);
  const seenVersion = scope?.homeVersions.get(bot.id) ?? 0;
  const scopeValid = (): boolean => !scope || (directories.get(rpc) === scope && scope.current());
  const ownsCache = (): boolean => !scope || (directories.get(rpc) === scope &&
    scope.homeRequests.get(bot.id) === ticket && scope.current());
  const valid = (): boolean => current() && (requireCacheOwnership ? ownsCache() : scopeValid());
  const conflictsWithCommitted = (target: string): boolean => !!scope && !ownsCache() &&
    (scope.homeVersions.get(bot.id) ?? 0) !== seenVersion && scope.homeValues.get(bot.id) !== target;
  const publish = (chat?: BotConversation): BotHomeResult => {
    if (!valid()) return supersededHome();
    const target = botHomeTarget(chat);
    if (scope) {
      if (ownsCache()) {
        snapshots.write(scope.hostId, snapshotKind('home', scope.identity, bot.id), { home: target });
        scope.homeVersions.set(bot.id, (scope.homeVersions.get(bot.id) ?? 0) + 1);
        scope.homeValues.set(bot.id, target);
      } else if (conflictsWithCommitted(target)) {
        return supersededHome(true);
      }
    }
    return chat ? { kind: 'ready', chat } : { kind: 'missing' };
  };
  const capabilities = await botCapabilities(rpc);
  if (!valid()) return supersededHome();
  if (capabilities?.includes(BOTS_MOBILE)) {
    try {
      return publish(await openBotHomeConversation(rpc, bot));
    } catch (error) {
      if (!missingBotMethod(error as Error)) {
        throw error as Error;
      }
    }
  }
  if (!valid()) return supersededHome();
  try {
    // Old hosts only expose bots.chats and may not support session.tabs.list.
    const chats = await readChats(rpc, bot, false, true);
    return publish(chats.find(chat => chat.home && !chat.closed) ?? chats.find(chat => chat.home));
  } catch (error) {
    if (!missingBotMethod(error as Error)) {
      throw error as Error;
    }
    if (!valid()) return supersededHome();
    if (conflictsWithCommitted('')) return supersededHome(true);
    return { kind: 'missing' };
  }
}

export async function readOrOpenBotHome(rpc: RuntimeRpc, bot: DesktopBot,
  current: () => boolean): Promise<BotConversation | undefined> {
  const result = await resolveBotHome(rpc, bot, current, true);
  return result.kind === 'ready' ? result.chat : undefined;
}

export interface WarmupChatCandidateInput {
  hostId: string;
  identity: string;
  botId: string;
  botFolderWorkspaceId?: string;
  chat: BotConversation;
  deleted?: boolean;
  verified?: boolean;
  ambiguous?: boolean;
}

export interface WarmupChatCandidate {
  hostId: string;
  identity: string;
  botId: string;
  chatId: string;
  sessionId: string;
  title: string;
  lastActiveAt: number;
  worktreeId?: string;
  home: boolean;
  readOnly: true;
}

interface WarmupCandidateBuild {
  candidate: WarmupChatCandidate;
  targetKey: string;
}

function warmupCandidateBuild(input: WarmupChatCandidateInput): WarmupCandidateBuild | undefined {
  if (!input || input.deleted === true || input.ambiguous === true || input.verified !== true) return undefined;
  const chat = input.chat;
  if (!chat || chat.closed === true || input.hostId.trim() === '' || input.identity.trim() === '' ||
    input.botId.trim() === '') return undefined;
  const chatId = typeof chat.id === 'string' ? chat.id.trim() : '';
  const live = typeof chat.liveSessionId === 'string' ? chat.liveSessionId.trim() : '';
  const session = typeof chat.sessionId === 'string' ? chat.sessionId.trim() : '';
  const sessionId = live || session || chatId;
  if (!chatId || !sessionId) return undefined;
  const folder = botFolderWorktreeTarget(input.botFolderWorkspaceId);
  const chatFolder = botFolderWorktreeTarget(chat.worktreeId);
  if (folder && chatFolder && folder !== chatFolder) return undefined;
  if (!folder && chat.worktreeId) return undefined;
  const lastActiveAt = typeof chat.lastActiveAt === 'number' && Number.isFinite(chat.lastActiveAt) &&
    chat.lastActiveAt > 0 ? chat.lastActiveAt : 0;
  const candidate: WarmupChatCandidate = {
    hostId: input.hostId, identity: input.identity, botId: input.botId, chatId, sessionId,
    title: typeof chat.title === 'string' ? chat.title : '', lastActiveAt,
    worktreeId: typeof chat.worktreeId === 'string' && chat.worktreeId ? chat.worktreeId : undefined,
    home: chat.home === true, readOnly: true
  };
  return { candidate, targetKey: JSON.stringify([input.botId, chatId, sessionId]) };
}

// Pure candidate selector: deleted, closed, ambiguous or unverified ownership
// targets are excluded. Defaults to the single most recent certain chat.
export function collectWarmupChatCandidates(inputs: WarmupChatCandidateInput[],
  limit: number = 1): WarmupChatCandidate[] {
  const count = Number.isFinite(limit) ? Math.max(0, Math.floor(limit)) : 1;
  if (count <= 0 || !Array.isArray(inputs)) return [];
  const builds: WarmupCandidateBuild[] = [];
  inputs.forEach(input => {
    const build = warmupCandidateBuild(input);
    if (build) builds.push(build);
  });
  const groups = new Map<string, WarmupCandidateBuild[]>();
  builds.forEach(build => {
    const candidate = build.candidate;
    const key = JSON.stringify([candidate.identity, candidate.hostId, candidate.sessionId]);
    const list = groups.get(key) ?? [];
    list.push(build);
    groups.set(key, list);
  });
  const unique: WarmupChatCandidate[] = [];
  groups.forEach(list => {
    const targets = new Set<string>();
    list.forEach(build => targets.add(build.targetKey));
    if (list.length !== 1 || targets.size !== 1) return;
    unique.push(list[0].candidate);
  });
  unique.sort((left, right) => right.lastActiveAt - left.lastActiveAt ||
    Number(right.home) - Number(left.home) ||
    left.sessionId.localeCompare(right.sessionId) || left.botId.localeCompare(right.botId));
  return unique.slice(0, count);
}

export interface BotWarmupPreviewEntry {
  hostId: string;
  identity: string;
  epoch: number;
  botId: string;
  sessionId: string;
  savedAt: number;
  data: Object;
}

const WARMUP_PREVIEW_LIMIT = 8;
const warmupPreviews = new Map<string, BotWarmupPreviewEntry>();

function botWarmupPreviewKey(hostId: string, identity: string, epoch: number, botId: string, sessionId: string): string {
  return JSON.stringify([hostId, identity, epoch, botId, sessionId]);
}

// Discardable in-memory preview only. Never calls open/activate/seen or writes
// snapshots; callers must still verify ownership before entering the chat.
export function injectBotWarmupPreview(entry: BotWarmupPreviewEntry, scopeCheck: () => boolean): boolean {
  if (!entry || typeof scopeCheck !== 'function' || !entry.hostId || !entry.identity || !entry.botId ||
    !entry.sessionId || !Number.isFinite(entry.epoch) || entry.epoch <= 0 ||
    !Number.isFinite(entry.savedAt) || entry.savedAt < 0 || entry.data === undefined) return false;
  if (!scopeCheck()) return false;
  const key = botWarmupPreviewKey(entry.hostId, entry.identity, entry.epoch, entry.botId, entry.sessionId);
  warmupPreviews.delete(key);
  warmupPreviews.set(key, entry);
  if (warmupPreviews.size > WARMUP_PREVIEW_LIMIT) {
    const oldest = warmupPreviews.keys().next();
    if (!oldest.done) warmupPreviews.delete(oldest.value);
  }
  return true;
}

export function readBotWarmupPreview(hostId: string, identity: string, epoch: number, botId: string,
  sessionId: string): BotWarmupPreviewEntry | undefined {
  const key = botWarmupPreviewKey(hostId, identity, epoch, botId, sessionId);
  const entry = warmupPreviews.get(key);
  if (!entry) return undefined;
  const age = Date.now() - entry.savedAt;
  if (!Number.isSafeInteger(entry.savedAt) || age < 0 || age >= CACHE_AGE_MS) {
    warmupPreviews.delete(key);
    return undefined;
  }
  return entry.identity === identity && entry.hostId === hostId && entry.epoch === epoch ? entry : undefined;
}

export function discardBotWarmupPreviews(hostId?: string, identity?: string): void {
  if (hostId === undefined) {
    warmupPreviews.clear();
    return;
  }
  const keys: string[] = [];
  warmupPreviews.forEach((entry, key) => {
    if (entry.hostId === hostId && (identity === undefined || entry.identity === identity)) keys.push(key);
  });
  keys.forEach(key => warmupPreviews.delete(key));
}

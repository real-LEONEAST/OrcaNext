import { SentImagePreviews } from '../storage/SentImagePreviews';
import { BotItemReadStore } from '../storage/BotItemReadStore';
import { CatalogReadRequest, SharedCatalog } from './SharedCatalog';
import {
  MAX_WINDOW_BYTES, PreloadCategory, PreloadCoordinator, PreloadEnvironment, PreloadKey, PreloadRequest,
  PreloadResult, PreloadStats, PreloadTicket
} from './PreloadCoordinator';
import type { HostEventRouter, HostInvalidationReason } from './HostEventRouter';
import type { WorkspaceWarmupSpec } from '../ui/WorkspaceListPage';
import type { AgentFeed } from './AgentFeed';
import { HomeBots, HomeBotsSyncOptions, hostSyncOptions } from './HomeBots';
import {
  collectWarmupChatCandidates, discardBotWarmupPreviews, injectBotWarmupPreview, readBotWarmupPreview,
  WarmupChatCandidate, WarmupChatCandidateInput
} from './BotConversations';
import { verifiedBotChat } from './ViewedActivity';
import { AgentActivityRow, chatPaneKey } from '../rpc/AgentActivity';
import { botAvatars } from '../storage/BotAvatarCache';
import { CHAT_NETWORK_PAGE_SIZE } from '../storage/CachePolicy';
import { Drafts } from '../ui/models/DetailState';
import { EncryptedDraftStore } from '../storage/EncryptedDraftStore';
import { common } from '@kit.AbilityKit';
import { FramingLatch, HandshakeError } from '../crypto/ClientHandshake';
import { buildDeviceKeyRegistration, defaultDeviceLabel, REGISTER_DEVICE_KEY_METHOD } from '../crypto/DeviceKey';
import { RandomSource, SystemRandom } from '../crypto/Random';
import { toHex, utf8 } from '../protocol/Bytes';
import {
  HostDescriptor, PairingOffer, PairingRelay, RelayRoute, inspectPairingOffer, pairingAddress, parsePairingOffer
} from '../protocol/PairingOffer';
import { RpcConnection, RpcError, TransportFactory } from '../rpc/RpcConnection';
import type { NotificationCursor } from '../rpc/AgentActivity';
import {
  BotConversation, BotConversationList, DesktopBotList, RepoList, RuntimeBotChatTree, RuntimeRpc,
  RuntimeStatus, WorktreeList
} from '../rpc/RuntimeRpc';
import { ConnectionListener, ConnectionState, HostSession, SessionTarget } from '../session/HostSession';
import {
  ConnectionDiagnostics, ConnectionFault, DiagnosticCode, DiagnosticStage, connectionFault, diagnosticChannel
} from '../session/ConnectionDiagnostics';
import { RelaySession, initialRelayRecord } from '../session/RelaySession';
import { initializeRecoveryClock, recoveryClock, RecoveryFailure, RecoveryTrigger } from '../session/RecoveryMetrics';
import {
  PairingAttempt, PairingAttemptError, pairingAttemptId, readPairingAttempt, savePairingAttempt
} from '../session/PairingRecovery';
import { AssetCredentialStore, PreferencesHostStore, openChatTailCache } from '../storage/HarmonyStores';
import { CachedChatTail, ChatTailCache } from '../storage/ChatTailCache';
import { digest, pairingScope, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import { CredentialStore, HostProfile, HostStore, LocalStorageError, StoredHost, endpointVersion, storageError } from '../storage/HostStores';
import { HostPathMemory, PathScope } from '../transport/HostPathMemory';
import { LanWebSocketTransport } from '../transport/LanWebSocketTransport';
import { DefaultNetworkMonitor } from '../transport/DefaultNetworkMonitor';
import { TransportPreference, TransportType } from '../transport/Transport';
import { RelayDialCredential, RelayError } from '../transport/relay/RelayProtocol';

interface ExchangeParams { deviceToken: string }
interface ExchangeReceipt { deviceId: string }

export enum PairingPathPolicy {
  LanFirst = 'lan-first',
  FirstVerified = 'first-verified'
}

export interface HostSnapshot {
  profile: HostProfile;
  state: ConnectionState;
  connectionEpoch: number;
  activeTransport?: TransportType;
  connectionTransport?: TransportType;
  lastError?: Error;
  fault?: ConnectionFault;
  transportPreference: TransportPreference;
  manualDisconnect?: boolean;
  networkAvailable?: boolean;
  retryNotBeforeMs?: number;
}

export type HostsListener = () => void;

interface HostConnection {
  rpcInstanceId?: string;
  preloadEpoch?: number;
  pairing?: string;
  state: ConnectionState;
  resumeRead?: boolean;
  lastError?: Error;
  session?: HostSession;
  rpc?: RuntimeRpc;
  ready?: Promise<RuntimeRpc>;
  stopObserving?: () => void;
}

interface HostOperation {
  canceled: boolean;
  incoming?: HostSession;
  stopProbes?: () => void;
}

interface PairingRun {
  id: string;
  operation: HostOperation;
  publishing: boolean;
  result?: Promise<HostProfile>;
  cancellation?: Promise<void>;
}

interface VerifiedPairing {
  session: HostSession;
  status: RuntimeStatus;
}

class PairingProbeLatch implements FramingLatch {
  accepted: boolean = false;
  private readonly hosts: HostStore;

  constructor(hosts: HostStore) {
    this.hosts = hosts;
  }

  version(key: string): number {
    return this.hosts.version(key);
  }

  async latchV2(key: string): Promise<void> {
    if (this.accepted) await this.hosts.latchV2(key);
  }
}

function relayRoute(relay?: PairingRelay): RelayRoute | undefined {
  if (!relay) {
    return undefined;
  }
  return {
    v: relay.v, directorUrl: relay.directorUrl, cellUrl: relay.cellUrl, assignmentEpoch: relay.assignmentEpoch,
    relayHostId: relay.relayHostId, e2eeFraming: relay.e2eeFraming
  };
}

function withTransport(stored: StoredHost, preference?: TransportPreference, route?: RelayRoute): StoredHost {
  const host = stored.profile;
  const profile: HostProfile = {
    hostId: host.hostId, name: host.name, endpoint: host.endpoint, publicKeyB64: host.publicKeyB64,
    e2eeVersion: host.e2eeVersion, pairedDeviceId: host.pairedDeviceId, cacheIncarnation: host.cacheIncarnation, hostDescriptor: host.hostDescriptor,
    transportPreference: preference, relay: route
  };
  return { profile, credentialSlot: stored.credentialSlot, retiredCredentialSlots: stored.retiredCredentialSlots,
    pairingAttemptId: stored.pairingAttemptId, manualDisconnect: stored.manualDisconnect };
}

const DETAIL_PRIORITY_MS = 750;

export interface PreloadView {
  foreground: boolean;
  visible: boolean;
  unlocked: boolean;
  privacyAccepted: boolean;
  snapshotsEnabled: boolean;
  hostId: string;
}

export interface PreloadBindings {
  router: HostEventRouter;
  feed: AgentFeed;
  decodeAvatar?: (png: string) => Promise<void>;
  idleAllowed?: () => boolean;
  options: () => HomeBotsSyncOptions;
  workspace: (hostId: string, identity: string, epoch: number, truncated: boolean) => WorkspaceWarmupSpec;
}

const PREVIEW_TTL_MS = 15000;

interface VisibleBot {
  hostId: string;
  botId: string;
}

// One viewport per retained tab. Visibility may arrive after the directory
// promise resolves, so reconcile newly exposed rows after scrolling settles.
export class BotViewport {
  private readonly rows = new Map<string, VisibleBot>();
  private readonly pending = new Set<string>();
  private timer = -1;

  options(selectedBotId: string = '', selectedHostId: string = ''): HomeBotsSyncOptions {
    const visibleByHost = new Map<string, string[]>();
    this.rows.forEach(row => {
      const ids = visibleByHost.get(row.hostId) ?? [];
      ids.push(row.botId);
      visibleByHost.set(row.hostId, ids);
    });
    return { visibleByHost, selectedBotId, selectedHostId };
  }

  change(host: string, bot: string, visible: boolean, selected: string, catalog: HomeBots,
    service: OrcaClientService, active: () => boolean, selectedHostId: string = ''): void {
    const key = JSON.stringify([host, bot]);
    if (!host || !bot || this.rows.has(key) === visible) return;
    if (visible) {
      this.rows.set(key, { hostId: host, botId: bot });
      this.pending.add(key);
    } else {
      this.rows.delete(key);
      this.pending.delete(key);
    }
    catalog.setSyncOptions(this.options(selected, selectedHostId));
    this.scheduleBatch(catalog, service, active);
  }

  private scheduleBatch(catalog: HomeBots, service: OrcaClientService, active: () => boolean): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    if (!this.pending.size) return;
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (!active()) return;
      for (const key of Array.from(this.pending).slice(0, 4)) {
        this.pending.delete(key);
        const row = this.rows.get(key);
        if (!row) continue;
        const id = row.botId;
        const hostId = row.hostId;
        const snapshot = service.getHostSnapshot(hostId);
        if (snapshot?.state !== ConnectionState.Connected || snapshot.fault?.action === 'pair') continue;
        const identity = pairingScope(snapshot.profile);
        if (identity && !service.catalog.peekFresh<RuntimeBotChatTree>({
          category: 'botConversations', identity, hostId, epoch: snapshot.connectionEpoch, scope: 'tree:' + id
        })) catalog.refreshLive(hostId, [id]);
      }
      if (this.pending.size) this.scheduleBatch(catalog, service, active);
    }, 160);
  }

  clear(): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    this.rows.clear();
    this.pending.clear();
  }
}

export class OrcaClientService {
  static openFailure?: LocalStorageError;
  onMemoryPressure?: () => void;
  onPairingRetired?: (hostId: string) => void;
  onHostRemoved?: (hostId: string) => void;
  readonly sentImages = new SentImagePreviews();
  readonly drafts = new Drafts();
  readonly catalog = new SharedCatalog();
  readonly itemReads = new BotItemReadStore();
  readonly chatTails: ChatTailCache;
  private readonly coordinator = new PreloadCoordinator(key => this.preloadSnapshot(key), { enabled: true });
  private readonly disabledPreloads = new Set<PreloadCategory>();
  private readonly dataVersions = new Map<string, number>();
  private readonly warmBots = new HomeBots(this, () => {});
  private preloadView?: PreloadView;
  private preloadBindings?: PreloadBindings;
  private stopInvalidation?: () => void;
  private stopSnapshotClear?: () => void;
  private privacyGen = 0;
  private rpcSerial = 0;
  private idleTimer = -1;
  private idleRound = 0;
  private lastWarmScope = '';
  private decodingAvatar = false;
  private warmTail?: PreloadKey;
  private readonly tailObservers = new Set<(id?: string) => void>();
  private readonly paths: HostPathMemory;
  private readonly manual = new Set<string>();
  private selectedId?: string;
  private selection = 0;
  private backgrounded = false;
  private lifecycle = 0;
  private foregroundTarget = '';
  private resumeTimer = -1;
  private resumeOthers?: () => void;
  private readonly connections = new Map<string, HostConnection>();
  private readonly diagnostics = new Map<string, ConnectionDiagnostics>();
  private readonly operations = new Map<string, HostOperation>();
  private readonly pairingRuns = new Map<string, PairingRun>();
  private readonly retiring = new Map<string, Promise<void>>();
  private readonly listeners = new Set<HostsListener>();

  private readonly hosts: HostStore;
  private readonly credentials: CredentialStore;
  private readonly random: RandomSource;
  private readonly makeTransport: TransportFactory;
  private readonly pairingPolicy: PairingPathPolicy;
  private readonly network: DefaultNetworkMonitor;

  constructor(hosts: HostStore, credentials: CredentialStore,
    random: RandomSource, makeTransport: TransportFactory, chatTails: ChatTailCache = new ChatTailCache(),
    pairingPolicy: PairingPathPolicy = PairingPathPolicy.LanFirst, network: DefaultNetworkMonitor = new DefaultNetworkMonitor()) {
    this.hosts = hosts;
    this.paths = hosts.pathMemory ?? new HostPathMemory();
    this.credentials = credentials;
    this.random = random;
    this.makeTransport = makeTransport;
    this.chatTails = chatTails;
    this.pairingPolicy = pairingPolicy;
    this.network = network;
    this.network.start((available, trigger, started) => {
      this.clearPathMemory();
      this.connections.forEach((entry, hostId) => {
        if (!this.operations.get(hostId)?.incoming && this.connections.get(hostId) === entry) {
          entry.session?.onNetworkChanged(available, trigger, started);
        }
      });
      this.publish();
    });
  }

  preloadStats(): PreloadStats {
    return this.coordinator.stats();
  }

  setPreloadEnabled(enabled: boolean, category?: PreloadCategory): void {
    if (category) {
      if (enabled) this.disabledPreloads.delete(category);
      else this.disabledPreloads.add(category);
      this.coordinator.setCategoryEnabled(category, enabled);
    } else {
      this.coordinator.enabled = enabled;
    }
    this.cancelIdle();
    if (!enabled) this.dropLocalPreviews(undefined, category);
    this.coordinator.refreshGate();
    if (enabled) this.scheduleIdle();
  }

  bindPreload(bindings: PreloadBindings): void {
    this.stopPreload();
    this.preloadBindings = bindings;
    this.stopInvalidation = bindings.router.observeInvalidation(id => {
      this.coordinator.invalidateHost(id);
      this.cancelIdle();
      this.dropLocalPreviews(id);
      if (id === undefined) this.privacyGen++;
      else this.dataVersions.set(id, (this.dataVersions.get(id) ?? 0) + 1);
      this.coordinator.refreshGate();
    });
    this.stopSnapshotClear = snapshots.observeClear(id => {
      bindings.router.invalidate(id, 'clear');
      if (id === undefined) this.coordinator.clear();
    });
  }

  private invalidatePreload(id: string | undefined, reason: HostInvalidationReason): void {
    this.preloadBindings?.router.invalidate(id, reason);
  }

  private dropLocalPreviews(id?: string, category?: PreloadCategory): void {
    this.lastWarmScope = '';
    if (!category || category === 'directories') {
      this.preloadBindings?.feed.discardWarmPreviews(id);
      this.warmBots.stop();
    }
    if (!category || category === 'chatTail') this.resetWarmTail(id);
  }

  private resetWarmTail(id?: string): void {
    if (!id || this.warmTail?.hostId === id) this.warmTail = undefined;
    discardBotWarmupPreviews(id);
    this.tailObservers.forEach(listener => listener(id));
  }

  observeWarmTailReset(hostId: string, reset: () => void): () => void {
    const listener = (id?: string): void => {
      if (!id || id === hostId) reset();
    };
    this.tailObservers.add(listener);
    return () => { this.tailObservers.delete(listener); };
  }

  stopPreload(): void {
    this.cancelIdle();
    this.coordinator.clear();
    this.stopInvalidation?.();
    this.stopSnapshotClear?.();
    this.stopInvalidation = undefined;
    this.stopSnapshotClear = undefined;
    if (this.preloadBindings) this.dropLocalPreviews();
    this.tailObservers.clear();
    this.preloadBindings = undefined;
    this.preloadView = undefined;
    this.privacyGen++;
  }

  preloadLowMemory(): void {
    this.cancelIdle();
    this.coordinator.onLowMemory();
    this.dropLocalPreviews();
  }

  updatePreloadView(view: PreloadView): void {
    const previous = this.preloadView;
    this.preloadView = view;
    if (previous && (previous.foreground !== view.foreground || previous.visible !== view.visible ||
      previous.unlocked !== view.unlocked || previous.privacyAccepted !== view.privacyAccepted ||
      previous.snapshotsEnabled !== view.snapshotsEnabled || previous.hostId !== view.hostId)) {
      this.invalidatePreload(undefined, 'clear');
    }
    this.coordinator.refreshGate();
    this.scheduleIdle();
  }

  notifyUserInteraction(priorityKey?: PreloadKey): PreloadTicket | undefined {
    this.cancelIdle();
    const ticket = this.coordinator.notifyUserInteraction(priorityKey);
    this.scheduleIdle();
    return ticket;
  }

  private cancelIdle(): void {
    this.idleRound++;
    if (this.idleTimer !== -1) clearTimeout(this.idleTimer);
    this.idleTimer = -1;
  }

  private viewReady(): boolean {
    const view = this.preloadView;
    return !!view && this.coordinator.enabled && !!this.preloadBindings && !this.backgrounded &&
      !this.delayingRefresh && view.foreground && view.visible && view.privacyAccepted && view.unlocked &&
      view.snapshotsEnabled && snapshots.isEnabled();
  }

  private scheduleIdle(): void {
    if (!this.viewReady() || this.idleTimer !== -1 || this.preloadBindings?.idleAllowed?.() === false) return;
    const round = ++this.idleRound;
    this.idleTimer = setTimeout(() => {
      this.idleTimer = -1;
      this.warmIdle(round).catch(() => {});
    }, DETAIL_PRIORITY_MS);
  }

  private preloadSnapshot(key: PreloadKey): PreloadEnvironment | undefined {
    const id = key.hostId;
    const view = this.preloadView;
    const entry = this.connections.get(id);
    const session = entry?.session;
    const host = this.getHostSnapshot(id);
    const transport = session?.activeTransport;
    if (!view || !entry?.rpc || !entry.rpcInstanceId || !session || !host || view.hostId !== id ||
      (transport !== TransportType.RELAY && transport !== TransportType.LAN)) return undefined;
    const identity = pairingScope(host.profile);
    return {
      hostId: id, pairingScope: identity, rpcInstanceId: entry.rpcInstanceId, connectionEpoch: host.connectionEpoch,
      dataGen: this.dataVersions.get(id) ?? 0, privacyGen: this.privacyGen, category: key.category,
      resource: key.resource, canonicalParams: key.canonicalParams,
      foreground: view.foreground && !this.backgrounded, visible: view.visible,
      privacyAccepted: view.privacyAccepted, unlocked: view.unlocked,
      snapshotsEnabled: view.snapshotsEnabled && snapshots.isEnabled(),
      hostPaired: !!identity && entry.pairing === identity && host.fault?.action !== 'pair' && !this.operations.has(id),
      hostStablyConnected: session.isStablyConnected && host.state === ConnectionState.Connected &&
        !host.manualDisconnect && host.networkAvailable !== false && !this.delayingRefresh,
      hostProbing: session.isProbing, hostFastDialing: session.isFastDialing,
      hostBackingOff: session.isBackingOff, hostRateLimited: session.isRateLimited,
      retryNotBeforeMs: host.retryNotBeforeMs, transport: transport === TransportType.RELAY ? 'relay' : 'lan'
    };
  }

  private preloadKey(id: string, category: PreloadCategory, resource: string, canonicalParams: string): PreloadKey {
    const entry = this.connections.get(id);
    return {
      hostId: id, pairingScope: entry?.pairing ?? '', rpcInstanceId: entry?.rpcInstanceId ?? '',
      connectionEpoch: entry?.session?.connectionEpoch ?? 0, dataGen: this.dataVersions.get(id) ?? 0,
      privacyGen: this.privacyGen, category, resource, canonicalParams
    };
  }

  private async warmIdle(round: number): Promise<void> {
    const bindings = this.preloadBindings;
    const id = this.preloadView?.hostId;
    if (!bindings || !id || !this.viewReady() || round !== this.idleRound || bindings.idleAllowed?.() === false) return;
    const host = this.getHostSnapshot(id);
    const identity = pairingScope(host?.profile);
    if (!host || !identity || host.fault?.action === 'pair' || this.operations.has(id)) return;
    const epoch = host.connectionEpoch;
    const current = (): boolean => round === this.idleRound && this.viewReady() && bindings.idleAllowed?.() !== false &&
      this.preloadView?.hostId === id && !this.operations.has(id) &&
      pairingScope(this.getHostSnapshot(id)?.profile) === identity && this.getHostSnapshot(id)?.connectionEpoch === epoch;
    const options = hostSyncOptions(bindings.options(), id);
    const dirs = !this.disabledPreloads.has('directories');
    const localScope = JSON.stringify([id, identity, epoch, options.visibleBotIds, options.selectedBotId]);
    if (dirs && this.lastWarmScope !== localScope) {
      const activity = await snapshots.peekSnapshot(id, 'activity', identity);
      if (!current()) return;
      const rows = activity?.payload.activity?.filter(item => !!item?.tree?.id).map((item, index): AgentActivityRow => {
        return { hostId: id, hostName: host.profile.name, key: String(index), tree: item.tree,
          worktreeId: item.tree.id, title: item.title, time: item.time, status: 'unverifiable',
          paneKey: item.sessionId ? chatPaneKey(item.sessionId) : '', previewPairing: identity, unread: false };
      });
      if (rows) bindings.feed.warmActivityFromReadOnly(rows, current, { hostId: id, identity, epoch });
      await this.warmBots.warmFromReadOnlyCache((hostId, kind) =>
        snapshots.peekSnapshot(hostId, kind === snapshotKind('bots', identity) ? 'bots' : 'groups', identity), {
        hosts: [{ hostId: id, identity, epoch, name: host.profile.name }], current, includeGroups: true,
        selectedBotId: options.selectedBotId, visibleBotIds: options.visibleBotIds
      });
      if (!current()) return;
    }
    if (this.lastWarmScope !== localScope && !this.disabledPreloads.has('avatars')) {
      for (const target of this.warmBots.buildWarmupAvatarTargets(4)) {
        if (!current()) return;
        if (target.hostId !== id || target.identity !== identity || this.decodingAvatar) continue;
        const png = await botAvatars.peekAvatar(target);
        if (png && current() && bindings.decodeAvatar && !this.decodingAvatar) {
          this.decodingAvatar = true;
          try {
            await bindings.decodeAvatar(png);
          } catch {
            // An unreadable thumbnail must not block unrelated warmups.
          } finally {
            this.decodingAvatar = false;
          }
        }
      }
    }
    if (!current()) return;
    this.lastWarmScope = localScope;
    if (host.state !== ConnectionState.Connected || !epoch) return;
    const requests: PreloadRequest[] = [];
    if (!this.disabledPreloads.has('chatTail')) {
      const target = this.recentChat(id, identity, epoch);
      if (target) {
        const session = target.sessionId;
        const mapped = target.home ? await this.chatTails.peekHomeMapping(id, identity, target.botId) : session;
        if (!current()) return;
        if (mapped === session) {
          const tail = await this.chatTails.peekChatTail(id, identity, session);
          if (!current()) return;
          if (tail && (!target.home || tail.homeBotId === target.botId) && this.chatStillCurrent(target, epoch)) {
            const key = this.preloadKey(id, 'chatTail', 'agentSession.history',
              JSON.stringify([target.botId, target.chatId, session, 'tail', CHAT_NETWORK_PAGE_SIZE]));
            if (this.warmTail) this.resetWarmTail(this.warmTail.hostId);
            if (!this.coordinator.isCoolingDown(key)) {
              this.warmTail = key;
              if (this.coordinator.peekFresh(key) === undefined) {
                injectBotWarmupPreview({ hostId: id, identity, epoch, botId: target.botId, sessionId: session,
                  savedAt: tail.savedAt ?? 0, data: tail }, current);
                requests.push(this.tailRequest(key, target));
              }
            }
          }
        }
      }
    }
    if (dirs && current() && this.catalog.isCategoryEnabled('workspaces')) {
      const rpc = this.rpcFor(id);
      const spec = bindings.workspace(id, identity, epoch, rpc.cachedWorktrees()?.truncated === true);
      const scope = JSON.stringify(['worktrees', spec.worktreeScope ?? '', undefined]);
      this.queueDirectory<RepoList>(requests, spec, 'repos', () => rpc.listRepos());
      this.queueDirectory<WorktreeList>(requests, spec, scope, () => rpc.listWorktrees(spec.worktreeScope));
    }
    if (current() && requests.length) this.coordinator.enqueueIdle(requests);
  }

  private queueDirectory<T extends Object>(requests: PreloadRequest[], spec: WorkspaceWarmupSpec,
    scope: string, fetch: () => Promise<T>): void {
    const request: CatalogReadRequest = {
      category: 'workspaces', identity: spec.identity, hostId: spec.hostId, epoch: spec.epoch, scope,
      force: scope === 'repos' ? spec.forceRepos : spec.forceWorktrees
    };
    if (this.catalog.peekFresh<T>(request)) return;
    const key = this.preloadKey(spec.hostId, 'directories', scope, spec.canonicalKey);
    requests.push({
      key, upperBoundBytes: MAX_WINDOW_BYTES, freshMs: 30000,
      fetch: async (valid): Promise<PreloadResult> => {
        request.currentEpoch = () => valid() ? spec.epoch : -1;
        request.currentIdentity = () => valid() ? spec.identity : '';
        const value = await this.catalog.readFresh<T>(request, fetch);
        const bytes = utf8(JSON.stringify(value)).length;
        // The catalog holds the only data copy. Never turn a preview into page state.
        return { projection: valid() ? scope : undefined, bytes };
      }
    });
  }

  // Use only current, verified directory evidence. No speculative chat-tree RPCs.
  private recentChat(hostId: string, identity: string, epoch: number): WarmupChatCandidate | undefined {
    const listing = this.catalog.peekFresh<DesktopBotList>({
      category: 'bots', identity, hostId, epoch, scope: hostId + '|' + identity
    });
    if (!listing || listing.botsEnabled === false || !Array.isArray(listing.bots)) return undefined;
    const candidates: WarmupChatCandidateInput[] = [];
    for (const bot of listing.bots) {
      if (!bot?.id || bot.paused || !bot.folderWorkspaceId) continue;
      const tree = this.catalog.peekFresh<RuntimeBotChatTree>({
        category: 'botConversations', identity, hostId, epoch, scope: 'tree:' + bot.id
      });
      const chats = tree ? tree.chats.filter(row => !row.run).map((row): BotConversation => {
        return { id: row.chatId, title: row.title, home: row.origin === 'home', agent: '',
          origin: row.origin, liveSessionId: row.liveSessionId, closed: row.closed,
          worktreeId: bot.folderWorkspaceId, lastActiveAt: row.lastActiveAt };
      }) : this.catalog.peekFresh<BotConversationList>({
        category: 'botConversations', identity, hostId, epoch, scope: 'chats:' + bot.id
      })?.chats;
      if (!chats) continue;
      const ids = new Set<string>();
      const sessions = new Set<string>();
      const ambiguous = new Set<string>();
      for (const chat of chats) {
        if (ids.has(chat.id)) ambiguous.add(chat.id);
        ids.add(chat.id);
        if (!chat.liveSessionId) continue;
        if (sessions.has(chat.liveSessionId)) ambiguous.add(chat.liveSessionId);
        sessions.add(chat.liveSessionId);
      }
      for (const chat of chats) {
        if (!chat.liveSessionId || chat.closed !== false || !chat.lastActiveAt ||
          ambiguous.has(chat.id) || ambiguous.has(chat.liveSessionId) ||
          chat.origin === 'automation' || chat.origin === 'group') continue;
        candidates.push({ hostId, identity, botId: bot.id, botFolderWorkspaceId: bot.folderWorkspaceId, chat,
          verified: !!verifiedBotChat(bot, chat, [chat]) });
      }
    }
    return collectWarmupChatCandidates(candidates, 1)[0];
  }

  private chatStillCurrent(target: WarmupChatCandidate, epoch: number): boolean {
    const latest = this.recentChat(target.hostId, target.identity, epoch);
    return latest?.botId === target.botId && latest.chatId === target.chatId &&
      latest.sessionId === target.sessionId && latest.home === target.home;
  }

  private tailRequest(key: PreloadKey, target: WarmupChatCandidate): PreloadRequest {
    return {
      key, upperBoundBytes: MAX_WINDOW_BYTES, freshMs: PREVIEW_TTL_MS, priority: 1,
      onSettled: (published: boolean): void => {
        // A coalesced round can hold a different key object for the same request.
        if (this.warmTail?.hostId !== key.hostId || this.warmTail.canonicalParams !== key.canonicalParams) return;
        if (!published) this.resetWarmTail(key.hostId);
        else discardBotWarmupPreviews(key.hostId);
      },
      fetch: async (valid): Promise<PreloadResult> => {
        if (!valid() || !this.chatStillCurrent(target, key.connectionEpoch)) return {};
        const result = await this.rpcFor(key.hostId).readChat({
          sessionId: target.sessionId, direction: 'tail', limit: CHAT_NETWORK_PAGE_SIZE
        });
        const page = result?.page;
        const bytes = utf8(JSON.stringify(result)).length;
        if (!valid() || !result.ok || !page?.epoch || page.hasNewer || page.sessionId !== target.sessionId ||
          !Array.isArray(page.items) || page.items.length > CHAT_NETWORK_PAGE_SIZE ||
          !this.chatStillCurrent(target, key.connectionEpoch)) return { bytes };
        // Reuse the existing redaction policy in an isolated, diskless projection.
        const projection = new ChatTailCache();
        projection.restore([{ hostId: key.hostId, pairing: key.pairingScope, sessionId: target.sessionId,
          epoch: page.epoch, items: page.items, homeBotId: target.home ? target.botId : undefined }]);
        const tail = projection.pages()[0];
        return { bytes, projection: tail && valid() ? JSON.stringify(tail) : undefined };
      }
    };
  }

  readWarmTail(hostId: string, identity: string, epoch: number, botId: string, session: string): CachedChatTail | undefined {
    const key = this.warmTail;
    if (!key || !this.viewReady() || key.hostId !== hostId || key.pairingScope !== identity ||
      key.connectionEpoch !== epoch || this.disabledPreloads.has('chatTail')) return undefined;
    const env = this.preloadSnapshot(key);
    if (!env?.hostPaired || env.rpcInstanceId !== key.rpcInstanceId || env.connectionEpoch !== epoch ||
      env.dataGen !== key.dataGen || env.privacyGen !== key.privacyGen) return undefined;
    const target = this.recentChat(hostId, identity, epoch);
    if (!target || target.botId !== botId || target.sessionId !== session ||
      key.canonicalParams !== JSON.stringify([botId, target.chatId, session, 'tail', CHAT_NETWORK_PAGE_SIZE])) return undefined;
    const value = this.coordinator.peekFresh(key);
    if (value !== undefined) return JSON.parse(value) as CachedChatTail;
    // A disk projection exists only until the online read settles. Expiry or
    // eviction of a published result therefore cannot resurrect the disk tail.
    return readBotWarmupPreview(hostId, identity, epoch, botId, session)?.data as CachedChatTail | undefined;
  }

  clearPathMemory(): void {
    this.invalidatePreload(undefined, 'clear');
    this.paths.clear();
  }

  private bindPaths(session: HostSession, stored: StoredHost): void {
    const id = stored.profile.hostId;
    session.bindPaths(this.paths, (): PathScope => {
      const current = this.hosts.list().find(item => item.profile.hostId === id &&
        item.credentialSlot === stored.credentialSlot);
      return { hostId: id, endpointVersion: endpointVersion(current ?? stored),
        networkClass: this.network.networkClass ?? 'unknown' };
    });
  }

  static async open(context: common.UIAbilityContext): Promise<OrcaClientService> {
    OrcaClientService.openFailure = undefined;
    await initializeRecoveryClock();
    const hosts = await PreferencesHostStore.open(context).catch((error: Error) => {
      OrcaClientService.openFailure = storageError(error, 'Could not open host catalog', 'catalog', 'read');
      throw OrcaClientService.openFailure;
    });
    const chatTails = await openChatTailCache(context, hosts).catch(async (): Promise<ChatTailCache> => {
      // Do not opt a user back in if the preference cannot be read.
      await snapshots.setEnabled(false).catch(() => {});
      const cache = new ChatTailCache();
      cache.setEnabled(false);
      return cache;
    });
    chatTails.keepHosts(hosts.list().map(host => host.profile.hostId));
    const client = new OrcaClientService(hosts, new AssetCredentialStore(), new SystemRandom(),
      (endpoint: string) => new LanWebSocketTransport(endpoint), chatTails);
    client.drafts.storage = new EncryptedDraftStore(context.filesDir);
    return client;
  }

  parsePairing(input: string): PairingOffer | null {
    return parsePairingOffer(input);
  }

  listHosts(): HostProfile[] {
    return this.hosts.list().map(host => host.profile);
  }

  getHostSnapshot(hostId: string): HostSnapshot | undefined {
    const stored = this.hosts.list().find(host => host.profile.hostId === hostId);
    return stored ? this.snapshot(stored.profile) : undefined;
  }

  listHostSnapshots(): HostSnapshot[] {
    return this.hosts.list().map(host => this.snapshot(host.profile));
  }

  notificationCursor(hostId: string): NotificationCursor | undefined {
    return this.hosts.notificationCursor?.(hostId);
  }

  async saveNotificationCursor(hostId: string, cursor: NotificationCursor): Promise<void> {
    await this.hosts.saveNotificationCursor?.(hostId, cursor);
  }

  diagnosticsFor(hostId: string): ConnectionDiagnostics {
    this.findHost(hostId);
    let log = this.diagnostics.get(hostId);
    if (!log) {
      log = new ConnectionDiagnostics();
      this.diagnostics.set(hostId, log);
    }
    return log;
  }

  async reconnectHost(hostId: string): Promise<void> {
    const stored = this.findHost(hostId);
    if (this.operations.has(hostId)) {
      throw new Error('A host operation is in progress');
    }
    const current = this.connections.get(hostId);
    if (current?.ready) {
      await current.ready;
      return;
    }
    const channel = current?.session?.connectionTransport ?? stored.profile.transportPreference ?? 'lan';
    this.diagnosticsFor(hostId).record(diagnosticChannel(channel), DiagnosticStage.Reconnect, DiagnosticCode.Manual,
      Date.now());
    this.release(hostId);
    await this.ensureConnection(stored, true);
  }

  private snapshot(profile: HostProfile): HostSnapshot {
    const stored = this.hosts.list().find(host => host.profile.hostId === profile.hostId);
    const entry = this.connections.get(profile.hostId);
    const state = entry?.session?.state ?? entry?.state ?? ConnectionState.Idle;
    const connecting = state === ConnectionState.Connecting || state === ConnectionState.Reconnecting;
    const lastError = entry?.session?.error ?? entry?.lastError;
    const warning = entry?.session?.relayWarning;
    const manualDisconnect = this.manual.has(profile.hostId) || !!stored?.manualDisconnect;
    const networkAvailable = entry?.session ? entry.session.networkAvailable !== false : this.network.available !== false;
    const retryNotBeforeMs = entry?.session?.retryNotBeforeMs ?? 0;
    return {
      profile, state,
      connectionEpoch: entry?.session?.connectionEpoch ?? 0,
      activeTransport: entry?.session?.activeTransport, lastError,
      fault: warning ? connectionFault(warning, true) : lastError ? connectionFault(lastError) : undefined,
      connectionTransport: entry?.session?.connectionTransport ?? (connecting ?
        (profile.transportPreference === 'relay' ? TransportType.RELAY : TransportType.LAN) : undefined),
      transportPreference: profile.transportPreference ?? 'auto',
      manualDisconnect,
      networkAvailable,
      retryNotBeforeMs
    };
  }

  get state(): ConnectionState {
    return this.activeSnapshot()?.state ?? ConnectionState.Idle;
  }

  get activeHostId(): string | undefined {
    return this.selectedId;
  }

  get activeHost(): Readonly<HostProfile> | undefined {
    return this.activeSnapshot()?.profile;
  }

  get activeTransport(): TransportType | undefined {
    return this.activeSnapshot()?.activeTransport;
  }

  private activeSnapshot(): HostSnapshot | undefined {
    return this.selectedId === undefined ? undefined : this.getHostSnapshot(this.selectedId);
  }

  selectHost(hostId: string): void {
    this.findHost(hostId);
    this.selection++;
    if (this.selectedId !== hostId) {
      this.invalidatePreload(undefined, 'clear');
      this.selectedId = hostId;
      this.publish();
    }
  }

  getTransportPreference(hostId: string): TransportPreference {
    return this.findHost(hostId).profile.transportPreference ?? 'auto';
  }

  async setTransportPreference(hostId: string, preference: TransportPreference): Promise<void> {
    const existing = this.findHost(hostId);
    if (preference !== 'auto' && preference !== 'lan' && preference !== 'relay') {
      throw new Error('Invalid transport preference');
    }
    if (preference === 'relay' && !existing.profile.relay) {
      throw new RelayError('credential');
    }
    if (this.getTransportPreference(hostId) === preference) {
      return;
    }
    const operation = this.begin(hostId);
    try {
      const reconnect = this.connections.has(hostId);
      if (reconnect) {
        this.release(hostId);
        this.publish();
      }
      await this.retiring.get(hostId);
      this.checkOperation(operation);
      const stored = this.findHost(hostId);
      const updated = withTransport(stored, preference, stored.profile.relay);
      await this.hosts.put(updated);
      this.publish();
      this.checkOperation(operation);
      if (reconnect) {
        await this.ensureConnection(updated);
      }
    } finally {
      this.operations.delete(hostId);
    }
  }

  get rpc(): RuntimeRpc {
    if (this.selectedId === undefined) {
      throw new RpcError('disconnected', 'Select a paired host first');
    }
    return this.rpcFor(this.selectedId);
  }

  // The RPC object stays with this host across automatic reconnects.
  rpcFor(hostId: string): RuntimeRpc {
    const rpc = this.connections.get(hostId)?.rpc;
    if (!rpc) {
      throw new RpcError('disconnected', 'RPC connection is unavailable');
    }
    return rpc;
  }

  observeHosts(listener: HostsListener): () => void {
    this.listeners.add(listener);
    listener();
    return () => {
      this.listeners.delete(listener);
    };
  }

  observeConnection(listener: ConnectionListener): () => void {
    let hostId: string | undefined;
    let state: ConnectionState | undefined;
    let error: Error | undefined;
    let transport: TransportType | undefined;
    return this.observeHosts(() => {
      const next = this.activeSnapshot();
      const nextState = next?.state ?? ConnectionState.Idle;
      if (hostId !== this.selectedId || state !== nextState || error !== next?.lastError ||
        transport !== next?.connectionTransport) {
        hostId = this.selectedId;
        state = nextState;
        error = next?.lastError;
        transport = next?.connectionTransport;
        listener(nextState, error, transport);
      }
    });
  }

  isConnected(host: HostProfile): boolean {
    return !!this.connections.get(host.hostId)?.session?.connectedTo(host.publicKeyB64);
  }

  async pair(input: string, name?: string, listener?: ConnectionListener, replaceHostId?: string): Promise<HostProfile> {
    const inspected = inspectPairingOffer(input, Date.now(), true);
    const offer = inspected.offer;
    if (!offer) {
      throw new Error('Invalid Orca pairing offer');
    }
    if (!pairingAddress(offer.endpoint)) {
      throw new Error('Invalid direct WebSocket endpoint');
    }
    const id = pairingAttemptId(offer);
    const key = offer.publicKeyB64;
    if (replaceHostId && this.findHost(replaceHostId).profile.publicKeyB64 !== key) {
      throw new PairingAttemptError('different_host');
    }
    const active = this.pairingRuns.get(key);
    if (active) {
      if (active.cancellation) {
        throw new PairingAttemptError('canceled');
      }
      if (active.id !== id || !active.result) {
        throw new Error('This host is already pairing');
      }
      return await active.result;
    }
    const run: PairingRun = { id, operation: { canceled: false }, publishing: false };
    this.pairingRuns.set(key, run);
    run.result = this.runPairing(run, offer, !!inspected.expired, name, listener, replaceHostId).finally(() => {
      if (!run.cancellation) {
        this.pairingRuns.delete(key);
      }
    });
    return await run.result;
  }

  async cancelPairing(input: string, replaceHostId?: string): Promise<boolean> {
    const offer = inspectPairingOffer(input, Date.now(), true).offer;
    if (!offer || (replaceHostId && this.getHostSnapshot(replaceHostId)?.profile.publicKeyB64 !== offer.publicKeyB64)) {
      return true;
    }
    const id = pairingAttemptId(offer);
    const key = offer.publicKeyB64;
    const active = this.pairingRuns.get(key);
    if (active && (active.id !== id || active.publishing)) {
      return false;
    }
    const run: PairingRun = active ?? { id, operation: { canceled: false }, publishing: false };
    if (!run.cancellation) {
      this.stopOperation(run.operation);
      this.pairingRuns.set(key, run);
      run.cancellation = this.discardAfterPairing(run).finally(() => {
        this.pairingRuns.delete(key);
      });
    }
    await run.cancellation;
    return true;
  }

  private async discardAfterPairing(run: PairingRun): Promise<void> {
    await run.result?.catch(() => {});
    if (this.hosts.list().some(host => host.pairingAttemptId === run.id)) return;
    const attempt = await readPairingAttempt(this.credentials, run.id).catch((error: Error) => {
      // A damaged journal cannot identify a slot safely. Leave it intact and allow entry of a fresh code.
      if (error instanceof LocalStorageError && error.source === 'pairing' && error.reason === 'corrupt') {
        return undefined;
      }
      throw error;
    });
    if (attempt) {
      await this.discardPairing(run.id, attempt);
    }
  }

  private async verifySavedPairing(run: PairingRun, stored: StoredHost): Promise<HostProfile> {
    const profile = stored.profile;
    if (!this.isConnected(profile)) {
      // An existing reconnecting RPC is not proof of authentication. Never replay a consumed invitation.
      this.begin(profile.hostId, run.operation);
      try {
        await this.ensureConnection(stored);
      } catch (error) {
        if ((error instanceof LocalStorageError && error.needsPairing) ||
          (error instanceof HandshakeError && error.kind === 'auth')) {
          throw new PairingAttemptError('used');
        }
        throw error as Error;
      } finally {
        this.operations.delete(profile.hostId);
      }
    }
    this.checkOperation(run.operation);
    const current = this.findHost(profile.hostId);
    if (current.credentialSlot !== stored.credentialSlot || !this.isConnected(profile)) {
      throw this.getHostSnapshot(profile.hostId)?.lastError ??
        new RpcError('disconnected', 'Saved connection is not ready');
    }
    return current.profile;
  }

  private async runPairing(run: PairingRun, offer: PairingOffer, expired: boolean, name?: string,
    listener?: ConnectionListener, replaceHostId?: string): Promise<HostProfile> {
    const operation = run.operation;
    const resumed = await readPairingAttempt(this.credentials, run.id);
    this.checkOperation(operation);
    const previous = this.hosts.list().find(host => host.profile.publicKeyB64 === offer.publicKeyB64);
    if ((replaceHostId && previous?.profile.hostId !== replaceHostId) ||
      (resumed && this.hosts.list().some(host => (host.profile.hostId === resumed.hostId ||
        host.credentialSlot === resumed.slot) && host.profile.publicKeyB64 !== offer.publicKeyB64))) {
      throw new PairingAttemptError('different_host');
    }
    if (resumed?.state === 'canceled') {
      await this.discardPairing(run.id, resumed);
      throw new PairingAttemptError('canceled');
    }
    if (previous && (previous.pairingAttemptId === run.id || previous.credentialSlot === resumed?.slot)) {
      if ((resumed && (resumed.hostId !== previous.profile.hostId || resumed.slot !== previous.credentialSlot)) ||
        (offer.hostDescriptor && previous.profile.hostDescriptor &&
          offer.hostDescriptor.installationId !== previous.profile.hostDescriptor.installationId)) {
        throw new PairingAttemptError('different_host');
      }
      if (resumed?.state === 'pending') {
        await this.closePairingRecord(run.id, resumed, 'paired').catch(() => {});
      }
      return this.verifySavedPairing(run, previous);
    }
    if (resumed && (resumed.state === 'paired' || resumed.previousSlot !== previous?.credentialSlot ||
      (previous && previous.profile.hostId !== resumed.hostId))) {
      await this.discardPairing(run.id, resumed);
      throw new PairingAttemptError('used');
    }
    if (expired && !resumed) {
      throw new RelayError('invite_expired');
    }
    const attempt: PairingAttempt = resumed ?? {
      v: 1, state: 'pending', hostId: previous?.profile.hostId ?? toHex(this.random.bytes(16)),
      slot: toHex(this.random.bytes(16)), previousSlot: previous?.credentialSlot
    };
    const hostId = attempt.hostId;
    const route = relayRoute(offer.relay);
    if (!route && previous?.profile.transportPreference === 'relay') throw new RelayError('credential');
    const relay = this.createRelay(hostId, attempt.slot, route);
    const preference = route ? previous?.profile.transportPreference ?? 'auto' : 'lan';
    const invite: RelayDialCredential | undefined = offer.relay
      ? { kind: 'invite', token: offer.relay.inviteToken, expiresAt: offer.relay.inviteExpiresAt } : undefined;
    const hasRelayRecord = !!relay && !!resumed && !!(await this.credentials.getRelay(attempt.slot).catch((error: Error) => {
      throw storageError(error, 'Could not read the Relay credentials', 'relay', 'read');
    }));
    const canRecoverRelay = hasRelayRecord && !!(await relay?.canRecoverInstall());
    if (expired && !canRecoverRelay) {
      await this.discardPairing(run.id, attempt);
      throw new RelayError('invite_expired');
    }
    this.checkOperation(operation);
    this.begin(hostId, operation);
    const selection = ++this.selection;
    let verified: VerifiedPairing | undefined;
    try {
      const savedToken = resumed ? await this.credentials.get(attempt.slot).catch((error: Error) => {
        throw storageError(error, 'Could not read the staged credential', 'credential', 'read');
      }) : undefined;
      let token = savedToken ?? attempt.ticket ?? offer.deviceToken;
      const target: SessionTarget = {
        endpoint: offer.endpoint, publicKeyB64: offer.publicKeyB64, deviceToken: token,
        preference, relay, invite: hasRelayRecord ? undefined : invite
      };
      try {
        verified = await this.verifyPairing(target, operation, listener, !resumed, offer.hostDescriptor);
      } catch (error) {
        if (savedToken || !attempt.ticket || !(error instanceof HandshakeError) || error.kind !== 'auth') {
          throw error as Error;
        }
        // Only an encrypted refusal establishes that the staged replacement cannot authenticate.
        token = offer.deviceToken;
        target.deviceToken = token;
        verified = await this.verifyPairing(target, operation, listener, false, offer.hostDescriptor);
      }
      this.checkOperation(operation);
      const session = verified.session;
      const status = verified.status;
      if (invite && invite.expiresAt <= Date.now() && !canRecoverRelay) {
        throw new RelayError('invite_expired');
      }
      if (!resumed) {
        await savePairingAttempt(this.credentials, run.id, attempt);
      }
      if (invite && !hasRelayRecord) {
        await this.saveInitialRelay(attempt.slot, invite);
      }
      this.checkOperation(operation);
      let pairedDeviceId = status.pairedDeviceId;
      if (token === offer.deviceToken) {
        pairedDeviceId = pairedDeviceId ?? offer.pairedDeviceId;
      } else {
        if (pairedDeviceId && attempt.deviceId && pairedDeviceId !== attempt.deviceId) {
          throw new RpcError('protocol', 'Desktop device ID does not match the ticket receipt');
        }
        pairedDeviceId = pairedDeviceId ?? attempt.deviceId;
      }
      if (!attempt.ticket && !savedToken && status.capabilities?.includes('pairing.ticket-exchange.v1')) {
        attempt.ticket = toHex(this.random.bytes(24));
        await savePairingAttempt(this.credentials, run.id, attempt);
        this.checkOperation(operation);
        const deviceId = await this.exchangePairingTicket(session, attempt.ticket);
        if (deviceId) {
          token = attempt.ticket;
          pairedDeviceId = deviceId;
          attempt.deviceId = deviceId;
          await savePairingAttempt(this.credentials, run.id, attempt);
        }
      }
      if (!savedToken) {
        await this.registerDeviceLabel(session, status);
        this.checkOperation(operation);
      }
      await session.announceCapabilities();
      if (relay) {
        this.checkOperation(operation);
        await session.installRelay();
      }
      this.checkOperation(operation);
      if (!savedToken) {
        try {
          await this.credentials.put(attempt.slot, token);
        } catch (error) {
          throw storageError(error as Error, 'Could not save the pairing credential', 'credential', 'write');
        }
      }
      this.checkOperation(operation);
      const host: HostProfile = {
        hostId,
        name: name?.trim() || status.machineName || previous?.profile.name || 'Orca',
        endpoint: offer.endpoint, publicKeyB64: offer.publicKeyB64,
        e2eeVersion: session.e2eeVersion, pairedDeviceId, cacheIncarnation: digest(attempt.slot),
        hostDescriptor: status.hostDescriptor ?? offer.hostDescriptor,
        relay: relay?.endpoint, transportPreference: route ? preference : undefined
      };
      const retired = previous ? [previous.credentialSlot, ...(previous.retiredCredentialSlots ?? [])] : [];
      const saved: StoredHost = { profile: host, credentialSlot: attempt.slot,
        retiredCredentialSlots: retired, pairingAttemptId: run.id };
      if (!session.connectedTo(host.publicKeyB64)) {
        throw new RpcError('disconnected', 'Incoming connection closed before publication');
      }
      run.publishing = true;
      try {
        await this.hosts.put(saved);
      } catch (error) {
        throw storageError(error as Error, 'Could not save the paired host', 'catalog', 'write');
      }
      this.checkOperation(operation);
      if (previous) {
        this.retireLocalState(hostId);
        // A new credential can retain both the public key and the device id.
        try { this.onPairingRetired?.(hostId); } catch { /* The stored credential is already committed. */ }
      }
      // Publish the replacement before any asynchronous cleanup, without exposing an idle host in between.
      this.release(hostId);
      const retiring = this.retiring.get(hostId);
      this.manual.delete(hostId);
      this.paths.clear(hostId);
      this.bindPaths(session, saved);
      session.adoptDiagnostics(this.diagnosticsFor(hostId));
      if (this.selection === selection) {
        if (this.selectedId !== hostId) this.invalidatePreload(undefined, 'pairing');
        this.selectedId = hostId;
      }
      if (this.backgrounded) {
        session.onBackground();
      }
      session.enableReconnect(token);
      if (!this.network.available) {
        session.onNetworkChanged(false);
      }
      const entry: HostConnection = { state: session.state };
      this.connections.set(hostId, entry);
      this.attach(hostId, entry, session);
      await retiring;
      await this.closePairingRecord(run.id, attempt, 'paired').catch(() => {});
      if (retired.length > 0) {
        await this.retirePairingCredentials(saved, retired).catch(() => {});
      }
      this.checkOperation(operation);
      if (!this.isConnected(host)) {
        throw new RpcError('disconnected', 'Paired connection is no longer open');
      }
      return host;
    } catch (error) {
      if (!operation.canceled && (error instanceof HandshakeError && error.kind === 'auth' ||
        error instanceof RelayError && error.kind === 'invite_expired' && (verified || !canRecoverRelay))) {
        const staged = await readPairingAttempt(this.credentials, run.id);
        if (staged) {
          await this.discardPairing(run.id, staged);
        }
      } else if (!operation.canceled && error instanceof RelayError && error.kind === 'invite_expired') {
        throw new RelayError('confirmation');
      }
      throw error as Error;
    } finally {
      const session = operation.incoming;
      if (this.connections.get(hostId)?.session !== session) {
        session?.disconnect();
        await session?.settled();
      }
      this.operations.delete(hostId);
    }
  }

  private async saveInitialRelay(slot: string, invite: RelayDialCredential): Promise<void> {
    try {
      await this.credentials.putRelay(slot, initialRelayRecord(invite.token, invite.expiresAt));
    } catch (error) {
      throw storageError(error as Error, 'Could not save the Relay pairing record', 'relay', 'write');
    }
  }

  // Device label is cosmetic and only accepted by hosts that advertise device-key.v1.
  // Any failure keeps the existing token-based pair rather than aborting it.
  private async registerDeviceLabel(session: HostSession, status: RuntimeStatus): Promise<void> {
    try {
      const registration = buildDeviceKeyRegistration(status.capabilities, session.transcriptHashB64(),
        defaultDeviceLabel(), this.random);
      if (registration) {
        await session.call(REGISTER_DEVICE_KEY_METHOD, registration, 8000);
      }
    } catch {
      // Older or restricted hosts keep the token-only path.
    }
  }

  private async exchangePairingTicket(session: HostSession, ticket: string): Promise<string | undefined> {
    let receipt: ExchangeReceipt;
    const params: ExchangeParams = { deviceToken: ticket };
    try {
      receipt = await session.call('pairing.exchangeTicket', params) as ExchangeReceipt;
    } catch (error) {
      if (error instanceof RpcError && error.remote) {
        return undefined;
      }
      throw error as Error;
    }
    if (typeof receipt?.deviceId !== 'string' || receipt.deviceId.length === 0 || receipt.deviceId.length > 128) {
      throw new RpcError('protocol', 'Invalid desktop ticket receipt');
    }
    return receipt.deviceId;
  }

  private async closePairingRecord(id: string, attempt: PairingAttempt, state: 'paired' | 'canceled'): Promise<void> {
    await savePairingAttempt(this.credentials, id, { v: 1, state, hostId: attempt.hostId, slot: attempt.slot });
  }

  private async discardPairing(id: string, attempt: PairingAttempt): Promise<void> {
    if (attempt.state === 'paired' || this.hosts.list().some(host => host.credentialSlot === attempt.slot)) {
      return;
    }
    if (attempt.state !== 'canceled') {
      await this.closePairingRecord(id, attempt, 'canceled');
    }
    try {
      await this.removeCredentials(attempt.slot);
    } catch (error) {
      throw storageError(error as Error, 'Could not clear the pairing attempt', 'pairing', 'remove');
    }
  }

  private async retirePairingCredentials(saved: StoredHost, retired: string[]): Promise<void> {
    for (const slot of retired) {
      await this.removeCredentials(slot);
    }
    const latest = this.findHost(saved.profile.hostId);
    if (latest.credentialSlot === saved.credentialSlot) {
      await this.hosts.put({ profile: latest.profile, credentialSlot: latest.credentialSlot,
        pairingAttemptId: latest.pairingAttemptId, manualDisconnect: latest.manualDisconnect });
    }
  }

  private async verifyPairing(target: SessionTarget, operation: HostOperation, listener: ConnectionListener | undefined,
    fresh: boolean, descriptor?: HostDescriptor): Promise<VerifiedPairing> {
    this.checkOperation(operation);
    operation.incoming?.disconnect();
    if (!fresh || this.pairingPolicy !== PairingPathPolicy.FirstVerified ||
      !target.relay || target.preference !== 'auto') {
      const session = new HostSession(target, this.makeTransport, this.hosts, this.random);
      operation.incoming = session;
      return await this.readPairingStatus(session, listener, descriptor);
    }

    // Paths authenticate the offer and read status only. A replacement ticket can activate on login,
    // so recovery always uses the regular single-path selection.
    const latch = new PairingProbeLatch(this.hosts);
    const lan = new HostSession(target, this.makeTransport, latch, this.random, undefined, 'lan');
    const relay = new HostSession(target, this.makeTransport, latch, this.random, undefined, 'relay');
    operation.stopProbes = () => {
      lan.disconnect();
      relay.disconnect();
    };
    let winner: VerifiedPairing | undefined;
    let relayFailure: Error | undefined;
    try {
      winner = await Promise.any([
        this.readPairingStatus(lan, listener, descriptor),
        this.readPairingStatus(relay, listener, descriptor).catch((error: Error) => {
          relayFailure = error;
          throw error;
        })
      ]);
    } catch {
      throw relayFailure ?? new RpcError('connect', 'Could not verify either pairing path');
    } finally {
      if (winner?.session !== lan) lan.disconnect();
      if (winner?.session !== relay) relay.disconnect();
      operation.stopProbes = undefined;
    }
    operation.incoming = winner.session;
    this.checkOperation(operation);
    if (winner.session.e2eeVersion === 2) {
      try {
        await this.hosts.latchV2(target.publicKeyB64);
      } catch {
        throw new HandshakeError('storage', 'Could not save the encryption version');
      }
    }
    latch.accepted = true;
    return winner;
  }

  private async readPairingStatus(session: HostSession, listener?: ConnectionListener,
    descriptor?: HostDescriptor): Promise<VerifiedPairing> {
    const stop = listener ? session.observe(listener) : undefined;
    let verified: RuntimeStatus | undefined;
    try {
      await session.start(false, async (connection: RpcConnection) => {
        const params: Record<string, boolean> = {};
        const timeout = connection.transportType === TransportType.RELAY ? 30000 : 8000;
        const status = await connection.call('status.get', params, timeout) as RuntimeStatus;
        if (!status || typeof status.runtimeId !== 'string' || status.runtimeId.length === 0) {
          throw new RpcError('protocol', 'Invalid desktop status response');
        }
        if (descriptor && status.hostDescriptor && descriptor.installationId !== status.hostDescriptor.installationId) {
          throw new RpcError('protocol', 'Desktop installation does not match the pairing offer');
        }
        verified = status;
      });
      return { session, status: verified as RuntimeStatus };
    } finally {
      stop?.();
    }
  }

  async connect(hostId: string): Promise<RuntimeRpc> {
    const stored = this.findHost(hostId);
    if (this.operations.has(hostId)) {
      throw new Error('A host operation is in progress');
    }
    this.selection++;
    const changed = this.selectedId !== hostId;
    if (changed) this.invalidatePreload(undefined, 'clear');
    this.selectedId = hostId;
    const ready = this.ensureConnection(stored);
    if (changed) {
      this.publish();
    }
    return await ready;
  }

  async connectSavedHosts(started?: number): Promise<void> {
    await Promise.all(this.hosts.list().map(async stored => {
      const id = stored.profile.hostId;
      if (!stored.manualDisconnect && !this.manual.has(id) && !this.operations.has(id)) {
        // EntryAbility may finish opening the store after it has already entered the background.
        if (this.backgrounded) {
          if (!this.connections.has(id)) {
            this.connections.set(id, { state: ConnectionState.Reconnecting, resumeRead: true });
          }
          return;
        }
        if (!this.connections.has(id)) this.diagnosticsFor(id).recovery.begin(RecoveryTrigger.ColdStart, started);
        await this.ensureConnection(stored).catch(() => {});
      }
    }));
  }

  async removeHost(hostId: string): Promise<void> {
    const stored = this.hosts.list().find(host => host.profile.hostId === hostId);
    if (!stored) {
      return;
    }
    this.begin(hostId);
    try {
      this.invalidatePreload(hostId, 'removed');
      this.dropConnection(hostId);
      // Keep the catalog entry as a retry handle if secure storage fails partway through.
      await this.retiring.get(hostId);
      if (stored.pairingAttemptId) {
        const attempt = await readPairingAttempt(this.credentials, stored.pairingAttemptId);
        if (attempt?.state === 'pending') {
          await this.closePairingRecord(stored.pairingAttemptId, attempt, 'paired');
        }
      }
      await this.removeCredentials(stored.credentialSlot);
      for (const slot of stored.retiredCredentialSlots ?? []) {
        await this.removeCredentials(slot);
      }
      await this.hosts.remove(hostId);
      const cleanup = this.retireLocalState(hostId);
      try { this.onPairingRetired?.(hostId); } catch { /* Removal is committed. */ }
      this.manual.delete(hostId);
      this.paths.clear(hostId);
      try {
        this.onHostRemoved?.(hostId);
      } catch {
        // A cache cleanup callback cannot undo a completed removal.
      }
      this.chatTails.keepHosts(this.hosts.list().map(host => host.profile.hostId));
      await this.chatTails.flush().catch(() => {});
      await cleanup;
      this.diagnostics.delete(hostId);
      if (this.selectedId === hostId) {
        this.selectedId = undefined;
      }
      this.publish();
    } finally {
      this.operations.delete(hostId);
    }
  }

  private retireLocalState(host: string): Promise<void> {
    this.catalog.purgeHost(host);
    this.itemReads.forgetHost(host);
    this.sentImages.clear(host);
    this.chatTails.forget(host);
    this.drafts.retire(host);
    const previews = snapshots.removeHost(host).catch(() => {});
    const drafts = this.drafts.storage?.forget(host).catch(() => {});
    return Promise.all([previews, drafts]).then(() => {});
  }

  async chatDeleted(host: string, session: string, epoch: number, expected?: string): Promise<boolean> {
    const snapshot = this.getHostSnapshot(host);
    const identity = pairingScope(snapshot?.profile);
    if (!identity || (expected && identity !== expected) || snapshot?.connectionEpoch !== epoch) return false;
    if (this.preloadBindings) {
      this.invalidatePreload(host, 'deleted');
      // A removed session cannot become a candidate again from an old directory.
      this.catalog.invalidate(host, 'botConversations');
    }
    this.sentImages.clear(host, identity, session);
    const removal = this.chatTails.remove(host, session);
    try {
      await Promise.all([this.drafts.remove(host, session), this.chatTails.flush(),
        snapshots.invalidate(host, snapshotKind('activity', identity))]);
      return await removal;
    } catch {
      return false;
    }
  }

  // Local retry only. An already settled deletion has no work left, even if
  // a fresh draft has since been created at this address.
  async retryChatCleanup(host: string, session: string, epoch: number): Promise<boolean> {
    const snapshot = this.getHostSnapshot(host);
    const identity = pairingScope(snapshot?.profile);
    if (!identity || snapshot?.connectionEpoch !== epoch) return false;
    try {
      await Promise.all([this.chatTails.retryRemoval(host, identity, session),
        this.drafts.storage?.retryRemoval(host, identity, session),
        snapshots.invalidate(host, snapshotKind('activity', identity))]);
      return true;
    } catch {
      return false;
    }
  }

  setForegroundTarget(id: string): void {
    if (id !== this.foregroundTarget) this.resumeOthers?.();
    this.foregroundTarget = id;
  }

  get delayingRefresh(): boolean {
    return !!this.resumeOthers;
  }

  chatRequested(id: string): void {
    if (id === this.foregroundTarget) this.resumeOthers?.();
  }

  onBackground(): void {
    this.drafts.storage?.flush();
    this.lifecycle++;
    this.resumeOthers = undefined;
    clearTimeout(this.resumeTimer);
    this.backgrounded = true;
    this.invalidatePreload(undefined, 'clear');
    this.connections.forEach((entry, id) => {
      if (!entry.session && entry.ready) {
        // A keychain lookup has no cancellation API. Retire its owner, not the saved credential.
        this.diagnostics.get(id)?.recovery.cancel();
        this.connections.set(id, { state: ConnectionState.Reconnecting, resumeRead: true });
      } else {
        entry.session?.onBackground();
        // A stalled initial Relay read must not remain the promise returned by the next connect().
        if (entry.session?.state === ConnectionState.Reconnecting) entry.ready = undefined;
      }
    });
  }

  onForeground(started: number = recoveryClock()): void {
    if (this.resumeOthers) return;
    if (this.backgrounded) {
      const query = this.network.reading;
      if (query) {
        const current = ++this.lifecycle;
        query.then(() => {
          if (current === this.lifecycle) {
            this.onForeground(started);
          }
        });
        return;
      }
      this.network.flush();
    }
    this.backgrounded = false;
    this.coordinator.refreshGate();
    const cycle = this.lifecycle;
    const target = this.foregroundTarget;
    const primary = this.connections.get(target);
    const resume = (entry: HostConnection, id: string): void => {
      if (this.manual.has(id) || this.connections.get(id) !== entry || this.backgrounded || this.lifecycle !== cycle) return;
      if (entry.resumeRead) {
        const saved = this.findHost(id);
        if (saved.manualDisconnect) return;
        this.diagnosticsFor(id).recovery.begin(RecoveryTrigger.Foreground, started);
        this.ensureConnection(saved, true).catch(() => {});
      } else {
        entry.session?.onForeground(started);
      }
    };
    if (!primary) {
      this.connections.forEach(resume);
      return;
    }
    // The current chat releases the other hosts when its tail request starts. A terminal,
    // a locked screen or a stalled host must not starve the rest of the directory.
    const waiting = new Map(this.connections);
    waiting.delete(target);
    const finish = (): void => {
      if (this.resumeOthers !== finish || cycle !== this.lifecycle) return;
      this.resumeOthers = undefined;
      clearTimeout(this.resumeTimer);
      waiting.forEach(resume);
      this.publish();
    };
    this.resumeOthers = finish;
    this.resumeTimer = setTimeout(finish, DETAIL_PRIORITY_MS);
    resume(primary, target);
  }

  disconnectHost(hostId: string): Promise<void> {
    const stored = this.hosts.list().find(item => item.profile.hostId === hostId);
    if (stored) this.manual.add(hostId);
    this.cancelOperation(hostId);
    this.dropConnection(hostId);
    if (!stored) return Promise.resolve();
    const write = this.saveManual(stored, true);
    // The menu action is fire-and-forget. Keep the local pause if persistence fails.
    write.catch((error: Error) => {
      this.diagnostics.get(hostId)?.recordFailure(diagnosticChannel(stored.profile.transportPreference ?? 'lan'),
        error, Date.now());
    });
    return write;
  }

  private saveManual(stored: StoredHost, value: boolean): Promise<void> {
    const id = stored.profile.hostId;
    const write = (this.retiring.get(id) ?? Promise.resolve()).then(async () => {
      const latest = this.hosts.list().find(item => item.profile.hostId === id);
      if (!latest || latest.credentialSlot !== stored.credentialSlot) return;
      const next = withTransport(latest, latest.profile.transportPreference, latest.profile.relay);
      next.manualDisconnect = value;
      await this.hosts.put(next);
    });
    this.trackRetiring(id, write.catch(() => {}));
    return write;
  }

  private dropConnection(hostId: string): void {
    this.release(hostId);
    if (this.selectedId === hostId) {
      this.selectedId = undefined;
      this.selection++;
    }
    this.publish();
  }

  disconnectAll(): Promise<void> {
    this.stopPreload();
    this.lifecycle++;
    clearTimeout(this.resumeTimer);
    this.resumeOthers = undefined;
    this.network.stop();
    this.selection++;
    this.selectedId = undefined;
    this.catalog.purgeAll();
    this.operations.forEach((_operation, hostId) => this.cancelOperation(hostId));
    this.pairingRuns.forEach(run => this.stopOperation(run.operation));
    this.connections.forEach((_entry, hostId) => this.release(hostId));
    this.publish();
    return Promise.all(Array.from(this.retiring.values())).then(() => {});
  }

  disconnect(): void {
    if (this.selectedId !== undefined) {
      this.disconnectHost(this.selectedId);
    }
  }

  private begin(hostId: string, operation: HostOperation = { canceled: false }): HostOperation {
    if (this.operations.has(hostId)) {
      throw new Error('A host operation is in progress');
    }
    this.operations.set(hostId, operation);
    this.invalidatePreload(hostId, 'pairing');
    return operation;
  }

  private cancelOperation(hostId: string): void {
    const operation = this.operations.get(hostId);
    if (operation) {
      this.stopOperation(operation);
    }
  }

  private stopOperation(operation: HostOperation): void {
    operation.canceled = true;
    operation.stopProbes?.();
    operation.incoming?.disconnect();
  }

  private checkOperation(operation: HostOperation): void {
    if (operation.canceled) {
      throw new RpcError('disconnected', 'Host operation was canceled');
    }
  }

  private findHost(hostId: string): StoredHost {
    const host = this.hosts.list().find(entry => entry.profile.hostId === hostId);
    if (!host) {
      throw new Error('Unknown paired host');
    }
    return host;
  }

  private async removeCredentials(slot: string): Promise<void> {
    await this.credentials.remove(slot);
    await this.credentials.removeRelay(slot);
  }

  private ensureConnection(stored: StoredHost, reconnecting: boolean = false): Promise<RuntimeRpc> {
    const hostId = stored.profile.hostId;
    const existing = this.connections.get(hostId);
    if (existing?.ready) {
      return existing.ready;
    }
    const session = existing?.session;
    if (existing?.rpc && (session?.state === ConnectionState.Connected ||
      session?.state === ConnectionState.Reconnecting)) {
      if (!this.backgrounded && session.state === ConnectionState.Reconnecting) {
        session.onForeground();
      }
      return Promise.resolve(existing.rpc);
    }
    this.release(hostId);
    const settling = this.retiring.get(hostId);
    const entry: HostConnection = { state: reconnecting ? ConnectionState.Reconnecting : ConnectionState.Connecting };
    this.connections.set(hostId, entry);
    entry.ready = this.connectStored(hostId, entry, settling).catch((error: Error) => {
      if (this.connections.get(hostId) === entry && !entry.session) {
        const channel = diagnosticChannel(stored.profile.transportPreference ?? 'lan');
        this.diagnosticsFor(hostId).recordFailure(channel, error, Date.now());
        this.diagnosticsFor(hostId).recovery.fail(RecoveryFailure.Storage);
        entry.state = ConnectionState.Failed;
        entry.lastError = error;
        this.publish();
      }
      throw error;
    }).finally(() => {
      entry.ready = undefined;
    });
    this.publish();
    return entry.ready;
  }

  private async connectStored(hostId: string, entry: HostConnection, settling?: Promise<void>): Promise<RuntimeRpc> {
    await settling;
    this.checkConnection(hostId, entry);
    const stored = this.findHost(hostId);
    const host = stored.profile;
    if (stored.manualDisconnect || this.manual.has(hostId)) {
      await this.saveManual(stored, false);
      this.checkConnection(hostId, entry);
      this.manual.delete(hostId);
    }
    const token = await this.credentials.get(stored.credentialSlot, true).catch((error: Error) => {
      throw storageError(error, 'Could not read the pairing credential', 'credential', 'read');
    });
    if (!token) {
      throw new LocalStorageError('Saved pairing credential is unavailable', 'credential', 'read', 'missing');
    }
    await this.network.reading;
    this.checkConnection(hostId, entry);
    const target: SessionTarget = {
      endpoint: host.endpoint, publicKeyB64: host.publicKeyB64, deviceToken: token,
      relay: this.createRelay(host.hostId, stored.credentialSlot, host.relay), preference: host.transportPreference
    };
    const session = new HostSession(target, this.makeTransport, this.hosts, this.random, this.diagnosticsFor(hostId));
    this.bindPaths(session, stored);
    if (this.backgrounded) {
      session.onBackground();
    }
    const started = session.start(true, undefined, entry.state === ConnectionState.Reconnecting, this.network.available);
    const rpc = this.attach(hostId, entry, session);
    await started;
    this.checkConnection(hostId, entry);
    return rpc;
  }

  private checkConnection(hostId: string, entry: HostConnection): void {
    if (this.connections.get(hostId) !== entry) {
      throw new RpcError('disconnected', 'Host connection was canceled');
    }
  }

  private createRelay(hostId: string, slot: string, route?: RelayRoute): RelaySession | undefined {
    if (!route) {
      return undefined;
    }
    return new RelaySession(route, this.credentials, slot, this.random, async (next: RelayRoute) => {
      const stored = this.hosts.list().find(host => host.profile.hostId === hostId && host.credentialSlot === slot);
      if (stored && next.assignmentEpoch > (stored.profile.relay?.assignmentEpoch ?? -1) &&
        !this.pairingRuns.get(stored.profile.publicKeyB64)?.publishing) {
        const updated = withTransport(stored, stored.profile.transportPreference, next);
        try {
          await this.hosts.put(updated);
        } catch (error) {
          throw storageError(error as Error, 'Could not save the Relay route', 'catalog', 'write');
        }
        this.publish();
      }
    });
  }

  private release(hostId: string): void {
    this.invalidatePreload(hostId, 'epoch');
    const entry = this.connections.get(hostId);
    if (!entry) {
      return;
    }
    this.catalog.purgeHost(hostId);
    this.connections.delete(hostId);
    entry.stopObserving?.();
    entry.session?.disconnect();
    const settled = entry.session?.settled();
    const previous = this.retiring.get(hostId);
    this.trackRetiring(hostId, Promise.all([previous, settled]).then(() => {}));
  }

  private trackRetiring(hostId: string, retiring: Promise<void>): void {
    this.retiring.set(hostId, retiring);
    retiring.then(() => {
      if (this.retiring.get(hostId) === retiring) {
        this.retiring.delete(hostId);
      }
    });
  }

  private attach(hostId: string, entry: HostConnection, session: HostSession): RuntimeRpc {
    const rpc = new RuntimeRpc(session, this.random);
    const stored = this.hosts.list().find(item => item.profile.hostId === hostId);
    rpc.bindCatalog(this.catalog, hostId, pairingScope(stored?.profile));
    entry.rpcInstanceId = String(++this.rpcSerial);
    entry.pairing = pairingScope(stored?.profile);
    entry.session = session;
    entry.rpc = rpc;
    const stop = session.observe(() => {
      if (entry.preloadEpoch !== session.connectionEpoch || session.state !== ConnectionState.Connected) {
        entry.preloadEpoch = session.connectionEpoch;
        this.invalidatePreload(hostId, 'epoch');
      }
      this.publish();
    });
    if (this.connections.get(hostId) === entry) {
      entry.stopObserving = stop;
    } else {
      stop();
    }
    return rpc;
  }

  private publish(): void {
    const warm = this.warmTail;
    if (warm && pairingScope(this.getHostSnapshot(warm.hostId)?.profile) !== warm.pairingScope) {
      this.invalidatePreload(warm.hostId, 'pairing');
    }
    this.coordinator.refreshGate();
    this.listeners.forEach((listener) => {
      try {
        listener();
      } catch {
        // Independent consumers still receive updates.
      }
    });
  }
}

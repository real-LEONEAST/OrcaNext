import { pairingScope, SessionSummary, snapshotKind, snapshots } from '../storage/EncryptedSnapshotCache';
import { ConnectionState, SessionSubscription } from '../session/HostSession';
import {
  activeConversationRows, AgentActivityRow, AgentNotice, AgentNotificationEvent, AgentTarget,
  agentActivityRows, agentNeedsYou, agentNotice, agentRunning, chatPaneKey, sessionIdForPane, copyAgentRow,
  currentAgentRows, NotificationCursor, notificationKey
} from '../rpc/AgentActivity';
import { RpcError } from '../rpc/RpcConnection';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { HostSnapshot, OrcaClientService } from './OrcaClientService';
import { ReadChanges, ReadWatermarks } from './ViewedActivity';
import { catalogFreshMs, PreviewCounters, PreviewStats } from './SharedCatalog';
import { AgentAlert, requiresOwnerAction } from './AgentNotifyHint';

interface PromptCause {
  kind: string;
}

interface AlertOrigin {
  sessionId: string;
  cause?: PromptCause;
}

interface NotificationDelivery {
  notificationEpoch: string;
  notificationSeq: number;
}

interface AlertEvent extends AgentNotificationEvent {
  structuredOrigin?: AlertOrigin;
  dismissedDelivery?: NotificationDelivery;
}

const POLL_INTERVAL = 12000;
function sameRows(left: AgentActivityRow[], right: AgentActivityRow[]): boolean {
  if (left === right) {
    return true;
  }
  if (left.length !== right.length) {
    return false;
  }
  for (let index = 0; index < left.length; index++) {
    if (left[index] !== right[index]) {
      return false;
    }
  }
  return true;
}

function sameNotices(left: AgentNotice[], right: AgentNotice[]): boolean {
  if (left === right) {
    return true;
  }
  if (left.length !== right.length) {
    return false;
  }
  for (let index = 0; index < left.length; index++) {
    if (left[index] !== right[index]) {
      return false;
    }
  }
  return true;
}
function unverified(row: AgentActivityRow, identity: string): AgentActivityRow {
  const copy = copyAgentRow(row, row.status === 'done' ? 'done' : 'unverifiable', row.unread);
  copy.previewPairing = identity;
  copy.paneKey = sessionIdForPane(row.paneKey) ? row.paneKey : '';
  copy.paneUnread = false;
  copy.parentPaneKey = undefined;
  return copy;
}

export interface VisibleAgentChat {
  hostId: string;
  sessionId: string;
  conversationId?: string;
}

interface ReconnectingRows {
  identity: string;
  confirmed?: ReadWatermarks;
  rows: AgentActivityRow[];
  worktreeRows: AgentActivityRow[];
  active: AgentActivityRow[];
}

export interface AgentWarmScope {
  hostId?: string;
  identity?: string;
  epoch?: number;
}

interface ActivityWarmPreview {
  hostId: string;
  identity: string;
  epoch: number;
  rows: AgentActivityRow[];
}

export interface HostTaskSummary {
  hostId: string;
  hostName: string;
  online: boolean;
  confirmed: boolean;
  activeCount: number;
  workingCount: number;
  monitoringCount: number;
  needsYouCount: number;
  unreadCount: number;
  activeWorktreeIds: string[];
  projectNames: string[];
  lastSyncedAt: number;
}

export interface TaskStatusSummary {
  onlineHostCount: number;
  runningCount: number;
  workingCount: number;
  monitoringCount: number;
  needsYouCount: number;
  unreadCount: number;
  activeByHost: Record<string, number>;
  activeWorktreesByHost: Record<string, number>;
  confirmedProjects: string[];
  hosts: HostTaskSummary[];
  lastSyncedAt: number;
  confirmedByCurrentConnection: boolean;
}

export interface FeedSnapshot {
  rows: AgentActivityRow[];
  activeRows: AgentActivityRow[];
  worktreeRows: AgentActivityRow[];
  notices: AgentNotice[];
  errors: number;
  truncated: boolean;
  settled: boolean;
  summary: TaskStatusSummary;
}

function sameNumberRecord(left: Record<string, number>, right: Record<string, number>): boolean {
  const keys = Object.keys(left);
  if (keys.length !== Object.keys(right).length) return false;
  for (const key of keys) {
    if (left[key] !== right[key]) return false;
  }
  return true;
}

function sameTaskSummary(left: TaskStatusSummary, right: TaskStatusSummary): boolean {
  return left.onlineHostCount === right.onlineHostCount &&
    left.runningCount === right.runningCount &&
    left.workingCount === right.workingCount &&
    left.monitoringCount === right.monitoringCount &&
    left.needsYouCount === right.needsYouCount &&
    left.unreadCount === right.unreadCount &&
    left.lastSyncedAt === right.lastSyncedAt &&
    left.confirmedByCurrentConnection === right.confirmedByCurrentConnection &&
    sameNumberRecord(left.activeByHost, right.activeByHost) &&
    sameNumberRecord(left.activeWorktreesByHost, right.activeWorktreesByHost) &&
    left.hosts.length === right.hosts.length;
}

export function buildTaskStatusSummary(rows: AgentActivityRow[], onlineHosts: OnlineHostSummaryInput[]): TaskStatusSummary {
  const onlineById = new Map<string, OnlineHostSummaryInput>();
  onlineHosts.forEach(host => onlineById.set(host.hostId, host));
  const hostMap = new Map<string, HostTaskSummary>();
  const hostWorktrees = new Map<string, Set<string>>();
  const hostProjects = new Map<string, Set<string>>();
  const allProjects = new Set<string>();
  let latestSyncedAt = 0;

  for (const host of onlineHosts) {
    const confirmed = host.received && !host.error;
    if (confirmed && host.lastSyncedAt > latestSyncedAt) {
      latestSyncedAt = host.lastSyncedAt;
    }
    hostMap.set(host.hostId, {
      hostId: host.hostId,
      hostName: host.name,
      online: true,
      confirmed,
      activeCount: 0,
      workingCount: 0,
      monitoringCount: 0,
      needsYouCount: 0,
      unreadCount: 0,
      activeWorktreeIds: [],
      projectNames: [],
      lastSyncedAt: confirmed ? host.lastSyncedAt : 0
    });
    hostWorktrees.set(host.hostId, new Set<string>());
    hostProjects.set(host.hostId, new Set<string>());
  }

  let runningCount = 0;
  let workingCount = 0;
  let monitoringCount = 0;
  let needsYouCount = 0;
  let unreadCount = 0;

  for (const row of rows) {
    let summary = hostMap.get(row.hostId);
    if (!summary) {
      summary = {
        hostId: row.hostId,
        hostName: row.hostName,
        online: false,
        confirmed: false,
        activeCount: 0,
        workingCount: 0,
        monitoringCount: 0,
        needsYouCount: 0,
        unreadCount: 0,
        activeWorktreeIds: [],
        projectNames: [],
        lastSyncedAt: 0
      };
      hostMap.set(row.hostId, summary);
      hostWorktrees.set(row.hostId, new Set<string>());
      hostProjects.set(row.hostId, new Set<string>());
    }
    const isNeedsYou = agentNeedsYou(row.status);
    const isWorking = row.status === 'working';
    const isMonitoring = row.status === 'monitoring';
    const isRunning = agentRunning(row.status);
    const isConfirmedRow = !row.previewPairing && onlineById.get(row.hostId)?.received === true &&
      onlineById.get(row.hostId)?.error !== true;
    if (isNeedsYou || isRunning) {
      summary.activeCount++;
      if (row.worktreeId) {
        hostWorktrees.get(row.hostId)?.add(row.worktreeId);
      }
    }
    if (isWorking) {
      summary.workingCount++;
      workingCount++;
    }
    if (isMonitoring) {
      summary.monitoringCount++;
      monitoringCount++;
    }
    if (isRunning) {
      runningCount++;
    }
    if (isNeedsYou) {
      summary.needsYouCount++;
      needsYouCount++;
    }
    if (row.unread) {
      summary.unreadCount++;
      unreadCount++;
    }
    if (isConfirmedRow && row.tree?.displayName) {
      const name = row.tree.displayName.trim();
      if (name) {
        hostProjects.get(row.hostId)?.add(name);
        allProjects.add(name);
      }
    }
  }

  const activeByHost: Record<string, number> = {};
  const activeWorktreesByHost: Record<string, number> = {};
  const hosts: HostTaskSummary[] = [];
  hostMap.forEach((entry, hostId) => {
    const trees = Array.from(hostWorktrees.get(hostId) ?? []);
    const projects = Array.from(hostProjects.get(hostId) ?? []);
    entry.activeWorktreeIds = trees;
    entry.projectNames = projects;
    activeByHost[hostId] = entry.activeCount;
    activeWorktreesByHost[hostId] = trees.length;
    hosts.push(entry);
  });

  const confirmedByCurrentConnection = onlineHosts.length > 0 &&
    onlineHosts.every(host => host.received && !host.error);

  return {
    onlineHostCount: onlineHosts.length,
    runningCount,
    workingCount,
    monitoringCount,
    needsYouCount,
    unreadCount,
    activeByHost,
    activeWorktreesByHost,
    confirmedProjects: Array.from(allProjects),
    hosts,
    lastSyncedAt: latestSyncedAt,
    confirmedByCurrentConnection
  };
}

export interface OnlineHostSummaryInput {
  hostId: string;
  name: string;
  received: boolean;
  error: boolean;
  lastSyncedAt: number;
}

class OnlineHost {
  readonly hostId: string;
  name: string;
  readonly identity: string;
  received = false;
  lastSyncedAt = 0;
  readonly rpc: RuntimeRpc;
  readonly epoch: number;
  snapshotId: string | null = null;
  rows: AgentActivityRow[] = [];
  worktreeRows: AgentActivityRow[] = [];
  loading = false;
  reload = false;
  readVersion = 0;
  readonly writes = new Map<string, Promise<void>>();
  confirmed?: ReadWatermarks;
  unavailable = false;
  error = false;
  truncated = false;
  stream?: SessionSubscription;
  notificationsUnavailable = false;
  noticeEpoch = '';
  catchup = false;
  caughtUp = false;
  queued: AgentNotificationEvent[] = [];
  seenDeliveries = new Set<string>();

  constructor(host: HostSnapshot, rpc: RuntimeRpc, confirmed?: ReadWatermarks) {
    this.confirmed = confirmed;
    this.hostId = host.profile.hostId;
    this.name = host.profile.name;
    this.identity = pairingScope(host.profile);
    this.rpc = rpc;
    this.epoch = host.connectionEpoch;
  }
}

function isMissingMethod(error: Error): boolean {
  return error instanceof RpcError &&
    ['method_not_found', 'method_not_supported', 'unknown_method', 'permission_denied'].includes(error.code);
}

export class AgentFeed {
  private readonly hits = new PreviewCounters();

  cacheStats(): PreviewStats {
    return this.hits.stats();
  }

  private readonly online = new Map<string, OnlineHost>();
  private readonly reconnecting = new Map<string, ReconnectingRows>();
  private readonly warmPreviews = new Map<string, ActivityWarmPreview>();
  private readonly previews = new Map<string, string>();
  private readonly cursors = new Map<string, NotificationCursor>();
  private notices: AgentNotice[] = [];
  private visibleChat?: VisibleAgentChat;
  private stopObserving?: () => void;
  private timer = -1;
  private paused = false;
  private readonly service: OrcaClientService;
  private readonly publish: (snapshot: FeedSnapshot) => void;
  private readonly onNotice?: (notice: AgentAlert) => void;
  private readonly changes?: ReadChanges;
  private published?: FeedSnapshot;

  constructor(service: OrcaClientService, publish: (snapshot: FeedSnapshot) => void,
    onNotice?: (notice: AgentAlert) => void, changes?: ReadChanges) {
    this.service = service;
    this.publish = publish;
    this.onNotice = onNotice;
    this.changes = changes;
  }

  start(poll: boolean = true): void {
    if (this.stopObserving) return;
    this.paused = !poll;
    this.stopObserving = this.service.observeHosts(() => this.syncHosts());
    if (poll) this.resumePolling();
  }

  // Notifications and last good rows outlive the timer, including while the ability is backgrounded.
  pausePolling(): void {
    this.paused = true;
    clearInterval(this.timer);
    this.timer = -1;
  }

  resumePolling(): void {
    if (!this.stopObserving || this.timer !== -1) return;
    const refresh = this.paused;
    this.paused = false;
    this.timer = setInterval(() => this.refresh(), POLL_INTERVAL);
    if (refresh) this.refresh();
  }

  stop(): void {
    this.stopObserving?.();
    this.stopObserving = undefined;
    this.pausePolling();
    this.online.forEach(host => host.stream?.unsubscribe().catch(() => {}));
    this.previews.clear();
    this.online.clear();
    this.reconnecting.clear();
    this.warmPreviews.clear();
    this.published = undefined;
  }

  refresh(): void {
    if (this.paused) return;
    if (this.reconnecting.size > 0) {
      this.update();
    }
    this.online.forEach((host, id) => {
      this.loadRows(id, host);
      if (!host.stream && !host.notificationsUnavailable) {
        this.subscribe(id, host);
      } else if (host.noticeEpoch && !host.caughtUp) {
        this.catchUp(id, host);
      }
    });
  }

  cachedWorkspaceRows(hostId: string, epoch: number, identity: string): AgentActivityRow[] {
    const host = this.online.get(hostId);
    if (!host?.received || host.identity !== identity || host.epoch !== epoch || host.error ||
      this.reconnecting.has(hostId) || Date.now() - host.lastSyncedAt >= catalogFreshMs('workspaces')) {
      if (this.hits) this.hits.misses++;
      return [];
    }
    if (this.hits) this.hits.warmHits++;
    return currentAgentRows(host.worktreeRows, Date.now(), false);
  }

  confirmedRows(hostId: string, epoch: number): AgentActivityRow[] | undefined {
    const host = this.online.get(hostId);
    return host?.received && !host.error && host.epoch === epoch && !this.reconnecting.has(hostId) ?
      host.worktreeRows : undefined;
  }

  // Fill a discardable read-only preview only while the caller's scope and
  // generation are valid. Never writes snapshots, changes read state, emits
  // notifications or overrides a confirmed online host.
  warmActivityFromReadOnly(rows: AgentActivityRow[], scopeCheck: () => boolean, scope?: AgentWarmScope): number {
    if (typeof scopeCheck !== 'function' || !scopeCheck()) return 0;
    const grouped = new Map<string, AgentActivityRow[]>();
    const identities = new Map<string, string>();
    rows.forEach((row, index) => {
      if (!row || typeof row.hostId !== 'string' || !row.hostId) return;
      if (scope?.hostId && row.hostId !== scope.hostId) return;
      if (typeof row.worktreeId !== 'string' || !row.worktreeId) return;
      if (!row.tree || typeof row.tree.id !== 'string' || row.tree.id !== row.worktreeId) return;
      if (typeof row.paneKey !== 'string') return;
      const session = sessionIdForPane(row.paneKey);
      const identity = scope?.identity ?? row.previewPairing;
      if (typeof identity !== 'string' || !identity) return;
      const priorIdentity = identities.get(row.hostId);
      if (priorIdentity && priorIdentity !== identity) return;
      identities.set(row.hostId, identity);
      const host = this.online.get(row.hostId);
      if (host && (host.identity !== identity ||
        (scope?.epoch !== undefined && host.epoch !== scope.epoch))) return;
      if (host && host.received && !host.error && !this.reconnecting.has(row.hostId)) return;
      if (this.previews.size > 0 && this.previews.get(row.hostId) !== identity) return;
      const copy = copyAgentRow(row, row.status === 'done' ? 'done' : 'unverifiable', false);
      copy.key = JSON.stringify([row.hostId, 'warm', identity, session || String(index)]);
      copy.previewPairing = identity;
      copy.paneKey = session ? chatPaneKey(session) : '';
      copy.paneUnread = false;
      copy.parentPaneKey = undefined;
      const list = grouped.get(row.hostId) ?? [];
      list.push(copy);
      grouped.set(row.hostId, list);
    });
    if (!scopeCheck()) return 0;
    let accepted = 0;
    grouped.forEach((list, hostId) => {
      const identity = identities.get(hostId) ?? '';
      if (!identity || !list.length) return;
      const host = this.online.get(hostId);
      if (host && host.received && !host.error && !this.reconnecting.has(hostId)) return;
      const epoch = scope?.epoch ?? host?.epoch ?? 0;
      const existing = this.warmPreviews.get(hostId);
      if (existing && existing.identity === identity && existing.epoch === epoch) {
        let priorMax = 0;
        existing.rows.forEach(item => { if (item.time > priorMax) priorMax = item.time; });
        let nextMax = 0;
        list.forEach(item => { if (item.time > nextMax) nextMax = item.time; });
        if (priorMax > nextMax) return;
      }
      this.warmPreviews.set(hostId, { hostId, identity, epoch, rows: list });
      accepted += list.length;
    });
    return accepted;
  }

  warmPreviewRows(hostId: string, epoch: number, identity: string): AgentActivityRow[] {
    const entry = this.warmPreviews.get(hostId);
    if (!entry || entry.identity !== identity || entry.epoch !== epoch) return [];
    const host = this.online.get(hostId);
    if (host && host.epoch === epoch && host.received && !host.error && !this.reconnecting.has(hostId)) return [];
    return entry.rows.slice();
  }

  discardWarmPreviews(hostId?: string, identity?: string): void {
    if (hostId === undefined) {
      this.warmPreviews.clear();
      return;
    }
    const entry = this.warmPreviews.get(hostId);
    if (entry && (identity === undefined || entry.identity === identity)) {
      this.warmPreviews.delete(hostId);
    }
  }

  async markRead(target: AgentTarget, through: number, botId?: string): Promise<void> {
    const host = this.online.get(target.hostId);
    if (target.previewPairing || !host || !host.received || host.error || this.reconnecting.has(target.hostId) ||
      !target.worktreeId || !target.paneKey || !Number.isFinite(through) || through <= 0) {
      throw new RpcError('disconnected', 'No confirmed activity to mark read');
    }
    const key = JSON.stringify([target.worktreeId, target.paneKey, through]);
    const pending = host.writes.get(key);
    if (pending) {
      return pending;
    }
    const request = this.writeRead(host, { hostId: target.hostId, worktreeId: target.worktreeId,
      paneKey: target.paneKey }, through, botId);
    host.writes.set(key, request);
    try {
      await request;
    } finally {
      host.writes.delete(key);
    }
  }

  private async writeRead(host: OnlineHost, target: AgentTarget, through: number, botId?: string): Promise<void> {
    await host.rpc.markAgentRead(target.paneKey, through);
    if (this.online.get(target.hostId) !== host) {
      return;
    }
    // The host may replay an older unread bit after a successful setRead.
    if (!host.confirmed) host.confirmed = new ReadWatermarks();
    if (!host.confirmed.confirm(target, through)) return;
    host.rows = this.mergeConfirmed(host, host.rows);
    host.worktreeRows = this.mergeConfirmed(host, host.worktreeRows);
    // A read receipt covers a pane, not every outstanding question in that pane.
    this.refreshAfterRead(target.hostId, host.epoch, target.worktreeId, botId);
    this.update();
  }

  private mergeConfirmed(host: OnlineHost, rows: AgentActivityRow[], previous?: AgentActivityRow[]): AgentActivityRow[] {
    const confirmed = host.confirmed;
    if (!confirmed) return rows;
    const latest = new Map<string, AgentActivityRow>();
    previous?.forEach(row => latest.set(row.key, row));
    return rows.map(row => {
      if (!(row.time > 0)) return row;
      const through = confirmed.through(row);
      if (through === undefined || row.time > through) return row;
      // A post-write reconciliation can replay the old turn even when the
      // newer one was already on screen before the acknowledgement arrived.
      const prior = latest.get(row.key);
      if (prior && prior.time > through) return prior;
      return row.unread ? copyAgentRow(row, row.status, false) : row;
    });
  }

  refreshAfterRead(hostId: string, epoch: number, worktreeId: string, botId?: string): void {
    const host = this.online.get(hostId);
    if (!host || host.epoch !== epoch) {
      return;
    }
    host.readVersion++;
    host.snapshotId = null;
    this.refreshHost(hostId);
    if (this.changes) {
      // Refresh even when navigation has unmounted the workspace list. A mounted list shares this request.
      const worktrees = host.rpc.readWorktrees(undefined, true);
      worktrees.catch(() => {});
      this.changes.publish({ hostId, epoch, worktreeId, botId, worktrees });
    }
  }

  refreshHost(hostId: string): void {
    const host = this.online.get(hostId);
    if (host) {
      host.reload = host.loading;
      this.loadRows(hostId, host);
    }
  }

  dismiss(key: string): void {
    if (!this.notices.some(notice => notice.key === key)) return;
    this.notices = this.notices.filter(notice => notice.key !== key);
    // A banner tap should not sort every activity row again before opening the chat.
    const snapshot = this.published;
    if (snapshot) {
      this.published = {
        rows: snapshot.rows, activeRows: snapshot.activeRows, worktreeRows: snapshot.worktreeRows,
        notices: snapshot.notices.filter(notice => notice.key !== key), errors: snapshot.errors,
        truncated: snapshot.truncated, settled: snapshot.settled, summary: snapshot.summary
      };
      this.publish(this.published);
    }
  }

  private inVisibleChat(notice: AgentNotice): boolean {
    const chat = this.visibleChat;
    return !!chat && !!chat.sessionId && chat.hostId === notice.hostId && !!notice.sessionId &&
      (notice.sessionId === chat.sessionId || notice.sessionId === chat.conversationId);
  }

  setVisibleChat(chat?: VisibleAgentChat): void {
    // Suppress new banners in the visible chat without consuming its pending siblings.
    this.visibleChat = chat;
  }

  private syncHosts(): void {
    const snapshots = this.service.listHostSnapshots();
    const connected = snapshots.filter(host => host.state === ConnectionState.Connected);
    const retained = new Map<string, string>();
    for (const snapshot of snapshots) {
      if (snapshot.state !== ConnectionState.Failed && snapshot.fault?.action !== 'pair') {
        retained.set(snapshot.profile.hostId, pairingScope(snapshot.profile));
      }
    }
    this.previews.forEach((identity, id) => {
      if (retained.get(id) !== identity) this.previews.delete(id);
    });
    this.warmPreviews.forEach((entry, id) => {
      if (retained.get(id) !== entry.identity) this.warmPreviews.delete(id);
    });
    this.reconnecting.forEach((cached, id) => {
      if (retained.get(id) !== cached.identity) {
        this.reconnecting.delete(id);
        this.cursors.delete(id);
        this.notices = this.notices.filter(notice => notice.hostId !== id);
      }
    });
    this.online.forEach((host, id) => {
      const next = snapshots.find(snapshot => snapshot.profile.hostId === id);
      if (next?.state !== ConnectionState.Connected || next.connectionEpoch !== host.epoch || retained.get(id) !== host.identity ||
        this.service.rpcFor(id) !== host.rpc) {
        // Keep display data only. Old callbacks, cursor reads and writes must
        // never target a host through its previous connection.
        if (retained.get(id) === host.identity && (host.rows.length || host.worktreeRows.length)) {
          this.hits.warmHits++;
          this.reconnecting.set(id, { identity: host.identity, confirmed: host.identity ? host.confirmed : undefined,
            rows: host.rows.map(row => unverified(row, host.identity)),
            worktreeRows: host.worktreeRows.map(row => unverified(row, host.identity)),
            active: host.identity ? activeConversationRows(host.rows).map(row => unverified(row, host.identity)) : [] });
        }
        if (retained.get(id) !== host.identity) {
          this.cursors.delete(id);
          this.notices = this.notices.filter(notice => notice.hostId !== id);
        }
        this.online.delete(id);
        host.stream?.unsubscribe().catch(() => {});
      }
    });
    for (const snapshot of snapshots) {
      const id = snapshot.profile.hostId;
      const identity = retained.get(id);
      if (identity && !this.previews.has(id) && !this.reconnecting.has(id) && !this.online.get(id)?.received) {
        this.previews.set(id, identity);
        this.restore(id, snapshot.profile.name, identity);
      }
    }
    connected.forEach(snapshot => {
      const id = snapshot.profile.hostId;
      if (!retained.has(id)) return;
      const existing = this.online.get(id);
      if (existing) {
        existing.name = snapshot.profile.name;
      } else {
        const host = new OnlineHost(snapshot, this.service.rpcFor(id), this.reconnecting.get(id)?.confirmed);
        this.online.set(id, host);
        this.loadRows(id, host);
        this.subscribe(id, host);
      }
    });
    const saved = new Set(Array.from(retained.keys()));
    this.notices = this.notices.filter(notice => saved.has(notice.hostId));
    this.cursors.forEach((_cursor, id) => {
      if (!saved.has(id)) {
        this.cursors.delete(id);
      }
    });
    this.update();
  }

  private async restore(id: string, hostName: string, identity: string): Promise<void> {
    const page = await snapshots.read(id, snapshotKind('activity', identity));
    if (this.previews.get(id) !== identity || this.online.get(id)?.received || this.reconnecting.has(id)) {
      this.hits.discarded++;
      return;
    }
    if (!page?.payload.activity) {
      this.hits.misses++;
      return;
    }
    this.hits.snapshotHits++;
    const rows: AgentActivityRow[] = [];
    const active: AgentActivityRow[] = [];
    page.payload.activity.forEach((entry, index) => {
      const row: AgentActivityRow = { key: JSON.stringify([id, 'preview', index]), hostId: id, hostName,
        tree: entry.tree, worktreeId: entry.tree.id, previewPairing: identity,
        paneKey: entry.sessionId ? chatPaneKey(entry.sessionId) : '', title: entry.title,
        status: 'unverifiable', unread: false, time: entry.time };
      rows.push(row);
      if (entry.active) active.push(row);
    });
    this.reconnecting.set(id, { identity, rows, worktreeRows: rows, active });
    this.update();
  }

  private async loadRows(id: string, host: OnlineHost): Promise<void> {
    if (this.paused || host.loading || host.unavailable) {
      return;
    }
    host.loading = true;
    const readVersion = host.readVersion;
    try {
      const reply = await host.rpc.readAgentActivity(host.snapshotId);
      if (this.online.get(id) !== host || readVersion !== host.readVersion) {
        return;
      }
      if (reply?.unchanged !== true) {
        if (!Array.isArray(reply?.worktrees)) {
          throw new RpcError('protocol', 'Invalid agent activity reply');
        }
        const incoming = this.mergeConfirmed(host, agentActivityRows(id, host.name, reply), host.rows);
        host.rows = incoming;
        host.worktreeRows = this.mergeConfirmed(host, agentActivityRows(id, host.name, reply, true), host.worktreeRows);
        this.reconnecting.delete(id);
        this.warmPreviews.delete(id);
        host.received = true;
        host.lastSyncedAt = Date.now();
        const active = new Set(activeConversationRows(incoming).map(row => row.key));
        snapshots.write(id, snapshotKind('activity', host.identity), { activity: incoming.map((row): SessionSummary =>
          ({ sessionId: sessionIdForPane(row.paneKey) || undefined, title: row.title, tree: row.tree,
            time: row.time, active: active.has(row.key) })) });
        host.snapshotId = reply.snapshotId ?? null;
        host.truncated = reply.truncated === true;
      } else if (host.received && host.snapshotId !== null) {
        host.lastSyncedAt = Date.now();
      } else {
        throw new RpcError('protocol', 'Missing initial activity snapshot');
      }
      host.error = false;
    } catch (error) {
      if (readVersion === host.readVersion) {
        host.error = true;
        host.unavailable = isMissingMethod(error as Error);
      }
    } finally {
      host.loading = false;
      if (this.online.get(id) === host) {
        this.update();
        if (host.reload) {
          host.reload = false;
          this.loadRows(id, host);
        }
      }
    }
  }

  private subscribe(id: string, host: OnlineHost): void {
    host.caughtUp = false;
    host.noticeEpoch = '';
    host.queued = [];
    try {
      host.stream = host.rpc.subscribeNotifications((event, error) => {
        if (this.online.get(id) !== host) {
          return;
        }
        if (error || event?.type === 'end') {
          host.stream = undefined;
          host.notificationsUnavailable = !!error && isMissingMethod(error);
        } else if (event?.type === 'ready') {
          host.noticeEpoch = event.epoch ?? '';
          this.catchUp(id, host);
        } else if (event) {
          if (host.caughtUp) {
            this.acceptNotifications(id, host, [event], true);
          } else {
            host.queued.push(event);
            if (host.queued.length > 256) {
              host.queued.shift();
            }
          }
        }
      });
    } catch (error) {
      host.notificationsUnavailable = isMissingMethod(error as Error);
    }
  }

  private async catchUp(id: string, host: OnlineHost): Promise<void> {
    if (host.catchup || host.caughtUp) {
      return;
    }
    host.catchup = true;
    const stream = host.stream;
    const prior = this.cursors.get(id) ?? this.service.notificationCursor(id);
    const cursor = prior && (!host.noticeEpoch || host.noticeEpoch === prior.epoch) ? prior : undefined;
    try {
      const reply = await host.rpc.missedNotifications(cursor);
      if (this.online.get(id) !== host || host.stream !== stream || !Array.isArray(reply?.notifications)) {
        return;
      }
      host.noticeEpoch = reply.epoch ?? host.noticeEpoch;
      host.caughtUp = true;
      this.acceptNotifications(id, host, [...reply.notifications, ...host.queued]);
      host.queued = [];
    } catch (error) {
      if (isMissingMethod(error as Error) && this.online.get(id) === host && host.stream === stream) {
        host.caughtUp = true;
        this.acceptNotifications(id, host, host.queued);
        host.queued = [];
      }
    } finally {
      host.catchup = false;
    }
  }

  private acceptNotifications(id: string, host: OnlineHost, events: AlertEvent[],
    live: boolean = false): void {
    let cursor = this.cursors.get(id) ?? this.service.notificationCursor(id);
    let changed = false;
    for (const event of events.sort((left, right) => (left.notificationSeq ?? 0) - (right.notificationSeq ?? 0))) {
      const epoch = event.notificationEpoch;
      const sequence = event.notificationSeq;
      if (!epoch || (host.noticeEpoch && epoch !== host.noticeEpoch) ||
        sequence === undefined || !Number.isSafeInteger(sequence) || sequence < 1 ||
        (cursor?.epoch === epoch && sequence <= cursor.sequence)) {
        continue;
      }
      const deliveryKey = notificationKey(id, epoch, sequence);
      if (!host.seenDeliveries) {
        host.seenDeliveries = new Set<string>();
      }
      if (host.seenDeliveries.has(deliveryKey)) {
        continue;
      }
      host.seenDeliveries.add(deliveryKey);
      if (host.seenDeliveries.size > 512) {
        const first = host.seenDeliveries.values().next();
        if (!first.done) host.seenDeliveries.delete(first.value);
      }
      host.noticeEpoch = epoch;
      cursor = { epoch, sequence };
      this.cursors.set(id, cursor);
      changed = true;
      if (event.type === 'dismiss' && event.notificationId) {
        const delivery = event.dismissedDelivery;
        const key = delivery ? notificationKey(id, delivery.notificationEpoch, delivery.notificationSeq) : undefined;
        // Older hosts send only a reusable desktop ID. Retire at most one matching delivery.
        const dismissed = this.notices.find(notice => notice.hostId === id &&
          notice.notificationId === event.notificationId && (!key || notice.key === key));
        if (dismissed) this.notices = this.notices.filter(notice => notice.key !== dismissed.key);
      } else {
        const notice = agentNotice(id, host.name, event) as AgentAlert | undefined;
        if (notice) {
          notice.agentState = event.structuredOrigin?.cause?.kind === 'prompt' ? 'needs-input' : event.agentState;
          if (requiresOwnerAction(notice) && !this.inVisibleChat(notice)) {
            this.notices = [notice, ...this.notices].slice(0, 20);
          }
          // System delivery has its own foreground check and never depends on the banner queue.
          if (live) {
            this.onNotice?.(notice);
          }
        }
      }
    }
    if (changed && cursor) {
      this.service.saveNotificationCursor(id, cursor).catch(() => {});
      this.refreshHost(id);
      this.update();
    }
  }

  private update(): void {
    const hosts = Array.from(this.online.values());
    const now = Date.now();
    const cached = Array.from(this.reconnecting.values());
    const nextRows = hosts.flatMap(host => host.error ? host.rows.map(row => unverified(row, host.identity)) : currentAgentRows(host.rows, now, false))
      .concat(cached.flatMap(host => currentAgentRows(host.rows, now, false)))
      .sort((left, right) => right.time - left.time);
    const nextActiveRows = activeConversationRows(nextRows).concat(cached.flatMap(host => host.active)).slice(0, 3);
    const nextWorktreeRows = hosts.flatMap(host =>
      host.error ? host.worktreeRows.map(row => unverified(row, host.identity)) : currentAgentRows(host.worktreeRows, now, false))
      .concat(cached.flatMap(host => currentAgentRows(host.worktreeRows, now, false)));
    const nextNotices = this.notices.filter(notice => this.online.has(notice.hostId));
    const errors = hosts.filter(host => host.error).length;
    const truncated = hosts.some(host => host.truncated);
    const settled = hosts.every(host => host.received || host.error || host.unavailable || !host.loading);
    const nextSummary = buildTaskStatusSummary(nextRows, hosts.map((host): OnlineHostSummaryInput => ({
      hostId: host.hostId,
      name: host.name,
      received: host.received,
      error: host.error,
      lastSyncedAt: host.lastSyncedAt
    })));
    const prior = this.published;
    const rows = prior && sameRows(prior.rows, nextRows) ? prior.rows : nextRows;
    const activeRows = prior && sameRows(prior.activeRows, nextActiveRows) ? prior.activeRows : nextActiveRows;
    const worktreeRows = prior && sameRows(prior.worktreeRows, nextWorktreeRows) ? prior.worktreeRows : nextWorktreeRows;
    const notices = prior && sameNotices(prior.notices, nextNotices) ? prior.notices : nextNotices;
    const summary = prior && sameTaskSummary(prior.summary, nextSummary) ? prior.summary : nextSummary;
    if (prior && rows === prior.rows && activeRows === prior.activeRows && worktreeRows === prior.worktreeRows &&
      notices === prior.notices && errors === prior.errors && truncated === prior.truncated &&
      settled === prior.settled && summary === prior.summary) {
      return;
    }
    const snapshot: FeedSnapshot = { rows, activeRows, worktreeRows, notices, errors, truncated, settled, summary };
    this.published = snapshot;
    this.publish(snapshot);
  }
}

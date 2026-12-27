import { ConnectionState, SessionSubscription } from '../session/HostSession';
import {
  activeConversationRows, activityKey, AgentActivityRow, AgentNotice, AgentNotificationEvent, AgentTarget,
  agentActivityRows, agentNotice, copyAgentRow, currentAgentRows, NotificationCursor
} from '../rpc/AgentActivity';
import { RpcError } from '../rpc/RpcConnection';
import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { HostSnapshot, OrcaClientService } from './OrcaClientService';
import type { ReadChanges } from './ViewedActivity';

const POLL_INTERVAL = 12000;
const RECONNECT_SNAPSHOT_MS = 30000;

export interface VisibleAgentChat {
  hostId: string;
  sessionId: string;
  conversationId?: string;
}

interface ReconnectingRows {
  publicKey: string;
  rows: AgentActivityRow[];
  worktreeRows: AgentActivityRow[];
  expiresAt: number;
}

interface FeedSnapshot {
  rows: AgentActivityRow[];
  activeRows: AgentActivityRow[];
  worktreeRows: AgentActivityRow[];
  notices: AgentNotice[];
  errors: number;
  truncated: boolean;
}

class OnlineHost {
  name: string;
  readonly publicKey: string;
  readonly rpc: RuntimeRpc;
  readonly epoch: number;
  snapshotId: string | null = null;
  rows: AgentActivityRow[] = [];
  worktreeRows: AgentActivityRow[] = [];
  loading = false;
  reload = false;
  readVersion = 0;
  readonly writes = new Map<string, Promise<void>>();
  unavailable = false;
  error = false;
  truncated = false;
  stream?: SessionSubscription;
  notificationsUnavailable = false;
  noticeEpoch = '';
  catchup = false;
  caughtUp = false;
  queued: AgentNotificationEvent[] = [];

  constructor(host: HostSnapshot, rpc: RuntimeRpc) {
    this.name = host.profile.name;
    this.publicKey = host.profile.publicKeyB64;
    this.rpc = rpc;
    this.epoch = host.connectionEpoch;
  }
}

function isMissingMethod(error: Error): boolean {
  return error instanceof RpcError &&
    ['method_not_found', 'method_not_supported', 'unknown_method', 'permission_denied'].includes(error.code);
}

export class AgentFeed {
  private readonly online = new Map<string, OnlineHost>();
  private readonly reconnecting = new Map<string, ReconnectingRows>();
  private readonly cursors = new Map<string, NotificationCursor>();
  private notices: AgentNotice[] = [];
  private visibleChat?: VisibleAgentChat;
  private stopObserving?: () => void;
  private timer = -1;
  private readonly service: OrcaClientService;
  private readonly publish: (snapshot: FeedSnapshot) => void;
  private readonly onNotice?: (notice: AgentNotice) => void;
  private readonly changes?: ReadChanges;

  constructor(service: OrcaClientService, publish: (snapshot: FeedSnapshot) => void,
    onNotice?: (notice: AgentNotice) => void, changes?: ReadChanges) {
    this.service = service;
    this.publish = publish;
    this.onNotice = onNotice;
    this.changes = changes;
  }

  start(): void {
    this.stopObserving = this.service.observeHosts(() => this.syncHosts());
    this.timer = setInterval(() => this.refresh(), POLL_INTERVAL);
  }

  stop(): void {
    this.stopObserving?.();
    this.stopObserving = undefined;
    clearInterval(this.timer);
    this.online.forEach(host => host.stream?.unsubscribe().catch(() => {}));
    this.online.clear();
    this.reconnecting.clear();
  }

  refresh(): void {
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

  confirmedRows(hostId: string, epoch: number): AgentActivityRow[] | undefined {
    const host = this.online.get(hostId);
    return host && host.epoch === epoch && !this.reconnecting.has(hostId) ?
      (host.error ? [] : host.worktreeRows) : undefined;
  }

  async markRead(target: AgentTarget, through: number, botId?: string): Promise<void> {
    const host = this.online.get(target.hostId);
    if (!host || this.reconnecting.has(target.hostId) || !target.paneKey || !Number.isFinite(through) || through <= 0) {
      throw new RpcError('disconnected', 'No confirmed activity to mark read');
    }
    const key = JSON.stringify([target.paneKey, through]);
    const pending = host.writes.get(key);
    if (pending) {
      return pending;
    }
    const request = this.writeRead(host, target, through, botId);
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
    // Keep newer turns unread and reconcile the host's verdict after the write.
    const key = activityKey(target);
    const markRow = (row: AgentActivityRow): AgentActivityRow =>
      row.key === key && row.time > 0 && row.time <= through ? copyAgentRow(row, row.status, false) : row;
    host.rows = host.rows.map(markRow);
    host.worktreeRows = host.worktreeRows.map(markRow);
    this.notices = this.notices.filter(notice =>
      activityKey(notice) !== key || !notice.time || notice.time > through);
    this.refreshAfterRead(target.hostId, host.epoch, target.worktreeId, botId);
    this.update();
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
    this.notices = this.notices.filter(notice => notice.key !== key);
    this.update();
  }

  private inVisibleChat(notice: AgentNotice): boolean {
    const chat = this.visibleChat;
    return !!chat && !!chat.sessionId && chat.hostId === notice.hostId && !!notice.sessionId &&
      (notice.sessionId === chat.sessionId || notice.sessionId === chat.conversationId);
  }

  setVisibleChat(chat?: VisibleAgentChat): void {
    this.visibleChat = chat;
    // Consume queued banners too, so they cannot reappear after leaving the conversation.
    if (chat && this.notices.some(notice => this.inVisibleChat(notice))) {
      this.notices = this.notices.filter(notice => !this.inVisibleChat(notice));
      this.update();
    }
  }

  dismissTarget(target: AgentTarget): void {
    this.notices = this.notices.filter(notice => notice.hostId !== target.hostId ||
      notice.worktreeId !== target.worktreeId || notice.paneKey !== target.paneKey);
    this.update();
  }

  private syncHosts(): void {
    const snapshots = this.service.listHostSnapshots();
    const connected = snapshots.filter(host => host.state === ConnectionState.Connected);
    this.reconnecting.forEach((cached, id) => {
      const next = snapshots.find(snapshot => snapshot.profile.hostId === id);
      if (!next || next.profile.publicKeyB64 !== cached.publicKey ||
        (next.state !== ConnectionState.Reconnecting && next.state !== ConnectionState.Connected)) {
        this.reconnecting.delete(id);
      }
    });
    this.online.forEach((host, id) => {
      const next = snapshots.find(snapshot => snapshot.profile.hostId === id);
      if (next?.state !== ConnectionState.Connected || next.connectionEpoch !== host.epoch ||
        this.service.rpcFor(id) !== host.rpc) {
        // Keep display data only. Old callbacks, cursor reads and writes must
        // never target a host through its previous connection.
        if (next?.state === ConnectionState.Reconnecting && next.profile.publicKeyB64 === host.publicKey &&
          (host.rows.length || host.worktreeRows.length)) {
          this.reconnecting.set(id, { publicKey: host.publicKey, rows: host.rows, worktreeRows: host.worktreeRows,
            expiresAt: Date.now() + RECONNECT_SNAPSHOT_MS });
        }
        this.online.delete(id);
        host.stream?.unsubscribe().catch(() => {});
      }
    });
    connected.forEach(snapshot => {
      const id = snapshot.profile.hostId;
      const existing = this.online.get(id);
      if (existing) {
        existing.name = snapshot.profile.name;
      } else {
        const host = new OnlineHost(snapshot, this.service.rpcFor(id));
        this.online.set(id, host);
        this.loadRows(id, host);
        this.subscribe(id, host);
      }
    });
    const saved = new Set(snapshots.map(snapshot => snapshot.profile.hostId));
    this.notices = this.notices.filter(notice => saved.has(notice.hostId));
    this.cursors.forEach((_cursor, id) => {
      if (!saved.has(id)) {
        this.cursors.delete(id);
      }
    });
    this.update();
  }

  private async loadRows(id: string, host: OnlineHost): Promise<void> {
    if (host.loading || host.unavailable) {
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
        const incoming = agentActivityRows(id, host.name, reply);
        const cleared = new Map<string, number>();
        incoming.forEach(row => {
          if (!row.unread && row.status === 'done' && row.time > 0) {
            cleared.set(row.key, row.time);
          }
        });
        this.notices = this.notices.filter(notice =>
          notice.hostId !== id || (notice.time ?? Number.MAX_SAFE_INTEGER) > (cleared.get(activityKey(notice)) ?? 0));
        host.rows = incoming;
        host.worktreeRows = agentActivityRows(id, host.name, reply, true);
        this.reconnecting.delete(id);
        host.snapshotId = reply.snapshotId ?? null;
        host.truncated = reply.truncated === true;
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

  private acceptNotifications(id: string, host: OnlineHost, events: AgentNotificationEvent[],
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
      host.noticeEpoch = epoch;
      cursor = { epoch, sequence };
      this.cursors.set(id, cursor);
      changed = true;
      if (event.type === 'dismiss' && event.notificationId) {
        this.notices = this.notices.filter(notice =>
          notice.hostId !== id || notice.notificationId !== event.notificationId);
      } else {
        const notice = agentNotice(id, host.name, event);
        if (notice) {
          this.notices = this.notices.filter(item =>
            item.hostId !== id || !notice.notificationId || item.notificationId !== notice.notificationId);
          if (!this.inVisibleChat(notice)) {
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
    this.reconnecting.forEach((cached, id) => {
      if (cached.expiresAt <= now) {
        this.reconnecting.delete(id);
      }
    });
    const cached = Array.from(this.reconnecting.values());
    const rows = hosts.flatMap(host => currentAgentRows(host.rows, now, host.error))
      .concat(cached.flatMap(host => currentAgentRows(host.rows, now, false)))
      .sort((left, right) => right.time - left.time);
    this.publish({
      rows,
      activeRows: activeConversationRows(rows),
      worktreeRows: hosts.flatMap(host => currentAgentRows(host.worktreeRows, now, host.error))
        .concat(cached.flatMap(host => currentAgentRows(host.worktreeRows, now, false))),
      notices: this.notices.filter(notice => this.online.has(notice.hostId)),
      errors: hosts.filter(host => host.error).length,
      truncated: hosts.some(host => host.truncated)
    });
  }
}

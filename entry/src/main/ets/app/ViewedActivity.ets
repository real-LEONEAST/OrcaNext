import { AgentActivityRow, AgentTarget, chatPaneKey, sessionIdForPane } from '../rpc/AgentActivity';
import { botFolderWorktreeTarget } from '../rpc/BotRpc';
import type { BotConversation, DesktopBot, SessionTab, WorktreeList } from '../rpc/RuntimeRpc';
import type { ChatVisibleTailInfo } from '../ui/ChatPane';

export interface ReadChange {
  hostId: string;
  epoch: number;
  worktreeId: string;
  botId?: string;
  worktrees?: Promise<WorktreeList>;
}

export function affectsBot(change: ReadChange, hostId: string, bot: DesktopBot): boolean {
  return change.hostId === hostId && (change.botId ? change.botId === bot.id :
    !!bot.folderWorkspaceId && botFolderWorktreeTarget(bot.folderWorkspaceId) === 'id:' + change.worktreeId);
}

// Per Index instance. Notify retained navigation pages too, even while their detail is on top.
export class ReadChanges {
  private readonly listeners = new Set<(change: ReadChange) => void>();

  observe(listener: (change: ReadChange) => void): () => void {
    this.listeners.add(listener);
    return () => { this.listeners.delete(listener); };
  }

  publish(change: ReadChange): void {
    this.listeners.forEach(listener => listener(change));
  }
}

// Resolve the stable id only from this connection's own directory. Never walk siblings to clear a dot.
export function verifiedBotChat(bot: DesktopBot, opened: BotConversation, rows: BotConversation[]): BotConversation | undefined {
  const live = opened.liveSessionId;
  const folder = botFolderWorktreeTarget(bot.folderWorkspaceId);
  if (typeof live !== 'string' || !live.trim() || !folder || opened.closed || !bot.id?.trim() ||
    (opened.worktreeId && botFolderWorktreeTarget(opened.worktreeId) !== folder)) {
    return undefined;
  }
  const matches = rows.filter(row => row.liveSessionId === live || row.id === opened.id);
  const row = matches[0];
  if (matches.length !== 1 || row.closed || row.liveSessionId !== live || typeof row.id !== 'string' || !row.id.trim() ||
    (row.id !== opened.id && opened.id !== live) || (row.worktreeId && botFolderWorktreeTarget(row.worktreeId) !== folder)) {
    return undefined;
  }
  return row;
}

export type VisibleTail = ChatVisibleTailInfo;

export interface ViewedTarget extends AgentTarget {
  through: number;
}

// Owned by a single pairing (feed) or keyed by connection epoch (viewer).
// Absence means unknown. Only an explicit confirmation can move a watermark.
export class ReadWatermarks {
  private readonly values = new Map<string, number>();

  through(target: AgentTarget, epoch: number = 0): number | undefined {
    return this.values.get(JSON.stringify([epoch, target.hostId, target.worktreeId, target.paneKey]));
  }

  confirm(target: AgentTarget, through: number, epoch: number = 0): boolean {
    if (!target.hostId || !target.worktreeId || !target.paneKey || target.previewPairing ||
      !Number.isFinite(through) || through <= (this.through(target, epoch) ?? 0)) return false;
    const key = JSON.stringify([epoch, target.hostId, target.worktreeId, target.paneKey]);
    this.values.delete(key);
    this.values.set(key, through);
    if (this.values.size > 512) this.values.delete(Array.from(this.values.keys())[0]);
    return true;
  }
}

const MAX_CONFIRM_RETRIES = 3;

export class ViewedPane {
  readonly hostId: string;
  readonly epoch: number;
  readonly worktreeId: string;
  readonly sessionId: string;
  readonly paneKey: string;
  readonly terminal: boolean;
  tab?: SessionTab;
  bot?: DesktopBot;
  chat?: BotConversation;
  visible = false;
  covered = false;
  atTail = false;
  version = 0;
  verifiedCompletedAt?: number;
  // A later ps/tree response must not raise the cutoff of a frame already displayed.
  cutoff?: ViewedTarget;
  firstFrame = true;
  cleanVersion = 0;
  attempted = 0;
  confirmedThrough = 0;
  readPane = '';
  onReadConfirmed?: (through: number) => void;
  readFailedInExposure = false;
  readFailures = new Map<string, number>();
  seen = false;
  seenFailedInExposure = false;
  seenFailures = 0;
  checkedVersion = 0;
  refreshBot?: () => void;

  constructor(hostId: string, epoch: number, worktreeId: string, sessionId: string, terminalKey: string = '') {
    this.hostId = hostId;
    this.epoch = epoch;
    this.worktreeId = worktreeId;
    this.sessionId = sessionId;
    this.terminal = !!terminalKey;
    this.paneKey = terminalKey || chatPaneKey(sessionId);
  }

  tail(info: VisibleTail): void {
    if ((info.hostId !== undefined && info.hostId !== this.hostId) ||
      info.sessionId !== this.sessionId || info.connectionEpoch !== this.epoch ||
      !Number.isSafeInteger(info.contentVersion) || info.contentVersion < this.version) {
      return;
    }
    if (this.version !== info.contentVersion) {
      this.version = info.contentVersion;
      this.cutoff = undefined;
    }
    this.atTail = info.atTail && info.contentVersion > 0;
    const completedAt = info.verifiedCompletedAt;
    this.verifiedCompletedAt = this.atTail && typeof completedAt === 'number' &&
      Number.isSafeInteger(completedAt) && completedAt > 0 ? completedAt : undefined;
  }
}

function positive(value?: number): number {
  return typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : 0;
}

function readPaneKey(view: ViewedPane): string {
  const done = view.chat?.turnDone;
  // turnDone can refer to the original session after a live replacement. Require the verified pair.
  const original = typeof done?.paneKey === 'string' && view.chat && sessionIdForPane(done.paneKey) === view.chat.id;
  return original && done ? done.paneKey : view.paneKey;
}

function paneEvidence(view: ViewedPane, rows: AgentActivityRow[], exposed: boolean,
  target?: ViewedTarget): ViewedTarget | undefined {
  const hostId = view.hostId;
  const worktreeId = view.worktreeId;
  const done = view.chat?.turnDone;
  const paneKey = view.readPane;
  const activity = rows.find(row => !row.previewPairing && row.hostId === hostId &&
    row.worktreeId === worktreeId && row.paneKey === paneKey);
  const times: number[] = [];
  if (target && !target.previewPairing && target.hostId === hostId && target.worktreeId === worktreeId &&
    target.paneKey === paneKey) {
    times.push(positive(target.through));
  }
  if (view.tab?.unread === true) {
    times.push(positive(view.tab.unreadAt));
  }
  if (view.chat?.activityUnread === true && done?.paneKey === paneKey) {
    times.push(positive(done.at));
  }
  if (activity?.paneUnread === true) {
    times.push(positive(activity.time));
  }
  // Never cache a directory-dependent fallback under an overlay. Recheck the current chat when exposed.
  const chat = view.chat;
  const completedAt = view.verifiedCompletedAt;
  if (exposed && !view.cutoff && !times.some(time => time > 0) && completedAt !== undefined &&
    view.bot && !view.terminal && chat?.origin === 'automation' && chat.activityUnread === true &&
    !chat.closed && !chat.working && chat.id === view.sessionId && chat.lastActiveAt === completedAt &&
    (!done || done.paneKey === paneKey) && (!target || (target.hostId === hostId &&
      target.worktreeId === worktreeId && target.paneKey === paneKey)) && paneKey === chatPaneKey(view.sessionId)) {
    times.push(completedAt);
  }
  const newer = times.filter(time => time > view.attempted);
  return newer.length ? { hostId, worktreeId, paneKey, through: Math.min(...newer) } : undefined;
}

export interface ViewActions {
  read: (target: ViewedTarget) => Promise<boolean>;
  seen: (sessionIds: string[]) => Promise<boolean>;
  check?: () => void;
  failed: () => void;
}

export class ViewedActivity {
  private active?: ViewedPane;
  private readonly confirmed = new ReadWatermarks();
  private readonly pending = new Map<string, Promise<boolean>>();
  private checkTimer = -1;

  leave(): void {
    if (this.active) {
      this.active.readFailedInExposure = false;
      this.active.seenFailedInExposure = false;
    }
    this.active = undefined;
    clearTimeout(this.checkTimer);
    this.checkTimer = -1;
  }

  sync(view: ViewedPane, epoch: number, interactive: boolean, rows: AgentActivityRow[],
    target: ViewedTarget | undefined, actions: ViewActions): void {
    if (!epoch || epoch !== view.epoch || !view.hostId || !view.worktreeId || !view.sessionId || !view.atTail ||
      (view.bot && (!view.chat || view.chat.closed || view.chat.liveSessionId !== view.sessionId ||
        botFolderWorktreeTarget(view.bot.folderWorkspaceId) !== 'id:' + view.worktreeId)) ||
      (!view.bot && (!view.tab || (view.terminal ? view.tab.terminal !== view.sessionId ||
        view.tab.parentTabId + ':' + view.tab.leafId !== view.paneKey : view.tab.sessionId !== view.sessionId)))) {
      this.leave();
      return;
    }
    const exposed = view.visible && !view.covered && interactive;
    const pane = readPaneKey(view);
    if (pane !== view.readPane) {
      if (view.cutoff) view.cleanVersion = view.version;
      view.readPane = pane;
      view.cutoff = undefined;
      view.attempted = 0;
      view.confirmedThrough = 0;
    }
    if (view.version !== view.cleanVersion && (!view.cutoff || view.cutoff.through > view.attempted)) {
      const evidence = paneEvidence(view, rows, exposed, target);
      if (evidence && (!view.cutoff || evidence.through < view.cutoff.through)) {
        view.cutoff = evidence;
      }
      // An initially clean screen cannot acknowledge the next turn just because ps got there first.
      if (view.firstFrame && !view.cutoff && (view.tab?.unread === false || view.chat?.activityUnread === false)) {
        view.cleanVersion = view.version;
      }
      view.firstFrame = false;
    }
    if (!exposed) {
      this.leave();
      return;
    }
    if (this.active !== view) {
      this.leave();
      this.active = view;
    }
    const cutoff = view.cutoff;
    if (cutoff && cutoff.through > view.attempted) {
      const key = JSON.stringify([view.hostId, epoch, view.worktreeId, cutoff.paneKey, cutoff.through]);
      const priorFails = view.readFailures.get(key) ?? 0;
      if (priorFails < MAX_CONFIRM_RETRIES && (!view.readFailedInExposure || priorFails === 0)) {
        view.attempted = cutoff.through;
        const stillCurrent = (): boolean => view.readPane === cutoff.paneKey && view.attempted === cutoff.through;
        const acknowledge = (): void => {
          if ((this.confirmed.through(cutoff, epoch) ?? 0) > cutoff.through) return;
          this.confirmed.confirm(cutoff, cutoff.through, epoch);
          if (view.readPane !== cutoff.paneKey || cutoff.through <= view.confirmedThrough) return;
          view.confirmedThrough = cutoff.through;
          view.readFailures.delete(key);
          if (!stillCurrent()) return;
          view.readFailedInExposure = false;
          view.onReadConfirmed?.(view.confirmedThrough);
        };
        if ((this.confirmed.through(cutoff, epoch) ?? 0) >= cutoff.through) {
          acknowledge();
        } else {
          this.confirm(key, () => actions.read(cutoff), acknowledge, () => {
            if (!stillCurrent() || (this.confirmed.through(cutoff, epoch) ?? 0) >= cutoff.through) return;
            const count = (view.readFailures.get(key) ?? 0) + 1;
            view.readFailures.set(key, count);
            if (count < MAX_CONFIRM_RETRIES) view.attempted = view.confirmedThrough;
            if (this.active === view) {
              view.readFailedInExposure = true;
              actions.failed();
            }
          });
        }
      }
    }
    const chat = view.chat;
    if (view.bot && chat?.unseen === true && !view.seen && view.seenFailures < MAX_CONFIRM_RETRIES &&
      (!view.seenFailedInExposure || view.seenFailures === 0)) {
      view.seen = true;
      const key = JSON.stringify([view.hostId, epoch, view.bot.id, chat.id, view.sessionId]);
      const ids = chat.id === view.sessionId ? [chat.id] : [chat.id, view.sessionId];
      this.confirm(key, () => actions.seen(ids), () => {
        view.seenFailures = 0;
        view.seenFailedInExposure = false;
      }, () => {
        view.seenFailures++;
        if (this.active === view) {
          view.seenFailedInExposure = true;
          actions.failed();
        }
        if (view.seenFailures < MAX_CONFIRM_RETRIES) {
          view.seen = false;
        }
      });
    }
    // If content beats the notification, coalesce streaming batches into one read after the last frame.
    // This timer never queues a write. Losing the route, connection or tail cancels it.
    if (actions.check && !cutoff && view.version > 1 && view.version > view.checkedVersion && this.checkTimer === -1) {
      const version = view.version;
      this.checkTimer = setTimeout(() => {
        this.checkTimer = -1;
        if (this.active === view && view.version === version && view.atTail && !view.cutoff) {
          view.checkedVersion = version;
          actions.check?.();
        }
      }, 650);
    }
  }

  private async confirm(key: string, write: () => Promise<boolean>,
    onSuccess: () => void, onFailure: () => void): Promise<void> {
    let request = this.pending.get(key);
    let confirmed = false;
    try {
      if (!request) {
        request = write();
        this.pending.set(key, request);
      }
      confirmed = await request;
    } catch {
      confirmed = false;
    } finally {
      if (this.pending.get(key) === request) {
        this.pending.delete(key);
      }
    }
    if (confirmed) onSuccess();
    else onFailure();
  }
}

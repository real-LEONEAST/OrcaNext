import { sha256 } from '../crypto/vendor/noble/sha2';
import { toHex, utf8 } from '../protocol/Bytes';
import type { Worktree } from './RuntimeRpc';
import type { SidebarFacts } from './WorkspaceVisibility';

interface HostAgentVerdict {
  listed: boolean;
  status?: string;
  unread?: boolean;
  title?: string;
  sortAt?: number;
}

interface HostAgentRow {
  paneKey: string;
  state: string;
  agentType?: string;
  model?: string;
  parentPaneKey?: string;
  conversationName?: string;
  displayName?: string;
  taskTitle?: string;
  activity?: HostAgentVerdict;
  interrupted?: boolean;
  updatedAt?: number;
  stateStartedAt?: number;
  workingMode?: string;
  restoredUnconfirmed?: boolean;
  structuredHostOwned?: boolean;
}

interface HostActivityWorktree extends SidebarFacts {
  repoId: string;
  executionHostId?: string;
  lastActivityAt?: number;
  lastOutputAt?: number;
  displayName: string;
  path: string;
  branch?: string;
  agents?: HostAgentRow[];
}

export interface AgentActivityReply {
  worktrees?: HostActivityWorktree[];
  snapshotId?: string;
  unchanged?: boolean;
  truncated?: boolean;
}

export interface AgentTarget {
  previewPairing?: string;
  hostId: string;
  worktreeId: string;
  paneKey: string;
}

export interface AgentActivityRow extends AgentTarget {
  key: string;
  hostName: string;
  tree: Worktree;
  title: string;
  agentType?: string;
  model?: string;
  parentPaneKey?: string;
  status: string;
  unread: boolean;
  // A legacy workspace flag is display-only. It cannot establish which child was unread.
  paneUnread?: boolean;
  time: number;
  stateStartedAt?: number;
  statusExpiresAt?: number;
}

interface NotificationOrigin {
  sessionId: string;
}

export interface AgentNotificationEvent {
  type: string;
  subscriptionId?: string;
  epoch?: string;
  notificationEpoch?: string;
  notificationSeq?: number;
  notificationId?: string;
  emittedAt?: number;
  source?: string;
  title?: string;
  body?: string;
  agentState?: string;
  desktopAllowed?: boolean;
  worktreeId?: string;
  paneKey?: string;
  executionHost?: string;
  workspaceExecutionHostId?: string;
  structuredOrigin?: NotificationOrigin;
}

export interface NotificationCursor {
  epoch: string;
  sequence: number;
}

export interface AgentNotice extends AgentTarget {
  key: string;
  sessionId?: string;
  notificationId?: string;
  hostName: string;
  title: string;
  body: string;
  time?: number;
}

export interface NotificationCatchup {
  notifications: AgentNotificationEvent[];
  epoch?: string;
}

interface ClearActivityParams { paneKeys: string[]; upToTimestamp?: number }
interface ClearActivityReply { applied?: boolean }
interface RpcCode { code?: string }

const CHAT_PANE_PREFIX = 'structured-agent-session-';
// Legacy worktree.ps rows carry evidence timestamps instead of the desktop's activity verdict.
const LEGACY_STATUS_MAX_AGE = 30 * 60 * 1000;

export function chatPaneKey(sessionId: string): string {
  const hex = toHex(sha256(utf8(sessionId)).slice(0, 16));
  const leaf = hex.slice(0, 8) + '-' + hex.slice(8, 12) + '-4' + hex.slice(13, 16) +
    '-a' + hex.slice(17, 20) + '-' + hex.slice(20);
  return CHAT_PANE_PREFIX + sessionId + ':' + leaf;
}

export function sessionIdForPane(paneKey: string): string {
  const sessionId = paneKey.startsWith(CHAT_PANE_PREFIX) ?
    paneKey.slice(CHAT_PANE_PREFIX.length, paneKey.lastIndexOf(':')) : '';
  return sessionId && chatPaneKey(sessionId) === paneKey ? sessionId : '';
}

export function activityKey(target: AgentTarget): string {
  return JSON.stringify([target.hostId, target.worktreeId, target.paneKey]);
}

export function notificationKey(hostId: string, epoch: string, sequence: number): string {
  return JSON.stringify([hostId, epoch, sequence]);
}

export function agentNeedsYou(status: string): boolean {
  return status === 'blocked' || status === 'waiting' || status === 'permission';
}

export function agentRunning(status: string): boolean {
  return status === 'working' || status === 'monitoring';
}

export function agentWorking(status: string): boolean {
  return status === 'working';
}

export function agentMonitoring(status: string): boolean {
  return status === 'monitoring';
}

export function copyAgentRow(row: AgentActivityRow, status: string, unread: boolean): AgentActivityRow {
  return {
    key: row.key, previewPairing: row.previewPairing, hostId: row.hostId, hostName: row.hostName, worktreeId: row.worktreeId, paneKey: row.paneKey,
    tree: row.tree, title: row.title, agentType: row.agentType, model: row.model, parentPaneKey: row.parentPaneKey,
    time: row.time, stateStartedAt: row.stateStartedAt, statusExpiresAt: row.statusExpiresAt, status, unread,
    paneUnread: unread && row.paneUnread === true
  };
}

export function currentAgentRows(rows: AgentActivityRow[], now: number, readFailed: boolean): AgentActivityRow[] {
  return rows.map(row => {
    if ((agentNeedsYou(row.status) || agentRunning(row.status)) &&
      (readFailed || (row.statusExpiresAt !== undefined && row.statusExpiresAt < now))) {
      return copyAgentRow(row, 'unverifiable', row.unread);
    }
    return row;
  });
}

export function activeConversationRows(rows: AgentActivityRow[]): AgentActivityRow[] {
  return rows.filter(row => agentNeedsYou(row.status) || agentRunning(row.status))
    .sort((left, right) => Number(agentNeedsYou(right.status)) - Number(agentNeedsYou(left.status)) ||
      right.time - left.time || left.key.localeCompare(right.key))
    .slice(0, 3);
}

export function agentActivityRows(hostId: string, hostName: string, reply: AgentActivityReply,
  includeIdle: boolean = false): AgentActivityRow[] {
  const rows: AgentActivityRow[] = [];
  for (const workspace of reply.worktrees ?? []) {
    // Each paired connection owns its own local inventory. A mirrored row would target another execution host.
    if (!workspace.worktreeId || workspace.isArchived || workspace.removing ||
      (workspace.hostId && workspace.hostId !== 'local')) {
      continue;
    }
    const tree: Worktree = {
      id: workspace.worktreeId, repoId: workspace.repoId, displayName: workspace.displayName,
      path: workspace.path, branch: workspace.branch, isMainWorktree: workspace.isMainWorktree, isUnread: workspace.unread
    };
    if (workspace.executionHostId) tree.executionHostId = workspace.executionHostId;
    if (workspace.lastActivityAt) tree.lastActivityAt = workspace.lastActivityAt;
    if (workspace.lastOutputAt) tree.lastOutputAt = workspace.lastOutputAt;
    for (const agent of workspace.agents ?? []) {
      const verdict = typeof agent.activity?.status === 'string' ? agent.activity.status.trim() : '';
      const state = verdict || agent.state;
      if (!agent.paneKey || agent.activity?.listed === false || (!includeIdle && (agent.interrupted ||
        !(agentNeedsYou(state) || agentRunning(state) || state === 'done')))) {
        continue;
      }
      let status = state;
      if (agent.interrupted) {
        status = 'interrupted';
      } else if (agent.restoredUnconfirmed && (agentNeedsYou(state) || agentRunning(state))) {
        status = 'unverifiable';
      } else if (!verdict && state === 'working' && agent.workingMode === 'monitoring') {
        status = 'monitoring';
      }
      const observedAt = agent.updatedAt ?? agent.stateStartedAt ?? 0;
      const target: AgentTarget = { hostId, worktreeId: tree.id, paneKey: agent.paneKey };
      rows.push({
        hostId, hostName, tree, worktreeId: tree.id, paneKey: agent.paneKey, key: activityKey(target),
        title: agent.activity?.title || agent.conversationName || agent.taskTitle || agent.displayName ||
          agent.agentType || 'Agent',
        agentType: agent.agentType, model: agent.model, parentPaneKey: agent.parentPaneKey,
        status,
        unread: agent.activity?.unread ?? (state !== 'working' && (workspace.unread ?? false)),
        paneUnread: agent.activity?.unread === true,
        time: agent.activity?.sortAt ?? agent.stateStartedAt ?? agent.updatedAt ?? 0,
        stateStartedAt: typeof agent.stateStartedAt === 'number' && Number.isFinite(agent.stateStartedAt) &&
          agent.stateStartedAt > 0 ? agent.stateStartedAt : undefined,
        statusExpiresAt: !verdict && !agent.structuredHostOwned && observedAt > 0 ?
          observedAt + LEGACY_STATUS_MAX_AGE : undefined
      });
    }
  }
  return rows.sort((left, right) => right.time - left.time);
}

export function agentNotice(hostId: string, hostName: string, event: AgentNotificationEvent): AgentNotice | undefined {
  const worktreeId = event.worktreeId;
  const paneKey = event.paneKey ?? (event.structuredOrigin?.sessionId ?
    chatPaneKey(event.structuredOrigin.sessionId) : '');
  if (event.type !== 'notification' || event.source !== 'agent-task-complete' || event.desktopAllowed === false ||
    event.executionHost || (event.workspaceExecutionHostId && event.workspaceExecutionHostId !== 'local') ||
    !worktreeId || !paneKey || !event.title || !event.notificationEpoch || !Number.isSafeInteger(event.notificationSeq)) {
    return undefined;
  }
  return {
    key: notificationKey(hostId, event.notificationEpoch, event.notificationSeq!), hostId, hostName, worktreeId, paneKey,
    sessionId: event.structuredOrigin?.sessionId || sessionIdForPane(paneKey),
    notificationId: event.notificationId, time: event.emittedAt, title: event.title, body: event.body ?? ''
  };
}

/** Invoke agentActivity.clear when available. Older hosts are represented as false. */
export async function clearAgentActivity(call: (method: string, params?: Object) => Promise<Object | undefined>,
  paneKeys: string[] = [], upToTimestamp?: number): Promise<boolean> {
  try {
    const params: ClearActivityParams = { paneKeys };
    if (typeof upToTimestamp === 'number' && Number.isFinite(upToTimestamp) && upToTimestamp > 0) {
      params.upToTimestamp = upToTimestamp;
    }
    const result = await call('agentActivity.clear', params);
    return (result as ClearActivityReply | undefined)?.applied !== false;
  } catch (error) {
    const code = (error as RpcCode | undefined)?.code;
    if (code === 'method_not_found' || code === 'METHOD_NOT_FOUND' || code === 'method_not_supported' ||
      code === 'unknown_method' || code === 'capability_missing' || code === 'unsupported' ||
      code === 'permission_denied') return false;
    throw error as Error;
  }
}

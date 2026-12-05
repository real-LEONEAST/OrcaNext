import { sha256 } from '../crypto/vendor/noble/sha2';
import { toHex, utf8 } from '../protocol/Bytes';
import type { Worktree } from './RuntimeRpc';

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
  parentPaneKey?: string;
  conversationName?: string;
  displayName?: string;
  taskTitle?: string;
  activity?: HostAgentVerdict;
  interrupted?: boolean;
  updatedAt?: number;
  stateStartedAt?: number;
}

interface HostActivityWorktree {
  worktreeId: string;
  repoId: string;
  hostId?: string;
  displayName: string;
  path: string;
  branch?: string;
  isMainWorktree?: boolean;
  isArchived?: boolean;
  removing?: boolean;
  unread?: boolean;
  agents?: HostAgentRow[];
}

export interface AgentActivityReply {
  worktrees?: HostActivityWorktree[];
  snapshotId?: string;
  unchanged?: boolean;
  truncated?: boolean;
}

export interface AgentTarget {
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
  parentPaneKey?: string;
  status: string;
  unread: boolean;
  time: number;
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

const CHAT_PANE_PREFIX = 'structured-agent-session-';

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
    for (const agent of workspace.agents ?? []) {
      const state = agent.activity?.status ?? agent.state;
      if (!agent.paneKey || (!includeIdle && (agent.activity?.listed === false || agent.interrupted ||
        !['blocked', 'waiting', 'permission', 'working', 'monitoring', 'done'].includes(state)))) {
        continue;
      }
      const target: AgentTarget = { hostId, worktreeId: tree.id, paneKey: agent.paneKey };
      rows.push({
        hostId, hostName, tree, worktreeId: tree.id, paneKey: agent.paneKey, key: activityKey(target),
        title: agent.activity?.title || agent.conversationName || agent.taskTitle || agent.displayName ||
          agent.agentType || 'Agent',
        agentType: agent.agentType, parentPaneKey: agent.parentPaneKey,
        status: agent.interrupted ? 'interrupted' : state === 'monitoring' ? 'working' : state,
        unread: agent.activity?.unread ?? (state !== 'working' && (workspace.unread ?? false)),
        time: agent.activity?.sortAt ?? agent.stateStartedAt ?? agent.updatedAt ?? 0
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
    key: JSON.stringify([hostId, event.notificationEpoch, event.notificationSeq]), hostId, hostName, worktreeId, paneKey,
    notificationId: event.notificationId, time: event.emittedAt, title: event.title, body: event.body ?? ''
  };
}

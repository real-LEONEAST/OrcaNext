import { pairingScope, snapshotKind, snapshots } from '../../storage/EncryptedSnapshotCache';
import type { CachedChatTail } from '../../storage/ChatTailCache';
import type { OrcaClientService } from '../../app/OrcaClientService';
import { readBotConversations } from '../../app/BotConversations';
import { agentActivityRows, sessionIdForPane } from '../../rpc/AgentActivity';
import { RpcError } from '../../rpc/RpcConnection';
import type { GroupPage } from '../../rpc/BotGroupsRpc';
import { BOTS_MOBILE, botFolderWorktreeTarget } from '../../rpc/BotRpc';
import type { BotConversation, DesktopBot, SessionTab, SessionTabs, SessionTabsEvent, Worktree } from '../../rpc/RuntimeRpc';
import { ConnectionState } from '../../session/HostSession';
import type { HostProfile } from '../../storage/HostStores';
import type { PrimarySection } from './DetailState';
import { isPublishedTabSnapshot } from './SessionManagement';
import { isReorderableTabId, ReorderableTabId } from './TabOrder';

const RESTORE_TTL_MS = 24 * 60 * 60 * 1000;
const MAX_ATTEMPTS = 2;

export type LaunchTab = 'feed' | ReorderableTabId;
export type LaunchKind = 'tab' | 'session' | 'bot' | 'bot-chat' | 'group';

export interface LaunchRoute {
  tab: LaunchTab;
  kind: LaunchKind;
  hostId?: string;
  sessionId?: string;
  botId?: string;
  chatId?: string;
  groupId?: string;
}

export interface LaunchPlace extends LaunchRoute {
  leftAt: number;
  attempts: number;
}

// Only the in-memory result may hold workspace, group history and live session data.
export interface VerifiedLaunch {
  current: () => boolean;
  tree?: Worktree;
  tabs?: SessionTabs;
  bot?: DesktopBot;
  chat?: BotConversation;
  group?: GroupPage;
}

export function launchTab(section: PrimarySection, paths: string[]): LaunchTab {
  for (let i = paths.length - 1; i >= 0; i--) {
    const name = paths[i];
    if (name === 'agent-activity') {
      return 'activity';
    }
    if (name === 'tasks' || name === 'artifacts') {
      return name;
    }
  }
  return isReorderableTabId(section) ? section as ReorderableTabId : 'feed';
}

function scopedTab(tab: LaunchTab): boolean {
  return tab === 'bot' || tab === 'usage' || tab === 'automation' || tab === 'tasks' || tab === 'artifacts';
}

export function launchRoot(tab: LaunchTab, hostId: string): LaunchRoute {
  if (!scopedTab(tab)) {
    return { tab, kind: 'tab' };
  }
  return hostId ? { tab, kind: 'tab', hostId } : { tab: 'feed', kind: 'tab' };
}

function validId(id?: string): boolean {
  return typeof id === 'string' && /^[A-Za-z0-9_-][A-Za-z0-9_.-]{0,127}$/.test(id) && !id.includes('..');
}

// Project explicitly in both directions. Never serialize a route object from NavPathStack.
export function launchRecord(route: LaunchRoute, leftAt: number, attempts: number): LaunchPlace | undefined {
  if (!route || (route.tab !== 'feed' && !isReorderableTabId(route.tab)) ||
    !Number.isSafeInteger(leftAt) || leftAt < 0 || !Number.isInteger(attempts) || attempts < 0 || attempts > MAX_ATTEMPTS) {
    return undefined;
  }
  const record: LaunchPlace = { tab: route.tab, kind: route.kind, leftAt, attempts };
  if (route.kind !== 'tab' || scopedTab(route.tab)) {
    if (!validId(route.hostId)) {
      return undefined;
    }
    record.hostId = route.hostId;
  }
  switch (route.kind) {
    case 'tab':
      break;
    case 'session':
      if (!validId(route.sessionId)) {
        return undefined;
      }
      record.sessionId = route.sessionId;
      break;
    case 'bot':
    case 'bot-chat':
      if (!validId(route.botId)) {
        return undefined;
      }
      record.botId = route.botId;
      if (route.kind === 'bot-chat') {
        if (!validId(route.chatId)) {
          return undefined;
        }
        record.chatId = route.chatId;
      }
      break;
    case 'group':
      if (!validId(route.groupId)) {
        return undefined;
      }
      record.groupId = route.groupId;
      break;
    default:
      return undefined;
  }
  const keys = Object.keys(record);
  return Object.keys(route).every(key => keys.includes(key)) ? record : undefined;
}

export function decodeLaunchPlace(raw: string): LaunchPlace | undefined {
  if (!raw || raw.length > 1024) {
    return undefined;
  }
  try {
    const saved = JSON.parse(raw) as LaunchPlace;
    return launchRecord(saved, saved.leftAt, saved.attempts);
  } catch {
    return undefined;
  }
}

export function canRestore(place: LaunchPlace, now: number): boolean {
  return Number.isSafeInteger(now) && place.attempts < MAX_ATTEMPTS && now >= place.leftAt &&
    now - place.leftAt <= RESTORE_TTL_MS;
}

export function sameLaunchRoute(a: LaunchRoute, b: LaunchRoute): boolean {
  return a.tab === b.tab && a.kind === b.kind && a.hostId === b.hostId && a.sessionId === b.sessionId &&
    a.botId === b.botId && a.chatId === b.chatId && a.groupId === b.groupId;
}

export function publishedSession(snapshot: SessionTabs | SessionTabsEvent, worktreeId: string,
  sessionId: string): SessionTab | undefined {
  if (!snapshot?.publicationEpoch || !isPublishedTabSnapshot(snapshot) || snapshot.agentSessionsUnverifiable ||
    (snapshot.worktree !== worktreeId && snapshot.worktree !== 'id:' + worktreeId)) {
    return undefined;
  }
  const matches = snapshot.tabs!.filter(tab => tab.sessionId === sessionId);
  const tab = matches[0];
  return matches.length === 1 && tab.id && !tab.closed && tab.type === 'agent-session' &&
    (!tab.worktreeId || tab.worktreeId === worktreeId || tab.worktreeId === 'id:' + worktreeId) &&
    snapshot.tabs!.filter(row => row.id === tab.id).length === 1 ? tab : undefined;
}

function hostIdentity(host: HostProfile): string {
  return JSON.stringify([host.hostId, host.publicKeyB64, host.pairedDeviceId, host.hostDescriptor?.installationId]);
}

// Carries no RPC, published tab, action target or read receipt capability.
export interface LocalLaunch {
  current: () => boolean;
  preview?: CachedChatTail;
}

export async function localLaunch(place: LaunchPlace, client: OrcaClientService,
  allowed: () => boolean): Promise<LocalLaunch | undefined> {
  const id = place.hostId;
  if (!id) return allowed() && place.kind === 'tab' ? { current: allowed } : undefined;
  const identity = pairingScope(client.getHostSnapshot(id)?.profile);
  const current = (): boolean => {
    if (!allowed() || !identity) return false;
    const listed = client.listHosts().filter(profile => profile.hostId === id);
    const host = client.getHostSnapshot(id);
    return listed.length === 1 && pairingScope(listed[0]) === identity && pairingScope(host?.profile) === identity &&
      host?.fault?.action !== 'pair' && host?.state !== ConnectionState.Failed;
  };
  if (!current()) return undefined;
  const preview = await localLaunchPreview(place, client, current);
  return current() ? { current, preview } : undefined;
}

// Read-only data, deliberately incompatible with VerifiedLaunch. No RPC or navigation.
// The caller supplies foreground/unlock/navigation guards for the lifetime of the preview.
export async function localLaunchPreview(place: LaunchPlace, client: OrcaClientService,
  allowed: () => boolean): Promise<CachedChatTail | undefined> {
  const id = place.hostId;
  if (!allowed() || !id || !canRestore(place, Date.now())) return undefined;
  const profiles = client.listHosts().filter(profile => profile.hostId === id);
  const identity = profiles.length === 1 ? pairingScope(profiles[0]) : '';
  const current = (): boolean => {
    const host = client.getHostSnapshot(id);
    return allowed() && !!identity && host?.fault?.action !== 'pair' && host?.state !== ConnectionState.Failed &&
      pairingScope(host?.profile) === identity;
  };
  if (!current()) return undefined;
  if (place.kind === 'session' && place.sessionId) {
    await client.chatTails.hydrate(id, identity, place.sessionId);
    if (!current()) return undefined;
    const page = client.chatTails.localPreview(id, identity, place.sessionId);
    return page?.location ? page : undefined;
  }
  if (place.kind !== 'bot-chat' || !place.botId || !place.chatId) return undefined;
  const directory = await snapshots.read(id, snapshotKind('chats', identity, place.botId));
  if (!current()) return undefined;
  const matches = directory?.payload.chats?.filter(chat => chat.id === place.chatId);
  if (matches?.length === 1) {
    const chat = matches[0];
    if (chat.closed || !validId(chat.liveSessionId || chat.id)) return undefined;
    const session = chat.liveSessionId || chat.id;
    await client.chatTails.hydrate(id, identity, session);
    if (!current()) return undefined;
    const page = client.chatTails.localPreview(id, identity, session, '', '', chat.home ? place.botId : '');
    if (page || !chat.home || snapshots.homeTarget(id, identity, place.botId) !== undefined) return page;
    const home = await snapshots.read(id, snapshotKind('home', identity, place.botId));
    return current() && home?.payload.home === session ?
      client.chatTails.localPreview(id, identity, session, '', '', place.botId) : undefined;
  }
  if (directory) return undefined;
  const mapping = await snapshots.read(id, snapshotKind('home', identity, place.botId));
  if (current() && mapping?.payload.home === place.chatId) await client.chatTails.hydrate(id, identity, place.chatId);
  return current() && mapping?.payload.home === place.chatId ?
    client.chatTails.localPreview(id, identity, place.chatId, '', '', place.botId) : undefined;
}

// Network verification is event-driven. Caller retries on a new connection or explicit refresh.
// An incomplete publication, timeout or obsolete reply cannot invalidate a local preview.
export function launchDenied(error: Error): boolean {
  return error instanceof RpcError && ['not_found', 'agent_session_not_found', 'session_not_found',
    'worktree_not_found', 'permission_denied', 'forbidden', 'not_authenticated'].includes(error.code);
}

export async function verifyLaunch(place: LaunchPlace, client: OrcaClientService,
  active: () => boolean, invalid: () => void = () => {}): Promise<VerifiedLaunch | undefined> {
  const id = place.hostId;
  if (!id) {
    return active() && place.kind === 'tab' ? { current: active } : undefined;
  }
  const hosts = client.listHosts().filter(host => host.hostId === id);
  if (hosts.length !== 1 || !hosts[0].publicKeyB64) {
    return undefined;
  }
  const identity = hostIdentity(hosts[0]);
  const matches = (): boolean => {
    if (!active()) {
      return false;
    }
    const listed = client.listHosts().filter(host => host.hostId === id);
    const snapshot = client.getHostSnapshot(id);
    return listed.length === 1 && hostIdentity(listed[0]) === identity && !!snapshot &&
      hostIdentity(snapshot.profile) === identity;
  };
  const host = client.getHostSnapshot(id);
  if (!matches() || host?.state !== ConnectionState.Connected || !(host.connectionEpoch > 0)) {
    return undefined;
  }
  const epoch = host.connectionEpoch;
  const rpc = client.rpcFor(id);
  const current = (): boolean => {
    if (!matches()) {
      return false;
    }
    const latest = client.getHostSnapshot(id);
    return latest?.state === ConnectionState.Connected && latest.connectionEpoch === epoch && client.rpcFor(id) === rpc;
  };
  const reject = (): undefined => {
    if (current()) invalid();
    return undefined;
  };
  const status = await rpc.status();
  if (!current() || !status?.runtimeId ||
    (host.profile.hostDescriptor && status.hostDescriptor &&
      host.profile.hostDescriptor.installationId !== status.hostDescriptor.installationId) ||
    (host.profile.pairedDeviceId && status.pairedDeviceId && host.profile.pairedDeviceId !== status.pairedDeviceId)) {
    return reject();
  }
  if (place.kind === 'tab') {
    return { current };
  }
  if (place.kind === 'session') {
    const activity = await rpc.readAgentActivity(null);
    if (!current() || activity.truncated || activity.unchanged || !Array.isArray(activity.worktrees)) {
      return undefined;
    }
    const rows = agentActivityRows(id, '', activity, true).filter(row =>
      sessionIdForPane(row.paneKey) === place.sessionId);
    if (rows.length !== 1 || rows[0].status === 'unverifiable') {
      return rows.length === 1 ? undefined : reject();
    }
    const worktreeId = rows[0].worktreeId;
    const tree = await rpc.readWorktree(worktreeId);
    if (!current() || tree?.id !== worktreeId || tree.isArchived) {
      return reject();
    }
    const tabs = await rpc.listTabs('id:' + worktreeId);
    if (!current() || !isPublishedTabSnapshot(tabs) || tabs.agentSessionsUnverifiable) return undefined;
    return publishedSession(tabs, worktreeId, place.sessionId!) ? { current, tree, tabs } : reject();
  }
  if (place.kind === 'group') {
    const groups = await rpc.groups.list();
    if (!current() || groups.filter(group => group.id === place.groupId).length !== 1) {
      return undefined;
    }
    const group = await rpc.groups.read(place.groupId!);
    return current() && group?.group?.id === place.groupId ? { current, group } : undefined;
  }
  const listing = await rpc.listBots();
  if (!current() || listing.botsEnabled !== true) {
    return reject();
  }
  const bots = listing.bots.filter(bot => bot.id === place.botId);
  if (bots.length !== 1) {
    return reject();
  }
  const bot = bots[0];
  if (place.kind === 'bot') {
    return { current, bot };
  }
  const chats = await readBotConversations(rpc, bot, status.capabilities?.includes(BOTS_MOBILE) === true);
  if (!current()) {
    return undefined;
  }
  const found = chats.filter(chat => chat.id === place.chatId);
  const chat = found[0];
  if (found.length !== 1 || chat.closed || !validId(chat.liveSessionId ?? chat.id) ||
    (chat.worktreeId && bot.folderWorkspaceId &&
      botFolderWorktreeTarget(chat.worktreeId) !== botFolderWorktreeTarget(bot.folderWorkspaceId))) {
    return reject();
  }
  return { current, bot, chat };
}

import { agentTitle } from '../../rpc/AgentControl';
import type { HistoryChat, HistoryMessage, HistorySession } from '../../rpc/AgentHistory';
import type { Worktree } from '../../rpc/RuntimeRpc';

export interface AgentHistoryRow {
  id: string;
  agent: string;
  title: string;
  preview: string;
  updatedAt: number;
  searchText: string;
  chat?: HistoryChat;
}

function historyPathKey(value: string): string {
  const windows = /^[A-Za-z]:[\\/]/.test(value) || /^(?:\\\\|\/\/)[^\\/]+[\\/][^\\/]+/.test(value);
  if (!windows && !value.startsWith('/')) {
    return '';
  }
  const path = (windows ? value.replace(/\\/g, '/') : value).normalize('NFC');
  const unc = windows && path.startsWith('//');
  const slashes = path.replace(/\/{2,}/g, '/').replace(/\/$/, '');
  if (slashes.split('/').some(part => part === '..' || part === '.')) {
    return '';
  }
  const wsl = unc ? slashes.match(/^\/(?:wsl\$|wsl\.localhost)\/([^/]+)(\/.*)?$/i) : null;
  if (wsl) {
    return '//wsl/' + wsl[1].toLowerCase() + (wsl[2] ?? '');
  }
  return (unc ? '/' : '') + (windows ? slashes.toLowerCase() : slashes || '/');
}

export function historyWorkspacePath(tree?: Worktree): string {
  if (!tree || typeof tree.path !== 'string' || tree.id.startsWith('folder:') ||
    tree.id === 'global-floating-terminal') {
    return '';
  }
  return historyPathKey(tree.path) ? tree.path : '';
}

function historyPathMatches(cwd: string, scope: string, filePath?: string): boolean {
  const path = historyPathKey(cwd);
  if (!path) {
    return false;
  }
  if (path === scope || (scope === '/' ? path.startsWith('/') && !path.startsWith('//') :
    path.startsWith(scope + '/'))) {
    return true;
  }
  // WSL transcript paths attest which distro a Linux cwd belongs to.
  const distro = scope.match(/^\/\/wsl\/[^/]+/)?.[0];
  if (!distro || !path.startsWith('/') || path.startsWith('//') || typeof filePath !== 'string' ||
    !historyPathKey(filePath).startsWith(distro + '/')) {
    return false;
  }
  const wslPath = distro + path;
  return wslPath === scope || wslPath.startsWith(scope + '/');
}

export function agentHistoryRows(sessions: HistorySession[], path: string, workspaceId: string): AgentHistoryRow[] {
  const scope = historyPathKey(path);
  if (!scope) {
    return [];
  }
  const rows = new Map<string, AgentHistoryRow>();
  for (const session of sessions) {
    if (!session || typeof session.id !== 'string' || !session.id || typeof session.agent !== 'string' ||
      typeof session.title !== 'string' || !Array.isArray(session.previewMessages)) {
      continue;
    }
    // scopeOnly can be ignored by old hosts. Check path boundaries against host-provided cwd aliases too.
    const locations = [session.cwd].concat(Array.isArray(session.cwdAliases) ? session.cwdAliases : []);
    if (!locations.some(cwd => typeof cwd === 'string' && historyPathMatches(cwd, scope, session.filePath))) {
      continue;
    }
    const messages = session.previewMessages.filter(message => typeof message?.text === 'string' && !!message.text.trim());
    const turns = messages.filter(message => message.role === 'user' || message.role === 'assistant');
    const preview = turns.length ? turns : messages;
    if (!(session.messageCount && session.messageCount > 0) && !turns.length &&
      !(session.queuedMessageCount && session.queuedMessageCount > 0) &&
      !(session.subagentTranscriptCount && session.subagentTranscriptCount > 0)) {
      continue;
    }
    const title = session.title.trim() || '未命名会话';
    const agent = agentTitle(session.agent);
    const updatedAt = Date.parse(session.updatedAt ?? session.modifiedAt ?? '');
    const chat = session.structuredSession;
    const row: AgentHistoryRow = {
      id: session.id, title, agent,
      preview: preview[preview.length - 1]?.text.trim() ?? '',
      updatedAt: Number.isFinite(updatedAt) ? updatedAt : 0,
      searchText: [title, agent].concat(preview.map((message: HistoryMessage) => message.text)).join('\n').toLowerCase(),
      chat: chat?.workspaceId === workspaceId && typeof chat.sessionId === 'string' && chat.sessionId ? chat : undefined
    };
    const previous = rows.get(row.id);
    if (!previous || row.updatedAt > previous.updatedAt) {
      rows.set(row.id, row);
    }
  }
  return Array.from(rows.values()).sort((left, right) => right.updatedAt - left.updatedAt);
}

import { t } from './Localizer';
import { RpcError } from '../../rpc/RpcConnection';
import type { SessionTab, SessionTabs, SessionTabsEvent } from '../../rpc/RuntimeRpc';

export const PHONE_SESSION_RENAME = 'agent-session.rename.phone.v1';
export const TERMINAL_CLOSE_TARGET = 'session-tabs.continue-terminal-in-chat.v1';
export const SESSION_NAME_LIMIT = 200;
export const TERMINAL_NAME_LIMIT = 160;
export type TabAction = 'rename' | 'close';

export function normalizeTabName(value: string): string {
  const name = value.replace(/[\uD800-\uDFFF]/gu, '')
    .replace(/(?:[\s\p{Cc}\p{Zl}\p{Zp}]|(?![\u200C\u200D])\p{Cf})+/gu, ' ').trim();
  return /^[\s\u200C\u200D]*$/u.test(name) ? '' : name;
}

export function otherTerminalTabs(tabs: SessionTab[], activeHandle: string): SessionTab[] {
  const handles = new Set<string>([activeHandle]);
  return tabs.filter(tab => {
    const handle = tab.terminal;
    if (!handle || tab.status === 'pending-handle' || handles.has(handle)) {
      return false;
    }
    handles.add(handle);
    return true;
  });
}

export function publishedTab(tabs: SessionTab[], target: SessionTab): SessionTab | undefined {
  return tabs.find(tab => tab.id === target.id && tab.type === target.type && tab.sessionId === target.sessionId &&
    tab.terminal === target.terminal && tab.parentTabId === target.parentTabId && tab.leafId === target.leafId &&
    tab.incarnationId === target.incarnationId);
}

export function isPublishedTabSnapshot(snapshot: SessionTabs | SessionTabsEvent): boolean {
  const epoch = snapshot?.publicationEpoch;
  return Array.isArray(snapshot?.tabs) && epoch !== 'none' && !epoch?.startsWith('none:');
}

export function hasAuthoritativeTabRead(snapshot: SessionTabs, type: string): boolean {
  return isPublishedTabSnapshot(snapshot) && !unverifiableTabType(snapshot, type);
}

function unverifiableTabType(snapshot: SessionTabs | SessionTabsEvent, type: string): boolean {
  return (type === 'agent-session' && snapshot.agentSessionsUnverifiable === true) ||
    (type === 'browser' && snapshot.clientHostedPagesUnreconciled === true);
}

export function reconcilePublishedTabs(event: SessionTabsEvent, previous: SessionTab[]): SessionTab[] {
  const rows = event.tabs ?? [];
  if (!event.agentSessionsUnverifiable && !event.clientHostedPagesUnreconciled) {
    return rows;
  }
  const ids = new Set(rows.map(tab => tab.id));
  return rows.concat(previous.filter(tab => unverifiableTabType(event, tab.type) && !ids.has(tab.id)));
}

export function tabActionKey(action: TabAction, tab: SessionTab): string {
  return action === 'close' ? 'close' : tab.type;
}

export function tabActionObserved(tabs: SessionTab[], target: SessionTab, action: TabAction,
  name: string | null): boolean {
  if (action === 'close') {
    return !tabs.some(tab => tab.id === target.id);
  }
  const tab = publishedTab(tabs, target);
  if (!tab) {
    return false;
  }
  if (tab.type === 'terminal' && tab.customTitle !== undefined) {
    return tab.customTitle === name;
  }
  return name === null ? tab.title !== target.title : tab.title === name;
}

export function tabActionUnavailable(action: TabAction, tab: SessionTab, tabs: SessionTab[],
  capabilities?: string[]): string {
  if (tab.type === 'agent-session' && !tab.sessionId) {
    return t('pres_session_not_ready', '会话尚未就绪');
  }
  const split = tab.type === 'terminal' && (tab.parentLayout?.root?.type === 'split' ||
    (!!tab.parentTabId && tabs.some(row => row.id !== tab.id && row.parentTabId === tab.parentTabId)));
  if (action === 'rename') {
    switch (tab.type) {
      case 'agent-session':
        return capabilities === undefined ? t('pres_caps_checking', '正在确认电脑能力') :
          capabilities.includes(PHONE_SESSION_RENAME) ? '' : t('pres_update_desktop', '需更新桌面 Orca');
      case 'terminal':
        return split ? t('pres_rename_split', '请在电脑重命名分屏标签') : tab.terminal ? '' : t('pres_terminal_not_ready', '终端尚未就绪');
      default: return t('pres_rename_unsupported', '此标签不支持重命名');
    }
  }
  if (tab.isPinned) {
    return t('pres_unpin_first', '请先在电脑取消固定');
  }
  if (tab.isDirty || tab.isUntitled) {
    return t('pres_save_file_first', '请先在电脑保存文件');
  }
  if (tab.agentDriving) {
    return t('pres_agent_using_page', '智能体正在使用此网页');
  }
  switch (tab.type) {
    case 'terminal':
      // Passing the parent ID can close every pane in a split.
      if (!tab.leafId || !tab.parentTabId || tab.id === tab.parentTabId) {
        return t('pres_close_terminal_on_desktop', '请在电脑关闭此终端');
      }
      if (split && !tab.terminal) {
        return t('pres_terminal_not_ready', '终端尚未就绪');
      }
      return split && !capabilities?.includes(TERMINAL_CLOSE_TARGET) ?
        capabilities === undefined ? t('pres_caps_checking', '正在确认电脑能力') : t('pres_update_desktop', '需更新桌面 Orca') : '';
    case 'agent-session':
    case 'file':
    case 'markdown':
    case 'browser':
      return '';
    default: return t('pres_close_unsupported', '此标签不支持关闭');
  }
}

export function missingSessionMethod(error: Error): boolean {
  return error instanceof RpcError &&
    ['method_not_found', 'method_not_supported', 'unknown_method'].includes(error.code);
}

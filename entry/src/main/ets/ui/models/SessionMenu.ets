import type { SessionTab } from '../../rpc/RuntimeRpc';
import { t } from './Localizer';
import { otherTerminalTabs, publishedTab, TabAction, tabActionKey, tabActionUnavailable } from './SessionManagement';
import { closableCompletedTabs } from './OfficialParity';

export interface SessionMenuInput {
  connected: boolean;
  mode: string;
  selected?: SessionTab;
  tabs: SessionTab[];
  tabsReady: boolean;
  capabilities?: string[];
  historyReason: string;
  unavailableWrites: string[];
  archived: boolean;
  busy: boolean;
  canDelete: boolean;
}

export interface SessionMenuItem {
  id: string;
  tabId: string;
  label: string;
  enabled: boolean;
  reason: string;
}

export interface SessionMenuGroup {
  id: string;
  label: string;
  items: SessionMenuItem[];
}

function tabActionReason(input: SessionMenuInput, action: TabAction, tab: SessionTab): string {
  if (!input.tabsReady) {
    return t('session_wait_tabs', '等待电脑同步标签');
  }
  if (!publishedTab(input.tabs, tab)) {
    return t('session_tab_changed', '标签已变化');
  }
  if (input.archived) {
    return t('session_workspace_archived', '工作区已归档');
  }
  if (action === 'close' && input.unavailableWrites.includes(tabActionKey('close', tab))) {
    return t('session_need_update_desktop', '需更新桌面 Orca');
  }
  if (action === 'rename' && input.unavailableWrites.includes(tabActionKey('rename', tab))) {
    return t('session_need_update_desktop', '需更新桌面 Orca');
  }
  if (action === 'rename') {
    return tabActionUnavailable('rename', tab, input.tabs, input.capabilities);
  }
  return tabActionUnavailable('close', tab, input.tabs, input.capabilities);
}

function tabItem(input: SessionMenuInput, id: string, action: TabAction, label: string, tab: SessionTab): SessionMenuItem {
  const reason = tabActionReason(input, action, tab);
  return { id, tabId: tab.id, label, enabled: input.connected && !input.busy && !reason, reason };
}

export function buildSessionMenu(input: SessionMenuInput): SessionMenuGroup[] {
  const selected = input.selected;
  const connected = input.connected;
  const conversation: SessionMenuItem[] = [];
  const tools: SessionMenuItem[] = [];
  const tabs: SessionMenuItem[] = [];

  const historyReason = input.historyReason;
  conversation.push({
    id: 'history', tabId: '', label: t('session_agent_history', '智能体历史'),
    enabled: connected && !historyReason, reason: historyReason
  });
  if (input.mode === 'chat' && selected?.sessionId) {
    conversation.push({
      id: 'commands', tabId: selected.id, label: t('session_command_palette', '快捷命令'),
      enabled: connected, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
    });
  }

  tools.push({
    id: 'files', tabId: '', label: t('session_tab_file', '文件'),
    enabled: connected, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
  }, {
    id: 'git', tabId: '', label: t('session_git_changes', 'Git 改动'),
    enabled: connected, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
  }, {
    id: 'pr', tabId: '', label: t('session_pr_checks', 'PR 检查'),
    enabled: connected, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
  });
  if (input.mode === 'terminal' && selected?.terminal &&
    otherTerminalTabs(input.tabs, selected.terminal).length > 0) {
    tools.push({
      id: 'terminal-layout', tabId: selected.id, label: t('session_terminal_layout', '终端布局'),
      enabled: connected && !input.busy, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
    });
  }

  if (selected) {
    if (selected.sessionId && selected.terminal) {
      const terminal = input.mode === 'chat';
      tabs.push({
        id: terminal ? 'view-terminal' : 'back-chat', tabId: selected.id,
        label: terminal ? t('session_view_terminal', '查看会话终端') : t('session_back_chat', '返回 Agent 聊天'),
        enabled: connected, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
      });
    }
    tabs.push(tabItem(input, 'rename', 'rename', t('session_rename', '重命名'), selected));
    tabs.push(tabItem(input, 'close', 'close', t('session_close_tab', '关闭标签'), selected));
  }

  const completed = closableCompletedTabs(input.tabs, input.capabilities, input.unavailableWrites);
  if (input.connected && input.tabsReady && completed.length > 0) {
    tabs.push({
      id: 'close-completed', tabId: '', label: t('session_close_completed', '关闭已完成标签') + ' · ' + completed.length,
      enabled: !input.busy, reason: input.busy ? t('session_confirming', '正在向电脑确认…') : ''
    });
  }

  if (selected && selected.type === 'agent-session' && selected.sessionId && input.canDelete) {
    tabs.push({
      id: 'delete', tabId: selected.id, label: t('agent22_delete_title', '删除会话'),
      enabled: connected && !input.busy, reason: connected ? '' : t('session_disconnected', '电脑连接已断开。')
    });
  }

  return [
    { id: 'conversation', label: t('session_group_conversation', '会话'), items: conversation },
    { id: 'tools', label: t('session_group_tools', '工具'), items: tools },
    { id: 'tabs', label: t('session_group_tabs', '标签'), items: tabs }
  ];
}

import type { HomeBotRow } from '../../app/HomeBots';
import type { AgentActivityRow } from '../../rpc/AgentActivity';
import { botFolderWorktreeTarget } from '../../rpc/BotRpc';
import type { DesktopBot } from '../../rpc/RuntimeRpc';

// A catalog may use a bare folder id. An activity row must identify a folder explicitly.
export function resolveSessionBot(row: AgentActivityRow, catalog: HomeBotRow[]): DesktopBot | undefined {
  const worktree = row.worktreeId.trim();
  if (!row.hostId.trim() || row.parentPaneKey?.trim() || !/^(?:id:)?folder:\S/.test(worktree)) {
    return undefined;
  }
  const target = botFolderWorktreeTarget(worktree);
  let match: DesktopBot | undefined;
  for (const entry of catalog) {
    if (entry.hostId !== row.hostId || botFolderWorktreeTarget(entry.bot.folderWorkspaceId) !== target) {
      continue;
    }
    if (match) {
      return undefined;
    }
    match = entry.bot;
  }
  return match;
}

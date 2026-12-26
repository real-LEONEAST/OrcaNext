import {
  BOTS_TIDY_UP_TIME, BotMemoryHistoryRow, botMethodUnavailable, BotTidyUpData, BotTidyUpFailure,
  BotTidyUpLast, BotTidyUpPatch, BotTidyUpSetting, BotUpdatePatch
} from '../../rpc/BotRpc';
import type { RpcError } from '../../rpc/RpcConnection';
import type { DesktopBot, RuntimeClientEvent, RuntimeRpc } from '../../rpc/RuntimeRpc';

// Local until the two management panes share the base/en_US resource update.
const copy: Record<string, string> = {
  'bot_mgmt_title': 'Bot 设置',
  'bot_mgmt_name': '名称',
  'bot_mgmt_agent': 'Agent',
  'bot_mgmt_host': '所属电脑',
  'bot_mgmt_enabled': '启用 Bot',
  'bot_mgmt_save': '保存 Bot 设置',
  'bot_mgmt_upgrade': '此功能需要更新电脑端 Orca。',
  'bot_mgmt_permission': '没有权限执行此操作。',
  'bot_mgmt_missing': '找不到这个 Bot，请刷新列表。',
  'bot_mgmt_disabled': '电脑端已禁用 Bot。',
  'bot_mgmt_unknown': '结果尚未确认，请刷新核对。',
  'bot_mgmt_reconfirm': '内容已变化，请核对后重新确认。',
  'bot_mgmt_failed': '操作失败，请刷新后再试。',
  'bot_mgmt_restore': '仅尝试恢复主记忆文件中未被覆盖的部分。主题、归档和后续编辑不会回退。',
  'bot_mgmt_changed': '原行已变化，已无可撤销内容。',
  'bot_mgmt_restored': '已撤销仍可恢复的部分。',
  'bot_memory_history_title': '记忆历史',
  'bot_memory_history_today': '今天',
  'bot_memory_history_yesterday': '昨天',
  'bot_memory_history_date': '%d月%d日',
  'bot_memory_history_chat': '来自聊天',
  'bot_memory_history_kept': '保留的记忆',
  'bot_memory_history_owner': '本人',
  'bot_memory_history_bot': 'Bot 写入',
  'bot_memory_history_undo': '撤销操作',
  'bot_memory_history_batch': '整批整理',
  'bot_memory_history_empty': '暂无记忆变更。',
  'bot_memory_history_more': '显示更多',
  'bot_memory_history_private': '这次变更含敏感信息，无法撤销。',
  'bot_memory_history_counts': '删除 %d 行，新增 %d 行',
  'bot_memory_history_revert': '撤销这次变更',
  'bot_tidy_title': '整理记忆',
  'bot_tidy_schedule': '定期整理',
  'bot_tidy_night': '每晚',
  'bot_tidy_week': '每 7 天',
  'bot_tidy_clock': '电脑本地时间（此后运行）',
  'bot_tidy_choose': '选择时间',
  'bot_tidy_save': '保存整理计划',
  'bot_tidy_saved': '已保存整理计划。',
  'bot_tidy_off': '未启用',
  'bot_tidy_stopped': '连续失败，已自动停用。%s',
  'bot_tidy_last': '上次有变更的整理 · %s',
  'bot_tidy_empty': '暂无整理摘要。',
  'bot_tidy_running': '整理中…',
  'bot_tidy_now': '立即整理',
  'bot_tidy_confirm': '将读取此 Bot 的聊天，可能改写主记忆文件、主题文件和归档。',
  'bot_tidy_revert': '撤销上次整理',
  'bot_tidy_undone': '这次整理已撤销。',
  'bot_tidy_read': '读取聊天 %d 个 · 耗时约 %d 分钟',
  'bot_tidy_counts': '学习 %d 条 · 替换 %d 条 · 归入主题 %d 条 · 移到归档 %d 条 · 合并 %d 条',
  'bot_tidy_learned': '学习',
  'bot_tidy_replaced': '替换',
  'bot_tidy_filed': '归入主题「%s」%d 条',
  'bot_tidy_stale': '上次整理已变化，请刷新后重新确认。',
  'bot_tidy_busy': 'Bot 正忙，请稍后再试。',
  'bot_tidy_paused': 'Bot 已暂停，请先恢复运行。',
  'bot_tidy_unsupported': '当前 Agent 不支持整理记忆。',
  'bot_tidy_failed': '整理未能完成，请在电脑端核对。',
  'bot_tidy_unfinished': '上次整理未完成。',
  'bot_tidy_timeout': '整理超时。',
  'bot_tidy_start_failed': '无法启动整理。',
  'bot_tidy_asleep': '电脑处于睡眠状态。',
  'bot_tidy_unread': '未能读取全部聊天。',
  'bot_tidy_no_draft': '未生成整理草稿。',
  'bot_tidy_no_ops': '未生成整理操作。',
  'bot_tidy_skipped': '所有整理操作均被跳过。',
  'bot_tidy_not_list': '草稿包含非列表行。',
  'bot_tidy_moved_only': '仅完成了移动，请核对其他变更。',
  'bot_tidy_bad_topic': '主题名称无效。',
  'bot_tidy_long': '草稿超过长度限制。',
  'bot_tidy_removed_limit': '删除行数过多。',
  'bot_tidy_added_limit': '新增行数过多。',
  'bot_tidy_not_copied': '未能按原文复制记忆。',
  'bot_tidy_filed_limit': '归入主题的条目过多。',
  'bot_tidy_changed': '整理期间记忆已变化。',
  'bot_tidy_not_applied': '整理结果未应用。'
};

export function upkeep(key: string, ...args: Array<string | number>): string {
  let index = 0;
  return copy[key].replace(/%[sd]/g, () => String(args[index++]));
}

export function upkeepError(error: Error): string {
  const code = (error as RpcError)?.code;
  if (botMethodUnavailable(code)) return upkeep('bot_mgmt_upgrade');
  // Only use an exact, known business token. Never display the RPC message or error.data.
  switch (code === 'invalid_argument' ? error.message : code) {
    case 'permission_denied':
    case 'forbidden': return upkeep('bot_mgmt_permission');
    case 'bots_disabled': return upkeep('bot_mgmt_disabled');
    case 'tidy_now_not_found':
    case 'bot_not_found': return upkeep('bot_mgmt_missing');
    case 'tidy_up_stale': return upkeep('bot_tidy_stale');
    case 'tidy_now_running': return upkeep('bot_tidy_running');
    case 'tidy_now_busy': return upkeep('bot_tidy_busy');
    case 'tidy_now_paused': return upkeep('bot_tidy_paused');
    case 'tidy_now_unsupported': return upkeep('bot_tidy_unsupported');
    case 'timeout':
    case 'disconnected': return upkeep('bot_mgmt_unknown');
    default: return upkeep('bot_mgmt_failed');
  }
}

export function undoResult(undone?: boolean): string {
  if (typeof undone !== 'boolean') return upkeep('bot_mgmt_unknown');
  return upkeep(undone === true ? 'bot_mgmt_restored' : 'bot_mgmt_changed');
}

export function identityPatch(bot: DesktopBot, name: string, agent: string, paused: boolean): BotUpdatePatch {
  const patch: BotUpdatePatch = {};
  if (name.trim() && name.trim() !== bot.name) patch.name = name.trim();
  if (agent.trim() && agent.trim() !== (bot.agent ?? '')) patch.agent = agent.trim();
  if (paused !== (bot.paused === true)) patch.paused = paused;
  return patch;
}

function two(n: number): string {
  return n.toString().padStart(2, '0');
}

export function upkeepClock(at: number): string {
  const date = new Date(at);
  return two(date.getHours()) + ':' + two(date.getMinutes());
}

export function upkeepStamp(at: number): string {
  const date = new Date(at);
  return date.getFullYear() + '-' + two(date.getMonth() + 1) + '-' + two(date.getDate()) + ' ' + upkeepClock(at);
}

export interface MemoryDay {
  title: string;
  rows: BotMemoryHistoryRow[];
}

export function memoryDays(rows: BotMemoryHistoryRow[], now: number = Date.now()): MemoryDay[] {
  const today = new Date(now);
  const yesterday = new Date(now);
  yesterday.setDate(today.getDate() - 1);
  const days: MemoryDay[] = [];
  let previous = '';
  for (const row of rows) {
    const date = new Date(row.at);
    const key = date.toDateString();
    if (key !== previous) {
      const title = key === today.toDateString() ? upkeep('bot_memory_history_today') :
        key === yesterday.toDateString() ? upkeep('bot_memory_history_yesterday') :
        upkeep('bot_memory_history_date', date.getMonth() + 1, date.getDate());
      days.push({ title, rows: [] });
      previous = key;
    }
    days[days.length - 1].rows.push(row);
  }
  return days;
}

export function memoryAuthor(row: BotMemoryHistoryRow): string {
  switch (row.by.kind) {
    case 'chat': return upkeep('bot_memory_history_chat');
    case 'kept': return upkeep('bot_memory_history_kept');
    case 'owner': return upkeep('bot_memory_history_owner');
    case 'bot': return upkeep('bot_memory_history_bot');
    case 'undo': return upkeep('bot_memory_history_undo');
    case 'tidy-up': return upkeep('bot_memory_history_batch');
    default: return upkeep('bot_memory_history_title');
  }
}

export function memoryCounts(row: BotMemoryHistoryRow): string {
  return upkeep('bot_memory_history_counts', row.change.removed.length, row.change.added.length);
}

export interface MemoryDiff {
  removed: boolean;
  text: string;
}

export function memoryDiff(row: BotMemoryHistoryRow): MemoryDiff[] {
  const lines: MemoryDiff[] = [];
  row.change.removed.forEach(delta => lines.push({ removed: true, text: '− ' + delta.line }));
  row.change.added.forEach(delta => lines.push({ removed: false, text: '+ ' + delta.line }));
  return lines;
}

export function canUndoMemory(row: BotMemoryHistoryRow): boolean {
  return row.undoable === true && typeof row.id === 'string' && !!row.id.trim();
}

export function tidyFailure(failure?: BotTidyUpFailure): string {
  // detail and unstructured errors can include raw memory, paths, and chat content.
  switch (failure?.code) {
    case 'tidyUpUnfinished': return upkeep('bot_tidy_unfinished');
    case 'tidyUpTimedOut': return upkeep('bot_tidy_timeout');
    case 'tidyUpCouldNotStart': return upkeep('bot_tidy_start_failed');
    case 'tidyUpAsleep': return upkeep('bot_tidy_asleep');
    case 'tidyUpUnreadChats': return upkeep('bot_tidy_unread');
    case 'tidyUpNoDraft': return upkeep('bot_tidy_no_draft');
    case 'tidyUpNoOps': return upkeep('bot_tidy_no_ops');
    case 'tidyUpAllSkipped': return upkeep('bot_tidy_skipped');
    case 'tidyUpNotListLines': return upkeep('bot_tidy_not_list');
    case 'tidyUpMovedOnly': return upkeep('bot_tidy_moved_only');
    case 'tidyUpBadTopic': return upkeep('bot_tidy_bad_topic');
    case 'tidyUpTooLong': return upkeep('bot_tidy_long');
    case 'tidyUpTooManyRemoved': return upkeep('bot_tidy_removed_limit');
    case 'tidyUpTooManyAdded': return upkeep('bot_tidy_added_limit');
    case 'tidyUpNotCopied': return upkeep('bot_tidy_not_copied');
    case 'tidyUpTooManyFiled': return upkeep('bot_tidy_filed_limit');
    case 'tidyUpChanged': return upkeep('bot_tidy_changed');
    case 'tidyUpNotApplied': return upkeep('bot_tidy_not_applied');
    default: return upkeep('bot_tidy_failed');
  }
}

export function validTidyView(view?: BotTidyUpData): boolean {
  if (typeof view?.setting?.on !== 'boolean' || typeof view.running !== 'boolean' ||
    (view.setting.every !== 'night' && view.setting.every !== 'week')) return false;
  const last = view.last;
  return !last || (Number.isFinite(last.at) && Number.isFinite(last.tookMs) && Number.isFinite(last.chats) &&
    Number.isFinite(last.moved) && Number.isFinite(last.merged) && Array.isArray(last.learned) &&
    last.learned.every(line => typeof line === 'string') && Array.isArray(last.replaced) &&
    last.replaced.every(line => typeof line === 'string') && Array.isArray(last.filed) &&
    last.filed.every(item => typeof item?.topic === 'string' && Number.isFinite(item.count)));
}

export function tidyStatus(view: BotTidyUpData, pending: boolean = false): string {
  if (pending || view.running) return upkeep('bot_tidy_running');
  if (!view.setting.on) {
    return typeof view.turnedOff === 'string' ?
      upkeep('bot_tidy_stopped', tidyFailure(view.turnedOffFailure)) : upkeep('bot_tidy_off');
  }
  const at = view.setting.at;
  return upkeep(view.setting.every === 'week' ? 'bot_tidy_week' : 'bot_tidy_night') +
    (at && validTidyTime(at) ? ' · ' + at : '');
}

export function tidyCounts(last: BotTidyUpLast): string {
  let filed = 0;
  last.filed.forEach(item => filed += item.count);
  return upkeep('bot_tidy_counts', last.learned.length, last.replaced.length, filed, last.moved, last.merged);
}

export function tidyUndoId(view?: BotTidyUpData): string {
  const last = view?.last;
  return view?.running === false && last?.undone === false && typeof last.rowId === 'string' &&
    last.rowId.trim() ? last.rowId : '';
}

export function validTidyTime(at: string): boolean {
  return typeof at === 'string' && /^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(at);
}

export function tidyTimes(current?: string): string[] {
  const times: string[] = [];
  for (let h = 0; h < 24; h++) {
    times.push(two(h) + ':00', two(h) + ':30');
  }
  if (current && validTidyTime(current) && !times.includes(current)) {
    times.push(current);
    times.sort();
  }
  return times;
}

export function supportsTidyTime(capabilities: string[]): boolean {
  return capabilities.includes(BOTS_TIDY_UP_TIME);
}

export function tidyPatch(setting: BotTidyUpSetting, draft: BotTidyUpPatch, capabilities: string[]): BotTidyUpPatch {
  const patch: BotTidyUpPatch = {};
  if (typeof draft.on === 'boolean' && draft.on !== setting.on) patch.on = draft.on;
  if ((draft.every === 'night' || draft.every === 'week') && draft.every !== setting.every) patch.every = draft.every;
  if (supportsTidyTime(capabilities) && draft.at && validTidyTime(draft.at) && setting.at !== draft.at) {
    patch.at = draft.at;
  }
  return patch;
}

export function affectsBot(event: RuntimeClientEvent, botId: string): boolean {
  return event.type === 'botsChanged' && (!event.botIds?.length || event.botIds.includes(botId));
}

// A new instance belongs to exactly one presentation, even if the same host reconnects to the same Bot.
export class BotUpkeepScope {
  readonly hostId: string;
  readonly botId: string;
  readonly epoch: number;
  readonly rpc: RuntimeRpc;
  private readonly active: (scope: BotUpkeepScope) => boolean;
  revision = 0;
  writing = false;

  constructor(hostId: string, botId: string, epoch: number, rpc: RuntimeRpc, active: (scope: BotUpkeepScope) => boolean) {
    this.hostId = hostId;
    this.botId = botId;
    this.epoch = epoch;
    this.rpc = rpc;
    this.active = active;
  }

  matches(hostId: string, botId: string, epoch: number): boolean {
    return hostId === this.hostId && botId === this.botId && epoch === this.epoch;
  }

  current(request: number = 0, latest: number = 0): boolean {
    return request === latest && this.active(this);
  }

  beginWrite(revision: number): boolean {
    if (this.writing || !this.current(revision, this.revision)) return false;
    this.writing = true;
    return true;
  }

  endWrite(): boolean {
    if (!this.writing || !this.current()) return false;
    this.writing = false;
    return true;
  }
}

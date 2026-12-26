import {
  BOTS_TIDY_UP_TIME, BotMemoryHistoryRow, botMethodUnavailable, BotTidyUpData, BotTidyUpFailure,
  BotTidyUpLast, BotTidyUpPatch, BotTidyUpSetting, BotUpdatePatch
} from '../../rpc/BotRpc';
import type { RpcError } from '../../rpc/RpcConnection';
import type { DesktopBot, RuntimeClientEvent, RuntimeRpc } from '../../rpc/RuntimeRpc';
import { t } from './Localizer';

export function formatUpkeep(template: string, ...args: Array<string | number>): string {
  let index = 0;
  return template.replace(/%[sd]/g, () => String(args[index++]));
}

export function upkeepError(error: Error): string {
  const code = (error as RpcError)?.code;
  if (botMethodUnavailable(code)) return t('bot_mgmt_upgrade', '此功能需要更新电脑端 Orca。');
  // Only use an exact, known business token. Never display the RPC message or error.data.
  switch (code === 'invalid_argument' ? error.message : code) {
    case 'permission_denied':
    case 'forbidden': return t('bot_mgmt_permission', '没有权限执行此操作。');
    case 'bots_disabled': return t('bot_mgmt_disabled', '电脑端已禁用 Bot。');
    case 'tidy_now_not_found':
    case 'bot_not_found': return t('bot_mgmt_missing', '找不到这个 Bot，请刷新列表。');
    case 'tidy_up_stale': return t('bot_tidy_stale', '上次整理已变化，请刷新后重新确认。');
    case 'tidy_now_running': return t('bot_tidy_running', '整理中…');
    case 'tidy_now_busy': return t('bot_tidy_busy', 'Bot 正忙，请稍后再试。');
    case 'tidy_now_paused': return t('bot_tidy_paused', 'Bot 已暂停，请先恢复运行。');
    case 'tidy_now_unsupported': return t('bot_tidy_unsupported', '当前 Agent 不支持整理记忆。');
    case 'timeout':
    case 'disconnected': return t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
    default: return t('bot_mgmt_failed', '操作失败，请刷新后再试。');
  }
}

export function undoResult(undone?: boolean): string {
  if (typeof undone !== 'boolean') return t('bot_mgmt_unknown', '结果尚未确认，请刷新核对。');
  return undone === true ? t('bot_mgmt_restored', '已撤销仍可恢复的部分。') : t('bot_mgmt_changed', '原行已变化，已无可撤销内容。');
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
      const title = key === today.toDateString() ? t('bot_memory_history_today', '今天') :
        key === yesterday.toDateString() ? t('bot_memory_history_yesterday', '昨天') :
        formatUpkeep(t('bot_memory_history_date', '%d月%d日'), date.getMonth() + 1, date.getDate());
      days.push({ title, rows: [] });
      previous = key;
    }
    days[days.length - 1].rows.push(row);
  }
  return days;
}

export function memoryAuthor(row: BotMemoryHistoryRow): string {
  switch (row.by.kind) {
    case 'chat': return t('bot_memory_history_chat', '来自聊天');
    case 'kept': return t('bot_memory_history_kept', '保留的记忆');
    case 'owner': return t('bot_memory_history_owner', '本人');
    case 'bot': return t('bot_memory_history_bot', 'Bot 写入');
    case 'undo': return t('bot_memory_history_undo', '撤销操作');
    case 'tidy-up': return t('bot_memory_history_batch', '整批整理');
    default: return t('bot_memory_history_title', '记忆历史');
  }
}

export function memoryCounts(row: BotMemoryHistoryRow): string {
  return formatUpkeep(t('bot_memory_history_counts', '删除 %d 行，新增 %d 行'), row.change.removed.length, row.change.added.length);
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
    case 'tidyUpUnfinished': return t('bot_tidy_unfinished', '上次整理未完成。');
    case 'tidyUpTimedOut': return t('bot_tidy_timeout', '整理超时。');
    case 'tidyUpCouldNotStart': return t('bot_tidy_start_failed', '无法启动整理。');
    case 'tidyUpAsleep': return t('bot_tidy_asleep', '电脑处于睡眠状态。');
    case 'tidyUpUnreadChats': return t('bot_tidy_unread', '未能读取全部聊天。');
    case 'tidyUpNoDraft': return t('bot_tidy_no_draft', '未生成整理草稿。');
    case 'tidyUpNoOps': return t('bot_tidy_no_ops', '未生成整理操作。');
    case 'tidyUpAllSkipped': return t('bot_tidy_skipped', '所有整理操作均被跳过。');
    case 'tidyUpNotListLines': return t('bot_tidy_not_list', '草稿包含非列表行。');
    case 'tidyUpMovedOnly': return t('bot_tidy_moved_only', '仅完成了移动，请核对其他变更。');
    case 'tidyUpBadTopic': return t('bot_tidy_bad_topic', '主题名称无效。');
    case 'tidyUpTooLong': return t('bot_tidy_long', '草稿超过长度限制。');
    case 'tidyUpTooManyRemoved': return t('bot_tidy_removed_limit', '删除行数过多。');
    case 'tidyUpTooManyAdded': return t('bot_tidy_added_limit', '新增行数过多。');
    case 'tidyUpNotCopied': return t('bot_tidy_not_copied', '未能按原文复制记忆。');
    case 'tidyUpTooManyFiled': return t('bot_tidy_filed_limit', '归入主题的条目过多。');
    case 'tidyUpChanged': return t('bot_tidy_changed', '整理期间记忆已变化。');
    case 'tidyUpNotApplied': return t('bot_tidy_not_applied', '整理结果未应用。');
    default: return t('bot_tidy_failed', '整理未能完成，请在电脑端核对。');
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
  if (pending || view.running) return t('bot_tidy_running', '整理中…');
  if (!view.setting.on) {
    return typeof view.turnedOff === 'string' ?
      formatUpkeep(t('bot_tidy_stopped', '连续失败，已自动停用。%s'), tidyFailure(view.turnedOffFailure)) : t('bot_tidy_off', '未启用');
  }
  const at = view.setting.at;
  return (view.setting.every === 'week' ? t('bot_tidy_week', '每 7 天') : t('bot_tidy_night', '每晚')) +
    (at && validTidyTime(at) ? ' · ' + at : '');
}

export function tidyCounts(last: BotTidyUpLast): string {
  let filed = 0;
  last.filed.forEach(item => filed += item.count);
  return formatUpkeep(t('bot_tidy_counts', '学习 %d 条 · 替换 %d 条 · 归入主题 %d 条 · 移到归档 %d 条 · 合并 %d 条'),
    last.learned.length, last.replaced.length, filed, last.moved, last.merged);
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
    if (!this.writing) return false;
    this.writing = false;
    return this.current();
  }
}

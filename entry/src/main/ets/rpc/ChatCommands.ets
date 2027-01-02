import type { MutationEnvelope } from './AgentControl';

export const CHAT_ACCOUNT_USAGE = 'agent-session.account-usage.phone.v1';
export const QUEUED_COMMANDS = 'agent-session.queued-commands.v1';
export const COMMANDS_ON_REQUEST = 'agent-session.commands-on-request.v1';

export interface SlashCommand {
  name: string;
  kind: string;
  description?: string;
  argumentHint?: string;
}

export interface SlashCommandReply {
  commands?: SlashCommand[];
  commandsPending?: boolean;
}

export interface ConversationCommandFields {
  command: string;
  delivery?: string;
  instructions?: string;
}

export interface ConversationCommand extends ConversationCommandFields {
  envelope: MutationEnvelope;
}

export interface ConversationCommandReceipt {
  command: string;
  state: string;
  replacementSessionId?: string;
  error?: string;
  queued?: Object;
}

export interface RateLimitWindow {
  usedPercent: number;
  windowMinutes: number;
  resetsAt: number | null;
  resetDescription: string | null;
}

export interface RateLimitBucket extends RateLimitWindow {
  name: string;
  windowName?: string;
}

export interface RateLimits {
  provider: string;
  status: string;
  updatedAt?: number;
  session?: RateLimitWindow | null;
  weekly?: RateLimitWindow | null;
  fableWeekly?: RateLimitWindow | null;
  monthly?: RateLimitWindow | null;
  buckets?: RateLimitBucket[];
}

interface AccountScope {
  kind: string;
}

export interface ChatUsage {
  status: string;
  reason?: string;
  account?: AccountScope;
  rateLimits?: RateLimits;
}

interface InactiveUsage {
  accountId?: string;
  isFetching?: boolean;
  rateLimits: RateLimits | null;
}

interface HostRateLimits {
  codex?: RateLimits | null;
  claude?: RateLimits | null;
  antigravity?: RateLimits | null;
  opencodeGo?: RateLimits | null;
  kimi?: RateLimits | null;
  minimax?: RateLimits | null;
  grok?: RateLimits | null;
  cursor?: RateLimits | null;
  zcode?: RateLimits | null;
  muse?: RateLimits | null;
  inactiveClaudeAccounts?: InactiveUsage[];
  inactiveCodexAccounts?: InactiveUsage[];
  antigravityAccounts?: InactiveUsage[];
}

interface UsageAccount {
  id: string;
  displayName?: string | null;
  email?: string | null;
}

interface UsageAccountSelection {
  activeAccountId?: string | null;
  accounts?: UsageAccount[];
}

export interface HostUsage {
  rateLimits: HostRateLimits;
  codex?: UsageAccountSelection;
  claude?: UsageAccountSelection;
}

export interface HostUsageEvent {
  type: string;
  subscriptionId?: string;
  snapshot?: HostUsage;
}

export interface UsageReading {
  key: string;
  label: string;
  rateLimits?: RateLimits;
  fetching: boolean;
}

export interface UsageProvider {
  id: string;
  title: string;
  readings: UsageReading[];
}

function accountLabel(selection: UsageAccountSelection | undefined, id: string | null | undefined,
  fallback: string): string {
  const account = id ? selection?.accounts?.find(row => row.id === id) : undefined;
  return account?.displayName || account?.email || fallback;
}

function providerReadings(id: string, title: string, main?: RateLimits | null, accounts?: InactiveUsage[],
  selection?: UsageAccountSelection): UsageProvider {
  const selected = selection?.activeAccountId;
  const readings: UsageReading[] = [];
  if (main?.provider === id || !accounts?.length) {
    readings.push({ key: 'active', label: accountLabel(selection, selected, selected ? '当前账户' : '当前登录'),
      rateLimits: main?.provider === id ? main : undefined, fetching: false });
  }
  accounts?.forEach((row, index) => {
    if ((!row.rateLimits || row.rateLimits.provider === id) && (!selected || row.accountId !== selected)) {
      readings.push({ key: row.accountId ?? 'account-' + index.toString(),
        label: accountLabel(selection, row.accountId, '账户 ' + (index + 1).toString()),
        rateLimits: row.rateLimits ?? undefined, fetching: row.isFetching === true });
    }
  });
  return { id, title, readings };
}

export function usageProviders(snapshot?: HostUsage): UsageProvider[] {
  const limits = snapshot?.rateLimits;
  const rows: UsageProvider[] = [
    providerReadings('codex', 'Codex', limits?.codex, limits?.inactiveCodexAccounts, snapshot?.codex),
    providerReadings('claude', 'Claude Code', limits?.claude, limits?.inactiveClaudeAccounts, snapshot?.claude),
    providerReadings('antigravity', 'Antigravity', limits?.antigravity, limits?.antigravityAccounts)
  ];
  const add = (title: string, reading: RateLimits | null | undefined): void => {
    if (reading && typeof reading.provider === 'string' && reading.provider) {
      rows.push(providerReadings(reading.provider, title, reading));
    }
  };
  add('OpenCode Go', limits?.opencodeGo);
  add('Kimi', limits?.kimi);
  add('MiniMax', limits?.minimax);
  add('Grok', limits?.grok);
  add('Cursor', limits?.cursor);
  add('ZCode', limits?.zcode);
  add('Muse', limits?.muse);
  return rows;
}

export interface HostUsageParams {
  refreshUsage: boolean;
  refreshStaleUsage?: boolean;
}

export interface UsageMeter {
  label: string;
  percent: number;
  reset: string;
  resetsAt?: number;
}

interface SortableUsageMeter {
  meter: UsageMeter;
  groupOrder: number;
  minutes: number;
  order: number;
}

function formatWindowPeriodLabel(window: RateLimitWindow, hint: string): string {
  const duration = window.windowMinutes;
  if (typeof duration === 'number' && Number.isFinite(duration) && duration > 0) {
    if (duration === 1440) {
      return '每天';
    }
    if (duration === 10080) {
      return '每周';
    }
    if (duration === 43200) {
      return '每月';
    }
    if (duration % 1440 === 0) {
      return (duration / 1440).toString() + ' 天';
    }
    if (duration % 60 === 0) {
      return (duration / 60).toString() + ' 小时';
    }
    return duration.toString() + ' 分钟';
  }
  const text = hint.toLowerCase();
  if (text.includes('five hour') || text.includes('5 hour') || text.includes('5h') || text.includes('5 小时') ||
    text.includes('5小时')) {
    return '5 小时';
  }
  if (text.includes('daily') || text.includes('24h') || text.includes('1d') || text.includes('每日') ||
    text.includes('每天')) {
    return '每天';
  }
  if (text.includes('weekly') || text.includes('7d') || text.includes('week') || text.includes('每周')) {
    return '每周';
  }
  if (text.includes('monthly') || text.includes('30d') || text.includes('month') || text.includes('每月')) {
    return '每月';
  }
  if (text.includes('session') || text.includes('会话')) {
    return '会话';
  }
  return hint.trim();
}

function isPeriodSegment(segment: string): boolean {
  const text = segment.trim().toLowerCase();
  if (!text) {
    return false;
  }
  return /^(five\s*hour|5\s*hour|5\s*h|5\s*小时|hourly|1\s*h|daily|24\s*h|1\s*d|weekly|7\s*d|week|monthly|30\s*d|month|session|会话|每天|每日|每周|每月)(\s*(limit|quota|window|额度|限额))?$/i.test(text);
}

interface BucketGroupInfo {
  group: string;
  windowHint: string;
}

function parseBucketGroup(name: string, windowName?: string): BucketGroupInfo {
  const parts = name.split(/\s*[·•|/]\s*/).map(part => part.trim()).filter(part => part.length > 0);
  let removedHint = '';
  while (parts.length > 1 && isPeriodSegment(parts[parts.length - 1])) {
    removedHint = parts.pop()!;
  }
  const group = parts.join(' · ').trim() || name.trim();
  const windowHint = windowName?.trim() || removedHint;
  return { group, windowHint };
}

function usageWindowSortMinutes(window: RateLimitWindow, label: string): number {
  const duration = window.windowMinutes;
  if (typeof duration === 'number' && Number.isFinite(duration) && duration > 0) {
    return duration;
  }
  const text = label.toLowerCase();
  if (text.includes('five hour') || text.includes('5 hour') || text.includes('5h') || text.includes('5 小时') ||
    text.includes('5小时') || text.includes('session') || text.includes('会话')) {
    return 300;
  }
  if (text.includes('daily') || text.includes('24h') || text.includes('1d') || text.includes('day') ||
    text.includes('每日') || text.includes('每天')) {
    return 1440;
  }
  if (text.includes('weekly') || text.includes('7d') || text.includes('week') || text.includes('每周')) {
    return 10080;
  }
  if (text.includes('monthly') || text.includes('30d') || text.includes('month') || text.includes('每月')) {
    return 43200;
  }
  return Number.MAX_SAFE_INTEGER;
}

export function usageMeters(usage: RateLimits | undefined | null): UsageMeter[] {
  if (!usage) {
    return [];
  }
  const sortable: SortableUsageMeter[] = [];
  const groupOrders = new Map<string, number>();
  const add = (window: RateLimitWindow | undefined | null, label: string, groupKey: string,
    sortHint: string = label): void => {
    if (!window || !Number.isFinite(window.usedPercent) || window.usedPercent < 0 || window.usedPercent > 100) {
      return;
    }
    const normalizedGroup = groupKey.toLowerCase();
    let groupOrder = groupOrders.get(normalizedGroup);
    if (groupOrder === undefined) {
      groupOrder = groupOrders.size;
      groupOrders.set(normalizedGroup, groupOrder);
    }
    const reset = window.resetsAt && Number.isFinite(window.resetsAt) ?
      new Date(window.resetsAt).toLocaleString() : window.resetDescription ?? '';
    const meter: UsageMeter = { label, percent: window.usedPercent, reset };
    if (window.resetsAt && Number.isFinite(window.resetsAt)) {
      meter.resetsAt = window.resetsAt;
    }
    sortable.push({ meter, groupOrder, minutes: usageWindowSortMinutes(window, sortHint), order: sortable.length });
  };
  usage.buckets?.forEach(bucket => {
    if (typeof bucket?.name === 'string' && bucket.name) {
      const parsed = parseBucketGroup(bucket.name, bucket.windowName);
      const period = formatWindowPeriodLabel(bucket, parsed.windowHint);
      const label = period && !parsed.group.toLowerCase().includes(period.toLowerCase())
        ? parsed.group + ' · ' + period : parsed.group;
      add(bucket, label, parsed.group, parsed.windowHint || bucket.name);
    }
  });
  if (sortable.length === 0) {
    const addDefault = (window: RateLimitWindow | undefined | null, title: string): void => {
      if (!window) {
        return;
      }
      const duration = window.windowMinutes;
      const time = duration > 0 ? ' · ' + (duration % 1440 === 0 ? (duration / 1440).toString() + ' 天' :
        duration % 60 === 0 ? (duration / 60).toString() + ' 小时' : duration.toString() + ' 分钟') : '';
      add(window, title + time, '', title);
    };
    addDefault(usage.session, '会话额度');
    addDefault(usage.weekly, '每周额度');
    addDefault(usage.fableWeekly, 'Fable 每周额度');
    addDefault(usage.monthly, '每月额度');
  }
  sortable.sort((a, b) => {
    if (a.groupOrder !== b.groupOrder) {
      return a.groupOrder - b.groupOrder;
    }
    return a.minutes !== b.minutes ? a.minutes - b.minutes : a.order - b.order;
  });
  return sortable.map(item => item.meter);
}

export interface ComposerToken {
  kind: string;
  query: string;
  start: number;
}

export function composerToken(text: string): ComposerToken | undefined {
  const slash = /^\s*\/([a-zA-Z0-9_-]*)$/.exec(text);
  if (slash) {
    return { kind: 'slash', query: slash[1].toLowerCase(), start: text.indexOf('/') };
  }
  const file = /(^|\s)@([^@\s"']*)$/.exec(text);
  if (file) {
    return { kind: 'file', query: file[2], start: text.length - file[2].length - 1 };
  }
  return undefined;
}

export interface CommandInput {
  name: string;
  argument: string;
}

export function commandInput(text: string): CommandInput | undefined {
  const match = /^\/([a-zA-Z0-9_-]+)(?:[ \t]+(.*))?$/.exec(text.trim());
  return match ? { name: match[1].toLowerCase(), argument: match[2]?.trim() ?? '' } : undefined;
}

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
}

export function usageMeters(usage: RateLimits | undefined | null): UsageMeter[] {
  if (!usage) {
    return [];
  }
  const result: UsageMeter[] = [];
  const add = (window: RateLimitWindow | undefined | null, label: string): void => {
    if (!window || !Number.isFinite(window.usedPercent) || window.usedPercent < 0 || window.usedPercent > 100) {
      return;
    }
    const duration = window.windowMinutes;
    const time = duration > 0 ? ' · ' + (duration % 1440 === 0 ? (duration / 1440).toString() + ' 天' :
      duration % 60 === 0 ? (duration / 60).toString() + ' 小时' : duration.toString() + ' 分钟') : '';
    const reset = window.resetsAt && Number.isFinite(window.resetsAt) ?
      new Date(window.resetsAt).toLocaleString() : window.resetDescription ?? '';
    result.push({ label: label + time, percent: window.usedPercent, reset });
  };
  usage.buckets?.forEach(bucket => {
    if (typeof bucket?.name === 'string' && bucket.name) {
      add(bucket, bucket.windowName && !bucket.name.includes(bucket.windowName)
        ? bucket.name + ' · ' + bucket.windowName : bucket.name);
    }
  });
  if (result.length === 0) {
    add(usage.session, '会话额度');
    add(usage.weekly, '每周额度');
    add(usage.fableWeekly, 'Fable 每周额度');
    add(usage.monthly, '每月额度');
  }
  return result;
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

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
  rateLimits: RateLimits | null;
}

interface HostRateLimits {
  codex?: RateLimits | null;
  claude?: RateLimits | null;
  inactiveClaudeAccounts?: InactiveUsage[];
  inactiveCodexAccounts?: InactiveUsage[];
  antigravityAccounts?: InactiveUsage[];
}

export interface HostUsage {
  rateLimits: HostRateLimits;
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
  add(usage.session, '会话额度');
  add(usage.weekly, '每周额度');
  add(usage.fableWeekly, 'Fable 每周额度');
  add(usage.monthly, '每月额度');
  usage.buckets?.forEach(bucket => add(bucket, bucket.windowName ? bucket.name + ' · ' + bucket.windowName : bucket.name));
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

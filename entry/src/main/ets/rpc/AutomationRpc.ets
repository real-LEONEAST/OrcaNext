import type { HostSession } from '../session/HostSession';
import { RpcError } from './RpcConnection';
import { rememberedWrite, RememberedWriteResult, requireConfirmed } from './RememberedWrite';

export interface Automation {
  id: string;
  name: string;
  prompt: string;
  agentId: string;
  workspaceId?: string | null;
  workspaceMode: string;
  projectId?: string;
  reuseSession?: boolean;
  timezone: string;
  rrule: string;
  dtstart: number;
  nextRunAt: number;
  enabled: boolean;
  bot?: AutomationBotTarget | null;
}

interface AutomationBotTarget { botId: string; runsIn: string; resultsTo: string }
interface OwnerSelector { kind: string }
interface AutomationOwner { selector: OwnerSelector }
interface AutomationListInput { selector: OwnerSelector }
interface AutomationListOwner { automationId: string; selector: OwnerSelector }
interface AutomationListReply { automations: Automation[]; items?: AutomationListOwner[] }
interface AutomationReply { automation: Automation }

export interface AutomationProject {
  id: string;
  displayName: string;
  kind?: string;
}

interface ProjectReply { projects?: AutomationProject[] }

export interface AutomationSchedule { rrule: string; dtstart: number; timezone: string }
export interface AutomationChanges {
  name?: string;
  prompt?: string;
  enabled?: boolean;
  rrule?: string;
  dtstart?: number;
  timezone?: string;
  workspaceMode?: string;
  reuseSession?: boolean;
}
export interface AutomationCreate {
  name: string;
  prompt: string;
  agentId: string;
  workspace?: string;
  repo?: string;
  workspaceMode?: string;
  projectId?: string;
  bot?: AutomationBotTarget;
  enabled: boolean;
  rrule: string;
  dtstart: number;
  timezone: string;
  creationKey: string;
}
interface AutomationTarget { id: string; expectedOwner: AutomationOwner }
interface AutomationUpdate extends AutomationTarget { updates: AutomationChanges }
interface RunTarget {
  automationId: string;
  expectedOwner: AutomationOwner;
  limit?: number;
  cursor?: string;
  runId?: string;
  preview?: boolean;
}
interface RunOutput { content: string; truncated: boolean }
export interface AutomationRun {
  id: string;
  automationId: string;
  title: string;
  status: string;
  createdAt: number;
  error?: string | null;
  outputSnapshot?: RunOutput | null;
}
interface RunReply { run?: AutomationRun }
export interface AutomationRuns { runs: AutomationRun[]; nextCursor?: string | null }
interface AutomationDeleteReply { id: string; removed: boolean }

const SELF_OWNER: AutomationOwner = { selector: { kind: 'self' } };
const DAYS = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];

export interface BotIdLike {
  id: string;
}

export function filterAutomationsByBot(rows: Automation[], botId: string): Automation[] {
  const target = botId.trim();
  if (!target) {
    return rows;
  }
  return rows.filter(row => row.bot?.botId === target);
}

export function preferredBotIndex(bots: BotIdLike[], botId: string): number {
  const target = botId.trim();
  if (!target) {
    return 0;
  }
  const index = bots.findIndex(bot => bot.id === target);
  return index >= 0 ? index : 0;
}

export function nextAutomationSchedule(clock: string, weekday: number, timezone: string,
  now: Date = new Date()): AutomationSchedule | undefined {
  const parsed = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(clock.trim());
  if (!parsed || !Number.isInteger(weekday) || weekday < -1 || weekday > 6 || !timezone) {
    return undefined;
  }
  const hours = Number(parsed[1]);
  const minutes = Number(parsed[2]);
  const next = new Date(now.getTime());
  next.setHours(hours, minutes, 0, 0);
  if (weekday < 0) {
    if (next <= now) {
      next.setDate(next.getDate() + 1);
    }
  } else {
    const daysAhead = (weekday - next.getDay() + 7) % 7;
    next.setDate(next.getDate() + (daysAhead === 0 && next <= now ? 7 : daysAhead));
  }
  const frequency = weekday < 0 ? 'FREQ=DAILY' : 'FREQ=WEEKLY;BYDAY=' + DAYS[weekday];
  return { rrule: frequency + ';BYHOUR=' + hours.toString() + ';BYMINUTE=' + minutes.toString(),
    dtstart: next.getTime(), timezone };
}

export class AutomationRpc {
  private readonly session: HostSession;
  constructor(session: HostSession) {
    this.session = session;
  }

  async projects(): Promise<AutomationProject[]> {
    const params: Record<string, Object> = {};
    const reply = await this.session.call('project.list', params, 20000, false) as ProjectReply;
    return Array.isArray(reply.projects) ? reply.projects.filter(row => !!row?.id && !!row?.displayName) : [];
  }

  async list(): Promise<Automation[]> {
    const params: AutomationListInput = { selector: SELF_OWNER.selector };
    const reply = await this.session.call('automation.list', params, 25000, false) as AutomationListReply;
    if (!Array.isArray(reply.items) || !Array.isArray(reply.automations)) {
      throw new RpcError('protocol', 'The host does not publish automation ownership');
    }
    return reply.automations.filter(row => {
      const owners = reply.items!.filter(item => item.automationId === row.id);
      return owners.length === 1 && owners[0].selector?.kind === 'self';
    });
  }

  async create(params: AutomationCreate): Promise<Automation> {
    const reply = await this.session.call('automation.create', params, 45000, false) as AutomationReply;
    if (!reply.automation?.id) {
      throw new RpcError('protocol', 'Automation creation was not confirmed');
    }
    return reply.automation;
  }

  async update(id: string, updates: AutomationChanges): Promise<Automation> {
    const params: AutomationUpdate = { id, expectedOwner: SELF_OWNER, updates };
    const reply = await this.session.call('automation.update', params, 40000, false) as AutomationReply;
    if (reply.automation?.id !== id) {
      throw new RpcError('protocol', 'Automation update was not confirmed');
    }
    return reply.automation;
  }

  async remove(id: string): Promise<void> {
    const params: AutomationTarget = { id, expectedOwner: SELF_OWNER };
    const reply = await this.session.call('automation.delete', params, 30000, false) as AutomationDeleteReply;
    if (reply.id !== id || !reply.removed) {
      throw new RpcError('protocol', 'Automation removal was not confirmed');
    }
  }

  async run(id: string): Promise<AutomationRun> {
    return requireConfirmed(await this.runResult(id));
  }

  async runResult(id: string): Promise<RememberedWriteResult<AutomationRun>> {
    const params: AutomationTarget = { id, expectedOwner: SELF_OWNER };
    return rememberedWrite(this.session, 'automation.runNow', params, (raw): AutomationRun => {
      const reply = raw as RunReply;
      if (reply?.run?.automationId !== id || typeof reply.run.id !== 'string' || !reply.run.id.trim()) {
        throw new RpcError('protocol', 'Automation run was not confirmed');
      }
      return reply.run;
    }, 50000);
  }

  async runs(automationId: string, cursor?: string): Promise<AutomationRuns> {
    const params: RunTarget = { automationId, cursor, expectedOwner: SELF_OWNER, limit: 20, preview: true };
    const result = await this.session.call('automation.runs', params, 30000, false) as AutomationRuns;
    return { runs: result.runs.filter(run => run.automationId === automationId), nextCursor: result.nextCursor };
  }

  async readRun(automationId: string, runId: string): Promise<AutomationRun | undefined> {
    const params: RunTarget = { automationId, runId, expectedOwner: SELF_OWNER };
    const reply = await this.session.call('automation.runs', params, 30000, false) as RunReply;
    return reply.run?.automationId === automationId && reply.run.id === runId ? reply.run : undefined;
  }
}

import { AgentTarget, chatPaneKey } from './AgentActivity';
import type { HostSession } from '../session/HostSession';

export type PushCapability = 'unsupported' | 'disabled' | 'misconfigured' | 'test-only' | 'ready';
export type PushOutcome = 'unverified' | 'accepted' | 'rejected' | 'unreachable';

interface PushStatusReply {
  orcanextHarmonyPushV1?: PushCapability;
}

interface PushStatusParams { probe: boolean }

interface PushRequest {
  op: string;
  token?: string;
  hint?: string;
}

interface WirePushTarget {
  worktreeId: string;
  paneKey?: string;
  sessionId?: string;
  epoch: string;
  sequence: number;
  time?: number;
}

export interface PushTarget extends AgentTarget {
  epoch: string;
  sequence: number;
  time?: number;
}

export interface PushReply {
  ok: boolean;
  reason?: string;
  outcome?: PushOutcome;
  providerCode?: string;
  target?: WirePushTarget;
}

export function pushHint(value: Object | undefined): string {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{22}$/.test(value) ? value : '';
}

function validText(value: string | undefined, limit: number): boolean {
  return typeof value === 'string' && value.length > 0 && value.length <= limit;
}

export function pushTarget(hostId: string, reply: PushReply): PushTarget | undefined {
  const target = reply.target;
  if (reply.ok !== true || !target || !validText(target.worktreeId, 1024) || !validText(target.epoch, 128) ||
    !Number.isSafeInteger(target.sequence) || target.sequence < 1) {
    return undefined;
  }
  const paneKey = validText(target.paneKey, 1024) ? target.paneKey! :
    validText(target.sessionId, 320) ? chatPaneKey(target.sessionId!) : '';
  const time = target.time;
  return paneKey ? {
    hostId, worktreeId: target.worktreeId, paneKey, epoch: target.epoch, sequence: target.sequence,
    time: time !== undefined && Number.isSafeInteger(time) && time > 0 ? time : undefined
  } : undefined;
}

export function supportsHarmonyPush(capability: PushCapability): boolean {
  return capability === 'ready' || capability === 'test-only';
}

export class HarmonyPushRpc {
  private capability: PushCapability = 'unsupported';
  private advertisedEpoch = -1;
  private readonly session: HostSession;

  constructor(session: HostSession) {
    this.session = session;
  }

  async discover(): Promise<PushCapability> {
    const epoch = this.session.connectionEpoch;
    this.advertisedEpoch = -1;
    const params: PushStatusParams = { probe: true };
    const status = await this.session.call('status.get', params, 5000, false) as PushStatusReply | undefined;
    if (epoch !== this.session.connectionEpoch || !status) {
      throw new Error('Push capability probe did not finish on the current connection');
    }
    const value = status.orcanextHarmonyPushV1;
    this.capability = value === 'ready' || value === 'test-only' || value === 'disabled' || value === 'misconfigured' ?
      value : 'unsupported';
    this.advertisedEpoch = epoch;
    return this.capability;
  }

  register(token: string): Promise<PushReply> {
    return this.request({ op: 'register', token }, 5000);
  }

  unregister(): Promise<PushReply> {
    return this.request({ op: 'unregister' }, 3000);
  }

  test(): Promise<PushReply> {
    return this.request({ op: 'test' }, 9000);
  }

  resolve(hint: string): Promise<PushReply> {
    return this.request({ op: 'resolve', hint }, 3000);
  }

  private async request(params: PushRequest, timeout: number): Promise<PushReply> {
    if (this.advertisedEpoch !== this.session.connectionEpoch || !supportsHarmonyPush(this.capability)) {
      return { ok: false, reason: 'unavailable' };
    }
    const reply = await this.session.call('notifications.orcaNextHarmonyPush', params, timeout, false) as PushReply;
    if (typeof reply?.ok !== 'boolean') {
      return { ok: false, reason: 'invalid-reply' };
    }
    return reply;
  }
}

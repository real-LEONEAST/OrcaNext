import type { HostSnapshot, OrcaClientService } from './OrcaClientService';
import { t } from '../ui/models/Localizer';
import { ConnectionState } from '../session/HostSession';
import {
  HarmonyPushRpc, PushCapability, PushReply, PushTarget, pushHint, pushTarget, supportsHarmonyPush
} from '../rpc/HarmonyPushRpc';
import type { PushPreference, PushSettings } from '../storage/HarmonyPushSettings';

type PushDevicePhase = 'permission' | 'device-config' | 'device-unsupported' | 'device-failed' | 'registered';
export type PushPhase = PushDevicePhase | 'checking' | 'offline' | 'unsupported' | 'disabled' | 'misconfigured' |
  'off' | 'host-failed' | 'accepted' | 'rejected' | 'unreachable' | 'removing';

export interface PushDeviceResult {
  phase: PushDevicePhase;
  token?: string;
}

export interface PushDevice {
  prepare(askPermission: boolean): Promise<PushDeviceResult>;
  watchToken(change: () => void): () => void;
}

export interface PushRow {
  hostId: string;
  name: string;
  phase: PushPhase;
  preference?: PushPreference;
  providerCode?: string;
  testOnly: boolean;
  busy: boolean;
  canEnable: boolean;
  canTest: boolean;
  online: boolean;
}

export interface PushLookup {
  target?: PushTarget;
  waiting: boolean;
}

export type PushSettingsState = 'loading' | 'ready' | 'failed';

class HostPushLink {
  readonly hostId: string;
  readonly deviceId: string;
  readonly rpc?: HarmonyPushRpc;
  readonly epoch: number;
  name: string;
  capability?: PushCapability;
  phase: PushPhase;
  providerCode?: string;
  registered = false;
  job?: Promise<void>;

  constructor(host: HostSnapshot, rpc?: HarmonyPushRpc) {
    this.hostId = host.profile.hostId;
    this.deviceId = host.profile.pairedDeviceId ?? '';
    this.name = host.profile.name;
    this.rpc = rpc;
    this.epoch = host.connectionEpoch;
    this.phase = rpc ? 'off' : 'offline';
  }
}

export class HarmonyPush {
  private readonly service: OrcaClientService;
  private readonly device: PushDevice;
  private readonly links = new Map<string, HostPushLink>();
  private readonly listeners = new Set<() => void>();
  private settings?: PushSettings;
  private stopHosts?: () => void;
  private stopTokens?: () => void;
  private preparing?: Promise<PushDeviceResult>;
  private inspecting = false;
  private stopped = false;
  settingsState: PushSettingsState = 'loading';

  constructor(service: OrcaClientService, device: PushDevice) {
    this.service = service;
    this.device = device;
  }

  async start(settings: Promise<PushSettings>): Promise<void> {
    try {
      this.settings = await settings;
      if (this.stopped) return;
      this.settingsState = 'ready';
      this.stopHosts = this.service.observeHosts(() => this.syncHosts());
    } catch {
      this.settingsState = 'failed';
      this.publish();
    }
  }

  stop(): void {
    this.stopped = true;
    this.stopHosts?.();
    this.stopTokens?.();
    this.links.clear();
    this.listeners.clear();
  }

  async deviceToken(): Promise<string> {
    const result = await this.device.prepare(false);
    return result.token ?? '';
  }

  observe(listener: () => void): () => void {
    this.listeners.add(listener);
    listener();
    return () => { this.listeners.delete(listener); };
  }

  rows(): PushRow[] {
    return Array.from(this.links.values()).map((link: HostPushLink): PushRow => {
      const choice = this.preference(link);
      return {
        hostId: link.hostId, name: link.name, phase: choice === 'removing' ? 'removing' : link.phase,
        preference: choice, busy: link.job !== undefined, online: link.rpc !== undefined,
        testOnly: link.capability === 'test-only', providerCode: link.providerCode,
        canEnable: !!link.capability && supportsHarmonyPush(link.capability),
        canTest: choice === 'enabled' && link.registered
      };
    });
  }

  inspect(): () => void {
    this.inspecting = true;
    this.refresh();
    return () => { this.inspecting = false; };
  }

  refresh(): void {
    this.links.forEach(link => {
      if (link.rpc && (this.inspecting || this.preference(link))) {
        this.run(link, () => this.syncLink(link));
      }
    });
  }

  async enable(hostId: string): Promise<void> {
    const link = this.links.get(hostId);
    if (!link || !link.rpc || !link.capability || !supportsHarmonyPush(link.capability) || !this.settings) return;
    await this.run(link, async () => {
      await this.settings!.set(hostId, link.deviceId, 'enabled');
      if (this.current(link)) await this.syncLink(link, true);
    });
  }

  async retry(hostId: string): Promise<void> {
    const link = this.links.get(hostId);
    if (link?.rpc) await this.run(link, () => this.syncLink(link, this.preference(link) === 'enabled'));
  }

  async disable(hostId: string): Promise<void> {
    const link = this.links.get(hostId);
    if (!link || !this.settings || !this.preference(link)) return;
    await this.run(link, async () => {
      await this.settings!.set(hostId, link.deviceId, 'removing');
      if (this.current(link) && link.rpc) await this.syncLink(link);
    });
  }

  async beforeRemoveHost(hostId: string): Promise<void> {
    const link = this.links.get(hostId);
    if (link?.job) await link.job;
    await this.disable(hostId);
  }

  async test(hostId: string): Promise<string> {
    const link = this.links.get(hostId);
    const rpc = link?.rpc;
    if (!link || !rpc || link.job || !link.registered || this.preference(link) !== 'enabled') {
      return t('push_register_first', '请先完成通知登记。');
    }
    let message: string = t('push_test_failed', '测试请求失败，请检查电脑连接。');
    await this.run(link, async () => {
      const reply = await rpc.test();
      if (!this.current(link)) return;
      if (reply.reason === 'rate-limited') {
        message = t('push_test_interval', '测试间隔至少 30 秒。');
        return;
      }
      if (reply.reason === 'unregistered') link.registered = false;
      this.applyReply(link, reply);
      if (reply.ok && reply.outcome === 'accepted') {
        message = t('push_test_accepted', '华为已受理测试，送达请查看系统通知。');
      } else if (reply.outcome === 'rejected') {
        message = t('push_test_rejected', '华为拒绝了测试请求。');
      } else if (reply.outcome === 'unreachable') {
        message = t('push_unreachable', '电脑暂时无法连接华为推送服务。');
      } else if (reply.reason === 'unregistered') {
        message = t('push_registration_expired', '电脑上的通知登记已失效，请重试登记。');
      }
    });
    return message;
  }

  async resolve(hint: string): Promise<PushLookup> {
    if (!pushHint(hint)) return { waiting: false };
    if (this.settingsState === 'loading') return { waiting: true };
    const links = Array.from(this.links.values()).filter(link => this.preference(link) === 'enabled');
    const results = await Promise.all(links.map(async (link: HostPushLink): Promise<PushLookup> => {
      const rpc = link.rpc;
      if (!rpc || link.job || !link.capability) return { waiting: true };
      if (!supportsHarmonyPush(link.capability)) return { waiting: false };
      try {
        const response = await rpc.resolve(hint);
        if (!this.current(link)) return { waiting: true };
        return { target: pushTarget(link.hostId, response), waiting: response.reason === 'unavailable' };
      } catch {
        return { waiting: true };
      }
    }));
    return { target: results.find(result => !!result.target)?.target, waiting: results.some(result => result.waiting) };
  }

  private syncHosts(): void {
    const snapshots = this.service.listHostSnapshots();
    const saved = new Set(snapshots.map(host => host.profile.hostId));
    this.links.forEach((link, id) => {
      if (!saved.has(id)) {
        this.links.delete(id);
        if (this.preference(link)) this.settings?.set(id, link.deviceId).catch(() => {});
      }
    });
    snapshots.forEach(host => {
      const id = host.profile.hostId;
      const rpc = host.state === ConnectionState.Connected ? this.service.harmonyPushFor(id) : undefined;
      const prior = this.links.get(id);
      if (prior && prior.rpc === rpc && prior.epoch === host.connectionEpoch && prior.deviceId === (host.profile.pairedDeviceId ?? '')) {
        prior.name = host.profile.name;
      } else {
        const link = new HostPushLink(host, rpc);
        this.links.set(id, link);
        if (rpc && (this.inspecting || this.preference(link))) this.run(link, () => this.syncLink(link));
      }
    });
    this.publish();
  }

  private preference(link: HostPushLink): PushPreference | undefined {
    return this.settings?.get(link.hostId, link.deviceId);
  }

  private current(link: HostPushLink): boolean {
    return !this.stopped && this.links.get(link.hostId) === link;
  }

  private run(link: HostPushLink, work: () => Promise<void>): Promise<void> {
    if (link.job) return link.job;
    link.job = Promise.resolve().then(work).catch(() => {
      if (this.current(link)) link.phase = 'host-failed';
    }).finally(() => {
      link.job = undefined;
      this.publish();
    });
    this.publish();
    return link.job;
  }

  private async syncLink(link: HostPushLink, askPermission: boolean = false): Promise<void> {
    const rpc = link.rpc;
    if (!rpc || !this.current(link)) return;
    link.phase = 'checking';
    link.registered = false;
    link.providerCode = undefined;
    const capability = await rpc.discover();
    if (!this.current(link)) return;
    link.capability = capability;
    if (!supportsHarmonyPush(capability)) {
      if (capability === 'disabled' || capability === 'misconfigured' || capability === 'unsupported') {
        link.phase = capability;
      }
      return;
    }
    const choice = this.preference(link);
    if (choice === 'removing') {
      const reply = await rpc.unregister();
      if (reply.ok && this.current(link)) {
        await this.settings!.set(link.hostId, link.deviceId);
        link.phase = 'off';
      }
      return;
    }
    if (!choice) {
      link.phase = 'off';
      return;
    }
    const device = await this.prepare(askPermission);
    if (!this.current(link)) return;
    if (!device.token) {
      link.phase = device.phase;
      return;
    }
    const reply = await rpc.register(device.token);
    if (this.current(link)) {
      link.registered = reply.ok;
      this.applyReply(link, reply);
    }
  }

  private prepare(askPermission: boolean): Promise<PushDeviceResult> {
    if (!this.stopTokens) {
      this.stopTokens = this.device.watchToken(() => {
        this.links.forEach(link => {
          if (link.rpc && this.preference(link) === 'enabled') {
            const refresh = (): void => { if (this.current(link)) this.run(link, () => this.syncLink(link)); };
            if (link.job) link.job.then(refresh);
            else refresh();
          }
        });
      });
    }
    const existing = this.preparing;
    if (existing) {
      return askPermission ? existing.then(result => result.phase === 'permission' ? this.prepare(true) : result) : existing;
    }
    this.preparing = this.device.prepare(askPermission).finally(() => { this.preparing = undefined; });
    return this.preparing;
  }

  private applyReply(link: HostPushLink, reply: PushReply): void {
    link.providerCode = typeof reply.providerCode === 'string' && /^[0-9]{3,8}$/.test(reply.providerCode) ? reply.providerCode : undefined;
    if (reply.outcome === 'accepted' || reply.outcome === 'rejected' || reply.outcome === 'unreachable') {
      link.phase = reply.outcome;
    } else {
      link.phase = reply.ok ? 'registered' : 'host-failed';
    }
  }

  private publish(): void {
    this.listeners.forEach(listener => listener());
  }
}

export function pushPhaseLabel(phase: PushPhase): string {
  switch (phase) {
    case 'checking': return t('push_checking', '正在检查');
    case 'offline': return t('push_offline', '等待电脑连接');
    case 'unsupported': return t('push_unsupported', '电脑未安装兼容适配');
    case 'disabled': return t('push_disabled', '电脑未启用适配');
    case 'misconfigured': return t('push_misconfigured', '电脑的华为配置不可用');
    case 'permission': return t('push_permission', '需要系统通知权限');
    case 'device-config': return t('push_device_config', '当前应用签名或 Push Kit 权益未配置');
    case 'device-unsupported': return t('push_device_unsupported', '当前设备不支持 Push Kit');
    case 'device-failed': return t('push_device_failed', '无法获取系统推送 Token');
    case 'host-failed': return t('push_host_failed', '电脑未确认请求');
    case 'registered': return t('push_registered', '已登记 · 等待发送验证');
    case 'accepted': return t('push_accepted', '最近的请求已由华为受理');
    case 'rejected': return t('push_rejected', '华为拒绝最近的发送请求');
    case 'unreachable': return t('push_unreachable', '电脑无法连接华为推送服务');
    case 'removing': return t('push_removing', '等待电脑确认关闭');
    default: return t('push_off', '未开启');
  }
}

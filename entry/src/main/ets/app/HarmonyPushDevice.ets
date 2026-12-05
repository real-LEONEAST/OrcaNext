import { UIAbility } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { pushService } from '@kit.PushKit';
import type { PushDevice, PushDeviceResult } from './HarmonyPush';

export class HarmonyPushDevice implements PushDevice {
  private readonly ability: UIAbility;
  private tokenValue = '';
  private lastRead = 0;
  private receivedUpdates = 0;

  constructor(ability: UIAbility) {
    this.ability = ability;
  }

  watchToken(change: () => void): () => void {
    const update = (token: string): void => {
      if (token && token !== this.tokenValue) {
        this.receivedUpdates++;
        this.tokenValue = token;
        this.lastRead = Date.now();
        change();
      }
    };
    try {
      pushService.on('tokenUpdate', this.ability, update);
      return () => {
        try { pushService.off('tokenUpdate', update); } catch { /* Prior API levels provide getToken only. */ }
      };
    } catch {
      return () => {};
    }
  }

  async prepare(askPermission: boolean): Promise<PushDeviceResult> {
    try {
      if (!canIUse('SystemCapability.Push.PushService')) return { phase: 'device-unsupported' };
      let allowed = await notificationManager.isNotificationEnabled();
      if (!allowed && askPermission) {
        await notificationManager.requestEnableNotification(this.ability.context).catch(() => {});
        allowed = await notificationManager.isNotificationEnabled();
      }
      if (!allowed) return { phase: 'permission' };
      if (!this.tokenValue || Date.now() - this.lastRead >= 60 * 60 * 1000) {
        const revision = this.receivedUpdates;
        const token = await pushService.getToken();
        if (revision === this.receivedUpdates) this.tokenValue = token;
        this.lastRead = Date.now();
      }
      return this.tokenValue ? { phase: 'registered', token: this.tokenValue } : { phase: 'device-failed' };
    } catch (error) {
      const code = (error as BusinessError).code;
      if (code === 1000900010 || code === 1000900012) return { phase: 'device-config' };
      if (code === 1000900013 || code === 1000900014) return { phase: 'device-unsupported' };
      return { phase: 'device-failed' };
    }
  }
}

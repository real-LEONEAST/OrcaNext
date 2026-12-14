import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentNotice } from '../rpc/AgentActivity';
import { AgentNotifyTarget, agentNotifyId, encodeAgentNotifyTarget } from './AgentNotifyHint';

const STORE_NAME = 'orcanext-agent-notify';
const ENABLED_KEY = 'systemNotifications';
const DOMAIN = 0x0000;
const TAG = 'OrcaNext';

export class AgentNotify {
  private readonly context: common.UIAbilityContext;
  private readonly prefs: preferences.Preferences;
  private enabledValue: boolean;
  private badgeValue = -1;
  private badgePending: Promise<void> = Promise.resolve();
  private asked = false;

  private constructor(context: common.UIAbilityContext, prefs: preferences.Preferences, enabled: boolean) {
    this.context = context;
    this.prefs = prefs;
    this.enabledValue = enabled;
  }

  static async open(context: common.UIAbilityContext): Promise<AgentNotify> {
    const prefs = await preferences.getPreferences(context, STORE_NAME);
    const stored = await prefs.get(ENABLED_KEY, true);
    return new AgentNotify(context, prefs, stored === true);
  }

  enabled(): boolean {
    return this.enabledValue;
  }

  async setEnabled(value: boolean): Promise<boolean> {
    if (value && !(await this.permissionGranted())) {
      await notificationManager.requestEnableNotification(this.context).catch(() => {});
      if (!(await this.permissionGranted())) {
        return false;
      }
    }
    await this.prefs.put(ENABLED_KEY, value);
    await this.prefs.flush();
    this.enabledValue = value;
    if (!value) {
      await this.clear();
    }
    return true;
  }

  async permissionGranted(): Promise<boolean> {
    try {
      return await notificationManager.isNotificationEnabled();
    } catch {
      return false;
    }
  }

  async requestPermissionOnce(): Promise<void> {
    if (this.asked || !this.enabledValue) {
      return;
    }
    this.asked = true;
    if (await this.permissionGranted()) {
      return;
    }
    await notificationManager.requestEnableNotification(this.context).catch(() => {});
  }

  async post(notice: AgentNotice): Promise<void> {
    if (!this.enabledValue) {
      return;
    }
    const id = agentNotifyId(notice);
    const hint = encodeAgentNotifyTarget(notice);
    try {
      const agent = await this.agentFor(id, hint);
      const request: notificationManager.NotificationRequest = {
        id,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: 'Agent 需要你处理', text: '打开 OrcaNext 查看并处理。' }
        },
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        wantAgent: agent,
        tapDismissed: true
      };
      await notificationManager.publish(request);
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'Unable to show agent notification (%{public}d)', err.code);
    }
  }

  cancel(target: AgentNotifyTarget): void {
    notificationManager.cancel(agentNotifyId(target)).catch((error: BusinessError) => {
      hilog.debug(DOMAIN, TAG, 'Notification already cleared (%{public}d)', error.code);
    });
  }

  setBadge(count: number): Promise<void> {
    const next = Math.max(0, Math.floor(Number.isFinite(count) ? count : 0));
    if (next === this.badgeValue) {
      return this.badgePending;
    }
    this.badgeValue = next;
    this.badgePending = this.badgePending.then(() => notificationManager.setBadgeNumber(next))
      .catch((error: BusinessError) => {
        hilog.debug(DOMAIN, TAG, 'Unable to set badge (%{public}d)', error.code);
      });
    return this.badgePending;
  }

  async clear(): Promise<void> {
    this.badgeValue = 0;
    await notificationManager.cancelAll().catch(() => {});
    await notificationManager.setBadgeNumber(0).catch(() => {});
  }

  private async agentFor(id: number, hint: string): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName: this.context.abilityInfo.bundleName,
        abilityName: this.context.abilityInfo.name,
        parameters: { 'orcanextAgent': hint }
      }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: id,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }
}

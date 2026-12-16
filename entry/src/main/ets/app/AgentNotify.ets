import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentNotice } from '../rpc/AgentActivity';
import { AgentNotifyTarget, agentNotifyId, encodeAgentNotifyTarget } from './AgentNotifyHint';
import { t } from '../ui/models/Localizer';

const STORE_NAME = 'orcanext-agent-notify';
const ENABLED_KEY = 'systemNotifications';
const PERMISSION_ASKED_KEY = 'permissionAsked';
const STATUS_NOTIFICATION_ID = 7001;
const DOMAIN = 0x0000;
const TAG = 'OrcaNext';

export class AgentNotify {
  private readonly context: common.UIAbilityContext;
  private readonly prefs: preferences.Preferences;
  private enabledValue: boolean;
  private desiredBadge = -1;
  private appliedBadge = -1;
  private badgePending: Promise<void> = Promise.resolve();
  private asked: boolean;
  private asking = false;

  private constructor(context: common.UIAbilityContext, prefs: preferences.Preferences, enabled: boolean,
    asked: boolean) {
    this.context = context;
    this.prefs = prefs;
    this.enabledValue = enabled;
    this.asked = asked;
  }

  static async open(context: common.UIAbilityContext): Promise<AgentNotify> {
    const prefs = await preferences.getPreferences(context, STORE_NAME);
    const stored = await prefs.get(ENABLED_KEY, true);
    const asked = await prefs.get(PERMISSION_ASKED_KEY, false);
    return new AgentNotify(context, prefs, stored === true, asked === true);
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
    } else if (this.desiredBadge >= 0) {
      await this.applyBadge(this.desiredBadge);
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

  // Both the host list and the notifier are initialized asynchronously, so callers may
  // reach this before either exists. The request is deferred until both are ready, then
  // recorded so later foregrounds or host changes never prompt the user again.
  async requestPermissionOnce(hasHosts: boolean): Promise<void> {
    if (this.asked || this.asking || !hasHosts || !this.enabledValue) {
      return;
    }
    this.asking = true;
    try {
      if (await this.permissionGranted()) {
        return;
      }
      this.asked = true;
      await this.prefs.put(PERMISSION_ASKED_KEY, true);
      await this.prefs.flush();
      await notificationManager.requestEnableNotification(this.context).catch(() => {});
    } finally {
      this.asking = false;
    }
  }

  async syncStatus(running: number, pending: number, target?: AgentNotifyTarget): Promise<void> {
    if (!this.enabledValue || running + pending === 0) {
      await notificationManager.cancel(STATUS_NOTIFICATION_ID).catch(() => {});
      return;
    }
    const title = pending > 0 ? t('push_status_pending', 'Agent 需要你处理') :
      t('push_status_running', 'Agent 正在运行');
    const text = pending > 0 ?
      pending + ' ' + t('push_status_pending_label', '待处理') + ' · ' +
        running + ' ' + t('push_status_running_label', '运行中') :
      running + ' ' + t('push_status_running_label', '运行中');
    try {
      const agent = await this.agentFor(STATUS_NOTIFICATION_ID,
        target ? encodeAgentNotifyTarget(target) : '');
      const request: notificationManager.NotificationRequest = {
        id: STATUS_NOTIFICATION_ID,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title, text, additionalText: t('push_status_open', '打开 OrcaNext 查看进度') }
        },
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        wantAgent: agent,
        isOngoing: true,
        tapDismissed: false
      };
      await notificationManager.publish(request);
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'Unable to show status notification (%{public}d)', err.code);
    }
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
    if (next === this.desiredBadge) {
      return this.badgePending;
    }
    this.desiredBadge = next;
    if (!this.enabledValue) {
      return this.badgePending;
    }
    return this.applyBadge(next);
  }

  private applyBadge(next: number): Promise<void> {
    if (!this.enabledValue || next === this.appliedBadge) {
      return this.badgePending;
    }
    this.badgePending = this.badgePending.then(async () => {
      if (!this.enabledValue || next === this.appliedBadge) {
        return;
      }
      try {
        await notificationManager.setBadgeNumber(next);
        this.appliedBadge = next;
      } catch (error) {
        const err = error as BusinessError;
        hilog.debug(DOMAIN, TAG, 'Unable to set badge (%{public}d)', err.code);
      }
    });
    return this.badgePending;
  }

  async clear(): Promise<void> {
    await notificationManager.cancel(STATUS_NOTIFICATION_ID).catch(() => {});
    await notificationManager.cancelAll().catch(() => {});
    this.badgePending = this.badgePending.then(async () => {
      try {
        await notificationManager.setBadgeNumber(0);
        this.appliedBadge = 0;
      } catch (error) {
        const err = error as BusinessError;
        hilog.debug(DOMAIN, TAG, 'Unable to clear badge (%{public}d)', err.code);
      }
    });
    await this.badgePending;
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

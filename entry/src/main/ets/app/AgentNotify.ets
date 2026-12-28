import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { AgentTarget } from '../rpc/AgentActivity';
import {
  AgentAlert, AgentNotifyTarget, agentNotifyId, encodeAgentNotifyTarget, requiresOwnerAction, STATUS_NOTIFICATION_ID
} from './AgentNotifyHint';
import { t } from '../ui/models/Localizer';

const STORE_NAME = 'orcanext-agent-notify';
const ENABLED_KEY = 'systemNotifications';
const PERMISSION_ASKED_KEY = 'permissionAsked';
const SILENT_MIGRATED_KEY = 'silentStatusMigrated';
const DOMAIN = 0x0000;
const TAG = 'OrcaNext';

interface StatusNotice {
  target: string;
  title: string;
  text: string;
  additional: string;
  signature: string;
}

export class AgentNotify {
  private readonly context: common.UIAbilityContext;
  private readonly prefs: preferences.Preferences;
  private enabledValue: boolean;
  private asked: boolean;
  private asking = false;
  private migratedSilent: boolean;
  private statusRevision = 0;
  private statusHandledRevision = 0;
  private statusDesired?: StatusNotice = undefined;
  private statusSignature = '';
  private statusPump: Promise<boolean> | undefined = undefined;
  // A reservation also covers the interval between creating a WantAgent and publishing it.
  private readonly eventIds = new Map<number, string>();

  private constructor(context: common.UIAbilityContext, prefs: preferences.Preferences, enabled: boolean,
    asked: boolean, migrated: boolean) {
    this.context = context;
    this.prefs = prefs;
    this.enabledValue = enabled;
    this.asked = asked;
    this.migratedSilent = migrated;
  }

  static async open(context: common.UIAbilityContext): Promise<AgentNotify> {
    const prefs = await preferences.getPreferences(context, STORE_NAME);
    const stored = await prefs.get(ENABLED_KEY, true);
    const asked = await prefs.get(PERMISSION_ASKED_KEY, false);
    let migrated = false;
    try {
      migrated = (await prefs.get(SILENT_MIGRATED_KEY, false)) === true;
    } catch {
      migrated = false;
    }
    const notify = new AgentNotify(context, prefs, stored === true, asked === true, migrated);
    try {
      // Notifications can outlive this ability. Reserve legacy IDs too, even without a key.
      const active = await notificationManager.getActiveNotifications();
      for (const item of active) {
        if (item.id && item.id !== STATUS_NOTIFICATION_ID) {
          const key = item.extraInfo?.['orcaEvent'] as string | undefined;
          notify.eventIds.set(item.id, key ?? '');
        }
      }
    } catch {
      // A system service failure must not prevent the app or its settings from opening.
    }
    return notify;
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
      this.resetStatusTracking();
      // Only an explicit opt-out clears the whole notification center for this app.
      this.eventIds.clear();
      await notificationManager.cancelAll().catch(() => {});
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

  async syncStatus(running: number, pending: number, target?: AgentTarget): Promise<void> {
    this.statusRevision++;
    if (!this.enabledValue || running + pending === 0) {
      this.statusDesired = undefined;
    } else {
      const targetCode = target ? encodeAgentNotifyTarget(target) : '';
      const title = pending > 0 ? t('push_status_pending', 'Agent 需要你处理') :
        t('push_status_running', 'Agent 正在运行');
      const text = pending > 0 ?
        pending + ' ' + t('push_status_pending_label', '待处理') + ' · ' +
          running + ' ' + t('push_status_running_label', '运行中') :
        running + ' ' + t('push_status_running_label', '运行中');
      const additional = t('push_status_open', '打开 OrcaNext 查看进度');
      const signature = JSON.stringify([running, pending, targetCode, title, text, additional]);
      const notice: StatusNotice = { target: targetCode, title, text, additional, signature };
      this.statusDesired = notice;
    }
    await this.driveStatus();
  }

  private reserveId(notice: AgentAlert): number {
    for (const entry of this.eventIds) {
      if (entry[1] === notice.key) return entry[0];
    }
    let id = agentNotifyId(notice);
    while (id === STATUS_NOTIFICATION_ID || this.eventIds.has(id)) {
      id = id === 2147483647 ? 1 : id + 1;
    }
    this.eventIds.set(id, notice.key);
    return id;
  }

  async post(notice: AgentAlert): Promise<void> {
    if (!this.enabledValue) {
      return;
    }
    const id = this.reserveId(notice);
    const hint = encodeAgentNotifyTarget(notice, notice.key);
    const important = requiresOwnerAction(notice);
    try {
      const agent = await this.agentFor(id, hint);
      if (!this.enabledValue || this.eventIds.get(id) !== notice.key) {
        return;
      }
      const request: notificationManager.NotificationRequest = {
        id,
        extraInfo: { 'orcaEvent': notice.key },
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: important ? t('push_status_pending', 'Agent 需要你处理') : t('nav_activity', '动态'),
            text: t('push_status_open', '打开 OrcaNext 查看进度')
          }
        },
        // The system creates missing slots on first publish. Respect existing user settings.
        notificationSlotType: important ? notificationManager.SlotType.SERVICE_INFORMATION :
          notificationManager.SlotType.CONTENT_INFORMATION,
        wantAgent: agent,
        isAlertOnce: true,
        // Independent entries, no group or expiry. A tap removes only this delivery.
        tapDismissed: true
      };
      await notificationManager.publish(request);
      if (!this.enabledValue || !this.eventIds.has(id)) {
        await notificationManager.cancel(id).catch(() => {});
      }
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'Unable to show agent notification (%{public}d)', err.code);
    }
  }

  cancel(target: AgentNotifyTarget): void {
    if (!target.key) return;
    for (const entry of this.eventIds) {
      if (entry[1] !== target.key) continue;
      this.eventIds.delete(entry[0]);
      notificationManager.cancel(entry[0]).catch((error: BusinessError) => {
        hilog.debug(DOMAIN, TAG, 'Notification already cleared (%{public}d)', error.code);
      });
      return;
    }
  }

  private resetStatusTracking(): void {
    this.statusRevision++;
    this.statusDesired = undefined;
    this.statusSignature = '';
  }

  private async driveStatus(): Promise<void> {
    while (true) {
      if (this.statusPump) {
        await this.statusPump;
        continue;
      }
      if (this.statusHandledRevision === this.statusRevision) {
        return;
      }
      const pump = this.runStatusPump();
      this.statusPump = pump;
      let handled = false;
      try {
        handled = await pump;
      } finally {
        if (this.statusPump === pump) {
          this.statusPump = undefined;
        }
      }
      if (this.statusHandledRevision === this.statusRevision) {
        return;
      }
      if (!handled) {
        return;
      }
    }
  }

  private async runStatusPump(): Promise<boolean> {
    while (true) {
      const desired = this.statusDesired;
      if (!desired) {
        this.statusSignature = '';
        if (!this.migratedSilent) {
          await this.migrateSilentStatus();
          if (!this.statusDesired) {
            this.statusHandledRevision = this.statusRevision;
            return true;
          }
          continue;
        }
        await notificationManager.cancel(STATUS_NOTIFICATION_ID).catch(() => {});
        if (!this.statusDesired) {
          this.statusHandledRevision = this.statusRevision;
          return true;
        }
        continue;
      }
      if (!this.migratedSilent) {
        await this.migrateSilentStatus();
        continue;
      }
      if (this.statusDesired !== desired) {
        continue;
      }
      if (desired.signature === this.statusSignature) {
        this.statusHandledRevision = this.statusRevision;
        return true;
      }
      try {
        if (!(await this.publishStatus(desired))) {
          return false;
        }
      } catch (error) {
        const err = error as BusinessError;
        hilog.debug(DOMAIN, TAG, 'Unable to show status notification (%{public}d)', err.code);
        return false;
      }
      const latest = this.statusDesired;
      if (!latest) {
        this.statusSignature = '';
        await notificationManager.cancel(STATUS_NOTIFICATION_ID).catch(() => {});
        if (!this.statusDesired) {
          this.statusHandledRevision = this.statusRevision;
          return true;
        }
        continue;
      }
      if (latest.signature !== desired.signature) {
        this.statusSignature = desired.signature;
        continue;
      }
      this.statusSignature = desired.signature;
      this.statusHandledRevision = this.statusRevision;
      return true;
    }
  }

  private async migrateSilentStatus(): Promise<void> {
    if (this.migratedSilent) {
      return;
    }
    this.migratedSilent = true;
    await notificationManager.cancel(STATUS_NOTIFICATION_ID).catch(() => {});
    try {
      await this.prefs.put(SILENT_MIGRATED_KEY, true);
      await this.prefs.flush();
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'Unable to persist notification migration (%{public}d)', err.code);
    }
  }

  private async publishStatus(status: StatusNotice): Promise<boolean> {
    const agent = await this.agentFor(STATUS_NOTIFICATION_ID, status.target);
    const request: notificationManager.NotificationRequest = {
      id: STATUS_NOTIFICATION_ID,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: status.title, text: status.text, additionalText: status.additional }
      },
      notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
      wantAgent: agent,
      isAlertOnce: true,
      isOngoing: true,
      tapDismissed: false
    };
    try {
      await notificationManager.publish(request);
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'Unable to show status notification (%{public}d)', err.code);
      return false;
    }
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

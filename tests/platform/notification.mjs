export const notificationManager = {
  enabled: true,
  permissionRequests: 0,
  badgeCalls: [],
  published: [],
  cancelled: [],
  cancelAllCalls: 0,
  async isNotificationEnabled() {
    return notificationManager.enabled;
  },
  async requestEnableNotification() {
    notificationManager.permissionRequests++;
  },
  async setBadgeNumber(value) {
    notificationManager.badgeCalls.push(value);
  },
  async cancelAll() {
    notificationManager.cancelAllCalls++;
  },
  async cancel(id) {
    notificationManager.cancelled.push(id);
  },
  async publish(request) {
    notificationManager.published.push(request);
  },
  ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 0 },
  SlotType: { SERVICE_INFORMATION: 0 }
};

export function resetNotifications() {
  notificationManager.enabled = true;
  notificationManager.permissionRequests = 0;
  notificationManager.badgeCalls.length = 0;
  notificationManager.published.length = 0;
  notificationManager.cancelled.length = 0;
  notificationManager.cancelAllCalls = 0;
}

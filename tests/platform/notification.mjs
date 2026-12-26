export const notificationManager = {
  enabled: true,
  permissionRequests: 0,
  published: [],
  cancelled: [],
  cancelAllCalls: 0,
  events: [],
  publishHook: undefined,
  async isNotificationEnabled() {
    return notificationManager.enabled;
  },
  async requestEnableNotification() {
    notificationManager.permissionRequests++;
  },
  async cancelAll() {
    notificationManager.cancelAllCalls++;
    notificationManager.events.push({ type: 'cancelAll' });
  },
  async cancel(id) {
    notificationManager.cancelled.push(id);
    notificationManager.events.push({ type: 'cancel', id });
  },
  async publish(request) {
    if (notificationManager.publishHook) {
      await notificationManager.publishHook(request);
    }
    notificationManager.published.push(request);
    notificationManager.events.push({ type: 'publish', id: request.id, request });
  },
  ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 0 },
  SlotType: { UNKNOWN_TYPE: 0, SOCIAL_COMMUNICATION: 1, SERVICE_INFORMATION: 2, CONTENT_INFORMATION: 3 }
};

export function resetNotifications() {
  notificationManager.enabled = true;
  notificationManager.permissionRequests = 0;
  notificationManager.published.length = 0;
  notificationManager.cancelled.length = 0;
  notificationManager.cancelAllCalls = 0;
  notificationManager.events.length = 0;
  notificationManager.publishHook = undefined;
}

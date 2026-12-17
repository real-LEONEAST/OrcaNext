export const liveViewManager = {
  enabled: true,
  startCalls: [],
  updateCalls: [],
  stopCalls: [],
  startCode: 0,
  async isLiveViewEnabled() {
    return liveViewManager.enabled;
  },
  async startLiveView(liveView) {
    liveViewManager.startCalls.push(liveView);
    if (liveViewManager.startCode) {
      throw { code: liveViewManager.startCode, message: 'live view rejected' };
    }
    return { resultCode: 0, message: 'ok' };
  },
  async updateLiveView(liveView) {
    liveViewManager.updateCalls.push(liveView);
    return { resultCode: 0, message: 'ok' };
  },
  async stopLiveView(liveView) {
    liveViewManager.stopCalls.push(liveView);
    return { resultCode: 0, message: 'ok' };
  },
  LayoutType: {
    LAYOUT_TYPE_DEFAULT: -1,
    LAYOUT_TYPE_PROGRESS: 3,
    LAYOUT_TYPE_PICKUP: 4,
    LAYOUT_TYPE_FLIGHT: 5,
    LAYOUT_TYPE_SCORE: 7,
    LAYOUT_TYPE_NAVIGATION: 8,
    LAYOUT_TYPE_CUSTOM: 100
  },
  CapsuleType: { CAPSULE_TYPE_TEXT: 1, CAPSULE_TYPE_TIMER: 2, CAPSULE_TYPE_PROGRESS: 3 },
  LineType: { LINE_TYPE_DOTTED_LINE: 0, LINE_TYPE_NORMAL_SOLID_LINE: 1, LINE_TYPE_THICK_SOLID_LINE: 2 },
  ExtensionType: { EXTENSION_TYPE_DEFAULT: 0, EXTENSION_TYPE_COMMON_TEXT: 1 }
};

export function resetLiveView() {
  liveViewManager.enabled = true;
  liveViewManager.startCalls.length = 0;
  liveViewManager.updateCalls.length = 0;
  liveViewManager.stopCalls.length = 0;
  liveViewManager.startCode = 0;
}

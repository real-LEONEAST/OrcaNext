export const userAuth = {
  UserAuthType: { PIN: 1, FACE: 2, FINGERPRINT: 4 },
  AuthTrustLevel: { ATL1: 10000, ATL2: 20000, ATL3: 30000, ATL4: 40000 },
  UserAuthResultCode: { SUCCESS: 12500000, FAIL: 12500001, CANCELED: 12500004 },
  calls: [],
  nextResult: 12500000,
  getUserAuthInstance(authParam, widgetParam) {
    const instance = {
      callback: undefined,
      on(_type, callback) { instance.callback = callback; },
      off(_type) { instance.callback = undefined; },
      start() {
        userAuth.calls.push({ authParam, widgetParam });
        setTimeout(() => instance.callback?.onResult({ result: userAuth.nextResult }), 0);
      }
    };
    return instance;
  }
};

export function resetUserAuth() {
  userAuth.calls.length = 0;
  userAuth.nextResult = userAuth.UserAuthResultCode.SUCCESS;
}

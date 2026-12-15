import { userAuth } from '@kit.UserAuthenticationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SecurityPreferences } from './SecurityPreferences';

const DOMAIN = 0x0000;
const TAG = 'OrcaNext';

// The lock only gates the UI; credentials and cached chat data keep their existing protection.
export class AppLock {
  private readonly prefs: SecurityPreferences;
  private locked = false;
  private authenticating = false;

  private constructor(prefs: SecurityPreferences) {
    this.prefs = prefs;
    // A fresh process always starts locked when the switch is on.
    this.locked = prefs.appLockEnabled();
  }

  static open(prefs: SecurityPreferences): AppLock {
    return new AppLock(prefs);
  }

  enabled(): boolean {
    return this.prefs.appLockEnabled();
  }

  isLocked(): boolean {
    return this.enabled() && this.locked;
  }

  // Called when the app leaves the foreground. The next visit needs a fresh check.
  background(): void {
    if (this.enabled()) {
      this.locked = true;
    }
  }

  // Turning the lock off needs no check; turning it on proves the user can pass it first.
  async setEnabled(enabled: boolean): Promise<boolean> {
    if (!enabled) {
      await this.prefs.setAppLock(false);
      this.locked = false;
      return true;
    }
    if (this.enabled()) {
      return true;
    }
    const passed = await this.authenticate('开启 OrcaNext 应用锁');
    hilog.info(DOMAIN, TAG, 'App lock enable passed=%{public}s', passed ? 'yes' : 'no');
    if (passed) {
      await this.prefs.setAppLock(true);
      hilog.info(DOMAIN, TAG, 'App lock stored=%{public}s', this.prefs.appLockEnabled() ? 'yes' : 'no');
    }
    return passed;
  }

  async unlock(): Promise<boolean> {
    if (!this.enabled()) {
      this.locked = false;
      return true;
    }
    const passed = await this.authenticate('解锁 OrcaNext');
    if (passed) {
      this.locked = false;
    }
    return passed;
  }

  private authenticate(title: string): Promise<boolean> {
    if (this.authenticating) {
      return Promise.resolve(false);
    }
    this.authenticating = true;
    return new Promise<boolean>((resolve: (value: boolean) => void) => {
      let settled = false;
      let instance: userAuth.UserAuthInstance | undefined = undefined;
      const finish = (value: boolean): void => {
        if (settled) {
          return;
        }
        settled = true;
        this.authenticating = false;
        try {
          instance?.off('result');
        } catch {
          // The instance may already be released by the system.
        }
        resolve(value);
      };
      const challenge = new Uint8Array(32);
      for (let index = 0; index < challenge.length; index++) {
        challenge[index] = Math.floor(Math.random() * 256);
      }
      const authParam: userAuth.AuthParam = {
        challenge,
        authType: [userAuth.UserAuthType.PIN, userAuth.UserAuthType.FACE, userAuth.UserAuthType.FINGERPRINT],
        authTrustLevel: userAuth.AuthTrustLevel.ATL2
      };
      const widgetParam: userAuth.WidgetParam = { title };
      try {
        instance = userAuth.getUserAuthInstance(authParam, widgetParam);
        instance.on('result', {
          onResult: (result: userAuth.UserAuthResult) => {
            hilog.info(DOMAIN, TAG, 'App lock auth result %{public}d', result.result);
            finish(result.result === userAuth.UserAuthResultCode.SUCCESS);
          }
        });
        instance.start();
      } catch (error) {
        const err = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'Unable to authenticate for the app lock (%{public}d)', err.code);
        finish(false);
      }
    });
  }
}

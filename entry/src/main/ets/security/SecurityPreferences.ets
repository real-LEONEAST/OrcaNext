import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

// Bump when the privacy text changes so the consent screen is shown again.
export const PRIVACY_VERSION = 1;

const STORE = 'orcanext-security';
const PRIVACY_KEY = 'privacyVersion';
const APP_LOCK_KEY = 'appLock';
const DIAGNOSTICS_KEY = 'diagnostics';

// All local privacy switches live in one store so the startup path reads them once.
export class SecurityPreferences {
  private readonly prefs: preferences.Preferences;
  private privacyVersion: number;
  private appLock: boolean;
  private diagnostics: boolean;
  private pending: Promise<void> = Promise.resolve();

  private constructor(prefs: preferences.Preferences, privacyVersion: number, appLock: boolean, diagnostics: boolean) {
    this.prefs = prefs;
    this.privacyVersion = privacyVersion;
    this.appLock = appLock;
    this.diagnostics = diagnostics;
  }

  static async open(context: common.UIAbilityContext): Promise<SecurityPreferences> {
    const prefs = await preferences.getPreferences(context, STORE);
    const storedPrivacy = await prefs.get(PRIVACY_KEY, 0);
    const storedLock = await prefs.get(APP_LOCK_KEY, false);
    const storedDiagnostics = await prefs.get(DIAGNOSTICS_KEY, false);
    return new SecurityPreferences(prefs,
      typeof storedPrivacy === 'number' && Number.isSafeInteger(storedPrivacy) ? storedPrivacy : 0,
      storedLock === true, storedDiagnostics === true);
  }

  privacyAccepted(): boolean {
    return this.privacyVersion >= PRIVACY_VERSION;
  }

  acceptPrivacy(): Promise<void> {
    return this.write(PRIVACY_KEY, PRIVACY_VERSION, () => {
      this.privacyVersion = PRIVACY_VERSION;
    });
  }

  appLockEnabled(): boolean {
    return this.appLock;
  }

  setAppLock(enabled: boolean): Promise<void> {
    return this.write(APP_LOCK_KEY, enabled, () => {
      this.appLock = enabled;
    });
  }

  diagnosticsEnabled(): boolean {
    return this.diagnostics;
  }

  setDiagnostics(enabled: boolean): Promise<void> {
    return this.write(DIAGNOSTICS_KEY, enabled, () => {
      this.diagnostics = enabled;
    });
  }

  private write(key: string, value: preferences.ValueType, apply: () => void): Promise<void> {
    const result = this.pending.then(async () => {
      await this.prefs.put(key, value);
      await this.prefs.flush();
      apply();
    });
    this.pending = result.catch(() => {});
    return result;
  }
}

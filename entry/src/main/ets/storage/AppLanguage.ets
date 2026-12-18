import { common, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { i18n } from '@kit.LocalizationKit';

const STORE_NAME = 'orcanext-app-language';
const KEY = 'language';

export type AppLanguage = 'system' | 'zh-Hans' | 'en-US';

function isAppLanguage(value: Object | undefined): boolean {
  return value === 'system' || value === 'zh-Hans' || value === 'en-US';
}

export const SYSTEM_LANGUAGE = 'default';

export function applyAppLanguage(mode: AppLanguage): void {
  try {
    i18n.System.setAppPreferredLanguage(mode === 'system' ? SYSTEM_LANGUAGE : mode);
  } catch {
    // Keep the stored preference even if the platform rejects the request.
  }
}

export function restartAppForLanguage(context: common.UIAbilityContext, onUnavailable: () => void): void {
  if (typeof context.restartApp !== 'function') {
    onUnavailable();
    return;
  }
  const want: Want = { bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name };
  try {
    context.restartApp(want).catch(() => onUnavailable());
  } catch {
    onUnavailable();
  }
}

export class AppLanguageStore {
  private readonly prefs: preferences.Preferences;
  private modeValue: AppLanguage;

  private constructor(prefs: preferences.Preferences, mode: AppLanguage) {
    this.prefs = prefs;
    this.modeValue = mode;
  }

  // Synchronous open so the language is applied before the first frame.
  static open(context: common.UIAbilityContext): AppLanguageStore {
    const prefs = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const stored = prefs.getSync(KEY, 'system');
    const mode: AppLanguage = isAppLanguage(stored) ? stored as AppLanguage : 'system';
    applyAppLanguage(mode);
    return new AppLanguageStore(prefs, mode);
  }

  mode(): AppLanguage {
    return this.modeValue;
  }

  set(mode: AppLanguage): void {
    this.prefs.putSync(KEY, mode);
    this.prefs.flush().catch(() => {});
    this.modeValue = mode;
    applyAppLanguage(mode);
  }
}

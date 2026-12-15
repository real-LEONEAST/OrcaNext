import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { i18n } from '@kit.LocalizationKit';

const STORE_NAME = 'orcanext-app-language';
const KEY = 'language';

export type AppLanguage = 'system' | 'zh-Hans' | 'en-US';

function isAppLanguage(value: Object | undefined): boolean {
  return value === 'system' || value === 'zh-Hans' || value === 'en-US';
}

export function applyAppLanguage(mode: AppLanguage): void {
  i18n.System.setAppPreferredLanguage(mode === 'system' ? '' : mode);
}

export class AppLanguageStore {
  private readonly prefs: preferences.Preferences;
  private modeValue: AppLanguage;

  private constructor(prefs: preferences.Preferences, mode: AppLanguage) {
    this.prefs = prefs;
    this.modeValue = mode;
  }

  static async open(context: common.UIAbilityContext): Promise<AppLanguageStore> {
    const prefs = await preferences.getPreferences(context, STORE_NAME);
    const stored = await prefs.get(KEY, 'system');
    const mode: AppLanguage = isAppLanguage(stored) ? stored as AppLanguage : 'system';
    applyAppLanguage(mode);
    return new AppLanguageStore(prefs, mode);
  }

  mode(): AppLanguage {
    return this.modeValue;
  }

  async set(mode: AppLanguage): Promise<void> {
    await this.prefs.put(KEY, mode);
    await this.prefs.flush();
    this.modeValue = mode;
    applyAppLanguage(mode);
  }
}

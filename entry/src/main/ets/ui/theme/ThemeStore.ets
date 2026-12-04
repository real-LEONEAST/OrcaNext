import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { parseThemeMode, ThemeMode } from './Theme';

export class ThemeStore {
  private readonly context: common.UIAbilityContext;
  private store?: preferences.Preferences;
  private writes: Promise<void> = Promise.resolve();
  private userChoice = false;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    AppStorage.setOrCreate<ThemeMode>('orcaThemeMode', 'system');
  }

  async open(): Promise<void> {
    this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
    const mode = parseThemeMode(await this.store.get('mode', 'system') as string);
    if (!this.userChoice) {
      this.apply(mode);
    }
  }

  async set(mode: ThemeMode): Promise<void> {
    this.apply(mode);
    this.userChoice = true;
    this.writes = this.writes.catch(() => {}).then(async () => {
      if (!this.store) {
        this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
      }
      await this.store.put('mode', mode);
      await this.store.flush();
    });
    return this.writes;
  }

  private apply(mode: ThemeMode): void {
    const colorMode = mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      mode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT :
        ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    this.context.getApplicationContext().setColorMode(colorMode);
    AppStorage.setOrCreate<ThemeMode>('orcaThemeMode', mode);
  }
}

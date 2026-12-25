import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { REDUCED_EFFECTS_STORAGE_KEY } from './Motion';
import {
  DEFAULT_REORDERABLE_TABS,
  ReorderableTabId,
  TAB_ORDER_PREF_KEY,
  TAB_ORDER_STORAGE_KEY,
  normalizeTabOrder,
  parseTabOrder,
  serializeTabOrder
} from '../models/TabOrder';
import { parseThemeMode, ThemeMode } from './Theme';

export class ThemeStore {
  private readonly context: common.UIAbilityContext;
  private store?: preferences.Preferences;
  private writes: Promise<void> = Promise.resolve();
  private barWrites: Promise<void> = Promise.resolve();
  private window?: window.Window;
  private barRevision = 0;
  private userChoice = false;
  private reducedChoice = false;
  private tabOrderChoice = false;
  private preference: ThemeMode = 'system';
  private reducedEffects: boolean = false;
  private tabOrder: ReorderableTabId[] = normalizeTabOrder(DEFAULT_REORDERABLE_TABS);
  private systemDark: boolean;
  private actualDark: boolean;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.systemDark = context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    this.actualDark = this.systemDark;
    this.publish();
  }

  async open(): Promise<void> {
    this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
    const mode = parseThemeMode(await this.store.get('mode', 'system') as string);
    try {
      const reduced = await this.store.get('reducedEffects', false) as boolean;
      if (!this.reducedChoice) {
        this.reducedEffects = reduced === true;
        AppStorage.setOrCreate<boolean>(REDUCED_EFFECTS_STORAGE_KEY, this.reducedEffects);
      }
    } catch {
      // Keep default reducedEffects=false if preferences lookup fails.
    }
    try {
      const savedOrder = await this.store.get(TAB_ORDER_PREF_KEY, '') as string;
      if (!this.tabOrderChoice) {
        this.tabOrder = parseTabOrder(savedOrder);
        AppStorage.setOrCreate<string>(TAB_ORDER_STORAGE_KEY, serializeTabOrder(this.tabOrder));
      }
    } catch {
      // Keep default tab order if preferences lookup fails.
    }
    if (!this.userChoice) {
      this.apply(mode);
    }
  }

  bindWindow(mainWindow?: window.Window): void {
    this.window = mainWindow;
    this.syncBars();
  }

  configurationChanged(colorMode?: ConfigurationConstant.ColorMode): void {
    if (this.preference === 'system' && (colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT ||
      colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK)) {
      this.systemDark = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      this.publish();
    } else {
      this.syncBars();
    }
  }

  syncBars(): void {
    const revision = ++this.barRevision;
    const mainWindow = this.window;
    const foreground = this.actualDark ? '#F5F6F8' : '#0D0D0D';
    const colorMode = this.actualDark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    this.barWrites = this.barWrites.then(async () => {
      if (revision !== this.barRevision || !mainWindow) {
        return;
      }
      if (deviceInfo.deviceType === '2in1' && canIUse('SystemCapability.Window.SessionManager')) {
        if (deviceInfo.sdkApiVersion >= 14) {
          try {
            mainWindow.setDecorButtonStyle({ colorMode });
          } catch {
            // The system chooses the button color on unsupported windows.
          }
        }
      }
      try {
        await mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#00000000', statusBarContentColor: foreground,
          navigationBarColor: '#00000000', navigationBarContentColor: foreground
        });
      } catch {
        // Some decorated windows retain the system's bar appearance.
      }
    });
  }

  async set(mode: ThemeMode): Promise<void> {
    this.userChoice = true;
    this.apply(mode);
    this.writes = this.writes.catch(() => {}).then(async () => {
      if (!this.store) {
        this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
      }
      await this.store.put('mode', mode);
      await this.store.flush();
    });
    return this.writes;
  }

  async setReducedEffects(reduced: boolean): Promise<void> {
    this.reducedChoice = true;
    this.reducedEffects = reduced;
    AppStorage.setOrCreate<boolean>(REDUCED_EFFECTS_STORAGE_KEY, this.reducedEffects);
    this.writes = this.writes.catch(() => {}).then(async () => {
      try {
        if (!this.store) {
          this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
        }
        await this.store.put('reducedEffects', reduced);
        await this.store.flush();
      } catch {
        // Retain in-memory reducedEffects preference if persistence fails.
      }
    });
    return this.writes;
  }

  async setTabOrder(order: ReadonlyArray<string>): Promise<void> {
    this.tabOrderChoice = true;
    this.tabOrder = normalizeTabOrder(order);
    const serialized = serializeTabOrder(this.tabOrder);
    AppStorage.setOrCreate<string>(TAB_ORDER_STORAGE_KEY, serialized);
    this.writes = this.writes.catch(() => {}).then(async () => {
      try {
        if (!this.store) {
          this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
        }
        await this.store.put(TAB_ORDER_PREF_KEY, serialized);
        await this.store.flush();
      } catch {
        // Retain in-memory tabOrder preference if persistence fails.
      }
    });
    return this.writes;
  }

  async resetTabOrder(): Promise<void> {
    return this.setTabOrder(DEFAULT_REORDERABLE_TABS);
  }

  private apply(mode: ThemeMode): void {
    this.preference = mode;
    const colorMode = mode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      mode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT :
        ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    this.context.getApplicationContext().setColorMode(colorMode);
    this.publish();
  }

  private publish(): void {
    this.actualDark = this.preference === 'system' ? this.systemDark : this.preference === 'dark';
    AppStorage.setOrCreate<ThemeMode>('orcaThemeMode', this.preference);
    AppStorage.setOrCreate<ThemeMode>('orcaEffectiveTheme', this.actualDark ? 'dark' : 'light');
    AppStorage.setOrCreate<boolean>(REDUCED_EFFECTS_STORAGE_KEY, this.reducedEffects);
    AppStorage.setOrCreate<string>(TAB_ORDER_STORAGE_KEY, serializeTabOrder(this.tabOrder));
    this.syncBars();
  }
}

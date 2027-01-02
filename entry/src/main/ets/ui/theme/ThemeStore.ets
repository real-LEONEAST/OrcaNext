import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { REDUCED_EFFECTS_STORAGE_KEY } from './Motion';
import {
  DEFAULT_SETTINGS_PREFS,
  SETTINGS_PREFS_KEY,
  SettingsKeys,
  SettingsPrefs,
  normalizeSettingsPrefs,
  parseSettingsPrefs,
  serializeSettingsPrefs
} from '../models/SettingsPrefs';
import {
  DEFAULT_REORDERABLE_TABS,
  ReorderableTabId,
  TAB_ORDER_PREF_KEY,
  TAB_ORDER_STORAGE_KEY,
  normalizeTabOrder,
  normalizeHiddenTabs, parseHiddenTabs, parseTabOrder,
  serializeTabOrder
} from '../models/TabOrder';
import { parseThemeMode, ThemeMode } from './Theme';
import {
  DEFAULT_USAGE_DISPLAY_MODE,
  UsageDisplayMode,
  USAGE_DISPLAY_PREF_KEY,
  USAGE_DISPLAY_STORAGE_KEY,
  parseUsageDisplayMode,
  serializeUsageDisplayMode
} from '../models/UsageDisplay';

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
  private recentBot = '';
  private usageDisplayChoice = false;
  private preference: ThemeMode = 'system';
  private reducedEffects: boolean = false;
  private hiddenTabs: ReorderableTabId[] = [];
  private tabOrder: ReorderableTabId[] = normalizeTabOrder(DEFAULT_REORDERABLE_TABS);
  private usageDisplayMode: UsageDisplayMode = DEFAULT_USAGE_DISPLAY_MODE;
  private settingsPrefs?: SettingsPrefs;
  private systemDark: boolean;
  private actualDark: boolean;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.systemDark = context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    this.actualDark = this.systemDark;
    this.publish();
    this.publishSettingsPrefs(DEFAULT_SETTINGS_PREFS);
  }

  async open(): Promise<void> {
    this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
    this.restoreSettingsPrefs(this.store);
    try {
      const recent = await this.store.get('lastSentBot', '');
      if (!this.recentBot && typeof recent === 'string') {
        this.recentBot = recent;
        AppStorage.setOrCreate<string>('orcaLastSentBot', recent);
      }
    } catch {}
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
        this.hiddenTabs = parseHiddenTabs(savedOrder);
        AppStorage.setOrCreate<string>(TAB_ORDER_STORAGE_KEY, serializeTabOrder(this.tabOrder, this.hiddenTabs));
      }
    } catch {
      // Keep default tab order if preferences lookup fails.
    }
    try {
      const savedUsageDisplay = await this.store.get(USAGE_DISPLAY_PREF_KEY, DEFAULT_USAGE_DISPLAY_MODE) as string;
      if (!this.usageDisplayChoice) {
        this.usageDisplayMode = parseUsageDisplayMode(savedUsageDisplay);
        AppStorage.setOrCreate<string>(USAGE_DISPLAY_STORAGE_KEY, serializeUsageDisplayMode(this.usageDisplayMode));
      }
    } catch {
      // Keep default used/remaining display if preferences lookup fails.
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
    const foreground = this.actualDark ? '#FAFAFA' : '#0A0A0A';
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
          } catch (error) {
            hilog.warn(0x0000, 'OrcaNext', 'setDecorButtonStyle failed code=%{public}d',
              (error as BusinessError).code);
          }
        }
      }
      try {
        await mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#00000000', statusBarContentColor: foreground,
          navigationBarColor: '#00000000', navigationBarContentColor: foreground
        });
      } catch (error) {
        hilog.warn(0x0000, 'OrcaNext', 'setWindowSystemBarProperties failed code=%{public}d',
          (error as BusinessError).code);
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

  async setTabOrder(order: ReadonlyArray<string>, hidden: readonly string[] = this.hiddenTabs): Promise<void> {
    this.tabOrderChoice = true;
    this.tabOrder = normalizeTabOrder(order);
    this.hiddenTabs = normalizeHiddenTabs(hidden);
    const serialized = serializeTabOrder(this.tabOrder, this.hiddenTabs);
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

  rememberSentBot(host: string, bot: string): void {
    if (!host || !bot) return;
    const key = JSON.stringify([host, bot]);
    if (this.recentBot === key) return;
    this.recentBot = key;
    AppStorage.setOrCreate<string>('orcaLastSentBot', key);
    this.writes = this.writes.catch(() => {}).then(async () => {
      if (!this.store) this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
      await this.store.put('lastSentBot', key);
      await this.store.flush();
    }).catch(() => {});
  }

  async resetTabOrder(): Promise<void> {
    return this.setTabOrder(DEFAULT_REORDERABLE_TABS, []);
  }

  async setUsageDisplayMode(mode: string): Promise<void> {
    const next = parseUsageDisplayMode(mode);
    this.usageDisplayChoice = true;
    this.usageDisplayMode = next;
    const serialized = serializeUsageDisplayMode(next);
    AppStorage.setOrCreate<string>(USAGE_DISPLAY_STORAGE_KEY, serialized);
    this.writes = this.writes.catch(() => {}).then(async () => {
      try {
        if (!this.store) {
          this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
        }
        await this.store.put(USAGE_DISPLAY_PREF_KEY, serialized);
        await this.store.flush();
      } catch {
        // Retain in-memory usage display preference if persistence fails.
      }
    });
    return this.writes;
  }

  // Restore once, including when an edit arrives before open() has finished.
  private restoreSettingsPrefs(store: preferences.Preferences): void {
    if (this.settingsPrefs) {
      return;
    }
    try {
      this.settingsPrefs = parseSettingsPrefs(store.getSync(SETTINGS_PREFS_KEY, ''));
      this.publishSettingsPrefs(this.settingsPrefs);
    } catch {
      // Keep the published defaults if this entry is unavailable.
    }
  }

  async setSettingsPrefs(change: Partial<SettingsPrefs>): Promise<void> {
    if (!this.store) {
      try {
        this.store = await preferences.getPreferences(this.context, { name: 'appearance' });
      } catch {
        throw new Error('Settings preferences unavailable');
      }
    }
    const store = this.store;
    this.restoreSettingsPrefs(store);
    if (!this.settingsPrefs) {
      // A partial edit must not replace unrelated preferences after a failed read.
      throw new Error('Unable to read settings preferences');
    }
    this.settingsPrefs = normalizeSettingsPrefs(change, this.settingsPrefs);
    this.publishSettingsPrefs(this.settingsPrefs);
    const serialized = serializeSettingsPrefs(this.settingsPrefs);
    this.writes = this.writes.catch(() => {}).then(async () => {
      await store.put(SETTINGS_PREFS_KEY, serialized);
      await store.flush();
    });
    return this.writes;
  }

  private publishSettingsPrefs(prefs: Readonly<SettingsPrefs>): void {
    AppStorage.setOrCreate<number>(SettingsKeys.terminalFontSize, prefs.terminalFontSize);
    AppStorage.setOrCreate<string>(SettingsKeys.terminalInputMode, prefs.terminalInputMode);
    AppStorage.setOrCreate<boolean>(SettingsKeys.terminalSendEnter, prefs.terminalSendEnter);
    AppStorage.setOrCreate<boolean>(SettingsKeys.terminalKeepScreenOn, prefs.terminalKeepScreenOn);
    AppStorage.setOrCreate<boolean>(SettingsKeys.chatWrapCode, prefs.chatWrapCode);
    AppStorage.setOrCreate<boolean>(SettingsKeys.chatSuggestions, prefs.chatSuggestions);
    AppStorage.setOrCreate<string>(SettingsKeys.chatEnterAction, prefs.chatEnterAction);
    AppStorage.setOrCreate<boolean>(SettingsKeys.chatAutoFollow, prefs.chatAutoFollow);
    AppStorage.setOrCreate<boolean>(SettingsKeys.chatShowElapsed, prefs.chatShowElapsed);
    AppStorage.setOrCreate<string>(SettingsKeys.browserConnection, prefs.browserConnection);
    AppStorage.setOrCreate<boolean>(SettingsKeys.browserAddressDetails, prefs.browserAddressDetails);
    AppStorage.setOrCreate<boolean>(SettingsKeys.browserConfirmExternal, prefs.browserConfirmExternal);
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
    AppStorage.setOrCreate<string>(TAB_ORDER_STORAGE_KEY, serializeTabOrder(this.tabOrder, this.hiddenTabs));
    AppStorage.setOrCreate<string>(USAGE_DISPLAY_STORAGE_KEY, serializeUsageDisplayMode(this.usageDisplayMode));
    this.syncBars();
  }
}

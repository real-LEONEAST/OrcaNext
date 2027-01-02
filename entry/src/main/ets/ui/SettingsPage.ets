import { bundleManager, common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { snapshots } from '../storage/EncryptedSnapshotCache';
import { saveSnapshotPreference } from '../storage/HarmonyStores';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { AgentNotify } from '../app/AgentNotify';
import { PageTitle, actionFocus } from './Chrome';
import { HostRow } from './HomePage';
import { AppLanguage, AppLanguageStore, restartAppForLanguage } from '../storage/AppLanguage';
import { RADIUS, SCREEN_INSET, ThemeMode } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';
import { PRESS_OPACITY, REDUCED_EFFECTS_STORAGE_KEY } from './theme/Motion';
import { surfaceSheetBackground, surfaceSheetBlurStyle } from './theme/SurfaceMaterial';
import { AboutSettings } from './AboutSettings';
import { AccountUsageSheet } from './AccountUsageSheet';
import { ConnectionDiagnosticsSheet } from './ConnectionDiagnosticsSheet';
import { ConnectionState } from '../session/HostSession';
import { setDiagnosticsRecording } from '../session/ConnectionDiagnostics';
import { AppLock } from '../security/AppLock';
import { SecurityPreferences } from '../security/SecurityPreferences';
import { IconListRow, UiIcon } from './IconControls';
import { effectiveGestureBottom, withGestureBottom } from './models/Batch1Polish';
import { localized } from './models/Localized';
import { t } from './models/Localizer';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { ROW_SUBTITLE, ROW_TITLE, SECTION_HEADER, lineHeightFp } from './theme/Typography';
import { AGENT_VIEW_PREFERENCE_KEY, AgentViewMode, parseAgentViewPreference } from './models/Batch3aModels';
import { SHOW_COMPOSER_PERMISSION_BUTTON_KEY } from './ChatComposer';
import { SegmentedControl, SegmentOption } from './primitives/SegmentedControl';
import { SettingsPrefsGroup } from './models/SettingsPrefs';
import { SettingsPrefsSheet, settingsPrefsTitle } from './SettingsPrefsSheet';

// Expose the tab editor alongside SettingsPage for the host's More sheet.
export { MoreTabReorderView } from './MoreTabReorderView';

const THEMES: ThemeMode[] = ['system', 'light', 'dark'];
type SettingsDetail = 'usage' | 'appearance' | 'language' | 'computers' | 'about' | 'privacy' |
  'connection' | 'effects' | 'notifications' | 'appLock' | 'diagnosticsLog' | SettingsPrefsGroup;

@Component
export struct SettingsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('resetDetail') wide: boolean = false;
  @Prop expandedDesktop: boolean = false;
  @Prop @Watch('resetDetail') active: boolean = true;
  @Prop listWidth: number = 280;
  @Prop titleInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
  @BuilderParam listDivider: () => void;
  @BuilderParam mediumNavigation: () => void;
  @Prop showBack: boolean = true;
  onBack: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  onPairAgain: (id: string) => void = () => {};
  @StorageProp('orcaThemeMode') private themeMode: ThemeMode = 'system';
  @StorageProp('orcaEffectiveTheme') private theme: string = 'light';
  @StorageProp(REDUCED_EFFECTS_STORAGE_KEY) private reducedEffects: boolean = false;
  @State private hosts: HostSnapshot[] = [];
  @State private version: string = '';
  @State private detailHostId: string = '';
  @State private sheetOpen: boolean = false;
  @State private detailKind: SettingsDetail = 'appearance';
  @State private notifyEnabled: boolean = true;
  @State private notifyPermission: boolean = false;
  @State private languageMode: AppLanguage = 'system';
  @StorageProp('orcaLanguageEpoch') private languageEpoch: number = 0;
  @State private appLockEnabled: boolean = false;
  @State private diagnosticsEnabled: boolean = false;
  @State private previewsEnabled: boolean = snapshots.isEnabled();
  private changingPreviews = false;
  @State private agentDefaultView: AgentViewMode = 'chat';
  private openDiagnosticAfterClose: string = '';
  private pairAfterClose: string = '';
  private stopObserving?: () => void;
  private versionRead: number = 0;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.refreshHosts());
    this.notifyEnabled = this.notifier()?.enabled() ?? true;
    this.notifier()?.permissionGranted().then(granted => this.notifyPermission = granted).catch(() => {});
    this.languageMode = this.languageStore()?.mode() ?? 'system';
    this.appLockEnabled = this.security()?.appLockEnabled() ?? false;
    this.diagnosticsEnabled = this.security()?.diagnosticsEnabled() ?? false;
    this.readAgentDefaultView();
    const token = ++this.versionRead;
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      .then(info => { if (token === this.versionRead) this.version = info.versionName; })
      .catch(() => {
        if (token === this.versionRead) this.version = localized($r('app.string.settings_read_version_failed'));
      });
  }

  aboutToDisappear(): void {
    this.versionRead++;
    this.stopObserving?.();
    this.openDiagnosticAfterClose = '';
    this.pairAfterClose = '';
  }

  private resetDetail(): void {
    this.openDiagnosticAfterClose = '';
    this.pairAfterClose = '';
    this.sheetOpen = false;
    this.detailHostId = '';
    this.detailKind = 'appearance';
  }

  private refreshHosts(): void {
    this.hosts = this.service!.listHostSnapshots();
    if (this.detailHostId && !this.hosts.some(host => host.profile.hostId === this.detailHostId)) {
      this.resetDetail();
    }
  }

  private agentViewPreferences(): preferences.Preferences | undefined {
    try {
      return preferences.getPreferencesSync(this.getUIContext().getHostContext() as common.UIAbilityContext,
        { name: 'agent-view' });
    } catch {
      return undefined;
    }
  }

  @StorageProp(SHOW_COMPOSER_PERMISSION_BUTTON_KEY) private showPermissionButton: boolean = false;

  private readAgentDefaultView(): void {
    const prefs = this.agentViewPreferences();
    let saved: Object | null | undefined = undefined;
    try {
      saved = prefs?.getSync(AGENT_VIEW_PREFERENCE_KEY, 'chat');
    } catch {
      saved = undefined;
    }
    const mode = parseAgentViewPreference(saved);
    this.agentDefaultView = mode;
    AppStorage.setOrCreate<AgentViewMode>(AGENT_VIEW_PREFERENCE_KEY, mode);
    try {
      const showShield = prefs?.getSync(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, false);
      AppStorage.setOrCreate<boolean>(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, showShield === true);
    } catch {
      AppStorage.setOrCreate<boolean>(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, false);
    }
  }

  private togglePermissionButton(): void {
    const next = !this.showPermissionButton;
    AppStorage.setOrCreate<boolean>(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, next);
    try {
      const prefs = this.agentViewPreferences();
      prefs?.putSync(SHOW_COMPOSER_PERMISSION_BUTTON_KEY, next);
      prefs?.flush().catch(() => {});
    } catch {
      // Keep the in-memory choice if the preferences store is unavailable.
    }
  }

  private setAgentDefaultView(mode: string): void {
    const next = parseAgentViewPreference(mode);
    this.agentDefaultView = next;
    AppStorage.setOrCreate<AgentViewMode>(AGENT_VIEW_PREFERENCE_KEY, next);
    try {
      const prefs = this.agentViewPreferences();
      prefs?.putSync(AGENT_VIEW_PREFERENCE_KEY, next);
      prefs?.flush().catch(() => {});
    } catch {
      // Keep the in-memory choice if the preferences store is unavailable.
    }
  }

  private agentViewOptions(): SegmentOption[] {
    return [
      { value: 'chat', label: '聊天界面', glyph: $r('app.media.ui_message_square') },
      { value: 'tui', label: 'TUI', glyph: $r('app.media.ui_terminal') }
    ];
  }

  private themeStore(): ThemeStore | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore');
  }

  private setTheme(mode: ThemeMode): void {
    this.themeStore()?.set(mode).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_save_appearance_failed')) });
    });
  }

  private setReducedEffects(reduced: boolean): void {
    this.themeStore()?.setReducedEffects(reduced).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_save_appearance_failed')) });
    });
  }

  private surfaceEffectsTitle(): string {
    return t('settings_surface_effects', '界面光感');
  }

  private surfaceEffectsValue(): string {
    return this.reducedEffects ? t('settings_surface_solid', '简洁纯色') : t('settings_surface_immersive', '沉浸光感');
  }

  private themeText(mode: ThemeMode): string {
    switch (mode) {
      case 'light':
        return localized($r('app.string.settings_theme_light'));
      case 'dark':
        return localized($r('app.string.settings_theme_dark'));
      default:
        return localized($r('app.string.settings_theme_system'));
    }
  }

  private notifier(): AgentNotify | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<AgentNotify>('orcaAgentNotify');
  }

  private languageStore(): AppLanguageStore | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<AppLanguageStore>('orcaAppLanguage');
  }

  private languageText(mode: AppLanguage): string {
    switch (mode) {
      case 'zh-Hans':
        return localized($r('app.string.language_zh'));
      case 'en-US':
        return localized($r('app.string.language_en'));
      default:
        return localized($r('app.string.language_system'));
    }
  }

  private bumpLanguage(): void {
    AppStorage.setOrCreate('orcaLanguageEpoch', (AppStorage.get<number>('orcaLanguageEpoch') ?? 0) + 1);
  }

  private restartForLanguage(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    restartAppForLanguage(context, () => {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_language_restart')) });
    });
  }

  private setLanguage(mode: AppLanguage): void {
    this.languageStore()?.set(mode);
    this.languageMode = mode;
    this.bumpLanguage();
    setTimeout(() => this.bumpLanguage(), 400);
    setTimeout(() => this.bumpLanguage(), 1000);
    this.restartForLanguage();
  }

  private security(): SecurityPreferences | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<SecurityPreferences>('orcaSecurity');
  }

  private appLock(): AppLock | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<AppLock>('orcaAppLock');
  }

  private async toggleAppLock(): Promise<void> {
    const lock = this.appLock();
    const prefs = this.security();
    if (!lock || !prefs) {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_security_not_ready')) });
      return;
    }
    const next = !this.appLockEnabled;
    const changed = await lock.setEnabled(next);
    this.appLockEnabled = prefs.appLockEnabled();
    if (next && !changed) {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_app_lock_auth_failed')) });
    }
  }

  private async toggleDiagnostics(): Promise<void> {
    const prefs = this.security();
    if (!prefs) {
      return;
    }
    const next = !this.diagnosticsEnabled;
    try {
      await prefs.setDiagnostics(next);
      this.diagnosticsEnabled = next;
      setDiagnosticsRecording(next);
      if (next) {
        this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_diagnostics_saved')) });
      }
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_diagnostics_failed')) });
    }
  }

  private async toggleNotify(): Promise<void> {
    const notify = this.notifier();
    if (!notify) {
      return;
    }
    const next = !this.notifyEnabled;
    const changed = await notify.setEnabled(next);
    this.notifyEnabled = changed ? next : notify.enabled();
    this.notifyPermission = await notify.permissionGranted();
    if (next && !changed) {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_notifications_blocked')) });
    }
  }

  @Builder
  line() {
    GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
  }

  @Builder
  externalLinkRow(glyph: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        UiIcon({ glyph, iconSize: 19, tint: $r('app.color.orca_secondary') })
        Text(label)
          .fontSize(ROW_TITLE.fontSize)
          .lineHeight(lineHeightFp(ROW_TITLE))
          .maxLines(2).layoutWeight(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.orca_ink'))
        UiIcon({ glyph: $r('app.media.ui_external_link'), iconSize: 16, tint: $r('app.color.orca_muted') })
      }.width('100%').alignItems(VerticalAlign.Center)
    }
    .width('100%').constraintSize({ minHeight: 50 }).padding({ left: 14, right: 14, top: 6, bottom: 6 })
    .borderRadius(RADIUS.control)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
    .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
    .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
  }

  @Builder
  effectsCard() {
    GroupedCard({ onSheet: true }) {
      Row({ space: 10 }) {
        UiIcon({ glyph: $r('app.media.ui_sparkles'), iconSize: 19, tint: $r('app.color.orca_secondary') })
        Column({ space: 2 }) {
          Text(this.surfaceEffectsTitle())
            .fontSize(ROW_TITLE.fontSize)
            .lineHeight(lineHeightFp(ROW_TITLE))
            .fontColor($r('app.color.orca_ink'))
          Text(this.surfaceEffectsValue())
            .fontSize(ROW_SUBTITLE.fontSize)
            .lineHeight(lineHeightFp(ROW_SUBTITLE))
            .fontColor($r('app.color.orca_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: !this.reducedEffects })
          .accessibilityText(this.surfaceEffectsTitle())
          .onChange(immersive => this.setReducedEffects(!immersive))
      }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 14, right: 14, top: 8, bottom: 8 })
    }
  }

  @Builder
  appearance() {
    Column({ space: 12 }) {
      GroupedCard({ onSheet: true }) {
        ForEach(THEMES, (mode: ThemeMode, index: number) => {
          if (index > 0) {
            this.line()
          }
          IconListRow({ glyph: $r('app.media.ui_sun_moon'), label: this.themeText(mode), selected: mode === this.themeMode,
            arrow: false, action: () => this.setTheme(mode) })
        }, (mode: ThemeMode) => mode)
      }
      this.effectsCard()
    }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 16 })
  }

  @Builder
  computers() {
    Scroll() {
      Column() {
        if (this.hosts.length) {
          GroupedCard({ onSheet: true }) {
            ForEach(this.hosts.map(host => host.profile.hostId), (id: string, index: number) => {
              if (index > 0) {
                GroupedDivider({ insetStart: 16 })
              }
              HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!,
                service: this.service, settings: true,
                onPairAgain: (id: string) => {
                  if (this.sheetOpen) {
                    this.pairAfterClose = id;
                    this.sheetOpen = false;
                  } else {
                    this.onPairAgain(id);
                  }
                },
                onDiagnostics: (hostId: string) => this.showConnection(hostId) })
            }, (id: string) => id)
          }
        } else {
          Text($r('app.string.settings_computers_hint')).fontSize(14).fontColor($r('app.color.orca_muted')).padding(16)
        }
      }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 16 })
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  about() {
    AboutSettings({ version: this.version, onSheet: !this.wide })
  }

  private selected(kind: SettingsDetail, hostId: string = ''): boolean {
    return this.wide && this.detailKind === kind && this.detailHostId === hostId;
  }

  private openSetting(kind: SettingsDetail, hostId: string = ''): void {
    this.detailHostId = hostId;
    this.detailKind = kind;
    this.sheetOpen = !this.wide;
  }

  private showConnection(hostId: string): void {
    if (this.wide) {
      this.openSetting('connection', hostId);
    } else if (this.sheetOpen) {
      this.openDiagnosticAfterClose = hostId;
      this.sheetOpen = false;
    } else {
      this.onDiagnostics(hostId);
    }
  }

  private sheetClosed(): void {
    const hostId = this.openDiagnosticAfterClose;
    const pairId = this.pairAfterClose;
    this.pairAfterClose = '';
    this.openDiagnosticAfterClose = '';
    if (!this.wide && this.active && !this.sheetOpen) {
      this.detailHostId = '';
      if (pairId && this.hosts.some(host => host.profile.hostId === pairId && host.fault?.action === 'pair')) {
        this.onPairAgain(pairId);
      } else if (hostId && this.hosts.some(host => host.profile.hostId === hostId)) {
        this.onDiagnostics(hostId);
      }
    }
  }

  private detailTitle(): string {
    // Usage and connection diagnostics already render their own heading.
    if (this.wide && this.detailHostId) {
      const name = this.hosts.find(host => host.profile.hostId === this.detailHostId)?.profile.name;
      if (name) {
        return name;
      }
    }
    switch (this.detailKind) {
      case 'effects': return this.surfaceEffectsTitle();
      case 'notifications': return localized($r('app.string.settings_system_notifications'));
      case 'appLock': return localized($r('app.string.settings_app_lock'));
      case 'diagnosticsLog': return localized($r('app.string.settings_diagnostics'));
      case 'connection': return localized($r('app.string.settings_connection_diagnostics'));
      case 'usage': return localized($r('app.string.settings_usage'));
      case 'computers': return localized($r('app.string.settings_host_preferences'));
      case 'about': return localized($r('app.string.settings_about'));
      case 'privacy': return localized($r('app.string.settings_privacy'));
      case 'language': return localized($r('app.string.settings_language'));
      case 'terminal':
      case 'chat':
      case 'browser': return settingsPrefsTitle(this.detailKind);
      default: return localized($r('app.string.settings_appearance'));
    }
  }

  private sheetHeight(): SheetSize | Length {
    switch (this.detailKind) {
      case 'usage':
      case 'about':
      case 'privacy': return SheetSize.LARGE;
      case 'computers': return '55%';
      case 'appearance': return 320;
      case 'terminal': return 510;
      case 'chat':
      case 'browser': return 410;
      default: return 250;
    }
  }

  @Builder
  languageOptions() {
    Column() {
      GroupedCard({ onSheet: true }) {
        IconListRow({ glyph: $r('app.media.ui_globe'), label: localized($r('app.string.language_system')),
          selected: this.languageMode === 'system', arrow: false, action: () => this.setLanguage('system') })
        this.line()
        IconListRow({ glyph: $r('app.media.ui_globe'), label: localized($r('app.string.language_zh')),
          selected: this.languageMode === 'zh-Hans', arrow: false, action: () => this.setLanguage('zh-Hans') })
        this.line()
        IconListRow({ glyph: $r('app.media.ui_globe'), label: localized($r('app.string.language_en')),
          selected: this.languageMode === 'en-US', arrow: false, action: () => this.setLanguage('en-US') })
      }
    }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 16 })
  }

  @Builder
  privacy() {
    Scroll() {
      Text($r('app.string.settings_privacy_text')).fontSize(14).lineHeight(22).fontColor($r('app.color.orca_ink'))
        .width('100%').padding(16)
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }

  private async changePreviews(clear: boolean): Promise<void> {
    if (this.changingPreviews) return;
    this.changingPreviews = true;
    const tails = this.service!.chatTails;
    try {
      if (clear) {
        this.service!.clearPathMemory();
        this.service!.sentImages.clear();
        this.service!.catalog.purgeAll();
        this.service!.itemReads.clear();
        tails.keepHosts([]);
        await tails.flush();
        await snapshots.clearAll();
        this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_cache_cleared')) });
      } else {
        const enabled = !this.previewsEnabled;
        await saveSnapshotPreference(this.getUIContext().getHostContext() as common.UIAbilityContext, enabled);
        if (!enabled) this.service!.sentImages.clear();
        tails.setEnabled(enabled);
        await snapshots.setEnabled(enabled);
      }
    } catch {
      try {
        this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_cache_failed')) });
      } catch {
        // The hosting window may already be gone.
      }
    } finally {
      this.previewsEnabled = snapshots.isEnabled();
      this.changingPreviews = false;
    }
  }

  private chooseSwitch(kind: SettingsDetail, action: () => void): void {
    if (this.wide) {
      this.openSetting(kind);
    } else {
      action();
    }
  }

  private switchOptions(): SegmentOption[] {
    return [
      { value: 'on', label: localized($r('app.string.state_on')) },
      { value: 'off', label: localized($r('app.string.state_off')) }
    ];
  }

  // Keep the selection tied to the saved state if authorization or a write fails.
  @Builder
  switchControl(enabled: () => boolean, toggle: () => void) {
    GroupedCard({ contentPadding: 14 }) {
      SegmentedControl({ options: this.switchOptions(), selected: enabled() ? 'on' : 'off',
        onChange: () => toggle() })
    }
  }

  @Builder
  simpleContent() {
    if (this.detailKind === 'about') {
      this.about()
    } else if (this.detailKind === 'language') {
      this.languageOptions()
    } else if (this.detailKind === 'appearance') {
      this.appearance()
    } else {
      Column() {
        if (this.detailKind === 'effects') {
          this.effectsCard()
        } else if (this.detailKind === 'notifications') {
          this.switchControl(() => this.notifyEnabled, () => this.toggleNotify())
        } else if (this.detailKind === 'appLock') {
          this.switchControl(() => this.appLockEnabled, () => this.toggleAppLock())
        } else if (this.detailKind === 'diagnosticsLog') {
          this.switchControl(() => this.diagnosticsEnabled, () => this.toggleDiagnostics())
        }
      }.width('100%').padding({ left: SCREEN_INSET, right: SCREEN_INSET })
    }
  }

  // The compact detail is hosted by a system sheet that already owns its bottom safe area.
  private detailGestureBottom(): number {
    return this.wide ? effectiveGestureBottom(this.gestureBottom, this.keyboardVisible) : 0;
  }

  @Builder
  settingsContent() {
    if (this.detailKind === 'usage') {
      AccountUsageSheet({ service: this.service, hostId: this.detailHostId,
        gestureBottom: this.detailGestureBottom(),
        keyboardVisible: this.wide ? this.keyboardVisible : false })
    } else if (this.detailKind === 'connection') {
      // Each diagnostics subscription is bound to the host that was current at mount.
      ForEach([this.detailHostId], (hostId: string) => {
        ConnectionDiagnosticsSheet({ service: this.service, hostId })
      }, (hostId: string) => hostId)
    } else if (this.detailKind === 'computers') {
      this.computers()
    } else if (this.detailKind === 'privacy') {
      this.privacy()
    } else if (this.detailKind === 'terminal' || this.detailKind === 'chat' || this.detailKind === 'browser') {
      SettingsPrefsSheet({ group: this.detailKind, store: this.themeStore() })
    } else if (this.wide || this.detailKind === 'about') {
      Scroll() {
        Column() {
          this.simpleContent()
        }.width('100%').constraintSize({ maxWidth: 640 }).padding({ bottom: this.detailGestureBottom() })
      }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
    } else {
      this.simpleContent()
    }
  }

  @Builder
  categories() {
    Column() {
      if (this.wide) {
        this.mediumNavigation()
      }
      PageTitle({ title: localized($r('app.string.settings_title')), showBack: !this.wide && this.showBack, onBack: this.onBack })
      Text(this.languageEpoch.toString()).visibility(Visibility.None).height(0)
      Scroll() {
        Column() {
          Text(localized($r('app.string.settings_group_preferences')))
            .fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_secondary'))
            .padding({ left: 6, top: 14, bottom: 6 })
          GroupedCard() {
            IconListRow({ glyph: $r('app.media.ui_sun_moon'), label: localized($r('app.string.settings_appearance')),
              detail: this.themeText(this.themeMode), selected: this.selected('appearance'),
              action: () => this.openSetting('appearance') })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_sparkles'), label: this.surfaceEffectsTitle(),
              detail: this.surfaceEffectsValue(), arrow: this.wide, selected: this.selected('effects'),
              action: () => this.chooseSwitch('effects', () => this.setReducedEffects(!this.reducedEffects)) })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_globe'), label: localized($r('app.string.settings_language')),
              detail: this.languageText(this.languageMode), selected: this.selected('language'),
              action: () => this.openSetting('language') })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_bell'), label: localized($r('app.string.settings_system_notifications')),
              detail: this.notifyEnabled ? (this.notifyPermission ? localized($r('app.string.state_on')) :
                localized($r('app.string.state_pending_auth'))) : localized($r('app.string.state_off')),
              arrow: this.wide, selected: this.selected('notifications'),
              action: () => this.chooseSwitch('notifications', () => this.toggleNotify()) })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_shield'), label: localized($r('app.string.settings_app_lock')),
              detail: this.appLockEnabled ? localized($r('app.string.state_on')) : localized($r('app.string.state_off')),
              arrow: this.wide, selected: this.selected('appLock'),
              action: () => this.chooseSwitch('appLock', () => this.toggleAppLock()) })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_wrench'), label: localized($r('app.string.settings_diagnostics')),
              detail: this.diagnosticsEnabled ? localized($r('app.string.state_on')) : localized($r('app.string.state_off')),
              arrow: this.wide, selected: this.selected('diagnosticsLog'),
              action: () => this.chooseSwitch('diagnosticsLog', () => this.toggleDiagnostics()) })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_shield'), label: localized($r('app.string.settings_composer_permission_button')),
              detail: this.showPermissionButton ? localized($r('app.string.state_on')) : localized($r('app.string.state_off')),
              arrow: false, action: () => this.togglePermissionButton() })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_shield'), label: localized($r('app.string.settings_local_snapshots')),
              detail: this.previewsEnabled ? localized($r('app.string.state_on')) : localized($r('app.string.state_off')),
              arrow: false, action: () => this.changePreviews(false) })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_wrench'), label: localized($r('app.string.settings_clear_snapshots')),
              arrow: false, action: () => this.changePreviews(true) })
          }
          Column() {
            GroupedCard() {
              Column({ space: 10 }) {
                Row({ space: 10 }) {
                  UiIcon({ glyph: $r('app.media.ui_terminal'), iconSize: 19, tint: $r('app.color.orca_secondary') })
                  Column({ space: 2 }) {
                    Text('智能体默认视图').fontSize(15).fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_ink'))
                    Text('新打开的智能体会话默认使用此视图，可在会话内单次切换。')
                      .fontSize(12).lineHeight(18).fontColor($r('app.color.orca_secondary'))
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                }.width('100%')
                SegmentedControl({ options: this.agentViewOptions(), selected: this.agentDefaultView,
                  onChange: (value: string) => this.setAgentDefaultView(value) })
              }.width('100%').padding(14)
            }
          }.width('100%').margin({ top: 16 })

          Column() {
            GroupedCard() {
              IconListRow({ glyph: $r('app.media.ui_terminal'), label: settingsPrefsTitle('terminal'),
                selected: this.selected('terminal'), action: () => this.openSetting('terminal') })
              this.line()
              IconListRow({ glyph: $r('app.media.ui_message_square'), label: settingsPrefsTitle('chat'),
                selected: this.selected('chat'), action: () => this.openSetting('chat') })
              this.line()
              IconListRow({ glyph: $r('app.media.ui_globe'), label: settingsPrefsTitle('browser'),
                selected: this.selected('browser'), action: () => this.openSetting('browser') })
            }
          }.width('100%').margin({ top: 16 })

          Text(localized($r('app.string.settings_group_computers')))
            .fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_secondary'))
            .padding({ left: 6, top: 18, bottom: 6 })
          GroupedCard() {
            IconListRow({ glyph: $r('app.media.ui_monitor'), label: localized($r('app.string.settings_host_preferences')),
              selected: this.selected('computers'), action: () => this.openSetting('computers') })
            ForEach(this.hosts, (host: HostSnapshot) => {
              this.line()
              IconListRow({ glyph: $r('app.media.nav_usage'), label: localized($r('app.string.settings_usage')),
                detail: host.profile.name, available: host.state === ConnectionState.Connected,
                selected: this.selected('usage', host.profile.hostId),
                action: () => this.openSetting('usage', host.profile.hostId) })
              this.line()
              IconListRow({ glyph: $r('app.media.ui_terminal'), label: localized($r('app.string.settings_connection_diagnostics')),
                detail: host.profile.name, selected: this.selected('connection', host.profile.hostId),
                action: () => this.showConnection(host.profile.hostId) })
            }, (host: HostSnapshot) => host.profile.hostId + '/' + host.state + '/' + host.profile.name)
          }

          Text(localized($r('app.string.settings_group_about')))
            .fontSize(SECTION_HEADER.fontSize)
            .lineHeight(lineHeightFp(SECTION_HEADER))
            .fontWeight(SECTION_HEADER.fontWeight)
            .fontColor($r('app.color.orca_secondary'))
            .padding({ left: 6, top: 18, bottom: 6 })
          GroupedCard() {
            IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.settings_about')), detail: this.version,
              selected: this.selected('about'), action: () => this.openSetting('about') })
            this.line()
            if (this.wide) {
              IconListRow({ glyph: $r('app.media.ui_shield_alert'), label: localized($r('app.string.settings_privacy')),
                selected: this.selected('privacy'), action: () => this.openSetting('privacy') })
            } else {
              this.externalLinkRow($r('app.media.ui_shield_alert'), localized($r('app.string.settings_privacy')),
                () => this.openSetting('privacy'))
            }
          }
        }.width('100%').constraintSize({ maxWidth: 640 })
          .padding({ left: SCREEN_INSET, right: SCREEN_INSET,
            bottom: withGestureBottom(20, this.gestureBottom, this.keyboardVisible) })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width(this.wide ? this.listWidth : '100%').height('100%').padding({ top: this.titleInset })
      .backgroundColor(this.wide && !this.expandedDesktop ? $r('app.color.orca_list_surface') : $r('app.color.orca_grouped'))
  }

  build() {
    Row() {
      if (this.wide) {
        this.categories()
        this.listDivider()
        Column() {
          PageTitle({ title: this.detailTitle(), showBack: false })
          Column() {
            this.settingsContent()
          }.width('100%').layoutWeight(1)
        }.layoutWeight(1).height('100%').padding({ top: this.titleInset }).backgroundColor($r('app.color.orca_grouped'))
      } else {
        Column() {
          this.categories()
        }.width('100%').height('100%')
        .bindSheet($$this.sheetOpen, this.settingsContent(), { title: { title: this.detailTitle().trim() || localized($r('app.string.settings_title')) },
          height: this.sheetHeight(), showClose: true, preferType: SheetType.BOTTOM,
          blurStyle: surfaceSheetBlurStyle(),
          backgroundColor: surfaceSheetBackground(this.theme === 'dark'), onDisappear: () => this.sheetClosed()
        })
      }
    }.width('100%').height('100%')
  }
}

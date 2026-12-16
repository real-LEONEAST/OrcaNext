import { bundleManager, common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { HostSnapshot, OrcaClientService } from '../app/OrcaClientService';
import { AgentLiveView } from '../app/AgentLiveView';
import { AgentNotify } from '../app/AgentNotify';
import { HarmonyPush } from '../app/HarmonyPush';
import { PageTitle } from './Chrome';
import { HostRow } from './HomePage';
import { AppLanguage, AppLanguageStore } from '../storage/AppLanguage';
import { ThemeMode } from './theme/Theme';
import { ThemeStore } from './theme/ThemeStore';
import { AccountUsageSheet } from './AccountUsageSheet';
import { ConnectionState } from '../session/HostSession';
import { setDiagnosticsRecording } from '../session/ConnectionDiagnostics';
import { AppLock } from '../security/AppLock';
import { SecurityPreferences } from '../security/SecurityPreferences';
import { IconListRow } from './IconControls';
import { HarmonyPushSheet } from './HarmonyPushSheet';
import { localized, localizedArgs } from './models/Localized';

const THEMES: ThemeMode[] = ['system', 'light', 'dark'];
type SettingsSheet = 'usage' | 'appearance' | 'language' | 'computers' | 'about' | 'push' | 'privacy';

@Component
export struct SettingsPage {
  @Require service?: OrcaClientService = undefined;
  @Prop wide: boolean = false;
  @Prop showBack: boolean = true;
  onBack: () => void = () => {};
  onDiagnostics: (id: string) => void = () => {};
  @StorageProp('orcaThemeMode') private themeMode: ThemeMode = 'system';
  @State private hosts: HostSnapshot[] = [];
  @State private version: string = '';
  @State private usageHost: string = '';
  @State private sheetOpen: boolean = false;
  @State private sheetKind: SettingsSheet = 'appearance';
  @State private notifyEnabled: boolean = true;
  @State private notifyPermission: boolean = false;
  @State private languageMode: AppLanguage = 'system';
  @StorageProp('orcaLanguageEpoch') private languageEpoch: number = 0;
  @State private appLockEnabled: boolean = false;
  @State private diagnosticsEnabled: boolean = false;
  private openDiagnosticAfterClose: string = '';
  private stopObserving?: () => void;

  aboutToAppear(): void {
    this.stopObserving = this.service!.observeHosts(() => this.hosts = this.service!.listHostSnapshots());
    this.notifyEnabled = this.notifier()?.enabled() ?? true;
    this.notifier()?.permissionGranted().then(granted => this.notifyPermission = granted).catch(() => {});
    this.languageMode = this.languageStore()?.mode() ?? 'system';
    this.appLockEnabled = this.security()?.appLockEnabled() ?? false;
    this.diagnosticsEnabled = this.security()?.diagnosticsEnabled() ?? false;
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      .then(info => this.version = info.versionName)
      .catch(() => this.version = localized($r('app.string.settings_read_version_failed')));
  }

  aboutToDisappear(): void {
    this.stopObserving?.();
  }

  private setTheme(mode: ThemeMode): void {
    this.getUIContext().getSharedLocalStorage()?.get<ThemeStore>('orcaThemeStore')?.set(mode).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_save_appearance_failed')) });
    });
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

  private push(): HarmonyPush | undefined {
    return this.getUIContext().getSharedLocalStorage()?.get<HarmonyPush>('orcaHarmonyPush');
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

  private setLanguage(mode: AppLanguage): void {
    this.languageStore()?.set(mode);
    this.languageMode = mode;
    const bump: () => void = () => AppStorage.setOrCreate('orcaLanguageEpoch',
      (AppStorage.get<number>('orcaLanguageEpoch') ?? 0) + 1);
    bump();
    setTimeout(bump, 400);
    setTimeout(bump, 1000);
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const want: Want = { bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name };
    context.restartApp(want).catch(() => {});
  }

  private liveViewStatus(): string {
    const view = this.getUIContext().getSharedLocalStorage()?.get<AgentLiveView>('orcaAgentLiveView');
    switch (view?.status()) {
      case 'active':
        return localized($r('app.string.liveview_active'));
      case 'disabled':
        return localized($r('app.string.liveview_disabled'));
      case 'unentitled':
        return localized($r('app.string.liveview_unentitled'));
      case 'unsupported':
        return localized($r('app.string.liveview_unsupported'));
      case 'ready':
        return localized($r('app.string.liveview_ready'));
      default:
        return localized($r('app.string.state_unavailable'));
    }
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

  private async copyPushToken(): Promise<void> {
    const token = (await this.push()?.deviceToken().catch(() => '')) ?? '';
    if (!token) {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_push_token_failed')) });
      return;
    }
    try {
      await pasteboard.getSystemPasteboard().setData(
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, token));
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_push_token_copied')) });
    } catch {
      this.getUIContext().getPromptAction().showToast({ message: localized($r('app.string.toast_push_token_failed')) });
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
  groupTitle(title: string) {
    Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_muted'))
      .padding({ left: 10, top: 16, bottom: 6 })
  }

  @Builder
  line() {
    Divider().strokeWidth(0.5).color($r('app.color.orca_outline')).margin({ left: 43, right: 12 })
  }

  @Builder
  appearance() {
    Column() {
      ForEach(THEMES, (mode: ThemeMode, index: number) => {
        if (index > 0) {
          this.line()
        }
        IconListRow({ glyph: $r('app.media.ui_sun'), label: this.themeText(mode), selected: mode === this.themeMode,
          arrow: false, action: () => this.setTheme(mode) })
      }, (mode: ThemeMode) => mode)
    }.width('100%').padding({ left: 12, right: 12 })
  }

  @Builder
  computers() {
    Scroll() {
      Column() {
        ForEach(this.hosts.map(host => host.profile.hostId), (id: string) => {
          HostRow({ host: this.hosts.find(host => host.profile.hostId === id)!,
            service: this.service, settings: true, onDiagnostics: (hostId: string) => {
              this.openDiagnosticAfterClose = hostId;
              this.sheetOpen = false;
            } })
        }, (id: string) => id)
        if (!this.hosts.length) {
          Text($r('app.string.settings_computers_hint')).fontSize(14).fontColor($r('app.color.orca_muted')).padding(16)
        }
      }.width('100%')
    }.width('100%').align(Alignment.Top)
  }

  @Builder
  about() {
    Column({ space: 8 }) {
      Text('OrcaNext').fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      Text($r('app.string.settings_tagline')).fontSize(14).fontColor($r('app.color.orca_muted'))
      Text(localizedArgs($r('app.string.settings_version'), this.version)).fontSize(14).fontColor($r('app.color.orca_muted'))
      Text($r('app.string.settings_license')).fontSize(14).fontColor($r('app.color.orca_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
  }

  private openSheet(kind: SettingsSheet): void {
    this.sheetKind = kind;
    this.sheetOpen = true;
  }

  private sheetTitle(): string {
    switch (this.sheetKind) {
      case 'usage': return localized($r('app.string.settings_usage'));
      case 'computers': return localized($r('app.string.settings_host_preferences'));
      case 'about': return localized($r('app.string.settings_about'));
      case 'push': return localized($r('app.string.settings_offline_notifications'));
      case 'privacy': return localized($r('app.string.settings_privacy'));
      case 'language': return localized($r('app.string.settings_language'));
      default: return localized($r('app.string.settings_appearance'));
    }
  }

  @Builder
  languageOptions() {
    Column() {
      IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.language_system')),
        selected: this.languageMode === 'system', arrow: false, action: () => this.setLanguage('system') })
      this.line()
      IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.language_zh')),
        selected: this.languageMode === 'zh-Hans', arrow: false, action: () => this.setLanguage('zh-Hans') })
      this.line()
      IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.language_en')),
        selected: this.languageMode === 'en-US', arrow: false, action: () => this.setLanguage('en-US') })
    }.width('100%').padding({ left: 12, right: 12 })
  }

  @Builder
  privacy() {
    Scroll() {
      Text($r('app.string.settings_privacy_text')).fontSize(14).lineHeight(22).fontColor($r('app.color.orca_ink'))
        .width('100%').padding(16)
    }.width('100%').align(Alignment.Top)
  }

  @Builder
  settingsSheet() {
    if (this.sheetKind === 'usage') {
      AccountUsageSheet({ service: this.service, hostId: this.usageHost })
    } else if (this.sheetKind === 'computers') {
      this.computers()
    } else if (this.sheetKind === 'about') {
      this.about()
    } else if (this.sheetKind === 'push') {
      HarmonyPushSheet({ push: this.push() })
    } else if (this.sheetKind === 'privacy') {
      this.privacy()
    } else if (this.sheetKind === 'language') {
      this.languageOptions()
    } else {
      this.appearance()
    }
  }

  build() {
    Column() {
      PageTitle({ title: localized($r('app.string.settings_title')), showBack: !this.wide && this.showBack, onBack: this.onBack })
      Text(this.languageEpoch.toString()).visibility(Visibility.None).height(0)
      Scroll() {
        Column() {
          this.groupTitle(localized($r('app.string.settings_group_preferences')))
          Column() {
            IconListRow({ glyph: $r('app.media.ui_sun'), label: localized($r('app.string.settings_appearance')), detail: this.themeText(this.themeMode),
              action: () => this.openSheet('appearance') })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.settings_language')),
              detail: this.languageText(this.languageMode), action: () => this.openSheet('language') })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_activity'), label: localized($r('app.string.settings_system_notifications')),
              detail: this.notifyEnabled ? (this.notifyPermission ? localized($r('app.string.state_on')) : localized($r('app.string.state_pending_auth'))) : localized($r('app.string.state_off')), arrow: false,
              action: () => this.toggleNotify() })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_activity'), label: localized($r('app.string.settings_live_view')), detail: this.liveViewStatus(),
              arrow: false })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_settings'), label: localized($r('app.string.settings_app_lock')),
              detail: this.appLockEnabled ? localized($r('app.string.state_on')) : localized($r('app.string.state_off')), arrow: false, action: () => this.toggleAppLock() })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_activity'), label: localized($r('app.string.settings_diagnostics')),
              detail: this.diagnosticsEnabled ? localized($r('app.string.state_on')) : localized($r('app.string.state_off')), arrow: false,
              action: () => this.toggleDiagnostics() })
            this.line()
            IconListRow({ glyph: $r('app.media.nav_feed'), label: localized($r('app.string.settings_offline_notifications')), action: () => this.openSheet('push') })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_send'), label: localized($r('app.string.settings_push_token')),
              arrow: false, action: () => this.copyPushToken() })
            this.line()
            IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.settings_privacy')), action: () => this.openSheet('privacy') })
          }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))

          this.groupTitle(localized($r('app.string.settings_group_computers')))
          Column() {
            IconListRow({ glyph: $r('app.media.ui_monitor'), label: localized($r('app.string.settings_host_preferences')), action: () => this.openSheet('computers') })
            ForEach(this.hosts, (host: HostSnapshot) => {
              this.line()
              IconListRow({ glyph: $r('app.media.nav_usage'), label: localized($r('app.string.settings_usage')), detail: host.profile.name,
                available: host.state === ConnectionState.Connected, action: () => {
                  this.usageHost = host.profile.hostId;
                  this.openSheet('usage');
                } })
              this.line()
              IconListRow({ glyph: $r('app.media.ui_activity'), label: localized($r('app.string.settings_connection_diagnostics')), detail: host.profile.name,
                action: () => this.onDiagnostics(host.profile.hostId) })
            }, (host: HostSnapshot) => host.profile.hostId + '/' + host.state + '/' + host.profile.name)
          }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))

          this.groupTitle(localized($r('app.string.settings_group_about')))
          Column() {
            IconListRow({ glyph: $r('app.media.ui_info'), label: localized($r('app.string.settings_about')), detail: this.version,
              action: () => this.openSheet('about') })
          }.width('100%').borderRadius(13).clip(true).backgroundColor($r('app.color.orca_panel'))
        }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 12, right: 12, bottom: 16 })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.wide ? $r('app.color.orca_list_surface') : $r('app.color.orca_grouped'))
    .bindSheet($$this.sheetOpen, this.settingsSheet(), { title: { title: this.sheetTitle() },
      height: this.sheetKind === 'usage' || this.sheetKind === 'push' || this.sheetKind === 'privacy' ?
        SheetSize.LARGE : this.sheetKind === 'computers' ? '55%' : 235,
      showClose: true, preferType: SheetType.BOTTOM,
      backgroundColor: this.sheetKind === 'usage' || this.sheetKind === 'push' || this.sheetKind === 'privacy' ?
        $r('app.color.orca_grouped') : $r('app.color.orca_panel'), onDisappear: () => {
        if (this.openDiagnosticAfterClose) {
          const id = this.openDiagnosticAfterClose;
          this.openDiagnosticAfterClose = '';
          this.onDiagnostics(id);
        }
      } })
  }
}

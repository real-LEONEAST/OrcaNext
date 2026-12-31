import { Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { launchTiming } from '../session/RecoveryMetrics';
import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { OrcaClientService } from '../app/OrcaClientService';
import { AgentNotify } from '../app/AgentNotify';
import { parsePairingUri } from '../protocol/PairingUri';
import { bindResourceManager } from '../ui/models/Localizer';
import { AppLanguageStore } from '../storage/AppLanguage';
import { LaunchPlaceStore } from '../storage/LaunchPlaceStore';
import { setDiagnosticsRecording } from '../session/ConnectionDiagnostics';
import { AppLock } from '../security/AppLock';
import { SecurityPreferences } from '../security/SecurityPreferences';
import { ThemeStore } from '../ui/theme/ThemeStore';
import { WindowSafeArea } from '../ui/theme/WindowSafeArea';

export default class EntryAbility extends UIAbility {
  private client?: OrcaClientService;
  private notify?: AgentNotify;
  private readonly ui = new LocalStorage();
  private disposed = false;
  private openingClient = false;
  private backgrounded = false;
  private stageGeneration = 0;
  private theme?: ThemeStore;
  private safeArea?: WindowSafeArea;
  private stopHosts?: () => void;
  private appLock?: AppLock;
  private language?: AppLanguageStore;
  private launch?: LaunchPlaceStore;
  private started = 0;

  onCreate(want: Want): void {
    this.started = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
    launchTiming.begin(this.started);
    bindResourceManager(this.context.resourceManager);
    this.launch = new LaunchPlaceStore(this.context);
    this.ui.setOrCreate('orcaLaunchPlace', this.launch);
    this.language = AppLanguageStore.open(this.context);
    this.ui.setOrCreate('orcaAppLanguage', this.language);
    this.ui.setOrCreate('pairingUri', '');
    this.ui.setOrCreate('orcaForeground', 0);
    this.ui.setOrCreate('orcaAgentClick', '');
    this.ui.setOrCreate('orcaIsForeground', false);
    AppStorage.setOrCreate('orcaIsForeground', false);
    this.ui.setOrCreate('orcaSecurityReady', false);
    this.ui.setOrCreate('orcaLocked', false);
    this.openSecurity();
    this.receivePairing(want);
    this.receiveAgent(want);
  }

  private openSecurity(): void {
    SecurityPreferences.open(this.context).then((prefs: SecurityPreferences) => {
      const lock = AppLock.open(prefs);
      this.appLock = lock;
      setDiagnosticsRecording(prefs.diagnosticsEnabled());
      this.ui.setOrCreate('orcaSecurity', prefs);
      this.ui.setOrCreate('orcaAppLock', lock);
      this.ui.set('orcaSecurityReady', true);
      this.ui.set('orcaLocked', lock.isLocked());
      hilog.info(0x0000, 'OrcaNext', 'Security ready: privacy=%{public}s lock=%{public}s',
        prefs.privacyAccepted() ? 'yes' : 'no', lock.enabled() ? 'on' : 'off');
    }).catch(() => {
      // Fail open on local storage errors so a broken preference never traps the user.
      hilog.warn(0x0000, 'OrcaNext', 'Unable to read security preferences');
      this.ui.set('orcaSecurityReady', true);
    });
  }

  onNewWant(want: Want): void {
    this.receivePairing(want);
    this.receiveAgent(want);
  }

  onForeground(): void {
    const resume = this.backgrounded;
    this.backgrounded = false;
    if (resume) this.client?.onForeground();
    this.ui.setOrCreate('orcaIsForeground', true);
    AppStorage.setOrCreate('orcaIsForeground', true);
    this.ui.set('orcaForeground', (this.ui.get<number>('orcaForeground') ?? 0) + 1);
    this.maybeRequestNotifyPermission();
    this.safeArea?.refresh();
    this.theme?.syncBars();
  }

  private maybeRequestNotifyPermission(): void {
    this.notify?.requestPermissionOnce((this.client?.listHosts().length ?? 0) > 0);
  }

  onMemoryLevel(): void {
    this.client?.chatTails.trim();
    this.client?.onMemoryPressure?.();
  }

  onBackground(): void {
    this.backgrounded = true;
    this.launch?.background();
    this.client?.onBackground();
    this.ui.setOrCreate('orcaIsForeground', false);
    AppStorage.setOrCreate('orcaIsForeground', false);
    this.appLock?.background();
    this.ui.set('orcaLocked', this.appLock?.isLocked() ?? false);
    this.client?.chatTails.flush().catch(() => {});
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    if (!this.client && !this.openingClient) {
      this.openClient();
    }
    this.theme = this.theme ?? new ThemeStore(this.context);
    this.ui.setOrCreate('orcaThemeStore', this.theme);
    const mainWindow = windowStage.getMainWindowSync();
    const generation = ++this.stageGeneration;
    this.theme.open().catch(() => {
      hilog.warn(0x0000, 'OrcaNext', 'Unable to restore theme preference');
    });
    // Leave PC and 2-in-1 devices in their native freeform window mode.
    const nativeDesktop = deviceInfo.deviceType === '2in1' || deviceInfo.deviceType === 'pc';
    const layout = nativeDesktop ? Promise.resolve(false) :
      mainWindow.setWindowLayoutFullScreen(true).then(() => true).catch((error: BusinessError) => {
        hilog.warn(0x0000, 'OrcaNext', 'setWindowLayoutFullScreen failed code=%{public}d', error.code);
        return false;
      });
    layout.then(immersive => {
      if (generation !== this.stageGeneration) {
        return;
      }
      windowStage.loadContent('pages/Index', this.ui, (error) => {
        if (generation !== this.stageGeneration) {
          return;
        }
        if (error.code) {
          hilog.error(0x0000, 'OrcaNext', 'Failed to load Index (%{public}d)', error.code);
          return;
        }
        this.safeArea = new WindowSafeArea(mainWindow, this.ui);
        this.ui.setOrCreate('orcaWindowSafeArea', this.safeArea);
        this.safeArea.start(immersive);
        this.theme?.bindWindow(mainWindow);
      });
    });
  }

  onConfigurationUpdate(configuration: Configuration): void {
    this.theme?.configurationChanged(configuration.colorMode);
    this.safeArea?.refresh();
  }

  onWindowStageWillDestroy(_windowStage: window.WindowStage): void {
    // Cancel pending layout/loadContent callbacks and detach while the native window is still valid.
    this.stopWindowTracking();
  }

  private stopWindowTracking(): void {
    this.stageGeneration++;
    this.safeArea?.stop();
    this.safeArea = undefined;
  }

  onWindowStageDestroy(): void {
    this.launch?.dispose();
    this.stopWindowTracking();
    this.theme?.bindWindow();
    this.ui.delete('orcaWindowSafeArea');
    this.ui.delete('orcaWindow');
  }

  private openClient(): void {
    this.openingClient = true;
    OrcaClientService.open(this.context).then((client: OrcaClientService) => {
      if (this.disposed) {
        client.disconnectAll();
      } else {
        this.client = client;
        if (this.backgrounded) {
          client.onBackground();
        }
        AgentNotify.open(this.context).then((notify: AgentNotify) => {
          if (!this.disposed) {
            this.notify = notify;
            this.ui.setOrCreate('orcaAgentNotify', notify);
            this.maybeRequestNotifyPermission();
          }
        }).catch(() => {
          hilog.warn(0x0000, 'OrcaNext', 'Unable to open the system notification settings');
        });
        let known = client.listHosts().map(host => host.hostId);
        this.stopHosts = client.observeHosts(() => {
          const ids = client.listHosts().map(host => host.hostId);
          known.filter(id => !ids.includes(id)).forEach(id => this.launch?.removeHost(id));
          known = ids;
          this.maybeRequestNotifyPermission();
        });
        this.ui.setOrCreate('orcaClient', client);
        this.ui.setOrCreate('clientFailed', false);
        this.ui.setOrCreate('clientReady', true);
        client.connectSavedHosts(this.started);
      }
    }).catch(() => {
      this.ui.setOrCreate('clientFailed', true);
      hilog.error(0x0000, 'OrcaNext', 'Host store initialization failed');
    }).finally(() => {
      this.openingClient = false;
    });
  }

  async onDestroy(): Promise<void> {
    this.disposed = true;
    this.launch?.dispose();
    this.stopHosts?.();
    this.stopHosts = undefined;
    // Drain already queued manual choices. System teardown never sets a manual pause.
    await this.client?.drafts.storage?.flush();
    await this.client?.chatTails.flush().catch(() => {});
    await this.client?.disconnectAll();
  }

  private receiveAgent(want: Want): void {
    const hint = want.parameters?.['orcanextAgent'];
    if (typeof hint === 'string' && hint) {
      this.launch?.cancel();
      this.ui.set('orcaAgentClick', hint);
    }
  }

  private receivePairing(want: Want): void {
    const uri = want.uri?.trim();
    if (uri && /^orca:\/\/pair[/?#]/i.test(uri)) {
      this.launch?.cancel();
      if (parsePairingUri(uri)) {
        this.ui.set('pairingUri', uri);
      }
    }
  }
}

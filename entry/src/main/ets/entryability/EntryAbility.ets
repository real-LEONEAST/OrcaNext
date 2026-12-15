import { Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { OrcaClientService } from '../app/OrcaClientService';
import { AgentLiveView } from '../app/AgentLiveView';
import { AgentNotify } from '../app/AgentNotify';
import { HarmonyPush } from '../app/HarmonyPush';
import { HarmonyPushDevice } from '../app/HarmonyPushDevice';
import { parsePairingUri } from '../protocol/PairingUri';
import { pushHint } from '../rpc/HarmonyPushRpc';
import { bindResourceManager } from '../ui/models/Localizer';
import { AppLanguageStore } from '../storage/AppLanguage';
import { HarmonyPushSettings } from '../storage/HarmonyPushSettings';
import { setDiagnosticsRecording } from '../session/ConnectionDiagnostics';
import { AppLock } from '../security/AppLock';
import { SecurityPreferences } from '../security/SecurityPreferences';
import { ThemeStore } from '../ui/theme/ThemeStore';
import { WindowSafeArea } from '../ui/theme/WindowSafeArea';

export default class EntryAbility extends UIAbility {
  private client?: OrcaClientService;
  private push?: HarmonyPush;
  private notify?: AgentNotify;
  private liveView?: AgentLiveView;
  private readonly ui = new LocalStorage();
  private disposed = false;
  private openingClient = false;
  private stageGeneration = 0;
  private theme?: ThemeStore;
  private safeArea?: WindowSafeArea;
  private stopHosts?: () => void;
  private appLock?: AppLock;
  private language?: AppLanguageStore;

  onCreate(want: Want): void {
    bindResourceManager(this.context.resourceManager);
    this.ui.setOrCreate('pairingUri', '');
    this.ui.setOrCreate('orcaForeground', 0);
    this.ui.setOrCreate('orcaPushClick', '');
    this.ui.setOrCreate('orcaAgentClick', '');
    this.ui.setOrCreate('orcaIsForeground', false);
    this.ui.setOrCreate('orcaSecurityReady', false);
    this.ui.setOrCreate('orcaLocked', false);
    this.openSecurity();
    this.receivePairing(want);
    this.receivePush(want);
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
    this.receivePush(want);
    this.receiveAgent(want);
  }

  onForeground(): void {
    this.client?.onForeground();
    this.push?.refresh();
    this.ui.setOrCreate('orcaIsForeground', true);
    this.ui.set('orcaForeground', (this.ui.get<number>('orcaForeground') ?? 0) + 1);
    this.maybeRequestNotifyPermission();
    this.safeArea?.refresh();
    this.theme?.syncBars();
  }

  private maybeRequestNotifyPermission(): void {
    this.notify?.requestPermissionOnce((this.client?.listHosts().length ?? 0) > 0);
  }

  onBackground(): void {
    this.ui.setOrCreate('orcaIsForeground', false);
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
    // Leave 2-in-1 devices in their native freeform window mode.
    const layout = deviceInfo.deviceType === '2in1' ? Promise.resolve(false) :
      mainWindow.setWindowLayoutFullScreen(true).then(() => true).catch(() => false);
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

  onWindowStageDestroy(): void {
    this.stageGeneration++;
    this.safeArea?.stop();
    this.safeArea = undefined;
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
        const push = new HarmonyPush(client, new HarmonyPushDevice(this));
        this.push = push;
        this.ui.setOrCreate('orcaHarmonyPush', push);
        client.onPushHostRemoval(hostId => push.beforeRemoveHost(hostId));
        push.start(HarmonyPushSettings.open(this.context));
        AgentNotify.open(this.context).then((notify: AgentNotify) => {
          if (!this.disposed) {
            this.notify = notify;
            this.ui.setOrCreate('orcaAgentNotify', notify);
            this.maybeRequestNotifyPermission();
          }
        }).catch(() => {
          hilog.warn(0x0000, 'OrcaNext', 'Unable to open the system notification settings');
        });
        this.stopHosts = client.observeHosts(() => this.maybeRequestNotifyPermission());
        AppLanguageStore.open(this.context).then((language: AppLanguageStore) => {
          if (!this.disposed) {
            this.language = language;
            this.ui.setOrCreate('orcaAppLanguage', language);
          }
        }).catch(() => {});
        this.liveView = AgentLiveView.open(this.context);
        this.ui.setOrCreate('orcaAgentLiveView', this.liveView);
        this.ui.setOrCreate('orcaClient', client);
        this.ui.setOrCreate('clientFailed', false);
        this.ui.setOrCreate('clientReady', true);
        client.connectSavedHosts();
      }
    }).catch(() => {
      this.ui.setOrCreate('clientFailed', true);
      hilog.error(0x0000, 'OrcaNext', 'Host store initialization failed');
    }).finally(() => {
      this.openingClient = false;
    });
  }

  onDestroy(): void {
    this.disposed = true;
    this.stopHosts?.();
    this.stopHosts = undefined;
    this.push?.stop();
    this.liveView?.stop().catch(() => {});
    this.client?.disconnectAll();
  }

  private receivePush(want: Want): void {
    const hint = pushHint(want.parameters?.['orcanextPush']);
    if (hint) this.ui.set('orcaPushClick', hint);
  }

  private receiveAgent(want: Want): void {
    const hint = want.parameters?.['orcanextAgent'];
    if (typeof hint === 'string' && hint) {
      this.ui.set('orcaAgentClick', hint);
    }
  }

  private receivePairing(want: Want): void {
    const uri = want.uri?.trim();
    if (uri && /^orca:\/\/pair[/?#]/i.test(uri) && parsePairingUri(uri)) {
      this.ui.set('pairingUri', uri);
    }
  }
}

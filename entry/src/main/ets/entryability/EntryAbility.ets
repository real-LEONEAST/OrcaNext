import { Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { OrcaClientService } from '../app/OrcaClientService';
import { parsePairingUri } from '../protocol/PairingUri';
import { ThemeStore } from '../ui/theme/ThemeStore';
import { WindowSafeArea } from '../ui/theme/WindowSafeArea';

export default class EntryAbility extends UIAbility {
  private client?: OrcaClientService;
  private readonly ui = new LocalStorage();
  private disposed = false;
  private openingClient = false;
  private stageGeneration = 0;
  private theme?: ThemeStore;
  private safeArea?: WindowSafeArea;

  onCreate(want: Want): void {
    this.ui.setOrCreate('pairingUri', '');
    this.ui.setOrCreate('orcaForeground', 0);
    this.receivePairing(want);
  }

  onNewWant(want: Want): void {
    this.receivePairing(want);
  }

  onForeground(): void {
    this.client?.onForeground();
    this.ui.set('orcaForeground', (this.ui.get<number>('orcaForeground') ?? 0) + 1);
    this.safeArea?.refresh();
    this.theme?.syncBars();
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
    this.client?.disconnectAll();
  }

  private receivePairing(want: Want): void {
    const uri = want.uri?.trim();
    if (uri && /^orca:\/\/pair[/?#]/i.test(uri) && parsePairingUri(uri)) {
      this.ui.set('pairingUri', uri);
    }
  }
}

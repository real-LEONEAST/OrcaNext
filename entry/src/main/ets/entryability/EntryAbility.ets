import { UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { OrcaClientService } from '../app/OrcaClientService';
import { parsePairingUri } from '../protocol/PairingUri';
import { ThemeStore } from '../ui/theme/ThemeStore';

export default class EntryAbility extends UIAbility {
  private client?: OrcaClientService;
  private readonly ui = new LocalStorage();
  private disposed = false;

  onCreate(want: Want): void {
    this.ui.setOrCreate('pairingUri', '');
    this.receivePairing(want);
  }

  onNewWant(want: Want): void {
    this.receivePairing(want);
  }

  onForeground(): void {
    this.client?.onForeground();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    OrcaClientService.open(this.context).then((client: OrcaClientService) => {
      if (this.disposed) {
        client.disconnectAll();
      } else {
        this.client = client;
        this.ui.setOrCreate('orcaClient', client);
        this.ui.setOrCreate('clientReady', true);
        client.connectSavedHosts();
      }
    }).catch(() => {
      this.ui.setOrCreate('clientFailed', true);
      hilog.error(0x0000, 'OrcaNext', 'Host store initialization failed');
    });
    const theme = new ThemeStore(this.context);
    this.ui.setOrCreate('orcaThemeStore', theme);
    windowStage.loadContent('pages/Index', this.ui, (error) => {
      if (error.code) {
        hilog.error(0x0000, 'OrcaNext', 'Failed to load Index (%{public}d)', error.code);
      } else if (!this.disposed) {
        theme.open().catch(() => {
          hilog.warn(0x0000, 'OrcaNext', 'Unable to restore theme preference');
        });
      }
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

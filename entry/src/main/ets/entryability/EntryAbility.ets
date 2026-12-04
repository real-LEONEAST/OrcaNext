import { UIAbility } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { OrcaClientService } from '../app/OrcaClientService';

export default class EntryAbility extends UIAbility {
  private client?: OrcaClientService;
  private readonly ui = new LocalStorage();
  private disposed = false;

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.ui.setOrCreate('clientReady', false);
    OrcaClientService.open(this.context).then((client: OrcaClientService) => {
      if (this.disposed) {
        client.disconnect();
      } else {
        this.client = client;
        this.ui.setOrCreate('orcaClient', client);
        this.ui.set('clientReady', true);
      }
    }).catch(() => hilog.error(0x0000, 'OrcaNext', 'Host store initialization failed'));
    windowStage.loadContent('pages/Index', this.ui, (error) => {
      if (error.code) {
        hilog.error(0x0000, 'OrcaNext', 'Failed to load Index (%{public}d)', error.code);
      }
    });
  }

  onDestroy(): void {
    this.disposed = true;
    this.client?.disconnect();
  }
}

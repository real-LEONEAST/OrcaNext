import { OrcaClientService } from '../app/OrcaClientService';
import { BotConversation, Worktree } from '../rpc/RuntimeRpc';
import { HostProfile } from '../storage/HostStores';
import { BACKGROUND, INK, Notice } from '../ui/Chrome';
import { BotConversationsPage } from '../ui/BotConversationsPage';
import { HomePage } from '../ui/HomePage';
import { PairingSheet } from '../ui/PairingSheet';
import { SessionDetailPage } from '../ui/SessionDetailPage';
import { WorkspaceListPage } from '../ui/WorkspaceListPage';

@Entry({ useSharedStorage: true })
@Component
struct Index {
  @LocalStorageProp('clientReady') @Watch('clientAvailable') clientReady: boolean = false;
  @LocalStorageProp('clientFailed') clientFailed: boolean = false;
  @LocalStorageLink('pairingUri') @Watch('receivePairing') pairingUri: string = '';
  @State private host?: HostProfile = undefined;
  @State private worktree?: Worktree = undefined;
  @State private showingBots: boolean = false;
  @State private botChat?: BotConversation = undefined;
  @State private repoId: string = '';
  @State private sheetOpen: boolean = false;
  @State private pairing: boolean = false;
  @State private pairingSeed: string = '';
  private client?: OrcaClientService;

  aboutToAppear(): void {
    this.clientAvailable();
  }

  onBackPress(): boolean {
    if (this.sheetOpen) {
      if (!this.pairing) {
        this.sheetOpen = false;
      }
      return true;
    }
    if (this.worktree) {
      this.worktree = undefined;
      return true;
    }
    if (this.botChat) {
      this.botChat = undefined;
      return true;
    }
    if (this.showingBots) {
      this.showingBots = false;
      return true;
    }
    if (this.host) {
      this.host = undefined;
      return true;
    }
    return false;
  }

  private clientAvailable(): void {
    if (this.clientReady) {
      this.client = this.getUIContext().getSharedLocalStorage()?.get<OrcaClientService>('orcaClient');
      this.receivePairing();
    }
  }

  private receivePairing(): void {
    if (this.client && this.pairingUri && !this.pairing) {
      this.pairingSeed = this.pairingUri;
      this.pairingUri = '';
      this.sheetOpen = true;
    }
  }

  private openHost(host: HostProfile): void {
    this.worktree = undefined;
    this.repoId = '';
    this.showingBots = false;
    this.botChat = undefined;
    this.host = host;
  }

  @Builder
  pairingContent() {
    if (this.client) {
      PairingSheet({
        service: this.client, seed: this.pairingSeed, pairing: this.$pairing,
        onPaired: (host: HostProfile) => {
          this.openHost(host);
          this.sheetOpen = false;
        }
      })
    }
  }

  build() {
    Column() {
      if (this.clientReady && this.client) {
        if (this.host && this.worktree) {
          SessionDetailPage({
            service: this.client, hostId: this.host.hostId, worktree: this.worktree,
            onBack: () => this.worktree = undefined
          })
        } else if (this.host && this.showingBots) {
          BotConversationsPage({
            service: this.client, hostId: this.host.hostId, openChat: this.$botChat,
            onBack: () => this.showingBots = false
          })
        } else if (this.host) {
          WorkspaceListPage({
            service: this.client, hostId: this.host.hostId, hostName: this.host.name, repoId: this.$repoId,
            onBack: () => this.host = undefined,
            onBots: () => this.showingBots = true,
            onOpen: (worktree: Worktree) => this.worktree = worktree
          })
        } else {
          HomePage({
            service: this.client,
            onAdd: () => this.sheetOpen = true,
            onOpen: (host: HostProfile) => this.openHost(host)
          })
        }
      } else {
        Column({ space: 14 }) {
          Text('OrcaNext').fontSize(32).fontWeight(FontWeight.Bold).fontColor(INK)
          Notice({ title: this.clientFailed ? '无法读取电脑列表' : '正在读取电脑列表…',
            detail: this.clientFailed ? '请退出并重新打开应用。' : '' })
        }
        .alignItems(HorizontalAlign.Start).width('100%').padding(20)
      }
    }
    .width('100%').height('100%').backgroundColor(BACKGROUND)
    .bindSheet($$this.sheetOpen, this.pairingContent(), {
      height: SheetSize.LARGE,
      showClose: true,
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.pairing) {
          action.dismiss();
        }
      },
      onDisappear: () => {
        this.pairingSeed = '';
        this.receivePairing();
      }
    })
  }
}

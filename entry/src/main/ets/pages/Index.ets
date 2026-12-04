import { OrcaClientService } from '../app/OrcaClientService';
import { BotConversation, Worktree } from '../rpc/RuntimeRpc';
import { HostProfile } from '../storage/HostStores';
import { ConnectionState } from '../session/HostSession';
import { Notice } from '../ui/Chrome';
import { BotConversationsPage } from '../ui/BotConversationsPage';
import { HomePage } from '../ui/HomePage';
import { PairingSheet } from '../ui/PairingSheet';
import { SessionDetailPage } from '../ui/SessionDetailPage';
import { WorkspaceListPage } from '../ui/WorkspaceListPage';
import { contentMaxWidth } from '../ui/theme/Theme';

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
  @State private contentWidth: number | string = '100%';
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

  private openHost(host: HostProfile, bots: boolean = false): void {
    this.client!.selectHost(host.hostId);
    this.worktree = undefined;
    this.repoId = '';
    this.showingBots = bots;
    this.botChat = undefined;
    this.host = host;
    const state = this.client!.getHostSnapshot(host.hostId)?.state;
    if (state === ConnectionState.Idle || state === ConnectionState.Failed) {
      this.client!.connect(host.hostId).catch(() => {});
    }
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

  @Builder
  page() {
    Column() {
      if (this.clientReady && this.client) {
        if (this.host) {
          ForEach([this.host], (host: HostProfile) => {
            if (this.worktree) {
              SessionDetailPage({
                service: this.client, hostId: host.hostId, worktree: this.worktree,
                onBack: () => this.worktree = undefined
              })
            } else if (this.showingBots) {
              BotConversationsPage({
                service: this.client, hostId: host.hostId, openChat: this.$botChat,
                onSwitchHost: (profile: HostProfile) => this.openHost(profile, true),
                onBack: () => this.showingBots = false
              })
            } else {
              WorkspaceListPage({
                service: this.client, hostId: host.hostId, repoId: this.$repoId,
                onSwitchHost: (profile: HostProfile) => this.openHost(profile),
                onBack: () => this.host = undefined,
                onBots: () => this.showingBots = true,
                onOpen: (worktree: Worktree) => this.worktree = worktree
              })
            }
          }, (host: HostProfile) => host.hostId)
        } else {
          HomePage({
            service: this.client,
            onAdd: () => this.sheetOpen = true,
            onOpen: (host: HostProfile, bots: boolean) => this.openHost(host, bots)
          })
        }
      } else {
        Column({ space: 14 }) {
          Text('OrcaNext').fontSize(32).fontWeight(FontWeight.Bold).fontColor($r('app.color.orca_ink'))
          Notice({ title: this.clientFailed ? '无法读取电脑列表' : '正在读取电脑列表…',
            detail: this.clientFailed ? '请退出并重新打开应用。' : '' })
        }
        .alignItems(HorizontalAlign.Start).width('100%').padding(20)
      }
    }
    .width('100%').height('100%').constraintSize({ maxWidth: this.contentWidth })
  }

  build() {
    Row() {
      this.page()
    }
    .justifyContent(FlexAlign.Center)
    .width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
    .onAreaChange((_previous: Area, next: Area) => {
      this.contentWidth = contentMaxWidth(Number(next.width));
    })
    .bindSheet($$this.sheetOpen, this.pairingContent(), {
      height: SheetSize.LARGE,
      showClose: true,
      backgroundColor: $r('app.color.orca_background'),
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

import { OrcaClientService } from '../app/OrcaClientService';
import { WORKTREE_REPLAY, WorktreeCreateParams } from '../rpc/AgentControl';
import { Repo, Worktree } from '../rpc/RuntimeRpc';
import { RpcError } from '../rpc/RpcConnection';
import { actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { friendlyError } from './models/Presentation';

@Observed
export class WorkspaceCreateDraft {
  name: string = '';
  repoId: string = '';
  pending?: WorktreeCreateParams;
  busy: boolean = false;
  problem: string = '';
}

export function creatableRepo(repo: Repo): boolean {
  return (!repo.kind || repo.kind === 'git') && (!repo.hostId || repo.hostId === 'local');
}

@Component
export struct WorkspaceCreateSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop repos: Repo[] = [];
  @ObjectLink draft: WorkspaceCreateDraft;
  onCreated: (tree: Worktree) => void = () => {};
  @State private nameSeed: string = '';
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.nameSeed = this.draft.name;
    if (!this.repos.some(repo => repo.id === this.draft.repoId)) {
      this.draft.repoId = this.repos[0]?.id ?? '';
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async submit(): Promise<void> {
    const retry = this.draft.pending !== undefined;
    if (this.draft.busy || (!retry && (!this.draft.repoId || !this.draft.name.trim()))) {
      return;
    }
    this.draft.busy = true;
    this.draft.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      const status = await rpc.status();
      if (retry && !status.capabilities?.includes(WORKTREE_REPLAY)) {
        this.draft.problem = localized($r('app.string.create_verify_failed'));
        return;
      }
      const request = this.draft.pending ?? rpc.prepareWorktreeCreate(this.draft.repoId, this.draft.name);
      this.draft.pending = request;
      const outcome = await rpc.createWorktree(request, retry);
      this.draft.pending = undefined;
      this.draft.name = '';
      if (this.visible) {
        this.nameSeed = '';
        this.onCreated(outcome.worktree);
      }
    } catch (error) {
      const uncertain = !(error instanceof RpcError) ||
        ['timeout', 'disconnected', 'protocol', 'transport', 'send_failed'].includes(error.code);
      if (!retry && !uncertain) {
        this.draft.pending = undefined;
      }
      this.draft.problem = this.draft.pending ?
        localized($r('app.string.create_unconfirmed')) :
        friendlyError(error as Error, localized($r('app.string.create_failed')));
    } finally {
      this.draft.busy = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.repos.length) {
          Select(this.repos.map((repo): SelectOption => ({ value: repo.displayName })))
            .selected(this.repos.findIndex(repo => repo.id === this.draft.repoId))
            .value(this.repos.find(repo => repo.id === this.draft.repoId)?.displayName ?? localized($r('app.string.create_choose_repo')))
            .width('100%').accessibilityText(localized($r('app.string.create_choose_existing'))).focusBox(actionFocus())
            .enabled(!this.draft.busy && !this.draft.pending)
            .onSelect(index => this.draft.repoId = this.repos[index].id)
          TextInput({ text: this.nameSeed, placeholder: localized($r('app.string.ws_name_placeholder')) }).height(48).width('100%')
            .accessibilityText(localized($r('app.string.ws_name_placeholder'))).fontColor($r('app.color.orca_ink'))
            .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
            .enabled(!this.draft.busy && !this.draft.pending).onChange((value, preview) => {
              if (!preview?.value) {
                this.draft.name = value;
              }
            })
          Text($r('app.string.create_default_baseline'))
            .fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        if (this.draft.problem) {
          Text(this.draft.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        Button(this.draft.busy ? localized($r('app.string.create_creating')) :
        this.draft.pending ? localized($r('app.string.create_check')) :
          localized($r('app.string.create_open')))
          .constraintSize({ minHeight: 48 }).width('100%').backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary')).enabled(!this.draft.busy &&
            (!!this.draft.pending || (!!this.draft.repoId && !!this.draft.name.trim())))
          .onClick(() => this.submit()).focusBox(actionFocus(true))
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top)
  }
}

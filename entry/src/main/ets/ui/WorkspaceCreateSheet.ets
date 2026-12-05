import { OrcaClientService } from '../app/OrcaClientService';
import { WORKTREE_REPLAY, WorktreeCreateParams } from '../rpc/AgentControl';
import { Repo, Worktree } from '../rpc/RuntimeRpc';
import { RpcError } from '../rpc/RpcConnection';
import { actionFocus } from './Chrome';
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
        this.draft.problem = '这台电脑无法核对创建请求。请刷新工作区列表，检查是否已创建。';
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
        '尚未确认工作区是否创建。请核对这一次的结果，或在列表中检查。' :
        friendlyError(error as Error, '电脑未能创建工作区，请检查仓库与名称。');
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
            .value(this.repos.find(repo => repo.id === this.draft.repoId)?.displayName ?? '选择仓库')
            .width('100%').accessibilityText('选择已有仓库').focusBox(actionFocus())
            .enabled(!this.draft.busy && !this.draft.pending)
            .onSelect(index => this.draft.repoId = this.repos[index].id)
          TextInput({ text: this.nameSeed, placeholder: '工作区名称' }).height(48).width('100%')
            .accessibilityText('工作区名称').fontColor($r('app.color.orca_ink'))
            .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
            .enabled(!this.draft.busy && !this.draft.pending).onChange((value, preview) => {
              if (!preview?.value) {
                this.draft.name = value;
              }
            })
          Text('使用电脑配置的默认基线，跳过仓库的初始化脚本。')
            .fontSize(13).fontColor($r('app.color.orca_muted'))
        }
        if (this.draft.problem) {
          Text(this.draft.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        Button(this.draft.busy ? '正在处理…' : this.draft.pending ? '核对创建结果' : '创建并打开')
          .constraintSize({ minHeight: 48 }).width('100%').backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary')).enabled(!this.draft.busy &&
            (!!this.draft.pending || (!!this.draft.repoId && !!this.draft.name.trim())))
          .onClick(() => this.submit()).focusBox(actionFocus(true))
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top)
  }
}

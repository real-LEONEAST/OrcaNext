import { OrcaClientService } from '../app/OrcaClientService';
import { AgentChoice, AgentCreateParams, agentTitle } from '../rpc/AgentControl';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { actionFocus } from './Chrome';
import { friendlyError } from './models/Presentation';

@Observed
export class AgentLaunchDraft {
  pending?: AgentCreateParams;
  problem: string = '';
  busy: boolean = false;
}

@Component
export struct AgentLaunchSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop worktreeId: string = '';
  @ObjectLink draft: AgentLaunchDraft;
  onCreated: (sessionId: string, agent: string) => void = () => {};
  @State private choices: AgentChoice[] = [];
  @State private selected: string = '';
  @State private loading: boolean = true;
  @State private catalogProblem: string = '';
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.catalogProblem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).agentCatalog();
      if (!Array.isArray(result?.agents)) {
        throw new RpcError('protocol', 'Invalid agent catalog');
      }
      this.choices = result.agents.filter(choice => typeof choice.agent === 'string' && choice.agent.length > 0);
    } catch (error) {
      if (error instanceof RpcError && ['method_not_found', 'unknown_method', 'method_not_supported'].includes(error.code)) {
        this.choices = [{ agent: 'codex' }, { agent: 'claude' }];
      } else {
        this.catalogProblem = friendlyError(error as Error, '暂时无法读取这台电脑的 Agent。');
      }
    } finally {
      this.selected = this.draft.pending?.agent ?? this.choices[0]?.agent ?? '';
      this.loading = false;
    }
  }

  private finish(request: AgentCreateParams): void {
    this.draft.pending = undefined;
    this.draft.problem = '';
    if (this.visible) {
      this.onCreated(request.envelope.sessionId, request.agent);
    }
  }

  private async submit(): Promise<void> {
    if (this.draft.busy || (!this.selected && !this.draft.pending)) {
      return;
    }
    this.draft.busy = true;
    this.draft.problem = '';
    const worktree = 'id:' + this.worktreeId;
    const retry = this.draft.pending !== undefined;
    try {
      if (this.service!.getHostSnapshot(this.hostId)?.state !== ConnectionState.Connected) {
        throw new RpcError('disconnected', 'Host is offline');
      }
      const rpc = this.service!.rpcFor(this.hostId);
      let request = this.draft.pending;
      if (request) {
        const tabs = await rpc.listTabs(worktree).catch(() => undefined);
        const sessionId = request.envelope.sessionId;
        if (tabs?.tabs.some(tab => tab.sessionId === sessionId)) {
          this.finish(request);
          return;
        }
      } else {
        const support = await rpc.readAgentCreateSupport(worktree, this.selected);
        if (support?.supported !== true) {
          this.draft.problem = support?.reason === 'workspace-access' ? '这台电脑暂时无法打开工作区。' :
            support?.reason === 'chat-program' ? '请先在桌面 Orca 安装或配置这个 Agent。' :
            '这台电脑或工作区暂时无法启动此 Agent 的聊天。请检查桌面 Orca 的 Agent 设置。';
          return;
        }
        request = rpc.prepareAgentCreate(worktree, this.selected);
        this.draft.pending = request;
      }
      const result = await rpc.createAgent(request);
      if (result?.ok && result.value?.sessionId === request.envelope.sessionId) {
        this.finish(request);
      } else if (!retry && result?.ok === false && result.refusal?.createAttemptRefusedBeforeCommit === true) {
        this.draft.pending = undefined;
        this.draft.problem = '电脑拒绝创建会话。请检查工作区和 Agent 设置后重试。';
      } else {
        this.draft.problem = '会话可能已创建。请核对这一次的结果。';
      }
    } catch (error) {
      if (!retry && error instanceof RpcError &&
        ['method_not_found', 'method_not_supported', 'unknown_method', 'permission_denied', 'invalid_params'].includes(error.code)) {
        this.draft.pending = undefined;
      }
      this.draft.problem = this.draft.pending ? '尚未确认会话是否创建。连接恢复后可核对同一次请求。' :
        friendlyError(error as Error, '无法在这台电脑上创建会话。');
    } finally {
      this.draft.busy = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        if (this.draft.pending) {
          Text(agentTitle(this.draft.pending.agent)).fontSize(16).fontColor($r('app.color.orca_ink'))
        } else if (this.loading) {
          Text('正在读取 Agent…').fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (this.catalogProblem) {
          Text(this.catalogProblem).fontSize(14).fontColor($r('app.color.orca_danger'))
          Button('重试读取').onClick(() => this.load()).focusBox(actionFocus())
        } else if (this.choices.length) {
          Select(this.choices.map((choice): SelectOption => ({ value: agentTitle(choice.agent) })))
            .selected(this.choices.findIndex(choice => choice.agent === this.selected))
            .value(agentTitle(this.selected)).width('100%').accessibilityText('选择 Agent')
            .enabled(!this.draft.busy).focusBox(actionFocus())
            .onSelect(index => this.selected = this.choices[index].agent)
        } else {
          Text('这台电脑没有可选的聊天 Agent。').fontSize(14).fontColor($r('app.color.orca_muted'))
        }
        if (this.draft.problem) {
          Text(this.draft.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        Button(this.draft.busy ? '正在处理…' : this.draft.pending ? '核对创建结果' : '创建会话')
          .constraintSize({ minHeight: 48 }).width('100%').backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary')).enabled(!this.draft.busy && (!!this.selected || !!this.draft.pending))
          .onClick(() => this.submit()).focusBox(actionFocus(true))
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top)
  }
}

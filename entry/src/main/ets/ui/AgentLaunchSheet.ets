import { OrcaClientService } from '../app/OrcaClientService';
import { AgentChoice, AgentCreateParams, agentTitle } from '../rpc/AgentControl';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { actionFocus } from './Chrome';
import { localized } from './models/Localized';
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
        this.catalogProblem = friendlyError(error as Error, localized($r('app.string.aux_agents_unreadable')));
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
          this.draft.problem = support?.reason === 'workspace-access' ? localized($r('app.string.aux_workspace_unavailable')) :
            support?.reason === 'chat-program' ? localized($r('app.string.aux_install_agent')) :
            localized($r('app.string.aux_launch_unavailable'));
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
        this.draft.problem = localized($r('app.string.aux_create_rejected'));
      } else {
        this.draft.problem = localized($r('app.string.aux_create_maybe'));
      }
    } catch (error) {
      if (!retry && error instanceof RpcError &&
        ['method_not_found', 'method_not_supported', 'unknown_method', 'permission_denied', 'invalid_params'].includes(error.code)) {
        this.draft.pending = undefined;
      }
      this.draft.problem = this.draft.pending ? localized($r('app.string.aux_create_unconfirmed')) :
        friendlyError(error as Error, localized($r('app.string.aux_create_failed')));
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
          Text($r('app.string.aux_reading_agents')).fontSize(14).fontColor($r('app.color.orca_muted'))
        } else if (this.catalogProblem) {
          Text(this.catalogProblem).fontSize(14).fontColor($r('app.color.orca_danger'))
          Button(localized($r('app.string.aux_retry_read'))).onClick(() => this.load()).focusBox(actionFocus())
        } else if (this.choices.length) {
          Select(this.choices.map((choice): SelectOption => ({ value: agentTitle(choice.agent) })))
            .selected(this.choices.findIndex(choice => choice.agent === this.selected))
            .value(agentTitle(this.selected)).width('100%').accessibilityText(localized($r('app.string.aux_select_agent')))
            .enabled(!this.draft.busy).focusBox(actionFocus())
            .onSelect(index => this.selected = this.choices[index].agent)
        } else {
          Text($r('app.string.aux_no_agents')).fontSize(14).fontColor($r('app.color.orca_muted'))
        }
        if (this.draft.problem) {
          Text(this.draft.problem).fontSize(14).fontColor($r('app.color.orca_danger'))
        }
        Button(this.draft.busy ? localized($r('app.string.aux_working')) :
      this.draft.pending ? localized($r('app.string.aux_check_create')) :
        localized($r('app.string.aux_create_session')))
          .constraintSize({ minHeight: 48 }).width('100%').backgroundColor($r('app.color.orca_primary'))
          .fontColor($r('app.color.orca_on_primary')).enabled(!this.draft.busy && (!!this.selected || !!this.draft.pending))
          .onClick(() => this.submit()).focusBox(actionFocus(true))
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

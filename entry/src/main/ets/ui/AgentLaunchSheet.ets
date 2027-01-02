import { RuntimeRpc } from '../rpc/RuntimeRpc';
import { OrcaClientService } from '../app/OrcaClientService';
import { AgentChoice, AgentCreateParams, agentTitle } from '../rpc/AgentControl';
import { RpcError } from '../rpc/RpcConnection';
import { hasAuthoritativeTabRead } from './models/SessionManagement';
import { ConnectionState } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { GroupedCard } from './primitives/GroupedCard';
import { HarnessIcon } from './primitives/HarnessIcon';
import { RADIUS } from './theme/Theme';
import { localized } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { loadWorkspaceAgentChoices } from './models/WorkspaceAgentChoices';

@Observed
export class AgentLaunchDraft {
  pending?: AgentCreateParams;
  problem: string = '';
  busy: boolean = false;
}

@Component
export struct AgentLaunchSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop @Watch('load') hostId: string = '';
  @Prop @Watch('load') worktreeId: string = '';
  @Prop @Watch('load') connectionGeneration: number = 0;
  @Prop initialAgent: string = '';
  @Prop autoSubmit: boolean = false;
  isCurrent: () => boolean = () => true;
  @ObjectLink draft: AgentLaunchDraft;
  onCreated: (sessionId: string, agent: string) => void = () => {};
  @State private choices: AgentChoice[] = [];
  @State private selected: string = '';
  @State private loading: boolean = true;
  @State private catalogProblem: string = '';
  private visible = false;
  private requestSeq = 0;

  aboutToAppear(): void {
    this.visible = true;
    if (this.initialAgent && !this.draft.pending && this.autoSubmit) {
      this.selected = this.initialAgent;
      this.choices = [{ agent: this.initialAgent }];
      this.loading = false;
      this.submit();
      return;
    }
    this.load();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.requestSeq++;
  }

  private async load(): Promise<void> {
    const request = ++this.requestSeq;
    if (!this.visible) {
      return;
    }
    const hostId = this.hostId;
    const worktree = this.worktreeId;
    const epoch = this.connectionGeneration;
    const draft = this.draft;
    let bound: RuntimeRpc | undefined;
    const current = (): boolean => {
      const host = this.service!.getHostSnapshot(hostId);
      try {
        return this.visible && this.isCurrent() && request === this.requestSeq && this.draft === draft &&
          this.hostId === hostId && this.worktreeId === worktree && host?.state === ConnectionState.Connected &&
          host.connectionEpoch === epoch && host.fault?.action !== 'pair' &&
          (!bound || this.service!.rpcFor(hostId) === bound);
      } catch {
        return false;
      }
    };
    if (!current()) return;
    this.loading = true;
    this.choices = [];
    this.catalogProblem = '';
    try {
      bound = this.service!.rpcFor(hostId);
      this.choices = await loadWorkspaceAgentChoices(bound, worktree, current);
      if (!current()) {
        return;
      }
    } catch (error) {
      if (!current()) {
        return;
      }
      this.catalogProblem = friendlyError(error as Error, localized($r('app.string.aux_agents_unreadable')));
    } finally {
      if (current()) {
        this.selected = this.draft.pending?.agent ??
          (this.initialAgent && this.choices.some(choice => choice.agent === this.initialAgent) ?
            this.initialAgent : this.choices[0]?.agent ?? '');
        this.loading = false;
      }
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
    if (!this.visible || !this.isCurrent() || this.draft.busy || (!this.selected && !this.draft.pending)) {
      return;
    }
    const hostId = this.hostId;
    const worktreeId = this.worktreeId;
    const worktree = 'id:' + worktreeId;
    const epoch = this.connectionGeneration;
    const token = ++this.requestSeq;
    const draft = this.draft;
    const retry = draft.pending !== undefined;
    let bound: RuntimeRpc | undefined;
    const current = (): boolean => {
      const host = this.service!.getHostSnapshot(hostId);
      try {
        return this.visible && token === this.requestSeq && this.isCurrent() && this.hostId === hostId &&
          this.worktreeId === worktreeId && this.draft === draft && host?.state === ConnectionState.Connected &&
          host.connectionEpoch === epoch && host.fault?.action !== 'pair' && (!bound || this.service!.rpcFor(hostId) === bound);
      } catch {
        return false;
      }
    };
    if (!current()) {
      return;
    }
    draft.busy = true;
    draft.problem = '';
    try {
      const rpc = this.service!.rpcFor(hostId);
      bound = rpc;
      if (draft.pending) {
        // Checking an uncertain result is a read, even if the tab has not been published yet.
        const pending = draft.pending;
        const snapshot = await rpc.listTabs(worktree);
        if (!current()) {
          return;
        }
        if (pending.worktree === worktree && (snapshot.worktree === worktree || snapshot.worktree === worktreeId) &&
          hasAuthoritativeTabRead(snapshot, 'agent-session') &&
          snapshot.tabs.some(tab => tab.type === 'agent-session' && tab.sessionId === pending.envelope.sessionId)) {
          this.finish(pending);
        } else {
          draft.problem = localized($r('app.string.aux_create_unconfirmed'));
        }
        return;
      }
      const agent = this.selected;
      const support = await rpc.readAgentCreateSupport(worktree, agent);
      if (!current()) {
        return;
      }
      if (support?.supported !== true) {
        draft.problem = support?.reason === 'workspace-access' ? localized($r('app.string.aux_workspace_unavailable')) :
          support?.reason === 'chat-program' ? localized($r('app.string.aux_install_agent')) :
          localized($r('app.string.aux_launch_unavailable'));
        return;
      }
      const request = rpc.prepareAgentCreate(worktree, agent);
      draft.pending = request;
      const result = await rpc.createAgent(request);
      if (!current()) {
        return;
      }
      if (result?.ok && result.value?.sessionId === request.envelope.sessionId) {
        this.finish(request);
      } else if (result?.ok === false && result.refusal?.createAttemptRefusedBeforeCommit === true) {
        draft.pending = undefined;
        draft.problem = localized($r('app.string.aux_create_rejected'));
      } else {
        draft.problem = localized($r('app.string.aux_create_maybe'));
      }
    } catch (error) {
      if (!current()) {
        return;
      }
      if (!retry && error instanceof RpcError &&
        ['method_not_found', 'method_not_supported', 'unknown_method', 'permission_denied', 'invalid_params'].includes(error.code)) {
        draft.pending = undefined;
      }
      draft.problem = draft.pending ? localized($r('app.string.aux_create_unconfirmed')) :
        friendlyError(error as Error, localized($r('app.string.aux_create_failed')));
    } finally {
      draft.busy = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        GroupedCard() {
          Column() {
            if (this.draft.pending) {
              Row() {
                Text(agentTitle(this.draft.pending.agent)).fontSize(16).fontColor($r('app.color.orca_ink'))
                  .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14 })
            } else if (this.loading) {
              Row() {
                Text($r('app.string.aux_reading_agents')).fontSize(14).fontColor($r('app.color.orca_muted'))
                  .layoutWeight(1)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14 })
            } else if (this.catalogProblem) {
              Column({ space: 8 }) {
                Text(this.catalogProblem).fontSize(14).fontColor($r('app.color.orca_danger')).width('100%')
                Button(localized($r('app.string.aux_retry_read')), { type: ButtonType.Normal })
                  .height(44).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control)
                  .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                  .enabled(!this.draft.busy).focusBox(actionFocus())
                  .onClick(() => this.load())
              }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
            } else if (this.choices.length) {
              Column() {
                ForEach(this.choices, (choice: AgentChoice) => {
                  Button({ type: ButtonType.Normal }) {
                    Row({ space: 12 }) {
                      HarnessIcon({ harness: choice.agent, iconSize: 20 })
                      Text(agentTitle(choice.agent)).fontSize(16)
                        .fontColor(this.selected === choice.agent ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
                        .fontWeight(this.selected === choice.agent ? FontWeight.Medium : FontWeight.Regular)
                        .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                    }.width('100%')
                  }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 14, right: 14, top: 8, bottom: 8 })
                    .borderRadius(RADIUS.control)
                    .backgroundColor(this.selected === choice.agent ? $r('app.color.orca_soft_accent') : Color.Transparent)
                    .enabled(!this.draft.busy).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
                    .accessibilityText(agentTitle(choice.agent))
                    .onClick(() => {
                      this.selected = choice.agent;
                      this.draft.problem = '';
                    })
                }, (choice: AgentChoice) => choice.agent)
              }.width('100%').alignItems(HorizontalAlign.Start)
            } else {
              Row() {
                Text($r('app.string.aux_no_agents')).fontSize(14).fontColor($r('app.color.orca_muted'))
                  .layoutWeight(1)
              }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14 })
            }
          }.width('100%')
        }
        if (this.draft.problem) {
          Notice({ title: this.draft.problem })
        }
        if (this.draft.pending || (!this.loading && !this.catalogProblem && this.choices.length > 0)) {
          Button(this.draft.busy ? localized($r('app.string.aux_working')) :
          this.draft.pending ? localized($r('app.string.aux_check_create')) :
            localized($r('app.string.aux_create_session')), { type: ButtonType.Normal })
            .constraintSize({ minHeight: 48 }).width('100%').borderRadius(RADIUS.control)
            .backgroundColor($r('app.color.orca_primary'))
            .fontColor($r('app.color.orca_on_primary')).fontSize(16).fontWeight(FontWeight.Medium)
            .enabled(!this.draft.busy && (!!this.selected || !!this.draft.pending))
            .onClick(() => this.submit()).focusBox(actionFocus(true))
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

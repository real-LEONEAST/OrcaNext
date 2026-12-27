import { OrcaClientService } from '../app/OrcaClientService';
import { AgentCatalog, AgentCreateParams, agentTitle, WORKTREE_REPLAY, WorktreeCreateParams } from '../rpc/AgentControl';
import { Repo, Worktree } from '../rpc/RuntimeRpc';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';
import { localized, localizedArgs } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { createCapabilityMissing, nextWorktreeAttempt, uncertainCreateError } from './models/OfficialParity';

export type WorkspaceIntent = 'workspace-only' | 'open-existing-agent' | 'created-session';

@Observed
export class WorkspaceCreateDraft {
  name: string = '';
  repoId: string = '';
  pending?: WorktreeCreateParams;
  busy: boolean = false;
  problem: string = '';
  agent: string = '';
  pendingAgent?: AgentCreateParams;
  created?: Worktree;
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
  onCreated: (tree: Worktree, intent: WorkspaceIntent, sessionId: string, agent: string) => void = () => {};
  @State private nameSeed: string = '';
  @State private agentChoices: string[] = [];
  @State private agentSection: boolean = false;
  @State private agentLoading: boolean = false;
  private visible = false;
  private targetHost = '';
  private epoch = -1;

  private connected(): boolean {
    const host = this.service!.getHostSnapshot(this.hostId);
    return this.visible && this.hostId === this.targetHost && host?.state === ConnectionState.Connected &&
      host.connectionEpoch === this.epoch;
  }

  aboutToAppear(): void {
    this.visible = true;
    this.targetHost = this.hostId;
    this.epoch = this.service!.getHostSnapshot(this.hostId)?.connectionEpoch ?? -1;
    this.nameSeed = this.draft.name;
    if (!this.repos.some(repo => repo.id === this.draft.repoId)) {
      this.draft.repoId = this.repos[0]?.id ?? '';
    }
    this.loadAgents();
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async loadAgents(): Promise<void> {
    this.agentLoading = true;
    try {
      const catalog: AgentCatalog = await this.service!.rpcFor(this.hostId).agentCatalog();
      if (!Array.isArray(catalog?.agents)) {
        throw new RpcError('protocol', 'Invalid agent catalog');
      }
      this.agentChoices = catalog.agents.filter(choice => typeof choice.agent === 'string' &&
        choice.agent.length > 0).map(choice => choice.agent);
      this.agentSection = this.agentChoices.length > 0;
    } catch {
      this.agentChoices = [];
      this.agentSection = false;
    } finally {
      if (this.connected() && !this.draft.pendingAgent && !this.agentChoices.includes(this.draft.agent)) {
        this.draft.agent = '';
      }
      this.agentLoading = false;
    }
  }

  private async createAgentFor(tree: Worktree): Promise<string> {
    const rpc = this.service!.rpcFor(this.hostId);
    const worktree = 'id:' + tree.id;
    const retryAgent = this.draft.pendingAgent !== undefined;
    if (retryAgent) {
      const pending = this.draft.pendingAgent;
      if (!pending) {
        return '';
      }
      const tabs = await rpc.listTabs(worktree).catch(() => undefined);
      if (tabs?.tabs.some(tab => tab.sessionId === pending.envelope.sessionId)) {
        return pending.envelope.sessionId;
      }
      // A missing tab cannot prove the first create failed. Keep the receipt for another check.
      this.draft.problem = localized($r('app.string.create_unconfirmed'));
      return '';
    } else {
      const support = await rpc.readAgentCreateSupport(worktree, this.draft.agent);
      if (support?.supported !== true) {
        this.draft.problem = support?.reason === 'workspace-access' ?
          localized($r('app.string.aux_workspace_unavailable')) :
          support?.reason === 'chat-program' ? localized($r('app.string.aux_install_agent')) :
            localized($r('app.string.aux_launch_unavailable'));
        this.draft.agent = '';
        return '';
      }
      if (!this.connected()) throw new RpcError('disconnected', 'Workspace host changed');
      this.draft.pendingAgent = rpc.prepareAgentCreate(worktree, this.draft.agent);
    }
    const pending = this.draft.pendingAgent;
    if (!pending) {
      return '';
    }
    if (!this.connected()) throw new RpcError('disconnected', 'Workspace host changed');
    const result = await rpc.createAgent(pending);
    if (result?.ok && result.value?.sessionId === pending.envelope.sessionId) {
      return pending.envelope.sessionId;
    }
    if (result?.ok === false && result.refusal?.createAttemptRefusedBeforeCommit === true) {
      this.draft.pendingAgent = undefined;
      this.draft.problem = localized($r('app.string.aux_create_rejected'));
      return '';
    }
    this.draft.problem = localized($r('app.string.aux_create_maybe'));
    throw new RpcError('unconfirmed', 'Agent creation was not confirmed');
  }

  private finish(tree: Worktree, intent: WorkspaceIntent, sessionId: string = ''): void {
    if (!this.connected()) {
      this.draft.problem = localized($r('app.string.agent_problem_target_changed'));
      return;
    }
    const agent = sessionId ? this.draft.agent : '';
    this.draft.pending = undefined;
    this.draft.pendingAgent = undefined;
    this.draft.created = undefined;
    this.draft.name = '';
    this.draft.problem = '';
    this.nameSeed = '';
    this.onCreated(tree, intent, sessionId, agent);
  }

  private async submit(): Promise<void> {
    if (!this.connected()) {
      this.draft.problem = localized($r('app.string.agent_problem_target_changed'));
      return;
    }
    const retryWorktree = this.draft.pending !== undefined && this.draft.created === undefined;
    if (this.draft.busy || (this.draft.created === undefined && !retryWorktree &&
      (!this.draft.repoId || !this.draft.name.trim()))) {
      return;
    }
    this.draft.busy = true;
    this.draft.problem = '';
    try {
      let tree = this.draft.created;
      if (!tree) {
        const rpc = this.service!.rpcFor(this.hostId);
        if (retryWorktree) {
          const status = await rpc.status();
          if (!status.capabilities?.includes(WORKTREE_REPLAY)) {
            this.draft.problem = localized($r('app.string.create_verify_failed'));
            return;
          }
        }
        if (!this.connected()) throw new RpcError('disconnected', 'Workspace host changed');
        const attempt = nextWorktreeAttempt(this.draft.pending,
          () => rpc.prepareWorktreeCreate(this.draft.repoId, this.draft.name));
        this.draft.pending = attempt.params;
        const outcome = await rpc.createWorktree(attempt.params, attempt.replayOnly);
        tree = outcome.worktree;
        this.draft.created = tree;
        this.draft.pending = undefined;
        this.draft.name = '';
        if (this.visible) {
          this.nameSeed = '';
        }
      }
      if (!this.connected()) {
        this.draft.problem = localized($r('app.string.agent_problem_target_changed'));
        return;
      }
      if (!this.draft.agent && !this.draft.pendingAgent) {
        this.finish(tree, 'workspace-only');
        return;
      }
      const sessionId = await this.createAgentFor(tree);
      // A refusal leaves the created workspace available for an explicit open or a corrected retry.
      if (sessionId) this.finish(tree, 'created-session', sessionId);
    } catch (error) {
      const uncertain = uncertainCreateError(error as Error);
      if (this.draft.created === undefined && !retryWorktree && !uncertain) {
        this.draft.pending = undefined;
      }
      if (this.draft.created !== undefined && this.draft.pendingAgent !== undefined && !uncertain &&
        createCapabilityMissing(error as Error)) {
        this.draft.pendingAgent = undefined;
      }
      if (this.draft.created !== undefined || this.draft.pending !== undefined ||
        this.draft.pendingAgent !== undefined) {
        this.draft.problem = uncertain || this.draft.pending !== undefined || this.draft.pendingAgent !== undefined ?
          localized($r('app.string.create_unconfirmed')) :
          friendlyError(error as Error, localized($r('app.string.create_failed')));
      } else {
        this.draft.problem = friendlyError(error as Error, localized($r('app.string.create_failed')));
      }
    } finally {
      this.draft.busy = false;
    }
  }

  private agentLabel(): string {
    return this.draft.agent ? agentTitle(this.draft.agent) : localized($r('app.string.create_agent_none'));
  }

  private agentOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: localized($r('app.string.create_agent_none')) }];
    this.agentChoices.forEach((agent: string) => options.push({ value: agentTitle(agent) }));
    return options;
  }

  @Builder
  infoRow(label: string, value: string) {
    Row({ space: 12 }) {
      Text(label).fontSize(14).fontColor($r('app.color.orca_secondary')).flexShrink(0)
      Text(value).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        .textAlign(TextAlign.End).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').constraintSize({ minHeight: 46 }).padding({ left: 14, right: 14 })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        GroupedCard() {
          Column() {
            Row() {
              Text(this.service!.getHostSnapshot(this.hostId)?.profile.name ?? '')
                .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 14, right: 14 })
            if (this.repos.length) {
              GroupedDivider({ insetStart: 14 })
              Column({ space: 6 }) {
                Text($r('app.string.create_project_label')).fontSize(13).fontColor($r('app.color.orca_muted'))
                  .width('100%')
                Select(this.repos.map((repo): SelectOption => ({ value: repo.displayName })))
                  .selected(this.repos.findIndex(repo => repo.id === this.draft.repoId))
                  .value(this.repos.find(repo => repo.id === this.draft.repoId)?.displayName ?? localized($r('app.string.create_choose_repo')))
                  .width('100%').accessibilityText(localized($r('app.string.create_choose_existing'))).focusBox(actionFocus())
                  .enabled(!this.draft.busy && !this.draft.pending && this.draft.created === undefined)
                  .onSelect(index => this.draft.repoId = this.repos[index].id)
              }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
            }
          }.width('100%')
        }
        GroupedCard() {
          Column() {
            if (this.repos.length) {
              Column({ space: 6 }) {
                TextInput({ text: this.nameSeed, placeholder: localized($r('app.string.ws_name_placeholder')) }).height(48).width('100%')
                  .accessibilityText(localized($r('app.string.ws_name_placeholder'))).fontColor($r('app.color.orca_ink'))
                  .placeholderColor($r('app.color.orca_muted')).padding({ left: 14, right: 14 })
                  .border({ width: 0.5, color: $r('app.color.orca_border_subtle') }).borderRadius(RADIUS.control)
                  .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
                  .enabled(!this.draft.busy && !this.draft.pending && this.draft.created === undefined).onChange((value, preview) => {
                    if (!preview?.value) {
                      this.draft.name = value;
                    }
                  })
              }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
              GroupedDivider({ insetStart: 12 })
            }
            Row() {
              Text($r('app.string.create_default_baseline'))
                .fontSize(13).fontColor($r('app.color.orca_muted')).layoutWeight(1)
            }.width('100%').padding({ left: 14, right: 14, top: 10, bottom: 10 })
          }.width('100%')
        }
        GroupedCard() {
          Column() {
            this.infoRow(localized($r('app.string.create_location_label')), localized($r('app.string.create_location_value')))
            GroupedDivider({ insetStart: 14 })
            this.infoRow(localized($r('app.string.create_start_label')), localized($r('app.string.create_start_value')))
            GroupedDivider({ insetStart: 14 })
            this.infoRow(localized($r('app.string.create_options_label')), localized($r('app.string.create_options_value')))
          }.width('100%')
        }
        if (this.agentSection || this.agentLoading) {
          GroupedCard() {
            Column() {
              if (this.agentSection) {
                Column({ space: 6 }) {
                  Text($r('app.string.create_agent_label')).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
                  Select(this.agentOptions())
                    .selected(this.draft.agent ? this.agentChoices.indexOf(this.draft.agent) + 1 : 0)
                    .value(this.agentLabel()).width('100%')
                    .accessibilityText(localized($r('app.string.create_agent_label'))).focusBox(actionFocus())
                    .enabled(!this.draft.busy && !this.draft.pendingAgent)
                    .onSelect(index => this.draft.agent = index === 0 ? '' : this.agentChoices[index - 1])
                }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
              } else {
                Row() {
                  Text($r('app.string.aux_reading_agents')).fontSize(13).fontColor($r('app.color.orca_muted')).layoutWeight(1)
                }.width('100%').padding(12)
              }
            }.width('100%')
          }
        }
        if (this.draft.created !== undefined) {
          Notice({ title: localizedArgs($r('app.string.create_workspace_created'), worktreeName(this.draft.created)) })
        }
        if (this.draft.problem) {
          Notice({ title: this.draft.problem })
        }
        Button(this.draft.busy ? localized($r('app.string.create_creating')) :
        this.draft.pending !== undefined || this.draft.pendingAgent !== undefined ? localized($r('app.string.create_check')) :
          localized($r('app.string.create_open')), { type: ButtonType.Normal })
          .constraintSize({ minHeight: 48 }).width('100%').borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_primary')).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_on_primary')).enabled(!this.draft.busy && !this.agentLoading &&
            (this.draft.created !== undefined || !!this.draft.pending || !!this.draft.pendingAgent ||
              (!!this.draft.repoId && !!this.draft.name.trim())))
          .onClick(() => this.submit()).focusBox(actionFocus(true))
        if (this.draft.created !== undefined && this.draft.pendingAgent === undefined && !this.draft.busy) {
          Button(localized($r('app.string.create_open_workspace')), { type: ButtonType.Normal }).width('100%').height(44)
            .borderRadius(RADIUS.control)
            .fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
            .focusBox(actionFocus()).onClick(() => {
              const tree = this.draft.created;
              if (tree) {
                this.finish(tree, 'workspace-only');
              }
            })
        }
      }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

function worktreeName(tree: Worktree): string {
  return tree.displayName || tree.name || tree.path;
}

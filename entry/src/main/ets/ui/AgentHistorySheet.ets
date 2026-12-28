import { OrcaClientService } from '../app/OrcaClientService';
import { RpcError } from '../rpc/RpcConnection';
import { pairingScope } from '../storage/EncryptedSnapshotCache';
import { RuntimeRpc, SessionTabs } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { UiIcon } from './IconControls';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { AgentHistoryRow, agentHistoryRows } from './models/AgentHistoryRows';
import { offeredRestartIds, workspaceRestartOffers, WorkspaceRestartOffers } from './models/AgentRestart';
import { chatDeleteRefusal, RestartOffer } from '../rpc/AgentSessionExtras';
import { agentTitle } from '../rpc/AgentControl';
import { localized, localizedArgs } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { hasAuthoritativeTabRead, missingSessionMethod } from './models/SessionManagement';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';

const HISTORY_PAGE_SIZE = 40;

@Component
export struct AgentHistorySheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop identity: string = '';
  @Prop worktreeId: string = '';
  @Prop path: string = '';
  @Prop @Watch('connectionChanged') online: boolean = false;
  @Prop @Watch('connectionChanged') epoch: number = 0;
  @Prop @Watch('connectionChanged') unavailable: string = '';
  @Prop canReveal: boolean = false;
  @Prop @Watch('restartCapabilityChanged') canResume: boolean = false;
  @Prop canDelete: boolean = false;
  onOpened: (snapshot: SessionTabs, sessionId: string) => boolean = () => false;
  @State private rows: AgentHistoryRow[] = [];
  @State private query: string = '';
  @State private shown: number = HISTORY_PAGE_SIZE;
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private warning: string = '';
  @State private opening: string = '';
  @State private restartOffers: RestartOffer[] = [];
  @State private restartFailures: number = 0;
  @State private restartLoading: boolean = false;
  @State private restartProblem: string = '';
  @State private restartShown: number = HISTORY_PAGE_SIZE;
  private retryDeletion?: () => Promise<void>;
  private visible = false;
  private startedEpoch = 0;
  private request = 0;
  private restartRequest = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.connectionChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.restartRequest++;
    this.startedEpoch = 0;
  }

  private connectionChanged(): void {
    if (!this.online || this.unavailable) {
      this.request++;
      this.startedEpoch = 0;
      this.loading = false;
      this.opening = '';
      this.resetRestart();
    } else if (this.visible && this.startedEpoch !== this.epoch) {
      this.startedEpoch = this.epoch;
      this.opening = '';
      this.load(false);
    }
  }

  private resetRestart(): void {
    this.restartRequest++;
    this.restartOffers = [];
    this.restartFailures = 0;
    this.restartProblem = '';
    this.restartLoading = false;
    this.restartShown = HISTORY_PAGE_SIZE;
  }

  private restartCapabilityChanged(): void {
    if (!this.canResume) {
      this.resetRestart();
    } else if (this.visible && this.online && !this.unavailable && !this.opening) {
      this.readRestartOffers();
    }
  }

  private current(request: number, epoch: number): boolean {
    const host = this.service!.getHostSnapshot(this.hostId);
    return this.visible && request === this.request && host?.state === ConnectionState.Connected &&
      host.connectionEpoch === epoch && host.fault?.action !== 'pair' && this.online && !!this.identity &&
      pairingScope(host.profile) === this.identity;
  }

  private ownsHistory(rpc: RuntimeRpc, hostId: string, workspace: string): boolean {
    if (hostId !== this.hostId || workspace !== this.worktreeId || this.unavailable) return false;
    try {
      return this.service!.rpcFor(hostId) === rpc;
    } catch {
      return false;
    }
  }

  private async load(force: boolean): Promise<void> {
    if (!this.online || this.unavailable || this.opening || !this.path) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    this.loading = true;
    this.retryDeletion = undefined;
    this.problem = '';
    if (this.canResume) {
      this.readRestartOffers();
    }
    const host = this.hostId;
    const workspace = this.worktreeId;
    let rpc: RuntimeRpc | undefined;
    const valid = (): boolean => this.current(request, epoch) &&
      (!rpc || this.ownsHistory(rpc, host, workspace));
    try {
      if (!valid()) return;
      rpc = this.service!.rpcFor(host);
      const result = await rpc.listAgentHistory(this.path, force);
      if (!valid()) {
        return;
      }
      if (result.cancelled) {
        this.problem = localized($r('app.string.aux_history_interrupted'));
        return;
      }
      const rows = agentHistoryRows(result.sessions, this.path, this.worktreeId);
      this.rows = rows;
      this.warning = result.wslReaderPreparing ? localized($r('app.string.aux_wsl_preparing')) :
        result.issues.length ? (rows.length ? localized($r('app.string.aux_history_partial')) :
        localized($r('app.string.aux_history_unreadable'))) : '';
      this.shown = HISTORY_PAGE_SIZE;
    } catch (error) {
      if (valid()) {
        this.problem = missingSessionMethod(error as Error) ? localized($r('app.string.aux_update_for_history')) :
          friendlyError(error as Error, localized($r('app.string.aux_history_read_failed')));
      }
    } finally {
      if (valid()) {
        this.loading = false;
      }
    }
  }

  private restartCurrent(request: number, epoch: number): boolean {
    return this.canResume && request === this.restartRequest && this.current(this.request, epoch);
  }

  private showRestartOffers(offers?: WorkspaceRestartOffers): void {
    this.restartOffers = offers?.sessions ?? [];
    this.restartFailures = offers?.failed ?? 0;
    this.restartProblem = offers ? '' : localized($r('app.string.agent22_restart_read_failed'));
  }

  private async readRestartOffers(): Promise<void> {
    if (!this.canResume || !this.online || this.unavailable || !this.visible || this.opening) {
      return;
    }
    this.resetRestart();
    const request = this.restartRequest;
    const epoch = this.epoch;
    this.restartLoading = true;
    const host = this.hostId;
    const workspace = this.worktreeId;
    let rpc: RuntimeRpc | undefined;
    const valid = (): boolean => this.restartCurrent(request, epoch) &&
      (!rpc || this.ownsHistory(rpc, host, workspace));
    try {
      if (!valid()) return;
      rpc = this.service!.rpcFor(host);
      const result = await rpc.restartOffers();
      if (valid()) {
        this.showRestartOffers(workspaceRestartOffers(result, this.worktreeId));
      }
    } catch {
      if (valid()) {
        this.showRestartOffers();
      }
    } finally {
      if (valid()) {
        this.restartLoading = false;
      }
    }
  }

  private confirmResumeAll(): void {
    if (!this.restartAvailable() || !this.restartOffers.length) {
      return;
    }
    const selected = this.restartOffers.map(row => row.sessionId);
    const epoch = this.epoch;
    const request = this.restartRequest;
    const host = this.hostId;
    const workspace = this.worktreeId;
    let rpc: RuntimeRpc;
    if (!this.current(this.request, epoch)) return;
    try {
      rpc = this.service!.rpcFor(host);
    } catch {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.agent22_restart_action')),
      message: localizedArgs($r('app.string.agent22_restart_confirm'), selected.length),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.agent22_restart_action')), action: () => {
        if (this.restartCurrent(request, epoch) && this.ownsHistory(rpc, host, workspace)) {
          this.resume(selected);
        }
      } }
    });
  }

  private restartAvailable(): boolean {
    return this.canResume && this.online && !this.unavailable && !this.loading && !this.restartLoading && !this.opening;
  }

  private async resume(selected: string[]): Promise<void> {
    const ids = offeredRestartIds(this.restartOffers, selected);
    if (!this.restartAvailable() || !this.current(this.request, this.epoch) || !ids.length) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    this.opening = 'restart';
    this.resetRestart();
    let acknowledged = false;
    const host = this.hostId;
    const workspace = this.worktreeId;
    let rpc: RuntimeRpc | undefined;
    const valid = (): boolean => this.current(request, epoch) &&
      (!rpc || this.ownsHistory(rpc, host, workspace));
    try {
      if (!valid()) return;
      rpc = this.service!.rpcFor(host);
      const result = await rpc.resumeChats(ids);
      acknowledged = true;
      if (!valid() || !this.canResume) {
        return;
      }
      const offers = workspaceRestartOffers(result, this.worktreeId) ??
        workspaceRestartOffers(await rpc.restartOffers(), this.worktreeId);
      if (valid() && this.canResume) {
        this.showRestartOffers(offers);
      }
    } catch {
      if (valid()) {
        this.showRestartOffers();
        if (!acknowledged) {
          this.restartProblem = localized($r('app.string.agent22_restart_unknown'));
        }
      }
    } finally {
      if (valid()) {
        this.opening = '';
      }
    }
  }

  private restartTitle(offer: RestartOffer): string {
    return this.rows.find(row => row.chat?.sessionId === offer.sessionId)?.title ||
      (typeof offer.latestPrompt === 'string' ? offer.latestPrompt.trim().slice(0, 180) : '') ||
      (offer.agent ? agentTitle(offer.agent) + ' · ' : '') + offer.sessionId;
  }

  private confirmDelete(row: AgentHistoryRow): void {
    if (!row.chat || !this.canDelete || !this.online || this.loading || this.opening) {
      return;
    }
    const epoch = this.epoch;
    const host = this.hostId;
    const workspace = this.worktreeId;
    let rpc: RuntimeRpc;
    if (!this.current(this.request, epoch)) return;
    try {
      rpc = this.service!.rpcFor(host);
    } catch {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.agent22_delete_title')),
      message: localizedArgs($r('app.string.agent22_delete_message'), row.title),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.agent22_delete_action')), fontColor: $r('app.color.orca_danger'),
        action: () => {
          if (this.ownsHistory(rpc, host, workspace)) this.delete(row, epoch);
        } }
    });
  }

  private async delete(row: AgentHistoryRow, epoch: number): Promise<void> {
    const chat = row.chat;
    if (!chat || !this.canDelete || !this.current(this.request, epoch) || this.loading || this.opening ||
      !this.rows.some(value => value.chat?.sessionId === chat.sessionId)) {
      return;
    }
    const request = ++this.request;
    this.opening = row.id;
    this.retryDeletion = undefined;
    this.problem = '';
    const hostId = this.hostId;
    const identity = this.identity;
    let deleted = false;
    try {
      const result = await this.service!.rpcFor(this.hostId).deleteChat(chat.sessionId);
      if (result.outcome === 'deleted' || result.reason === 'not-found') {
        const cleaned = await this.service!.chatDeleted(hostId, chat.sessionId, epoch, identity);
        if (this.current(request, epoch)) {
          deleted = true;
          if (!cleaned) {
            this.problem = localized($r('app.string.chat_cleanup_pending'));
            const host = this.hostId;
            this.retryDeletion = async (): Promise<void> => {
              if (!this.current(request, epoch)) return;
              const ok = await this.service!.retryChatCleanup(host, chat.sessionId, epoch);
              if (!this.current(request, epoch)) return;
              if (ok) this.retryDeletion = undefined;
              this.problem = ok ? localized($r('app.string.chat_cleanup_done')) :
                localized($r('app.string.chat_cleanup_pending'));
            };
          }
          this.rows = this.rows.filter(value => value.chat?.sessionId !== chat.sessionId);
          this.restartOffers = this.restartOffers.filter(value => value.sessionId !== chat.sessionId);
        }
      } else if (this.current(request, epoch)) {
        this.problem = chatDeleteRefusal(result.reason);
      }
    } catch {
      if (this.current(request, epoch)) {
        this.problem = localized($r('app.string.agent22_delete_unknown'));
      }
    } finally {
      if (this.current(request, epoch)) {
        this.opening = '';
        if (deleted && this.restartLoading) {
          this.readRestartOffers();
        }
      }
    }
  }

  private async open(row: AgentHistoryRow): Promise<void> {
    const chat = row.chat;
    if (!chat || chat.workspaceId !== this.worktreeId || !this.online || this.unavailable || !this.canReveal ||
      this.opening || this.loading) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    this.opening = row.id;
    this.retryDeletion = undefined;
    this.problem = '';
    const host = this.hostId;
    const workspace = this.worktreeId;
    let rpc: RuntimeRpc | undefined;
    const valid = (): boolean => this.current(request, epoch) &&
      (!rpc || this.ownsHistory(rpc, host, workspace));
    try {
      if (!valid()) return;
      rpc = this.service!.rpcFor(host);
      await rpc.revealAgentSession(chat);
      if (!valid() || !this.canReveal) {
        return;
      }
      const snapshot = await rpc.listTabs('id:' + this.worktreeId);
      if (!valid() || !this.canReveal) {
        return;
      }
      if (!hasAuthoritativeTabRead(snapshot, 'agent-session') ||
        !snapshot.tabs.some(tab => tab.type === 'agent-session' && tab.sessionId === chat.sessionId) ||
        !this.onOpened(snapshot, chat.sessionId)) {
        this.problem = localized($r('app.string.aux_tab_not_published'));
      }
    } catch (error) {
      if (valid()) {
        this.problem = missingSessionMethod(error as Error) ||
          (error instanceof RpcError && error.code === 'structured_agent_session_unsupported') ?
          localized($r('app.string.aux_resume_on_desktop')) :
        friendlyError(error as Error, localized($r('app.string.aux_open_history_failed')));
      }
    } finally {
      if (valid()) {
        this.opening = '';
      }
    }
  }

  private matches(): AgentHistoryRow[] {
    const query = this.query.trim().toLowerCase();
    return query ? this.rows.filter(row => row.searchText.includes(query)) : this.rows;
  }

  @Builder
  historyRow(row: AgentHistoryRow) {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 4 }) {
          Text(row.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text([row.agent, row.updatedAt ? new Date(row.updatedAt).toLocaleString() : ''].filter(part => part).join(' · '))
            .fontSize(12).fontColor($r('app.color.orca_muted')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (row.preview) {
            Text(row.preview).fontSize(13).fontColor($r('app.color.orca_muted')).width('100%')
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.opening === row.id || !row.chat || !this.canReveal) {
            Text(this.opening === row.id ? localized($r('app.string.aux_opening')) : localized($r('app.string.aux_resumable')))
              .fontSize(12).fontColor($r('app.color.orca_muted'))
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).constraintSize({ minHeight: 56 }).padding({ left: 12, right: 6, top: 10, bottom: 10 })
        .borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent)
        .enabled(!!row.chat && this.canReveal && this.online && !this.unavailable && !this.loading && !this.opening)
        .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
        .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(() => this.open(row))
      if (row.chat && this.canDelete && this.online) {
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 19, tint: $r('app.color.orca_muted') })
        }
        .width(44).height(44).padding(0).borderRadius(RADIUS.tile)
          .backgroundColor(Color.Transparent)
          .enabled(!this.loading && !this.opening)
          .accessibilityText(localized($r('app.string.agent22_delete_action')))
          .focusBox(actionFocus())
          .bindMenu([{ value: localized($r('app.string.agent22_delete_action')), action: () => this.confirmDelete(row) }])
      }
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: localized($r('app.string.aux_search_history')) })
          .layoutWeight(1).height(44).fontSize(15)
          .fontColor($r('app.color.orca_ink')).placeholderColor($r('app.color.orca_muted'))
          .padding({ left: 12, right: 12 })
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
          .borderRadius(RADIUS.control).focusBox(actionFocus())
          .maxLength(160).onChange(value => {
            this.query = value;
            this.shown = HISTORY_PAGE_SIZE;
          })
        Button(this.loading ? localized($r('app.string.aux_reading')) : localized($r('app.string.action_refresh')), { type: ButtonType.Normal })
          .height(44).padding({ left: 10, right: 10 }).borderRadius(RADIUS.tile)
          .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor($r('app.color.orca_panel'))
          .enabled(this.online && !this.unavailable && !this.loading && !this.opening)
          .focusBox(actionFocus()).onClick(() => this.load(true))
      }.width('100%').alignItems(VerticalAlign.Center)
      if (!this.online) {
        Notice({ title: localized($r('app.string.session_disconnected')) })
      } else if (this.unavailable) {
        Notice({ title: this.unavailable })
      } else if (this.problem) {
        Notice({ title: this.problem, action: this.retryDeletion ? localized($r('app.string.action_retry')) : '',
          onAction: () => { this.retryDeletion?.(); } })
      } else if (this.warning) {
        Notice({ title: this.warning })
      }
      if (this.online && this.canResume && this.restartProblem) {
        Notice({ title: this.restartProblem,
          action: !this.restartLoading && !this.opening ? localized($r('app.string.action_retry')) : '',
          onAction: () => this.readRestartOffers() })
      } else if (this.online && this.canResume && this.restartLoading) {
        Notice({ title: localized($r('app.string.agent22_restart_reading')) })
      } else if (this.online && this.canResume && this.opening === 'restart') {
        Notice({ title: localized($r('app.string.agent22_restart_running')) })
      } else if (this.online && this.canResume && (this.restartOffers.length || this.restartFailures)) {
        Notice({ title: localized($r('app.string.agent22_restart_title')),
          detail: localizedArgs($r('app.string.agent22_restart_counts'), this.restartOffers.length, this.restartFailures),
          action: this.restartAvailable() && this.restartOffers.length > 1 ? localized($r('app.string.agent22_restart_action')) : '',
          onAction: () => this.confirmResumeAll() })
      }
      if (this.matches().length > 0 || this.restartOffers.length > 0) {
        Scroll() {
          Column({ space: 12 }) {
            if (this.restartOffers.length > 0) {
              GroupedCard() {
                Column() {
                  ForEach(this.restartOffers.slice(0, this.restartShown), (offer: RestartOffer, index: number) => {
                    if (index > 0) {
                      GroupedDivider({ insetStart: 14 })
                    }
                    Row({ space: 8 }) {
                      Text(this.restartTitle(offer)).layoutWeight(1).maxLines(2).fontSize(15)
                        .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.orca_ink'))
                      Button($r('app.string.agent22_restart_one'), { type: ButtonType.Normal })
                        .constraintSize({ minHeight: 44 }).padding({ left: 8, right: 8 }).borderRadius(RADIUS.tile)
                        .fontSize(13).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                        .enabled(this.restartAvailable()).focusBox(actionFocus())
                        .onClick(() => this.resume([offer.sessionId]))
                    }.width('100%').constraintSize({ minHeight: 56 }).padding(8).backgroundColor($r('app.color.orca_panel')).borderRadius(RADIUS.control)
                  }, (offer: RestartOffer) => offer.sessionId)
                  if (this.restartShown < this.restartOffers.length) {
                    GroupedDivider({ insetStart: 14 })
                    Button($r('app.string.aux_show_more'), { type: ButtonType.Normal })
                      .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
                      .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                      .focusBox(actionFocus())
                      .onClick(() => this.restartShown += HISTORY_PAGE_SIZE)
                  }
                }.width('100%')
              }
            }
            if (this.matches().length > 0) {
              GroupedCard() {
                Column() {
                  ForEach(this.matches().slice(0, this.shown), (row: AgentHistoryRow, index: number) => {
                    if (index > 0) {
                      GroupedDivider({ insetStart: 14 })
                    }
                    this.historyRow(row)
                  }, (row: AgentHistoryRow) => JSON.stringify(row))
                  if (this.shown < this.matches().length) {
                    GroupedDivider({ insetStart: 14 })
                    Button(localized($r('app.string.aux_show_more')), { type: ButtonType.Normal })
                      .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
                      .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
                      .focusBox(actionFocus())
                      .onClick(() => this.shown += HISTORY_PAGE_SIZE)
                  }
                }.width('100%')
              }
            }
          }.width('100%').padding({ bottom: 8 })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      } else if (this.online && !this.unavailable && !this.problem && !this.warning) {
        Notice({ title: this.loading ? localized($r('app.string.aux_loading_history')) :
          this.query.trim() ? localized($r('app.string.aux_no_matching_history')) :
        localized($r('app.string.aux_no_saved_history')) })
      }
    }.width('100%').height('100%').padding(12)
  }
}

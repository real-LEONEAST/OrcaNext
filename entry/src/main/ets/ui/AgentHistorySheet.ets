import { OrcaClientService } from '../app/OrcaClientService';
import { RpcError } from '../rpc/RpcConnection';
import { SessionTabs } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { Notice, actionFocus } from './Chrome';
import { AgentHistoryRow, agentHistoryRows } from './models/AgentHistoryRows';
import { chatDeleteRefusal, RestartOffer } from '../rpc/AgentSessionExtras';
import { localized, localizedArgs } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { hasAuthoritativeTabRead, missingSessionMethod } from './models/SessionManagement';

const HISTORY_PAGE_SIZE = 40;

@Component
export struct AgentHistorySheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop worktreeId: string = '';
  @Prop path: string = '';
  @Prop @Watch('connectionChanged') online: boolean = false;
  @Prop @Watch('connectionChanged') epoch: number = 0;
  @Prop @Watch('connectionChanged') unavailable: string = '';
  @Prop canReveal: boolean = false;
  @Prop canResume: boolean = false;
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
  private visible = false;
  private startedEpoch = 0;
  private request = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.connectionChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
    this.startedEpoch = 0;
  }

  private connectionChanged(): void {
    if (!this.online || this.unavailable) {
      this.request++;
      this.startedEpoch = 0;
      this.loading = false;
      this.opening = '';
      this.restartOffers = [];
      this.restartFailures = 0;
    } else if (this.visible && this.startedEpoch !== this.epoch) {
      this.startedEpoch = this.epoch;
      this.opening = '';
      this.load(false);
    }
  }

  private current(request: number, epoch: number): boolean {
    const host = this.service!.getHostSnapshot(this.hostId);
    return this.visible && request === this.request && host?.state === ConnectionState.Connected &&
      host.connectionEpoch === epoch;
  }

  private async load(force: boolean): Promise<void> {
    if (!this.online || this.unavailable || this.opening || !this.path) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    this.loading = true;
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      if (this.canResume) {
        rpc.restartOffers().then(offers => {
          if (this.current(request, epoch)) {
            this.restartOffers = this.inWorkspace(offers.sessions);
            this.restartFailures = this.inWorkspace(offers.failed).length;
          }
        }).catch(() => {});
      }
      const result = await rpc.listAgentHistory(this.path, force);
      if (!this.current(request, epoch)) {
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
      if (this.current(request, epoch)) {
        this.problem = missingSessionMethod(error as Error) ? localized($r('app.string.aux_update_for_history')) :
          friendlyError(error as Error, localized($r('app.string.aux_history_read_failed')));
      }
    } finally {
      if (this.current(request, epoch)) {
        this.loading = false;
      }
    }
  }

  private inWorkspace(rows?: RestartOffer[]): RestartOffer[] {
    return (rows ?? []).filter(row => !!row?.sessionId && row.workspaceId === this.worktreeId &&
      row.surface !== 'terminal');
  }

  private async resume(): Promise<void> {
    if (!this.canResume || !this.online || this.loading || this.opening || !this.restartOffers.length) {
      return;
    }
    const request = ++this.request;
    const epoch = this.epoch;
    const rpc = this.service!.rpcFor(this.hostId);
    this.opening = 'restart';
    this.problem = '';
    try {
      const result = await rpc.resumeChats(this.restartOffers.map(row => row.sessionId));
      const offers = Array.isArray(result.sessions) ? result : await rpc.restartOffers();
      if (this.current(request, epoch)) {
        this.restartOffers = this.inWorkspace(offers.sessions);
        this.restartFailures = this.inWorkspace(offers.failed).length;
      }
    } catch {
      if (this.current(request, epoch)) {
        this.restartOffers = [];
        this.problem = localized($r('app.string.agent22_restart_unknown'));
      }
    } finally {
      if (this.current(request, epoch)) {
        this.opening = '';
      }
    }
  }

  private confirmDelete(row: AgentHistoryRow): void {
    if (!row.chat || !this.canDelete || !this.online || this.loading || this.opening) {
      return;
    }
    const epoch = this.epoch;
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.agent22_delete_title')),
      message: localizedArgs($r('app.string.agent22_delete_message'), row.title),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.agent22_delete_action')), fontColor: $r('app.color.orca_danger'),
        action: () => this.delete(row, epoch) }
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
    this.problem = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).deleteChat(chat.sessionId);
      if (result.outcome === 'deleted' || result.reason === 'not-found') {
        this.service!.chatTails.remove(this.hostId, chat.sessionId);
        if (this.current(request, epoch)) {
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
    this.problem = '';
    try {
      const rpc = this.service!.rpcFor(this.hostId);
      await rpc.revealAgentSession(chat);
      if (!this.current(request, epoch)) {
        return;
      }
      const snapshot = await rpc.listTabs('id:' + this.worktreeId);
      if (!this.current(request, epoch)) {
        return;
      }
      if (!hasAuthoritativeTabRead(snapshot, 'agent-session') ||
        !snapshot.tabs.some(tab => tab.type === 'agent-session' && tab.sessionId === chat.sessionId) ||
        !this.onOpened(snapshot, chat.sessionId)) {
        this.problem = localized($r('app.string.aux_tab_not_published'));
      }
    } catch (error) {
      if (this.current(request, epoch)) {
        this.problem = missingSessionMethod(error as Error) ||
          (error instanceof RpcError && error.code === 'structured_agent_session_unsupported') ?
          localized($r('app.string.aux_resume_on_desktop')) :
        friendlyError(error as Error, localized($r('app.string.aux_open_history_failed')));
      }
    } finally {
      if (this.current(request, epoch)) {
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
    }.width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 }).borderRadius(5)
      .backgroundColor($r('app.color.orca_panel'))
      .enabled(!!row.chat && this.canReveal && this.online && !this.unavailable && !this.loading && !this.opening)
      .hoverEffect(HoverEffect.Highlight).focusBox(actionFocus()).onClick(() => this.open(row))
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: localized($r('app.string.aux_search_history')) })
          .layoutWeight(1).maxLength(160).onChange(value => {
            this.query = value;
            this.shown = HISTORY_PAGE_SIZE;
          })
        Button(this.loading ? localized($r('app.string.aux_reading')) : localized($r('app.string.action_refresh')), { type: ButtonType.Normal })
          .height(44).enabled(this.online && !this.unavailable && !this.loading && !this.opening)
          .focusBox(actionFocus()).onClick(() => this.load(true))
      }.width('100%')
      if (!this.online) {
        Notice({ title: localized($r('app.string.session_disconnected')) })
      } else if (this.unavailable) {
        Notice({ title: this.unavailable })
      } else if (this.problem) {
        Notice({ title: this.problem })
      } else if (this.warning) {
        Notice({ title: this.warning })
      }
      if (this.online && this.canResume && (this.restartOffers.length || this.restartFailures)) {
        Notice({ title: localized($r('app.string.agent22_restart_title')),
          detail: localizedArgs($r('app.string.agent22_restart_counts'), this.restartOffers.length, this.restartFailures),
          action: !this.loading && !this.opening && this.restartOffers.length ? localized($r('app.string.agent22_restart_action')) : '',
          onAction: () => this.resume() })
      }
      if (this.matches().length > 0) {
        List({ space: 6 }) {
          ForEach(this.matches().slice(0, this.shown), (row: AgentHistoryRow) => {
            ListItem() {
              Column({ space: 2 }) {
                this.historyRow(row)
                if (row.chat && this.canDelete && this.online) {
                  Button(localized($r('app.string.agent22_delete_action')), { type: ButtonType.Normal }).height(40).fontColor($r('app.color.orca_danger'))
                    .backgroundColor(Color.Transparent).enabled(!this.loading && !this.opening)
                    .onClick(() => this.confirmDelete(row))
                }
              }.width('100%').alignItems(HorizontalAlign.End)
            }
          }, (row: AgentHistoryRow) => JSON.stringify(row))
          if (this.shown < this.matches().length) {
            ListItem() {
              Button(localized($r('app.string.aux_show_more')), { type: ButtonType.Normal }).width('100%')
                .onClick(() => this.shown += HISTORY_PAGE_SIZE)
            }
          }
        }.width('100%').layoutWeight(1)
      } else if (this.online && !this.unavailable && !this.problem && !this.warning) {
        Notice({ title: this.loading ? localized($r('app.string.aux_loading_history')) :
          this.query.trim() ? localized($r('app.string.aux_no_matching_history')) :
        localized($r('app.string.aux_no_saved_history')) })
      }
    }.width('100%').height('100%').padding(12)
  }
}

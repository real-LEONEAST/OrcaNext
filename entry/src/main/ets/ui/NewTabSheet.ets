import { OrcaClientService } from '../app/OrcaClientService';
import { agentTitle } from '../rpc/AgentControl';
import { BotAgentChoice, BotAgentChoicesResult } from '../rpc/BotRpc';
import { ConnectionState } from '../session/HostSession';
import { actionFocus } from './Chrome';
import { IconListRow } from './IconControls';
import {
  BotTabAction, BotTabRequest, BotTabResult, botSideChatAgents, launchBotTab, sameBotTabRequest
} from './models/BotSideChatAgents';
import { normalizeNewTabUrl } from './models/DrawerTabs';
import { localized } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { loadWorkspaceAgentChoices } from './models/WorkspaceAgentChoices';
import { GroupedCard } from './primitives/GroupedCard';
import { HarnessIcon } from './primitives/HarnessIcon';
import { RADIUS } from './theme/Theme';

@Component
export struct NewTabSheet {
  @Prop @Watch('reload') mode: 'bot' | 'workspace' = 'bot';
  @Prop @Watch('reload') hostId: string = '';
  @Prop @Watch('reload') workspaceId: string = '';
  @Prop @Watch('reload') botId: string = '';
  @Prop @Watch('reload') botAgent: string = '';
  @Prop @Watch('reload') connectionGeneration: number = 0;
  @Prop @Watch('reload') activeTabId: string = '';
  @Prop @Watch('reload') connected: boolean = false;
  @Prop busy: boolean = false;
  @Prop webCreateSupported: boolean = false;
  @Prop terminalPending: boolean = false;
  @Prop hasPendingWorkspaceAgent: boolean = false;
  @Prop @Watch('reload') agentChoices?: BotAgentChoicesResult = undefined;
  service?: OrcaClientService;
  isCurrent: () => boolean = () => true;
  onBotResult?: (result: BotTabResult) => void;
  onBusyChange?: (busy: boolean) => void;
  onSelectBotAgent?: (agent: string) => void;
  onResetBotHome?: () => void;
  onOpenWeb?: (url: string) => void;
  onOpenWorkspaceAgent?: () => void;
  onSelectWorkspaceAgent?: (agent: string) => void;
  onCreateTerminal?: () => void;
  onCreateBlankWeb?: () => void;
  onClose: () => void = () => {};

  @State private choices: BotAgentChoice[] = [];
  @State private loading: boolean = false;
  @State private submitting: boolean = false;
  @State private unconfirmed: boolean = false;
  @State private problem: string = '';
  @State private input: string = '';
  @State private editingWeb: boolean = false;
  private visible = false;
  private requestSeq = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.reload();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.requestSeq++;
    this.setSubmitting(false);
  }

  private setSubmitting(value: boolean): void {
    if (this.submitting !== value) {
      this.submitting = value;
      this.onBusyChange?.(value);
    }
  }

  private canSubmit(): boolean {
    return this.connected && !this.busy && !this.submitting && !this.unconfirmed;
  }

  private request(): BotTabRequest | undefined {
    if (!this.visible || !this.connected || !this.isCurrent() || this.mode !== 'bot' || !this.botId ||
      !this.service || !this.hostId) {
      return undefined;
    }
    const host = this.service.getHostSnapshot(this.hostId);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== this.connectionGeneration) {
      return undefined;
    }
    return { client: this.service.rpcFor(this.hostId), hostId: this.hostId, workspaceId: this.workspaceId,
      connectionGeneration: this.connectionGeneration, botId: this.botId, botAgent: this.botAgent,
      activeTabId: this.activeTabId, requestSeq: this.requestSeq };
  }

  private async reload(): Promise<void> {
    this.requestSeq++;
    this.problem = '';
    this.input = '';
    this.editingWeb = false;
    this.unconfirmed = false;
    this.loading = false;
    this.setSubmitting(false);
    this.choices = [];
    if (!this.visible || !this.connected) {
      return;
    }
    if (this.mode === 'workspace') {
      this.reloadWorkspaceAgents(this.requestSeq);
      return;
    }
    if (!this.botId) {
      return;
    }
    const request = this.request();
    if (this.agentChoices || !request) {
      this.choices = botSideChatAgents(this.botAgent, this.agentChoices);
      return;
    }
    this.loading = true;
    const reply = await request.client.readBotAgentChoices(request.botId);
    if (sameBotTabRequest(request, this.request())) {
      this.choices = botSideChatAgents(request.botAgent, reply);
      this.loading = false;
    }
  }

  private confirmReset(): void {
    if (!this.canSubmit() || this.loading || !this.visible || !this.isCurrent()) {
      return;
    }
    const sequence = this.requestSeq;
    this.getUIContext().showAlertDialog({
      title: localized($r('app.string.session_new_tab_reset')),
      message: localized($r('app.string.session_new_tab_keep_history')),
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.session_new_tab_reset')), action: () => {
        if (sequence === this.requestSeq) {
          this.submitBot('reset');
        }
      } }
    });
  }

  private async submitBot(action: BotTabAction, agent: string = ''): Promise<void> {
    if (!this.canSubmit() || !this.visible || !this.isCurrent() || !this.botId ||
      (action === 'side' && !this.choices.some(row => row.id === agent && row.available))) {
      return;
    }
    this.requestSeq++;
    if (action === 'side' && this.onSelectBotAgent) {
      this.setSubmitting(true);
      this.onSelectBotAgent(agent);
      this.onClose();
      return;
    }
    if (action === 'reset' && this.onResetBotHome) {
      this.setSubmitting(true);
      this.onResetBotHome();
      this.onClose();
      return;
    }
    const request = this.request();
    if (!request || !this.onBotResult) {
      return;
    }
    const current = (): boolean => sameBotTabRequest(request, this.request());
    this.setSubmitting(true);
    this.problem = '';
    try {
      const result = await launchBotTab(request, action, agent, current);
      if (!result || !current()) {
        return;
      }
      if (!result.chat) {
        this.unconfirmed = true;
        this.problem = localized($r('app.string.session_new_tab_unconfirmed'));
      }
      this.setSubmitting(false);
      this.onBotResult(result);
      if (result.chat && current()) {
        this.onClose();
      }
    } catch (error) {
      if (current()) {
        this.problem = friendlyError(error as Error, localized($r('app.string.bot_chat_open_failed')));
      }
    } finally {
      if (current()) {
        this.setSubmitting(false);
      }
    }
  }

  private submitWeb(): void {
    if (!this.canSubmit() || !this.isCurrent() || !this.webCreateSupported || !this.onOpenWeb) {
      return;
    }
    const address = normalizeNewTabUrl(this.input);
    if (!address) {
      this.problem = localized($r('app.string.session_new_tab_invalid_url'));
      return;
    }
    this.problem = '';
    this.onOpenWeb(address);
  }

  private async reloadWorkspaceAgents(sequence: number): Promise<void> {
    if (!this.visible || this.mode !== 'workspace' || !this.connected || !this.service ||
      !this.hostId || !this.workspaceId || !this.onSelectWorkspaceAgent || this.hasPendingWorkspaceAgent) {
      return;
    }
    const hostId = this.hostId;
    const workspaceId = this.workspaceId;
    const epoch = this.connectionGeneration;
    const host = this.service.getHostSnapshot(hostId);
    if (host?.state !== ConnectionState.Connected || host.connectionEpoch !== epoch) {
      return;
    }
    const rpc = this.service.rpcFor(hostId);
    const current = (): boolean => {
      const snap = this.service?.getHostSnapshot(hostId);
      return this.visible && this.isCurrent() && this.mode === 'workspace' && sequence === this.requestSeq &&
        this.hostId === hostId && this.workspaceId === workspaceId && this.connectionGeneration === epoch &&
        snap?.state === ConnectionState.Connected && snap.connectionEpoch === epoch &&
        this.service?.rpcFor(hostId) === rpc;
    };
    if (!current()) {
      return;
    }
    this.loading = true;
    try {
      const result = await loadWorkspaceAgentChoices(rpc, workspaceId, current);
      if (current()) {
        this.choices = result.map((choice): BotAgentChoice => ({
          id: choice.agent,
          label: agentTitle(choice.agent),
          available: true
        }));
      }
    } catch (error) {
      if (current()) {
        this.problem = friendlyError(error as Error, localized($r('app.string.aux_agents_unreadable')));
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  @Builder
  workspaceActions() {
    if (this.hasPendingWorkspaceAgent && this.onOpenWorkspaceAgent) {
      GroupedCard({ onSheet: true }) {
        IconListRow({ glyph: $r('app.media.ui_message_square_plus'), label: localized($r('app.string.aux_check_create')),
          available: this.canSubmit(), action: () => this.onOpenWorkspaceAgent?.() })
      }
    } else if (this.onSelectWorkspaceAgent && this.service) {
      GroupedCard({ onSheet: true }) {
        if (this.loading) {
          Text($r('app.string.aux_reading_agents')).fontSize(14).fontColor($r('app.color.orca_secondary')).padding(14)
        } else if (this.problem && !this.choices.length) {
          Button(localized($r('app.string.aux_retry_read')), { type: ButtonType.Normal })
            .height(44).padding({ left: 14, right: 14 }).borderRadius(RADIUS.control)
            .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
            .enabled(this.canSubmit()).focusBox(actionFocus())
            .onClick(() => this.reload())
        } else if (!this.choices.length) {
          Text($r('app.string.aux_no_agents')).fontSize(14).fontColor($r('app.color.orca_secondary')).padding(14)
        } else {
          ForEach(this.choices, (choice: BotAgentChoice) => {
            this.agentRow(choice)
          }, (choice: BotAgentChoice) => JSON.stringify(choice))
        }
      }
    } else if (this.onOpenWorkspaceAgent) {
      GroupedCard({ onSheet: true }) {
        IconListRow({ glyph: $r('app.media.ui_message_square_plus'), label: localized($r('app.string.session_new_agent')),
          available: this.canSubmit(), action: () => this.onOpenWorkspaceAgent?.() })
      }
    }
  }

  private agentStatus(choice: BotAgentChoice): string {
    return !choice.available ? localized($r('app.string.session_new_tab_unavailable')) :
      choice.isSelf ? localized($r('app.string.session_new_tab_default')) : '';
  }

  @Builder
  agentRow(choice: BotAgentChoice) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        HarnessIcon({ harness: choice.id, iconSize: 20, muted: !choice.available })
        Text(choice.label ?? choice.id).fontSize(16).fontColor($r('app.color.orca_ink')).layoutWeight(1)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.agentStatus(choice)) {
          Text(this.agentStatus(choice)).fontSize(13).fontColor($r('app.color.orca_secondary'))
            .constraintSize({ maxWidth: '42%' })
        }
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .enabled(this.canSubmit() && choice.available).opacity(choice.available ? 1 : 0.5)
      .accessibilityText([choice.label ?? choice.id, this.agentStatus(choice)].filter(part => part).join(' · '))
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .onClick(() => {
        if (this.mode === 'workspace') {
          if (this.canSubmit() && this.isCurrent()) {
            this.onSelectWorkspaceAgent?.(choice.id);
          }
        } else {
          this.submitBot('side', choice.id);
        }
      })
  }

  @Builder
  botActions() {
    if (this.onResetBotHome || (this.service && this.onBotResult)) {
      GroupedCard({ onSheet: true }) {
        IconListRow({ glyph: $r('app.media.ui_message_square_plus'), label: localized($r('app.string.session_new_tab_reset')),
          available: this.canSubmit() && !this.loading, action: () => this.confirmReset() })
      }
    }
    if (this.onSelectBotAgent || (this.service && this.onBotResult)) {
      Text($r('app.string.session_new_tab_side')).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_secondary')).padding({ left: 8, top: 4 })
      GroupedCard({ onSheet: true }) {
        if (this.loading) {
          Text($r('app.string.aux_reading_agents')).fontSize(14).fontColor($r('app.color.orca_secondary')).padding(14)
        } else if (!this.choices.length) {
          Text($r('app.string.aux_no_agents')).fontSize(14).fontColor($r('app.color.orca_secondary')).padding(14)
        } else {
          ForEach(this.choices, (choice: BotAgentChoice) => {
            this.agentRow(choice)
          }, (choice: BotAgentChoice) => JSON.stringify(choice))
        }
      }
    }
  }

  @Builder
  webAddress() {
    GroupedCard({ onSheet: true, contentPadding: 12 }) {
      Column({ space: 12 }) {
        TextInput({ text: this.input, placeholder: localized($r('app.string.web_address_placeholder')) })
          .width('100%').height(44).type(InputType.URL).maxLength(8192)
          .enterKeyType(EnterKeyType.Go).enabled(this.canSubmit())
          .accessibilityText($r('app.string.web_address_placeholder'))
          .onChange((value: string) => {
            this.input = value;
            this.problem = '';
          })
          .onSubmit(() => this.submitWeb())
        Row({ space: 8 }) {
          Button(localized($r('app.string.action_back')), { type: ButtonType.Normal })
            .layoutWeight(1).height(44).enabled(this.canSubmit())
            .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_raised'))
            .fontColor($r('app.color.orca_ink')).focusBox(actionFocus()).onClick(() => {
              this.editingWeb = false;
              this.problem = '';
            })
          Button(localized($r('app.string.session_new_tab_open')), { type: ButtonType.Normal })
            .layoutWeight(1).height(44).enabled(this.canSubmit() && !!this.input.trim())
            .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_primary'))
            .fontColor($r('app.color.orca_on_primary')).focusBox(actionFocus(true)).onClick(() => this.submitWeb())
        }.width('100%')
      }.width('100%')
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.problem || !this.connected) {
          Text(this.connected ? this.problem : localized($r('app.string.session_disconnected_short')))
            .fontSize(14).fontColor($r('app.color.orca_danger')).width('100%')
        }
        if (this.submitting || this.busy) {
          Text($r('app.string.aux_working')).fontSize(14).fontColor($r('app.color.orca_secondary'))
        }
        if (this.editingWeb && this.webCreateSupported && this.onOpenWeb) {
          this.webAddress()
        } else {
          if (this.mode === 'bot' && this.botId) {
            this.botActions()
          }
          if (this.mode === 'workspace') {
            this.workspaceActions()
          }
          if (this.onCreateTerminal || (this.webCreateSupported && (this.onOpenWeb || this.onCreateBlankWeb))) {
            GroupedCard({ onSheet: true }) {
              if (this.onCreateTerminal) {
                IconListRow({ glyph: $r('app.media.ui_terminal'), arrow: false,
                  label: this.terminalPending ? localized($r('app.string.session_check_new_terminal')) :
                    localized($r('app.string.session_new_terminal')),
                  available: this.canSubmit(), action: () => this.onCreateTerminal?.() })
              }
              if (this.webCreateSupported && (this.onOpenWeb || this.onCreateBlankWeb)) {
                IconListRow({ glyph: $r('app.media.ui_globe'), label: localized($r('app.string.session_new_web_tab')),
                  available: this.canSubmit(), arrow: !!this.onOpenWeb, action: () => {
                    if (this.onOpenWeb) {
                      this.editingWeb = true;
                    } else {
                      this.onCreateBlankWeb?.();
                    }
                  } })
              }
            }
          }
        }
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
  }
}

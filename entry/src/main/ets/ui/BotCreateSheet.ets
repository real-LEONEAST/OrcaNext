import { HomeBotHost, HomeBotRow } from '../app/HomeBots';
import { OrcaClientService } from '../app/OrcaClientService';
import { agentTitle } from '../rpc/AgentControl';
import { BotAgentChoicesResult } from '../rpc/BotRpc';
import { DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { actionFocus, Notice } from './Chrome';
import {
  BOT_AVATARS, BotCreateInput, botCreateInput, BotCreateKind, BotCreateTarget, createTargets,
  validBotName
} from './models/BotCreateTargets';
import { localized } from './models/Localized';
import { sendError } from './models/Presentation';
import { RADIUS, SCREEN_INSET } from './theme/Theme';

@Component
export struct BotCreateSheet {
  @Require service?: OrcaClientService = undefined;
  @Prop hosts: HomeBotHost[] = [];
  @Prop kind: BotCreateKind = 'bot';
  onCreated: (row: HomeBotRow) => void = () => {};
  onGroup: (target: BotCreateTarget) => void = () => {};
  onCancel: () => void = () => {};
  onTarget?: (target: BotCreateTarget) => void;
  onBusy?: (busy: boolean) => void;
  @State private selected?: BotCreateTarget = undefined;
  @State private name: string = '';
  @State private description: string = '';
  @State private avatar: string = BOT_AVATARS[0];
  @State private agents: string[] = [];
  @State private agent: string = '';
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private unconfirmed: boolean = false;
  private request = 0;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    const targets = this.targets();
    if (this.kind === 'bot' && targets.length === 1) this.choose(targets[0]);
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.request++;
  }

  private targets(): BotCreateTarget[] {
    return createTargets(this.hosts, this.kind);
  }

  private computerLabel(target: BotCreateTarget): string {
    const duplicate = this.hosts.some(host => host.hostName === target.hostName && host.hostId !== target.hostId);
    const selected = this.selected?.hostId === target.hostId && this.selected?.epoch === target.epoch;
    return (selected ? '✓ ' : '') + target.hostName + (duplicate ? ' · ' + target.hostId.slice(-6) : '');
  }

  private current(target: BotCreateTarget): boolean {
    const host = this.service!.getHostSnapshot(target.hostId);
    return this.visible && host?.state === ConnectionState.Connected && host.connectionEpoch === target.epoch &&
      this.targets().some(row => row.hostId === target.hostId && row.epoch === target.epoch);
  }

  private readAgents(target: BotCreateTarget): Promise<BotAgentChoicesResult> {
    return this.service!.rpcFor(target.hostId).readBotAgentChoices();
  }

  private async onSubmit(target: BotCreateTarget, input: BotCreateInput): Promise<DesktopBot> {
    const result = await this.service!.rpcFor(target.hostId).createBot({
      name: input.name, agent: input.agent, avatar: input.avatar, seed: input.seed?.purpose
    });
    return result.bot;
  }

  private async choose(target: BotCreateTarget): Promise<void> {
    if (this.busy || this.unconfirmed || !this.visible) return;
    if (!this.current(target)) {
      this.problem = localized($r('app.string.agent_problem_target_changed'));
      return;
    }
    if (this.kind === 'group') {
      this.onGroup(target);
      return;
    }
    const request = ++this.request;
    this.selected = target;
    this.onTarget?.(target);
    this.agent = '';
    this.agents = [];
    this.problem = '';
    this.loading = true;
    try {
      const choices = await this.readAgents(target);
      if (request !== this.request || !this.current(target)) return;
      this.agents = choices.agents.filter(id => !!id.trim() && !choices.unavailable.includes(id));
      this.agent = this.agents.includes(choices.defaultAgent ?? '') ? choices.defaultAgent! : this.agents[0] ?? '';
      if (!this.agents.length) this.problem = localized($r('app.string.bot_create_no_agents'));
    } catch {
      if (request === this.request && this.current(target)) {
        this.problem = localized($r('app.string.bot_create_agent_error'));
      }
    } finally {
      if (request === this.request) this.loading = false;
    }
  }

  private input(): BotCreateInput | undefined {
    return botCreateInput(this.name, this.agent, this.agents, this.avatar, this.description);
  }

  private async submit(): Promise<void> {
    const target = this.selected;
    const input = this.input();
    if (this.kind !== 'bot' || this.loading || this.busy ||
      this.unconfirmed || !target || !this.current(target) || !input) return;
    this.busy = true;
    this.onBusy?.(true);
    this.problem = '';
    try {
      const bot = await this.onSubmit(target, input);
      if (!bot?.id || !bot.name?.trim()) throw new Error('Invalid Bot receipt');
      if (this.current(target)) {
        this.onCreated({ key: JSON.stringify([target.hostId, bot.id]), hostId: target.hostId,
          hostName: target.hostName, bot, needsYou: false, needsYouCount: 0, workingCount: 0 });
      }
    } catch (error) {
      if (this.visible) {
        this.unconfirmed = true;
        this.problem = sendError(error as Error, localized($r('app.string.bot_create_check')));
      }
    } finally {
      this.busy = false;
      if (this.visible) this.onBusy?.(false);
    }
  }

  @Builder
  private form() {
    Text($r('app.string.bot_create_name')).fontSize(14).fontColor($r('app.color.orca_secondary'))
    TextInput({ text: this.name, placeholder: localized($r('app.string.bot_create_name_hint')) })
      .width('100%').height(48).borderRadius(RADIUS.control).focusBox(actionFocus())
      .accessibilityText($r('app.string.bot_create_name'))
      .onChange((value, preview) => { if (!preview?.value) this.name = value; })
    if (this.name && !validBotName(this.name)) {
      Text($r('app.string.bot_create_invalid')).fontSize(13).fontColor($r('app.color.orca_danger'))
    }
    Text($r('app.string.bot_mgmt_agent')).fontSize(14).fontColor($r('app.color.orca_secondary'))
    if (this.loading) {
      Text($r('app.string.aux_reading_agents')).fontColor($r('app.color.orca_muted'))
    } else if (this.agents.length) {
      Select(this.agents.map((id: string): SelectOption => ({ value: agentTitle(id) })))
        .width('100%').height(48).selected(this.agents.indexOf(this.agent)).value(agentTitle(this.agent))
        .accessibilityText($r('app.string.bot_mgmt_agent')).focusBox(actionFocus())
        .onSelect(index => this.agent = this.agents[index])
    }
    Text($r('app.string.bot_create_avatar')).fontSize(14).fontColor($r('app.color.orca_secondary'))
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(BOT_AVATARS, (face: string) => {
        Button(face, { type: ButtonType.Normal }).width(48).height(48)
          .fontSize(24).padding(0).margin(2)
          .border({ width: this.avatar === face ? 2 : 0, color: $r('app.color.orca_accent') }).borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_raised')).focusBox(actionFocus())
          .accessibilityText(face + (this.avatar === face ? localized($r('app.string.bot_create_selected')) : ''))
          .onClick(() => this.avatar = face)
      }, (face: string) => face)
    }
    TextArea({ text: this.description, placeholder: localized($r('app.string.bot_create_description')) })
      .width('100%').height(100).maxLength(1000).borderRadius(RADIUS.control).focusBox(actionFocus())
      .accessibilityText($r('app.string.bot_create_description'))
      .onChange((value, preview) => { if (!preview?.value) this.description = value; })
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button($r('app.string.action_cancel'), { type: ButtonType.Normal }).height(44).borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).enabled(!this.busy)
          .focusBox(actionFocus()).onClick(this.onCancel)
        Blank()
        if (this.kind === 'bot') {
          Button(this.busy ? $r('app.string.create_creating') : $r('app.string.bot_create_new'),
            { type: ButtonType.Normal }).height(44).borderRadius(RADIUS.control)
            .backgroundColor($r('app.color.orca_create_action')).fontColor($r('app.color.orca_on_create_action'))
            .enabled(!this.loading && !this.busy && !this.unconfirmed &&
              !!this.selected && this.current(this.selected) && !!this.input())
            .focusBox(actionFocus(true)).onClick(() => this.submit())
        }
      }.width('100%').padding({ left: 8, right: SCREEN_INSET, top: 8 })
      Scroll() {
        Column({ space: 12 }) {
          Text($r('app.string.bot_create_computer')).fontSize(15).fontColor($r('app.color.orca_ink'))
          ForEach(this.targets(), (target: BotCreateTarget) => {
            Button(this.computerLabel(target), { type: ButtonType.Normal }).width('100%').constraintSize({ minHeight: 48 })
              .borderRadius(RADIUS.control).fontColor($r('app.color.orca_ink'))
              .backgroundColor(this.selected?.hostId === target.hostId && this.selected?.epoch === target.epoch ?
                $r('app.color.orca_soft_accent') : $r('app.color.orca_raised')).focusBox(actionFocus())
              .onClick(() => this.choose(target))
          }, (target: BotCreateTarget) => JSON.stringify([target.hostId, target.epoch, target.hostName]))
          if (!this.targets().length || (this.selected && !this.current(this.selected))) {
            Notice({ title: localized($r('app.string.agent_problem_target_changed')) })
          } else if (this.selected && this.kind === 'bot') {
            this.form()
          }
          if (this.problem) {
            Notice({ title: this.problem })
          }
        }.width('100%').constraintSize({ maxWidth: 640 }).padding(SCREEN_INSET)
          .alignItems(HorizontalAlign.Start).enabled(!this.busy && !this.unconfirmed)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%')
  }
}

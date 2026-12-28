import { HomeBotHost, HomeBotRow } from '../app/HomeBots';
import { OrcaClientService } from '../app/OrcaClientService';
import { agentTitle } from '../rpc/AgentControl';
import { BotAgentChoicesResult } from '../rpc/BotRpc';
import { DesktopBot } from '../rpc/RuntimeRpc';
import { ConnectionState } from '../session/HostSession';
import { RpcError } from '../rpc/RpcConnection';
import { UiIcon } from './IconControls';
import { HarnessIcon } from './primitives/HarnessIcon';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { actionFocus, Notice } from './Chrome';
import {
  BOT_AVATARS, BotCreateInput, botCreateInput, BotCreateKind, BotCreateTarget, createTargets,
  createUnconfirmed, randomBotAvatar, validBotName
} from './models/BotCreateTargets';
import { localized, localizedArgs } from './models/Localized';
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
  @State private avatar: string = randomBotAvatar();
  @State private narrow: boolean = false;
  @State private unavailable: string[] = [];
  @State private reasons: Record<string, string> = {};
  private preferredAgent = '';
  @State private agents: string[] = [];
  @State private agent: string = '';
  @State private loading: boolean = false;
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private unconfirmed: boolean = false;
  private request = 0;
  private completed = false;
  private visible = false;

  aboutToAppear(): void {
    this.visible = true;
    const targets = this.targets();
    if (this.kind === 'bot' && targets.length > 0) this.choose(targets[0]);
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
    return target.hostName + (duplicate ? ' · ' + target.hostId.slice(-6) : '');
  }

  private current(target: BotCreateTarget): boolean {
    const host = this.service!.getHostSnapshot(target.hostId);
    return this.visible && host?.state === ConnectionState.Connected && host.connectionEpoch === target.epoch &&
      this.targets().some(row => row.hostId === target.hostId && row.epoch === target.epoch);
  }

  private readAgents(target: BotCreateTarget): Promise<BotAgentChoicesResult> {
    return this.service!.rpcFor(target.hostId).readBotAgentChoices();
  }

  private async onSubmit(target: BotCreateTarget, input: BotCreateInput): Promise<DesktopBot | undefined> {
    const result = await this.service!.rpcFor(target.hostId).createBotResult({
      name: input.name, agent: input.agent, avatar: input.avatar, seed: input.seed?.purpose
    });
    if (result.status === 'confirmed' && result.value) return result.value.bot;
    if (this.visible) {
      this.unconfirmed = result.status !== 'refused';
      this.problem = localized(this.unconfirmed ? $r('app.string.remembered_write_unknown_roster') :
        $r('app.string.remembered_write_refused'));
    }
    return undefined;
  }

  private async choose(target: BotCreateTarget): Promise<void> {
    if (this.busy || this.completed || this.unconfirmed || !this.visible) return;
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
    this.unavailable = [];
    this.reasons = {};
    this.problem = '';
    this.loading = true;
    try {
      const choices = await this.readAgents(target);
      if (request !== this.request || !this.current(target)) return;
      this.agents = choices.agents.filter(id => !!id.trim() && !choices.unavailable.includes(id));
      this.unavailable = Array.from(new Set<string>(choices.unavailable));
      this.reasons = choices.unavailableReasons ?? {};
      this.agent = this.agents.includes(this.preferredAgent) ? this.preferredAgent :
        this.agents.includes(choices.defaultAgent ?? '') ? choices.defaultAgent! : this.agents[0] ?? '';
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
      this.completed || this.unconfirmed || !target || !this.current(target) || !input) return;
    this.busy = true;
    this.onBusy?.(true);
    this.problem = '';
    try {
      const bot = await this.onSubmit(target, input);
      if (!bot) return;
      if (!bot?.id || !bot.name?.trim()) throw new RpcError('protocol', 'Invalid Bot receipt');
      this.completed = true;
      if (this.current(target)) {
        this.onCreated({ key: JSON.stringify([target.hostId, bot.id]), hostId: target.hostId,
          hostName: target.hostName, bot, needsYou: false, needsYouCount: 0, workingCount: 0 });
      } else if (this.visible) {
        this.unconfirmed = true;
        this.problem = localized($r('app.string.remembered_write_unknown_roster'));
      }
    } catch (error) {
      if (this.visible) {
        this.unconfirmed = this.completed || createUnconfirmed(error as Error);
        this.problem = localized(this.unconfirmed ? $r('app.string.remembered_write_unknown_roster') :
          $r('app.string.parity_bot_refused'));
      }
    } finally {
      this.busy = false;
      if (this.visible) this.onBusy?.(false);
    }
  }

  private computers(): BotCreateTarget[] {
    return this.hosts.map((host): BotCreateTarget => {
      if (host.creation?.hostId === host.hostId) return host.creation;
      return { hostId: host.hostId, hostName: host.hostName, epoch: -1, mobile: false,
        bot: 'unreadable', group: 'unreadable' };
    });
  }

  private reason(target: BotCreateTarget): string {
    switch (this.kind === 'bot' ? target.bot : target.group) {
      case 'loading': return localized($r('app.string.bot_loading'));
      case 'disabled': return localized($r('app.string.bot_mgmt_disabled'));
      case 'unsupported': return localized($r('app.string.pres_unsupported'));
      case 'members': return localized($r('app.string.bg_create_limit'));
      case 'ready': return this.current(target) ? '' : localized($r('app.string.agent_problem_target_changed'));
      default: return localized($r('app.string.bg_bots_read_failed'));
    }
  }

  private agentReason(id: string): string {
    if (!this.unavailable.includes(id)) return '';
    return this.reasons[id]?.trim() || localized($r('app.string.state_unavailable'));
  }

  @Builder
  private title() {
    Column({ space: 2 }) {
      Text(this.kind === 'bot' ? $r('app.string.bot_create_new') : $r('app.string.bot_create_group'))
        .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.kind === 'bot' && this.selected && this.hosts.length === 1) {
        Text(localizedArgs($r('app.string.parity_bot_runs_on'), this.computerLabel(this.selected)))
          .fontSize(12).fontColor($r('app.color.orca_secondary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%')
  }

  @Builder
  private header() {
    Row() {
      Button($r('app.string.action_cancel'), { type: ButtonType.Normal })
        .width(88).height(44).padding(0).borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent')).enabled(!this.busy)
        .focusBox(actionFocus()).onClick(this.onCancel)
      Column() {
        if (!this.narrow) {
          this.title()
        }
      }.layoutWeight(1)
      Stack() {
        if (this.busy) {
          LoadingProgress().width(22).height(22).color($r('app.color.orca_accent'))
            .accessibilityText($r('app.string.create_creating'))
        } else if (this.kind === 'bot') {
          Button($r('app.string.bg_create'), { type: ButtonType.Normal })
            .width(88).height(44).padding(0).borderRadius(RADIUS.control)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
            .enabled(!this.loading && !this.unconfirmed && !!this.selected && this.current(this.selected) && !!this.input())
            .focusBox(actionFocus()).onClick(() => this.submit())
        }
      }.width(88).height(44)
    }.width('100%').height(52)
    if (this.narrow) {
      this.title()
    }
  }

  @Builder
  private picture() {
    Button({ type: ButtonType.Normal }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Stack() {
          if (this.avatar.startsWith('mascot:')) {
            Image($rawfile('bot-avatars/' + this.avatar.slice(7) + '.webp')).width(72).height(72)
              .onError(() => this.avatar = BOT_AVATARS[0])
          } else {
            Text(this.avatar).fontSize(36)
          }
        }.width(72).height(72).borderRadius(18).backgroundColor('#b3dbf4').clip(true).margin(6)
        Stack() {
          UiIcon({ glyph: $r('app.media.ui_refresh_cw'), iconSize: 16, tint: $r('app.color.orca_accent') })
        }.width(28).height(28).borderRadius(14).backgroundColor($r('app.color.orca_sheet_group'))
      }
    }.width(84).height(84).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent).focusBox(actionFocus())
      .margin({ top: 2, bottom: 10 }).accessibilityText($r('app.string.parity_bot_shuffle'))
      .onClick(() => this.avatar = randomBotAvatar(this.avatar))
  }

  @Builder
  private choice(label: string, reason: string, selected: boolean, agent: string = '') {
    Row({ space: 12 }) {
      if (agent) {
        HarnessIcon({ harness: agent, iconSize: 20 })
      } else {
        UiIcon({ glyph: $r('app.media.ui_monitor'), iconSize: 20 })
      }
      Column({ space: 3 }) {
        Text(label).fontSize(16).fontColor($r('app.color.orca_ink')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (reason) {
          Text(reason).fontSize(13).fontColor($r('app.color.orca_secondary')).maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (selected) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([$r('app.color.orca_accent')])
      }
    }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 8 })
  }

  @Builder
  private computerRows() {
    Text($r('app.string.bot_create_computer')).width('100%').padding({ left: 16, top: 12 })
      .fontSize(13).fontColor($r('app.color.orca_secondary'))
    ForEach(this.computers(), (target: BotCreateTarget) => {
      Button({ type: ButtonType.Normal }) {
        this.choice(this.computerLabel(target), this.reason(target),
          this.selected?.hostId === target.hostId && this.selected?.epoch === target.epoch)
      }.width('100%').constraintSize({ minHeight: 48 }).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
        .enabled(!this.reason(target)).focusBox(actionFocus())
        .accessibilitySelected(this.selected?.hostId === target.hostId && this.selected?.epoch === target.epoch)
        .onClick(() => this.choose(target))
    }, (target: BotCreateTarget) => JSON.stringify([target.hostId, target.epoch, this.computerLabel(target),
      target.bot, target.group]))
  }

  @Builder
  private form() {
    TextInput({ text: this.name, placeholder: localized($r('app.string.bot_create_name_hint')) })
      .width('100%').height(48).maxLength(64).defaultFocus(!this.name).enterKeyType(EnterKeyType.Done)
      .backgroundColor(Color.Transparent).borderRadius(0).focusBox(actionFocus())
      .accessibilityText($r('app.string.bot_create_name')).onSubmit(() => this.submit())
      .onChange((value, preview) => { if (!preview?.value) this.name = value; })
    if (this.name && !validBotName(this.name)) {
      Text($r('app.string.bot_create_invalid')).fontSize(13).fontColor($r('app.color.orca_danger'))
    }
    GroupedDivider()
    TextArea({ text: this.description, placeholder: localized($r('app.string.bot_create_description')) })
      .barState(BarState.Off).width('100%').height(100).maxLength(1000).backgroundColor(Color.Transparent).borderRadius(0)
      .focusBox(actionFocus()).accessibilityText($r('app.string.bot_create_description'))
      .onChange((value, preview) => { if (!preview?.value) this.description = value; })
    if (this.hosts.length > 1 || !this.selected || !this.current(this.selected)) {
      GroupedDivider()
      this.computerRows()
    }
    GroupedDivider()
    Text($r('app.string.bot_mgmt_agent')).width('100%').padding({ left: 16, top: 12 })
      .fontSize(13).fontColor($r('app.color.orca_secondary'))
    if (this.loading) {
      Text($r('app.string.aux_reading_agents')).fontColor($r('app.color.orca_muted')).padding(12)
    } else {
      ForEach(this.agents.concat(this.unavailable), (id: string) => {
        Button({ type: ButtonType.Normal }) {
          this.choice(agentTitle(id), this.agentReason(id), this.agent === id, id)
        }.width('100%').constraintSize({ minHeight: 48 }).padding(0).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
          .enabled(this.agents.includes(id)).focusBox(actionFocus()).accessibilitySelected(this.agent === id)
          .onClick(() => {
            this.preferredAgent = id;
            this.agent = id;
          })
      }, (id: string) => JSON.stringify([id, this.agentReason(id)]))
    }
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column() {
          if (this.kind === 'bot') {
            this.picture()
          }
          GroupedCard({ onSheet: true }) {
            if (this.kind === 'bot') {
              this.form()
            } else {
              this.computerRows()
            }
          }
          if (!this.targets().length || (this.selected && !this.current(this.selected))) {
            Notice({ title: localized($r('app.string.agent_problem_target_changed')) })
          }
          if (this.problem) {
            Notice({ title: this.problem })
          }
        }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: SCREEN_INSET, right: SCREEN_INSET, bottom: 16 })
          .enabled(!this.busy && !this.unconfirmed)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_sheet_surface'))
      .onSizeChange((_, size) => {
        const ui = this.getUIContext();
        this.narrow = Number(size.width) < ui.px2vp(ui.fp2px(384));
      })
  }
}

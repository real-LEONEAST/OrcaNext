import type { OrcaClientService } from '../app/OrcaClientService';
import type { BotGroup, GroupRemoteMember } from '../rpc/BotGroupsRpc';
import type { DesktopBot } from '../rpc/RuntimeRpc';
import { BotAvatar } from './BotAvatar';
import { BotGroupFaces } from './BotGroupFaces';
import { actionFocus, LoadingSkeleton, Notice } from './Chrome';
import { groupEditIssue, groupNameSuggestion, memberBot, selectedBots, toggleGroupMember } from './models/BotGroupPresentation';
import { localized, localizedArgs } from './models/Localized';
import { DIVIDER_INSET_AVATAR, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';

@Component
export struct BotGroupEditor {
  service?: OrcaClientService;
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Prop group?: BotGroup = undefined;
  @Prop bots: DesktopBot[] = [];
  @Prop busy: boolean = false;
  @Prop ready: boolean = false;
  @Prop online: boolean = false;
  @Prop problem: string = '';
  @Prop review: boolean = false;
  @Link name: string;
  @Link members: string[];
  cancel: () => void = () => {};
  submit: () => void = () => {};
  retry: () => void = () => {};
  reviewed: () => void = () => {};

  private issue(): string {
    return groupEditIssue(this.name, this.members, this.bots, this.group);
  }

  private hint(): string {
    switch (this.issue()) {
      case 'name': return localized($r('app.string.bg_invalid_name'));
      case 'unchanged': return localized($r('app.string.bg_unchanged'));
      case 'identity': return localized($r('app.string.bg_identity'));
      default: return this.group ? localized($r('app.string.bg_edit_limit')) : localized($r('app.string.bg_create_limit'));
    }
  }

  private suggestion(): string {
    return groupNameSuggestion(this.members, this.bots);
  }

  private toggle(id: string): void {
    this.members = toggleGroupMember(this.members, id, this.group?.members ?? []);
  }

  private latest(): string {
    return this.group ? this.group.name + ' · ' +
      this.group.members.map(member => memberBot(member.botId, this.bots, member.botId).name).join(' · ') : '';
  }

  @Builder
  private header() {
    Row({ space: 6 }) {
      Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal })
        .constraintSize({ minHeight: 44, minWidth: 64 }).borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_ink'))
        .enabled(!this.busy).onClick(() => this.cancel()).focusBox(actionFocus())
      Text(this.group ? $r('app.string.bg_settings') : $r('app.string.bg_new_group'))
        .layoutWeight(1).textAlign(TextAlign.Center).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button(this.group ? localized($r('app.string.bot_memory_fact_save')) : localized($r('app.string.bg_create')),
        { type: ButtonType.Normal }).constraintSize({ minHeight: 44, minWidth: 64 }).borderRadius(RADIUS.control)
        .enabled(this.online && this.ready && !this.busy && !this.review && !this.issue())
        .onClick(() => this.submit()).focusBox(actionFocus(true))
    }.width('100%').padding(10)
  }

  @Builder
  private member(bot: DesktopBot) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        BotAvatar({ bot, hostId: this.hostId, avatarSize: 36, circular: true, service: this.service })
        Column({ space: 3 }) {
          Text(bot.name).fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (bot.agent || this.bots.some(other => other.id !== bot.id && other.name === bot.name)) {
            Text(this.bots.some(other => other.id !== bot.id && other.name === bot.name) ? bot.id : bot.agent ?? '')
              .fontSize(12).fontColor($r('app.color.orca_secondary')).maxLines(1)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Stack() {
          if (this.members.includes(bot.id)) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([$r('app.color.orca_accent')])
          }
        }.width(24).height(24)
          .border({ width: 1, color: this.members.includes(bot.id) ? $r('app.color.orca_accent') : $r('app.color.orca_outline') }).borderRadius(RADIUS.control)
      }.width('100%')
    }.constraintSize({ minHeight: 56 }).width('100%').padding(10).borderRadius(RADIUS.control)
      .backgroundColor(this.members.includes(bot.id) ? $r('app.color.orca_list_selected') : Color.Transparent)
      .accessibilityText(bot.name + ' · ' + (this.members.includes(bot.id) ? localized($r('app.string.bg_selected')) :
        localized($r('app.string.bg_not_selected'))))
      .enabled(!this.busy && this.ready && (this.members.includes(bot.id) || this.members.length < 32))
      .onClick(() => this.toggle(bot.id)).hoverEffect(HoverEffect.Highlight).focusBox(actionFocus())
  }

  @Builder
  private roster() {
    Text(this.hostName + ' · ' + this.members.length + '/32').width('100%')
      .fontSize(14).fontColor($r('app.color.orca_secondary'))
    if (this.members.length >= 32) {
      Text($r('app.string.bg_maximum')).width('100%').fontSize(14).fontColor($r('app.color.orca_danger'))
    }
    GroupedCard({ onSheet: true }) {
      ForEach(this.bots, (bot: DesktopBot, index: number) => {
        if (index > 0) {
          GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
        }
        this.member(bot)
      }, (bot: DesktopBot, index: number) => JSON.stringify([index, bot.id, bot.name, bot.agent, bot.avatar,
        bot.avatarColor, bot.avatarOutfit]))
    }
    ForEach(this.members.filter(id => !this.bots.some(bot => bot.id === id)), (id: string) => {
      Button(id + ' ×').constraintSize({ minHeight: 44 }).enabled(!this.busy)
        .onClick(() => this.toggle(id)).focusBox(actionFocus())
    }, (id: string) => id)
    if (this.group?.remoteMembers?.length) {
      Text($r('app.string.bg_remote_readonly')).width('100%').fontSize(14).fontColor($r('app.color.orca_secondary'))
      GroupedCard({ onSheet: true }) {
        ForEach(this.group?.remoteMembers ?? [], (remote: GroupRemoteMember, index: number) => {
          if (index > 0) {
            GroupedDivider({ insetStart: DIVIDER_INSET_AVATAR })
          }
          Row({ space: 10 }) {
            BotAvatar({ bot: { id: remote.botId, name: remote.name }, hostId: '', avatarSize: 36, circular: true })
            Text(remote.name).layoutWeight(1).fontColor($r('app.color.orca_ink')).maxLines(2)
            Text(remote.computer || localized($r('app.string.bg_other_computer')))
              .fontSize(13).fontColor($r('app.color.orca_secondary')).constraintSize({ maxWidth: '46%' })
          }.width('100%').padding(10)
        }, (remote: GroupRemoteMember, index: number) => JSON.stringify([index, remote.environmentId, remote.botId,
          remote.name, remote.computer]))
      }
    }
    Text(localizedArgs($r('app.string.bg_cross_computer_hint'), this.hostName)).fontSize(13).width('100%')
      .fontColor($r('app.color.orca_secondary'))
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: 12 }) {
          BotGroupFaces({ members: selectedBots(this.members, this.bots, this.group?.remoteMembers ?? []),
            hostId: this.hostId, faceSize: 96, service: this.service })
          Row({ space: 8 }) {
            TextInput({ text: this.name, placeholder: localized($r('app.string.bg_name_placeholder')) })
              .layoutWeight(1).borderRadius(RADIUS.control).constraintSize({ minHeight: 46 })
              .enabled(!this.busy).onChange(value => this.name = value)
            Text(this.name.trim().length + '/64').fontSize(13)
              .fontColor(this.name.trim().length > 64 ? $r('app.color.orca_danger') : $r('app.color.orca_secondary'))
          }.width('100%')
          if (this.suggestion() && this.suggestion() !== this.name.trim()) {
            Button(localizedArgs($r('app.string.bg_suggestion'), this.suggestion()), { type: ButtonType.Normal })
              .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
              .backgroundColor($r('app.color.orca_raised')).fontColor($r('app.color.orca_accent'))
              .enabled(!this.busy).onClick(() => this.name = this.suggestion()).focusBox(actionFocus())
          }
          if (!this.online) {
            Notice({ title: localized($r('app.string.bg_wait_connection')) })
          } else if (this.problem) {
            Notice({ title: this.problem, action: this.busy ? '' : localized($r('app.string.action_retry')), onAction: this.retry })
          } else if (!this.ready) {
            LoadingSkeleton({ label: localized($r('app.string.bg_loading')) })
          } else if (this.review) {
            Notice({ title: localized($r('app.string.bg_conflict')), detail: this.latest(),
              action: localized($r('app.string.bg_reviewed')), onAction: this.reviewed })
          }
          if (this.ready) {
            if (this.issue() === 'identity') {
              Notice({ title: this.hint(), action: this.busy ? '' : localized($r('app.string.action_retry')), onAction: this.retry })
            } else {
              Text(this.hint()).width('100%').fontSize(14).fontColor($r('app.color.orca_secondary'))
            }
            this.roster()
          }
        }.width('100%').padding(16)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').constraintSize({ maxWidth: 720 }).height('100%')
  }
}

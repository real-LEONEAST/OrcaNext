import { deviceInfo } from '@kit.BasicServicesKit';
import type { DesktopBot } from '../rpc/RuntimeRpc';
import type { OrcaClientService } from '../app/OrcaClientService';
import type { BotGroup, GroupRemoteMember } from '../rpc/BotGroupsRpc';
import { BotAvatar } from './BotAvatar';
import { BotGroupFaces } from './BotGroupFaces';
import { actionFocus, LoadingSkeleton, Notice } from './Chrome';
import { groupEditIssue, groupNameSuggestion, GroupRosterBot, memberBot,
  removesDefaultReplier, selectedBots, toggleGroupMember } from './models/BotGroupPresentation';
import { localized, localizedArgs } from './models/Localized';
import { t } from './models/Localizer';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';

// API 13–17 still announce the checked state and the localized text.
class MemberRole implements AttributeModifier<ButtonAttribute> {
  applyNormalAttribute(button: ButtonAttribute): void {
    if (deviceInfo.sdkApiVersion >= 18) {
      button.accessibilityRole(AccessibilityRoleType.CHECKBOX);
    }
  }
}

@Component
export struct BotGroupEditor {
  private readonly memberRole = new MemberRole();
  service?: OrcaClientService;
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Prop group?: BotGroup = undefined;
  @Prop bots: DesktopBot[] = [];
  @Prop busy: boolean = false;
  @Prop ready: boolean = false;
  @Prop online: boolean = false;
  @Prop problem: string = '';
  @Prop createUnknown: boolean = false;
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
    return groupNameSuggestion(this.name, this.members, this.bots, this.group?.remoteMembers ?? [], (names): string => {
      if (names.length === 2) return localizedArgs($r('app.string.parity_bot_pair'), names[0], names[1]);
      if (names.length === 3) return localizedArgs($r('app.string.parity_bot_trio'), names[0], names[1], names[2]);
      return localizedArgs($r('app.string.parity_bot_more'), names[0], names[1], names.length - 2);
    });
  }

  private subtitle(bot: DesktopBot): string {
    if (this.bots.some(other => other.id !== bot.id && other.name === bot.name)) return bot.id;
    return (bot as GroupRosterBot).purpose?.trim() || bot.agent || '';
  }

  private toggle(id: string): void {
    this.members = toggleGroupMember(this.members, id, this.group?.members ?? []);
  }

  private shortId(id: string): string {
    return id.length > 12 ? id.slice(0, 8) + '…' : id;
  }

  private latest(): string {
    return this.group ? this.group.name + ' · ' +
      this.group.members.map(member => memberBot(member.botId, this.bots, member.botId).name).join(' · ') : '';
  }

  @Builder
  private header() {
    Row() {
      Button($r('app.string.action_cancel'), { type: ButtonType.Normal })
        .width(88).height(44).padding(0).borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
        .enabled(!this.busy).onClick(() => this.cancel()).focusBox(actionFocus())
      Text(this.group ? $r('app.string.bg_settings') : $r('app.string.bot_create_group'))
        .layoutWeight(1).textAlign(TextAlign.Center).fontSize(17).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.busy) {
        Stack() {
          LoadingProgress().width(22).height(22).color($r('app.color.orca_accent'))
        }.width(88).height(44)
      } else {
        Button(this.group ? $r('app.string.bot_memory_fact_save') : $r('app.string.bg_create'),
          { type: ButtonType.Normal }).width(88).height(44).padding(0).borderRadius(RADIUS.control)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
          .enabled(this.online && this.ready && !this.createUnknown && !this.review && !this.issue())
          .onClick(() => this.submit()).focusBox(actionFocus())
      }
    }.width('100%').height(52)
  }

  @Builder
  private member(bot: DesktopBot) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        BotAvatar({ bot, hostId: this.hostId, avatarSize: 32, service: this.service })
        Column({ space: 3 }) {
          Text(bot.name).fontColor($r('app.color.orca_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.subtitle(bot)) {
            Text(this.subtitle(bot)).fontSize(13).fontColor($r('app.color.orca_secondary')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Stack() {
          if (this.members.includes(bot.id)) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontWeight(FontWeight.Regular).fontColor([$r('app.color.orca_accent')])
          }
        }.width(24).height(24)
      }.width('100%')
    }.constraintSize({ minHeight: 56 }).width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control)
      .backgroundColor(Color.Transparent)
      .attributeModifier(this.memberRole).accessibilityChecked(this.members.includes(bot.id))
      .accessibilityText(bot.name + (this.subtitle(bot) ? ' · ' + this.subtitle(bot) : '') + ' · ' + (this.members.includes(bot.id) ? localized($r('app.string.bg_selected')) :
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
          GroupedDivider({ insetStart: 54 })
        }
        this.member(bot)
      }, (bot: DesktopBot, index: number) => JSON.stringify([index, bot.id, bot.name, bot.agent, bot.avatar,
        bot.avatarColor, bot.avatarOutfit, this.subtitle(bot)]))
    }
    if (this.members.some(id => !this.bots.some(bot => bot.id === id))) {
      GroupedCard({ onSheet: true }) {
        ForEach(this.members.filter(id => !this.bots.some(bot => bot.id === id)), (id: string, index: number) => {
          if (index > 0) {
            GroupedDivider({ insetStart: 54 })
          }
          Row({ space: 10 }) {
            BotAvatar({ bot: { id, name: this.shortId(id) }, hostId: '', avatarSize: 32 })
            Column({ space: 3 }) {
              Text(this.shortId(id)).fontColor($r('app.color.orca_ink')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(localized($r('app.string.bg_identity'))).fontSize(13)
                .fontColor($r('app.color.orca_secondary')).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Button(t('chat_ui_remove_member', '移除'), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44 }).padding({ left: 10, right: 10 })
              .borderRadius(RADIUS.control).fontSize(13)
              .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_danger'))
              .enabled(!this.busy).focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
              .accessibilityText(t('chat_ui_remove_member', '移除') + ' · ' + id)
              .onClick(() => this.toggle(id))
          }.width('100%').padding({ left: 12, right: 8, top: 8, bottom: 8 })
            .constraintSize({ minHeight: 56 }).alignItems(VerticalAlign.Center)
        }, (id: string) => id)
      }
    }
    if (this.group?.remoteMembers?.length) {
      Text($r('app.string.bg_remote_readonly')).width('100%').fontSize(14).fontColor($r('app.color.orca_secondary'))
      GroupedCard({ onSheet: true }) {
        ForEach(this.group?.remoteMembers ?? [], (remote: GroupRemoteMember, index: number) => {
          if (index > 0) {
            GroupedDivider({ insetStart: 54 })
          }
          Row({ space: 10 }) {
            BotAvatar({ bot: { id: remote.botId, name: remote.name }, hostId: '', avatarSize: 32 })
            Column({ space: 3 }) {
              Text(remote.name).fontColor($r('app.color.orca_ink')).maxLines(1)
              Text(remote.computer || localized($r('app.string.bg_other_computer')))
                .fontSize(13).fontColor($r('app.color.orca_secondary')).maxLines(1)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%').padding(12)
        }, (remote: GroupRemoteMember, index: number) => JSON.stringify([index, remote.environmentId, remote.botId,
          remote.name, remote.computer]))
      }
      Text(localizedArgs($r('app.string.bg_cross_computer_hint'), this.hostName)).fontSize(13).width('100%')
        .fontColor($r('app.color.orca_secondary'))
    }
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: 12 }) {
          BotGroupFaces({ members: selectedBots(this.members, this.bots, this.group?.remoteMembers ?? []),
            hostId: this.hostId, faceSize: 96, preview: true, service: this.service })
          GroupedCard({ onSheet: true }) {
            TextInput({ text: this.name, placeholder: localized($r('app.string.bg_name_placeholder')) })
              .width('100%').height(48).maxLength(64).backgroundColor(Color.Transparent).borderRadius(0)
              .enabled(!this.busy).onChange((value, preview) => { if (!preview?.value) this.name = value; })
          }
          if (this.suggestion()) {
            Button(this.suggestion(), { type: ButtonType.Normal })
              .constraintSize({ minHeight: 44, maxWidth: '100%' }).borderRadius(RADIUS.control).fontSize(14)
              .backgroundColor(Color.Transparent).fontColor($r('app.color.orca_accent'))
              .accessibilityText(localizedArgs($r('app.string.bg_suggestion'), this.suggestion()))
              .enabled(!this.busy).onClick(() => {
                const suggested = this.suggestion();
                if (suggested && !this.busy) this.name = suggested;
              }).focusBox(actionFocus())
          }
          if (this.createUnknown) {
            Notice({ title: this.problem || localized($r('app.string.parity_bot_group_unknown')) })
          } else if (!this.online) {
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
            if (removesDefaultReplier(this.group, this.members)) {
              Text($r('app.string.parity_bot_replier')).width('100%').fontSize(14).fontColor($r('app.color.orca_secondary'))
            }
            this.roster()
          }
        }.width('100%').padding(16).enabled(!this.createUnknown)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').constraintSize({ maxWidth: 720 }).height('100%').backgroundColor($r('app.color.orca_sheet_surface'))
  }
}
